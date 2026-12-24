use crate::attachments::is_image_mime;
use crate::models::{Block, Endpoint, Message};
use anyhow::{anyhow, bail, Result};
use futures_util::StreamExt;
use serde_json::{json, Value};
use std::collections::HashMap;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::Arc;
use std::time::Duration;

#[derive(Clone, Debug)]
pub struct ProviderTool {
    pub name: String,
    pub description: String,
    pub input_schema: Value,
}

/// Incremental events emitted while a model turn is streaming.
#[derive(Clone, Debug)]
pub enum ProviderEvent {
    BlockStart { index: usize, kind: String },
    TextDelta { index: usize, text: String },
    ThinkingDelta { index: usize, thinking: String },
    ToolStart { index: usize, id: String, name: String },
    ToolDelta { index: usize, partial_json: String },
    BlockDone { index: usize, block: Block },
}

#[derive(Clone, Debug)]
pub struct TurnResult {
    pub blocks: Vec<Block>,
    pub stop_reason: String,
    pub usage: Value,
}

fn budget_for_effort(effort: &str) -> u32 {
    match effort {
        "low" => 2048,
        "medium" => 6000,
        "high" => 12000,
        "xhigh" => 24000,
        "max" => 32000,
        _ => 6000,
    }
}

fn extract_error_message(body: &str) -> String {
    if let Ok(v) = serde_json::from_str::<Value>(body) {
        let candidates = [
            v.pointer("/error/message"),
            v.pointer("/error/error/message"),
            v.get("message"),
            v.get("detail"),
            v.pointer("/error"),
        ];
        for c in candidates.into_iter().flatten() {
            if let Some(s) = c.as_str() {
                if !s.trim().is_empty() {
                    return s.chars().take(700).collect();
                }
            }
        }
    }
    body.chars().take(500).collect()
}

fn endpoint_url(base: &str, suffix: &str) -> String {
    let b = base.trim().trim_end_matches('/');
    if b.ends_with(suffix) {
        b.to_string()
    } else {
        format!("{b}{suffix}")
    }
}

fn anthropic_url(base: &str) -> String {
    let b = base.trim().trim_end_matches('/');
    if b.ends_with("/messages") {
        b.to_string()
    } else if b.ends_with("/v1") {
        format!("{b}/messages")
    } else {
        format!("{b}/v1/messages")
    }
}

fn openai_chat_url(base: &str) -> String {
    let b = base.trim().trim_end_matches('/');
    if b.ends_with("/chat/completions") {
        return b.to_string();
    }
    let last = b.rsplit('/').next().unwrap_or("");
    let looks_versioned = last.starts_with('v') && last[1..].chars().next().map(|c| c.is_ascii_digit()).unwrap_or(false);
    if looks_versioned {
        format!("{b}/chat/completions")
    } else {
        format!("{b}/v1/chat/completions")
    }
}

fn is_official_anthropic(base: &str) -> bool {
    base.contains("api.anthropic.com")
}

fn is_official_openai(base: &str) -> bool {
    base.contains("api.openai.com")
}

// ---------------------------------------------------------------------------
// History conversion
// ---------------------------------------------------------------------------

fn anthropic_content(role: &str, blocks: &[Block]) -> Vec<Value> {
    let mut out = Vec::new();
    for b in blocks {
        match b {
            Block::Text { text, .. } => {
                if !text.is_empty() {
                    out.push(json!({"type": "text", "text": text}));
                }
            }
            Block::Thinking { thinking, signature } if role == "assistant" => {
                if let Some(sig) = signature.as_ref().filter(|s| !s.is_empty()) {
                    out.push(json!({"type": "thinking", "thinking": thinking, "signature": sig}));
                }
            }
            Block::ToolUse { id, name, input } => {
                out.push(json!({"type": "tool_use", "id": id, "name": name, "input": input}));
            }
            Block::ToolResult { tool_use_id, content, is_error, images, .. } => {
                let body = if images.is_empty() {
                    Value::String(content.clone())
                } else {
                    let mut arr: Vec<Value> = Vec::new();
                    if !content.is_empty() {
                        arr.push(json!({"type": "text", "text": content}));
                    }
                    for img in images {
                        arr.push(json!({
                            "type": "image",
                            "source": {"type": "base64", "media_type": img.media_type, "data": img.data}
                        }));
                    }
                    Value::Array(arr)
                };
                out.push(json!({
                    "type": "tool_result",
                    "tool_use_id": tool_use_id,
                    "content": body,
                    "is_error": is_error
                }));
            }
            Block::Attachment { name, mime, text, data } => {
                if let Some(data) = data {
                    if is_image_mime(mime) {
                        out.push(json!({
                            "type":"image",
                            "source":{"type":"base64","media_type":mime,"data":data}
                        }));
                    } else if mime == "application/pdf" {
                        out.push(json!({
                            "type":"document",
                            "source":{"type":"base64","media_type":"application/pdf","data":data}
                        }));
                    }
                } else if let Some(t) = text {
                    out.push(json!({"type":"text","text": format!("<attachment name=\"{name}\" mime=\"{mime}\">\n{t}\n</attachment>")}));
                }
            }
            _ => {}
        }
    }
    out
}

