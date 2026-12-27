use crate::models::*;
use anyhow::{anyhow, Result};
use rusqlite::{params, Connection, OptionalExtension, Row};
use serde_json::Value;
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex};

/// SQLite-backed store. A single connection is guarded by a mutex: all queries are short,
/// local and synchronous, while long-running network/model work happens outside the lock.
#[derive(Clone)]
pub struct Db {
    conn: Arc<Mutex<Connection>>,
    pub data_dir: PathBuf,
}

fn json<T: serde::Serialize>(v: &T) -> String {
    serde_json::to_string(v).unwrap_or_else(|_| "null".into())
}

fn parse_json<T: serde::de::DeserializeOwned + Default>(s: &str) -> T {
    serde_json::from_str(s).unwrap_or_default()
}

impl Db {
    pub fn open(data_dir: impl AsRef<Path>) -> Result<Self> {
        let data_dir = data_dir.as_ref().to_path_buf();
        std::fs::create_dir_all(&data_dir)?;
        let conn = Connection::open(data_dir.join("claude-clone.db"))?;
        conn.pragma_update(None, "journal_mode", "WAL")?;
        conn.pragma_update(None, "foreign_keys", "ON")?;
        let db = Self {
            conn: Arc::new(Mutex::new(conn)),
            data_dir,
        };
        db.migrate()?;
        Ok(db)
    }

    /// Run a closure with exclusive access to the underlying SQLite connection.
    /// Feature modules use this to create and manage their own tables without
    /// exposing the connection publicly.
    pub fn with_conn<T>(&self, f: impl FnOnce(&Connection) -> Result<T>) -> Result<T> {
        let conn = self.conn.lock().unwrap();
        f(&conn)
    }

    fn migrate(&self) -> Result<()> {
        let conn = self.conn.lock().unwrap();
        conn.execute_batch(
            r#"
            CREATE TABLE IF NOT EXISTS settings (
                id INTEGER PRIMARY KEY CHECK (id = 1),
                json TEXT NOT NULL
            );
            CREATE TABLE IF NOT EXISTS endpoints (
                id TEXT PRIMARY KEY,
                name TEXT NOT NULL,
                provider TEXT NOT NULL,
                base_url TEXT NOT NULL,
                api_key TEXT NOT NULL DEFAULT '',
                models_json TEXT NOT NULL DEFAULT '[]',
                default_model TEXT,
                headers_json TEXT NOT NULL DEFAULT '{}',
                created_at TEXT NOT NULL
            );
            CREATE TABLE IF NOT EXISTS projects (
                id TEXT PRIMARY KEY,
                name TEXT NOT NULL,
                description TEXT NOT NULL DEFAULT '',
                instructions TEXT NOT NULL DEFAULT '',
                created_at TEXT NOT NULL,
                updated_at TEXT NOT NULL
            );
            CREATE TABLE IF NOT EXISTS conversations (
                id TEXT PRIMARY KEY,
                title TEXT NOT NULL,
                project_id TEXT,
                endpoint_id TEXT NOT NULL DEFAULT '',
                model TEXT NOT NULL DEFAULT '',
                system_prompt TEXT NOT NULL DEFAULT '',
                effort TEXT NOT NULL DEFAULT 'medium',
                thinking INTEGER NOT NULL DEFAULT 0,
                incognito INTEGER NOT NULL DEFAULT 0,
                mode TEXT NOT NULL DEFAULT 'chat',
                workspace_path TEXT NOT NULL DEFAULT '',
                permission_mode TEXT NOT NULL DEFAULT 'ask',
                created_at TEXT NOT NULL,
                updated_at TEXT NOT NULL
            );
            CREATE TABLE IF NOT EXISTS messages (
                id TEXT PRIMARY KEY,
                conversation_id TEXT NOT NULL,
                role TEXT NOT NULL,
                blocks_json TEXT NOT NULL,
                endpoint_id TEXT,
                model TEXT,
                created_at TEXT NOT NULL
            );
            CREATE INDEX IF NOT EXISTS idx_messages_conversation ON messages(conversation_id, created_at);
            CREATE TABLE IF NOT EXISTS skills (
                id TEXT PRIMARY KEY,
                name TEXT NOT NULL UNIQUE,
                description TEXT NOT NULL DEFAULT '',
                content TEXT NOT NULL DEFAULT '',
                enabled INTEGER NOT NULL DEFAULT 1,
                source TEXT NOT NULL DEFAULT 'user',
                created_at TEXT NOT NULL,
                updated_at TEXT NOT NULL
            );
            CREATE TABLE IF NOT EXISTS mcp_servers (
                id TEXT PRIMARY KEY,
                name TEXT NOT NULL UNIQUE,
                transport TEXT NOT NULL DEFAULT 'stdio',
                command TEXT NOT NULL DEFAULT '',
                args_json TEXT NOT NULL DEFAULT '[]',
                env_json TEXT NOT NULL DEFAULT '{}',
                url TEXT NOT NULL DEFAULT '',
                headers_json TEXT NOT NULL DEFAULT '{}',
                enabled INTEGER NOT NULL DEFAULT 1,
                status TEXT NOT NULL DEFAULT 'disconnected',
                last_error TEXT,
                tools_json TEXT NOT NULL DEFAULT '[]',
                resources_json TEXT NOT NULL DEFAULT '[]',
                prompts_json TEXT NOT NULL DEFAULT '[]',
                server_info_json TEXT,
                protocol_version TEXT,
                created_at TEXT NOT NULL,
                updated_at TEXT NOT NULL
            );
            CREATE TABLE IF NOT EXISTS memories (
                id TEXT PRIMARY KEY,
                content TEXT NOT NULL,
                created_at TEXT NOT NULL
            );
            CREATE TABLE IF NOT EXISTS project_files (
                id TEXT PRIMARY KEY,
                project_id TEXT NOT NULL,
                name TEXT NOT NULL,
                mime TEXT NOT NULL DEFAULT 'text/plain',
                content TEXT NOT NULL DEFAULT '',
                size INTEGER NOT NULL DEFAULT 0,
                created_at TEXT NOT NULL
            );
            CREATE TABLE IF NOT EXISTS saved_artifacts (
                id TEXT PRIMARY KEY,
                conversation_id TEXT,
                message_id TEXT,
                title TEXT NOT NULL DEFAULT 'Untitled artifact',
                language TEXT NOT NULL DEFAULT 'text',
                code TEXT NOT NULL DEFAULT '',
                created_at TEXT NOT NULL,
                updated_at TEXT NOT NULL
            );
            CREATE TABLE IF NOT EXISTS message_feedback (
                message_id TEXT PRIMARY KEY,
                conversation_id TEXT NOT NULL,
                rating TEXT NOT NULL DEFAULT '',
                comment TEXT NOT NULL DEFAULT '',
                updated_at TEXT NOT NULL
            );
            CREATE TABLE IF NOT EXISTS shared_conversations (
                token TEXT PRIMARY KEY,
                conversation_id TEXT NOT NULL,
                created_at TEXT NOT NULL
            );
            "#,
        )?;
        // Lightweight forward-compatible migrations for databases created by older builds.
        let cols: Vec<String> = conn
            .prepare("PRAGMA table_info(conversations)")?
            .query_map([], |r| r.get::<_, String>(1))?
            .filter_map(|r| r.ok())
            .collect();
        for (name, ddl) in [
            ("mode", "ALTER TABLE conversations ADD COLUMN mode TEXT NOT NULL DEFAULT 'chat'"),
            ("workspace_path", "ALTER TABLE conversations ADD COLUMN workspace_path TEXT NOT NULL DEFAULT ''"),
            ("permission_mode", "ALTER TABLE conversations ADD COLUMN permission_mode TEXT NOT NULL DEFAULT 'ask'"),
        ] {
            if !cols.iter().any(|c| c == name) {
                conn.execute(ddl, [])?;
            }
        }
        Ok(())
    }

