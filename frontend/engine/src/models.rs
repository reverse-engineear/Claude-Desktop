use serde::{Deserialize, Serialize};
use serde_json::Value;
use std::collections::HashMap;

pub const APP_VERSION: &str = env!("CARGO_PKG_VERSION");
pub const DEFAULT_PORT: u16 = 8787;

/// Static catalog derived from Claude Desktop's shipped model catalog
/// (downloads.claude.ai/model-catalog/v1/catalog.json, chat surface).
pub const ANTHROPIC_CATALOG: &[(&str, &str, &str, &str)] = &[
    ("claude-fable-5-2", "Fable 5.2", "For your toughest challenges", "New"),
    ("claude-opus-5-6", "Opus 5.6", "For complex work and everyday tasks", "Default"),
    ("claude-sonnet-5-6", "Sonnet 5.6", "Most efficient for simpler tasks", ""),
    ("claude-haiku-5-5", "Haiku 5.5", "Fastest for quick answers", ""),
    ("claude-fable-5-1", "Fable 5.1", "Previous Fable generation", ""),
    ("claude-fable-5", "Fable 5", "Previous Fable generation", ""),
    ("claude-opus-5-5", "Opus 5.5", "Previous Opus generation", ""),
    ("claude-opus-5", "Opus 5", "Previous Opus generation", ""),
    ("claude-sonnet-5-5", "Sonnet 5.5", "Previous Sonnet generation", ""),
    ("claude-sonnet-5", "Sonnet 5", "Previous Sonnet generation", ""),
    ("claude-opus-4-8", "Opus 4.8", "Legacy Opus model", ""),
    ("claude-opus-4-7", "Opus 4.7", "Legacy Opus model", ""),
    ("claude-opus-4-6", "Opus 4.6", "Legacy Opus model", ""),
    ("claude-sonnet-4-6", "Sonnet 4.6", "Legacy Sonnet model", ""),
    ("claude-haiku-4-5-20251001", "Haiku 4.5", "Legacy Haiku model", ""),
    ("claude-opus-4-1-20250805", "Opus 4.1", "Legacy Opus model", ""),
];

pub const EFFORT_LEVELS: &[&str] = &["low", "medium", "high", "xhigh", "max"];

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct Endpoint {
    pub id: String,
    pub name: String,
    /// "anthropic" or "openai" (OpenAI-compatible Chat Completions).
    pub provider: String,
    pub base_url: String,
    #[serde(default)]
    pub api_key: String,
    #[serde(default)]
    pub models: Vec<String>,
    #[serde(default)]
    pub default_model: Option<String>,
    #[serde(default)]
    pub headers: HashMap<String, String>,
    pub created_at: String,
}

/// Public view of an endpoint. The API key is never sent back to the client.
#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct EndpointView {
    pub id: String,
    pub name: String,
    pub provider: String,
    pub base_url: String,
    pub has_api_key: bool,
    pub api_key_hint: String,
    pub models: Vec<String>,
    pub default_model: Option<String>,
    pub headers: HashMap<String, String>,
    pub created_at: String,
}

impl From<Endpoint> for EndpointView {
    fn from(e: Endpoint) -> Self {
        let hint = if e.api_key.is_empty() {
            String::new()
        } else if e.api_key.len() <= 8 {
            "••••••••".to_string()
        } else {
            format!("••••{}", &e.api_key[e.api_key.len() - 4..])
        };
        Self {
            id: e.id,
            name: e.name,
            provider: e.provider,
            base_url: e.base_url,
            has_api_key: !e.api_key.is_empty(),
            api_key_hint: hint,
            models: e.models,
            default_model: e.default_model,
            headers: e.headers,
            created_at: e.created_at,
        }
    }
}

