use crate::attachments;
use crate::mcp::ToolBinding;
use crate::models::*;
use crate::providers::{self, ProviderEvent, ProviderTool};
use crate::state::{AppState, IncognitoChat};
use crate::tools::{self, ToolContext};
use anyhow::{anyhow, bail, Result};
use serde_json::{json, Value};
use std::collections::HashSet;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::Arc;
use tokio::sync::mpsc::UnboundedSender;

pub type EventTx = UnboundedSender<ChatEvent>;

struct CancelGuard {
    state: AppState,
    conv_id: String,
    token: Arc<AtomicBool>,
}

impl Drop for CancelGuard {
    fn drop(&mut self) {
        self.token.store(false, Ordering::SeqCst);
        self.state.clear_cancellation(&self.conv_id);
    }
}

pub fn emit(tx: &EventTx, kind: &str, data: Value) {
    let _ = tx.send(event(kind, data));
}

pub async fn run_chat(state: AppState, req: ChatRequest, tx: EventTx) {
    if let Err(e) = run_chat_inner(state, req, tx.clone()).await {
        let _ = tx.send(event("error", json!({"message": format!("{e:#}")})));
    }
}

/// Run a prompt to completion without a UI listener (used by scheduled tasks).
/// Returns `(conversation_id, assistant_text)`.
pub async fn run_scheduled_prompt(
    state: AppState,
    prompt: &str,
    project_id: Option<String>,
    endpoint_id: Option<String>,
    model: Option<String>,
    mode: Option<String>,
    workspace_path: Option<String>,
    permission_mode: Option<String>,
) -> anyhow::Result<(String, String)> {
    let (tx, mut rx) = tokio::sync::mpsc::unbounded_channel();
    let req = ChatRequest {
        message: prompt.to_string(),
        project_id,
        endpoint_id,
        model,
        mode,
        workspace_path,
        permission_mode,
        title: Some(format!("Scheduled: {}", prompt.lines().next().unwrap_or("task").chars().take(48).collect::<String>())),
        ..Default::default()
    };
    let run_state = state.clone();
    let handle = tokio::spawn(async move { run_chat(run_state, req, tx).await });
    let mut conv_id = String::new();
    let mut text = String::new();
    let mut error: Option<String> = None;
    while let Some(ev) = rx.recv().await {
        match ev.event_type.as_str() {
            "conversation" => {
                if let Some(id) = ev.data.pointer("/conversation/id").and_then(|v| v.as_str()) {
                    conv_id = id.to_string();
                }
            }
            "delta" => {
                if let Some(t) = ev.data.get("text").and_then(|v| v.as_str()) {
                    text.push_str(t);
                }
            }
            "message" => {
                if let Some(blocks) = ev.data.pointer("/message/blocks").and_then(|v| v.as_array()) {
                    for b in blocks {
                        if b.get("type").and_then(|v| v.as_str()) == Some("text") && b.get("name").is_none() {
                            if let Some(t) = b.get("text").and_then(|v| v.as_str()) {
                                if text.is_empty() {
                                    text.push_str(t);
                                }
                            }
                        }
                    }
                }
            }
            "error" => {
                error = ev.data.get("message").and_then(|v| v.as_str()).map(|s| s.to_string());
            }
            _ => {}
        }
    }
    let _ = handle.await;
    if let Some(e) = error {
        anyhow::bail!(e);
    }
    Ok((conv_id, text))
}

fn normalize_effort(effort: &str) -> String {
    let e = effort.trim().to_lowercase();
    if EFFORT_LEVELS.contains(&e.as_str()) {
        e
    } else {
        "medium".into()
    }
}

fn normalize_mode(mode: &str) -> String {
    match mode.trim().to_lowercase().as_str() {
        "code" => "code".into(),
        "cowork" => "cowork".into(),
        _ => "chat".into(),
    }
}

fn normalize_permission(p: &str) -> String {
    match p.trim().to_lowercase().as_str() {
        "accept_edits" | "accept-edits" | "edits" => "accept_edits".into(),
        "full" | "bypass_permissions" | "all" => "full".into(),
        _ => "ask".into(),
    }
}

fn expand_tilde(p: &str) -> String {
    let t = p.trim();
    if t == "~" {
        return dirs::home_dir().map(|h| h.to_string_lossy().to_string()).unwrap_or_else(|| t.to_string());
    }
    if let Some(rest) = t.strip_prefix("~/") {
        if let Some(home) = dirs::home_dir() {
            return home.join(rest).to_string_lossy().to_string();
        }
    }
    t.to_string()
}

fn derive_title(text: &str) -> String {
    let collapsed = text.split_whitespace().collect::<Vec<_>>().join(" ");
    let trimmed = collapsed.trim_matches(|c: char| "#>-*` ".contains(c));
    let first_line = trimmed.lines().next().unwrap_or(trimmed);
    if first_line.chars().count() > 60 {
        format!("{}…", first_line.chars().take(59).collect::<String>())
    } else {
        first_line.to_string()
    }
}