    // ---------- settings ----------
    pub fn get_settings(&self) -> Result<AppSettings> {
        let conn = self.conn.lock().unwrap();
        let raw: Option<String> = conn
            .query_row("SELECT json FROM settings WHERE id = 1", [], |r| r.get(0))
            .optional()?;
        Ok(raw.and_then(|s| serde_json::from_str(&s).ok()).unwrap_or_default())
    }

    pub fn save_settings(&self, s: &AppSettings) -> Result<()> {
        let conn = self.conn.lock().unwrap();
        conn.execute(
            "INSERT INTO settings (id, json) VALUES (1, ?1) ON CONFLICT(id) DO UPDATE SET json = excluded.json",
            params![json(s)],
        )?;
        Ok(())
    }

    // ---------- endpoints ----------
    fn endpoint_from_row(r: &Row) -> rusqlite::Result<Endpoint> {
        Ok(Endpoint {
            id: r.get(0)?,
            name: r.get(1)?,
            provider: r.get(2)?,
            base_url: r.get(3)?,
            api_key: r.get(4)?,
            models: parse_json(&r.get::<_, String>(5)?),
            default_model: r.get(6)?,
            headers: parse_json(&r.get::<_, String>(7)?),
            created_at: r.get(8)?,
        })
    }

    pub fn list_endpoints(&self) -> Result<Vec<Endpoint>> {
        let conn = self.conn.lock().unwrap();
        let mut stmt = conn.prepare("SELECT id,name,provider,base_url,api_key,models_json,default_model,headers_json,created_at FROM endpoints ORDER BY created_at ASC")?;
        let rows = stmt.query_map([], Self::endpoint_from_row)?;
        Ok(rows.filter_map(|r| r.ok()).collect())
    }

    pub fn get_endpoint(&self, id: &str) -> Result<Option<Endpoint>> {
        let conn = self.conn.lock().unwrap();
        Ok(conn
            .query_row(
                "SELECT id,name,provider,base_url,api_key,models_json,default_model,headers_json,created_at FROM endpoints WHERE id = ?1",
                params![id],
                Self::endpoint_from_row,
            )
            .optional()?)
    }

    pub fn create_endpoint(&self, input: &EndpointInput) -> Result<Endpoint> {
        let provider = normalize_provider(&input.provider);
        let e = Endpoint {
            id: new_id("ep"),
            name: input.name.trim().to_string(),
            provider,
            base_url: input.base_url.trim().trim_end_matches('/').to_string(),
            api_key: input.api_key.clone().unwrap_or_default(),
            models: input.models.clone().unwrap_or_default(),
            default_model: input.default_model.clone(),
            headers: input.headers.clone().unwrap_or_default(),
            created_at: now(),
        };
        let conn = self.conn.lock().unwrap();
        conn.execute(
            "INSERT INTO endpoints (id,name,provider,base_url,api_key,models_json,default_model,headers_json,created_at) VALUES (?1,?2,?3,?4,?5,?6,?7,?8,?9)",
            params![e.id, e.name, e.provider, e.base_url, e.api_key, json(&e.models), e.default_model, json(&e.headers), e.created_at],
        )?;
        Ok(e)
    }

    pub fn update_endpoint(&self, id: &str, input: &EndpointInput) -> Result<Endpoint> {
        let mut e = self.get_endpoint(id)?.ok_or_else(|| anyhow!("Endpoint not found"))?;
        e.name = input.name.trim().to_string();
        e.provider = normalize_provider(&input.provider);
        e.base_url = input.base_url.trim().trim_end_matches('/').to_string();
        // An omitted or blank key preserves the stored secret; this lets the UI edit metadata
        // without ever round-tripping the API key to the browser.
        if let Some(key) = &input.api_key {
            if !key.trim().is_empty() {
                e.api_key = key.trim().to_string();
            }
        }
        if let Some(models) = &input.models {
            e.models = models.clone();
        }
        e.default_model = input.default_model.clone().or(e.default_model);
        if let Some(headers) = &input.headers {
            e.headers = headers.clone();
        }
        let conn = self.conn.lock().unwrap();
        conn.execute(
            "UPDATE endpoints SET name=?2, provider=?3, base_url=?4, api_key=?5, models_json=?6, default_model=?7, headers_json=?8 WHERE id=?1",
            params![id, e.name, e.provider, e.base_url, e.api_key, json(&e.models), e.default_model, json(&e.headers)],
        )?;
        Ok(e)
    }

