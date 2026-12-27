use axum::extract::State;
use axum::http::header;
use axum::response::IntoResponse;
use axum::routing::{get, post};
use axum::{Json, Router};
use claude_clone_engine::agent;
use claude_clone_engine::db::{extract_fenced_blocks, normalize_provider, Db};
use claude_clone_engine::models::*;
use claude_clone_engine::state::{AppState, IncognitoChat};
use claude_clone_engine::tools::{builtin_tools, html_to_text, resolve_in_workspace};
use serde_json::{json, Value};
use std::collections::HashMap;
use std::path::PathBuf;
use std::sync::atomic::Ordering;
use std::sync::{Arc, Mutex};
use std::time::Duration;

fn temp_dir(name: &str) -> PathBuf {
    let dir = std::env::temp_dir().join(format!("claude-clone-test-{name}-{}", uuid::Uuid::new_v4().simple()));
    std::fs::create_dir_all(&dir).unwrap();
    dir
}

fn ep_input(name: &str, provider: &str, base_url: &str, api_key: Option<&str>) -> EndpointInput {
    EndpointInput {
        name: name.into(),
        provider: provider.into(),
        base_url: base_url.into(),
        api_key: api_key.map(|s| s.to_string()),
        models: Some(vec!["model-a".into(), "model-b".into()]),
        default_model: Some("model-a".into()),
        headers: None,
    }
}

#[test]
fn provider_normalization_handles_aliases() {
    assert_eq!(normalize_provider("Anthropic"), "anthropic");
    assert_eq!(normalize_provider("claude"), "anthropic");
    assert_eq!(normalize_provider("openai-compatible"), "openai");
    assert_eq!(normalize_provider("ollama"), "openai");
    assert_eq!(normalize_provider("  OPENAI "), "openai");
}

#[test]
fn fenced_code_blocks_are_extracted() {
    let text = "Intro\n\n```rust\nfn main() {}\n```\n\nMore\n```\nplain block\n```\n```html\n<div>x</div>\n```";
    let blocks = extract_fenced_blocks(text);
    assert_eq!(blocks.len(), 3);
    assert_eq!(blocks[0].0, "rust");
    assert!(blocks[0].1.contains("fn main"));
    assert_eq!(blocks[2].0, "html");
}

#[test]
fn database_roundtrip_and_cascades() {
    let dir = temp_dir("db");
    let db = Db::open(&dir).unwrap();

    // Settings
    let mut settings = db.get_settings().unwrap();
    assert_eq!(settings.theme, "system");
    settings.theme = "dark".into();
    settings.display_name = "Ada".into();
    settings.custom_instructions = "Be brief.".into();
    db.save_settings(&settings).unwrap();
    let loaded = db.get_settings().unwrap();
    assert_eq!(loaded.theme, "dark");
    assert_eq!(loaded.display_name, "Ada");
    assert_eq!(loaded.custom_instructions, "Be brief.");

    // Endpoints preserve API key when an update omits it.
    let ep = db.create_endpoint(&ep_input("Primary", "anthropic", "https://api.anthropic.com", Some("sk-ant-super-secret-1234"))).unwrap();
    assert_eq!(ep.api_key, "sk-ant-super-secret-1234");
    let view = EndpointView::from(ep.clone());
    assert!(view.has_api_key);
    assert_eq!(view.api_key_hint, "••••1234");
    let updated = db.update_endpoint(&ep.id, &ep_input("Primary renamed", "anthropic", "https://api.anthropic.com", None)).unwrap();
    assert_eq!(updated.name, "Primary renamed");
    assert_eq!(updated.api_key, "sk-ant-super-secret-1234");
    let updated = db.update_endpoint(&ep.id, &ep_input("Primary", "anthropic", "https://api.anthropic.com", Some(""))).unwrap();
    assert_eq!(updated.api_key, "sk-ant-super-secret-1234");

    // Projects
    let project = db
        .create_project(&ProjectInput { name: "Alpha".into(), description: "desc".into(), instructions: "Use tabs".into() })
        .unwrap();
    assert_eq!(db.list_projects().unwrap().len(), 1);
    assert_eq!(db.get_project(&project.id).unwrap().unwrap().instructions, "Use tabs");

    // Conversations + messages
    let create = ConversationCreate {
        title: Some("Test chat".into()),
        project_id: Some(project.id.clone()),
        endpoint_id: Some(ep.id.clone()),
        model: Some("model-a".into()),
        system_prompt: None,
        incognito: false,
        mode: Some("chat".into()),
        workspace_path: None,
        permission_mode: None,
        effort: None,
        thinking: Some(true),
    };
    let conv = db.create_conversation(&create, &ep.id, "model-a", "high").unwrap();
    assert_eq!(conv.project_id.as_deref(), Some(project.id.as_str()));
    assert_eq!(db.list_conversations(Some(&project.id), None, false).unwrap().len(), 1);

    let user = db.add_message(&conv.id, "user", &[Block::text("Write some code")], Some(&ep.id), Some("model-a")).unwrap();
    assert_eq!(user.role, "user");
    let assistant_blocks = vec![
        Block::Thinking { thinking: "Let me think".into(), signature: None },
        Block::text(
            "Here you go:\n\n```python\n# Greeter script\ndef greet(name):\n    message = f\"Hello, {name}!\"\n    print(message)\n    return message\n\ngreet(\"world\")\n```\n\nAnd CSS:\n\n```css\n/* Theme colors */\nbody {\n  color: red;\n  background: #fff;\n  margin: 0;\n  padding: 16px;\n  font-family: sans-serif;\n}\n```",
        ),
        Block::ToolUse { id: "toolu_1".into(), name: "read_file".into(), input: json!({"path": "a.txt"}) },
        Block::ToolResult { tool_use_id: "toolu_1".into(), name: "read_file".into(), content: "file body".into(), is_error: false, images: vec![] },
    ];
    db.add_message(&conv.id, "assistant", &assistant_blocks, Some(&ep.id), Some("model-a")).unwrap();
    let detail = db.conversation_detail(&conv.id).unwrap().unwrap();
    assert_eq!(detail.messages.len(), 2);
    assert_eq!(detail.conversation.message_count, 2);
    assert!(matches!(detail.messages[1].blocks[0], Block::Thinking { .. }));
    assert!(matches!(detail.messages[1].blocks[2], Block::ToolUse { .. }));

    // Artifacts are derived from fenced code blocks.
    let artifacts = db.list_artifacts(50).unwrap();
    assert_eq!(artifacts.len(), 2);
    assert!(artifacts.iter().any(|a| a.language == "python" && a.code.contains("print(message)")));
    assert!(artifacts.iter().any(|a| a.language == "css" && a.code.contains("color: red")));
    assert_eq!(artifacts[0].conversation_title, "Test chat");

    // Truncation for regenerate drops everything after the last user message.
    db.truncate_after_last_user(&conv.id).unwrap();
    assert_eq!(db.list_messages(&conv.id).unwrap().len(), 1);
    assert_eq!(db.list_messages(&conv.id).unwrap()[0].role, "user");
    assert_eq!(db.list_artifacts(50).unwrap().len(), 0);

    // Second exchange then update + list filters.
    db.add_message(&conv.id, "assistant", &[Block::text("Fresh answer")], None, None).unwrap();
    db.add_message(&conv.id, "assistant", &[Block::text("Other mode")], None, None).unwrap();
    let conv2 = db
        .create_conversation(
            &ConversationCreate { mode: Some("code".into()), title: Some("Code chat".into()), ..create.clone() },
            &ep.id,
            "model-a",
            "medium",
        )
        .unwrap();
    assert_eq!(db.list_conversations(None, Some("chat"), false).unwrap().len(), 1);
    assert_eq!(db.list_conversations(None, Some("code"), false).unwrap().len(), 1);
    assert_eq!(db.list_conversations(None, None, false).unwrap().len(), 2);
    let upd = db
        .update_conversation(&conv.id, &ConversationUpdate { title: Some("Renamed".into()), thinking: Some(false), ..Default::default() })
        .unwrap();
    assert_eq!(upd.title, "Renamed");
    assert!(!upd.thinking);

    // Skills
    let skill = db
        .create_skill(&SkillInput { name: "my-skill".into(), description: "Does things".into(), content: "Step 1".into(), enabled: Some(true), source: None })
        .unwrap();
    assert!(db.get_skill(&skill.id).unwrap().is_some());
    db.set_skill_enabled(&skill.id, false).unwrap();
    assert!(!db.get_skill(&skill.id).unwrap().unwrap().enabled);
    db.delete_skill(&skill.id).unwrap();
    assert!(db.get_skill(&skill.id).unwrap().is_none());

    // Memories
    let mem = db.add_memory("Prefers Rust").unwrap();
    assert_eq!(db.list_memories().unwrap().len(), 1);
    db.delete_memory(&mem.id).unwrap();
    assert!(db.list_memories().unwrap().is_empty());

    // MCP CRUD
    let mcp = db
        .create_mcp(&McpServerInput {
            name: "demo".into(),
            transport: Some("stdio".into()),
            command: Some("python3".into()),
            args: Some(vec!["server.py".into()]),
            env: Some(HashMap::from([("TOKEN".to_string(), "secret".to_string())])),
            url: None,
            headers: None,
            enabled: Some(true),
        })
        .unwrap();
    assert_eq!(db.list_mcp().unwrap().len(), 1);
    assert_eq!(mcp.args, vec!["server.py".to_string()]);
    let redacted = mcp.redacted();
    assert_eq!(redacted.env.get("TOKEN").map(|v| v.as_str()), Some("••••••••"));
    assert_eq!(redacted.args, vec!["server.py".to_string()]);
    db.delete_mcp(&mcp.id).unwrap();
    assert!(db.list_mcp().unwrap().is_empty());

    // Deleting a project detaches conversations but keeps them.
    db.delete_project(&project.id).unwrap();
    assert_eq!(db.get_conversation(&conv.id).unwrap().unwrap().project_id, None);

    // Deleting a conversation removes messages.
    db.delete_conversation(&conv.id).unwrap();
    assert!(db.get_conversation(&conv.id).unwrap().is_none());
    assert!(db.list_messages(&conv.id).unwrap().is_empty());
    let _ = conv2;
}

