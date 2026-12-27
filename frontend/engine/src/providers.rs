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

fn configured_max_tokens() -> Option<u32> {
    std::env::var("CLAUDE_CLONE_MAX_TOKENS")
        .ok()
        .and_then(|raw| raw.trim().parse::<u32>().ok())
        .map(|v| v.clamp(256, 128_000))
}

fn is_openai_reasoning_model(model: &str) -> bool {
    let lower_full = model.trim().to_lowercase();
    let lower = lower_full.rsplit('/').next().unwrap_or(&lower_full);
    if lower.starts_with("gpt-5") || lower.starts_with("gpt-6") {
        return true;
    }
    let mut chars = lower.chars();
    matches!(chars.next(), Some('o')) && chars.next().map(|c| c.is_ascii_digit()).unwrap_or(false)
}

fn anthropic_beta_from_env() -> Option<String> {
    std::env::var("CLAUDE_CLONE_ANTHROPIC_BETA")
        .ok()
        .map(|s| s.trim().to_string())
        .filter(|s| !s.is_empty())
}

fn extract_error_message(body: &str) -> String {
    if let Ok(v) = serde_json::from_str::<Value>(body) {
        if let Some(msg) = v
            .pointer("/error/message")
            .or_else(|| v.pointer("/error/error/message"))
            .and_then(|m| m.as_str())
        {
            if !msg.trim().is_empty() {
                let mut out = msg.to_string();
                if let Some(kind) = v
                    .pointer("/error/type")
                    .and_then(|t| t.as_str())
                    .filter(|s| !s.is_empty())
                {
                    out.push_str(&format!(" [{kind}]"));
                }
                return out.chars().take(700).collect();
            }
        }
        if let Some(obj) = v.get("error").and_then(|e| e.as_object()) {
            let msg = obj.get("message").and_then(|m| m.as_str()).unwrap_or("");
            let kind = obj.get("type").and_then(|t| t.as_str()).unwrap_or("");
            let code = obj
                .get("code")
                .and_then(|c| {
                    c.as_str()
                        .map(|s| s.to_string())
                        .or_else(|| c.as_u64().map(|n| n.to_string()))
                })
                .unwrap_or_default();
            let tag = [kind.to_string(), code]
                .into_iter()
                .filter(|s| !s.is_empty())
                .collect::<Vec<_>>()
                .join("/");
            if !msg.trim().is_empty() {
                let out = if tag.is_empty() {
                    msg.to_string()
                } else {
                    format!("{msg} [{tag}]")
                };
                return out.chars().take(700).collect();
            }
        }
        let candidates = [v.get("message"), v.get("detail"), v.pointer("/error")];
        for c in candidates.into_iter().flatten() {
            if let Some(s) = c.as_str() {
                if !s.trim().is_empty() {
                    return s.chars().take(700).collect();
                }
            }
        }
        if let Some(detail) = v.get("detail").and_then(|d| d.as_array()) {
            let parts: Vec<String> = detail
                .iter()
                .filter_map(|d| {
                    d.get("msg")
                        .and_then(|m| m.as_str())
                        .or_else(|| d.as_str())
                        .map(|s| s.to_string())
                })
                .collect();
            if !parts.is_empty() {
                return parts.join("; ").chars().take(700).collect();
            }
        }
    }
    body.chars().take(500).collect()
}

fn parse_retry_after(value: &str) -> Option<Duration> {
    let secs = value.trim().parse::<u64>().ok()?;
    Some(Duration::from_millis(secs.min(30) * 1000))
}

/// Send a request, retrying transient 429/5xx responses (and connect/timeout
/// failures) up to `max_retries` times with exponential backoff.
async fn send_with_retry<F>(make_request: F, max_retries: u32) -> std::result::Result<reqwest::Response, reqwest::Error>
where
    F: Fn() -> reqwest::RequestBuilder,
{
    let mut attempt: u32 = 0;
    loop {
        match make_request().send().await {
            Ok(resp) => {
                let status = resp.status();
                let transient = status == reqwest::StatusCode::TOO_MANY_REQUESTS || status.is_server_error();
                if transient && attempt < max_retries {
                    let retry_after = resp
                        .headers()
                        .get(reqwest::header::RETRY_AFTER)
                        .and_then(|v| v.to_str().ok())
                        .and_then(parse_retry_after);
                    let _ = resp.bytes().await;
                    let delay = retry_after.unwrap_or_else(|| Duration::from_millis(500 * (1u64 << attempt)));
                    tokio::time::sleep(delay).await;
                    attempt += 1;
                    continue;
                }
                return Ok(resp);
            }
            Err(e) => {
                let transient = e.is_timeout() || e.is_connect();
                if transient && attempt < max_retries {
                    let delay = Duration::from_millis(500 * (1u64 << attempt));
                    tokio::time::sleep(delay).await;
                    attempt += 1;
                    continue;
                }
                return Err(e);
            }
        }
    }
}

fn extract_model_ids(v: &Value) -> Vec<String> {
    let arr = if let Some(a) = v.as_array() {
        a
    } else if let Some(a) = v.get("data").and_then(|d| d.as_array()) {
        a
    } else if let Some(a) = v.get("models").and_then(|d| d.as_array()) {
        a
    } else {
        return Vec::new();
    };
    arr.iter()
        .filter_map(|item| {
            if let Some(s) = item.as_str() {
                return Some(s.trim().to_string()).filter(|s| !s.is_empty());
            }
            ["id", "name", "model"]
                .iter()
                .find_map(|k| item.get(*k).and_then(|v| v.as_str()))
                .map(|s| s.trim().to_string())
                .filter(|s| !s.is_empty())
        })
        .collect()
}

