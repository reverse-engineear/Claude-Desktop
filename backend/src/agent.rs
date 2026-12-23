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
use tokio::sync::mpsc::UnboundedSender;

pub type EventTx = UnboundedSender<ChatEvent>;

pub fn emit(tx: &EventTx, kind: &str, data: Value) {
    let _ = tx.send(event(kind, data));
}

pub async fn run_chat(state: AppState, req: ChatRequest, tx: EventTx) {
    if let Err(e) = run_chat_inner(state, req, tx.clone()).await {
        let _ = tx.send(event("error", json!({"message": format!("{e:#}")})));
    }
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

fn flatten_mcp_result(v: &Value) -> String {
    let mut parts: Vec<String> = Vec::new();
    if let Some(arr) = v.get("content").and_then(|c| c.as_array()) {
        for item in arr {
            match item.get("type").and_then(|t| t.as_str()).unwrap_or("") {
                "text" => {
                    if let Some(t) = item.get("text").and_then(|t| t.as_str()) {
                        parts.push(t.to_string());
                    }
                }
                "image" => {
                    let mime = item.get("mimeType").and_then(|m| m.as_str()).unwrap_or("image");
                    parts.push(format!("[image content: {mime}]"));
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
    if parts.is_empty() {
        parts.push(serde_json::to_string(v).unwrap_or_else(|_| "null".into()));
    }
    let joined = parts.join("\n");
    if joined.chars().count() > 40000 {
        format!("{}…[truncated]", joined.chars().take(40000).collect::<String>())
    } else {
        joined
    }
}

async fn execute_tool(
    state: &AppState,
    ctx: &ToolContext<'_>,
    builtin_names: &HashSet<String>,
    mcp_bindings: &[ToolBinding],
    name: &str,
    input: &Value,
) -> std::result::Result<String, String> {
    if builtin_names.contains(name) {
        return tools::run_builtin(name, input, ctx).await;
    }
    if let Some(b) = mcp_bindings.iter().find(|b| b.exposed_name == name) {
        let args = if input.is_object() { input.clone() } else { json!({}) };
        return match state.mcp.call_tool(&b.server_id, &b.tool_name, args).await {
            Ok(v) => {
                let is_err = v.get("isError").and_then(|x| x.as_bool()).unwrap_or(false);
                let text = flatten_mcp_result(&v);
                if is_err { Err(text) } else { Ok(text) }
            }
            Err(e) => Err(format!("MCP tool call failed: {e:#}")),
        };
    }
    Err(format!("Unknown tool '{name}'. Use only the tools that were provided."))
}

async fn run_chat_inner(state: AppState, req: ChatRequest, tx: EventTx) -> Result<()> {
    let settings = state.db.get_settings().unwrap_or_default();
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
    let builtin_names: HashSet<String> = builtin_defs.iter().map(|t| t.name.clone()).collect();
    let mut provider_tools: Vec<ProviderTool> = builtin_defs
        .iter()
        .map(|t| ProviderTool {
            name: t.name.clone(),
            description: t.description.clone(),
            input_schema: t.input_schema.clone(),
        })
        .collect();
    let mcp_bindings = state.mcp.tools_for_chat(req.mcp_server_ids.as_deref()).await;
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

    let system = build_system_prompt(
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
    for iteration in 0..MAX_ITERATIONS {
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
            &on_event,
        )
        .await?;

        let mut blocks: Vec<Block> = turn
            .blocks
            .into_iter()
            .filter(|b| !matches!(b, Block::Text { text, .. } if text.is_empty()))
            .collect();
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
        let mut result_blocks = Vec::new();
        for (id, name, input) in tool_uses {
            emit(&tx, "tool_exec_start", json!({"id": id, "name": name, "input": input}));
            let (content, is_error) = match execute_tool(&state, &ctx, &builtin_names, &mcp_bindings, &name, &input).await {
                Ok(s) => (s, false),
                Err(e) => (e, true),
            };
            emit(
                &tx,
                "tool_result",
                json!({"tool_use_id": id, "name": name, "content": content, "is_error": is_error}),
            );
            result_blocks.push(Block::ToolResult { tool_use_id: id, name, content, is_error });
        }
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

    if incognito {
        // Refresh the stored conversation metadata (message count etc. is derived by the client).
        persist_incognito(&state, &conv, &history);
    }
    emit(&tx, "done", json!({"conversation_id": conv_id, "title": conv.title}));
    Ok(())
}