#[derive(Clone, Debug, Deserialize)]
pub struct EndpointInput {
    pub name: String,
    pub provider: String,
    pub base_url: String,
    #[serde(default)]
    pub api_key: Option<String>,
    #[serde(default)]
    pub models: Option<Vec<String>>,
    #[serde(default)]
    pub default_model: Option<String>,
    #[serde(default)]
    pub headers: Option<HashMap<String, String>>,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct Project {
    pub id: String,
    pub name: String,
    pub description: String,
    pub instructions: String,
    pub created_at: String,
    pub updated_at: String,
    #[serde(default)]
    pub conversation_count: i64,
}

#[derive(Clone, Debug, Deserialize)]
pub struct ProjectInput {
    pub name: String,
    #[serde(default)]
    pub description: String,
    #[serde(default)]
    pub instructions: String,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct Conversation {
    pub id: String,
    pub title: String,
    pub project_id: Option<String>,
    pub endpoint_id: String,
    pub model: String,
    pub system_prompt: String,
    pub effort: String,
    pub thinking: bool,
    pub incognito: bool,
    #[serde(default = "default_mode")]
    pub mode: String,
    #[serde(default)]
    pub workspace_path: String,
    #[serde(default = "default_permission")]
    pub permission_mode: String,
    pub created_at: String,
    pub updated_at: String,
    #[serde(default)]
    pub message_count: i64,
}

pub fn default_mode() -> String {
    "chat".to_string()
}

pub fn default_permission() -> String {
    "ask".to_string()
}

#[derive(Clone, Debug, Deserialize)]
pub struct ConversationCreate {
    pub title: Option<String>,
    pub project_id: Option<String>,
    pub endpoint_id: Option<String>,
    pub model: Option<String>,
    pub system_prompt: Option<String>,
    #[serde(default)]
    pub thinking: Option<bool>,
    pub effort: Option<String>,
    #[serde(default)]
    pub incognito: bool,
    #[serde(default)]
    pub mode: Option<String>,
    #[serde(default)]
    pub workspace_path: Option<String>,
    #[serde(default)]
    pub permission_mode: Option<String>,
}

#[derive(Clone, Debug, Default, Deserialize)]
pub struct ConversationUpdate {
    pub title: Option<String>,
    pub project_id: Option<Option<String>>,
    pub endpoint_id: Option<String>,
    pub model: Option<String>,
    pub system_prompt: Option<String>,
    pub thinking: Option<bool>,
    pub effort: Option<String>,
    pub incognito: Option<bool>,
    pub mode: Option<String>,
    pub workspace_path: Option<String>,
    pub permission_mode: Option<String>,
}

pub fn now() -> String {
    chrono::Utc::now().to_rfc3339_opts(chrono::SecondsFormat::Millis, true)
}

pub fn new_id(prefix: &str) -> String {
    format!("{}_{}", prefix, uuid::Uuid::new_v4().simple())
}

#[derive(Clone, Debug, Serialize, Deserialize, PartialEq)]
pub struct ToolImage {
    pub media_type: String,
    pub data: String,
}

#[derive(Clone, Debug, Serialize, Deserialize, PartialEq)]
#[serde(tag = "type", rename_all = "snake_case")]
pub enum Block {
    Text {
        text: String,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        name: Option<String>,
    },
    Thinking {
        thinking: String,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        signature: Option<String>,
    },
    ToolUse {
        id: String,
        name: String,
        input: Value,
    },
    ToolResult {
        tool_use_id: String,
        name: String,
        content: String,
        #[serde(default)]
        is_error: bool,
        /// Optional image content returned by a tool (e.g. screenshots from a computer-use MCP server).
        #[serde(default, skip_serializing_if = "Vec::is_empty")]
        images: Vec<ToolImage>,
    },
    Attachment {
        name: String,
        mime: String,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        text: Option<String>,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        data: Option<String>,
    },
    Error {
        message: String,
    },
}

impl Block {
    pub fn text(s: impl Into<String>) -> Self {
        Block::Text { text: s.into(), name: None }
    }
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct Message {
    pub id: String,
    pub conversation_id: String,
    /// user | assistant | tool
    pub role: String,
    pub blocks: Vec<Block>,
    pub endpoint_id: Option<String>,
    pub model: Option<String>,
    pub created_at: String,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct ConversationDetail {
    #[serde(flatten)]
    pub conversation: Conversation,
    pub messages: Vec<Message>,
}

#[derive(Clone, Debug, Deserialize)]
pub struct AttachmentInput {
    #[serde(default)]
    pub name: Option<String>,
    #[serde(default)]
    pub path: Option<String>,
    #[serde(default)]
    pub content: Option<String>,
    #[serde(default)]
    pub mime: Option<String>,
}

#[derive(Clone, Debug, Serialize)]
pub struct ResolvedAttachment {
    pub name: String,
    pub mime: String,
    /// "text" or "image"
    pub kind: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub text: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub data_base64: Option<String>,
    pub size: usize,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct Skill {
    pub id: String,
    pub name: String,
    pub description: String,
    pub content: String,
    pub enabled: bool,
    /// bundled | user | import
    pub source: String,
    pub created_at: String,
    pub updated_at: String,
}

#[derive(Clone, Debug, Deserialize)]
pub struct SkillInput {
    pub name: String,
    #[serde(default)]
    pub description: String,
    #[serde(default)]
    pub content: String,
    #[serde(default)]
    pub enabled: Option<bool>,
    #[serde(default)]
    pub source: Option<String>,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct McpServer {
    pub id: String,
    pub name: String,
    /// stdio | http | sse
    pub transport: String,
    pub command: String,
    pub args: Vec<String>,
    pub env: HashMap<String, String>,
    pub url: String,
    pub headers: HashMap<String, String>,
    pub enabled: bool,
    /// disconnected | connecting | connected | error
    pub status: String,
    pub last_error: Option<String>,
    pub tools: Vec<Value>,
    pub resources: Vec<Value>,
    pub prompts: Vec<Value>,
    pub server_info: Option<Value>,
    pub protocol_version: Option<String>,
    pub created_at: String,
    pub updated_at: String,
}

impl McpServer {
    /// Identify the bundled computer-use MCP server (by name or script path).
    pub fn is_computer_use(&self) -> bool {
        let n = self.name.to_lowercase();
        if n.contains("computer use") || n.contains("computer-use") || n.contains("computer_use") {
            return true;
        }
        self.args.iter().any(|a| {
            let low = a.to_lowercase().replace('\\', "/");
            low.ends_with("computer_use_mcp.py")
        })
    }

    pub fn redacted(&self) -> McpServer {
        let mut copy = self.clone();
        copy.headers = copy
            .headers
            .into_iter()
            .map(|(k, v)| {
                let lower = k.to_lowercase();
                if lower.contains("auth") || lower.contains("key") || lower.contains("token") || lower.contains("cookie") {
                    (k, "••••••••".to_string())
                } else {
                    (k, v)
                }
            })
            .collect();
        copy.env = copy
            .env
            .into_iter()
            .map(|(k, v)| {
                let lower = k.to_lowercase();
                if lower.contains("key") || lower.contains("token") || lower.contains("secret") || lower.contains("password") {
                    (k, "••••••••".to_string())
                } else {
                    (k, v)
                }
            })
            .collect();
        copy
    }
}

#[derive(Clone, Debug, Deserialize)]
pub struct McpServerInput {
    pub name: String,
    #[serde(default)]
    pub transport: Option<String>,
    #[serde(default)]
    pub command: Option<String>,
    #[serde(default)]
    pub args: Option<Vec<String>>,
    #[serde(default)]
    pub env: Option<HashMap<String, String>>,
    #[serde(default)]
    pub url: Option<String>,
    #[serde(default)]
    pub headers: Option<HashMap<String, String>>,
    #[serde(default)]
    pub enabled: Option<bool>,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct Memory {
    pub id: String,
    pub content: String,
    pub created_at: String,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
#[serde(default)]
pub struct AppSettings {
    pub theme: String,
    pub display_name: String,
    pub default_endpoint_id: Option<String>,
    pub default_model: Option<String>,
    pub custom_instructions: String,
    pub memory_enabled: bool,
    pub send_on_enter: bool,
    pub show_thinking: bool,
    pub default_thinking: bool,
    pub default_effort: String,
    pub enable_fetch_url: bool,
    pub show_tool_details: bool,
    pub computer_use_enabled: bool,
    pub language: String,
    pub font_size: String,
    pub density: String,
    pub show_tray: bool,
    pub notifications_enabled: bool,
    pub startup_on_login: bool,
    pub hardware_acceleration: bool,
    pub spell_check: bool,
    pub zoom_level: i32,
    pub web_search_enabled: bool,
    pub deep_research_enabled: bool,
    pub voice_enabled: bool,
    pub dictation_enabled: bool,
    pub read_aloud_enabled: bool,
    pub remote_control_enabled: bool,
    pub telemetry_enabled: bool,
    pub beta_features: bool,
    pub default_style: String,
    pub auto_model_selection: bool,
    pub max_tokens: u32,
    pub code_mode_enabled: bool,
    pub auto_update: bool,
    pub update_channel: String,
    pub default_workspace: String,
    pub reduce_motion: bool,
    pub high_contrast: bool,
    pub editor_word_wrap: bool,
    pub sidebar_visible: bool,
    pub show_usage: bool,
}

impl Default for AppSettings {
    fn default() -> Self {
        Self {
            theme: "light".into(),
            display_name: "there".into(),
            default_endpoint_id: None,
            default_model: None,
            custom_instructions: String::new(),
            memory_enabled: true,
            send_on_enter: true,
            show_thinking: true,
            default_thinking: false,
            default_effort: "medium".into(),
            enable_fetch_url: true,
            show_tool_details: true,
            computer_use_enabled: false,
            language: "en".into(),
            font_size: "medium".into(),
            density: "comfortable".into(),
            show_tray: true,
            notifications_enabled: true,
            startup_on_login: false,
            hardware_acceleration: true,
            spell_check: true,
            zoom_level: 100,
            web_search_enabled: true,
            deep_research_enabled: true,
            voice_enabled: true,
            dictation_enabled: false,
            read_aloud_enabled: true,
            remote_control_enabled: false,
            telemetry_enabled: false,
            beta_features: false,
            default_style: "normal".into(),
            auto_model_selection: false,
            max_tokens: 8192,
            code_mode_enabled: false,
            auto_update: true,
            update_channel: "stable".into(),
            default_workspace: String::new(),
            reduce_motion: false,
            high_contrast: false,
            editor_word_wrap: true,
            sidebar_visible: true,
            show_usage: true,
        }
    }
}

#[derive(Clone, Debug, Default, Deserialize)]
pub struct SettingsPatch {
    pub theme: Option<String>,
    pub display_name: Option<String>,
    pub default_endpoint_id: Option<String>,
    pub default_model: Option<String>,
    pub custom_instructions: Option<String>,
    pub memory_enabled: Option<bool>,
    pub send_on_enter: Option<bool>,
    pub show_thinking: Option<bool>,
    pub default_thinking: Option<bool>,
    pub default_effort: Option<String>,
    pub enable_fetch_url: Option<bool>,
    pub show_tool_details: Option<bool>,
    pub computer_use_enabled: Option<bool>,
}

#[derive(Clone, Debug, Serialize)]
pub struct ModelInfo {
    pub id: String,
    pub name: String,
    pub description: String,
    pub badge: String,
    pub provider: String,
    pub endpoint_id: String,
    pub endpoint_name: String,
    pub context_window: u32,
    pub capabilities: Vec<String>,
    pub effort_levels: Vec<String>,
}

pub fn anthropic_model_info(id: &str) -> (String, String) {
    for (mid, name, desc, _badge) in ANTHROPIC_CATALOG {
        if *mid == id {
            return ((*name).to_string(), (*desc).to_string());
        }
    }
    // Friendly fallback for arbitrary Anthropic model IDs.
    let name = id
        .strip_prefix("claude-")
        .unwrap_or(id)
        .split('-')
        .map(|p| {
            let mut c = p.chars();
            match c.next() {
                Some(f) => format!("{}{}", f.to_uppercase(), c.as_str()),
                None => String::new(),
            }
        })
        .collect::<Vec<_>>()
        .join(" ");
    (name, "Custom Anthropic model".into())
}

/// Request accepted by /api/chat, /api/chat/stream and the chat WebSocket.
#[derive(Clone, Debug, Default, Deserialize)]
pub struct ChatRequest {
    #[serde(default)]
    pub conversation_id: Option<String>,
    #[serde(default)]
    pub project_id: Option<String>,
    #[serde(default)]
    pub endpoint_id: Option<String>,
    #[serde(default)]
    pub model: Option<String>,
    #[serde(default)]
    pub message: String,
    #[serde(default)]
    pub attachments: Vec<AttachmentInput>,
    #[serde(default)]
    pub skill_ids: Vec<String>,
    /// None means every enabled MCP server; Some restricts to those IDs.
    #[serde(default)]
    pub mcp_server_ids: Option<Vec<String>>,
    #[serde(default)]
    pub effort: Option<String>,
    #[serde(default)]
    pub thinking: Option<bool>,
    #[serde(default)]
    pub incognito: Option<bool>,
    #[serde(default)]
    pub mode: Option<String>,
    #[serde(default)]
    pub workspace_path: Option<String>,
    #[serde(default)]
    pub permission_mode: Option<String>,
    #[serde(default)]
    pub title: Option<String>,
    #[serde(default)]
    pub web_search: Option<bool>,
    #[serde(default)]
    pub deep_research: Option<bool>,
    #[serde(default)]
    pub style_id: Option<String>,
}

/// A code block surfaced as an artifact by scanning stored messages.
#[derive(Clone, Debug, Serialize)]
pub struct Artifact {
    pub id: String,
    pub conversation_id: String,
    pub conversation_title: String,
    pub message_id: String,
    pub title: String,
    pub language: String,
    pub code: String,
    pub created_at: String,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct ProjectFile {
    pub id: String,
    pub project_id: String,
    pub name: String,
    pub mime: String,
    pub content: String,
    pub size: usize,
    pub created_at: String,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct SavedArtifact {
    pub id: String,
    pub conversation_id: Option<String>,
    pub message_id: Option<String>,
    pub title: String,
    pub language: String,
    pub code: String,
    pub created_at: String,
    pub updated_at: String,
}

#[derive(Clone, Debug, Deserialize)]
pub struct ProjectFileInput {
    #[serde(default)]
    pub name: Option<String>,
    #[serde(default)]
    pub mime: Option<String>,
    #[serde(default)]
    pub content: Option<String>,
    #[serde(default)]
    pub path: Option<String>,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct ChatEvent {
    #[serde(rename = "type")]
    pub event_type: String,
    #[serde(flatten)]
    pub data: Value,
}

pub fn event(event_type: &str, data: Value) -> ChatEvent {
    ChatEvent { event_type: event_type.to_string(), data }
}