fn apply_anthropic_prompt_cache(body: &mut Value) {
    // System prompt is stable across turns; mark it as a cache breakpoint.
    if let Some(system) = body.get_mut("system") {
        if let Some(text) = system.as_str() {
            let text = text.to_string();
            *system = json!([{
                "type": "text",
                "text": text,
                "cache_control": {"type": "ephemeral"}
            }]);
        }
    }
    // Cache the tool definitions by marking the last tool block.
    if let Some(tools) = body.get_mut("tools").and_then(|t| t.as_array_mut()) {
        if let Some(last) = tools.last_mut().and_then(|t| t.as_object_mut()) {
            last.insert("cache_control".to_string(), json!({"type": "ephemeral"}));
        }
    }
    // Cache the conversation history up to the latest cacheable content block.
    if let Some(messages) = body.get_mut("messages").and_then(|m| m.as_array_mut()) {
        if let Some(last_msg) = messages.last_mut().and_then(|m| m.as_object_mut()) {
            if let Some(blocks) = last_msg.get_mut("content").and_then(|c| c.as_array_mut()) {
                if let Some(block) = blocks.iter_mut().rev().find(|b| {
                    matches!(
                        b.get("type").and_then(|t| t.as_str()),
                        Some("text") | Some("tool_result") | Some("image") | Some("document")
                    )
                }) {
                    if let Some(obj) = block.as_object_mut() {
                        obj.insert("cache_control".to_string(), json!({"type": "ephemeral"}));
                    }
                }
            }
        }
    }
}

fn value_to_args_string(v: &Value) -> String {
    match v {
        Value::String(s) => s.clone(),
        Value::Null => String::new(),
        other => other.to_string(),
    }
}

fn extract_reasoning_text(obj: &Value) -> Option<String> {
    for key in ["reasoning_content", "reasoning", "reasoning_text", "thinking"] {
        if let Some(v) = obj.get(key) {
            if let Some(s) = v.as_str() {
                if !s.is_empty() {
                    return Some(s.to_string());
                }
            } else if let Some(s) = v.get("content").and_then(value_to_text_content) {
                if !s.is_empty() {
                    return Some(s);
                }
            } else if let Some(s) = v.get("text").and_then(value_to_text_content) {
                if !s.is_empty() {
                    return Some(s);
                }
            } else if let Some(arr) = v.as_array() {
                let joined = arr
                    .iter()
                    .filter_map(|p| p.get("text").and_then(|t| t.as_str()))
                    .filter(|t| !t.is_empty())
                    .collect::<Vec<_>>()
                    .join("");
                if !joined.is_empty() {
                    return Some(joined);
                }
            }
        }
    }
    None
}

fn value_to_text_content(v: &Value) -> Option<String> {
    if let Some(s) = v.as_str() {
        return if s.is_empty() { None } else { Some(s.to_string()) };
    }
    let arr = v.as_array()?;
    let joined = arr
        .iter()
        .filter_map(|p| p.get("text").and_then(|t| t.as_str()).or_else(|| p.as_str()))
        .filter(|s| !s.is_empty())
        .collect::<Vec<_>>()
        .join("");
    if joined.is_empty() {
        None
    } else {
        Some(joined)
    }
}

#[derive(Debug, Clone)]
struct StreamSseEvent {
    event: Option<String>,
    data: String,
}

struct StreamSseParser {
    buf: String,
    data_lines: Vec<String>,
    event: Option<String>,
}

impl StreamSseParser {
    fn new() -> Self {
        Self {
            buf: String::new(),
            data_lines: Vec::new(),
            event: None,
        }
    }

    fn push_bytes(&mut self, bytes: &[u8]) -> Vec<StreamSseEvent> {
        self.buf.push_str(&String::from_utf8_lossy(bytes));
        self.drain(false)
    }

    fn finish(&mut self) -> Vec<StreamSseEvent> {
        self.drain(true)
    }

    fn drain(&mut self, eof: bool) -> Vec<StreamSseEvent> {
        let mut events = Vec::new();
        while let Some(pos) = self.buf.find('\n') {
            let line = self.buf[..pos].trim_end_matches('\r').to_string();
            self.buf.drain(..=pos);
            self.process_line(&line, &mut events);
        }
        if eof {
            if !self.buf.is_empty() {
                let line = std::mem::take(&mut self.buf);
                let line = line.trim_end_matches('\r').to_string();
                self.process_line(&line, &mut events);
            }
            self.dispatch(&mut events);
        }
        events
    }

    fn process_line(&mut self, line: &str, events: &mut Vec<StreamSseEvent>) {
        if line.is_empty() {
            self.dispatch(events);
            return;
        }
        if line.starts_with(':') {
            return;
        }
        let (field, value) = match line.find(':') {
            Some(idx) => (
                &line[..idx],
                line[idx + 1..].strip_prefix(' ').unwrap_or(&line[idx + 1..]),
            ),
            None => (line, ""),
        };
        match field {
            "data" => self.data_lines.push(value.to_string()),
            "event" => self.event = Some(value.to_string()),
            _ => {}
        }
    }

    fn dispatch(&mut self, events: &mut Vec<StreamSseEvent>) {
        let event = self.event.take();
        if self.data_lines.is_empty() && event.is_none() {
            return;
        }
        let data = self.data_lines.join("\n");
        self.data_lines.clear();
        events.push(StreamSseEvent { event, data });
    }
}

fn openai_responses_url(base: &str) -> String {
    let b = base.trim().trim_end_matches('/');
    if b.ends_with("/responses") {
        b.to_string()
    } else if b.ends_with("/v1") {
        format!("{b}/responses")
    } else {
        format!("{b}/v1/responses")
    }
}

fn anthropic_models_url(base: &str) -> String {
    let b = base.trim().trim_end_matches('/');
    if b.ends_with("/models") {
        b.to_string()
    } else if let Some(prefix) = b.strip_suffix("/messages") {
        if prefix.ends_with("/v1") {
            format!("{prefix}/models")
        } else {
            format!("{prefix}/v1/models")
        }
    } else if b.ends_with("/v1") {
        format!("{b}/models")
    } else {
        format!("{b}/v1/models")
    }
}