fn build_anthropic_messages(history: &[Message]) -> Vec<Value> {
    let mut merged: Vec<(String, Vec<Value>)> = Vec::new();
    for m in history {
        let role = match m.role.as_str() {
            "assistant" => "assistant",
            _ => "user",
        };
        let content = anthropic_content(role, &m.blocks);
        if content.is_empty() {
            continue;
        }
        if let Some(last) = merged.last_mut() {
            if last.0 == role {
                last.1.extend(content);
                continue;
            }
        }
        merged.push((role.to_string(), content));
    }
    merged
        .into_iter()
        .map(|(role, content)| json!({"role": role, "content": content}))
        .collect()
}

fn openai_user_content(blocks: &[Block]) -> Result<Value> {
    let mut text = String::new();
    let mut images: Vec<Value> = Vec::new();
    for b in blocks {
        match b {
            Block::Text { text: t, .. } => {
                if !t.is_empty() {
                    if !text.is_empty() {
                        text.push_str("\n\n");
                    }
                    text.push_str(t);
                }
            }
            Block::Attachment { name, mime, text: t, data } => {
                if let (Some(data), true) = (data, is_image_mime(mime)) {
                    images.push(json!({"type": "image_url", "image_url": {"url": format!("data:{mime};base64,{data}")}}));
                } else if let Some(t) = t {
                    if !text.is_empty() {
                        text.push_str("\n\n");
                    }
                    text.push_str(&format!("<attachment name=\"{name}\" mime=\"{mime}\">\n{t}\n</attachment>"));
                } else if let (Some(_), true) = (data, mime == "application/pdf") {
                    text.push_str(&format!("\n[PDF attachment: {name} — PDF input is only supported on Anthropic endpoints]\n"));
                }
            }
            _ => {}
        }
    }
    if images.is_empty() {
        Ok(Value::String(text))
    } else {
        let mut parts = Vec::new();
        if !text.is_empty() {
            parts.push(json!({"type": "text", "text": text}));
        }
        parts.extend(images);
        Ok(Value::Array(parts))
    }
}

fn build_openai_messages(system: &str, history: &[Message]) -> Result<Vec<Value>> {
    let mut msgs = Vec::new();
    if !system.trim().is_empty() {
        msgs.push(json!({"role": "system", "content": system}));
    }
    for m in history {
        match m.role.as_str() {
            "assistant" => {
                let mut text = String::new();
                let mut tool_calls = Vec::new();
                for b in &m.blocks {
                    match b {
                        Block::Text { text: t, .. } => {
                            if !t.is_empty() {
                                if !text.is_empty() {
                                    text.push('\n');
                                }
                                text.push_str(t);
                            }
                        }
                        Block::ToolUse { id, name, input } => {
                            tool_calls.push(json!({
                                "id": id,
                                "type": "function",
                                "function": {"name": name, "arguments": serde_json::to_string(input).unwrap_or_else(|_| "{}".into())}
                            }));
                        }
                        _ => {}
                    }
                }
                if text.is_empty() && tool_calls.is_empty() {
                    continue;
                }
                let mut obj = json!({"role": "assistant", "content": if text.is_empty() && !tool_calls.is_empty() { Value::Null } else { Value::String(text) }});
                if !tool_calls.is_empty() {
                    obj["tool_calls"] = Value::Array(tool_calls);
                }
                msgs.push(obj);
            }
            "tool" => {
                // OpenAI's tool message content is text-only. Emit all tool
                // messages first (so tool_call_ids stay contiguous), then a
                // follow-up user message carrying any images returned by tools
                // (for example computer-use screenshots on vision models).
                let mut tool_images: Vec<Value> = Vec::new();
                let mut image_count = 0usize;
                for b in &m.blocks {
                    if let Block::ToolResult { tool_use_id, content, images, .. } = b {
                        msgs.push(json!({
                            "role": "tool",
                            "tool_call_id": tool_use_id,
                            "content": content
                        }));
                        for img in images {
                            image_count += 1;
                            tool_images.push(json!({
                                "type": "image_url",
                                "image_url": {"url": format!("data:{};base64,{}", img.media_type, img.data)}
                            }));
                        }
                    }
                }
                if !tool_images.is_empty() {
                    let mut parts = vec![json!({
                        "type": "text",
                        "text": format!("Image(s) returned by the preceding tool call(s): {image_count} image(s).")
                    })];
                    parts.extend(tool_images);
                    msgs.push(json!({"role": "user", "content": parts}));
                }
                // A tool message that also contains text would have nowhere to go in OpenAI's schema; skip it.
            }
            _ => {
                let content = openai_user_content(&m.blocks)?;
                let is_empty = match &content {
                    Value::String(s) => s.is_empty(),
                    Value::Array(a) => a.is_empty(),
                    _ => false,
                };
                if !is_empty {
                    msgs.push(json!({"role": "user", "content": content}));
                }
            }
        }
    }
    Ok(msgs)
}

// ---------------------------------------------------------------------------
// Entry point
// ---------------------------------------------------------------------------

