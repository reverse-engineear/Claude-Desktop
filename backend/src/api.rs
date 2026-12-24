use crate::agent;
use crate::db::normalize_provider;
use crate::models::*;
use crate::providers;
use crate::state::{AppState, IncognitoChat};
use axum::extract::ws::{Message as WsMessage, WebSocket, WebSocketUpgrade};
use axum::extract::{Path, Query, State};
use axum::http::{header, HeaderValue, StatusCode};
use axum::response::sse::{Event as SseEvent, KeepAlive, Sse};
use axum::response::{IntoResponse, Response};
use axum::routing::{delete, get, post, put};
use axum::{Json, Router};
use bytes::Bytes;
use futures_util::{SinkExt, StreamExt};
use serde::Deserialize;
use serde_json::{json, Value};
use std::convert::Infallible;
use std::path::{Path as FsPath, PathBuf};
use std::time::Duration;

pub struct ApiError {
    status: StatusCode,
    message: String,
}

impl ApiError {
    fn new(status: StatusCode, message: impl Into<String>) -> Self {
        Self { status, message: message.into() }
    }
    fn bad(message: impl Into<String>) -> Self {
        Self::new(StatusCode::BAD_REQUEST, message)
    }
    fn not_found(message: impl Into<String>) -> Self {
        Self::new(StatusCode::NOT_FOUND, message)
    }
    fn internal(e: impl std::fmt::Display) -> Self {
        Self::new(StatusCode::INTERNAL_SERVER_ERROR, e.to_string())
    }
}

impl From<anyhow::Error> for ApiError {
    fn from(e: anyhow::Error) -> Self {
        Self::internal(format!("{e:#}"))
    }
}

impl IntoResponse for ApiError {
    fn into_response(self) -> Response {
        (self.status, Json(json!({"error": self.message}))).into_response()
    }
}

type ApiResult<T> = std::result::Result<T, ApiError>;

pub fn router(state: AppState) -> Router {
    let api = Router::new()
        .route("/health", get(health))
        .route("/settings", get(get_settings).patch(patch_settings))
        .route("/catalog", get(catalog))
        .route("/models", get(list_models))
        .route("/endpoints", get(list_endpoints).post(create_endpoint))
        .route("/endpoints/{id}", put(update_endpoint).delete(delete_endpoint))
        .route("/endpoints/{id}/test", post(test_endpoint))
        .route("/endpoints/{id}/models/refresh", post(refresh_endpoint_models))
        .route("/projects", get(list_projects).post(create_project))
        .route("/projects/{id}", put(update_project).delete(delete_project))
        .route("/conversations", get(list_conversations).post(create_conversation))
        .route("/conversations/{id}", get(get_conversation).put(update_conversation).delete(delete_conversation))
        .route("/conversations/{id}/export", get(export_conversation))
        .route("/conversations/{id}/cancel", post(cancel_conversation))
        .route("/chat", post(chat_once))
        .route("/chat/cancel", post(cancel_chat))
        .route("/chat/stream", post(chat_stream))
        .route("/ws", get(ws_chat))
        .route("/artifacts", get(list_artifacts))
        .route("/skills", get(list_skills).post(create_skill))
        .route("/skills/import", post(import_skill))
        .route("/skills/import_file", post(import_skill_file))
        .route("/skills/{id}", put(update_skill).delete(delete_skill))
        .route("/skills/{id}/toggle", post(toggle_skill))
        .route("/mcp", get(list_mcp).post(create_mcp))
        .route("/mcp/import", post(import_mcp))
        .route("/mcp/{id}", put(update_mcp).delete(delete_mcp))
        .route("/mcp/{id}/connect", post(connect_mcp))
        .route("/mcp/{id}/disconnect", post(disconnect_mcp))
        .route("/mcp/{id}/call", post(call_mcp_tool))
        .route("/mcp/{id}/read_resource", post(read_mcp_resource))
        .route("/mcp/{id}/get_prompt", post(get_mcp_prompt))
        .route("/memories", get(list_memories).post(add_memory))
        .route("/memories/{id}", delete(delete_memory))
        .route("/fs/roots", get(fs_roots))
        .route("/fs/list", get(fs_list))
        .route("/fs/tree", get(fs_tree))
        .route("/fs/file", get(fs_read_file).post(fs_write_file));

    Router::new()
        .nest("/api", api)
        .layer(tower_http::cors::CorsLayer::permissive())
        .layer(tower_http::trace::TraceLayer::new_for_http())
        .with_state(state)
}

// ---------------------------------------------------------------------------
// Health & settings
// ---------------------------------------------------------------------------

async fn health(State(state): State<AppState>) -> Json<Value> {
    Json(json!({
        "ok": true,
        "name": "claude-desktop-clone",
        "version": APP_VERSION,
        "data_dir": state.db.data_dir.to_string_lossy(),
        "time": now(),
        "providers": ["anthropic", "openai"],
    }))
}

async fn get_settings(State(state): State<AppState>) -> ApiResult<Json<AppSettings>> {
    Ok(Json(state.db.get_settings()?))
}

async fn patch_settings(State(state): State<AppState>, Json(patch): Json<SettingsPatch>) -> ApiResult<Json<AppSettings>> {
    let mut s = state.db.get_settings()?;
    if let Some(v) = patch.theme {
        s.theme = match v.as_str() {
            "light" | "dark" | "system" => v,
            _ => "system".into(),
        };
    }
    if let Some(v) = patch.display_name {
        s.display_name = if v.trim().is_empty() { "there".into() } else { v.trim().to_string() };
    }
    if let Some(v) = patch.default_endpoint_id {
        s.default_endpoint_id = if v.is_empty() { None } else { Some(v) };
    }
    if let Some(v) = patch.default_model {
        s.default_model = if v.is_empty() { None } else { Some(v) };
    }
    if let Some(v) = patch.custom_instructions {
        s.custom_instructions = v;
    }
    if let Some(v) = patch.memory_enabled {
        s.memory_enabled = v;
    }
    if let Some(v) = patch.send_on_enter {
        s.send_on_enter = v;
    }
    if let Some(v) = patch.show_thinking {
        s.show_thinking = v;
    }
    if let Some(v) = patch.default_thinking {
        s.default_thinking = v;
    }
    if let Some(v) = patch.default_effort {
        s.default_effort = if EFFORT_LEVELS.contains(&v.as_str()) { v } else { "medium".into() };
    }
    if let Some(v) = patch.enable_fetch_url {
        s.enable_fetch_url = v;
    }
    if let Some(v) = patch.show_tool_details {
        s.show_tool_details = v;
    }
    if let Some(v) = patch.computer_use_enabled {
        s.computer_use_enabled = v;
    }
    state.db.save_settings(&s)?;
    Ok(Json(s))
}