fn openai_models_url(base: &str) -> String {
    let b = base.trim().trim_end_matches('/');
    if b.ends_with("/models") {
        return b.to_string();
    }
    let root = b
        .strip_suffix("/chat/completions")
        .or_else(|| b.strip_suffix("/responses"))
        .unwrap_or(b);
    let last = root.rsplit('/').next().unwrap_or("");
    let looks_versioned = last.starts_with('v')
        && last[1..].chars().next().map(|c| c.is_ascii_digit()).unwrap_or(false);
    if looks_versioned {
        format!("{root}/models")
    } else {
        format!("{root}/v1/models")
    }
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
            if endpoint
                .base_url
                .trim()
                .trim_end_matches('/')
                .to_lowercase()
                .ends_with("/responses")
            {
                stream_openai_responses(client, endpoint, model, system, history, tools, thinking, effort, &cancel, on_event).await
            } else {
                stream_openai(client, endpoint, model, system, history, tools, thinking, effort, &cancel, on_event).await
            }
        }
        "openai-responses" | "openai_responses" | "responses" => {
            if endpoint.api_key.trim().is_empty() && is_official_openai(&endpoint.base_url) {
                bail!("No API key configured for endpoint '{}'. Add one in Settings → Endpoints.", endpoint.name);
            }
            stream_openai_responses(client, endpoint, model, system, history, tools, thinking, effort, &cancel, on_event).await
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
    let base_max_tokens = configured_max_tokens().unwrap_or(8192);
    if thinking {
        let budget = budget_for_effort(effort);
        // Anthropic requires max_tokens to be strictly greater than budget_tokens.
        let max_tokens = base_max_tokens.max(budget.saturating_add(1024)).min(128_000);
        body["thinking"] = json!({"type": "enabled", "budget_tokens": budget});
        body["max_tokens"] = json!(max_tokens);
    } else {
        body["max_tokens"] = json!(base_max_tokens);
    }
    apply_anthropic_prompt_cache(&mut body);

    let beta = anthropic_beta_from_env();
    let resp = send_with_retry(
        || {
            let mut req = client
                .post(&url)
                .header("x-api-key", endpoint.api_key.trim())
                .header("anthropic-version", "2023-06-01")
                .header("content-type", "application/json")
                .header("accept", "text/event-stream");
            if let Some(b) = &beta {
                req = req.header("anthropic-beta", b);
            }
            apply_headers(req, endpoint).json(&body)
        },
        2,
    )
    .await
    .map_err(|e| anyhow!("Could not reach endpoint '{}': {e}", endpoint.name))?;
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
    let mut parser = StreamSseParser::new();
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
        let events = parser.push_bytes(&chunk);
        for ev in &events {
            handle_data(&ev.data, &mut partials, &mut finished, &mut order, &mut stop_reason, &mut usage)?;
        }
        if cancel.load(Ordering::SeqCst) {
            cancelled = true;
            break;
        }
    }
    for ev in parser.finish() {
        handle_data(&ev.data, &mut partials, &mut finished, &mut order, &mut stop_reason, &mut usage)?;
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

#[allow(clippy::too_many_arguments)]
fn apply_openai_tool_delta(
    builder: &mut OaBuilder,
    tc_index: u64,
    id: Option<&str>,
    name: Option<&str>,
    arguments: Option<String>,
    on_event: &(dyn Fn(ProviderEvent) + Send + Sync),
) {
    let block_index = match builder.tool_map.get(&tc_index) {
        Some(i) => *i,
        None => {
            let index = builder.blocks.len();
            builder.push(
                Partial::Tool {
                    id: id.unwrap_or("").to_string(),
                    name: name.unwrap_or("").to_string(),
                    json: String::new(),
                    started: false,
                },
                index,
                on_event,
            );
            builder.tool_map.insert(tc_index, index);
            index
        }
    };
    let mut start_event: Option<(String, String)> = None;
    let mut arg_delta = String::new();
    if let Some(Partial::Tool { id: tid, name: tname, json, started }) = builder.blocks.get_mut(block_index) {
        if let Some(id2) = id {
            if !id2.is_empty() && tid.is_empty() {
                *tid = id2.to_string();
            }
        }
        if let Some(n2) = name {
            if !n2.is_empty() && tname.is_empty() {
                *tname = n2.to_string();
            }
        }
        if !*started && !tname.is_empty() {
            *started = true;
            start_event = Some((tid.clone(), tname.clone()));
        }
        if let Some(a) = arguments {
            if !a.is_empty() {
                json.push_str(&a);
                arg_delta = a;
            }
        }
    }
    if let Some((id, name)) = start_event {
        on_event(ProviderEvent::ToolStart { index: block_index, id, name });
    }
    if !arg_delta.is_empty() {
        on_event(ProviderEvent::ToolDelta { index: block_index, partial_json: arg_delta });
    }
}

fn openai_handle_chunk(
    v: &Value,
    builder: &mut OaBuilder,
    stop_reason: &mut String,
    usage: &mut Value,
    on_event: &(dyn Fn(ProviderEvent) + Send + Sync),
) -> Result<()> {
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
    if let Some(reasoning) = extract_reasoning_text(delta) {
        if builder.thinking_idx.is_none() {
            let index = builder.blocks.len();
            builder.push(
                Partial::Thinking { text: String::new(), signature: String::new() },
                index,
                on_event,
            );
            builder.thinking_idx = Some(index);
        }
        let index = builder.thinking_idx.unwrap();
        if let Partial::Thinking { text, .. } = &mut builder.blocks[index] {
            text.push_str(&reasoning);
        }
        on_event(ProviderEvent::ThinkingDelta { index, thinking: reasoning });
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
            let id = tc.get("id").and_then(|i| i.as_str());
            let name = tc.pointer("/function/name").and_then(|n| n.as_str());
            let args = tc.pointer("/function/arguments").map(value_to_args_string);
            apply_openai_tool_delta(builder, tc_index, id, name, args, on_event);
        }
    }
    // Legacy single function_call shape.
    if let Some(fc) = delta.get("function_call") {
        let name = fc.get("name").and_then(|n| n.as_str());
        let args = fc.get("arguments").map(value_to_args_string);
        let id = delta
            .get("function_call_id")
            .or_else(|| fc.get("id"))
            .and_then(|v| v.as_str());
        apply_openai_tool_delta(builder, u64::MAX - 1, id, name, args, on_event);
    }
    Ok(())
}