pub async fn stream_turn(
    client: &reqwest::Client,
    endpoint: &Endpoint,
    model: &str,
    system: &str,
    history: &[Message],
    tools: &[ProviderTool],
    thinking: bool,
    effort: &str,
    cancel: Arc<AtomicBool>,
    on_event: &(dyn Fn(ProviderEvent) + Send + Sync),
) -> Result<TurnResult> {
    if cancel.load(Ordering::SeqCst) {
        return Ok(TurnResult { blocks: Vec::new(), stop_reason: "cancelled".into(), usage: json!({}) });
    }
    match endpoint.provider.as_str() {
        "anthropic" => {
            if endpoint.api_key.trim().is_empty() && is_official_anthropic(&endpoint.base_url) {
                bail!("No API key configured for endpoint '{}'. Add one in Settings → Endpoints.", endpoint.name);
            }
            stream_anthropic(client, endpoint, model, system, history, tools, thinking, effort, &cancel, on_event).await
        }
        "openai" => {
            if endpoint.api_key.trim().is_empty() && is_official_openai(&endpoint.base_url) {
                bail!("No API key configured for endpoint '{}'. Add one in Settings → Endpoints.", endpoint.name);
            }
            stream_openai(client, endpoint, model, system, history, tools, thinking, effort, &cancel, on_event).await
        }
        other => bail!("Unsupported endpoint provider: {other}"),
    }
}

fn apply_headers(mut req: reqwest::RequestBuilder, endpoint: &Endpoint) -> reqwest::RequestBuilder {
    for (k, v) in &endpoint.headers {
        if !k.trim().is_empty() && !v.trim().is_empty() {
            req = req.header(k, v);
        }
    }
    req
}

// ---------------------------------------------------------------------------
// Anthropic Messages API
// ---------------------------------------------------------------------------

#[derive(Clone, Debug)]
enum Partial {
    Text(String),
    Thinking { text: String, signature: String },
    Tool { id: String, name: String, json: String, started: bool },
}

impl Partial {
    fn kind(&self) -> &'static str {
        match self {
            Partial::Text(_) => "text",
            Partial::Thinking { .. } => "thinking",
            Partial::Tool { .. } => "tool_use",
        }
    }
    fn finish(self) -> Block {
        match self {
            Partial::Text(t) => Block::Text { text: t, name: None },
            Partial::Thinking { text, signature } => Block::Thinking {
                thinking: text,
                signature: if signature.is_empty() { None } else { Some(signature) },
            },
            Partial::Tool { id, name, json, .. } => {
                let input = if json.trim().is_empty() {
                    json!({})
                } else {
                    serde_json::from_str(&json).unwrap_or_else(|_| json!({"__raw_arguments": json}))
                };
                Block::ToolUse { id, name, input }
            }
        }
    }
}

