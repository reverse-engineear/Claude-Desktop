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
        .route("/projects/{id}/files", get(list_project_files).post(add_project_file))
        .route("/projects/{id}/files/{file_id}", delete(delete_project_file))
        .route("/conversations", get(list_conversations).post(create_conversation))
        .route("/conversations/{id}", get(get_conversation).put(update_conversation).delete(delete_conversation))
        .route("/conversations/{id}/export", get(export_conversation))
        .route("/conversations/{id}/cancel", post(cancel_conversation))
        .route("/conversations/{id}/branch", post(branch_conversation))
        .route("/conversations/{id}/fork", post(branch_conversation))
        .route("/conversations/{id}/messages/{message_id}", put(update_message).delete(delete_message))
        .route("/conversations/{id}/messages/{message_id}/feedback", post(message_feedback))
        .route("/conversations/{id}/share", post(share_conversation))
        .route("/shared/{token}", get(get_shared_conversation))
        .route("/chat", post(chat_once))
        .route("/chat/cancel", post(cancel_chat))
        .route("/chat/approval", post(approve_chat_tool))
        .route("/chat/stream", post(chat_stream))
        .route("/ws", get(ws_chat))
        .route("/artifacts", get(list_artifacts))
        .route("/artifacts/open", post(open_artifact))
        .route("/artifacts/export", post(export_artifact))
        .route("/saved-artifacts", get(list_saved_artifacts).post(save_artifact))
        .route("/saved-artifacts/{id}", delete(delete_saved_artifact))
        .route("/skills", get(list_skills).post(create_skill))
        .route("/skills/import", post(import_skill))
        .route("/skills/import_file", post(import_skill_file))
        .route("/skills/{id}", put(update_skill).delete(delete_skill))
        .route("/skills/{id}/toggle", post(toggle_skill))
        .route("/mcp", get(list_mcp).post(create_mcp))
        .route("/mcp/import", post(import_mcp))
        .route("/mcp/reload", post(reload_mcp))
        .route("/mcp/{id}", put(update_mcp).delete(delete_mcp))
        .route("/mcp/{id}/logs", get(mcp_logs))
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
        .route("/fs/file", get(fs_read_file).post(fs_write_file))
        .merge(crate::features::routes())
        .merge(crate::scheduler::routes())
        .merge(crate::workspace::routes())
        .merge(crate::web::routes());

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