// ---------------------------------------------------------------------------
// Catalog / endpoints / models
// ---------------------------------------------------------------------------

async fn catalog() -> Json<Value> {
    let anthropic: Vec<Value> = ANTHROPIC_CATALOG
        .iter()
        .map(|(id, name, desc, badge)| json!({"id": id, "name": name, "description": desc, "badge": badge}))
        .collect();
    Json(json!({"anthropic": anthropic, "effort_levels": EFFORT_LEVELS}))
}

async fn list_models(State(state): State<AppState>) -> ApiResult<Json<Vec<ModelInfo>>> {
    let endpoints = state.db.list_endpoints()?;
    let mut out = Vec::new();
    for ep in endpoints {
        let mut models = ep.models.clone();
        if let Some(dm) = &ep.default_model {
            if !models.contains(dm) {
                models.insert(0, dm.clone());
            }
        }
        for id in models {
            let (name, description, badge, ctx, caps, efforts): (String, String, String, u32, Vec<String>, Vec<String>) =
                if ep.provider == "anthropic" {
                    let (n, d) = anthropic_model_info(&id);
                    let badge = ANTHROPIC_CATALOG
                        .iter()
                        .find(|(mid, ..)| *mid == id)
                        .map(|(_, _, _, b)| b.to_string())
                        .unwrap_or_default();
                    let caps = vec!["vision".into(), "tools".into(), "thinking".into(), "pdf".into()];
                    (n, d, badge, 200_000, caps, EFFORT_LEVELS.iter().map(|s| s.to_string()).collect())
                } else {
                    let lower = id.to_lowercase();
                    let caps = if lower.contains("gpt-4o") || lower.contains("gpt-4.1") || lower.contains("gpt-5") || lower.contains("vision") || lower.contains("vl") {
                        vec!["vision".into(), "tools".into()]
                    } else {
                        vec!["tools".into()]
                    };
                    let efforts = if lower.starts_with("gpt-5") || lower.starts_with("o1") || lower.starts_with("o3") || lower.starts_with("o4") {
                        vec!["low".into(), "medium".into(), "high".into()]
                    } else {
                        vec![]
                    };
                    (id.clone(), "OpenAI-compatible model".into(), String::new(), 128_000, caps, efforts)
                };
            out.push(ModelInfo {
                id,
                name,
                description,
                badge,
                provider: ep.provider.clone(),
                endpoint_id: ep.id.clone(),
                endpoint_name: ep.name.clone(),
                context_window: ctx,
                capabilities: caps,
                effort_levels: efforts,
            });
        }
    }
    Ok(Json(out))
}

async fn list_endpoints(State(state): State<AppState>) -> ApiResult<Json<Vec<EndpointView>>> {
    Ok(Json(state.db.list_endpoints()?.into_iter().map(EndpointView::from).collect()))
}

async fn create_endpoint(State(state): State<AppState>, Json(input): Json<EndpointInput>) -> ApiResult<Json<EndpointView>> {
    if input.name.trim().is_empty() {
        return Err(ApiError::bad("Endpoint name is required"));
    }
    if input.base_url.trim().is_empty() {
        return Err(ApiError::bad("Base URL is required"));
    }
    let normalized = normalize_provider(&input.provider);
    if !matches!(normalized.as_str(), "anthropic" | "openai") {
        return Err(ApiError::bad("Provider must be 'anthropic' or 'openai'"));
    }
    let created = state.db.create_endpoint(&input)?;
    Ok(Json(EndpointView::from(created)))
}

async fn update_endpoint(
    State(state): State<AppState>,
    Path(id): Path<String>,
    Json(input): Json<EndpointInput>,
) -> ApiResult<Json<EndpointView>> {
    if state.db.get_endpoint(&id)?.is_none() {
        return Err(ApiError::not_found("Endpoint not found"));
    }
    let normalized = normalize_provider(&input.provider);
    if !matches!(normalized.as_str(), "anthropic" | "openai") {
        return Err(ApiError::bad("Provider must be 'anthropic' or 'openai'"));
    }
    let updated = state.db.update_endpoint(&id, &input)?;
    Ok(Json(EndpointView::from(updated)))
}

async fn delete_endpoint(State(state): State<AppState>, Path(id): Path<String>) -> ApiResult<Json<Value>> {
    state.db.delete_endpoint(&id)?;
    Ok(Json(json!({"ok": true})))
}

async fn test_endpoint(State(state): State<AppState>, Path(id): Path<String>) -> ApiResult<Json<Value>> {
    let ep = state.db.get_endpoint(&id)?.ok_or_else(|| ApiError::not_found("Endpoint not found"))?;
    match providers::fetch_remote_models(&state.http, &ep).await {
        Ok(models) => Ok(Json(json!({
            "ok": true,
            "message": format!("Connected to {} ({} models available)", ep.name, models.len()),
            "models": models,
            "url": providers::endpoint_url_for_test(&ep),
        }))),
        Err(e) => Ok(Json(json!({"ok": false, "message": format!("{e:#}"), "url": providers::endpoint_url_for_test(&ep)}))),
    }
}

async fn refresh_endpoint_models(State(state): State<AppState>, Path(id): Path<String>) -> ApiResult<Json<Value>> {
    let ep = state.db.get_endpoint(&id)?.ok_or_else(|| ApiError::not_found("Endpoint not found"))?;
    let models = providers::fetch_remote_models(&state.http, &ep)
        .await
        .map_err(|e| ApiError::new(StatusCode::BAD_GATEWAY, format!("{e:#}")))?;
    let default = ep
        .default_model
        .clone()
        .filter(|d| models.contains(d))
        .or_else(|| models.first().cloned());
    state.db.set_endpoint_models(&id, &models, default.as_deref())?;
    let updated = state.db.get_endpoint(&id)?.map(EndpointView::from);
    Ok(Json(json!({"models": models, "endpoint": updated})))
}