fn pick_default_endpoint(endpoints: &[Endpoint], settings: &AppSettings) -> Endpoint {
    if let Some(id) = &settings.default_endpoint_id {
        if let Some(e) = endpoints.iter().find(|e| &e.id == id) {
            return e.clone();
        }
    }
    endpoints[0].clone()
}

fn build_system_prompt(
    state: &AppState,
    settings: &AppSettings,
    conv: &Conversation,
    endpoint: &Endpoint,
    model: &str,
    mode: &str,
    workspace: Option<&Path>,
    mcp_servers: &[String],
    selected_skill_ids: &[String],
) -> String {
    let mut s = String::new();
    s.push_str(&format!(
        "You are Claude Desktop Clone, a helpful AI assistant running on the user's computer. You are responding through the \"{}\" endpoint using the model \"{}\".\n",
        endpoint.name, model
    ));
    s.push_str(&format!("Current date: {}.\n\n", chrono::Local::now().format("%A, %B %-d, %Y")));
    s.push_str(
        "Response guidelines:\n- Be accurate, direct, and genuinely useful. Use Markdown for structure and fenced code blocks with language tags for code.\n- Never invent tool results, file contents, URLs, or citations. If a tool fails, explain what happened and suggest a next step.\n- When the user asks for a substantial document, artifact, or code change, produce the complete deliverable.\n- Ask a clarifying question only when it materially changes the outcome; otherwise make reasonable assumptions and state them briefly.\n\n",
    );

    if !conv.system_prompt.trim().is_empty() {
        s.push_str("<conversation_system_prompt>\n");
        s.push_str(conv.system_prompt.trim());
        s.push_str("\n</conversation_system_prompt>\n\n");
    }

    if !settings.custom_instructions.trim().is_empty() {
        s.push_str("<user_instructions>\n");
        s.push_str(settings.custom_instructions.trim());
        s.push_str("\n</user_instructions>\n\n");
    }

    if let Some(pid) = &conv.project_id {
        if let Ok(Some(project)) = state.db.get_project(pid) {
            s.push_str(&format!("<project name=\"{}\">\n", project.name));
            if !project.description.trim().is_empty() {
                s.push_str(&format!("Description: {}\n", project.description.trim()));
            }
            if !project.instructions.trim().is_empty() {
                s.push_str("Project instructions:\n");
                s.push_str(project.instructions.trim());
                s.push('\n');
            }
            if let Ok(files) = state.db.list_project_files(pid) {
                let text_files: Vec<_> = files
                    .into_iter()
                    .filter(|f| !f.mime.starts_with("image/") && f.mime != "application/pdf")
                    .take(12)
                    .collect();
                if !text_files.is_empty() {
                    s.push_str("Project knowledge files:\n");
                    for f in text_files {
                        let excerpt: String = f.content.chars().take(6000).collect();
                        s.push_str(&format!("<project_file name=\"{}\" mime=\"{}\">\n{}\n</project_file>\n", f.name, f.mime, excerpt));
                    }
                }
            }
            s.push_str("</project>\n\n");
        }
    }

    if settings.memory_enabled {
        if let Ok(memories) = state.db.list_memories() {
            if !memories.is_empty() {
                s.push_str("<memories>\nThese are durable facts the user asked you to remember:\n");
                for m in memories.iter().take(60) {
                    s.push_str(&format!("- {}\n", m.content.replace('\n', " ")));
                }
                s.push_str("</memories>\n\n");
            }
        }
    }

    if let Ok(skills) = state.db.list_skills() {
        let enabled: Vec<Skill> = skills.into_iter().filter(|sk| sk.enabled).collect();
        if !enabled.is_empty() {
            s.push_str("<available_skills>\nSkills are instruction packs that teach you repeatable workflows. When the user's request matches a skill description, call the `load_skill` tool with the skill name first, then follow its instructions.\n");
            for sk in &enabled {
                s.push_str(&format!("- name: {}\n  description: {}\n", sk.name, sk.description));
            }
            s.push_str("</available_skills>\n\n");
        }
        let selected: HashSet<&String> = selected_skill_ids.iter().collect();
        for sk in &enabled {
            if selected.contains(&sk.id) || selected.contains(&sk.name) {
                s.push_str(&format!("<active_skill name=\"{}\">\n{}\n</active_skill>\n\n", sk.name, sk.content));
            }
        }
    }

    match mode {
        "code" => {
            s.push_str("<mode name=\"code\">\nYou are in Code mode, a software engineering workspace. Inspect relevant files before editing, follow existing conventions, make focused changes, and verify your work when possible. Prefer read_file and search_files over guessing.\n");
            match workspace {
                Some(w) => {
                    s.push_str(&format!("Workspace root: {}\n", w.display()));
                    match conv.permission_mode.as_str() {
                        "accept_edits" => s.push_str("Permission mode: accept_edits. You may read, write, and edit files in the workspace. Shell commands are blocked until the user switches to full permission mode; ask the user to do so if a command is essential.\n"),
                        "full" => s.push_str("Permission mode: full. You may read, write, edit files and run shell commands in the workspace. Be careful with destructive commands and never touch files outside the workspace.\n"),
                        _ => s.push_str("Permission mode: ask. Read-only tools (list_directory, read_file, search_files) are allowed. write_file, edit_file, and run_command are blocked; when a change is needed, explain the exact change and ask the user to switch the permission mode to accept_edits (file edits) or full (commands).\n"),
                    }
                }
                None => s.push_str("No workspace folder is selected yet. Ask the user to pick a folder in the Code workspace bar before attempting file operations.\n"),
            }
            s.push_str("</mode>\n\n");
        }
        "cowork" => {
            s.push_str("<mode name=\"cowork\">\nYou are in Cowork mode: an autonomous agent that completes multi-step tasks end to end. Break the task into steps, use the available tools, verify results, and report what you did. Keep the user informed with concise updates between tool calls.\n");
            match workspace {
                Some(w) => {
                    s.push_str(&format!("Workspace root: {}\n", w.display()));
                    match conv.permission_mode.as_str() {
                        "accept_edits" => s.push_str("Permission mode: accept_edits. File reads and edits are allowed; shell commands require full mode.\n"),
                        "full" => s.push_str("Permission mode: full. File edits and shell commands are allowed in the workspace.\n"),
                        _ => s.push_str("Permission mode: ask. Only read-only tools are allowed; ask the user to switch permission mode to make edits or run commands.\n"),
                    }
                }
                None => s.push_str("No workspace folder is selected. Ask the user to choose a folder if the task involves local files.\n"),
            }
            if !mcp_servers.is_empty() {
                s.push_str(&format!("Connected MCP servers: {}.\n", mcp_servers.join(", ")));
            }
            s.push_str("</mode>\n\n");
        }
        _ => {
            if !mcp_servers.is_empty() {
                s.push_str(&format!("MCP servers available: {}. Their tools are prefixed with mcp__.\n\n", mcp_servers.join(", ")));
            }
        }
    }

    s.push_str("Use tools when they help answer the request; otherwise answer directly.\n");
    s
}