    pub fn set_endpoint_models(&self, id: &str, models: &[String], default_model: Option<&str>) -> Result<()> {
        let conn = self.conn.lock().unwrap();
        conn.execute(
            "UPDATE endpoints SET models_json=?2, default_model=COALESCE(?3, default_model) WHERE id=?1",
            params![id, json(&models.to_vec()), default_model],
        )?;
        Ok(())
    }

    pub fn delete_endpoint(&self, id: &str) -> Result<()> {
        let conn = self.conn.lock().unwrap();
        conn.execute("DELETE FROM endpoints WHERE id=?1", params![id])?;
        Ok(())
    }

    // ---------- projects ----------
    fn project_from_row(r: &Row) -> rusqlite::Result<Project> {
        Ok(Project {
            id: r.get(0)?,
            name: r.get(1)?,
            description: r.get(2)?,
            instructions: r.get(3)?,
            created_at: r.get(4)?,
            updated_at: r.get(5)?,
            conversation_count: r.get::<_, i64>(6).unwrap_or(0),
        })
    }

    pub fn list_projects(&self) -> Result<Vec<Project>> {
        let conn = self.conn.lock().unwrap();
        let mut stmt = conn.prepare(
            "SELECT p.id,p.name,p.description,p.instructions,p.created_at,p.updated_at,
             (SELECT COUNT(*) FROM conversations c WHERE c.project_id=p.id AND c.incognito=0)
             FROM projects p ORDER BY p.updated_at DESC",
        )?;
        let rows = stmt.query_map([], Self::project_from_row)?;
        Ok(rows.filter_map(|r| r.ok()).collect())
    }

    pub fn get_project(&self, id: &str) -> Result<Option<Project>> {
        let conn = self.conn.lock().unwrap();
        Ok(conn
            .query_row(
                "SELECT p.id,p.name,p.description,p.instructions,p.created_at,p.updated_at,
                 (SELECT COUNT(*) FROM conversations c WHERE c.project_id=p.id AND c.incognito=0)
                 FROM projects p WHERE p.id=?1",
                params![id],
                Self::project_from_row,
            )
            .optional()?)
    }

    pub fn create_project(&self, input: &ProjectInput) -> Result<Project> {
        let p = Project {
            id: new_id("proj"),
            name: if input.name.trim().is_empty() { "Untitled project".into() } else { input.name.trim().into() },
            description: input.description.clone(),
            instructions: input.instructions.clone(),
            created_at: now(),
            updated_at: now(),
            conversation_count: 0,
        };
        let conn = self.conn.lock().unwrap();
        conn.execute(
            "INSERT INTO projects (id,name,description,instructions,created_at,updated_at) VALUES (?1,?2,?3,?4,?5,?6)",
            params![p.id, p.name, p.description, p.instructions, p.created_at, p.updated_at],
        )?;
        Ok(p)
    }

    pub fn update_project(&self, id: &str, input: &ProjectInput) -> Result<Project> {
        let mut p = self.get_project(id)?.ok_or_else(|| anyhow!("Project not found"))?;
        p.name = if input.name.trim().is_empty() { p.name } else { input.name.trim().into() };
        p.description = input.description.clone();
        p.instructions = input.instructions.clone();
        p.updated_at = now();
        let conn = self.conn.lock().unwrap();
        conn.execute(
            "UPDATE projects SET name=?2,description=?3,instructions=?4,updated_at=?5 WHERE id=?1",
            params![id, p.name, p.description, p.instructions, p.updated_at],
        )?;
        Ok(p)
    }

    pub fn delete_project(&self, id: &str) -> Result<()> {
        let conn = self.conn.lock().unwrap();
        conn.execute("UPDATE conversations SET project_id=NULL WHERE project_id=?1", params![id])?;
        conn.execute("DELETE FROM projects WHERE id=?1", params![id])?;
        Ok(())
    }

    // ---------- conversations ----------
    fn conversation_from_row(r: &Row) -> rusqlite::Result<Conversation> {
        Ok(Conversation {
            id: r.get(0)?,
            title: r.get(1)?,
            project_id: r.get(2)?,
            endpoint_id: r.get(3)?,
            model: r.get(4)?,
            system_prompt: r.get(5)?,
            effort: r.get(6)?,
            thinking: r.get::<_, i64>(7)? != 0,
            incognito: r.get::<_, i64>(8)? != 0,
            mode: r.get(9)?,
            workspace_path: r.get(10)?,
            permission_mode: r.get(11)?,
            created_at: r.get(12)?,
            updated_at: r.get(13)?,
            message_count: r.get::<_, i64>(14).unwrap_or(0),
        })
    }

    const CONV_COLS: &'static str = "c.id,c.title,c.project_id,c.endpoint_id,c.model,c.system_prompt,c.effort,c.thinking,c.incognito,c.mode,c.workspace_path,c.permission_mode,c.created_at,c.updated_at,(SELECT COUNT(*) FROM messages m WHERE m.conversation_id=c.id)";

    pub fn list_conversations(&self, project_id: Option<&str>, mode: Option<&str>, include_incognito: bool) -> Result<Vec<Conversation>> {
        self.search_conversations(project_id, mode, include_incognito, None)
    }

    /// List conversations, optionally filtering by a case-insensitive search
    /// term matched against the title or any stored message block content.
    pub fn search_conversations(
        &self,
        project_id: Option<&str>,
        mode: Option<&str>,
        include_incognito: bool,
        query: Option<&str>,
    ) -> Result<Vec<Conversation>> {
        let conn = self.conn.lock().unwrap();
        let mut sql = format!("SELECT {} FROM conversations c WHERE 1=1", Self::CONV_COLS);
        let mut args: Vec<String> = Vec::new();
        if !include_incognito {
            sql.push_str(" AND c.incognito=0");
        }
        if let Some(pid) = project_id {
            sql.push_str(" AND c.project_id=?");
            args.push(pid.to_string());
        }
        if let Some(mode) = mode {
            sql.push_str(" AND c.mode=?");
            args.push(mode.to_string());
        }
        if let Some(term) = query.map(str::trim).filter(|q| !q.is_empty()) {
            // instr() avoids LIKE wildcard injection and works for arbitrary
            // user input. lower() gives case-insensitive matching for ASCII.
            sql.push_str(
                " AND (instr(lower(c.title), lower(?)) > 0 OR EXISTS (SELECT 1 FROM messages m WHERE m.conversation_id=c.id AND instr(lower(m.blocks_json), lower(?)) > 0))",
            );
            args.push(term.to_string());
            args.push(term.to_string());
        }
        sql.push_str(" ORDER BY c.updated_at DESC");
        let mut stmt = conn.prepare(&sql)?;
        let rows = stmt.query_map(rusqlite::params_from_iter(args.iter()), Self::conversation_from_row)?;
        Ok(rows.filter_map(|r| r.ok()).collect())
    }