// ---------------------------------------------------------------------------
// Projects
// ---------------------------------------------------------------------------

async fn list_projects(State(state): State<AppState>) -> ApiResult<Json<Vec<Project>>> {
    Ok(Json(state.db.list_projects()?))
}

async fn create_project(State(state): State<AppState>, Json(input): Json<ProjectInput>) -> ApiResult<Json<Project>> {
    if input.name.trim().is_empty() {
        return Err(ApiError::bad("Project name is required"));
    }
    Ok(Json(state.db.create_project(&input)?))
}

async fn update_project(
    State(state): State<AppState>,
    Path(id): Path<String>,
    Json(input): Json<ProjectInput>,
) -> ApiResult<Json<Project>> {
    if state.db.get_project(&id)?.is_none() {
        return Err(ApiError::not_found("Project not found"));
    }
    Ok(Json(state.db.update_project(&id, &input)?))
}

async fn delete_project(State(state): State<AppState>, Path(id): Path<String>) -> ApiResult<Json<Value>> {
    state.db.delete_project(&id)?;
    Ok(Json(json!({"ok": true})))
}

// ---------------------------------------------------------------------------
// Conversations
// ---------------------------------------------------------------------------

#[derive(Debug, Deserialize, Default)]
struct ConversationQuery {
    project_id: Option<String>,
    mode: Option<String>,
    include_incognito: Option<bool>,
    q: Option<String>,
}

fn blocks_match_query(blocks: &[Block], needle_lower: &str) -> bool {
    let raw = serde_json::to_string(blocks).unwrap_or_default();
    raw.to_lowercase().contains(needle_lower)
}

async fn list_conversations(
    State(state): State<AppState>,
    Query(q): Query<ConversationQuery>,
) -> ApiResult<Json<Vec<Conversation>>> {
    let include_incognito = q.include_incognito.unwrap_or(false);
    let search = q.q.as_deref().map(str::trim).filter(|s| !s.is_empty());
    let mut list = state.db.search_conversations(
        q.project_id.as_deref().filter(|s| !s.is_empty()),
        q.mode.as_deref().filter(|s| !s.is_empty()),
        include_incognito,
        search,
    )?;
    if include_incognito {
        let needle = search.map(|s| s.to_lowercase());
        let inc: Vec<Conversation> = state
            .incognito
            .lock()
            .unwrap()
            .values()
            .filter(|chat| match &needle {
                Some(needle) => {
                    chat.conversation.title.to_lowercase().contains(needle)
                        || chat.messages.iter().any(|m| blocks_match_query(&m.blocks, needle))
                }
                None => true,
            })
            .map(|c| c.conversation.clone())
            .collect();
        list.extend(inc);
        list.sort_by(|a, b| b.updated_at.cmp(&a.updated_at));
    }
    Ok(Json(list))
}

async fn cancel_conversation(State(state): State<AppState>, Path(id): Path<String>) -> Json<Value> {
    state.cancel_conversation(&id);
    Json(json!({"ok": true, "cancelling": true}))
}

async fn cancel_chat(State(state): State<AppState>, Json(body): Json<Value>) -> ApiResult<Json<Value>> {
    let id = body
        .get("conversation_id")
        .and_then(|v| v.as_str())
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .ok_or_else(|| ApiError::bad("conversation_id is required"))?;
    state.cancel_conversation(id);
    Ok(Json(json!({"ok": true, "cancelling": true})))
}

async fn create_conversation(State(state): State<AppState>, Json(input): Json<ConversationCreate>) -> ApiResult<Json<Conversation>> {
    let settings = state.db.get_settings()?;
    let endpoints = state.db.list_endpoints()?;
    let endpoint = match input.endpoint_id.as_ref().filter(|s| !s.is_empty()) {
        Some(id) => endpoints
            .iter()
            .find(|e| &e.id == id)
            .cloned()
            .ok_or_else(|| ApiError::bad(format!("Endpoint not found: {id}")))?,
        None => endpoints
            .iter()
            .find(|e| Some(&e.id) == settings.default_endpoint_id.as_ref())
            .or_else(|| endpoints.first())
            .cloned()
            .ok_or_else(|| ApiError::bad("No endpoints configured"))?,
    };
    let model = input
        .model
        .clone()
        .filter(|m| !m.trim().is_empty())
        .or_else(|| endpoint.default_model.clone())
        .or_else(|| endpoint.models.first().cloned())
        .or_else(|| settings.default_model.clone())
        .unwrap_or_default();
    let mut conv = if input.incognito {
        let ts = now();
        Conversation {
            id: new_id("conv"),
            title: input.title.clone().filter(|t| !t.trim().is_empty()).unwrap_or_else(|| "New chat".into()),
            project_id: input.project_id.clone(),
            endpoint_id: endpoint.id.clone(),
            model,
            system_prompt: input.system_prompt.clone().unwrap_or_default(),
            effort: input.effort.clone().unwrap_or_else(|| settings.default_effort.clone()),
            thinking: input.thinking.unwrap_or(settings.default_thinking),
            incognito: true,
            mode: input.mode.clone().unwrap_or_else(default_mode),
            workspace_path: input.workspace_path.clone().unwrap_or_default(),
            permission_mode: input.permission_mode.clone().unwrap_or_else(default_permission),
            created_at: ts.clone(),
            updated_at: ts,
            message_count: 0,
        }
    } else {
        let effort = input.effort.clone().unwrap_or_else(|| settings.default_effort.clone());
        let mut created = state.db.create_conversation(&input, &endpoint.id, &model, &effort)?;
        if let Some(thinking) = input.thinking {
            created = state.db.update_conversation(&created.id, &ConversationUpdate { thinking: Some(thinking), ..Default::default() })?;
        }
        created
    };
    if conv.incognito {
        state.put_incognito(IncognitoChat { conversation: conv.clone(), messages: vec![] });
    }
    conv.message_count = 0;
    Ok(Json(conv))
}

async fn get_conversation(State(state): State<AppState>, Path(id): Path<String>) -> ApiResult<Json<ConversationDetail>> {
    if let Some(detail) = state.db.conversation_detail(&id)? {
        return Ok(Json(detail));
    }
    if let Some(chat) = state.get_incognito(&id) {
        let mut conv = chat.conversation;
        conv.message_count = chat.messages.len() as i64;
        return Ok(Json(ConversationDetail { conversation: conv, messages: chat.messages }));
    }
    Err(ApiError::not_found("Conversation not found"))
}