struct ToolOutput {
    text: String,
    images: Vec<ToolImage>,
}

fn parse_mcp_result(v: &Value) -> ToolOutput {
    let mut parts: Vec<String> = Vec::new();
    let mut images: Vec<ToolImage> = Vec::new();
    if let Some(arr) = v.get("content").and_then(|c| c.as_array()) {
        for item in arr {
            match item.get("type").and_then(|t| t.as_str()).unwrap_or("") {
                "text" => {
                    if let Some(t) = item.get("text").and_then(|t| t.as_str()) {
                        parts.push(t.to_string());
                    }
                }
                "image" => {
                    let mime = item
                        .get("mimeType")
                        .or_else(|| item.get("mime_type"))
                        .and_then(|m| m.as_str())
                        .unwrap_or("image/png")
                        .to_string();
                    if let Some(data) = item.get("data").and_then(|d| d.as_str()) {
                        // Cap image results so a misbehaving server cannot blow up storage/context.
                        if images.len() < 4 && !data.is_empty() && data.len() <= 8 * 1024 * 1024 {
                            images.push(ToolImage { media_type: mime.clone(), data: data.to_string() });
                        } else {
                            parts.push(format!("[image content omitted: {mime}]"));
                        }
                    }
                }
                "resource" => {
                    if let Some(t) = item.pointer("/resource/text").and_then(|t| t.as_str()) {
                        parts.push(t.to_string());
                    } else if let Some(u) = item.pointer("/resource/uri").and_then(|u| u.as_str()) {
                        parts.push(format!("[resource: {u}]"));
                    }
                }
                "resource_link" => {
                    let uri = item.get("uri").and_then(|u| u.as_str()).unwrap_or("");
                    let name = item.get("name").and_then(|n| n.as_str()).unwrap_or("");
                    parts.push(format!("[resource link: {name} <{uri}>]"));
                }
                other => parts.push(format!("[{other} content]")),
            }
        }
    }
    if parts.is_empty() {
        if let Some(sc) = v.get("structuredContent") {
            parts.push(serde_json::to_string_pretty(sc).unwrap_or_default());
        }
    }
    if parts.is_empty() && images.is_empty() {
        parts.push(serde_json::to_string(v).unwrap_or_else(|_| "null".into()));
    }
    let joined = parts.join("\n");
    let text = if joined.chars().count() > 40000 {
        format!("{}…[truncated]", joined.chars().take(40000).collect::<String>())
    } else {
        joined
    };
    ToolOutput { text, images }
}