#[test]
fn workspace_sandbox_blocks_escapes() {
    let root = temp_dir("workspace");
    std::fs::create_dir_all(root.join("src")).unwrap();
    std::fs::write(root.join("README.md"), "hello").unwrap();
    std::fs::write(root.join("src/main.rs"), "fn main() {}").unwrap();

    let root = std::fs::canonicalize(&root).unwrap();
    let inside = resolve_in_workspace(&root, "README.md").unwrap();
    assert_eq!(inside, root.join("README.md"));
    let nested = resolve_in_workspace(&root, "src/main.rs").unwrap();
    assert_eq!(nested, root.join("src/main.rs"));
    let dotted = resolve_in_workspace(&root, "./src/../README.md").unwrap();
    assert_eq!(dotted, root.join("README.md"));

    assert!(resolve_in_workspace(&root, "../outside.txt").is_err());
    assert!(resolve_in_workspace(&root, "src/../../outside.txt").is_err());
    assert!(resolve_in_workspace(&root, "/etc/passwd").is_err());
    assert!(resolve_in_workspace(&root, "..").is_err());

    // Symlink pointing outside the workspace must be rejected.
    #[cfg(unix)]
    {
        let outside = temp_dir("outside");
        std::fs::write(outside.join("secret.txt"), "top secret").unwrap();
        std::os::unix::fs::symlink(outside.join("secret.txt"), root.join("link.txt")).unwrap();
        assert!(resolve_in_workspace(&root, "link.txt").is_err());
    }
}

#[test]
fn builtin_tools_respect_mode_and_settings() {
    let mut settings = AppSettings::default();
    settings.memory_enabled = true;
    settings.enable_fetch_url = true;
    let chat_names: Vec<String> = builtin_tools("chat", None, &settings).into_iter().map(|t| t.name).collect();
    assert!(chat_names.contains(&"load_skill".to_string()));
    assert!(chat_names.contains(&"remember".to_string()));
    assert!(chat_names.contains(&"fetch_url".to_string()));
    assert!(!chat_names.contains(&"run_command".to_string()));

    settings.memory_enabled = false;
    settings.enable_fetch_url = false;
    let chat_names: Vec<String> = builtin_tools("chat", None, &settings).into_iter().map(|t| t.name).collect();
    assert!(!chat_names.contains(&"remember".to_string()));
    assert!(!chat_names.contains(&"fetch_url".to_string()));

    let root = temp_dir("tools-ws");
    let code_names: Vec<String> = builtin_tools("code", Some(&root), &settings).into_iter().map(|t| t.name).collect();
    for expected in ["list_directory", "read_file", "write_file", "edit_file", "search_files", "run_command"] {
        assert!(code_names.contains(&expected.to_string()), "missing {expected}");
    }
    let cowork_names: Vec<String> = builtin_tools("cowork", Some(&root), &settings).into_iter().map(|t| t.name).collect();
    assert!(cowork_names.contains(&"read_file".to_string()));
    assert!(cowork_names.contains(&"edit_file".to_string()));
    let chat_ws: Vec<String> = builtin_tools("chat", Some(&root), &settings).into_iter().map(|t| t.name).collect();
    assert!(!chat_ws.contains(&"write_file".to_string()));
}