async fn stream_anthropic(
    client: &reqwest::Client,
    endpoint: &Endpoint,
    model: &str,
    system: &str,
    history: &[Message],
    tools: &[ProviderTool],
    thinking: bool,
    effort: &str,
    cancel: &Arc<AtomicBool>,
    on_event: &(dyn Fn(ProviderEvent) + Send + Sync),
) -> Result<TurnResult> {
    let url = anthropic_url(&endpoint.base_url);
    let messages = build_anthropic_messages(history);
    if messages.is_empty() {
        bail!("No messages to send");
    }
    let mut body = json!({
        "model": model,
        "stream": true,
        "messages": messages,
    });
    if !system.trim().is_empty() {
        body["system"] = Value::String(system.to_string());
    }
    if !tools.is_empty() {
        let arr: Vec<Value> = tools
            .iter()
            .map(|t| json!({"name": t.name, "description": t.description, "input_schema": t.input_schema}))
            .collect();
        body["tools"] = Value::Array(arr);
    }
    if thinking {
        let budget = budget_for_effort(effort);
        body["thinking"] = json!({"type": "enabled", "budget_tokens": budget});
        body["max_tokens"] = json!(budget + 8192);
    } else {
        body["max_tokens"] = json!(8192);
    }

    let req = apply_headers(
        client
            .post(&url)
            .header("x-api-key", endpoint.api_key.trim())
            .header("anthropic-version", "2023-06-01")
            .header("content-type", "application/json")
            .header("accept", "text/event-stream"),
        endpoint,
    )
    .json(&body);

    let resp = req.send().await.map_err(|e| anyhow!("Could not reach endpoint '{}': {e}", endpoint.name))?;
    let status = resp.status();
    let content_type = resp
        .headers()
        .get("content-type")
        .and_then(|v| v.to_str().ok())
        .unwrap_or("")
        .to_lowercase();
    if !status.is_success() {
        let text = resp.text().await.unwrap_or_default();
        bail!("Anthropic API error ({}): {}", status.as_u16(), extract_error_message(&text));
    }
    if !content_type.contains("text/event-stream") {
        // Some proxies ignore stream=true and return a single JSON response.
        let text = resp.text().await.unwrap_or_default();
        return parse_anthropic_non_stream(&text, on_event);
    }

    let mut partials: HashMap<usize, Partial> = HashMap::new();
    let mut finished: HashMap<usize, Block> = HashMap::new();
    let mut order: Vec<usize> = Vec::new();
    let mut stop_reason = String::new();
    let mut usage = json!({});
    let mut stream = resp.bytes_stream();
    let mut buf = String::new();
    let mut data_lines: Vec<String> = Vec::new();

    // Process one SSE event's data payload.
    let handle_data = |data: &str,
                           partials: &mut HashMap<usize, Partial>,
                           finished: &mut HashMap<usize, Block>,
                           order: &mut Vec<usize>,
                           stop_reason: &mut String,
                           usage: &mut Value|
     -> Result<bool> {
        if data.trim().is_empty() || data.trim() == "[DONE]" {
            return Ok(false);
        }
        let v: Value = match serde_json::from_str(data) {
            Ok(v) => v,
            Err(_) => return Ok(false),
        };
        match v.get("type").and_then(|t| t.as_str()).unwrap_or("") {
            "message_start" => {
                if let Some(u) = v.pointer("/message/usage") {
                    *usage = u.clone();
                }
            }
            "content_block_start" => {
                let index = v.get("index").and_then(|i| i.as_u64()).unwrap_or(0) as usize;
                let cb = v.get("content_block").cloned().unwrap_or(Value::Null);
                let kind = cb.get("type").and_then(|t| t.as_str()).unwrap_or("text");
                let partial = match kind {
                    "thinking" => Partial::Thinking { text: String::new(), signature: String::new() },
                    "tool_use" => Partial::Tool {
                        id: cb.get("id").and_then(|s| s.as_str()).unwrap_or("").to_string(),
                        name: cb.get("name").and_then(|s| s.as_str()).unwrap_or("").to_string(),
                        json: String::new(),
                        started: false,
                    },
                    _ => Partial::Text(String::new()),
                };
                if !partials.contains_key(&index) {
                    order.push(index);
                }
                let kind = partial.kind().to_string();
                partials.insert(index, partial);
                on_event(ProviderEvent::BlockStart { index, kind: kind.clone() });
                if kind == "tool_use" {
                    if let Some(Partial::Tool { id, name, started, .. }) = partials.get_mut(&index) {
                        on_event(ProviderEvent::ToolStart { index, id: id.clone(), name: name.clone() });
                        *started = true;
                    }
                }
            }
            "content_block_delta" => {
                let index = v.get("index").and_then(|i| i.as_u64()).unwrap_or(0) as usize;
                let delta = v.get("delta").cloned().unwrap_or(Value::Null);
                match delta.get("type").and_then(|t| t.as_str()).unwrap_or("") {
                    "text_delta" => {
                        let text = delta.get("text").and_then(|t| t.as_str()).unwrap_or("").to_string();
                        if let Some(p) = partials.get_mut(&index) {
                            if let Partial::Text(buf) = p {
                                buf.push_str(&text);
                            }
                        }
                        on_event(ProviderEvent::TextDelta { index, text });
                    }
                    "thinking_delta" => {
                        let t = delta.get("thinking").and_then(|t| t.as_str()).unwrap_or("").to_string();
                        if let Some(Partial::Thinking { text, .. }) = partials.get_mut(&index) {
                            text.push_str(&t);
                        }
                        on_event(ProviderEvent::ThinkingDelta { index, thinking: t });
                    }
                    "signature_delta" => {
                        let sig = delta.get("signature").and_then(|t| t.as_str()).unwrap_or("").to_string();
                        if let Some(Partial::Thinking { signature, .. }) = partials.get_mut(&index) {
                            signature.push_str(&sig);
                        }
                    }
                    "input_json_delta" => {
                        let pj = delta.get("partial_json").and_then(|t| t.as_str()).unwrap_or("").to_string();
                        if let Some(Partial::Tool { json, .. }) = partials.get_mut(&index) {
                            json.push_str(&pj);
                        }
                        on_event(ProviderEvent::ToolDelta { index, partial_json: pj });
                    }
                    _ => {}
                }
            }
            "content_block_stop" => {
                let index = v.get("index").and_then(|i| i.as_u64()).unwrap_or(0) as usize;
                if let Some(p) = partials.remove(&index) {
                    let block = p.finish();
                    on_event(ProviderEvent::BlockDone { index, block: block.clone() });
                    finished.insert(index, block);
                }
            }
            "message_delta" => {
                if let Some(sr) = v.pointer("/delta/stop_reason").and_then(|s| s.as_str()) {
                    *stop_reason = sr.to_string();
                }
                if let Some(u) = v.get("usage") {
                    if let Some(obj) = usage.as_object_mut() {
                        if let Some(o) = u.as_object() {
                            for (k, val) in o {
                                obj.insert(k.clone(), val.clone());
                            }
                        }
                    } else {
                        *usage = u.clone();
                    }
                }
            }
            "error" => {
                let msg = v
                    .pointer("/error/message")
                    .and_then(|m| m.as_str())
                    .unwrap_or("Anthropic stream error")
                    .to_string();
                bail!("Anthropic API error: {msg}");
            }
            _ => {}
        }
        Ok(false)
    };

    let mut cancelled = false;
    loop {
        if cancel.load(Ordering::SeqCst) {
            cancelled = true;
            break;
        }
        let next = tokio::select! {
            next = stream.next() => next,
            _ = tokio::time::sleep(Duration::from_millis(25)) => continue,
        };
        let Some(chunk) = next else { break };
        let chunk = chunk.map_err(|e| anyhow!("Stream error: {e}"))?;
        buf.push_str(&String::from_utf8_lossy(&chunk));
        while let Some(pos) = buf.find('\n') {
            let raw_line = buf[..pos].trim_end_matches('\r').to_string();
            buf.drain(..=pos);
            if raw_line.trim().is_empty() {
                if !data_lines.is_empty() {
                    let data = data_lines.join("\n");
                    data_lines.clear();
                    handle_data(&data, &mut partials, &mut finished, &mut order, &mut stop_reason, &mut usage)?;
                }
                continue;
            }
            if let Some(rest) = raw_line.strip_prefix("data:") {
                data_lines.push(rest.trim_start().to_string());
            }
        }
        if cancel.load(Ordering::SeqCst) {
            cancelled = true;
            break;
        }
    }
    if !data_lines.is_empty() {
        let data = data_lines.join("\n");
        handle_data(&data, &mut partials, &mut finished, &mut order, &mut stop_reason, &mut usage)?;
    }
    // Finalize any blocks that never received a stop event.
    order.sort_unstable();
    for index in order.clone() {
        if let Some(p) = partials.remove(&index) {
            let block = p.finish();
            on_event(ProviderEvent::BlockDone { index, block: block.clone() });
            finished.insert(index, block);
        }
    }
    let blocks: Vec<Block> = order.iter().filter_map(|i| finished.get(i).cloned()).collect();
    if cancelled {
        return Ok(TurnResult { blocks, stop_reason: "cancelled".into(), usage });
    }
    if blocks.is_empty() && stop_reason.is_empty() {
        bail!("The endpoint returned an empty response. Check the model name and endpoint URL.");
    }
    if stop_reason.is_empty() {
        let has_tool = blocks.iter().any(|b| matches!(b, Block::ToolUse { .. }));
        stop_reason = if has_tool { "tool_use".into() } else { "end_turn".into() };
    }
    Ok(TurnResult { blocks, stop_reason, usage })
}