async fn update_conversation(
    State(state): State<AppState>,
    Path(id): Path<String>,
    Json(update): Json<ConversationUpdate>,
) -> ApiResult<Json<Conversation>> {
    if state.db.get_conversation(&id)?.is_some() {
        return Ok(Json(state.db.update_conversation(&id, &update)?));
    }
    if let Some(mut chat) = state.get_incognito(&id) {
        let c = &mut chat.conversation;
        if let Some(t) = &update.title {
            if !t.trim().is_empty() {
                c.title = t.trim().to_string();
            }
        }
        if let Some(p) = &update.project_id {
            c.project_id = p.clone();
        }
        if let Some(e) = &update.endpoint_id {
            c.endpoint_id = e.clone();
        }
        if let Some(m) = &update.model {
            c.model = m.clone();
        }
        if let Some(s) = &update.system_prompt {
            c.system_prompt = s.clone();
        }
        if let Some(e) = &update.effort {
            c.effort = e.clone();
        }
        if let Some(t) = update.thinking {
            c.thinking = t;
        }
        if let Some(m) = &update.mode {
            c.mode = m.clone();
        }
        if let Some(w) = &update.workspace_path {
            c.workspace_path = w.clone();
        }
        if let Some(p) = &update.permission_mode {
            c.permission_mode = p.clone();
        }
        c.updated_at = now();
        let out = c.clone();
        state.put_incognito(chat);
        return Ok(Json(out));
    }
    Err(ApiError::not_found("Conversation not found"))
}

async fn delete_conversation(State(state): State<AppState>, Path(id): Path<String>) -> ApiResult<Json<Value>> {
    state.db.delete_conversation(&id)?;
    state.remove_incognito(&id);
    Ok(Json(json!({"ok": true})))
}

async fn export_conversation(State(state): State<AppState>, Path(id): Path<String>) -> ApiResult<Response> {
    let detail = if let Some(d) = state.db.conversation_detail(&id)? {
        d
    } else if let Some(chat) = state.get_incognito(&id) {
        ConversationDetail { conversation: chat.conversation, messages: chat.messages }
    } else {
        return Err(ApiError::not_found("Conversation not found"));
    };
    let mut md = String::new();
    md.push_str(&format!("# {}\n\n", detail.conversation.title));
    md.push_str(&format!(
        "_Model: {} · Exported: {}_\n\n",
        detail.conversation.model,
        chrono::Utc::now().format("%Y-%m-%d %H:%M UTC")
    ));
    for m in &detail.messages {
        let role = match m.role.as_str() {
            "assistant" => "Assistant",
            "tool" => "Tool",
            _ => "User",
        };
        md.push_str(&format!("## {role}\n\n"));
        for b in &m.blocks {
            match b {
                Block::Text { text, .. } => {
                    md.push_str(text);
                    md.push_str("\n\n");
                }
                Block::Thinking { thinking, .. } => {
                    md.push_str("<details><summary>Thinking</summary>\n\n");
                    md.push_str(thinking);
                    md.push_str("\n\n</details>\n\n");
                }
                Block::ToolUse { name, input, .. } => {
                    md.push_str(&format!("**Tool call:** `{name}`\n\n```json\n{}\n```\n\n", serde_json::to_string_pretty(input).unwrap_or_default()));
                }
                Block::ToolResult { name, content, images, .. } => {
                    md.push_str(&format!("**Tool result:** `{name}`\n\n```\n{}\n```\n\n", content.chars().take(4000).collect::<String>()));
                    if !images.is_empty() {
                        md.push_str(&format!("_({} image(s) returned by this tool are shown in the app)_\n\n", images.len()));
                    }
                }
                Block::Attachment { name, .. } => {
                    md.push_str(&format!("_[Attachment: {name}]_\n\n"));
                }
                Block::Error { message } => md.push_str(&format!("_Error: {message}_\n\n")),
            }
        }
    }
    let filename = format!("{}.md", detail.conversation.id);
    let mut resp = md.into_response();
    resp.headers_mut().insert(header::CONTENT_TYPE, HeaderValue::from_static("text/markdown; charset=utf-8"));
    if let Ok(v) = HeaderValue::from_str(&format!("attachment; filename=\"{filename}\"")) {
        resp.headers_mut().insert(header::CONTENT_DISPOSITION, v);
    }
    Ok(resp)
}

// ---------------------------------------------------------------------------
// Chat (non-streaming, SSE, WebSocket)
// ---------------------------------------------------------------------------

async fn chat_once(State(state): State<AppState>, Json(req): Json<ChatRequest>) -> ApiResult<Json<Value>> {
    let (tx, mut rx) = tokio::sync::mpsc::unbounded_channel::<ChatEvent>();
    let st = state.clone();
    let handle = tokio::spawn(async move {
        agent::run_chat(st, req, tx).await;
    });
    let mut error: Option<String> = None;
    let mut conversation_id: Option<String> = None;
    while let Some(ev) = rx.recv().await {
        match ev.event_type.as_str() {
            "error" => error = ev.data.get("message").and_then(|m| m.as_str()).map(|s| s.to_string()),
            "done" => conversation_id = ev.data.get("conversation_id").and_then(|v| v.as_str()).map(|s| s.to_string()),
            _ => {}
        }
    }
    let _ = handle.await;
    if let Some(e) = error {
        return Err(ApiError::new(StatusCode::BAD_GATEWAY, e));
    }
    let Some(cid) = conversation_id else {
        return Err(ApiError::internal("Chat ended without a conversation id"));
    };
    let detail = if let Some(d) = state.db.conversation_detail(&cid)? {
        d
    } else if let Some(chat) = state.get_incognito(&cid) {
        ConversationDetail { conversation: chat.conversation, messages: chat.messages }
    } else {
        return Err(ApiError::not_found("Conversation not found after chat"));
    };
    Ok(Json(json!({
        "conversation_id": cid,
        "conversation": detail.conversation,
        "messages": detail.messages,
    })))
}