fn openai_process_sse_data(
    data: &str,
    event_name: &str,
    builder: &mut OaBuilder,
    stop_reason: &mut String,
    usage: &mut Value,
    on_event: &(dyn Fn(ProviderEvent) + Send + Sync),
    saw_done: &mut bool,
) -> Result<()> {
    let trimmed = data.trim();
    if trimmed.is_empty() {
        return Ok(());
    }
    if trimmed == "[DONE]" {
        *saw_done = true;
        return Ok(());
    }
    if event_name.eq_ignore_ascii_case("error") {
        let msg = match serde_json::from_str::<Value>(trimmed) {
            Ok(v) => extract_error_message(&v.to_string()),
            Err(_) => trimmed.chars().take(500).collect(),
        };
        bail!("OpenAI API error: {msg}");
    }
    match serde_json::from_str::<Value>(trimmed) {
        Ok(Value::Array(items)) => {
            for item in &items {
                openai_handle_chunk(item, builder, stop_reason, usage, on_event)?;
            }
        }
        Ok(v) => openai_handle_chunk(&v, builder, stop_reason, usage, on_event)?,
        Err(e) => {
            tracing::debug!(
                target: "providers::openai",
                "ignoring non-JSON SSE data ({e}): {}",
                trimmed.chars().take(200).collect::<String>()
            );
        }
    }
    Ok(())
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
    let reasoning_model = is_openai_reasoning_model(model);
    let max_tokens = configured_max_tokens();
    if reasoning_model {
        // GPT-5 / o-series reject `max_tokens` and require `max_completion_tokens`.
        let max = max_tokens.unwrap_or(8192);
        body["max_completion_tokens"] = json!(max);
        if thinking {
            let mapped = match effort {
                "low" => "low",
                "medium" => "medium",
                "high" | "xhigh" | "max" => "high",
                _ => "medium",
            };
            body["reasoning_effort"] = Value::String(mapped.into());
        }
    } else if let Some(max) = max_tokens {
        body["max_tokens"] = json!(max);
    }

    let resp = send_with_retry(
        || {
            let mut req = client
                .post(&url)
                .header("content-type", "application/json")
                .header("accept", "text/event-stream");
            if !endpoint.api_key.trim().is_empty() {
                req = req.header("authorization", format!("Bearer {}", endpoint.api_key.trim()));
            }
            apply_headers(req, endpoint).json(&body)
        },
        2,
    )
    .await
    .map_err(|e| anyhow!("Could not reach endpoint '{}': {e}", endpoint.name))?;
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
    let mut parser = StreamSseParser::new();
    let mut saw_done = false;
    let mut cancelled = false;
    'stream: loop {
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
        let events = parser.push_bytes(&chunk);
        for ev in &events {
            let event_name = ev.event.as_deref().unwrap_or("");
            openai_process_sse_data(
                &ev.data,
                event_name,
                &mut builder,
                &mut stop_reason,
                &mut usage,
                on_event,
                &mut saw_done,
            )?;
            if saw_done {
                break 'stream;
            }
        }
        if cancel.load(Ordering::SeqCst) {
            cancelled = true;
            break;
        }
    }
    if !cancelled && !saw_done {
        for ev in parser.finish() {
            let event_name = ev.event.as_deref().unwrap_or("");
            openai_process_sse_data(
                &ev.data,
                event_name,
                &mut builder,
                &mut stop_reason,
                &mut usage,
                on_event,
                &mut saw_done,
            )?;
            if saw_done {
                break;
            }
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
    if let Some(r) = extract_reasoning_text(&msg) {
        let block = Block::Thinking { thinking: r, signature: None };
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
    let parse_args = |raw: String| -> Value {
        if raw.trim().is_empty() {
            json!({})
        } else {
            serde_json::from_str(&raw).unwrap_or_else(|_| json!({"__raw_arguments": raw}))
        }
    };
    for tc in msg.get("tool_calls").and_then(|t| t.as_array()).cloned().unwrap_or_default() {
        let args = tc
            .pointer("/function/arguments")
            .map(value_to_args_string)
            .unwrap_or_else(|| "{}".to_string());
        let block = Block::ToolUse {
            id: tc.get("id").and_then(|i| i.as_str()).unwrap_or("").to_string(),
            name: tc.pointer("/function/name").and_then(|n| n.as_str()).unwrap_or("").to_string(),
            input: parse_args(args),
        };
        emit_block_full(blocks.len(), &block, on_event);
        blocks.push(block);
    }
    if let Some(fc) = msg.get("function_call") {
        let args = fc.get("arguments").map(value_to_args_string).unwrap_or_else(|| "{}".to_string());
        let block = Block::ToolUse {
            id: fc
                .get("id")
                .and_then(|i| i.as_str())
                .unwrap_or("call_function_0")
                .to_string(),
            name: fc.get("name").and_then(|n| n.as_str()).unwrap_or("").to_string(),
            input: parse_args(args),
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
// OpenAI Responses API (streaming)
// ---------------------------------------------------------------------------

fn responses_user_content(blocks: &[Block]) -> Vec<Value> {
    let mut parts: Vec<Value> = Vec::new();
    let mut text = String::new();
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
                if let (Some(d), true) = (data, is_image_mime(mime)) {
                    if !text.is_empty() {
                        parts.push(json!({"type": "input_text", "text": std::mem::take(&mut text)}));
                    }
                    parts.push(json!({
                        "type": "input_image",
                        "image_url": format!("data:{mime};base64,{d}")
                    }));
                } else if let Some(t) = t {
                    if !text.is_empty() {
                        text.push_str("\n\n");
                    }
                    text.push_str(&format!("<attachment name=\"{name}\" mime=\"{mime}\">\n{t}\n</attachment>"));
                } else if let (Some(_), true) = (data, mime == "application/pdf") {
                    if !text.is_empty() {
                        text.push_str("\n\n");
                    }
                    text.push_str(&format!(
                        "[PDF attachment: {name} — PDF input is only supported on Anthropic endpoints]"
                    ));
                }
            }
            _ => {}
        }
    }
    if !text.is_empty() {
        parts.push(json!({"type": "input_text", "text": text}));
    }
    parts
}

fn build_responses_input(history: &[Message]) -> Vec<Value> {
    let mut items: Vec<Value> = Vec::new();
    for m in history {
        match m.role.as_str() {
            "assistant" => {
                let mut text = String::new();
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
                        Block::ToolUse { id, name, input: tool_input } => {
                            if !text.is_empty() {
                                items.push(json!({"role": "assistant", "content": std::mem::take(&mut text)}));
                            }
                            items.push(json!({
                                "type": "function_call",
                                "call_id": id,
                                "name": name,
                                "arguments": serde_json::to_string(tool_input).unwrap_or_else(|_| "{}".into())
                            }));
                        }
                        _ => {}
                    }
                }
                if !text.is_empty() {
                    items.push(json!({"role": "assistant", "content": text}));
                }
            }
            "tool" => {
                let mut tool_images: Vec<Value> = Vec::new();
                let mut image_count = 0usize;
                for b in &m.blocks {
                    if let Block::ToolResult { tool_use_id, content, images, .. } = b {
                        items.push(json!({
                            "type": "function_call_output",
                            "call_id": tool_use_id,
                            "output": content
                        }));
                        for img in images {
                            image_count += 1;
                            tool_images.push(json!({
                                "type": "input_image",
                                "image_url": format!("data:{};base64,{}", img.media_type, img.data)
                            }));
                        }
                    }
                }
                if !tool_images.is_empty() {
                    let mut content = vec![json!({
                        "type": "input_text",
                        "text": format!("Image(s) returned by the preceding tool call(s): {image_count} image(s).")
                    })];
                    content.extend(tool_images);
                    items.push(json!({"role": "user", "content": content}));
                }
            }
            _ => {
                let content = responses_user_content(&m.blocks);
                if !content.is_empty() {
                    items.push(json!({"role": "user", "content": content}));
                }
            }
        }
    }
    items
}