fn parse_anthropic_non_stream(text: &str, on_event: &(dyn Fn(ProviderEvent) + Send + Sync)) -> Result<TurnResult> {
    let v: Value = serde_json::from_str(text).map_err(|e| anyhow!("Invalid JSON from Anthropic endpoint: {e}"))?;
    if let Some(err) = v.get("error") {
        let msg = err.get("message").and_then(|m| m.as_str()).unwrap_or("Anthropic API error");
        bail!("Anthropic API error: {msg}");
    }
    let mut blocks = Vec::new();
    for cb in v.get("content").and_then(|c| c.as_array()).cloned().unwrap_or_default() {
        let kind = cb.get("type").and_then(|t| t.as_str()).unwrap_or("text");
        let block = match kind {
            "thinking" => Block::Thinking {
                thinking: cb.get("thinking").and_then(|t| t.as_str()).unwrap_or("").to_string(),
                signature: cb.get("signature").and_then(|t| t.as_str()).map(|s| s.to_string()),
            },
            "tool_use" => Block::ToolUse {
                id: cb.get("id").and_then(|t| t.as_str()).unwrap_or("").to_string(),
                name: cb.get("name").and_then(|t| t.as_str()).unwrap_or("").to_string(),
                input: cb.get("input").cloned().unwrap_or_else(|| json!({})),
            },
            _ => Block::Text {
                text: cb.get("text").and_then(|t| t.as_str()).unwrap_or("").to_string(),
                name: None,
            },
        };
        let idx = blocks.len();
        emit_block_full(idx, &block, on_event);
        blocks.push(block);
    }
    Ok(TurnResult {
        blocks,
        stop_reason: v.get("stop_reason").and_then(|s| s.as_str()).unwrap_or("end_turn").to_string(),
        usage: v.get("usage").cloned().unwrap_or_else(|| json!({})),
    })
}

fn emit_block_full(index: usize, block: &Block, on_event: &(dyn Fn(ProviderEvent) + Send + Sync)) {
    match block {
        Block::Text { text, .. } => {
            on_event(ProviderEvent::BlockStart { index, kind: "text".into() });
            if !text.is_empty() {
                on_event(ProviderEvent::TextDelta { index, text: text.clone() });
            }
        }
        Block::Thinking { thinking, .. } => {
            on_event(ProviderEvent::BlockStart { index, kind: "thinking".into() });
            if !thinking.is_empty() {
                on_event(ProviderEvent::ThinkingDelta { index, thinking: thinking.clone() });
            }
        }
        Block::ToolUse { id, name, input } => {
            on_event(ProviderEvent::BlockStart { index, kind: "tool_use".into() });
            on_event(ProviderEvent::ToolStart { index, id: id.clone(), name: name.clone() });
            on_event(ProviderEvent::ToolDelta { index, partial_json: input.to_string() });
        }
        _ => {}
    }
    on_event(ProviderEvent::BlockDone { index, block: block.clone() });
}

// ---------------------------------------------------------------------------
// OpenAI Chat Completions (and compatible servers)
// ---------------------------------------------------------------------------

struct OaBuilder {
    blocks: Vec<Partial>,
    tool_map: HashMap<u64, usize>,
    text_idx: Option<usize>,
    thinking_idx: Option<usize>,
}

impl OaBuilder {
    fn new() -> Self {
        Self { blocks: Vec::new(), tool_map: HashMap::new(), text_idx: None, thinking_idx: None }
    }