async fn patch_settings(State(state): State<AppState>, Json(patch): Json<Value>) -> ApiResult<Json<AppSettings>> {
    let current = state.db.get_settings()?;
    let mut merged = serde_json::to_value(&current).map_err(ApiError::internal)?;
    if let (Some(dst), Some(src)) = (merged.as_object_mut(), patch.as_object()) {
        for (k, v) in src {
            if k == "id" {
                continue;
            }
            if v.is_null() {
                continue;
            }
            dst.insert(k.clone(), v.clone());
        }
    }
    let mut s: AppSettings = serde_json::from_value(merged)
        .map_err(|e| ApiError::bad(format!("Invalid settings value: {e}")))?;
    // Normalize constrained fields after merge.
    if !["light", "dark", "system"].contains(&s.theme.as_str()) {
        s.theme = "system".into();
    }
    if !EFFORT_LEVELS.contains(&s.default_effort.as_str()) {
        s.default_effort = "medium".into();
    }
    s.max_tokens = s.max_tokens.clamp(256, 128_000);
    s.zoom_level = s.zoom_level.clamp(50, 200);
    if s.display_name.trim().is_empty() {
        s.display_name = "there".into();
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
                    let (display_name, description) = if lower.contains("deepseek-v4.1-flash-1214") {
                        ("DeepSeek V4.1 Flash 1214".to_string(), "Fast, efficient model for everyday tasks".to_string())
                    } else if lower.contains("deepseek") {
                        let tail = id.rsplit('/').next().unwrap_or(&id);
                        (format!("DeepSeek {}", tail), "DeepSeek model via custom endpoint".to_string())
                    } else {
                        (id.clone(), "OpenAI-compatible model".to_string())
                    };
                    (display_name, description, String::new(), 128_000, caps, efforts)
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
    if !matches!(normalized.as_str(), "anthropic" | "openai" | "openai-responses" | "responses") {
        return Err(ApiError::bad("Provider must be 'anthropic', 'openai', or 'openai-responses'"));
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
    if !matches!(normalized.as_str(), "anthropic" | "openai" | "openai-responses" | "responses") {
        return Err(ApiError::bad("Provider must be 'anthropic', 'openai', or 'openai-responses'"));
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

async fn reload_mcp(State(state): State<AppState>) -> ApiResult<Json<Value>> {
    state.mcp.reload().await.map_err(|e| ApiError::new(StatusCode::BAD_GATEWAY, format!("{e:#}")))?;
    Ok(Json(json!({"ok": true, "servers": state.db.list_mcp()?.into_iter().map(|s| s.redacted()).collect::<Vec<_>>()})))
}

async fn mcp_logs(State(state): State<AppState>, Path(id): Path<String>) -> ApiResult<Json<Value>> {
    if state.db.get_mcp(&id)?.is_none() {
        return Err(ApiError::not_found("MCP server not found"));
    }
    let logs = state.mcp.server_logs(&id);
    let notifications = state.mcp.notifications_drain(&id).await;
    Ok(Json(json!({"id": id, "logs": logs, "notifications": notifications})))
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

// ---------------------------------------------------------------------------
// Project knowledge files
// ---------------------------------------------------------------------------

async fn list_project_files(State(state): State<AppState>, Path(id): Path<String>) -> ApiResult<Json<Vec<ProjectFile>>> {
    if state.db.get_project(&id)?.is_none() {
        return Err(ApiError::not_found("Project not found"));
    }
    Ok(Json(state.db.list_project_files(&id)?))
}

async fn add_project_file(
    State(state): State<AppState>,
    Path(id): Path<String>,
    Json(input): Json<ProjectFileInput>,
) -> ApiResult<Json<ProjectFile>> {
    if state.db.get_project(&id)?.is_none() {
        return Err(ApiError::not_found("Project not found"));
    }
    let (name, mime, content) = if let Some(raw_path) = input.path.as_deref().filter(|p| !p.trim().is_empty()) {
        let path = expand_home(raw_path);
        let meta = std::fs::metadata(&path).map_err(|e| ApiError::bad(format!("Cannot read '{}': {e}", path.display())))?;
        if meta.is_dir() {
            return Err(ApiError::bad("Path is a directory"));
        }
        if meta.len() > 2 * 1024 * 1024 {
            return Err(ApiError::bad("File is too large for project knowledge (max 2 MB)"));
        }
        let bytes = std::fs::read(&path).map_err(ApiError::internal)?;
        let fname = path.file_name().map(|n| n.to_string_lossy().to_string()).unwrap_or_else(|| "file".into());
        let ext = path.extension().and_then(|e| e.to_str()).unwrap_or("").to_lowercase();
        let mime = input.mime.clone().unwrap_or_else(|| match ext.as_str() {
            "md" => "text/markdown",
            "json" => "application/json",
            "csv" => "text/csv",
            "html" => "text/html",
            "pdf" => "application/pdf",
            "png" => "image/png",
            "jpg" | "jpeg" => "image/jpeg",
            "svg" => "image/svg+xml",
            "rs" => "text/x-rust",
            _ => "text/plain",
        }.to_string());
        let text = if bytes.iter().take(4096).any(|b| *b == 0) {
            use base64::Engine;
            base64::engine::general_purpose::STANDARD.encode(&bytes)
        } else {
            String::from_utf8_lossy(&bytes).to_string()
        };
        (input.name.clone().unwrap_or(fname), mime, text)
    } else {
        let content = input.content.unwrap_or_default();
        if content.len() > 2 * 1024 * 1024 {
            return Err(ApiError::bad("File is too large for project knowledge (max 2 MB)"));
        }
        let name = input.name.clone().filter(|n| !n.trim().is_empty()).unwrap_or_else(|| "knowledge.md".into());
        let mime = input.mime.clone().unwrap_or_else(|| "text/plain".into());
        (name, mime, content)
    };
    Ok(Json(state.db.add_project_file(&id, name.trim(), &mime, &content)?))
}

async fn delete_project_file(State(state): State<AppState>, Path((id, file_id)): Path<(String, String)>) -> ApiResult<Json<Value>> {
    let removed = state.db.delete_project_file(&id, &file_id)?;
    if !removed {
        return Err(ApiError::not_found("Project file not found"));
    }
    Ok(Json(json!({"ok": true})))
}

// ---------------------------------------------------------------------------
// Conversation branching, message editing, feedback, sharing
// ---------------------------------------------------------------------------

async fn branch_conversation(State(state): State<AppState>, Path(id): Path<String>, Json(body): Json<Value>) -> ApiResult<Json<ConversationDetail>> {
    let message_id = body.get("message_id").and_then(|v| v.as_str()).map(|s| s.to_string());
    let title = body.get("title").and_then(|v| v.as_str()).map(|s| s.to_string());
    let detail = state.db.branch_conversation(&id, message_id.as_deref(), title.as_deref())?;
    Ok(Json(detail))
}

async fn update_message(
    State(state): State<AppState>,
    Path((id, message_id)): Path<(String, String)>,
    Json(body): Json<Value>,
) -> ApiResult<Json<Value>> {
    if state.db.get_conversation(&id)?.is_none() {
        return Err(ApiError::not_found("Conversation not found"));
    }
    let existing = state.db.get_message(&message_id)?.ok_or_else(|| ApiError::not_found("Message not found"))?;
    if existing.conversation_id != id {
        return Err(ApiError::bad("Message does not belong to this conversation"));
    }
    let mut blocks = existing.blocks.clone();
    if let Some(content) = body.get("content").and_then(|v| v.as_str()) {
        let mut replaced = false;
        for b in blocks.iter_mut() {
            if let Block::Text { text, name } = b {
                if name.is_none() {
                    *text = content.to_string();
                    replaced = true;
                    break;
                }
            }
        }
        if !replaced {
            blocks.insert(0, Block::text(content));
        }
    } else if let Some(arr) = body.get("blocks").and_then(|v| v.as_array()) {
        let parsed: std::result::Result<Vec<Block>, _> = arr.iter().cloned().map(serde_json::from_value::<Block>).collect();
        blocks = parsed.map_err(|e| ApiError::bad(format!("Invalid blocks: {e}")))?;
    }
    let updated = state
        .db
        .update_message_blocks(&id, &message_id, &blocks)?
        .ok_or_else(|| ApiError::not_found("Message not found"))?;
    let truncate = body.get("truncate").and_then(|v| v.as_bool()).unwrap_or(false);
    if truncate {
        state.db.truncate_after_message(&id, &message_id)?;
    }
    Ok(Json(json!({"message": updated, "truncated": truncate})))
}

async fn delete_message(State(state): State<AppState>, Path((id, message_id)): Path<(String, String)>) -> ApiResult<Json<Value>> {
    let removed = state.db.delete_message(&id, &message_id)?;
    if !removed {
        return Err(ApiError::not_found("Message not found"));
    }
    Ok(Json(json!({"ok": true})))
}

async fn message_feedback(
    State(state): State<AppState>,
    Path((id, message_id)): Path<(String, String)>,
    Json(body): Json<Value>,
) -> ApiResult<Json<Value>> {
    let rating = body.get("rating").and_then(|v| v.as_str()).unwrap_or("").to_string();
    if !matches!(rating.as_str(), "up" | "down" | "") {
        return Err(ApiError::bad("rating must be 'up' or 'down'"));
    }
    let comment = body.get("comment").and_then(|v| v.as_str()).unwrap_or("").to_string();
    state.db.set_feedback(&message_id, &id, &rating, &comment)?;
    Ok(Json(json!({"ok": true, "message_id": message_id, "rating": rating})))
}

async fn share_conversation(State(state): State<AppState>, Path(id): Path<String>) -> ApiResult<Json<Value>> {
    if state.db.get_conversation(&id)?.is_none() {
        return Err(ApiError::not_found("Conversation not found"));
    }
    let token = state.db.create_share(&id)?;
    Ok(Json(json!({"ok": true, "token": token, "path": format!("/api/shared/{token}")})))
}

async fn get_shared_conversation(State(state): State<AppState>, Path(token): Path<String>) -> ApiResult<Json<ConversationDetail>> {
    let detail = state.db.resolve_share(&token)?.ok_or_else(|| ApiError::not_found("Shared conversation not found"))?;
    Ok(Json(detail))
}

// ---------------------------------------------------------------------------
// Saved artifacts, preview/export
// ---------------------------------------------------------------------------

async fn list_saved_artifacts(State(state): State<AppState>) -> ApiResult<Json<Vec<SavedArtifact>>> {
    Ok(Json(state.db.list_saved_artifacts()?))
}

async fn save_artifact(State(state): State<AppState>, Json(body): Json<Value>) -> ApiResult<Json<SavedArtifact>> {
    let code = body.get("code").and_then(|v| v.as_str()).unwrap_or("");
    if code.trim().is_empty() {
        return Err(ApiError::bad("code is required"));
    }
    let title = body.get("title").and_then(|v| v.as_str()).unwrap_or("Untitled artifact");
    let language = body.get("language").and_then(|v| v.as_str()).unwrap_or("text");
    let saved = state.db.save_artifact(
        body.get("conversation_id").and_then(|v| v.as_str()),
        body.get("message_id").and_then(|v| v.as_str()),
        title,
        language,
        code,
    )?;
    Ok(Json(saved))
}

async fn delete_saved_artifact(State(state): State<AppState>, Path(id): Path<String>) -> ApiResult<Json<Value>> {
    if !state.db.delete_saved_artifact(&id)? {
        return Err(ApiError::not_found("Saved artifact not found"));
    }
    Ok(Json(json!({"ok": true})))
}

fn artifact_extension(language: &str) -> &'static str {
    match language.to_lowercase().as_str() {
        "html" | "htm" => "html",
        "svg" => "svg",
        "css" => "css",
        "js" | "javascript" => "js",
        "ts" | "typescript" => "ts",
        "jsx" => "jsx",
        "tsx" => "tsx",
        "json" => "json",
        "python" | "py" => "py",
        "rust" | "rs" => "rs",
        "markdown" | "md" => "md",
        "xml" => "xml",
        "yaml" | "yml" => "yaml",
        _ => "txt",
    }
}

fn safe_file_stem(title: &str) -> String {
    let mut out = String::new();
    for c in title.chars() {
        if c.is_ascii_alphanumeric() || c == '-' || c == '_' {
            out.push(c);
        } else if c.is_whitespace() {
            out.push('-');
        }
        if out.len() >= 48 {
            break;
        }
    }
    let trimmed = out.trim_matches('-').to_string();
    if trimmed.is_empty() { "artifact".into() } else { trimmed }
}

fn render_artifact_html(title: &str, language: &str, code: &str) -> String {
    let lang = language.to_lowercase();
    match lang.as_str() {
        "html" | "htm" => code.to_string(),
        "svg" => format!(
            "<!doctype html><html><head><meta charset=\"utf-8\"><title>{}</title><style>body{{margin:0;display:flex;align-items:center;justify-content:center;background:#111;min-height:100vh}}</style></head><body>{}</body></html>",
            title.replace('<', "&lt;"),
            code
        ),
        _ => format!(
            "<!doctype html><html><head><meta charset=\"utf-8\"><title>{}</title><style>body{{margin:0;padding:24px;background:#0f1115;color:#e6e6e6;font-family:ui-monospace,SFMono-Regular,Menlo,monospace}}pre{{white-space:pre-wrap;word-break:break-word}}h1{{font:600 14px system-ui;color:#9aa4b2;margin:0 0 16px}}</style></head><body><h1>{} · {}</h1><pre>{}</pre></body></html>",
            title.replace('<', "&lt;"),
            title.replace('<', "&lt;"),
            lang,
            code.replace('&', "&amp;").replace('<', "&lt;").replace('>', "&gt;")
        ),
    }
}

fn launch_path(path: &std::path::Path) -> bool {
    let p = path.to_string_lossy().to_string();
    #[cfg(target_os = "windows")]
    {
        std::process::Command::new("cmd").args(["/C", "start", "", &p]).spawn().is_ok()
    }
    #[cfg(target_os = "macos")]
    {
        std::process::Command::new("open").arg(&p).spawn().is_ok()
    }
    #[cfg(all(unix, not(target_os = "macos")))]
    {
        std::process::Command::new("xdg-open").arg(&p).spawn().is_ok()
    }
}

async fn open_artifact(State(state): State<AppState>, Json(body): Json<Value>) -> ApiResult<Json<Value>> {
    let code = body.get("code").and_then(|v| v.as_str()).unwrap_or("");
    if code.trim().is_empty() {
        return Err(ApiError::bad("code is required"));
    }
    let language = body.get("language").and_then(|v| v.as_str()).unwrap_or("text");
    let title = body.get("title").and_then(|v| v.as_str()).unwrap_or("Artifact");
    let dir = state.db.data_dir.join("previews");
    std::fs::create_dir_all(&dir).map_err(ApiError::internal)?;
    let filename = format!("{}-{}.html", safe_file_stem(title), chrono::Utc::now().timestamp_millis());
    let path = dir.join(filename);
    let html = render_artifact_html(title, language, code);
    std::fs::write(&path, html).map_err(ApiError::internal)?;
    let opened = launch_path(&path);
    Ok(Json(json!({"ok": true, "opened": opened, "path": path.to_string_lossy(), "title": title})))
}

async fn export_artifact(State(state): State<AppState>, Json(body): Json<Value>) -> ApiResult<Json<Value>> {
    let code = body.get("code").and_then(|v| v.as_str()).unwrap_or("");
    if code.trim().is_empty() {
        return Err(ApiError::bad("code is required"));
    }
    let language = body.get("language").and_then(|v| v.as_str()).unwrap_or("text");
    let title = body.get("title").and_then(|v| v.as_str()).unwrap_or("artifact");
    let dir = state.db.data_dir.join("artifacts");
    std::fs::create_dir_all(&dir).map_err(ApiError::internal)?;
    let ext = artifact_extension(language);
    let filename = format!("{}-{}.{}", safe_file_stem(title), chrono::Utc::now().timestamp_millis(), ext);
    let path = dir.join(&filename);
    std::fs::write(&path, code).map_err(ApiError::internal)?;
    Ok(Json(json!({"ok": true, "path": path.to_string_lossy(), "filename": filename, "size": code.len()})))
}

// ---------------------------------------------------------------------------
// Interactive tool approval
// ---------------------------------------------------------------------------

async fn approve_chat_tool(State(state): State<AppState>, Json(body): Json<Value>) -> ApiResult<Json<Value>> {
    let id = body.get("id").and_then(|v| v.as_str()).ok_or_else(|| ApiError::bad("id is required"))?;
    let approved = body.get("approved").and_then(|v| v.as_bool()).unwrap_or(false);
    let resolved = state.resolve_approval(id, approved);
    Ok(Json(json!({"ok": true, "resolved": resolved, "approved": approved})))
}