async fn chat_stream(State(state): State<AppState>, Json(req): Json<ChatRequest>) -> Sse<impl futures_util::Stream<Item = Result<SseEvent, Infallible>>> {
    let (tx, rx) = tokio::sync::mpsc::unbounded_channel::<ChatEvent>();
    tokio::spawn(async move {
        agent::run_chat(state, req, tx).await;
    });
    let stream = tokio_stream::wrappers::UnboundedReceiverStream::new(rx).map(|ev| {
        let data = serde_json::to_string(&ev).unwrap_or_else(|_| "{}".into());
        Ok::<SseEvent, Infallible>(SseEvent::default().data(data))
    });
    Sse::new(stream).keep_alive(KeepAlive::new().interval(Duration::from_secs(15)))
}

async fn ws_chat(ws: WebSocketUpgrade, State(state): State<AppState>) -> Response {
    ws.on_upgrade(move |socket| handle_ws(socket, state))
}

async fn handle_ws(socket: WebSocket, state: AppState) {
    let (mut sink, mut stream) = socket.split();
    let (tx, mut rx) = tokio::sync::mpsc::unbounded_channel::<ChatEvent>();

    let writer = tokio::spawn(async move {
        while let Some(ev) = rx.recv().await {
            let data = serde_json::to_string(&ev).unwrap_or_else(|_| "{}".into());
            let terminal = ev.event_type == "done" || ev.event_type == "error";
            if sink.send(WsMessage::Text(data.into())).await.is_err() {
                break;
            }
            if terminal {
                let _ = sink.send(WsMessage::Text("{\"type\":\"stream_end\"}".into())).await;
            }
        }
    });

    while let Some(Ok(msg)) = stream.next().await {
        match msg {
            WsMessage::Text(text) => {
                let Ok(value) = serde_json::from_str::<Value>(&text) else {
                    let _ = tx.send(event("error", json!({"message": "Invalid JSON chat request"})));
                    continue;
                };
                // Allow either a raw ChatRequest or {"type":"chat","request":{...}}.
                let req_value = if value.get("type").and_then(|t| t.as_str()) == Some("chat") {
                    value.get("request").cloned().unwrap_or(Value::Null)
                } else {
                    value
                };
                match serde_json::from_value::<ChatRequest>(req_value) {
                    Ok(req) => {
                        let st = state.clone();
                        let ctx = tx.clone();
                        tokio::spawn(async move {
                            agent::run_chat(st, req, ctx).await;
                        });
                    }
                    Err(e) => {
                        let _ = tx.send(event("error", json!({"message": format!("Invalid chat request: {e}")})));
                    }
                }
            }
            WsMessage::Close(_) => break,
            _ => {}
        }
    }
    drop(tx);
    let _ = writer.await;
}

// ---------------------------------------------------------------------------
// Artifacts
// ---------------------------------------------------------------------------

async fn list_artifacts(State(state): State<AppState>) -> ApiResult<Json<Vec<Artifact>>> {
    Ok(Json(state.db.list_artifacts(100)?))
}

// ---------------------------------------------------------------------------
// Skills
// ---------------------------------------------------------------------------

async fn list_skills(State(state): State<AppState>) -> ApiResult<Json<Vec<Skill>>> {
    Ok(Json(state.db.list_skills()?))
}

async fn create_skill(State(state): State<AppState>, Json(input): Json<SkillInput>) -> ApiResult<Json<Skill>> {
    if input.name.trim().is_empty() {
        return Err(ApiError::bad("Skill name is required"));
    }
    if state.db.list_skills()?.iter().any(|s| s.name.eq_ignore_ascii_case(input.name.trim())) {
        return Err(ApiError::bad(format!("A skill named '{}' already exists", input.name.trim())));
    }
    Ok(Json(state.db.create_skill(&input)?))
}

async fn update_skill(State(state): State<AppState>, Path(id): Path<String>, Json(input): Json<SkillInput>) -> ApiResult<Json<Skill>> {
    if state.db.get_skill(&id)?.is_none() {
        return Err(ApiError::not_found("Skill not found"));
    }
    if input.name.trim().is_empty() {
        return Err(ApiError::bad("Skill name is required"));
    }
    let skill = state.db.update_skill(&id, &input)?;
    Ok(Json(skill))
}

async fn toggle_skill(State(state): State<AppState>, Path(id): Path<String>) -> ApiResult<Json<Skill>> {
    let skill = state.db.get_skill(&id)?.ok_or_else(|| ApiError::not_found("Skill not found"))?;
    state.db.set_skill_enabled(&id, !skill.enabled)?;
    Ok(Json(state.db.get_skill(&id)?.ok_or_else(|| ApiError::not_found("Skill not found"))?))
}

async fn delete_skill(State(state): State<AppState>, Path(id): Path<String>) -> ApiResult<Json<Value>> {
    state.db.delete_skill(&id)?;
    Ok(Json(json!({"ok": true})))
}

#[derive(Debug, Deserialize, Default)]
struct ImportQuery {
    name: Option<String>,
}

fn parse_frontmatter(raw: &str, fallback_name: &str) -> (String, String, String) {
    let text = raw.strip_prefix('\u{feff}').unwrap_or(raw);
    let mut name = fallback_name.to_string();
    let mut description = String::new();
    let mut body = text.trim().to_string();
    if let Some(after) = text.strip_prefix("---") {
        let after = after.trim_start_matches(['\r', '\n']);
        if let Some(end) = after.find("\n---") {
            let front = &after[..end];
            body = after[end + 4..].trim_start_matches(['\r', '\n']).trim().to_string();
            for line in front.lines() {
                if let Some((k, v)) = line.split_once(':') {
                    let v = v.trim().trim_matches('"').trim_matches('\'').to_string();
                    match k.trim() {
                        "name" if !v.is_empty() => name = v,
                        "description" => description = v,
                        _ => {}
                    }
                }
            }
        }
    }
    if description.is_empty() {
        let first_para = body
            .lines()
            .skip_while(|l| l.trim().is_empty() || l.trim_start().starts_with('#'))
            .take_while(|l| !l.trim().is_empty())
            .collect::<Vec<_>>()
            .join(" ");
        description = first_para.chars().take(240).collect();
    }
    (name, description, body)
}

async fn import_skill(
    State(state): State<AppState>,
    Query(q): Query<ImportQuery>,
    body: Bytes,
) -> ApiResult<Json<Skill>> {
    import_skill_impl(&state, &body, q.name).await
}