fn responses_sse_event(
    ev: &StreamSseEvent,
    builder: &mut OaBuilder,
    stop_reason: &mut String,
    usage: &mut Value,
    on_event: &(dyn Fn(ProviderEvent) + Send + Sync),
    completed: &mut bool,
) -> Result<()> {
    let raw = ev.data.trim();
    if raw.is_empty() {
        return Ok(());
    }
    if raw == "[DONE]" {
        *completed = true;
        return Ok(());
    }
    let event_name = ev.event.as_deref().unwrap_or("").trim().to_ascii_lowercase();
    let v: Value = match serde_json::from_str(raw) {
        Ok(v) => v,
        Err(e) => {
            if event_name == "error" {
                bail!("OpenAI API error: {}", raw.chars().take(500).collect::<String>());
            }
            tracing::debug!(
                target: "providers::openai",
                "ignoring non-JSON Responses SSE event ({e}): {}",
                raw.chars().take(200).collect::<String>()
            );
            return Ok(());
        }
    };
    let kind = v
        .get("type")
        .and_then(|t| t.as_str())
        .map(|s| s.to_ascii_lowercase())
        .unwrap_or_else(|| event_name.clone());
    match kind.as_str() {
        "response.output_text.delta" => {
            let delta = v.get("delta").and_then(|d| d.as_str()).unwrap_or("");
            if !delta.is_empty() {
                if builder.text_idx.is_none() {
                    let idx = builder.blocks.len();
                    builder.push(Partial::Text(String::new()), idx, on_event);
                    builder.text_idx = Some(idx);
                }
                let idx = builder.text_idx.unwrap();
                if let Some(Partial::Text(t)) = builder.blocks.get_mut(idx) {
                    t.push_str(delta);
                }
                on_event(ProviderEvent::TextDelta { index: idx, text: delta.to_string() });
            }
        }
        "response.output_text.done" => {
            if builder.text_idx.is_none() {
                if let Some(t) = v.get("text").and_then(|s| s.as_str()).filter(|s| !s.is_empty()) {
                    let idx = builder.blocks.len();
                    builder.push(Partial::Text(String::new()), idx, on_event);
                    builder.text_idx = Some(idx);
                    if let Some(Partial::Text(buf)) = builder.blocks.get_mut(idx) {
                        buf.push_str(t);
                    }
                    on_event(ProviderEvent::TextDelta { index: idx, text: t.to_string() });
                }
            }
        }
        "response.reasoning_summary_text.delta"
        | "response.reasoning_text.delta"
        | "response.reasoning_summary.delta" => {
            let delta = v.get("delta").and_then(|d| d.as_str()).unwrap_or("");
            if !delta.is_empty() {
                if builder.thinking_idx.is_none() {
                    let idx = builder.blocks.len();
                    builder.push(
                        Partial::Thinking { text: String::new(), signature: String::new() },
                        idx,
                        on_event,
                    );
                    builder.thinking_idx = Some(idx);
                }
                let idx = builder.thinking_idx.unwrap();
                if let Some(Partial::Thinking { text, .. }) = builder.blocks.get_mut(idx) {
                    text.push_str(delta);
                }
                on_event(ProviderEvent::ThinkingDelta { index: idx, thinking: delta.to_string() });
            }
        }
        "response.output_item.added" => {
            if let Some(item) = v.get("item") {
                if item.get("type").and_then(|t| t.as_str()) == Some("function_call") {
                    let key = v.get("output_index").and_then(|i| i.as_u64()).unwrap_or(0);
                    let call_id = item
                        .get("call_id")
                        .or_else(|| item.get("id"))
                        .and_then(|s| s.as_str())
                        .unwrap_or("")
                        .to_string();
                    let name = item.get("name").and_then(|s| s.as_str()).unwrap_or("").to_string();
                    let args = item.get("arguments").map(value_to_args_string).unwrap_or_default();
                    let idx = match builder.tool_map.get(&key) {
                        Some(i) => *i,
                        None => {
                            let idx = builder.blocks.len();
                            builder.push(
                                Partial::Tool {
                                    id: call_id.clone(),
                                    name: name.clone(),
                                    json: String::new(),
                                    started: false,
                                },
                                idx,
                                on_event,
                            );
                            builder.tool_map.insert(key, idx);
                            idx
                        }
                    };
                    let mut tool_start: Option<(usize, String, String)> = None;
                    if let Some(Partial::Tool { id, name: tname, json, started }) =
                        builder.blocks.get_mut(idx)
                    {
                        if id.is_empty() && !call_id.is_empty() {
                            *id = call_id;
                        }
                        if tname.is_empty() && !name.is_empty() {
                            *tname = name;
                        }
                        if json.is_empty() && !args.is_empty() && args != "{}" {
                            json.push_str(&args);
                        }
                        if !*started && !tname.is_empty() {
                            *started = true;
                            tool_start = Some((idx, id.clone(), tname.clone()));
                        }
                    }
                    if let Some((index, id, name)) = tool_start {
                        on_event(ProviderEvent::ToolStart { index, id, name });
                    }
                }
            }
        }
        "response.function_call_arguments.delta" => {
            let key = v.get("output_index").and_then(|i| i.as_u64()).unwrap_or(0);
            let delta = v.get("delta").and_then(|d| d.as_str()).unwrap_or("");
            let item_id = v.get("item_id").and_then(|s| s.as_str()).unwrap_or("");
            let idx = match builder.tool_map.get(&key) {
                Some(i) => *i,
                None => {
                    let idx = builder.blocks.len();
                    builder.push(
                        Partial::Tool {
                            id: item_id.to_string(),
                            name: String::new(),
                            json: String::new(),
                            started: false,
                        },
                        idx,
                        on_event,
                    );
                    builder.tool_map.insert(key, idx);
                    idx
                }
            };
            if let Some(Partial::Tool { json, .. }) = builder.blocks.get_mut(idx) {
                json.push_str(delta);
            }
            if !delta.is_empty() {
                on_event(ProviderEvent::ToolDelta { index: idx, partial_json: delta.to_string() });
            }
        }
        "response.output_item.done" => {
            if let Some(item) = v.get("item") {
                match item.get("type").and_then(|t| t.as_str()).unwrap_or("") {
                    "function_call" => {
                        let key = v.get("output_index").and_then(|i| i.as_u64()).unwrap_or(0);
                        let call_id = item
                            .get("call_id")
                            .or_else(|| item.get("id"))
                            .and_then(|s| s.as_str())
                            .unwrap_or("")
                            .to_string();
                        let name =
                            item.get("name").and_then(|s| s.as_str()).unwrap_or("").to_string();
                        let args =
                            item.get("arguments").map(value_to_args_string).unwrap_or_default();
                        if let Some(idx) = builder.tool_map.get(&key).copied() {
                            let mut tool_start: Option<(usize, String, String)> = None;
                            if let Some(Partial::Tool { id, name: tname, json, started }) =
                                builder.blocks.get_mut(idx)
                            {
                                if id.is_empty() && !call_id.is_empty() {
                                    *id = call_id;
                                }
                                if tname.is_empty() && !name.is_empty() {
                                    *tname = name;
                                }
                                if json.is_empty() && !args.is_empty() && args != "{}" {
                                    json.push_str(&args);
                                }
                                if !*started && !tname.is_empty() {
                                    *started = true;
                                    tool_start = Some((idx, id.clone(), tname.clone()));
                                }
                            }
                            if let Some((index, id, name)) = tool_start {
                                on_event(ProviderEvent::ToolStart { index, id, name });
                            }
                        }
                    }
                    "message" => {
                        if builder.text_idx.is_none() {
                            if let Some(content) = item.get("content").and_then(|c| c.as_array()) {
                                let text_parts: Vec<&str> = content
                                    .iter()
                                    .filter_map(|p| p.get("text").and_then(|t| t.as_str()))
                                    .filter(|t| !t.is_empty())
                                    .collect();
                                let joined = text_parts.join("");
                                if !joined.is_empty() {
                                    let idx = builder.blocks.len();
                                    builder.push(Partial::Text(String::new()), idx, on_event);
                                    builder.text_idx = Some(idx);
                                    if let Some(Partial::Text(buf)) = builder.blocks.get_mut(idx) {
                                        buf.push_str(&joined);
                                    }
                                    on_event(ProviderEvent::TextDelta { index: idx, text: joined });
                                }
                            }
                        }
                    }
                    _ => {}
                }
            }
        }
        "response.completed" | "response.incomplete" => {
            if let Some(u) = v.pointer("/response/usage").filter(|u| !u.is_null()) {
                *usage = u.clone();
            }
            if kind == "response.incomplete"
                && v.pointer("/response/incomplete_details/reason")
                    .and_then(|r| r.as_str())
                    == Some("max_output_tokens")
            {
                *stop_reason = "max_tokens".into();
            }
            *completed = true;
        }
        "response.failed" | "error" => {
            let msg = v
                .pointer("/response/error/message")
                .or_else(|| v.pointer("/error/message"))
                .or_else(|| v.get("message"))
                .and_then(|m| m.as_str())
                .unwrap_or("OpenAI Responses API error");
            bail!("OpenAI API error: {msg}");
        }
        _ => {}
    }
    Ok(())
}