    fn push(&mut self, p: Partial, index: usize, on_event: &(dyn Fn(ProviderEvent) + Send + Sync)) {
        self.blocks.push(p);
        on_event(ProviderEvent::BlockStart { index, kind: self.blocks[index].kind().to_string() });
    }

    fn finalize(self, on_event: &(dyn Fn(ProviderEvent) + Send + Sync)) -> Vec<Block> {
        let mut out = Vec::new();
        for (index, p) in self.blocks.into_iter().enumerate() {
            if let Partial::Tool { id, name, json, started } = &p {
                if !*started {
                    on_event(ProviderEvent::ToolStart { index, id: id.clone(), name: name.clone() });
                }
                if !json.is_empty() {
                    on_event(ProviderEvent::ToolDelta { index, partial_json: json.clone() });
                }
            }
            let block = p.finish();
            on_event(ProviderEvent::BlockDone { index, block: block.clone() });
            out.push(block);
        }
        out
    }
}

fn map_openai_finish(reason: &str) -> String {
    match reason {
        "tool_calls" | "function_call" => "tool_use".into(),
        "length" => "max_tokens".into(),
        "stop" => "end_turn".into(),
        other if other.is_empty() => String::new(),
        other => other.to_string(),
    }
}

async fn stream_openai(
    client: &reqwest::Client,
    endpoint: &Endpoint,
    model: &str,
    system: &str,
    history: &[Message],
    tools: &[ProviderTool],
    thinking: bool,
    effort: &str,
    cancel: &Arc<AtomicBool>,
    on_event: &(dyn Fn(ProviderEvent) + Send + Sync),
) -> Result<TurnResult> {
    let url = openai_chat_url(&endpoint.base_url);
    let messages = build_openai_messages(system, history)?;
    let mut body = json!({
        "model": model,
        "stream": true,
        "messages": messages,
    });
    if !tools.is_empty() {
        let arr: Vec<Value> = tools
            .iter()
            .map(|t| {
                json!({
                    "type": "function",
                    "function": {"name": t.name, "description": t.description, "parameters": t.input_schema}
                })
            })
            .collect();
        body["tools"] = Value::Array(arr);
        body["tool_choice"] = Value::String("auto".into());
    }
    if is_official_openai(&endpoint.base_url) {
        body["stream_options"] = json!({"include_usage": true});
    }
    if thinking {
        let lower = model.to_lowercase();
        let reasoning_model = lower.starts_with("gpt-5") || lower.starts_with("o1") || lower.starts_with("o3") || lower.starts_with("o4");
        if reasoning_model {
            let mapped = match effort {
                "low" => "low",
                "medium" => "medium",
                "high" | "xhigh" | "max" => "high",
                _ => "medium",
            };
            body["reasoning_effort"] = Value::String(mapped.into());
        }
    }

    let req = apply_headers(
        client
            .post(&url)
            .header("content-type", "application/json")
            .header("accept", "text/event-stream"),
        endpoint,
    );
    let req = if endpoint.api_key.trim().is_empty() {
        req
    } else {
        req.header("authorization", format!("Bearer {}", endpoint.api_key.trim()))
    };
    let resp = req.json(&body).send().await.map_err(|e| anyhow!("Could not reach endpoint '{}': {e}", endpoint.name))?;
    let status = resp.status();
    let content_type = resp
        .headers()
        .get("content-type")
        .and_then(|v| v.to_str().ok())
        .unwrap_or("")
        .to_lowercase();
    if !status.is_success() {
        let text = resp.text().await.unwrap_or_default();
        bail!("OpenAI API error ({}): {}", status.as_u16(), extract_error_message(&text));
    }
    if !content_type.contains("text/event-stream") {
        let text = resp.text().await.unwrap_or_default();
        return parse_openai_non_stream(&text, on_event);
    }

    let mut builder = OaBuilder::new();
    let mut stop_reason = String::new();
    let mut usage = json!({});
    let mut stream = resp.bytes_stream();
    let mut buf = String::new();

    let handle_chunk = |v: &Value, builder: &mut OaBuilder, stop_reason: &mut String, usage: &mut Value| -> Result<()> {
        if let Some(u) = v.get("usage").filter(|u| !u.is_null()) {
            *usage = u.clone();
        }
        if let Some(err) = v.get("error") {
            let msg = err
                .get("message")
                .and_then(|m| m.as_str())
                .or_else(|| err.as_str())
                .unwrap_or("OpenAI stream error");
            bail!("OpenAI API error: {msg}");
        }
        let Some(choice) = v.pointer("/choices/0") else {
            return Ok(());
        };
        if let Some(fr) = choice.get("finish_reason").and_then(|f| f.as_str()) {
            if !fr.is_empty() {
                *stop_reason = map_openai_finish(fr);
            }
        }
        let Some(delta) = choice.get("delta") else {
            return Ok(());
        };
        // Reasoning content (several OpenAI-compatible providers use different field names).
        let reasoning = delta
            .get("reasoning_content")
            .and_then(|r| r.as_str())
            .or_else(|| delta.get("reasoning").and_then(|r| r.as_str()))
            .unwrap_or("");
        if !reasoning.is_empty() {
            if builder.thinking_idx.is_none() {
                let index = builder.blocks.len();
                builder.push(Partial::Thinking { text: String::new(), signature: String::new() }, index, on_event);
                builder.thinking_idx = Some(index);
            }
            let index = builder.thinking_idx.unwrap();
            if let Partial::Thinking { text, .. } = &mut builder.blocks[index] {
                text.push_str(reasoning);
            }
            on_event(ProviderEvent::ThinkingDelta { index, thinking: reasoning.to_string() });
        }
        let content = match delta.get("content") {
            Some(Value::String(s)) => s.clone(),
            Some(Value::Array(parts)) => parts
                .iter()
                .filter_map(|p| p.get("text").and_then(|t| t.as_str()))
                .collect::<Vec<_>>()
                .join(""),
            _ => String::new(),
        };
        if !content.is_empty() {
            if builder.text_idx.is_none() {
                let index = builder.blocks.len();
                builder.push(Partial::Text(String::new()), index, on_event);
                builder.text_idx = Some(index);
            }
            let index = builder.text_idx.unwrap();
            if let Partial::Text(t) = &mut builder.blocks[index] {
                t.push_str(&content);
            }
            on_event(ProviderEvent::TextDelta { index, text: content });
        }
        if let Some(tcs) = delta.get("tool_calls").and_then(|t| t.as_array()) {
            for tc in tcs {
                let tc_index = tc.get("index").and_then(|i| i.as_u64()).unwrap_or(0);
                let block_index = match builder.tool_map.get(&tc_index) {
                    Some(i) => *i,
                    None => {
                        let id = tc.get("id").and_then(|i| i.as_str()).unwrap_or("").to_string();
                        let name = tc.pointer("/function/name").and_then(|n| n.as_str()).unwrap_or("").to_string();
                        let index = builder.blocks.len();
                        builder.push(
                            Partial::Tool { id, name: name.clone(), json: String::new(), started: false },
                            index,
                            on_event,
                        );
                        builder.tool_map.insert(tc_index, index);
                        index
                    }
                };
                let mut start_event: Option<(String, String)> = None;
                let mut arg_delta = String::new();
                if let Some(Partial::Tool { id, name, json, started }) = builder.blocks.get_mut(block_index) {
                    if let Some(id2) = tc.get("id").and_then(|i| i.as_str()) {
                        if !id2.is_empty() && id.is_empty() {
                            *id = id2.to_string();
                        }
                    }
                    if let Some(n2) = tc.pointer("/function/name").and_then(|n| n.as_str()) {
                        if !n2.is_empty() && name.is_empty() {
                            *name = n2.to_string();
                        }
                    }
                    if !*started && !name.is_empty() {
                        *started = true;
                        start_event = Some((id.clone(), name.clone()));
                    }
                    if let Some(a) = tc.pointer("/function/arguments").and_then(|a| a.as_str()) {
                        arg_delta = a.to_string();
                        json.push_str(a);
                    }
                }
                if let Some((id, name)) = start_event {
                    on_event(ProviderEvent::ToolStart { index: block_index, id, name });
                }
                if !arg_delta.is_empty() {
                    on_event(ProviderEvent::ToolDelta { index: block_index, partial_json: arg_delta });
                }
            }
        }
        Ok(())
    };

    let mut cancelled = false;
    loop {
        if cancel.load(Ordering::SeqCst) {
            cancelled = true;
            break;
        }
        let next = tokio::select! {
            next = stream.next() => next,
            _ = tokio::time::sleep(Duration::from_millis(25)) => continue,
        };
        let Some(chunk) = next else { break };
        let chunk = chunk.map_err(|e| anyhow!("Stream error: {e}"))?;
        buf.push_str(&String::from_utf8_lossy(&chunk));
        while let Some(pos) = buf.find('\n') {
            let raw_line = buf[..pos].trim_end_matches('\r').to_string();
            buf.drain(..=pos);
            let line = raw_line.trim();
            if line.is_empty() || line.starts_with(':') {
                continue;
            }
            if let Some(rest) = line.strip_prefix("data:") {
                let data = rest.trim_start();
                if data.trim() == "[DONE]" {
                    continue;
                }
                if let Ok(v) = serde_json::from_str::<Value>(data) {
                    handle_chunk(&v, &mut builder, &mut stop_reason, &mut usage)?;
                }
            }
        }
        if cancel.load(Ordering::SeqCst) {
            cancelled = true;
            break;
        }
    }

    let blocks = builder.finalize(on_event);
    if cancelled {
        return Ok(TurnResult { blocks, stop_reason: "cancelled".into(), usage });
    }
    if blocks.is_empty() && stop_reason.is_empty() {
        bail!("The endpoint returned an empty response. Check the model name and endpoint URL.");
    }
    if stop_reason.is_empty() {
        let has_tool = blocks.iter().any(|b| matches!(b, Block::ToolUse { .. }));
        stop_reason = if has_tool { "tool_use".into() } else { "end_turn".into() };
    }
    Ok(TurnResult { blocks, stop_reason, usage })
}