async fn import_skill_file(State(state): State<AppState>, Json(body): Json<Value>) -> ApiResult<Json<Skill>> {
    let raw_path = body.get("path").and_then(|p| p.as_str()).unwrap_or("").trim();
    if raw_path.is_empty() {
        return Err(ApiError::bad("path is required"));
    }
    let path = expand_home(raw_path);
    let bytes = std::fs::read(&path).map_err(|e| ApiError::bad(format!("Cannot read '{}': {e}", path.display())))?;
    let fallback = body
        .get("name")
        .and_then(|n| n.as_str())
        .map(|s| s.to_string())
        .or_else(|| path.file_stem().map(|s| s.to_string_lossy().to_string()));
    import_skill_impl(&state, &bytes, fallback).await
}

async fn import_skill_impl(state: &AppState, body: &[u8], fallback_name: Option<String>) -> ApiResult<Json<Skill>> {
    if body.is_empty() {
        return Err(ApiError::bad("Empty upload"));
    }
    if body.len() > 20 * 1024 * 1024 {
        return Err(ApiError::bad("Skill file is too large (max 20 MB)"));
    }
    let fallback = fallback_name.filter(|n| !n.trim().is_empty()).unwrap_or_else(|| "Imported skill".into());
    let mut raw_markdown: Option<String> = None;

    // A .skill / .zip archive contains a SKILL.md (possibly nested).
    if body.starts_with(b"PK\x03\x04") {
        let reader = std::io::Cursor::new(body.to_vec());
        let mut archive = zip::ZipArchive::new(reader).map_err(|e| ApiError::bad(format!("Invalid skill archive: {e}")))?;
        for i in 0..archive.len() {
            let mut file = archive.by_index(i).map_err(|e| ApiError::bad(format!("Invalid archive entry: {e}")))?;
            let name = file.name().to_string();
            if name.ends_with("SKILL.md") || name.eq_ignore_ascii_case("skill.md") {
                use std::io::Read;
                let mut buf = String::new();
                file.by_ref().take(2 * 1024 * 1024).read_to_string(&mut buf).map_err(|e| ApiError::bad(format!("Cannot read SKILL.md: {e}")))?;
                raw_markdown = Some(buf);
                break;
            }
        }
        if raw_markdown.is_none() {
            return Err(ApiError::bad("The archive does not contain a SKILL.md file"));
        }
    } else {
        raw_markdown = Some(String::from_utf8_lossy(body).to_string());
    }
    let raw = raw_markdown.unwrap_or_default();
    let (name, description, content) = parse_frontmatter(&raw, &fallback);
    if name.trim().is_empty() || content.trim().is_empty() {
        return Err(ApiError::bad("Skill must have a name and non-empty content"));
    }
    let input = SkillInput {
        name: name.clone(),
        description,
        content,
        enabled: Some(true),
        source: Some("import".into()),
    };
    let existing = state.db.list_skills()?.into_iter().find(|s| s.name.eq_ignore_ascii_case(&name));
    let skill = match existing {
        Some(s) => state.db.update_skill(&s.id, &input)?,
        None => state.db.create_skill(&input)?,
    };
    Ok(Json(skill))
}

// ---------------------------------------------------------------------------
// MCP
// ---------------------------------------------------------------------------

async fn list_mcp(State(state): State<AppState>) -> ApiResult<Json<Vec<McpServer>>> {
    Ok(Json(state.db.list_mcp()?.into_iter().map(|s| s.redacted()).collect()))
}

async fn create_mcp(State(state): State<AppState>, Json(input): Json<McpServerInput>) -> ApiResult<Json<McpServer>> {
    if input.name.trim().is_empty() {
        return Err(ApiError::bad("Server name is required"));
    }
    if state.db.list_mcp()?.iter().any(|s| s.name.eq_ignore_ascii_case(input.name.trim())) {
        return Err(ApiError::bad(format!("An MCP server named '{}' already exists", input.name.trim())));
    }
    let transport = input.transport.clone().unwrap_or_else(|| "stdio".into());
    if !matches!(transport.as_str(), "stdio" | "http" | "sse" | "streamable_http") {
        return Err(ApiError::bad("Transport must be stdio, http, or sse"));
    }
    if transport == "stdio" && input.command.clone().unwrap_or_default().trim().is_empty() {
        return Err(ApiError::bad("Command is required for stdio transport"));
    }
    if transport != "stdio" && input.url.clone().unwrap_or_default().trim().is_empty() {
        return Err(ApiError::bad("URL is required for HTTP transport"));
    }
    let created = state.db.create_mcp(&input)?;
    if created.enabled {
        let state2 = state.clone();
        let id = created.id.clone();
        tokio::spawn(async move {
            let _ = state2.mcp.refresh(&id).await;
        });
    }
    let view = state.db.get_mcp(&created.id)?.unwrap_or(created);
    Ok(Json(view.redacted()))
}

async fn update_mcp(State(state): State<AppState>, Path(id): Path<String>, Json(input): Json<McpServerInput>) -> ApiResult<Json<McpServer>> {
    if state.db.get_mcp(&id)?.is_none() {
        return Err(ApiError::not_found("MCP server not found"));
    }
    let updated = state.db.update_mcp(&id, &input)?;
    state.mcp.remove(&id).await;
    state.db.set_mcp_runtime(&id, "disconnected", None, &[], &[], &[], None, None)?;
    if updated.enabled {
        let state2 = state.clone();
        let id2 = id.clone();
        tokio::spawn(async move {
            let _ = state2.mcp.refresh(&id2).await;
        });
    }
    let view = state.db.get_mcp(&id)?.unwrap_or(updated);
    Ok(Json(view.redacted()))
}

async fn delete_mcp(State(state): State<AppState>, Path(id): Path<String>) -> ApiResult<Json<Value>> {
    state.mcp.remove(&id).await;
    state.db.delete_mcp(&id)?;
    Ok(Json(json!({"ok": true})))
}

async fn connect_mcp(State(state): State<AppState>, Path(id): Path<String>) -> ApiResult<Json<McpServer>> {
    let server = state.db.get_mcp(&id)?.ok_or_else(|| ApiError::not_found("MCP server not found"))?;
    if !server.enabled {
        return Err(ApiError::bad("Enable the server before connecting"));
    }
    if let Err(e) = state.mcp.refresh(&id).await {
        return Err(ApiError::new(StatusCode::BAD_GATEWAY, format!("{e:#}")));
    }
    let view = state.db.get_mcp(&id)?.ok_or_else(|| ApiError::not_found("MCP server not found"))?;
    Ok(Json(view.redacted()))
}