async fn execute_tool(
    state: &AppState,
    ctx: &ToolContext<'_>,
    builtin_names: &HashSet<String>,
    mcp_bindings: &[ToolBinding],
    name: &str,
    input: &Value,
) -> std::result::Result<ToolOutput, String> {
    if builtin_names.contains(name) {
        return tools::run_builtin(name, input, ctx)
            .await
            .map(|text| ToolOutput { text, images: Vec::new() });
    }
    if let Some(b) = mcp_bindings.iter().find(|b| b.exposed_name == name) {
        if let Ok(Some(server)) = state.db.get_mcp(&b.server_id) {
            if server.is_computer_use() {
                let settings = state.db.get_settings().unwrap_or_default();
                if !settings.computer_use_enabled || ctx.permission_mode != "full" {
                    return Err("Computer use is not available in this chat. Enable Settings → Computer use and set the chat permission mode to Full access.".into());
                }
            }
        }
        let args = if input.is_object() { input.clone() } else { json!({}) };
        return match state.mcp.call_tool(&b.server_id, &b.tool_name, args).await {
            Ok(v) => {
                let is_err = v.get("isError").and_then(|x| x.as_bool()).unwrap_or(false);
                let mut out = parse_mcp_result(&v);
                if is_err {
                    Err(format!("{}{}", out.text, if out.images.is_empty() { String::new() } else { format!(" (+{} image(s))", out.images.len()) }))
                } else {
                    if out.text.is_empty() && !out.images.is_empty() {
                        out.text = format!("[{} image(s) returned, e.g. a screenshot]", out.images.len());
                    }
                    Ok(out)
                }
            }
            Err(e) => Err(format!("MCP tool call failed: {e:#}")),
        };
    }
    Err(format!("Unknown tool '{name}'. Use only the tools that were provided."))
}