fn parse_openai_non_stream(text: &str, on_event: &(dyn Fn(ProviderEvent) + Send + Sync)) -> Result<TurnResult> {
    let v: Value = serde_json::from_str(text).map_err(|e| anyhow!("Invalid JSON from OpenAI endpoint: {e}"))?;
    if let Some(err) = v.get("error") {
        let msg = err.get("message").and_then(|m| m.as_str()).unwrap_or("OpenAI API error");
        bail!("OpenAI API error: {msg}");
    }
    let choice = v.pointer("/choices/0").ok_or_else(|| anyhow!("Endpoint response has no choices: {}", extract_error_message(text)))?;
    let msg = choice.get("message").cloned().unwrap_or(Value::Null);
    let mut blocks = Vec::new();
    let reasoning = msg
        .get("reasoning_content")
        .and_then(|r| r.as_str())
        .or_else(|| msg.get("reasoning").and_then(|r| r.as_str()));
    if let Some(r) = reasoning.filter(|r| !r.is_empty()) {
        let block = Block::Thinking { thinking: r.to_string(), signature: None };
        emit_block_full(blocks.len(), &block, on_event);
        blocks.push(block);
    }
    let content = match msg.get("content") {
        Some(Value::String(s)) => s.clone(),
        Some(Value::Array(parts)) => parts
            .iter()
            .filter_map(|p| p.get("text").and_then(|t| t.as_str()))
            .collect::<Vec<_>>()
            .join(""),
        _ => String::new(),
    };
    if !content.is_empty() {
        let block = Block::Text { text: content, name: None };
        emit_block_full(blocks.len(), &block, on_event);
        blocks.push(block);
    }
    for tc in msg.get("tool_calls").and_then(|t| t.as_array()).cloned().unwrap_or_default() {
        let args = tc.pointer("/function/arguments").and_then(|a| a.as_str()).unwrap_or("{}");
        let input = serde_json::from_str(args).unwrap_or_else(|_| json!({"__raw_arguments": args}));
        let block = Block::ToolUse {
            id: tc.get("id").and_then(|i| i.as_str()).unwrap_or("").to_string(),
            name: tc.pointer("/function/name").and_then(|n| n.as_str()).unwrap_or("").to_string(),
            input,
        };
        emit_block_full(blocks.len(), &block, on_event);
        blocks.push(block);
    }
    Ok(TurnResult {
        blocks,
        stop_reason: map_openai_finish(choice.get("finish_reason").and_then(|f| f.as_str()).unwrap_or("stop")),
        usage: v.get("usage").cloned().unwrap_or_else(|| json!({})),
    })
}