    pub fn get_conversation(&self, id: &str) -> Result<Option<Conversation>> {
        let conn = self.conn.lock().unwrap();
        let sql = format!("SELECT {} FROM conversations c WHERE c.id=?1", Self::CONV_COLS);
        Ok(conn.query_row(&sql, params![id], Self::conversation_from_row).optional()?)
    }

    pub fn create_conversation(&self, input: &ConversationCreate, endpoint_id: &str, model: &str, effort: &str) -> Result<Conversation> {
        let ts = now();
        let c = Conversation {
            id: new_id("conv"),
            title: input.title.clone().filter(|t| !t.trim().is_empty()).unwrap_or_else(|| "New chat".into()),
            project_id: input.project_id.clone(),
            endpoint_id: endpoint_id.into(),
            model: model.into(),
            system_prompt: input.system_prompt.clone().unwrap_or_default(),
            effort: effort.into(),
            thinking: input.thinking.unwrap_or(false),
            incognito: input.incognito,
            mode: input.mode.clone().unwrap_or_else(default_mode),
            workspace_path: input.workspace_path.clone().unwrap_or_default(),
            permission_mode: input.permission_mode.clone().unwrap_or_else(default_permission),
            created_at: ts.clone(),
            updated_at: ts,
            message_count: 0,
        };
        let conn = self.conn.lock().unwrap();
        conn.execute(
            "INSERT INTO conversations (id,title,project_id,endpoint_id,model,system_prompt,effort,thinking,incognito,mode,workspace_path,permission_mode,created_at,updated_at) VALUES (?1,?2,?3,?4,?5,?6,?7,?8,?9,?10,?11,?12,?13,?14)",
            params![c.id, c.title, c.project_id, c.endpoint_id, c.model, c.system_prompt, c.effort, c.thinking as i64, c.incognito as i64, c.mode, c.workspace_path, c.permission_mode, c.created_at, c.updated_at],
        )?;
        Ok(c)
    }

    pub fn update_conversation(&self, id: &str, u: &ConversationUpdate) -> Result<Conversation> {
        let mut c = self.get_conversation(id)?.ok_or_else(|| anyhow!("Conversation not found"))?;
        if let Some(t) = &u.title {
            if !t.trim().is_empty() {
                c.title = t.trim().to_string();
            }
        }
        if let Some(p) = &u.project_id {
            c.project_id = p.clone();
        }
        if let Some(e) = &u.endpoint_id {
            c.endpoint_id = e.clone();
        }
        if let Some(m) = &u.model {
            c.model = m.clone();
        }
        if let Some(s) = &u.system_prompt {
            c.system_prompt = s.clone();
        }
        if let Some(e) = &u.effort {
            c.effort = e.clone();
        }
        if let Some(t) = u.thinking {
            c.thinking = t;
        }
        if let Some(i) = u.incognito {
            c.incognito = i;
        }
        if let Some(m) = &u.mode {
            c.mode = m.clone();
        }
        if let Some(w) = &u.workspace_path {
            c.workspace_path = w.clone();
        }
        if let Some(p) = &u.permission_mode {
            c.permission_mode = p.clone();
        }
        c.updated_at = now();
        let conn = self.conn.lock().unwrap();
        conn.execute(
            "UPDATE conversations SET title=?2,project_id=?3,endpoint_id=?4,model=?5,system_prompt=?6,effort=?7,thinking=?8,incognito=?9,mode=?10,workspace_path=?11,permission_mode=?12,updated_at=?13 WHERE id=?1",
            params![id, c.title, c.project_id, c.endpoint_id, c.model, c.system_prompt, c.effort, c.thinking as i64, c.incognito as i64, c.mode, c.workspace_path, c.permission_mode, c.updated_at],
        )?;
        Ok(c)
    }

    pub fn touch_conversation(&self, id: &str, title_if_default: Option<&str>) -> Result<()> {
        let conn = self.conn.lock().unwrap();
        let ts = now();
        if let Some(title) = title_if_default {
            conn.execute(
                "UPDATE conversations SET updated_at=?2, title=CASE WHEN title IN ('New chat','') THEN ?3 ELSE title END WHERE id=?1",
                params![id, ts, title],
            )?;
        } else {
            conn.execute("UPDATE conversations SET updated_at=?2 WHERE id=?1", params![id, ts])?;
        }
        Ok(())
    }

    /// Remove every message after the last user message (used for "regenerate").
    pub fn truncate_after_last_user(&self, conversation_id: &str) -> Result<()> {
        let conn = self.conn.lock().unwrap();
        conn.execute(
            "DELETE FROM messages WHERE conversation_id=?1 AND rowid > COALESCE((SELECT MAX(rowid) FROM messages WHERE conversation_id=?1 AND role='user'), 0)",
            params![conversation_id],
        )?;
        conn.execute("UPDATE conversations SET updated_at=?2 WHERE id=?1", params![conversation_id, now()])?;
        Ok(())
    }

    pub fn delete_conversation(&self, id: &str) -> Result<()> {
        let conn = self.conn.lock().unwrap();
        conn.execute("DELETE FROM messages WHERE conversation_id=?1", params![id])?;
        conn.execute("DELETE FROM conversations WHERE id=?1", params![id])?;
        Ok(())
    }

    // ---------- messages ----------
    fn message_from_row(r: &Row) -> rusqlite::Result<Message> {
        Ok(Message {
            id: r.get(0)?,
            conversation_id: r.get(1)?,
            role: r.get(2)?,
            blocks: parse_json(&r.get::<_, String>(3)?),
            endpoint_id: r.get(4)?,
            model: r.get(5)?,
            created_at: r.get(6)?,
        })
    }

