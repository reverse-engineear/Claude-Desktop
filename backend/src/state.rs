use crate::db::Db;
use crate::mcp::McpManager;
use crate::models::{Conversation, Message};
use anyhow::Result;
use std::collections::HashMap;
use std::path::PathBuf;
use std::sync::{Arc, Mutex};
use std::time::Duration;

/// A conversation kept only in memory (incognito). It is never written to SQLite
/// and disappears when the backend exits.
#[derive(Clone, Debug)]
pub struct IncognitoChat {
    pub conversation: Conversation,
    pub messages: Vec<Message>,
}

#[derive(Clone)]
pub struct AppState {
    pub db: Db,
    pub mcp: McpManager,
    pub http: reqwest::Client,
    pub incognito: Arc<Mutex<HashMap<String, IncognitoChat>>>,
}

impl AppState {
    pub fn new(data_dir: PathBuf) -> Result<Self> {
        let db = Db::open(&data_dir)?;
        crate::seed::seed_all(&db)?;
        let http = reqwest::Client::builder()
            .connect_timeout(Duration::from_secs(20))
            .pool_idle_timeout(Duration::from_secs(90))
            .user_agent(format!("claude-desktop-clone/{}", crate::models::APP_VERSION))
            .build()?;
        let mcp = McpManager::new(db.clone());
        Ok(Self {
            db,
            mcp,
            http,
            incognito: Arc::new(Mutex::new(HashMap::new())),
        })
    }

    pub fn default_data_dir() -> PathBuf {
        if let Ok(dir) = std::env::var("CLAUDE_CLONE_DATA_DIR") {
            if !dir.trim().is_empty() {
                return PathBuf::from(dir);
            }
        }
        dirs::data_dir()
            .map(|d| d.join("claude-desktop-clone"))
            .unwrap_or_else(|| PathBuf::from(".claude-desktop-clone"))
    }

    pub fn get_incognito(&self, id: &str) -> Option<IncognitoChat> {
        self.incognito.lock().unwrap().get(id).cloned()
    }

    pub fn put_incognito(&self, chat: IncognitoChat) {
        self.incognito.lock().unwrap().insert(chat.conversation.id.clone(), chat);
    }

    pub fn remove_incognito(&self, id: &str) -> Option<IncognitoChat> {
        self.incognito.lock().unwrap().remove(id)
    }
}