async fn disconnect_mcp(State(state): State<AppState>, Path(id): Path<String>) -> ApiResult<Json<McpServer>> {
    if state.db.get_mcp(&id)?.is_none() {
        return Err(ApiError::not_found("MCP server not found"));
    }
    state.mcp.disconnect(&id).await?;
    let view = state.db.get_mcp(&id)?.ok_or_else(|| ApiError::not_found("MCP server not found"))?;
    Ok(Json(view.redacted()))
}

async fn call_mcp_tool(State(state): State<AppState>, Path(id): Path<String>, Json(body): Json<Value>) -> ApiResult<Json<Value>> {
    let Some(server) = state.db.get_mcp(&id)? else {
        return Err(ApiError::not_found("MCP server not found"));
    };
    if server.is_computer_use() && !state.db.get_settings()?.computer_use_enabled {
        return Err(ApiError::new(
            StatusCode::FORBIDDEN,
            "Computer use is disabled. Enable it in Settings → Computer use first.",
        ));
    }
    let tool = body.get("tool").and_then(|t| t.as_str()).ok_or_else(|| ApiError::bad("tool is required"))?;
    let arguments = body.get("arguments").cloned().unwrap_or_else(|| json!({}));
    let result = state.mcp.call_tool(&id, tool, arguments).await.map_err(|e| ApiError::new(StatusCode::BAD_GATEWAY, format!("{e:#}")))?;
    Ok(Json(result))
}

async fn read_mcp_resource(State(state): State<AppState>, Path(id): Path<String>, Json(body): Json<Value>) -> ApiResult<Json<Value>> {
    if state.db.get_mcp(&id)?.is_none() {
        return Err(ApiError::not_found("MCP server not found"));
    }
    let uri = body.get("uri").and_then(|t| t.as_str()).ok_or_else(|| ApiError::bad("uri is required"))?;
    let result = state.mcp.read_resource(&id, uri).await.map_err(|e| ApiError::new(StatusCode::BAD_GATEWAY, format!("{e:#}")))?;
    Ok(Json(result))
}

async fn get_mcp_prompt(State(state): State<AppState>, Path(id): Path<String>, Json(body): Json<Value>) -> ApiResult<Json<Value>> {
    if state.db.get_mcp(&id)?.is_none() {
        return Err(ApiError::not_found("MCP server not found"));
    }
    let name = body.get("name").and_then(|t| t.as_str()).ok_or_else(|| ApiError::bad("name is required"))?;
    let arguments = body.get("arguments").cloned().unwrap_or_else(|| json!({}));
    let result = state.mcp.get_prompt(&id, name, arguments).await.map_err(|e| ApiError::new(StatusCode::BAD_GATEWAY, format!("{e:#}")))?;
    Ok(Json(result))
}

/// Import the `{"mcpServers": {...}}` JSON shape used by Claude Desktop's config file.
async fn import_mcp(State(state): State<AppState>, Json(body): Json<Value>) -> ApiResult<Json<Vec<McpServer>>> {
    let servers = body
        .get("mcpServers")
        .and_then(|v| v.as_object())
        .ok_or_else(|| ApiError::bad("Expected a JSON object with an \"mcpServers\" map"))?;
    let existing = state.db.list_mcp()?;
    let mut created = Vec::new();
    for (name, cfg) in servers {
        let transport = cfg
            .get("transport")
            .or_else(|| cfg.get("type"))
            .and_then(|v| v.as_str())
            .map(|s| s.to_string())
            .unwrap_or_else(|| if cfg.get("url").and_then(|u| u.as_str()).is_some() { "http".into() } else { "stdio".into() });
        let input = McpServerInput {
            name: name.clone(),
            transport: Some(transport),
            command: cfg.get("command").and_then(|v| v.as_str()).map(|s| s.to_string()),
            args: cfg
                .get("args")
                .and_then(|v| v.as_array())
                .map(|a| a.iter().filter_map(|x| x.as_str().map(|s| s.to_string())).collect()),
            env: cfg
                .get("env")
                .and_then(|v| v.as_object())
                .map(|o| o.iter().filter_map(|(k, v)| v.as_str().map(|s| (k.clone(), s.to_string()))).collect()),
            url: cfg.get("url").and_then(|v| v.as_str()).map(|s| s.to_string()),
            headers: cfg
                .get("headers")
                .and_then(|v| v.as_object())
                .map(|o| o.iter().filter_map(|(k, v)| v.as_str().map(|s| (k.clone(), s.to_string()))).collect()),
            enabled: Some(cfg.get("enabled").and_then(|v| v.as_bool()).unwrap_or(true)),
        };
        if existing.iter().any(|s| s.name.eq_ignore_ascii_case(name)) {
            continue;
        }
        let server = state.db.create_mcp(&input)?;
        if server.enabled {
            let st = state.clone();
            let id = server.id.clone();
            tokio::spawn(async move {
                let _ = st.mcp.refresh(&id).await;
            });
        }
        created.push(server.redacted());
    }
    Ok(Json(created))
}

// ---------------------------------------------------------------------------
// Memories
// ---------------------------------------------------------------------------

async fn list_memories(State(state): State<AppState>) -> ApiResult<Json<Vec<Memory>>> {
    Ok(Json(state.db.list_memories()?))
}

async fn add_memory(State(state): State<AppState>, Json(body): Json<Value>) -> ApiResult<Json<Memory>> {
    let content = body.get("content").and_then(|c| c.as_str()).unwrap_or("").trim();
    if content.is_empty() {
        return Err(ApiError::bad("content is required"));
    }
    Ok(Json(state.db.add_memory(content)?))
}

async fn delete_memory(State(state): State<AppState>, Path(id): Path<String>) -> ApiResult<Json<Value>> {
    state.db.delete_memory(&id)?;
    Ok(Json(json!({"ok": true})))
}

// ---------------------------------------------------------------------------
// Local filesystem browser (for the Code workspace picker and file tree)
// ---------------------------------------------------------------------------