    pub fn list_messages(&self, conversation_id: &str) -> Result<Vec<Message>> {
        let conn = self.conn.lock().unwrap();
        let mut stmt = conn.prepare(
            "SELECT id,conversation_id,role,blocks_json,endpoint_id,model,created_at FROM messages WHERE conversation_id=?1 ORDER BY created_at ASC, rowid ASC",
        )?;
        let rows = stmt.query_map(params![conversation_id], Self::message_from_row)?;
        Ok(rows.filter_map(|r| r.ok()).collect())
    }

    pub fn add_message(&self, conversation_id: &str, role: &str, blocks: &[Block], endpoint_id: Option<&str>, model: Option<&str>) -> Result<Message> {
        let m = Message {
            id: new_id("msg"),
            conversation_id: conversation_id.into(),
            role: role.into(),
            blocks: blocks.to_vec(),
            endpoint_id: endpoint_id.map(|s| s.to_string()),
            model: model.map(|s| s.to_string()),
            created_at: now(),
        };
        let conn = self.conn.lock().unwrap();
        conn.execute(
            "INSERT INTO messages (id,conversation_id,role,blocks_json,endpoint_id,model,created_at) VALUES (?1,?2,?3,?4,?5,?6,?7)",
            params![m.id, m.conversation_id, m.role, json(&m.blocks), m.endpoint_id, m.model, m.created_at],
        )?;
        Ok(m)
    }

    pub fn get_message(&self, id: &str) -> Result<Option<Message>> {
        let conn = self.conn.lock().unwrap();
        Ok(conn
            .query_row(
                "SELECT id,conversation_id,role,blocks_json,endpoint_id,model,created_at FROM messages WHERE id=?1",
                params![id],
                Self::message_from_row,
            )
            .optional()?)
    }

    pub fn conversation_detail(&self, id: &str) -> Result<Option<ConversationDetail>> {
        let Some(conversation) = self.get_conversation(id)? else {
            return Ok(None);
        };
        let messages = self.list_messages(id)?;
        Ok(Some(ConversationDetail { conversation, messages }))
    }

    /// Scan assistant messages for sizeable fenced code blocks and expose them as artifacts.
    pub fn list_artifacts(&self, limit: usize) -> Result<Vec<Artifact>> {
        let conn = self.conn.lock().unwrap();
        let mut stmt = conn.prepare(
            "SELECT m.id,m.conversation_id,c.title,m.blocks_json,m.created_at FROM messages m JOIN conversations c ON c.id=m.conversation_id WHERE m.role='assistant' AND c.incognito=0 ORDER BY m.created_at DESC LIMIT 400",
        )?;
        let rows = stmt.query_map([], |r| {
            Ok((
                r.get::<_, String>(0)?,
                r.get::<_, String>(1)?,
                r.get::<_, String>(2)?,
                r.get::<_, String>(3)?,
                r.get::<_, String>(4)?,
            ))
        })?;
        let mut out = Vec::new();
        for row in rows.flatten() {
            let (mid, cid, ctitle, blocks_json, created) = row;
            let blocks: Vec<Block> = parse_json(&blocks_json);
            for b in blocks {
                if let Block::Text { text, .. } = b {
                    for (i, (lang, code)) in extract_fenced_blocks(&text).into_iter().enumerate() {
                        let significant = code.lines().filter(|l| !l.trim().is_empty()).count();
                        if significant >= 5 && is_artifact_language(&lang) {
                            let title = artifact_title(&code, &lang);
                            out.push(Artifact {
                                id: format!("art_{}_{}", mid, i),
                                conversation_id: cid.clone(),
                                conversation_title: ctitle.clone(),
                                message_id: mid.clone(),
                                title,
                                language: lang,
                                code,
                                created_at: created.clone(),
                            });
                            if out.len() >= limit {
                                return Ok(out);
                            }
                        }
                    }
                }
            }
        }
        Ok(out)
    }

    // ---------- skills ----------
    fn skill_from_row(r: &Row) -> rusqlite::Result<Skill> {
        Ok(Skill {
            id: r.get(0)?,
            name: r.get(1)?,
            description: r.get(2)?,
            content: r.get(3)?,
            enabled: r.get::<_, i64>(4)? != 0,
            source: r.get(5)?,
            created_at: r.get(6)?,
            updated_at: r.get(7)?,
        })
    }

    pub fn list_skills(&self) -> Result<Vec<Skill>> {
        let conn = self.conn.lock().unwrap();
        let mut stmt = conn.prepare("SELECT id,name,description,content,enabled,source,created_at,updated_at FROM skills ORDER BY CASE source WHEN 'bundled' THEN 0 ELSE 1 END, name COLLATE NOCASE")?;
        let rows = stmt.query_map([], Self::skill_from_row)?;
        Ok(rows.filter_map(|r| r.ok()).collect())
    }

    pub fn get_skill(&self, id: &str) -> Result<Option<Skill>> {
        let conn = self.conn.lock().unwrap();
        Ok(conn
            .query_row("SELECT id,name,description,content,enabled,source,created_at,updated_at FROM skills WHERE id=?1", params![id], Self::skill_from_row)
            .optional()?)
    }

    pub fn create_skill(&self, input: &SkillInput) -> Result<Skill> {
        let ts = now();
        let s = Skill {
            id: new_id("skill"),
            name: input.name.trim().to_string(),
            description: input.description.trim().to_string(),
            content: input.content.clone(),
            enabled: input.enabled.unwrap_or(true),
            source: input.source.clone().unwrap_or_else(|| "user".into()),
            created_at: ts.clone(),
            updated_at: ts,
        };
        let conn = self.conn.lock().unwrap();
        conn.execute(
            "INSERT INTO skills (id,name,description,content,enabled,source,created_at,updated_at) VALUES (?1,?2,?3,?4,?5,?6,?7,?8)",
            params![s.id, s.name, s.description, s.content, s.enabled as i64, s.source, s.created_at, s.updated_at],
        )?;
        Ok(s)
    }

    pub fn update_skill(&self, id: &str, input: &SkillInput) -> Result<Skill> {
        let mut s = self.get_skill(id)?.ok_or_else(|| anyhow!("Skill not found"))?;
        s.name = input.name.trim().to_string();
        s.description = input.description.trim().to_string();
        s.content = input.content.clone();
        if let Some(en) = input.enabled {
            s.enabled = en;
        }
        s.updated_at = now();
        let conn = self.conn.lock().unwrap();
        conn.execute(
            "UPDATE skills SET name=?2,description=?3,content=?4,enabled=?5,updated_at=?6 WHERE id=?1",
            params![id, s.name, s.description, s.content, s.enabled as i64, s.updated_at],
        )?;
        Ok(s)
    }