async fn stream_openai_responses(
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
    let url = openai_responses_url(&endpoint.base_url);
    let input = build_responses_input(history);
    if input.is_empty() {
        bail!("No messages to send");
    }
    let mut body = json!({
        "model": model,
        "stream": true,
        "input": input,
    });
    if !system.trim().is_empty() {
        body["instructions"] = Value::String(system.to_string());
    }
    if !tools.is_empty() {
        let arr: Vec<Value> = tools
            .iter()
            .map(|t| {
                json!({
                    "type": "function",
                    "name": t.name,
                    "description": t.description,
                    "parameters": t.input_schema
                })
            })
            .collect();
        body["tools"] = Value::Array(arr);
    }
    if let Some(max) = configured_max_tokens() {
        body["max_output_tokens"] = json!(max);
    }
    if thinking && is_openai_reasoning_model(model) {
        let mapped = match effort {
            "low" => "low",
            "medium" => "medium",
            "high" | "xhigh" | "max" => "high",
            _ => "medium",
        };
        body["reasoning"] = json!({"effort": mapped});
    }

    let resp = send_with_retry(
        || {
            let mut req = client
                .post(&url)
                .header("content-type", "application/json")
                .header("accept", "text/event-stream");
            if !endpoint.api_key.trim().is_empty() {
                req = req.header("authorization", format!("Bearer {}", endpoint.api_key.trim()));
            }
            apply_headers(req, endpoint).json(&body)
        },
        2,
    )
    .await
    .map_err(|e| anyhow!("Could not reach endpoint '{}': {e}", endpoint.name))?;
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
        return parse_openai_responses_non_stream(&text, on_event);
    }

    let mut builder = OaBuilder::new();
    let mut stop_reason = String::new();
    let mut usage = json!({});
    let mut stream = resp.bytes_stream();
    let mut parser = StreamSseParser::new();
    let mut completed = false;
    let mut cancelled = false;
    'stream: loop {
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
        let events = parser.push_bytes(&chunk);
        for ev in &events {
            responses_sse_event(
                ev,
                &mut builder,
                &mut stop_reason,
                &mut usage,
                on_event,
                &mut completed,
            )?;
            if completed {
                break 'stream;
            }
        }
        if cancel.load(Ordering::SeqCst) {
            cancelled = true;
            break;
        }
    }
    if !cancelled && !completed {
        for ev in parser.finish() {
            responses_sse_event(
                &ev,
                &mut builder,
                &mut stop_reason,
                &mut usage,
                on_event,
                &mut completed,
            )?;
            if completed {
                break;
            }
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

fn parse_openai_responses_non_stream(
    text: &str,
    on_event: &(dyn Fn(ProviderEvent) + Send + Sync),
) -> Result<TurnResult> {
    let v: Value = serde_json::from_str(text)
        .map_err(|e| anyhow!("Invalid JSON from OpenAI Responses endpoint: {e}"))?;
    if let Some(err) = v.get("error") {
        let msg = err
            .get("message")
            .and_then(|m| m.as_str())
            .or_else(|| err.as_str())
            .unwrap_or("OpenAI API error");
        bail!("OpenAI API error: {msg}");
    }
    let mut blocks = Vec::new();
    let push_probably_text = |text: String, blocks: &mut Vec<Block>| {
        if !text.is_empty() {
            let block = Block::Text { text, name: None };
            emit_block_full(blocks.len(), &block, on_event);
            blocks.push(block);
        }
    };
    if let Some(output) = v.get("output").and_then(|o| o.as_array()) {
        for item in output {
            let kind = item.get("type").and_then(|t| t.as_str()).unwrap_or("");
            match kind {
                "message" => {
                    let mut text_parts: Vec<String> = Vec::new();
                    if let Some(content) = item.get("content").and_then(|c| c.as_array()) {
                        for part in content {
                            let ptype = part.get("type").and_then(|t| t.as_str()).unwrap_or("");
                            if matches!(ptype, "output_text" | "text" | "refusal") {
                                if let Some(t) = part
                                    .get("text")
                                    .and_then(|t| t.as_str())
                                    .or_else(|| part.get("refusal").and_then(|t| t.as_str()))
                                {
                                    if !t.is_empty() {
                                        text_parts.push(t.to_string());
                                    }
                                }
                            }
                        }
                    } else if let Some(s) = item.get("content").and_then(|c| c.as_str()) {
                        if !s.is_empty() {
                            text_parts.push(s.to_string());
                        }
                    }
                    push_probably_text(text_parts.join(""), &mut blocks);
                }
                "function_call" => {
                    let args = item
                        .get("arguments")
                        .map(value_to_args_string)
                        .unwrap_or_else(|| "{}".to_string());
                    let input = if args.trim().is_empty() {
                        json!({})
                    } else {
                        serde_json::from_str(&args)
                            .unwrap_or_else(|_| json!({"__raw_arguments": args}))
                    };
                    let block = Block::ToolUse {
                        id: item
                            .get("call_id")
                            .or_else(|| item.get("id"))
                            .and_then(|s| s.as_str())
                            .unwrap_or("")
                            .to_string(),
                        name: item.get("name").and_then(|s| s.as_str()).unwrap_or("").to_string(),
                        input,
                    };
                    emit_block_full(blocks.len(), &block, on_event);
                    blocks.push(block);
                }
                "reasoning" => {
                    if let Some(summary) = item.get("summary").and_then(|s| s.as_array()) {
                        let joined = summary
                            .iter()
                            .filter_map(|s| s.get("text").and_then(|t| t.as_str()))
                            .filter(|t| !t.is_empty())
                            .collect::<Vec<_>>()
                            .join("\n");
                        if !joined.is_empty() {
                            let block = Block::Thinking { thinking: joined, signature: None };
                            emit_block_full(blocks.len(), &block, on_event);
                            blocks.push(block);
                        }
                    }
                }
                _ => {}
            }
        }
    }
    if blocks.iter().all(|b| !matches!(b, Block::Text { .. })) {
        if let Some(t) = v.get("output_text").and_then(|t| t.as_str()).filter(|t| !t.is_empty()) {
            push_probably_text(t.to_string(), &mut blocks);
        }
    }
    let stop_reason = if v.get("status").and_then(|s| s.as_str()) == Some("incomplete")
        && v.pointer("/incomplete_details/reason").and_then(|r| r.as_str()) == Some("max_output_tokens")
    {
        "max_tokens".into()
    } else if blocks.iter().any(|b| matches!(b, Block::ToolUse { .. })) {
        "tool_use".into()
    } else {
        "end_turn".into()
    };
    Ok(TurnResult {
        blocks,
        stop_reason,
        usage: v.get("usage").cloned().unwrap_or_else(|| json!({})),
    })
}

// ---------------------------------------------------------------------------
// Remote model discovery & connection test
// ---------------------------------------------------------------------------

pub async fn fetch_remote_models(client: &reqwest::Client, endpoint: &Endpoint) -> Result<Vec<String>> {
    match endpoint.provider.as_str() {
        "anthropic" => {
            let url = anthropic_models_url(&endpoint.base_url);
            let mut models: Vec<String> = Vec::new();
            let mut after_id: Option<String> = None;
            let mut seen_cursors: Vec<String> = Vec::new();
            for _page in 0..20 {
                let after = after_id.clone();
                let resp = send_with_retry(
                    || {
                        let mut req = client
                            .get(&url)
                            .header("x-api-key", endpoint.api_key.trim())
                            .header("anthropic-version", "2023-06-01")
                            .timeout(Duration::from_secs(25));
                        if let Some(a) = &after {
                            req = req.query(&[("limit", "100"), ("after_id", a.as_str())]);
                        } else {
                            req = req.query(&[("limit", "100")]);
                        }
                        apply_headers(req, endpoint)
                    },
                    2,
                )
                .await
                .map_err(|e| anyhow!("Could not reach endpoint '{}': {e}", endpoint.name))?;
                let status = resp.status();
                let text = resp.text().await.unwrap_or_default();
                if !status.is_success() {
                    bail!(
                        "Anthropic model discovery failed for '{}' ({}): {}",
                        endpoint.name,
                        status.as_u16(),
                        extract_error_message(&text)
                    );
                }
                let v: Value = serde_json::from_str(&text).map_err(|e| {
                    anyhow!(
                        "Invalid JSON from Anthropic models endpoint for '{}': {e}; body: {}",
                        endpoint.name,
                        text.chars().take(300).collect::<String>()
                    )
                })?;
                let page_ids = extract_model_ids(&v);
                models.extend(page_ids.iter().cloned());
                let has_more = v.get("has_more").and_then(|h| h.as_bool()).unwrap_or(false);
                if !has_more {
                    break;
                }
                let next_cursor = v
                    .get("last_id")
                    .and_then(|l| l.as_str())
                    .map(|s| s.to_string())
                    .or_else(|| page_ids.last().cloned());
                match next_cursor {
                    Some(c) if !c.is_empty() && !seen_cursors.contains(&c) => {
                        seen_cursors.push(c.clone());
                        after_id = Some(c);
                    }
                    _ => break,
                }
            }
            models.sort();
            models.dedup();
            Ok(models)
        }
        "openai" | "openai-responses" | "openai_responses" | "responses" => {
            let url = openai_models_url(&endpoint.base_url);
            let resp = send_with_retry(
                || {
                    let mut req = client.get(&url).timeout(Duration::from_secs(25));
                    if !endpoint.api_key.trim().is_empty() {
                        req = req.header("authorization", format!("Bearer {}", endpoint.api_key.trim()));
                    }
                    apply_headers(req, endpoint)
                },
                2,
            )
            .await
            .map_err(|e| anyhow!("Could not reach endpoint '{}': {e}", endpoint.name))?;
            let status = resp.status();
            let text = resp.text().await.unwrap_or_default();
            if !status.is_success() {
                let label = if matches!(endpoint.provider.as_str(), "openai-responses" | "openai_responses" | "responses") {
                    "OpenAI Responses"
                } else {
                    "OpenAI"
                };
                bail!(
                    "{} model discovery failed for '{}' ({}): {}",
                    label,
                    endpoint.name,
                    status.as_u16(),
                    extract_error_message(&text)
                );
            }
            let v: Value = serde_json::from_str(&text).map_err(|e| {
                anyhow!(
                    "Invalid JSON from models endpoint for '{}': {e}; body: {}",
                    endpoint.name,
                    text.chars().take(300).collect::<String>()
                )
            })?;
            let mut models = extract_model_ids(&v);
            models.sort();
            models.dedup();
            Ok(models)
        }
        other => bail!("Unsupported provider: {other}"),
    }
}

pub fn endpoint_url_for_test(endpoint: &Endpoint) -> String {
    match endpoint.provider.as_str() {
        "anthropic" => anthropic_url(&endpoint.base_url),
        "openai-responses" | "openai_responses" | "responses" => {
            openai_responses_url(&endpoint.base_url)
        }
        "openai" => {
            if endpoint
                .base_url
                .trim()
                .trim_end_matches('/')
                .to_lowercase()
                .ends_with("/responses")
            {
                openai_responses_url(&endpoint.base_url)
            } else {
                openai_chat_url(&endpoint.base_url)
            }
        }
        _ => openai_chat_url(&endpoint.base_url),
    }
}

pub fn _unused_endpoint_url(base: &str, suffix: &str) -> String {
    endpoint_url(base, suffix)
}
