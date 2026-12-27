use crate::db::Db;
use crate::mcp::McpManager;
use crate::models::{Conversation, Message};
use anyhow::Result;
use std::collections::HashMap;
use std::path::PathBuf;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex};
use std::time::Duration;

/// A conversation kept only in memory (incognito). It is never written to SQLite
/// and disappears when the engine exits.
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
    /// Active (or pending) cancellation tokens keyed by conversation id.
    cancellations: Arc<Mutex<HashMap<String, Arc<AtomicBool>>>>,
    /// Pending interactive tool-approval requests keyed by approval id.
    pub approvals: Arc<Mutex<HashMap<String, tokio::sync::oneshot::Sender<bool>>>>,
}

impl AppState {
    pub fn new(data_dir: PathBuf) -> Result<Self> {
        let db = Db::open(&data_dir)?;
        crate::seed::seed_all(&db)?;
        let _ = crate::features::ensure_schema(&db);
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
            cancellations: Arc::new(Mutex::new(HashMap::new())),
            approvals: Arc::new(Mutex::new(HashMap::new())),
        })
    }

    /// Register a pending approval request and return the receiver that resolves to the user's decision.
    pub fn register_approval(&self, id: &str) -> tokio::sync::oneshot::Receiver<bool> {
        let (tx, rx) = tokio::sync::oneshot::channel();
        self.approvals.lock().unwrap().insert(id.to_string(), tx);
        rx
    }

    /// Resolve a pending approval. Returns true if a waiter was present.
    pub fn resolve_approval(&self, id: &str, approved: bool) -> bool {
        if let Some(tx) = self.approvals.lock().unwrap().remove(id) {
            let _ = tx.send(approved);
            true
        } else {
            false
        }
    }

    /// Request cancellation for a conversation. Works even when no turn is
    /// currently active (the flag is treated as stale and cleared when the next
    /// turn starts).
    pub fn cancel_conversation(&self, id: &str) {
        let mut map = self.cancellations.lock().unwrap();
        let token = map.entry(id.to_string()).or_insert_with(|| Arc::new(AtomicBool::new(false)));
        token.store(true, Ordering::SeqCst);
    }

    /// Clear any cancellation state for a conversation.
    pub fn clear_cancellation(&self, id: &str) {
        if let Some(token) = self.cancellations.lock().unwrap().remove(id) {
            token.store(false, Ordering::SeqCst);
        }
    }

    /// Whether a cancellation has been requested for the conversation.
    pub fn is_cancelled(&self, id: &str) -> bool {
        self.cancellations
            .lock()
            .unwrap()
            .get(id)
            .map(|token| token.load(Ordering::SeqCst))
            .unwrap_or(false)
    }

    /// Begin a new turn: clear any stale cancellation flag and return the
    /// shared token that providers can poll while streaming.
    pub fn begin_turn_cancellation(&self, id: &str) -> Arc<AtomicBool> {
        let mut map = self.cancellations.lock().unwrap();
        let token = map.entry(id.to_string()).or_insert_with(|| Arc::new(AtomicBool::new(false)));
        token.store(false, Ordering::SeqCst);
        token.clone()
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