    pub fn set_skill_enabled(&self, id: &str, enabled: bool) -> Result<()> {
        let conn = self.conn.lock().unwrap();
        conn.execute("UPDATE skills SET enabled=?2, updated_at=?3 WHERE id=?1", params![id, enabled as i64, now()])?;
        Ok(())
    }

    pub fn delete_skill(&self, id: &str) -> Result<()> {
        let conn = self.conn.lock().unwrap();
        conn.execute("DELETE FROM skills WHERE id=?1", params![id])?;
        Ok(())
    }

    // ---------- MCP ----------
    fn mcp_from_row(r: &Row) -> rusqlite::Result<McpServer> {
        Ok(McpServer {
            id: r.get(0)?,
            name: r.get(1)?,
            transport: r.get(2)?,
            command: r.get(3)?,
            args: parse_json(&r.get::<_, String>(4)?),
            env: parse_json(&r.get::<_, String>(5)?),
            url: r.get(6)?,
            headers: parse_json(&r.get::<_, String>(7)?),
            enabled: r.get::<_, i64>(8)? != 0,
            status: r.get(9)?,
            last_error: r.get(10)?,
            tools: parse_json(&r.get::<_, String>(11)?),
            resources: parse_json(&r.get::<_, String>(12)?),
            prompts: parse_json(&r.get::<_, String>(13)?),
            server_info: r.get::<_, Option<String>>(14)?.and_then(|s| serde_json::from_str(&s).ok()),
            protocol_version: r.get(15)?,
            created_at: r.get(16)?,
            updated_at: r.get(17)?,
        })
    }

    pub fn list_mcp(&self) -> Result<Vec<McpServer>> {
        let conn = self.conn.lock().unwrap();
        let mut stmt = conn.prepare("SELECT id,name,transport,command,args_json,env_json,url,headers_json,enabled,status,last_error,tools_json,resources_json,prompts_json,server_info_json,protocol_version,created_at,updated_at FROM mcp_servers ORDER BY created_at ASC")?;
        let rows = stmt.query_map([], Self::mcp_from_row)?;
        Ok(rows.filter_map(|r| r.ok()).collect())
    }

    pub fn get_mcp(&self, id: &str) -> Result<Option<McpServer>> {
        let conn = self.conn.lock().unwrap();
        Ok(conn
            .query_row(
                "SELECT id,name,transport,command,args_json,env_json,url,headers_json,enabled,status,last_error,tools_json,resources_json,prompts_json,server_info_json,protocol_version,created_at,updated_at FROM mcp_servers WHERE id=?1",
                params![id],
                Self::mcp_from_row,
            )
            .optional()?)
    }

    pub fn create_mcp(&self, input: &McpServerInput) -> Result<McpServer> {
        let ts = now();
        let s = McpServer {
            id: new_id("mcp"),
            name: input.name.trim().to_string(),
            transport: input.transport.clone().unwrap_or_else(|| "stdio".into()),
            command: input.command.clone().unwrap_or_default(),
            args: input.args.clone().unwrap_or_default(),
            env: input.env.clone().unwrap_or_default(),
            url: input.url.clone().unwrap_or_default(),
            headers: input.headers.clone().unwrap_or_default(),
            enabled: input.enabled.unwrap_or(true),
            status: "disconnected".into(),
            last_error: None,
            tools: vec![],
            resources: vec![],
            prompts: vec![],
            server_info: None,
            protocol_version: None,
            created_at: ts.clone(),
            updated_at: ts,
        };
        let conn = self.conn.lock().unwrap();
        conn.execute(
            "INSERT INTO mcp_servers (id,name,transport,command,args_json,env_json,url,headers_json,enabled,status,created_at,updated_at) VALUES (?1,?2,?3,?4,?5,?6,?7,?8,?9,?10,?11,?12)",
            params![s.id, s.name, s.transport, s.command, json(&s.args), json(&s.env), s.url, json(&s.headers), s.enabled as i64, s.status, s.created_at, s.updated_at],
        )?;
        Ok(s)
    }

    pub fn update_mcp(&self, id: &str, input: &McpServerInput) -> Result<McpServer> {
        let mut s = self.get_mcp(id)?.ok_or_else(|| anyhow!("MCP server not found"))?;
        s.name = input.name.trim().to_string();
        if let Some(t) = &input.transport {
            s.transport = t.clone();
        }
        if let Some(c) = &input.command {
            s.command = c.clone();
        }
        if let Some(a) = &input.args {
            s.args = a.clone();
        }
        if let Some(e) = &input.env {
            s.env = e.clone();
        }
        if let Some(u) = &input.url {
            s.url = u.clone();
        }
        if let Some(h) = &input.headers {
            s.headers = h.clone();
        }
        if let Some(en) = input.enabled {
            s.enabled = en;
        }
        s.updated_at = now();
        let conn = self.conn.lock().unwrap();
        conn.execute(
            "UPDATE mcp_servers SET name=?2,transport=?3,command=?4,args_json=?5,env_json=?6,url=?7,headers_json=?8,enabled=?9,updated_at=?10 WHERE id=?1",
            params![id, s.name, s.transport, s.command, json(&s.args), json(&s.env), s.url, json(&s.headers), s.enabled as i64, s.updated_at],
        )?;
        Ok(s)
    }

    pub fn set_mcp_runtime(
        &self,
        id: &str,
        status: &str,
        last_error: Option<&str>,
        tools: &[Value],
        resources: &[Value],
        prompts: &[Value],
        server_info: Option<&Value>,
        protocol_version: Option<&str>,
    ) -> Result<()> {
        let conn = self.conn.lock().unwrap();
        conn.execute(
            "UPDATE mcp_servers SET status=?2,last_error=?3,tools_json=?4,resources_json=?5,prompts_json=?6,server_info_json=?7,protocol_version=?8,updated_at=?9 WHERE id=?1",
            params![id, status, last_error, json(&tools.to_vec()), json(&resources.to_vec()), json(&prompts.to_vec()), server_info.map(|v| v.to_string()), protocol_version, now()],
        )?;
        Ok(())
    }