async fn run_chat_inner(state: AppState, req: ChatRequest, tx: EventTx) -> Result<()> {
    let mut settings = state.db.get_settings().unwrap_or_default();
    if let Some(v) = req.web_search {
        settings.web_search_enabled = v;
    }
    if let Some(v) = req.deep_research {
        settings.deep_research_enabled = v;
    }
    let endpoints = state.db.list_endpoints()?;
    if endpoints.is_empty() {
        bail!("No API endpoints are configured. Open Settings → Endpoints and add one.");
    }

    let existing_db = match req.conversation_id.as_deref() {
        Some(id) => state.db.get_conversation(id)?,
        None => None,
    };
    let existing_inc = match req.conversation_id.as_deref() {
        Some(id) => state.get_incognito(id),
        None => None,
    };
    if req.conversation_id.is_some() && existing_db.is_none() && existing_inc.is_none() {
        bail!("Conversation not found");
    }
    let existing = existing_inc.as_ref().map(|c| c.conversation.clone()).or(existing_db);
    let incognito = existing
        .as_ref()
        .map(|c| c.incognito)
        .unwrap_or_else(|| req.incognito.unwrap_or(false));

    // ----- endpoint & model resolution -----
    let requested_ep = req.endpoint_id.clone().filter(|s| !s.trim().is_empty());
    let endpoint = if let Some(id) = &requested_ep {
        endpoints
            .iter()
            .find(|e| &e.id == id)
            .cloned()
            .ok_or_else(|| anyhow!("Endpoint not found: {id}"))?
    } else if let Some(id) = existing.as_ref().map(|c| c.endpoint_id.clone()).filter(|s| !s.is_empty()) {
        endpoints
            .iter()
            .find(|e| e.id == id)
            .cloned()
            .unwrap_or_else(|| pick_default_endpoint(&endpoints, &settings))
    } else {
        pick_default_endpoint(&endpoints, &settings)
    };

    let clean = |s: Option<String>| s.filter(|x| !x.trim().is_empty());
    let model = if requested_ep.is_some() {
        clean(req.model.clone())
            .or_else(|| clean(endpoint.default_model.clone()))
            .or_else(|| endpoint.models.first().cloned())
            .or_else(|| clean(existing.as_ref().map(|c| c.model.clone())))
    } else {
        clean(req.model.clone())
            .or_else(|| clean(existing.as_ref().map(|c| c.model.clone())))
            .or_else(|| clean(endpoint.default_model.clone()))
            .or_else(|| endpoint.models.first().cloned())
            .or_else(|| clean(settings.default_model.clone()))
    }
    .ok_or_else(|| anyhow!("No model selected. Pick a model or set a default model on the endpoint."))?;

    let effort = normalize_effort(
        req.effort
            .clone()
            .or_else(|| existing.as_ref().map(|c| c.effort.clone()))
            .filter(|e| !e.trim().is_empty())
            .unwrap_or_else(|| settings.default_effort.clone())
            .as_str(),
    );
    let thinking = req
        .thinking
        .or_else(|| existing.as_ref().map(|c| c.thinking))
        .unwrap_or(settings.default_thinking);
    let mode = normalize_mode(
        req.mode
            .clone()
            .or_else(|| existing.as_ref().map(|c| c.mode.clone()))
            .unwrap_or_else(|| "chat".into())
            .as_str(),
    );
    let workspace_raw = req
        .workspace_path
        .clone()
        .or_else(|| existing.as_ref().map(|c| c.workspace_path.clone()))
        .unwrap_or_default();
    let workspace_path = expand_tilde(&workspace_raw);
    let workspace_opt: Option<PathBuf> = if workspace_path.trim().is_empty() {
        None
    } else {
        let p = PathBuf::from(&workspace_path);
        if !p.is_dir() {
            bail!("Workspace folder does not exist: {workspace_path}");
        }
        Some(p)
    };
    let permission_mode = normalize_permission(
        req.permission_mode
            .clone()
            .or_else(|| existing.as_ref().map(|c| c.permission_mode.clone()))
            .unwrap_or_else(|| "ask".into())
            .as_str(),
    );

    // ----- conversation create / update -----
    let mut conv = if let Some(mut c) = existing.clone() {
        c.endpoint_id = endpoint.id.clone();
        c.model = model.clone();
        c.effort = effort.clone();
        c.thinking = thinking;
        c.mode = mode.clone();
        c.workspace_path = workspace_raw.clone();
        c.permission_mode = permission_mode.clone();
        if let Some(t) = req.title.clone().filter(|t| !t.trim().is_empty()) {
            c.title = t.trim().to_string();
        }
        if let Some(pid) = &req.project_id {
            c.project_id = Some(pid.clone());
        }
        c.updated_at = now();
        if incognito {
            c
        } else {
            state.db.update_conversation(
                &c.id,
                &ConversationUpdate {
                    title: Some(c.title.clone()),
                    project_id: Some(c.project_id.clone()),
                    endpoint_id: Some(c.endpoint_id.clone()),
                    model: Some(c.model.clone()),
                    system_prompt: None,
                    thinking: Some(c.thinking),
                    effort: Some(c.effort.clone()),
                    incognito: None,
                    mode: Some(c.mode.clone()),
                    workspace_path: Some(c.workspace_path.clone()),
                    permission_mode: Some(c.permission_mode.clone()),
                },
            )?
        }
    } else if incognito {
        let ts = now();
        Conversation {
            id: new_id("conv"),
            title: req
                .title
                .clone()
                .filter(|t| !t.trim().is_empty())
                .unwrap_or_else(|| "New chat".into()),
            project_id: req.project_id.clone(),
            endpoint_id: endpoint.id.clone(),
            model: model.clone(),
            system_prompt: String::new(),
            effort: effort.clone(),
            thinking,
            incognito: true,
            mode: mode.clone(),
            workspace_path: workspace_raw.clone(),
            permission_mode: permission_mode.clone(),
            created_at: ts.clone(),
            updated_at: ts,
            message_count: 0,
        }
    } else {
        state.db.create_conversation(
            &ConversationCreate {
                title: clean(req.title.clone()),
                project_id: req.project_id.clone(),
                endpoint_id: Some(endpoint.id.clone()),
                model: Some(model.clone()),
                system_prompt: None,
                thinking: Some(thinking),
                effort: Some(effort.clone()),
                incognito: false,
                mode: Some(mode.clone()),
                workspace_path: Some(workspace_raw.clone()),
                permission_mode: Some(permission_mode.clone()),
            },
            &endpoint.id,
            &model,
            &effort,
        )?
    };
    let conv_id = conv.id.clone();
    emit(&tx, "conversation", json!({"conversation": conv}));
    let cancel_token = state.begin_turn_cancellation(&conv_id);
    let _cancel_guard = CancelGuard { state: state.clone(), conv_id: conv_id.clone(), token: cancel_token.clone() };

    let mut history: Vec<Message> = if incognito {
        existing_inc.as_ref().map(|c| c.messages.clone()).unwrap_or_default()
    } else {
        state.db.list_messages(&conv_id)?
    };

    let persist_incognito = |state: &AppState, conv: &Conversation, history: &[Message]| {
        if conv.incognito {
            state.put_incognito(IncognitoChat { conversation: conv.clone(), messages: history.to_vec() });
        }
    };

    // ----- user message (or regenerate) -----
    let has_input = !req.message.trim().is_empty() || !req.attachments.is_empty();
    if has_input {
        let resolved = attachments::resolve_attachments(&req.attachments)?;
        let mut blocks = Vec::new();
        if !req.message.trim().is_empty() {
            blocks.push(Block::text(req.message.clone()));
        }
        for a in &resolved {
            blocks.push(a.to_block());
        }
        let msg = if incognito {
            Message {
                id: new_id("msg"),
                conversation_id: conv_id.clone(),
                role: "user".into(),
                blocks,
                endpoint_id: None,
                model: None,
                created_at: now(),
            }
        } else {
            state.db.add_message(&conv_id, "user", &blocks, None, None)?
        };
        history.push(msg.clone());
        persist_incognito(&state, &conv, &history);
        emit(&tx, "user_message", json!({"message": msg}));
    } else {
        if incognito {
            if let Some(pos) = history.iter().rposition(|m| m.role == "user") {
                history.truncate(pos + 1);
            }
        } else {
            state.db.truncate_after_last_user(&conv_id)?;
            history = state.db.list_messages(&conv_id)?;
        }
        emit(&tx, "history_reset", json!({}));
        if !history.iter().any(|m| m.role == "user") {
            bail!("Nothing to regenerate yet. Send a message first.");
        }
    }

    // ----- auto title -----
    let mut title_changed: Option<String> = None;
    if conv.title == "New chat" || conv.title.trim().is_empty() {
        let source = history
            .iter()
            .find(|m| m.role == "user")
            .and_then(|m| {
                m.blocks.iter().find_map(|b| {
                    if let Block::Text { text, .. } = b {
                        Some(text.clone())
                    } else {
                        None
                    }
                })
            });
        if let Some(src) = source {
            let t = derive_title(&src);
            if !t.is_empty() && t != "New chat" {
                conv.title = t.clone();
                title_changed = Some(t);
            }
        }
    }
    if !incognito {
        state.db.touch_conversation(&conv_id, title_changed.as_deref())?;
        if let Some(t) = &title_changed {
            conv.title = t.clone();
        }
    } else if let Some(t) = &title_changed {
        conv.title = t.clone();
        persist_incognito(&state, &conv, &history);
    }
    if let Some(t) = &title_changed {
        emit(&tx, "title", json!({"title": t}));
    }

    // ----- tools + system prompt -----
    let builtin_defs = tools::builtin_tools(&mode, workspace_opt.as_deref(), &settings);
    let builtin_names: HashSet<String> = builtin_defs
        .iter()
        .filter(|t| !(incognito && t.name == "remember"))
        .map(|t| t.name.clone())
        .collect();
    let mut provider_tools: Vec<ProviderTool> = builtin_defs
        .iter()
        .filter(|t| builtin_names.contains(&t.name))
        .map(|t| ProviderTool {
            name: t.name.clone(),
            description: t.description.clone(),
            input_schema: t.input_schema.clone(),
        })
        .collect();
    // Computer use is only exposed when the feature is enabled AND the chat
    // runs with full access; otherwise its MCP tools stay hidden from the model.
    let computer_active = settings.computer_use_enabled && permission_mode == "full";
    let computer_servers: HashSet<String> = state
        .db
        .list_mcp()
        .unwrap_or_default()
        .into_iter()
        .filter(|s| s.is_computer_use())
        .map(|s| s.id)
        .collect();
    let mcp_bindings: Vec<ToolBinding> = state
        .mcp
        .tools_for_chat(req.mcp_server_ids.as_deref())
        .await
        .into_iter()
        .filter(|b| computer_active || !computer_servers.contains(&b.server_id))
        .collect();
    let mut mcp_server_names: Vec<String> = Vec::new();
    for b in &mcp_bindings {
        if !mcp_server_names.contains(&b.server_name) {
            mcp_server_names.push(b.server_name.clone());
        }
        provider_tools.push(ProviderTool {
            name: b.exposed_name.clone(),
            description: format!(
                "[MCP server: {}] {}",
                b.server_name,
                if b.description.trim().is_empty() { b.tool_name.clone() } else { b.description.clone() }
            ),
            input_schema: b.input_schema.clone(),
        });
    }

    let mut system = build_system_prompt(
        &state,
        &settings,
        &conv,
        &endpoint,
        &model,
        &mode,
        workspace_opt.as_deref(),
        &mcp_server_names,
        &req.skill_ids,
    );
    let style_id = req
        .style_id
        .clone()
        .filter(|s| !s.trim().is_empty())
        .unwrap_or_else(|| settings.default_style.clone());
    if let Some(instr) = crate::features::style_instructions(&state.db, &style_id) {
        system.push_str(&format!("\n<response_style>\n{}\n</response_style>\n", instr.trim()));
    }
    if computer_active && mcp_bindings.iter().any(|b| computer_servers.contains(&b.server_id)) {
        let prefix = mcp_bindings
            .iter()
            .find(|b| computer_servers.contains(&b.server_id))
            .and_then(|b| b.exposed_name.rfind("__").map(|i| b.exposed_name[..i + 2].to_string()))
            .unwrap_or_else(|| "mcp__Computer_Use__".to_string());
        system.push_str(&format!(
            "\n<computer_use>\nComputer use is enabled for this session (full access). You can inspect the desktop and control the mouse, keyboard, clipboard and granted applications through these MCP tools (prefix `{prefix}`): request_access, list_apps, list_granted_applications, open_application, screenshot, zoom, cursor_position, left_click, double_click, triple_click, right_click, middle_click, left_click_drag, mouse_move, scroll, type, key, hold_key, left_mouse_down, left_mouse_up, wait, switch_display, read_clipboard, write_clipboard, computer_batch, request_full_control, release_full_control, and app_* tools (app_list_windows, app_screenshot, app_zoom, app_ax_find, app_click, app_type, app_key, app_scroll, app_focus, app_drag, app_menu, app_read_element, app_batch, app_release, app_bring_to_current_space).\nRules:\n- FIRST call `{prefix}request_access` with the apps you need (the visible window's title or an app from list_apps) and a one-sentence reason. Every other action tool fails until access is granted.\n- Call `{prefix}screenshot` before coordinate actions. The image is downscaled for context, but click coordinates are read in the coordinate frame reported by the screenshot (the server scales them to the native screen). Coordinates always refer to the most recent screenshot, never to a zoom image.\n- Inspect the screenshot carefully before clicking; after actions take a fresh screenshot to verify. Use `{prefix}computer_batch` for predictable click/type/key sequences to save round trips.\n- Prefer app_* tools for a specific granted window (call app_screenshot first; supports element indexes from the element list). `app_menu` is Windows-only; on Linux use keyboard shortcuts.\n- Never touch settings, credentials, terminal commands that could harm the machine, or anything outside the user's task. Ask the user before destructive actions. Never type passwords or secrets unless the user explicitly asks.\n- Screenshots show the whole desktop on this engine (not filtered by app allowlist); ignore unrelated windows.\n</computer_use>\n"
        ));
    }

    let tx_events = tx.clone();
    let on_event = move |ev: ProviderEvent| match ev {
        ProviderEvent::BlockStart { index, kind } => emit(&tx_events, "block_start", json!({"index": index, "kind": kind})),
        ProviderEvent::TextDelta { index, text } => emit(&tx_events, "delta", json!({"index": index, "text": text})),
        ProviderEvent::ThinkingDelta { index, thinking } => {
            emit(&tx_events, "thinking_delta", json!({"index": index, "thinking": thinking}))
        }
        ProviderEvent::ToolStart { index, id, name } => {
            emit(&tx_events, "tool_start", json!({"index": index, "id": id, "name": name}))
        }
        ProviderEvent::ToolDelta { index, partial_json } => {
            emit(&tx_events, "tool_delta", json!({"index": index, "partial_json": partial_json}))
        }
        ProviderEvent::BlockDone { index, block } => emit(&tx_events, "block_done", json!({"index": index, "block": block})),
    };

    // ----- model / tool loop -----
    const MAX_ITERATIONS: usize = 8;
    let mut cancelled = false;
    for iteration in 0..MAX_ITERATIONS {
        if cancel_token.load(Ordering::SeqCst) {
            cancelled = true;
            break;
        }
        emit(&tx, "message_start", json!({"role": "assistant", "iteration": iteration}));
        let turn = providers::stream_turn(
            &state.http,
            &endpoint,
            &model,
            &system,
            &history,
            &provider_tools,
            thinking,
            &effort,
            cancel_token.clone(),
            &on_event,
        )
        .await?;

        let input_tokens = turn
            .usage
            .get("input_tokens")
            .or_else(|| turn.usage.get("prompt_tokens"))
            .and_then(|v| v.as_u64())
            .unwrap_or(0);
        let output_tokens = turn
            .usage
            .get("output_tokens")
            .or_else(|| turn.usage.get("completion_tokens"))
            .and_then(|v| v.as_u64())
            .unwrap_or(0);
        if input_tokens > 0 || output_tokens > 0 {
            crate::features::record_usage(&state.db, &model, &conv_id, input_tokens, output_tokens, "chat");
        }

        let turn_cancelled = turn.stop_reason == "cancelled" || cancel_token.load(Ordering::SeqCst);
        let mut blocks: Vec<Block> = turn
            .blocks
            .into_iter()
            .filter(|b| !matches!(b, Block::Text { text, .. } if text.is_empty()))
            .collect();
        if turn_cancelled {
            if !blocks.is_empty() {
                let saved = if incognito {
                    Message {
                        id: new_id("msg"),
                        conversation_id: conv_id.clone(),
                        role: "assistant".into(),
                        blocks: blocks.clone(),
                        endpoint_id: Some(endpoint.id.clone()),
                        model: Some(model.clone()),
                        created_at: now(),
                    }
                } else {
                    state.db.add_message(&conv_id, "assistant", &blocks, Some(&endpoint.id), Some(&model))?
                };
                history.push(saved.clone());
                persist_incognito(&state, &conv, &history);
                emit(
                    &tx,
                    "message",
                    json!({"message": saved, "stop_reason": "cancelled", "usage": turn.usage}),
                );
            }
            cancelled = true;
            break;
        }
        if blocks.is_empty() {
            blocks.push(Block::text("(The model returned an empty response.)"));
        }
        let saved = if incognito {
            Message {
                id: new_id("msg"),
                conversation_id: conv_id.clone(),
                role: "assistant".into(),
                blocks: blocks.clone(),
                endpoint_id: Some(endpoint.id.clone()),
                model: Some(model.clone()),
                created_at: now(),
            }
        } else {
            state.db.add_message(&conv_id, "assistant", &blocks, Some(&endpoint.id), Some(&model))?
        };
        history.push(saved.clone());
        persist_incognito(&state, &conv, &history);
        emit(
            &tx,
            "message",
            json!({"message": saved, "stop_reason": turn.stop_reason, "usage": turn.usage}),
        );

        let tool_uses: Vec<(String, String, Value)> = blocks
            .iter()
            .filter_map(|b| match b {
                Block::ToolUse { id, name, input } => Some((id.clone(), name.clone(), input.clone())),
                _ => None,
            })
            .collect();
        if tool_uses.is_empty() {
            break;
        }
        if iteration + 1 >= MAX_ITERATIONS {
            bail!("Tool loop limit reached ({MAX_ITERATIONS} model turns). The task may be too large for a single chat turn.");
        }

        let ctx = ToolContext {
            db: &state.db,
            http: &state.http,
            settings: &settings,
            mode: &mode,
            workspace: workspace_opt.clone(),
            permission_mode: &permission_mode,
        };
        let approved_ctx = ToolContext {
            db: &state.db,
            http: &state.http,
            settings: &settings,
            mode: &mode,
            workspace: workspace_opt.clone(),
            permission_mode: "full",
        };
        let mut result_blocks = Vec::new();
        for (id, name, input) in tool_uses {
            if cancel_token.load(Ordering::SeqCst) {
                cancelled = true;
                break;
            }
            let needs_approval = permission_mode == "ask" && matches!(name.as_str(), "write_file" | "edit_file" | "run_command");
            let mut user_denied = false;
            if needs_approval {
                let approval_id = new_id("appr");
                let rx = state.register_approval(&approval_id);
                emit(
                    &tx,
                    "approval_request",
                    json!({"id": approval_id, "tool": name, "input": input, "conversation_id": conv_id}),
                );
                let decision = tokio::select! {
                    res = tokio::time::timeout(std::time::Duration::from_secs(180), rx) => {
                        match res {
                            Ok(Ok(v)) => Some(v),
                            Ok(Err(_)) => Some(false),
                            Err(_) => Some(false),
                        }
                    }
                    _ = async {
                        while !cancel_token.load(Ordering::SeqCst) {
                            tokio::time::sleep(std::time::Duration::from_millis(150)).await;
                        }
                    } => None,
                };
                state.approvals.lock().unwrap().remove(&approval_id);
                match decision {
                    Some(true) => {}
                    Some(false) => user_denied = true,
                    None => {
                        cancelled = true;
                        break;
                    }
                }
                emit(&tx, "approval_resolved", json!({"id": approval_id, "approved": !user_denied}));
            }
            emit(&tx, "tool_exec_start", json!({"id": id, "name": name, "input": input}));
            let active_ctx = if needs_approval && !user_denied { &approved_ctx } else { &ctx };
            let (output, is_error) = if user_denied {
                (
                    ToolOutput {
                        text: "The user denied this tool action. Ask the user how they would like to proceed or suggest switching the permission mode.".into(),
                        images: Vec::new(),
                    },
                    true,
                )
            } else {
                match execute_tool(&state, active_ctx, &builtin_names, &mcp_bindings, &name, &input).await {
                    Ok(o) => (o, false),
                    Err(e) => (ToolOutput { text: e, images: Vec::new() }, true),
                }
            };
            let content = output.text;
            let images = output.images;
            let mut result_event = json!({"tool_use_id": id, "name": name, "content": content, "is_error": is_error});
            if !images.is_empty() {
                result_event["images"] = serde_json::to_value(&images).unwrap_or_else(|_| json!([]));
            }
            emit(&tx, "tool_result", result_event);
            result_blocks.push(Block::ToolResult { tool_use_id: id, name, content, is_error, images });
            if cancel_token.load(Ordering::SeqCst) {
                cancelled = true;
                break;
            }
        }
        if !result_blocks.is_empty() {
            let tool_msg = if incognito {
                Message {
                    id: new_id("msg"),
                    conversation_id: conv_id.clone(),
                    role: "tool".into(),
                    blocks: result_blocks,
                    endpoint_id: None,
                    model: None,
                    created_at: now(),
                }
            } else {
                state.db.add_message(&conv_id, "tool", &result_blocks, None, None)?
            };
            history.push(tool_msg.clone());
            persist_incognito(&state, &conv, &history);
            emit(&tx, "message", json!({"message": tool_msg}));
        }
        if cancelled {
            break;
        }
    }

    if cancelled {
        if incognito {
            persist_incognito(&state, &conv, &history);
        }
        emit(&tx, "done", json!({"conversation_id": conv_id, "title": conv.title, "cancelled": true}));
        return Ok(());
    }
    if incognito {
        // Refresh the stored conversation metadata (message count etc. is derived by the client).
        persist_incognito(&state, &conv, &history);
    }
    emit(&tx, "done", json!({"conversation_id": conv_id, "title": conv.title, "cancelled": false}));
    Ok(())
}