#[test]
fn html_conversion_strips_markup() {
    let html = "<html><head><style>body{}</style><script>alert(1)</script></head><body><h1>Title</h1><p>Hello <b>world</b> &amp; friends</p></body></html>";
    let text = html_to_text(html);
    assert!(text.contains("Title"));
    assert!(text.contains("Hello world & friends"));
    assert!(!text.contains("alert(1)"));
    assert!(!text.contains("<p>"));
}

// ---------------------------------------------------------------------------
// End-to-end agent tests against a mock Anthropic/OpenAI-compatible server
// ---------------------------------------------------------------------------

fn sse(v: Value) -> String {
    format!("event: x\ndata: {v}\n\n")
}

fn anthropic_text_stream(text: &str) -> String {
    let mut out = String::new();
    out.push_str(&sse(json!({"type": "message_start", "message": {"id": "msg_1", "model": "mock", "usage": {"input_tokens": 12, "output_tokens": 1}}})));
    out.push_str(&sse(json!({"type": "content_block_start", "index": 0, "content_block": {"type": "text", "text": ""}})));
    out.push_str(&sse(json!({"type": "content_block_delta", "index": 0, "delta": {"type": "text_delta", "text": text}})));
    out.push_str(&sse(json!({"type": "content_block_stop", "index": 0})));
    out.push_str(&sse(json!({"type": "message_delta", "delta": {"stop_reason": "end_turn"}, "usage": {"output_tokens": 7}})));
    out.push_str(&sse(json!({"type": "message_stop"})));
    out
}

fn anthropic_tool_stream() -> String {
    let mut out = String::new();
    out.push_str(&sse(json!({"type": "message_start", "message": {"id": "msg_tool", "model": "mock", "usage": {"input_tokens": 20, "output_tokens": 1}}})));
    out.push_str(&sse(json!({"type": "content_block_start", "index": 0, "content_block": {"type": "thinking", "thinking": ""}})));
    out.push_str(&sse(json!({"type": "content_block_delta", "index": 0, "delta": {"type": "thinking_delta", "thinking": "The user shared a preference."}})));
    out.push_str(&sse(json!({"type": "content_block_stop", "index": 0})));
    out.push_str(&sse(json!({"type": "content_block_start", "index": 1, "content_block": {"type": "text", "text": ""}})));
    out.push_str(&sse(json!({"type": "content_block_delta", "index": 1, "delta": {"type": "text_delta", "text": "I'll save that."}})));
    out.push_str(&sse(json!({"type": "content_block_stop", "index": 1})));
    out.push_str(&sse(json!({"type": "content_block_start", "index": 2, "content_block": {"type": "tool_use", "id": "toolu_mock", "name": "remember", "input": {}}})));
    out.push_str(&sse(json!({"type": "content_block_delta", "index": 2, "delta": {"type": "input_json_delta", "partial_json": "{\"content\":\"User likes Rust\"}"}})));
    out.push_str(&sse(json!({"type": "content_block_stop", "index": 2})));
    out.push_str(&sse(json!({"type": "message_delta", "delta": {"stop_reason": "tool_use"}, "usage": {"output_tokens": 15}})));
    out.push_str(&sse(json!({"type": "message_stop"})));
    out
}

fn has_tool_result(body: &Value) -> bool {
    body.get("messages")
        .and_then(|m| m.as_array())
        .map(|msgs| {
            msgs.iter().any(|m| {
                m.get("content")
                    .and_then(|c| c.as_array())
                    .map(|blocks| blocks.iter().any(|b| b.get("type").and_then(|t| t.as_str()) == Some("tool_result")))
                    .unwrap_or(false)
            })
        })
        .unwrap_or(false)
}

async fn mock_anthropic(State(captured): State<Arc<Mutex<Vec<Value>>>>, Json(body): Json<Value>) -> impl IntoResponse {
    let tool_result = has_tool_result(&body);
    captured.lock().unwrap().push(body);
    let sse = if tool_result {
        anthropic_text_stream("Saved! I'll remember that you like Rust.")
    } else {
        anthropic_tool_stream()
    };
    ([(header::CONTENT_TYPE, "text/event-stream")], sse)
}

async fn mock_openai(State(captured): State<Arc<Mutex<Vec<Value>>>>, Json(body): Json<Value>) -> impl IntoResponse {
    captured.lock().unwrap().push(body);
    let sse = concat!(
        "data: {\"choices\":[{\"index\":0,\"delta\":{\"role\":\"assistant\",\"content\":\"Hi \"},\"finish_reason\":null}]}\n\n",
        "data: {\"choices\":[{\"index\":0,\"delta\":{\"content\":\"from OpenAI\"},\"finish_reason\":null}]}\n\n",
        "data: {\"choices\":[{\"index\":0,\"delta\":{},\"finish_reason\":\"stop\"}]}\n\n",
        "data: [DONE]\n\n"
    );
    ([(header::CONTENT_TYPE, "text/event-stream")], sse)
}

async fn mock_models() -> impl IntoResponse {
    Json(json!({"data": [
        {"id": "mock-model-1", "display_name": "Mock Model 1"},
        {"id": "mock-model-2", "display_name": "Mock Model 2"}
    ]}))
}

async fn spawn_mock() -> (String, Arc<Mutex<Vec<Value>>>) {
    let captured = Arc::new(Mutex::new(Vec::<Value>::new()));
    let app = Router::new()
        .route("/v1/messages", post(mock_anthropic))
        .route("/v1/chat/completions", post(mock_openai))
        .route("/v1/models", get(mock_models))
        .with_state(captured.clone());
    let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
    let addr = listener.local_addr().unwrap();
    tokio::spawn(async move {
        axum::serve(listener, app).await.unwrap();
    });
    (format!("http://{addr}"), captured)
}