    pub fn delete_mcp(&self, id: &str) -> Result<()> {
        let conn = self.conn.lock().unwrap();
        conn.execute("DELETE FROM mcp_servers WHERE id=?1", params![id])?;
        Ok(())
    }

    // ---------- memories ----------
    pub fn list_memories(&self) -> Result<Vec<Memory>> {
        let conn = self.conn.lock().unwrap();
        let mut stmt = conn.prepare("SELECT id,content,created_at FROM memories ORDER BY created_at DESC")?;
        let rows = stmt.query_map([], |r| {
            Ok(Memory { id: r.get(0)?, content: r.get(1)?, created_at: r.get(2)? })
        })?;
        Ok(rows.filter_map(|r| r.ok()).collect())
    }

    pub fn add_memory(&self, content: &str) -> Result<Memory> {
        let m = Memory { id: new_id("mem"), content: content.trim().to_string(), created_at: now() };
        let conn = self.conn.lock().unwrap();
        conn.execute("INSERT INTO memories (id,content,created_at) VALUES (?1,?2,?3)", params![m.id, m.content, m.created_at])?;
        Ok(m)
    }

    pub fn delete_memory(&self, id: &str) -> Result<()> {
        let conn = self.conn.lock().unwrap();
        conn.execute("DELETE FROM memories WHERE id=?1", params![id])?;
        Ok(())
    }

    // ---------- project files ----------
    pub fn list_project_files(&self, project_id: &str) -> Result<Vec<ProjectFile>> {
        let conn = self.conn.lock().unwrap();
        let mut stmt = conn.prepare(
            "SELECT id, project_id, name, mime, content, size, created_at FROM project_files WHERE project_id = ?1 ORDER BY created_at ASC",
        )?;
        let rows = stmt.query_map(params![project_id], |r| {
            Ok(ProjectFile {
                id: r.get(0)?,
                project_id: r.get(1)?,
                name: r.get(2)?,
                mime: r.get(3)?,
                content: r.get(4)?,
                size: r.get::<_, i64>(5)? as usize,
                created_at: r.get(6)?,
            })
        })?;
        Ok(rows.filter_map(|r| r.ok()).collect())
    }

    pub fn add_project_file(&self, project_id: &str, name: &str, mime: &str, content: &str) -> Result<ProjectFile> {
        let f = ProjectFile {
            id: new_id("pfile"),
            project_id: project_id.to_string(),
            name: name.to_string(),
            mime: mime.to_string(),
            content: content.to_string(),
            size: content.len(),
            created_at: now(),
        };
        let conn = self.conn.lock().unwrap();
        conn.execute(
            "INSERT INTO project_files (id, project_id, name, mime, content, size, created_at) VALUES (?1,?2,?3,?4,?5,?6,?7)",
            params![f.id, f.project_id, f.name, f.mime, f.content, f.size as i64, f.created_at],
        )?;
        Ok(f)
    }

    pub fn delete_project_file(&self, project_id: &str, id: &str) -> Result<bool> {
        let conn = self.conn.lock().unwrap();
        let n = conn.execute("DELETE FROM project_files WHERE id = ?1 AND project_id = ?2", params![id, project_id])?;
        Ok(n > 0)
    }

    // ---------- saved artifacts ----------
    pub fn list_saved_artifacts(&self) -> Result<Vec<SavedArtifact>> {
        let conn = self.conn.lock().unwrap();
        let mut stmt = conn.prepare(
            "SELECT id, conversation_id, message_id, title, language, code, created_at, updated_at FROM saved_artifacts ORDER BY updated_at DESC",
        )?;
        let rows = stmt.query_map([], |r| {
            Ok(SavedArtifact {
                id: r.get(0)?,
                conversation_id: r.get(1)?,
                message_id: r.get(2)?,
                title: r.get(3)?,
                language: r.get(4)?,
                code: r.get(5)?,
                created_at: r.get(6)?,
                updated_at: r.get(7)?,
            })
        })?;
        Ok(rows.filter_map(|r| r.ok()).collect())
    }

    pub fn save_artifact(
        &self,
        conversation_id: Option<&str>,
        message_id: Option<&str>,
        title: &str,
        language: &str,
        code: &str,
    ) -> Result<SavedArtifact> {
        let ts = now();
        let a = SavedArtifact {
            id: new_id("art"),
            conversation_id: conversation_id.map(|s| s.to_string()),
            message_id: message_id.map(|s| s.to_string()),
            title: if title.trim().is_empty() { "Untitled artifact".into() } else { title.trim().to_string() },
            language: language.to_string(),
            code: code.to_string(),
            created_at: ts.clone(),
            updated_at: ts,
        };
        let conn = self.conn.lock().unwrap();
        conn.execute(
            "INSERT INTO saved_artifacts (id, conversation_id, message_id, title, language, code, created_at, updated_at) VALUES (?1,?2,?3,?4,?5,?6,?7,?8)",
            params![a.id, a.conversation_id, a.message_id, a.title, a.language, a.code, a.created_at, a.updated_at],
        )?;
        Ok(a)
    }

    pub fn delete_saved_artifact(&self, id: &str) -> Result<bool> {
        let conn = self.conn.lock().unwrap();
        Ok(conn.execute("DELETE FROM saved_artifacts WHERE id = ?1", params![id])? > 0)
    }

    // ---------- message editing / branching / feedback / sharing ----------
    pub fn update_message_blocks(&self, conversation_id: &str, message_id: &str, blocks: &[Block]) -> Result<Option<Message>> {
        {
            let conn = self.conn.lock().unwrap();
            conn.execute(
                "UPDATE messages SET blocks_json = ?3 WHERE id = ?1 AND conversation_id = ?2",
                params![message_id, conversation_id, json(&blocks)],
            )?;
        }
        self.get_message(message_id)
    }

    pub fn delete_message(&self, conversation_id: &str, message_id: &str) -> Result<bool> {
        let conn = self.conn.lock().unwrap();
        Ok(conn.execute("DELETE FROM messages WHERE id = ?1 AND conversation_id = ?2", params![message_id, conversation_id])? > 0)
    }