// ---------------------------------------------------------------------------
// Remote model discovery & connection test
// ---------------------------------------------------------------------------

pub async fn fetch_remote_models(client: &reqwest::Client, endpoint: &Endpoint) -> Result<Vec<String>> {
    let base = endpoint.base_url.trim().trim_end_matches('/');
    match endpoint.provider.as_str() {
        "anthropic" => {
            let url = if base.ends_with("/v1") { format!("{base}/models?limit=100") } else { format!("{base}/v1/models?limit=100") };
            let req = apply_headers(
                client
                    .get(&url)
                    .header("x-api-key", endpoint.api_key.trim())
                    .header("anthropic-version", "2023-06-01")
                    .timeout(Duration::from_secs(25)),
                endpoint,
            );
            let resp = req.send().await.map_err(|e| anyhow!("Could not reach endpoint '{}': {e}", endpoint.name))?;
            let status = resp.status();
            let text = resp.text().await.unwrap_or_default();
            if !status.is_success() {
                bail!("Anthropic API error ({}): {}", status.as_u16(), extract_error_message(&text));
            }
            let v: Value = serde_json::from_str(&text)?;
            let mut models: Vec<String> = v
                .get("data")
                .and_then(|d| d.as_array())
                .map(|arr| arr.iter().filter_map(|m| m.get("id").and_then(|i| i.as_str()).map(|s| s.to_string())).collect())
                .unwrap_or_default();
            models.sort();
            Ok(models)
        }
        "openai" => {
            let url = if base.ends_with("/v1") { format!("{base}/models") } else { format!("{base}/v1/models") };
            let mut req = apply_headers(client.get(&url).timeout(Duration::from_secs(25)), endpoint);
            if !endpoint.api_key.trim().is_empty() {
                req = req.header("authorization", format!("Bearer {}", endpoint.api_key.trim()));
            }
            let resp = req.send().await.map_err(|e| anyhow!("Could not reach endpoint '{}': {e}", endpoint.name))?;
            let status = resp.status();
            let text = resp.text().await.unwrap_or_default();
            if !status.is_success() {
                bail!("OpenAI API error ({}): {}", status.as_u16(), extract_error_message(&text));
            }
            let v: Value = serde_json::from_str(&text)?;
            let mut models: Vec<String> = v
                .get("data")
                .and_then(|d| d.as_array())
                .map(|arr| arr.iter().filter_map(|m| m.get("id").and_then(|i| i.as_str()).map(|s| s.to_string())).collect())
                .unwrap_or_default();
            models.sort();
            Ok(models)
        }
        other => bail!("Unsupported provider: {other}"),
    }
}

pub fn endpoint_url_for_test(endpoint: &Endpoint) -> String {
    match endpoint.provider.as_str() {
        "anthropic" => anthropic_url(&endpoint.base_url),
        _ => openai_chat_url(&endpoint.base_url),
    }
}

pub fn _unused_endpoint_url(base: &str, suffix: &str) -> String {
    endpoint_url(base, suffix)
}