fn expand_home(p: &str) -> PathBuf {
    if p.is_empty() || p == "~" {
        return dirs::home_dir().unwrap_or_else(|| PathBuf::from("/"));
    }
    for prefix in ["~/", "~\\"] {
        if let Some(rest) = p.strip_prefix(prefix) {
            if let Some(home) = dirs::home_dir() {
                return home.join(rest);
            }
        }
    }
    PathBuf::from(p)
}

async fn fs_roots() -> Json<Value> {
    Json(json!({
        "home": dirs::home_dir().map(|p| p.to_string_lossy().to_string()).unwrap_or_default(),
        "cwd": std::env::current_dir().map(|p| p.to_string_lossy().to_string()).unwrap_or_default(),
    }))
}

#[derive(Debug, Deserialize, Default)]
struct PathQuery {
    path: Option<String>,
}

async fn fs_list(Query(q): Query<PathQuery>) -> ApiResult<Json<Value>> {
    let path = expand_home(q.path.as_deref().unwrap_or(""));
    let canon = std::fs::canonicalize(&path).unwrap_or(path.clone());
    if !canon.is_dir() {
        return Err(ApiError::bad(format!("Not a directory: {}", canon.display())));
    }
    let mut entries: Vec<Value> = Vec::new();
    for entry in std::fs::read_dir(&canon).map_err(ApiError::internal)? {
        let Ok(entry) = entry else { continue };
        let name = entry.file_name().to_string_lossy().to_string();
        if name.starts_with('.') {
            continue;
        }
        let Ok(ft) = entry.file_type() else { continue };
        let is_dir = ft.is_dir() || (ft.is_symlink() && entry.path().is_dir());
        entries.push(json!({"name": name, "path": entry.path().to_string_lossy(), "is_dir": is_dir}));
    }
    entries.sort_by(|a, b| {
        let ad = a["is_dir"].as_bool().unwrap_or(false);
        let bd = b["is_dir"].as_bool().unwrap_or(false);
        bd.cmp(&ad).then_with(|| a["name"].as_str().unwrap_or("").to_lowercase().cmp(&b["name"].as_str().unwrap_or("").to_lowercase()))
    });
    let parent = canon.parent().map(|p| p.to_string_lossy().to_string());
    Ok(Json(json!({"path": canon.to_string_lossy(), "parent": parent, "entries": entries})))
}

fn is_ignored_dir(name: &str) -> bool {
    matches!(name, ".git" | "node_modules" | "target" | "build" | ".dart_tool" | "dist" | ".next" | "__pycache__" | ".venv" | "venv")
}

async fn fs_tree(Query(q): Query<PathQuery>) -> ApiResult<Json<Value>> {
    let root = expand_home(q.path.as_deref().unwrap_or(""));
    let root = std::fs::canonicalize(&root).map_err(|e| ApiError::bad(format!("Cannot open folder: {e}")))?;
    if !root.is_dir() {
        return Err(ApiError::bad("Workspace path is not a directory"));
    }
    let mut budget = 600usize;
    fn build(dir: &FsPath, depth: usize, budget: &mut usize) -> Vec<Value> {
        if depth == 0 || *budget == 0 {
            return vec![];
        }
        let Ok(rd) = std::fs::read_dir(dir) else { return vec![] };
        let mut items: Vec<(bool, String, PathBuf)> = Vec::new();
        for e in rd.flatten() {
            let name = e.file_name().to_string_lossy().to_string();
            let Ok(ft) = e.file_type() else { continue };
            let is_dir = ft.is_dir() || (ft.is_symlink() && e.path().is_dir());
            if is_dir && is_ignored_dir(&name) {
                continue;
            }
            if name.starts_with('.') && name != ".env.example" && name != ".gitignore" {
                continue;
            }
            items.push((is_dir, name, e.path()));
        }
        items.sort_by(|a, b| b.0.cmp(&a.0).then_with(|| a.1.to_lowercase().cmp(&b.1.to_lowercase())));
        let mut out = Vec::new();
        for (is_dir, name, path) in items {
            if *budget == 0 {
                break;
            }
            *budget -= 1;
            let children = if is_dir { build(&path, depth - 1, budget) } else { vec![] };
            out.push(json!({"name": name, "path": path.to_string_lossy(), "is_dir": is_dir, "children": children}));
        }
        out
    }
    let children = build(&root, 4, &mut budget);
    Ok(Json(json!({"path": root.to_string_lossy(), "name": root.file_name().map(|n| n.to_string_lossy().to_string()).unwrap_or_else(|| "/".into()), "children": children})))
}

async fn fs_read_file(Query(q): Query<PathQuery>) -> ApiResult<Json<Value>> {
    let raw = q.path.ok_or_else(|| ApiError::bad("path is required"))?;
    let path = expand_home(&raw);
    let meta = std::fs::metadata(&path).map_err(|e| ApiError::bad(format!("Cannot read file: {e}")))?;
    if meta.is_dir() {
        return Err(ApiError::bad("Path is a directory"));
    }
    if meta.len() > 2 * 1024 * 1024 {
        return Err(ApiError::bad("File is too large to display (max 2 MB)"));
    }
    let bytes = std::fs::read(&path).map_err(ApiError::internal)?;
    if bytes.iter().take(4096).any(|b| *b == 0) {
        return Err(ApiError::bad("Binary file cannot be displayed"));
    }
    let content = String::from_utf8_lossy(&bytes).to_string();
    Ok(Json(json!({"path": path.to_string_lossy(), "content": content, "size": bytes.len()})))
}

async fn fs_write_file(Json(body): Json<Value>) -> ApiResult<Json<Value>> {
    let raw = body.get("path").and_then(|p| p.as_str()).ok_or_else(|| ApiError::bad("path is required"))?;
    let content = body.get("content").and_then(|c| c.as_str()).unwrap_or("");
    if content.len() > 5 * 1024 * 1024 {
        return Err(ApiError::bad("Content is too large (max 5 MB)"));
    }
    let path = expand_home(raw);
    if let Some(parent) = path.parent() {
        if !parent.exists() {
            return Err(ApiError::bad("Parent folder does not exist"));
        }
    }
    std::fs::write(&path, content).map_err(ApiError::internal)?;
    Ok(Json(json!({"ok": true, "path": path.to_string_lossy(), "size": content.len()})))
}