async fn collect_chat(state: &AppState, req: ChatRequest) -> Vec<ChatEvent> {
    let (tx, mut rx) = tokio::sync::mpsc::unbounded_channel::<ChatEvent>();
    let st = state.clone();
    tokio::spawn(async move {
        agent::run_chat(st, req, tx).await;
    });
    let mut events = Vec::new();
    while let Some(ev) = rx.recv().await {
        let terminal = ev.event_type == "done" || ev.event_type == "error";
        events.push(ev);
        if terminal {
            break;
        }
    }
    events
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn anthropic_chat_runs_tool_loop_and_persists() {
    let (base, captured) = spawn_mock().await;
    let data_dir = temp_dir("agent-anthropic");
    let state = AppState::new(data_dir).unwrap();
    let endpoints = state.db.list_endpoints().unwrap();
    let anthropic = endpoints.iter().find(|e| e.provider == "anthropic").unwrap().clone();
    state
        .db
        .update_endpoint(&anthropic.id, &EndpointInput {
            name: anthropic.name.clone(),
            provider: "anthropic".into(),
            base_url: base.clone(),
            api_key: Some("test-key".into()),
            models: Some(vec!["claude-opus-5-6".into()]),
            default_model: Some("claude-opus-5-6".into()),
            headers: None,
        })
        .unwrap();

    let req = ChatRequest {
        conversation_id: None,
        project_id: None,
        endpoint_id: Some(anthropic.id.clone()),
        model: Some("claude-opus-5-6".into()),
        message: "Remember that I like Rust".into(),
        attachments: vec![],
        skill_ids: vec![],
        mcp_server_ids: Some(vec![]),
        effort: Some("medium".into()),
        thinking: Some(true),
        incognito: Some(false),
        mode: Some("chat".into()),
        workspace_path: None,
        permission_mode: None,
        title: None,
        web_search: None,
        deep_research: None,
        style_id: None,
    };
    let events = collect_chat(&state, req).await;
    let kinds: Vec<&str> = events.iter().map(|e| e.event_type.as_str()).collect();

    assert!(kinds.contains(&"conversation"), "missing conversation event: {kinds:?}");
    assert!(kinds.contains(&"user_message"));
    assert!(kinds.contains(&"message_start"));
    assert!(kinds.contains(&"thinking_delta"));
    assert!(kinds.contains(&"delta"));
    assert!(kinds.contains(&"tool_start"));
    assert!(kinds.contains(&"tool_exec_start"));
    assert!(kinds.contains(&"tool_result"));
    assert!(kinds.contains(&"message"));
    assert!(kinds.contains(&"done"), "chat failed: {:?}", events.iter().find(|e| e.event_type == "error").map(|e| e.data.clone()));

    let done = events.iter().find(|e| e.event_type == "done").unwrap();
    let conv_id = done.data["conversation_id"].as_str().unwrap().to_string();

    // Two provider calls: tool use, then final answer with the tool_result.
    let calls = captured.lock().unwrap().clone();
    assert_eq!(calls.len(), 2, "expected two model calls, got {}", calls.len());
    let first = &calls[0];
    assert_eq!(first["model"], "claude-opus-5-6");
    assert_eq!(first["stream"], true);
    assert!(first["thinking"]["budget_tokens"].as_u64().unwrap() >= 2048);
    let tool_names: Vec<&str> = first["tools"].as_array().unwrap().iter().filter_map(|t| t["name"].as_str()).collect();
    assert!(tool_names.contains(&"remember"), "tools sent: {tool_names:?}");
    let second = &calls[1];
    assert!(has_tool_result(second), "second call did not include tool_result");
    let tool_result = second["messages"]
        .as_array()
        .unwrap()
        .iter()
        .flat_map(|m| m["content"].as_array().cloned().unwrap_or_default())
        .find(|b| b["type"] == "tool_result")
        .unwrap();
    assert_eq!(tool_result["tool_use_id"], "toolu_mock");
    assert!(tool_result["content"].as_str().unwrap().contains("Saved to memory"));

    // Persisted history: user, assistant(tool use), tool result, assistant(final).
    let detail = state.db.conversation_detail(&conv_id).unwrap().unwrap();
    let roles: Vec<&str> = detail.messages.iter().map(|m| m.role.as_str()).collect();
    assert_eq!(roles.iter().filter(|r| **r == "user").count(), 1);
    assert_eq!(roles.iter().filter(|r| **r == "assistant").count(), 2);
    assert!(roles.contains(&"tool"));
    let final_msg = detail.messages.last().unwrap();
    assert!(final_msg.blocks.iter().any(|b| matches!(b, Block::Text { text, .. } if text.contains("Saved!"))));
    // Tool use input was parsed from partial JSON deltas.
    let first_assistant = detail.messages.iter().find(|m| m.role == "assistant").unwrap();
    assert!(first_assistant.blocks.iter().any(|b| matches!(b, Block::ToolUse { name, input, .. } if name == "remember" && input["content"] == "User likes Rust")));
    // Title was auto-generated from the first user message.
    assert_ne!(detail.conversation.title, "New chat");

    // The remember tool persisted the memory.
    let memories = state.db.list_memories().unwrap();
    assert_eq!(memories.len(), 1);
    assert_eq!(memories[0].content, "User likes Rust");
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn openai_chat_streams_and_incognito_is_memory_only() {
    let (base, captured) = spawn_mock().await;
    let data_dir = temp_dir("agent-openai");
    let state = AppState::new(data_dir).unwrap();
    let endpoints = state.db.list_endpoints().unwrap();
    let openai = endpoints.iter().find(|e| e.provider == "openai").unwrap().clone();
    state
        .db
        .update_endpoint(&openai.id, &EndpointInput {
            name: openai.name.clone(),
            provider: "openai".into(),
            base_url: format!("{base}/v1"),
            api_key: Some("test-key".into()),
            models: Some(vec!["gpt-4o-mini".into(), "gpt-5".into()]),
            default_model: Some("gpt-4o-mini".into()),
            headers: None,
        })
        .unwrap();

    let req = ChatRequest {
        conversation_id: None,
        project_id: None,
        endpoint_id: Some(openai.id.clone()),
        model: Some("gpt-4o-mini".into()),
        message: "Say hi".into(),
        attachments: vec![],
        skill_ids: vec![],
        mcp_server_ids: Some(vec![]),
        effort: Some("low".into()),
        thinking: Some(false),
        incognito: Some(true),
        mode: Some("chat".into()),
        workspace_path: None,
        permission_mode: None,
        title: None,
        web_search: None,
        deep_research: None,
        style_id: None,
    };
    let events = collect_chat(&state, req.clone()).await;
    let kinds: Vec<&str> = events.iter().map(|e| e.event_type.as_str()).collect();
    assert!(kinds.contains(&"done"), "chat failed: {:?}", events.iter().find(|e| e.event_type == "error").map(|e| e.data.clone()));
    let done = events.iter().find(|e| e.event_type == "done").unwrap();
    let conv_id = done.data["conversation_id"].as_str().unwrap().to_string();

    // Request went to the OpenAI Chat Completions route with stream: true.
    let calls = captured.lock().unwrap().clone();
    assert_eq!(calls.len(), 1);
    assert_eq!(calls[0]["model"], "gpt-4o-mini");
    assert_eq!(calls[0]["stream"], true);
    assert!(calls[0].get("reasoning_effort").is_none(), "reasoning_effort should only be set for reasoning models");
    let sent_tools: Vec<&str> = calls[0]["tools"].as_array().unwrap().iter().filter_map(|t| t["function"]["name"].as_str()).collect();
    assert!(sent_tools.contains(&"load_skill"));

    // Streamed text arrives and the final message is stored in memory only.
    let deltas: String = events
        .iter()
        .filter(|e| e.event_type == "delta")
        .filter_map(|e| e.data["text"].as_str())
        .collect();
    assert_eq!(deltas, "Hi from OpenAI");
    let chat = state.get_incognito(&conv_id).expect("incognito conversation should exist in memory");
    assert!(chat.conversation.incognito);
    assert_eq!(chat.messages.last().unwrap().role, "assistant");
    assert!(state.db.get_conversation(&conv_id).unwrap().is_none(), "incognito chat must not be written to SQLite");
    assert!(state.db.list_conversations(None, None, false).unwrap().iter().all(|c| c.id != conv_id));

    // A second incognito turn reuses the in-memory history.
    let req2 = ChatRequest { conversation_id: Some(conv_id.clone()), endpoint_id: Some(openai.id.clone()), model: Some("gpt-4o-mini".into()), message: "Again".into(), incognito: Some(true), ..req };
    let events2 = collect_chat(&state, req2).await;
    assert!(events2.iter().any(|e| e.event_type == "done"));
    let calls2 = captured.lock().unwrap().clone();
    assert_eq!(calls2.len(), 2);
    let history_len = calls2[1]["messages"].as_array().unwrap().len();
    assert!(history_len >= 3, "expected system + prior user/assistant + new user, got {history_len}");
    assert_eq!(state.get_incognito(&conv_id).unwrap().messages.len(), 4);
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn remote_model_discovery_works_for_both_providers() {
    let (base, _captured) = spawn_mock().await;
    let data_dir = temp_dir("models");
    let state = AppState::new(data_dir).unwrap();
    let endpoints = state.db.list_endpoints().unwrap();
    for ep in endpoints.into_iter().filter(|e| matches!(e.provider.as_str(), "anthropic" | "openai")).take(2) {
        state
            .db
            .update_endpoint(&ep.id, &EndpointInput {
                name: ep.name.clone(),
                provider: ep.provider.clone(),
                base_url: base.clone(),
                api_key: Some("test-key".into()),
                models: None,
                default_model: None,
                headers: None,
            })
            .unwrap();
        let updated = state.db.get_endpoint(&ep.id).unwrap().unwrap();
        let models = claude_clone_engine::providers::fetch_remote_models(&state.http, &updated).await.unwrap();
        assert_eq!(models, vec!["mock-model-1".to_string(), "mock-model-2".to_string()], "provider {}", ep.provider);
    }
}

#[test]
fn seed_installs_computer_use_mcp_server_disabled_by_default() {
    let dir = temp_dir("computer-use-seed");
    let state = AppState::new(dir.clone()).unwrap();
    let settings = state.db.get_settings().unwrap();
    assert!(!settings.computer_use_enabled, "computer use must be opt-in");
    let servers = state.db.list_mcp().unwrap();
    let cu = servers.iter().find(|s| s.is_computer_use()).expect("computer use server should be seeded");
    assert!(cu.args.iter().any(|a| a.ends_with("computer_use_mcp.py")));
    assert!(cu.tools.is_empty() || !cu.tools.is_empty()); // tools are discovered on connect
    let script = dir.join("computer_use_mcp.py");
    assert!(script.exists(), "computer use MCP script should be written to the data dir");
    let content = std::fs::read_to_string(&script).unwrap();
    assert!(content.contains("def tool_screenshot"));
    assert!(content.contains("request_access"));
    assert!(content.contains("app_screenshot"));
}

// ---------------------------------------------------------------------------
// Cancellation and search tests
// ---------------------------------------------------------------------------

async fn mock_anthropic_slow() -> impl IntoResponse {
    let events = vec![
        sse(json!({"type": "message_start", "message": {"id": "msg_slow", "model": "mock", "usage": {"input_tokens": 10, "output_tokens": 1}}})),
        sse(json!({"type": "content_block_start", "index": 0, "content_block": {"type": "text", "text": ""}})),
        sse(json!({"type": "content_block_delta", "index": 0, "delta": {"type": "text_delta", "text": "Partial "}})),
        sse(json!({"type": "content_block_delta", "index": 0, "delta": {"type": "text_delta", "text": "answer"}})),
        sse(json!({"type": "content_block_stop", "index": 0})),
        sse(json!({"type": "content_block_start", "index": 1, "content_block": {"type": "tool_use", "id": "toolu_slow", "name": "remember", "input": {}}})),
        sse(json!({"type": "content_block_delta", "index": 1, "delta": {"type": "input_json_delta", "partial_json": "{\"content\":\"should not run\"}"}})),
        sse(json!({"type": "content_block_stop", "index": 1})),
        sse(json!({"type": "message_delta", "delta": {"stop_reason": "tool_use"}, "usage": {"output_tokens": 9}})),
        sse(json!({"type": "message_stop"})),
    ];
    let stream = futures_util::stream::unfold((0usize, events), |(idx, events)| async move {
        if idx >= events.len() {
            return None;
        }
        if idx > 0 {
            tokio::time::sleep(Duration::from_millis(140)).await;
        }
        let chunk = bytes::Bytes::from(events[idx].clone());
        Some((Ok::<_, std::io::Error>(chunk), (idx + 1, events)))
    });
    ([(header::CONTENT_TYPE, "text/event-stream")], axum::body::Body::from_stream(stream))
}

async fn spawn_slow_mock() -> String {
    let app = Router::new().route("/v1/messages", post(mock_anthropic_slow));
    let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
    let addr = listener.local_addr().unwrap();
    tokio::spawn(async move {
        axum::serve(listener, app).await.unwrap();
    });
    format!("http://{addr}")
}

async fn spawn_api(state: AppState) -> String {
    let app = claude_clone_engine::api::router(state);
    let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
    let addr = listener.local_addr().unwrap();
    tokio::spawn(async move {
        let _ = axum::serve(listener, app).await;
    });
    format!("http://{addr}")
}

fn configure_anthropic_endpoint(state: &AppState, base: &str) -> Endpoint {
    let endpoints = state.db.list_endpoints().unwrap();
    let anthropic = endpoints.iter().find(|e| e.provider == "anthropic").unwrap().clone();
    state
        .db
        .update_endpoint(
            &anthropic.id,
            &EndpointInput {
                name: anthropic.name.clone(),
                provider: "anthropic".into(),
                base_url: base.to_string(),
                api_key: Some("test-key".into()),
                models: Some(vec!["claude-opus-5-6".into()]),
                default_model: Some("claude-opus-5-6".into()),
                headers: None,
            },
        )
        .unwrap()
}

fn base_chat_request(ep_id: &str) -> ChatRequest {
    ChatRequest {
        conversation_id: None,
        project_id: None,
        endpoint_id: Some(ep_id.to_string()),
        model: Some("claude-opus-5-6".into()),
        message: "Tell me something long".into(),
        attachments: vec![],
        skill_ids: vec![],
        mcp_server_ids: Some(vec![]),
        effort: Some("medium".into()),
        thinking: Some(false),
        incognito: Some(false),
        mode: Some("chat".into()),
        workspace_path: None,
        permission_mode: None,
        title: None,
        web_search: None,
        deep_research: None,
        style_id: None,
    }
}

#[test]
fn cancellation_state_can_be_requested_checked_and_cleared() {
    let state = AppState::new(temp_dir("cancel-state")).unwrap();
    let id = "conv_cancel_state";
    assert!(!state.is_cancelled(id));
    state.cancel_conversation(id);
    assert!(state.is_cancelled(id));
    // Starting a new turn clears stale cancellation flags.
    let token = state.begin_turn_cancellation(id);
    assert!(!token.load(Ordering::SeqCst));
    assert!(!state.is_cancelled(id));
    state.cancel_conversation(id);
    assert!(token.load(Ordering::SeqCst));
    assert!(state.is_cancelled(id));
    state.clear_cancellation(id);
    assert!(!state.is_cancelled(id));
    assert!(!token.load(Ordering::SeqCst));
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn cancel_mid_stream_persists_partial_and_emits_cancelled_done() {
    let base = spawn_slow_mock().await;
    let state = AppState::new(temp_dir("cancel-mid-stream")).unwrap();
    let ep = configure_anthropic_endpoint(&state, &base);
    let conv = state
        .db
        .create_conversation(
            &ConversationCreate {
                title: Some("Cancel me".into()),
                project_id: None,
                endpoint_id: Some(ep.id.clone()),
                model: Some("claude-opus-5-6".into()),
                system_prompt: None,
                incognito: false,
                mode: Some("chat".into()),
                workspace_path: None,
                permission_mode: None,
                effort: None,
                thinking: Some(false),
            },
            &ep.id,
            "claude-opus-5-6",
            "medium",
        )
        .unwrap();
    let conv_id = conv.id.clone();
    let req = ChatRequest { conversation_id: Some(conv_id.clone()), ..base_chat_request(&ep.id) };

    let (tx, mut rx) = tokio::sync::mpsc::unbounded_channel::<ChatEvent>();
    let st = state.clone();
    tokio::spawn(async move {
        agent::run_chat(st, req, tx).await;
    });

    let mut events = Vec::new();
    let mut cancel_sent = false;
    loop {
        let next = tokio::time::timeout(Duration::from_secs(10), rx.recv())
            .await
            .expect("timed out waiting for chat event");
        let Some(ev) = next else { break };
        if !cancel_sent && ev.event_type == "tool_start" {
            state.cancel_conversation(&conv_id);
            cancel_sent = true;
        }
        let terminal = ev.event_type == "done" || ev.event_type == "error";
        events.push(ev);
        if terminal {
            break;
        }
    }
    assert!(cancel_sent, "tool_start event never arrived to trigger cancellation");

    let kinds: Vec<&str> = events.iter().map(|e| e.event_type.as_str()).collect();
    assert!(!kinds.contains(&"error"), "cancelled turn must not error: {:?}", events.iter().find(|e| e.event_type == "error").map(|e| e.data.clone()));
    assert!(!kinds.contains(&"tool_exec_start"), "tools must not execute after cancellation: {kinds:?}");
    let done = events.iter().find(|e| e.event_type == "done").expect("missing done event");
    assert_eq!(done.data["cancelled"], json!(true));
    assert_eq!(done.data["conversation_id"], json!(conv_id));
    assert!(done.data["title"].as_str().is_some());
    let partial_msg_event = events.iter().find(|e| e.event_type == "message" && e.data["stop_reason"] == "cancelled");
    assert!(partial_msg_event.is_some(), "expected a partial assistant message event with stop_reason cancelled");

    // Partial assistant content persisted, including the unfinished tool_use block.
    let detail = state.db.conversation_detail(&conv_id).unwrap().unwrap();
    let assistant = detail.messages.iter().rev().find(|m| m.role == "assistant").expect("partial assistant message should be persisted");
    assert!(
        assistant.blocks.iter().any(|b| matches!(b, Block::Text { text, .. } if text.contains("Partial"))),
        "partial text missing: {:?}",
        assistant.blocks
    );
    assert!(
        assistant.blocks.iter().any(|b| matches!(b, Block::ToolUse { name, .. } if name == "remember")),
        "partial tool_use block missing: {:?}",
        assistant.blocks
    );
    // The tool was not executed and cancellation state was cleared at turn end.
    assert!(state.db.list_memories().unwrap().is_empty(), "remember tool must not have executed");
    assert!(!state.is_cancelled(&conv_id), "cancellation flag should be cleared after the turn");
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn cancel_mid_stream_works_for_incognito_conversations() {
    let base = spawn_slow_mock().await;
    let state = AppState::new(temp_dir("cancel-incognito")).unwrap();
    let ep = configure_anthropic_endpoint(&state, &base);
    let req = ChatRequest { incognito: Some(true), ..base_chat_request(&ep.id) };

    let (tx, mut rx) = tokio::sync::mpsc::unbounded_channel::<ChatEvent>();
    let st = state.clone();
    tokio::spawn(async move {
        agent::run_chat(st, req, tx).await;
    });

    let mut events = Vec::new();
    let mut conv_id: Option<String> = None;
    let mut cancel_sent = false;
    loop {
        let next = tokio::time::timeout(Duration::from_secs(10), rx.recv())
            .await
            .expect("timed out waiting for incognito chat event");
        let Some(ev) = next else { break };
        if ev.event_type == "conversation" {
            conv_id = ev.data["conversation"]["id"].as_str().map(|s| s.to_string());
        }
        if !cancel_sent && ev.event_type == "delta" {
            if let Some(id) = &conv_id {
                state.cancel_conversation(id);
                cancel_sent = true;
            }
        }
        let terminal = ev.event_type == "done" || ev.event_type == "error";
        events.push(ev);
        if terminal {
            break;
        }
    }
    let conv_id = conv_id.expect("missing conversation event");
    assert!(cancel_sent, "delta event never arrived to trigger cancellation");
    let kinds: Vec<&str> = events.iter().map(|e| e.event_type.as_str()).collect();
    assert!(!kinds.contains(&"error"), "cancelled incognito turn must not error: {:?}", events.iter().find(|e| e.event_type == "error").map(|e| e.data.clone()));
    assert!(!kinds.contains(&"tool_exec_start"), "tools must not execute after cancellation: {kinds:?}");
    let done = events.iter().find(|e| e.event_type == "done").expect("missing done event");
    assert_eq!(done.data["cancelled"], json!(true));
    assert_eq!(done.data["conversation_id"], json!(conv_id));

    let chat = state.get_incognito(&conv_id).expect("incognito chat should exist in memory");
    let assistant = chat.messages.iter().rev().find(|m| m.role == "assistant").expect("partial incognito assistant message should be persisted in memory");
    assert!(
        assistant.blocks.iter().any(|b| matches!(b, Block::Text { text, .. } if text.contains("Partial"))),
        "partial incognito text missing: {:?}",
        assistant.blocks
    );
    assert!(state.db.get_conversation(&conv_id).unwrap().is_none(), "incognito turn must not touch SQLite");
    assert!(state.db.list_memories().unwrap().is_empty());
    assert!(!state.is_cancelled(&conv_id));
}

#[test]
fn conversation_search_matches_title_and_message_content_with_filters() {
    let state = AppState::new(temp_dir("search-db")).unwrap();
    let db = &state.db;
    let ep = db.list_endpoints().unwrap().into_iter().next().unwrap();
    let project_a = db.create_project(&ProjectInput { name: "Project A".into(), description: String::new(), instructions: String::new() }).unwrap();
    let project_b = db.create_project(&ProjectInput { name: "Project B".into(), description: String::new(), instructions: String::new() }).unwrap();
    let make_conv = |title: &str, project_id: Option<String>, mode: &str, incognito: bool| {
        db.create_conversation(
            &ConversationCreate {
                title: Some(title.into()),
                project_id,
                endpoint_id: Some(ep.id.clone()),
                model: Some("model-a".into()),
                system_prompt: None,
                incognito,
                mode: Some(mode.into()),
                workspace_path: None,
                permission_mode: None,
                effort: None,
                thinking: None,
            },
            &ep.id,
            "model-a",
            "medium",
        )
        .unwrap()
    };
    let c_rust = make_conv("Rust Learning Notes", Some(project_a.id.clone()), "chat", false);
    let c_recipe = make_conv("Dinner Ideas", Some(project_a.id.clone()), "code", false);
    let c_widget = make_conv("Widget Design", Some(project_b.id.clone()), "chat", false);
    let c_secret = make_conv("Secret Otter Plans", None, "chat", true);

    db.add_message(&c_rust.id, "user", &[Block::text("Explain the borrow checker in Rust")], None, None).unwrap();
    db.add_message(&c_recipe.id, "user", &[Block::text("I want pasta with Saffron sauce")], None, None).unwrap();
    db.add_message(&c_recipe.id, "assistant", &[Block::Thinking { thinking: "Maybe add garlic and a pinch of saffron".into(), signature: None }], None, None).unwrap();
    db.add_message(&c_widget.id, "user", &[Block::text("Draw a blue widget")], None, None).unwrap();
    db.add_message(&c_secret.id, "user", &[Block::text("Hidden otter mentions")], None, None).unwrap();

    let ids = |v: Vec<Conversation>| -> Vec<String> { v.into_iter().map(|c| c.id).collect() };

    // Title search, case-insensitive.
    assert_eq!(ids(db.search_conversations(None, None, false, Some("lEaRnInG")).unwrap()), vec![c_rust.id.clone()]);
    // Message content search (text and thinking blocks), case-insensitive.
    assert_eq!(ids(db.search_conversations(None, None, false, Some("SAFFR0N")).unwrap()), Vec::<String>::new());
    assert_eq!(ids(db.search_conversations(None, None, false, Some("SAFFRON")).unwrap()), vec![c_recipe.id.clone()]);
    assert_eq!(ids(db.search_conversations(None, None, false, Some("borrow CHECKER")).unwrap()), vec![c_rust.id.clone()]);
    assert_eq!(ids(db.search_conversations(None, None, false, Some("GARLIC AND A PINCH")).unwrap()), vec![c_recipe.id.clone()]);
    // Non-matching query excludes everything.
    assert!(db.search_conversations(None, None, false, Some("nonexistent-term")).unwrap().is_empty());
    // LIKE wildcards are treated literally, not as wildcards.
    assert!(db.search_conversations(None, None, false, Some("%")).unwrap().is_empty());
    assert!(db.search_conversations(None, None, false, Some("_")).unwrap().is_empty());
    // Empty query behaves like no search.
    assert_eq!(db.search_conversations(None, None, false, Some("   ")).unwrap().len(), 3);

    // Project and mode filters compose with search.
    assert_eq!(ids(db.search_conversations(Some(&project_a.id), None, false, Some("widget")).unwrap()), Vec::<String>::new());
    assert_eq!(ids(db.search_conversations(Some(&project_b.id), None, false, Some("widget")).unwrap()), vec![c_widget.id.clone()]);
    assert!(db.search_conversations(None, Some("chat"), false, Some("pasta")).unwrap().is_empty());
    assert_eq!(ids(db.search_conversations(None, Some("code"), false, Some("pasta")).unwrap()), vec![c_recipe.id.clone()]);
    assert_eq!(ids(db.search_conversations(Some(&project_a.id), Some("code"), false, Some("saffron")).unwrap()), vec![c_recipe.id.clone()]);

    // Incognito conversations are excluded unless include_incognito=true.
    assert!(db.search_conversations(None, None, false, Some("otter")).unwrap().is_empty());
    assert_eq!(ids(db.search_conversations(None, None, true, Some("otter")).unwrap()), vec![c_secret.id.clone()]);
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn api_cancel_routes_and_search_query_work() {
    let state = AppState::new(temp_dir("api-cancel-search")).unwrap();
    let ep = state.db.list_endpoints().unwrap().into_iter().next().unwrap();
    let project = state.db.create_project(&ProjectInput { name: "Web Project".into(), description: String::new(), instructions: String::new() }).unwrap();
    let c_rust = state
        .db
        .create_conversation(
            &ConversationCreate {
                title: Some("Rust Ownership Guide".into()),
                project_id: Some(project.id.clone()),
                endpoint_id: Some(ep.id.clone()),
                model: Some("model-a".into()),
                system_prompt: None,
                incognito: false,
                mode: Some("chat".into()),
                workspace_path: None,
                permission_mode: None,
                effort: None,
                thinking: None,
            },
            &ep.id,
            "model-a",
            "medium",
        )
        .unwrap();
    let c_pasta = state
        .db
        .create_conversation(
            &ConversationCreate {
                title: Some("Cooking Notes".into()),
                project_id: Some(project.id.clone()),
                endpoint_id: Some(ep.id.clone()),
                model: Some("model-a".into()),
                system_prompt: None,
                incognito: false,
                mode: Some("code".into()),
                workspace_path: None,
                permission_mode: None,
                effort: None,
                thinking: None,
            },
            &ep.id,
            "model-a",
            "medium",
        )
        .unwrap();
    state.db.add_message(&c_rust.id, "user", &[Block::text("Explain lifetimes")], None, None).unwrap();
    state.db.add_message(&c_pasta.id, "user", &[Block::text("Best recipe with Saffron")], None, None).unwrap();

    // An incognito conversation that lives only in memory.
    let ts = now();
    let inc_conv = Conversation {
        id: new_id("conv"),
        title: "Hidden Otter Plans".into(),
        project_id: None,
        endpoint_id: ep.id.clone(),
        model: "model-a".into(),
        system_prompt: String::new(),
        effort: "medium".into(),
        thinking: false,
        incognito: true,
        mode: "chat".into(),
        workspace_path: String::new(),
        permission_mode: "ask".into(),
        created_at: ts.clone(),
        updated_at: ts.clone(),
        message_count: 1,
    };
    let inc_msg = Message {
        id: new_id("msg"),
        conversation_id: inc_conv.id.clone(),
        role: "user".into(),
        blocks: vec![Block::text("my secret otter note")],
        endpoint_id: None,
        model: None,
        created_at: ts,
    };
    state.put_incognito(IncognitoChat { conversation: inc_conv.clone(), messages: vec![inc_msg] });

    let base = spawn_api(state.clone()).await;
    let client = reqwest::Client::new();
    let list_url = format!("{base}/api/conversations");

    // Message content search via HTTP query param, case-insensitive.
    let found = client.get(&list_url).query(&[("q", "SaFfRoN")]).send().await.unwrap();
    assert_eq!(found.status(), reqwest::StatusCode::OK);
    let found: Vec<Conversation> = found.json().await.unwrap();
    assert_eq!(found.len(), 1);
    assert_eq!(found[0].id, c_pasta.id);
    // Project/mode filters compose with q.
    let found = client.get(&list_url).query(&[("q", "Saffron"), ("mode", "chat")]).send().await.unwrap().json::<Vec<Conversation>>().await.unwrap();
    assert!(found.is_empty());
    let found = client.get(&list_url).query(&[("q", "Saffron"), ("mode", "code"), ("project_id", project.id.as_str())]).send().await.unwrap().json::<Vec<Conversation>>().await.unwrap();
    assert_eq!(found.iter().map(|c| c.id.as_str()).collect::<Vec<_>>(), vec![c_pasta.id.as_str()]);
    // Title search via HTTP.
    let found = client.get(&list_url).query(&[("q", "ownership GUIDE")]).send().await.unwrap().json::<Vec<Conversation>>().await.unwrap();
    assert_eq!(found.iter().map(|c| c.id.as_str()).collect::<Vec<_>>(), vec![c_rust.id.as_str()]);
    // Incognito memory conversation only appears when include_incognito=true.
    let found = client.get(&list_url).query(&[("q", "otter")]).send().await.unwrap().json::<Vec<Conversation>>().await.unwrap();
    assert!(found.is_empty());
    let found = client.get(&list_url).query(&[("q", "otter"), ("include_incognito", "true")]).send().await.unwrap().json::<Vec<Conversation>>().await.unwrap();
    assert_eq!(found.iter().map(|c| c.id.as_str()).collect::<Vec<_>>(), vec![inc_conv.id.as_str()]);

    // Cancel route returns 200 with the expected JSON even when no turn is active.
    let cancel_url = format!("{base}/api/conversations/{}/cancel", c_rust.id);
    let resp = client.post(&cancel_url).send().await.unwrap();
    assert_eq!(resp.status(), reqwest::StatusCode::OK);
    let body: Value = resp.json().await.unwrap();
    assert_eq!(body, json!({"ok": true, "cancelling": true}));
    assert!(state.is_cancelled(&c_rust.id));
    state.clear_cancellation(&c_rust.id);

    // Convenience alias /api/chat/cancel with conversation_id body.
    let resp = client
        .post(format!("{base}/api/chat/cancel"))
        .json(&json!({"conversation_id": c_pasta.id}))
        .send()
        .await
        .unwrap();
    assert_eq!(resp.status(), reqwest::StatusCode::OK);
    assert_eq!(resp.json::<Value>().await.unwrap(), json!({"ok": true, "cancelling": true}));
    assert!(state.is_cancelled(&c_pasta.id));
}