    pub fn truncate_after_message(&self, conversation_id: &str, message_id: &str) -> Result<()> {
        let conn = self.conn.lock().unwrap();
        let target_ts: Option<String> = conn
            .query_row(
                "SELECT created_at FROM messages WHERE id = ?1 AND conversation_id = ?2",
                params![message_id, conversation_id],
                |r| r.get(0),
            )
            .optional()?;
        if let Some(ts) = target_ts {
            conn.execute(
                "DELETE FROM messages WHERE conversation_id = ?1 AND (created_at > ?2 OR (created_at = ?2 AND id > ?3))",
                params![conversation_id, ts, message_id],
            )?;
        }
        Ok(())
    }

    pub fn branch_conversation(&self, source_id: &str, up_to_message: Option<&str>, new_title: Option<&str>) -> Result<ConversationDetail> {
        let source = self.get_conversation(source_id)?.ok_or_else(|| anyhow!("Conversation not found"))?;
        let messages = self.list_messages(source_id)?;
        let copy_messages: Vec<Message> = match up_to_message {
            Some(mid) => {
                let pos = messages.iter().position(|m| m.id == mid).ok_or_else(|| anyhow!("Message not found"))?;
                messages[..=pos].to_vec()
            }
            None => messages,
        };
        let ts = now();
        let new_conv_id = new_id("conv");
        let title = new_title
            .filter(|t| !t.trim().is_empty())
            .map(|t| t.to_string())
            .unwrap_or_else(|| format!("{} (branch)", source.title));
        {
            let conn = self.conn.lock().unwrap();
            conn.execute(
                "INSERT INTO conversations (id,title,project_id,endpoint_id,model,system_prompt,effort,thinking,incognito,mode,workspace_path,permission_mode,created_at,updated_at) VALUES (?1,?2,?3,?4,?5,?6,?7,?8,0,?9,?10,?11,?12,?13)",
                params![
                    new_conv_id,
                    title,
                    source.project_id,
                    source.endpoint_id,
                    source.model,
                    source.system_prompt,
                    source.effort,
                    source.thinking as i64,
                    source.mode,
                    source.workspace_path,
                    source.permission_mode,
                    ts,
                    ts
                ],
            )?;
            for m in &copy_messages {
                conn.execute(
                    "INSERT INTO messages (id,conversation_id,role,blocks_json,endpoint_id,model,created_at) VALUES (?1,?2,?3,?4,?5,?6,?7)",
                    params![
                        new_id("msg"),
                        new_conv_id,
                        m.role,
                        json(&m.blocks),
                        m.endpoint_id,
                        m.model,
                        m.created_at
                    ],
                )?;
            }
        }
        self.conversation_detail(&new_conv_id)?.ok_or_else(|| anyhow!("Failed to load branch"))
    }

    pub fn set_feedback(&self, message_id: &str, conversation_id: &str, rating: &str, comment: &str) -> Result<()> {
        let conn = self.conn.lock().unwrap();
        conn.execute(
            "INSERT INTO message_feedback (message_id, conversation_id, rating, comment, updated_at) VALUES (?1,?2,?3,?4,?5) ON CONFLICT(message_id) DO UPDATE SET rating=excluded.rating, comment=excluded.comment, updated_at=excluded.updated_at",
            params![message_id, conversation_id, rating, comment, now()],
        )?;
        Ok(())
    }

    pub fn create_share(&self, conversation_id: &str) -> Result<String> {
        let token = uuid::Uuid::new_v4().simple().to_string();
        let conn = self.conn.lock().unwrap();
        conn.execute(
            "INSERT INTO shared_conversations (token, conversation_id, created_at) VALUES (?1,?2,?3)",
            params![token, conversation_id, now()],
        )?;
        Ok(token)
    }

    pub fn resolve_share(&self, token: &str) -> Result<Option<ConversationDetail>> {
        let conv_id: Option<String> = {
            let conn = self.conn.lock().unwrap();
            conn.query_row(
                "SELECT conversation_id FROM shared_conversations WHERE token = ?1",
                params![token],
                |r| r.get(0),
            )
            .optional()?
        };
        match conv_id {
            Some(id) => self.conversation_detail(&id),
            None => Ok(None),
        }
    }
}

pub fn normalize_provider(p: &str) -> String {
    match p.trim().to_lowercase().as_str() {
        "openai" | "openai-compatible" | "openai_compatible" | "openai-chat" | "ollama" | "lmstudio" | "lm-studio"
        | "vllm" | "openrouter" | "local" | "local-openai" | "generic" => "openai".into(),
        "anthropic" | "claude" | "anthropic-messages" => "anthropic".into(),
        other => other.to_string(),
    }
}

pub fn extract_fenced_blocks(text: &str) -> Vec<(String, String)> {
    let mut out = Vec::new();
    let mut lines = text.lines();
    while let Some(line) = lines.next() {
        let trimmed = line.trim_start();
        if let Some(rest) = trimmed.strip_prefix("```") {
            let lang = rest.trim().split_whitespace().next().unwrap_or("").to_lowercase();
            let mut code = String::new();
            for l in lines.by_ref() {
                if l.trim_start().starts_with("```") {
                    break;
                }
                code.push_str(l);
                code.push('\n');
            }
            out.push((lang, code.trim_end().to_string()));
        }
    }
    out
}

fn is_artifact_language(lang: &str) -> bool {
    matches!(
        lang,
        "html" | "svg" | "react" | "jsx" | "tsx" | "javascript" | "js" | "typescript" | "ts" | "python" | "py" | "css" | "dart" | "rust" | "go" | "java" | "sql" | "json" | "mermaid" | "markdown" | "bash" | "sh"
    )
}

fn artifact_title(code: &str, lang: &str) -> String {
    for line in code.lines().take(12) {
        let l = line.trim();
        if let Some(rest) = l.strip_prefix("//").or_else(|| l.strip_prefix("#")).or_else(|| l.strip_prefix("<!--")) {
            let t = rest.trim_end_matches("-->").trim();
            if t.len() > 3 && t.len() < 70 {
                return t.to_string();
            }
        }
        if l.to_lowercase().starts_with("<title>") {
            if let Some(end) = l.find("</title>") {
                return l[7..end].trim().to_string();
            }
        }
    }
    let name = if lang.is_empty() { "Code" } else { lang };
    format!("{} artifact", name)
}
