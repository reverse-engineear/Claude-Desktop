// Feature expansion module: plugins/extensions, styles, local account/usage,
// export/import, configuration templates, diagnostics, maintenance, updates,
// voice, remote control, enterprise policy and notifications.
use crate::db::Db;
use crate::models::{new_id, now, APP_VERSION, DEFAULT_PORT};
use crate::state::AppState;
use axum::extract::{Path as AxPath, State};
use axum::http::StatusCode;
use axum::response::{IntoResponse, Response};
use axum::routing::{delete, get, post, put};
use axum::{Json, Router};
use base64::Engine as _;
use rusqlite::types::{Value as SqlValue, ValueRef};
use rusqlite::{params, Connection, OptionalExtension, Row};
use serde_json::{json, Map, Value};
use std::collections::HashSet;
use std::io::{Read, Write};
use std::path::{Path as FsPath, PathBuf};
use std::sync::{Mutex, OnceLock};
use std::time::Duration;

static INITIALIZED_DBS: OnceLock<Mutex<HashSet<PathBuf>>> = OnceLock::new();

pub fn routes() -> Router<AppState> {
    Router::new()
        .route("/plugins", get(list_plugins).post(create_plugin))
        .route("/plugins/directory", get(plugin_directory))
        .route("/plugins/install", post(install_plugin))
        .route("/plugins/{id}", put(update_plugin).delete(delete_plugin))
        .route("/plugins/{id}/toggle", post(toggle_plugin))
        .route("/plugin-marketplaces", get(list_marketplaces).post(add_marketplace))
        .route("/plugin-marketplaces/{id}", delete(delete_marketplace))
        .route("/plugin-marketplaces/{id}/refresh", post(refresh_marketplace))
        .route("/styles", get(list_styles).post(create_style))
        .route("/styles/{id}", put(update_style).delete(delete_style))
        .route("/styles/{id}/toggle", post(toggle_style))
        .route("/account", get(get_account).patch(patch_account))
        .route("/account/sign-in", post(sign_in_account))
        .route("/account/sign-out", post(sign_out_account))
        .route("/usage", get(get_usage))
        .route("/export", get(export_data))
        .route("/import", post(import_data_route))
        .route("/import/from-computer", post(import_from_computer))
        .route("/import/claude-code", post(import_claude_code))
        .route("/templates/export", post(export_template))
        .route("/diagnostics", get(diagnostics))
        .route("/maintenance/clear-cache", post(clear_cache))
        .route("/maintenance/reset", post(reset_app_data))
        .route("/updates/check", get(check_updates))
        .route("/voice/speak", post(voice_speak))
        .route("/voice/listen", post(voice_listen))
        .route("/remote/status", get(remote_status))
        .route("/remote/pair", post(remote_pair))
        .route("/enterprise/policy", get(enterprise_policy))
        .route("/notifications", get(list_notifications).post(create_notification).delete(clear_notifications))
        .route("/notifications/read-all", post(read_all_notifications))
        .route("/notifications/{id}/read", post(read_notification))
        .route("/notifications/{id}", delete(delete_notification))
}

struct ApiError {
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

fn expand_tilde(raw: &str) -> PathBuf {
    let p = raw.trim();
    if p == "~" {
        return dirs::home_dir().unwrap_or_else(|| PathBuf::from(p));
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

fn slugify(s: &str) -> String {
    let mut out = String::new();
    let mut last_dash = false;
    for c in s.chars() {
        if c.is_ascii_alphanumeric() {
            out.push(c.to_ascii_lowercase());
            last_dash = false;
        } else if !last_dash && !out.is_empty() {
            out.push('-');
            last_dash = true;
        }
    }
    let trimmed = out.trim_matches('-').to_string();
    if trimmed.is_empty() { "item".into() } else { trimmed }
}

pub fn ensure_schema(db: &Db) -> anyhow::Result<()> {
    let key = db.data_dir.clone();
    {
        let set = INITIALIZED_DBS.get_or_init(|| Mutex::new(HashSet::new()));
        if set.lock().unwrap().contains(&key) {
            return Ok(());
        }
    }
    let ts = now();
    db.with_conn(|conn| {
        conn.execute_batch(
            r#"
            CREATE TABLE IF NOT EXISTS plugin_marketplaces (
                id TEXT PRIMARY KEY,
                name TEXT NOT NULL,
                url TEXT NOT NULL DEFAULT '',
                builtin INTEGER NOT NULL DEFAULT 0,
                description TEXT NOT NULL DEFAULT '',
                last_refreshed TEXT,
                last_error TEXT,
                created_at TEXT NOT NULL,
                updated_at TEXT NOT NULL
            );
            CREATE TABLE IF NOT EXISTS plugins (
                id TEXT PRIMARY KEY,
                name TEXT NOT NULL,
                description TEXT NOT NULL DEFAULT '',
                version TEXT NOT NULL DEFAULT '1.0.0',
                author TEXT NOT NULL DEFAULT '',
                category TEXT NOT NULL DEFAULT 'connector',
                source TEXT NOT NULL DEFAULT 'bundled',
                marketplace TEXT NOT NULL DEFAULT '',
                installed INTEGER NOT NULL DEFAULT 0,
                enabled INTEGER NOT NULL DEFAULT 1,
                permissions_json TEXT NOT NULL DEFAULT '[]',
                icon TEXT NOT NULL DEFAULT 'extension',
                config_json TEXT NOT NULL DEFAULT '{}',
                created_at TEXT NOT NULL,
                updated_at TEXT NOT NULL
            );
            CREATE TABLE IF NOT EXISTS styles (
                id TEXT PRIMARY KEY,
                name TEXT NOT NULL,
                description TEXT NOT NULL DEFAULT '',
                instructions TEXT NOT NULL DEFAULT '',
                enabled INTEGER NOT NULL DEFAULT 1,
                builtin INTEGER NOT NULL DEFAULT 0,
                created_at TEXT NOT NULL,
                updated_at TEXT NOT NULL
            );
            CREATE TABLE IF NOT EXISTS account (
                id INTEGER PRIMARY KEY CHECK (id = 1),
                json TEXT NOT NULL
            );
            CREATE TABLE IF NOT EXISTS usage_events (
                id TEXT PRIMARY KEY,
                conversation_id TEXT NOT NULL DEFAULT '',
                model TEXT NOT NULL DEFAULT '',
                input_tokens INTEGER NOT NULL DEFAULT 0,
                output_tokens INTEGER NOT NULL DEFAULT 0,
                kind TEXT NOT NULL DEFAULT 'chat',
                created_at TEXT NOT NULL
            );
            CREATE TABLE IF NOT EXISTS remote_state (
                id INTEGER PRIMARY KEY CHECK (id = 1),
                json TEXT NOT NULL
            );
            CREATE TABLE IF NOT EXISTS notifications (
                id TEXT PRIMARY KEY,
                title TEXT NOT NULL,
                body TEXT NOT NULL DEFAULT '',
                kind TEXT NOT NULL DEFAULT 'info',
                read INTEGER NOT NULL DEFAULT 0,
                created_at TEXT NOT NULL
            );
            CREATE TABLE IF NOT EXISTS scheduled_tasks (
                id TEXT PRIMARY KEY,
                name TEXT NOT NULL,
                prompt TEXT NOT NULL,
                schedule TEXT NOT NULL,
                enabled INTEGER NOT NULL DEFAULT 1,
                project_id TEXT,
                endpoint_id TEXT,
                model TEXT,
                mode TEXT NOT NULL DEFAULT 'chat',
                workspace_path TEXT NOT NULL DEFAULT '',
                permission_mode TEXT NOT NULL DEFAULT 'ask',
                next_run_at TEXT,
                last_run_at TEXT,
                last_status TEXT,
                last_error TEXT,
                run_count INTEGER NOT NULL DEFAULT 0,
                created_at TEXT NOT NULL,
                updated_at TEXT NOT NULL
            );
            CREATE TABLE IF NOT EXISTS scheduled_runs (
                id TEXT PRIMARY KEY,
                task_id TEXT NOT NULL,
                status TEXT NOT NULL,
                started_at TEXT NOT NULL,
                finished_at TEXT,
                conversation_id TEXT,
                output TEXT,
                error TEXT,
                duration_ms INTEGER
            );
            "#,
        )?;

        // Seed bundled plugin catalog.
        let bundled: &[(&str, &str, &str, &str, &str, &str, &str, &str, &str, &str, &str)] = &[
            ("github", "GitHub Connector", "Connect repositories, issues, pull requests and code search through the GitHub MCP server.", "1.0.0", "Anthropic", "connector", "bundled", "", r#"["network:github.com","repo:read"]"#, "code", "{}"),
            ("office365", "Microsoft 365 Connector", "Work with Outlook mail, calendar, Teams and SharePoint through the Microsoft 365 MCP server.", "1.0.0", "Anthropic", "connector", "bundled", "", r#"["network:microsoft.com","m365:read"]"#, "mail", "{}"),
            ("browser", "Browser Use", "Let Claude open tabs, read pages, click, type and inspect the web in the built-in browser.", "1.0.0", "Anthropic", "tool", "bundled", "", r#"["browser:control","network"]"#, "language", "{}"),
            ("computer-use", "Computer Use", "Control desktop apps, screenshots, mouse, keyboard and simulators with explicit per-session access.", "1.0.0", "Anthropic", "tool", "bundled", "", r#"["desktop:control","screen:capture"]"#, "computer", "{}"),
            ("design-systems", "Design Systems", "Draft brand books, design tokens, components and asset folders from your brand material.", "1.0.0", "Anthropic", "skill", "bundled", "", r#"["files:write"]"#, "palette", "{}"),
            ("data-analysis", "Data Analysis", "Analyze spreadsheets and CSVs, build charts and produce clean reports and dashboards.", "1.0.0", "Anthropic", "skill", "bundled", "", r#"["files:read","python"]"#, "bar_chart", "{}"),
            ("claude-in-chrome", "Claude in Chrome", "Connect Claude Desktop to the Claude browser extension for tab sharing and browsing tasks.", "1.0.0", "Anthropic", "extension", "bundled", "", r#"["browser:extension","native:messaging"]"#, "chrome_reader_mode", "{}"),
            ("code-tools", "Claude Code Tools", "Run Claude Code-style sessions with file editing, diffs, git worktrees and terminal access.", "1.0.0", "Anthropic", "tool", "bundled", "", r#"["files:write","shell:execute"]"#, "terminal", "{}"),
            ("mermaid-diagrams", "Mermaid Diagrams", "Render Mermaid flowcharts, sequence diagrams and architecture charts in artifacts.", "1.0.0", "Community", "tool", "marketplace", "anthropic", r#"["artifacts:render"]"#, "schema", "{}"),
            ("prompt-library", "Prompt Library", "Reusable prompt templates and slash commands shared across projects.", "1.0.0", "Community", "skill", "marketplace", "anthropic", r#"["skills:read"]"#, "library_books", "{}"),
            ("theme-studio", "Theme Studio", "Custom color themes and typography for artifacts and previews.", "1.0.0", "Community", "theme", "marketplace", "anthropic", r#"["artifacts:style"]"#, "color_lens", "{}"),
        ];
        conn.execute(
            "INSERT OR IGNORE INTO plugin_marketplaces (id,name,url,builtin,description,created_at,updated_at) VALUES (?1,?2,?3,1,?4,?5,?6)",
            params!["anthropic", "Anthropic official", "https://claude.ai/plugins", "Official Claude plugin directory", ts, ts],
        )?;
        for p in bundled {
            conn.execute(
                "INSERT OR IGNORE INTO plugins (id,name,description,version,author,category,source,marketplace,installed,enabled,permissions_json,icon,config_json,created_at,updated_at) VALUES (?1,?2,?3,?4,?5,?6,?7,?8,0,1,?9,?10,?11,?12,?13)",
                params![p.0, p.1, p.2, p.3, p.4, p.5, p.6, p.7, p.8, p.9, p.10, ts, ts],
            )?;
        }

        // Seed built-in response styles.
        let styles: &[(&str, &str, &str, &str)] = &[
            ("normal", "Normal", "Balanced, direct responses.", ""),
            ("concise", "Concise", "Short, high-signal answers without filler.", "Be concise. Prefer short paragraphs and bullet points. Omit filler, restatements and unnecessary caveats while keeping essential details."),
            ("explanatory", "Explanatory", "Step-by-step explanations with examples.", "Explain concepts clearly and progressively. Define key terms, show concrete examples, and include step-by-step reasoning where helpful."),
            ("formal", "Formal", "Polished, professional tone.", "Write in a polished, formal and professional tone. Use precise language and complete sentences, and avoid slang or contractions."),
        ];
        for s in styles {
            conn.execute(
                "INSERT OR IGNORE INTO styles (id,name,description,instructions,enabled,builtin,created_at,updated_at) VALUES (?1,?2,?3,?4,1,1,?5,?6)",
                params![s.0, s.1, s.2, s.3, ts, ts],
            )?;
        }

        // Seed local account profile.
        let acc = conn.query_row("SELECT json FROM account WHERE id = 1", [], |r| r.get::<_, String>(0)).optional()?;
        if acc.is_none() {
            let default_acc = json!({
                "signed_in": true,
                "name": "Local User",
                "email": "local@claude.local",
                "plan": "Free",
                "organization": "Personal",
                "role": "owner",
                "created_at": ts,
            });
            conn.execute("INSERT INTO account (id, json) VALUES (1, ?1)", params![default_acc.to_string()])?;
        }
        let remote = conn.query_row("SELECT json FROM remote_state WHERE id = 1", [], |r| r.get::<_, String>(0)).optional()?;
        if remote.is_none() {
            let code = gen_pairing_code();
            let state = json!({"pairing_code": code, "created_at": ts});
            conn.execute("INSERT INTO remote_state (id, json) VALUES (1, ?1)", params![state.to_string()])?;
        }
        Ok(())
    })?;
    INITIALIZED_DBS
        .get_or_init(|| Mutex::new(HashSet::new()))
        .lock()
        .unwrap()
        .insert(key);
    Ok(())
}

fn gen_pairing_code() -> String {
    let raw = uuid::Uuid::new_v4().simple().to_string().to_uppercase();
    let chars: Vec<char> = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789".chars().collect();
    let mut out = String::new();
    for b in raw.as_bytes().iter().take(8) {
        out.push(chars[(*b as usize) % chars.len()]);
        if out.len() == 4 {
            out.push('-');
        }
    }
    out
}

fn plugin_from_row(r: &Row) -> rusqlite::Result<Value> {
    let perms_raw: String = r.get(10)?;
    let config_raw: String = r.get(12)?;
    let perms: Value = serde_json::from_str(&perms_raw).unwrap_or_else(|_| json!([]));
    let config: Value = serde_json::from_str(&config_raw).unwrap_or_else(|_| json!({}));
    Ok(json!({
        "id": r.get::<_, String>(0)?,
        "name": r.get::<_, String>(1)?,
        "description": r.get::<_, String>(2)?,
        "version": r.get::<_, String>(3)?,
        "author": r.get::<_, String>(4)?,
        "category": r.get::<_, String>(5)?,
        "source": r.get::<_, String>(6)?,
        "marketplace": r.get::<_, String>(7)?,
        "installed": r.get::<_, i64>(8)? != 0,
        "enabled": r.get::<_, i64>(9)? != 0,
        "permissions": perms,
        "icon": r.get::<_, String>(11)?,
        "config": config,
        "created_at": r.get::<_, String>(13)?,
        "updated_at": r.get::<_, String>(14)?,
    }))
}

const PLUGIN_COLS: &str = "id,name,description,version,author,category,source,marketplace,installed,enabled,permissions_json,icon,config_json,created_at,updated_at";

fn get_plugin_json(conn: &Connection, id: &str) -> anyhow::Result<Option<Value>> {
    let sql = format!("SELECT {PLUGIN_COLS} FROM plugins WHERE id = ?1");
    Ok(conn.query_row(&sql, params![id], plugin_from_row).optional()?)
}

fn str_array(v: Option<&Value>) -> Vec<String> {
    v.and_then(|v| v.as_array())
        .map(|a| a.iter().filter_map(|x| x.as_str().map(|s| s.to_string())).collect())
        .unwrap_or_default()
}

async fn list_plugins(State(state): State<AppState>) -> ApiResult<Json<Value>> {
    ensure_schema(&state.db)?;
    let items = state.db.with_conn(|conn| {
        let sql = format!("SELECT {PLUGIN_COLS} FROM plugins WHERE installed = 1 ORDER BY updated_at DESC, name ASC");
        let mut stmt = conn.prepare(&sql)?;
        let rows = stmt.query_map([], plugin_from_row)?;
        Ok(rows.filter_map(|r| r.ok()).collect::<Vec<_>>())
    })?;
    Ok(Json(Value::Array(items)))
}

fn marketplace_from_row(conn: &Connection, r: &Row) -> rusqlite::Result<Value> {
    let id: String = r.get(0)?;
    let name: String = r.get(1)?;
    let mut plugins_stmt = conn.prepare(&format!("SELECT {PLUGIN_COLS} FROM plugins WHERE marketplace = ?1 OR marketplace = ?2 ORDER BY name ASC"))?;
    let plugins: Vec<Value> = plugins_stmt
        .query_map(params![name, id], plugin_from_row)?
        .filter_map(|x| x.ok())
        .collect();
    Ok(json!({
        "id": id,
        "name": name,
        "url": r.get::<_, String>(2)?,
        "builtin": r.get::<_, i64>(3)? != 0,
        "description": r.get::<_, String>(4)?,
        "last_refreshed": r.get::<_, Option<String>>(5)?,
        "last_error": r.get::<_, Option<String>>(6)?,
        "created_at": r.get::<_, String>(7)?,
        "updated_at": r.get::<_, String>(8)?,
        "plugins": plugins,
    }))
}

fn list_marketplace_values(conn: &Connection) -> anyhow::Result<Vec<Value>> {
    let mut stmt = conn.prepare("SELECT id,name,url,builtin,description,last_refreshed,last_error,created_at,updated_at FROM plugin_marketplaces ORDER BY builtin DESC, name ASC")?;
    let rows = stmt.query_map([], |r| marketplace_from_row(conn, r))?;
    Ok(rows.filter_map(|r| r.ok()).collect())
}

async fn get_installed_or_404(state: &AppState, id: &str) -> ApiResult<Value> {
    ensure_schema(&state.db)?;
    state
        .db
        .with_conn(|conn| get_plugin_json(conn, id))?
        .ok_or_else(|| ApiError::not_found("Plugin not found"))
}

async fn plugin_directory(State(state): State<AppState>) -> ApiResult<Json<Value>> {
    ensure_schema(&state.db)?;
    let (entries, markets) = state.db.with_conn(|conn| {
        let sql = format!("SELECT {PLUGIN_COLS} FROM plugins WHERE source IN ('bundled','marketplace') ORDER BY name ASC");
        let mut stmt = conn.prepare(&sql)?;
        let entries: Vec<Value> = stmt.query_map([], plugin_from_row)?.filter_map(|r| r.ok()).collect();
        let markets = list_marketplace_values(conn)?;
        Ok((entries, markets))
    })?;
    Ok(Json(json!({
        "bundled": entries,
        "plugins": entries,
        "marketplace": entries,
        "marketplaces": markets,
    })))
}

async fn create_plugin(State(state): State<AppState>, Json(body): Json<Value>) -> ApiResult<Json<Value>> {
    ensure_schema(&state.db)?;
    let name = body.get("name").and_then(|v| v.as_str()).unwrap_or("").trim().to_string();
    if name.is_empty() {
        return Err(ApiError::bad("Plugin name is required"));
    }
    let id = body.get("id").and_then(|v| v.as_str()).filter(|s| !s.trim().is_empty()).map(|s| s.trim().to_string()).unwrap_or_else(|| new_id("plug"));
    let ts = now();
    let perms = str_array(body.get("permissions"));
    let config = body.get("config").cloned().unwrap_or_else(|| json!({}));
    let enabled = body.get("enabled").and_then(|v| v.as_bool()).unwrap_or(true);
    let icon = body.get("icon").and_then(|v| v.as_str()).unwrap_or("extension");
    mark_schema(&state.db)?;
    state.db.with_conn(|conn| {
        conn.execute(
            "INSERT INTO plugins (id,name,description,version,author,category,source,marketplace,installed,enabled,permissions_json,icon,config_json,created_at,updated_at) VALUES (?1,?2,?3,?4,?5,?6,'user','',1,?7,?8,?9,?10,?11,?12)",
            params![
                id,
                name,
                body.get("description").and_then(|v| v.as_str()).unwrap_or(""),
                body.get("version").and_then(|v| v.as_str()).unwrap_or("1.0.0"),
                body.get("author").and_then(|v| v.as_str()).unwrap_or(""),
                body.get("category").and_then(|v| v.as_str()).unwrap_or("connector"),
                enabled as i64,
                serde_json::to_string(&perms).unwrap_or_else(|_| "[]".into()),
                icon,
                config.to_string(),
                ts,
                ts
            ],
        )?;
        get_plugin_json(conn, &id)
    })?
    .map(Json)
    .ok_or_else(|| ApiError::internal("Plugin was not saved"))
}

fn mark_schema(db: &Db) -> anyhow::Result<()> {
    ensure_schema(db)
}

fn read_manifest_from_dir(dir: &FsPath) -> anyhow::Result<Option<Value>> {
    for name in ["plugin.json", "manifest.json", "claude-plugin.json"] {
        let p = dir.join(name);
        if p.is_file() {
            let raw = std::fs::read_to_string(&p)?;
            let v: Value = serde_json::from_str(&raw)?;
            return Ok(Some(v));
        }
    }
    Ok(None)
}

fn manifest_from_path(path: &FsPath) -> anyhow::Result<Option<Value>> {
    if path.is_dir() {
        if let Some(m) = read_manifest_from_dir(path)? {
            return Ok(Some(m));
        }
        // Fall back to SKILL.md or README description.
        let skill = path.join("SKILL.md");
        if skill.is_file() {
            let content = std::fs::read_to_string(&skill).unwrap_or_default();
            let desc: String = content.lines().skip_while(|l| l.trim().is_empty() || l.starts_with('#')).take(3).collect::<Vec<_>>().join(" ");
            return Ok(Some(json!({
                "name": path.file_name().map(|n| n.to_string_lossy().to_string()).unwrap_or_else(|| "Local skill".into()),
                "description": desc.chars().take(240).collect::<String>(),
                "category": "skill",
                "version": "1.0.0",
            })));
        }
        return Ok(None);
    }
    if path.is_file() {
        let ext = path.extension().and_then(|e| e.to_str()).unwrap_or("").to_lowercase();
        if ext == "json" {
            let raw = std::fs::read_to_string(path)?;
            return Ok(Some(serde_json::from_str(&raw)?));
        }
        if ext == "zip" || ext == "dxt" || ext == "skill" {
            let bytes = std::fs::read(path)?;
            let reader = std::io::Cursor::new(bytes);
            let mut archive = zip::ZipArchive::new(reader).map_err(|e| anyhow::anyhow!("Invalid plugin archive: {e}"))?;
            for i in 0..archive.len() {
                let mut file = archive.by_index(i)?;
                let name = file.name().to_string();
                if name.ends_with("plugin.json") || name.ends_with("manifest.json") || name == "plugin.json" || name == "manifest.json" {
                    let mut buf = String::new();
                    file.by_ref().take(1024 * 1024).read_to_string(&mut buf)?;
                    if let Ok(v) = serde_json::from_str::<Value>(&buf) {
                        return Ok(Some(v));
                    }
                }
            }
            return Ok(Some(json!({
                "name": path.file_stem().map(|s| s.to_string_lossy().to_string()).unwrap_or_else(|| "Local plugin".into()),
                "description": "Installed from archive",
                "version": "1.0.0",
            })));
        }
        // Plain manifest-like file: treat stem as name.
        return Ok(Some(json!({
            "name": path.file_stem().map(|s| s.to_string_lossy().to_string()).unwrap_or_else(|| "Local plugin".into()),
            "description": "",
            "version": "1.0.0",
        })));
    }
    anyhow::bail!("Local plugin path not found")
}

fn upsert_manifest_plugin(conn: &Connection, manifest: &Value, source: &str, marketplace: &str, ts: &str) -> anyhow::Result<Value> {
    let name = manifest.get("name").and_then(|v| v.as_str()).unwrap_or("").trim().to_string();
    if name.is_empty() {
        anyhow::bail!("Plugin manifest needs a name");
    }
    let id = manifest
        .get("id")
        .and_then(|v| v.as_str())
        .filter(|s| !s.trim().is_empty())
        .map(|s| s.to_string())
        .unwrap_or_else(|| slugify(&name));
    let perms = str_array(manifest.get("permissions"));
    let config = manifest.get("config").cloned().unwrap_or_else(|| json!({}));
    let icon = manifest.get("icon").and_then(|v| v.as_str()).unwrap_or("extension");
    conn.execute(
        "INSERT INTO plugins (id,name,description,version,author,category,source,marketplace,installed,enabled,permissions_json,icon,config_json,created_at,updated_at) VALUES (?1,?2,?3,?4,?5,?6,?7,?8,1,1,?9,?10,?11,?12,?13) ON CONFLICT(id) DO UPDATE SET name=excluded.name, description=excluded.description, version=excluded.version, author=excluded.author, category=excluded.category, source=CASE WHEN plugins.installed=1 THEN plugins.source ELSE excluded.source END, marketplace=CASE WHEN excluded.marketplace<>'' THEN excluded.marketplace ELSE plugins.marketplace END, installed=1, enabled=1, permissions_json=excluded.permissions_json, icon=excluded.icon, config_json=CASE WHEN excluded.config_json<>'{}' THEN excluded.config_json ELSE plugins.config_json END, updated_at=excluded.updated_at",
        params![
            id,
            name,
            manifest.get("description").and_then(|v| v.as_str()).unwrap_or(""),
            manifest.get("version").and_then(|v| v.as_str()).unwrap_or("1.0.0"),
            manifest.get("author").and_then(|v| v.as_str()).unwrap_or(""),
            manifest.get("category").and_then(|v| v.as_str()).unwrap_or("connector"),
            source,
            marketplace,
            serde_json::to_string(&perms).unwrap_or_else(|_| "[]".into()),
            icon,
            config.to_string(),
            ts,
            ts
        ],
    )?;
    get_plugin_json(conn, &id)?.ok_or_else(|| anyhow::anyhow!("Plugin was not saved"))
}

async fn install_plugin(State(state): State<AppState>, Json(body): Json<Value>) -> ApiResult<Json<Value>> {
    ensure_schema(&state.db)?;
    let ts = now();
    let id = body.get("id").and_then(|v| v.as_str()).map(|s| s.trim().to_string()).filter(|s| !s.is_empty());
    let path = body.get("path").and_then(|v| v.as_str()).map(|s| s.trim().to_string()).filter(|s| !s.is_empty());
    let manifest_inline = body.get("manifest").cloned().filter(|v| v.is_object());
    let config_patch = body.get("config").cloned().filter(|v| v.is_object());

    if let Some(id) = id {
        let plugin = state.db.with_conn(|conn| {
            let existing = get_plugin_json(conn, &id)?;
            if let Some(mut plugin) = existing {
                let ts = now();
                let config = if let Some(cfg) = &config_patch {
                    let mut merged = plugin.get("config").cloned().unwrap_or_else(|| json!({}));
                    if let (Some(dst), Some(src)) = (merged.as_object_mut(), cfg.as_object()) {
                        for (k, v) in src {
                            dst.insert(k.clone(), v.clone());
                        }
                    }
                    merged
                } else {
                    plugin.get("config").cloned().unwrap_or_else(|| json!({}))
                };
                conn.execute(
                    "UPDATE plugins SET installed = 1, enabled = 1, config_json = ?2, updated_at = ?3 WHERE id = ?1",
                    params![id, config.to_string(), ts],
                )?;
                plugin["installed"] = json!(true);
                plugin["enabled"] = json!(true);
                plugin["config"] = config;
                plugin["updated_at"] = json!(ts);
                return Ok(Some(plugin));
            }
            Ok(None)
        })?;
        if let Some(p) = plugin {
            return Ok(Json(p));
        }
        return Err(ApiError::not_found(format!("Plugin '{id}' was not found")));
    }

    if let Some(manifest) = manifest_inline {
        let saved = state.db.with_conn(|conn| upsert_manifest_plugin(conn, &manifest, "local", "", &ts))?;
        return Ok(Json(saved));
    }
    if let Some(path_raw) = path {
        let path = expand_tilde(&path_raw);
        if !path.exists() {
            return Err(ApiError::bad(format!("Local plugin path not found: {}", path.display())));
        }
        let mut manifest = manifest_from_path(&path)
            .map_err(|e| ApiError::bad(format!("Cannot install plugin: {e:#}")))?
            .ok_or_else(|| ApiError::bad("No plugin.json or manifest.json found in that folder/archive"))?;
        if let Some(obj) = manifest.as_object_mut() {
            if obj.get("name").and_then(|n| n.as_str()).map(|s| s.trim().is_empty()).unwrap_or(true) {
                let fallback = path.file_stem().map(|s| s.to_string_lossy().to_string()).unwrap_or_else(|| "Local plugin".into());
                obj.insert("name".into(), json!(fallback));
            }
        }
        let saved = state.db.with_conn(|conn| upsert_manifest_plugin(conn, &manifest, "local", "", &ts))?;
        return Ok(Json(saved));
    }
    Err(ApiError::bad("Provide a plugin id, a local path, or a manifest"))
}

async fn update_plugin(State(state): State<AppState>, AxPath(id): AxPath<String>, Json(body): Json<Value>) -> ApiResult<Json<Value>> {
    ensure_schema(&state.db)?;
    let existing = get_installed_or_404(&state, &id).await?;
    let mut name = existing.get("name").and_then(|v| v.as_str()).unwrap_or("").to_string();
    let mut description = existing.get("description").and_then(|v| v.as_str()).unwrap_or("").to_string();
    let mut version = existing.get("version").and_then(|v| v.as_str()).unwrap_or("1.0.0").to_string();
    let mut author = existing.get("author").and_then(|v| v.as_str()).unwrap_or("").to_string();
    let mut category = existing.get("category").and_then(|v| v.as_str()).unwrap_or("connector").to_string();
    let mut icon = existing.get("icon").and_then(|v| v.as_str()).unwrap_or("extension").to_string();
    let mut perms = existing.get("permissions").cloned().unwrap_or_else(|| json!([]));
    let mut config = existing.get("config").cloned().unwrap_or_else(|| json!({}));
    let mut enabled = existing.get("enabled").and_then(|v| v.as_bool()).unwrap_or(true);
    if let Some(v) = body.get("name").and_then(|v| v.as_str()) {
        if v.trim().is_empty() {
            return Err(ApiError::bad("Plugin name cannot be empty"));
        }
        name = v.trim().to_string();
    }
    if let Some(v) = body.get("description").and_then(|v| v.as_str()) { description = v.to_string(); }
    if let Some(v) = body.get("version").and_then(|v| v.as_str()) { version = v.to_string(); }
    if let Some(v) = body.get("author").and_then(|v| v.as_str()) { author = v.to_string(); }
    if let Some(v) = body.get("category").and_then(|v| v.as_str()) { category = v.to_string(); }
    if let Some(v) = body.get("icon").and_then(|v| v.as_str()) { icon = v.to_string(); }
    if body.get("permissions").is_some() { perms = json!(str_array(body.get("permissions"))); }
    if let Some(v) = body.get("config") { if v.is_object() { config = v.clone(); } }
    if let Some(v) = body.get("enabled").and_then(|v| v.as_bool()) { enabled = v; }
    let ts = now();
    state.db.with_conn(|conn| {
        conn.execute(
            "UPDATE plugins SET name=?2, description=?3, version=?4, author=?5, category=?6, enabled=?7, permissions_json=?8, icon=?9, config_json=?10, updated_at=?11 WHERE id=?1",
            params![id, name, description, version, author, category, enabled as i64, perms.to_string(), icon, config.to_string(), ts],
        )?;
        Ok(())
    })?;
    get_installed_or_404(&state, &id).await.map(Json)
}

async fn delete_plugin(State(state): State<AppState>, AxPath(id): AxPath<String>) -> ApiResult<Json<Value>> {
    ensure_schema(&state.db)?;
    state.db.with_conn(|conn| {
        conn.execute("DELETE FROM plugins WHERE id = ?1", params![id])?;
        Ok(())
    })?;
    Ok(Json(json!({"ok": true})))
}

async fn toggle_plugin(State(state): State<AppState>, AxPath(id): AxPath<String>) -> ApiResult<Json<Value>> {
    ensure_schema(&state.db)?;
    let plugin = get_installed_or_404(&state, &id).await?;
    let enabled = plugin.get("enabled").and_then(|v| v.as_bool()).unwrap_or(false);
    state.db.with_conn(|conn| {
        conn.execute("UPDATE plugins SET enabled = ?2, updated_at = ?3 WHERE id = ?1", params![id, (!enabled) as i64, now()])?;
        Ok(())
    })?;
    get_installed_or_404(&state, &id).await.map(Json)
}

async fn add_marketplace(State(state): State<AppState>, Json(body): Json<Value>) -> ApiResult<Json<Value>> {
    ensure_schema(&state.db)?;
    let name = body.get("name").and_then(|v| v.as_str()).unwrap_or("").trim().to_string();
    if name.is_empty() {
        return Err(ApiError::bad("Marketplace name is required"));
    }
    let url = body.get("url").and_then(|v| v.as_str()).unwrap_or("").trim().to_string();
    let description = body.get("description").and_then(|v| v.as_str()).unwrap_or("").to_string();
    let mut id = body.get("id").and_then(|v| v.as_str()).map(|s| slugify(s)).unwrap_or_else(|| slugify(&name));
    let ts = now();
    let saved = state.db.with_conn(|conn| {
        let mut n = 1;
        while conn.query_row("SELECT 1 FROM plugin_marketplaces WHERE id = ?1", params![id], |_| Ok(())).optional()?.is_some() {
            id = format!("{}-{n}", slugify(&name));
            n += 1;
        }
        conn.execute(
            "INSERT INTO plugin_marketplaces (id,name,url,builtin,description,created_at,updated_at) VALUES (?1,?2,?3,0,?4,?5,?6)",
            params![id, name, url, description, ts, ts],
        )?;
        let mut stmt = conn.prepare("SELECT id,name,url,builtin,description,last_refreshed,last_error,created_at,updated_at FROM plugin_marketplaces WHERE id = ?1")?;
        let m = stmt.query_row(params![id], |r| marketplace_from_row(conn, r))?;
        Ok(m)
    })?;
    Ok(Json(saved))
}

async fn list_marketplaces(State(state): State<AppState>) -> ApiResult<Json<Value>> {
    ensure_schema(&state.db)?;
    let markets = state.db.with_conn(|conn| list_marketplace_values(conn))?;
    Ok(Json(Value::Array(markets)))
}

async fn delete_marketplace(State(state): State<AppState>, AxPath(id): AxPath<String>) -> ApiResult<Json<Value>> {
    ensure_schema(&state.db)?;
    let builtin = state.db.with_conn(|conn| {
        let row: Option<i64> = conn.query_row("SELECT builtin FROM plugin_marketplaces WHERE id = ?1", params![id], |r| r.get(0)).optional()?;
        Ok(row)
    })?;
    match builtin {
        Some(1) => return Err(ApiError::bad("Built-in marketplace cannot be removed")),
        None => return Err(ApiError::not_found("Marketplace not found")),
        _ => {}
    }
    state.db.with_conn(|conn| {
        conn.execute("DELETE FROM plugin_marketplaces WHERE id = ?1", params![id])?;
        Ok(())
    })?;
    Ok(Json(json!({"ok": true})))
}

async fn refresh_marketplace(State(state): State<AppState>, AxPath(id): AxPath<String>) -> ApiResult<Json<Value>> {
    ensure_schema(&state.db)?;
    let market = state.db.with_conn(|conn| {
        let url: Option<String> = conn.query_row("SELECT url FROM plugin_marketplaces WHERE id = ?1", params![id], |r| r.get(0)).optional()?;
        let name: Option<String> = conn.query_row("SELECT name FROM plugin_marketplaces WHERE id = ?1", params![id], |r| r.get(0)).optional()?;
        Ok(match (name, url) {
            (Some(n), Some(u)) => Some((n, u)),
            _ => None,
        })
    })?;
    let Some((name, url)) = market else {
        return Err(ApiError::not_found("Marketplace not found"));
    };
    let mut last_error: Option<String> = None;
    let mut fetched: Vec<Value> = Vec::new();
    if !url.trim().is_empty() {
        match state.http.get(&url).timeout(Duration::from_secs(10)).send().await {
            Ok(resp) if resp.status().is_success() => match resp.json::<Value>().await {
                Ok(v) => {
                    let arr = v
                        .as_array()
                        .cloned()
                        .or_else(|| v.get("plugins").and_then(|p| p.as_array()).cloned())
                        .or_else(|| v.get("entries").and_then(|p| p.as_array()).cloned())
                        .unwrap_or_default();
                    fetched = arr.into_iter().filter(|x| x.is_object()).collect();
                }
                Err(e) => last_error = Some(format!("Invalid marketplace JSON: {e}")),
            },
            Ok(resp) => last_error = Some(format!("Marketplace returned HTTP {}", resp.status())),
            Err(e) => last_error = Some(format!("Could not reach marketplace: {e}")),
        }
    }
    let ts = now();
    state.db.with_conn(|conn| {
        for item in &fetched {
            let mut m = item.clone();
            if let Some(obj) = m.as_object_mut() {
                let default_id = slugify(obj.get("name").and_then(|v| v.as_str()).unwrap_or("plugin"));
                obj.entry("id".to_string()).or_insert_with(|| json!(default_id));
                obj.entry("name".to_string()).or_insert_with(|| json!("Plugin"));
                obj.entry("source".to_string()).or_insert_with(|| json!("marketplace"));
                obj.insert("marketplace".to_string(), json!(name));
            }
            let _ = upsert_marketplace_plugin(conn, &m, &name, &ts);
        }
        conn.execute(
            "UPDATE plugin_marketplaces SET last_refreshed = ?2, last_error = ?3, updated_at = ?2 WHERE id = ?1",
            params![id, ts, last_error],
        )?;
        Ok(())
    })?;
    let updated = state.db.with_conn(|conn| {
        let mut stmt = conn.prepare("SELECT id,name,url,builtin,description,last_refreshed,last_error,created_at,updated_at FROM plugin_marketplaces WHERE id = ?1")?;
        let m = stmt.query_row(params![id], |r| marketplace_from_row(conn, r))?;
        Ok(m)
    })?;
    Ok(Json(updated))
}

fn upsert_marketplace_plugin(conn: &Connection, m: &Value, marketplace: &str, ts: &str) -> anyhow::Result<()> {
    let name = m.get("name").and_then(|v| v.as_str()).unwrap_or("").trim().to_string();
    if name.is_empty() {
        return Ok(());
    }
    let id = m.get("id").and_then(|v| v.as_str()).filter(|s| !s.is_empty()).map(|s| s.to_string()).unwrap_or_else(|| slugify(&name));
    let perms = str_array(m.get("permissions"));
    let config = m.get("config").cloned().unwrap_or_else(|| json!({}));
    let icon = m.get("icon").and_then(|v| v.as_str()).unwrap_or("extension");
    conn.execute(
        "INSERT INTO plugins (id,name,description,version,author,category,source,marketplace,installed,enabled,permissions_json,icon,config_json,created_at,updated_at) VALUES (?1,?2,?3,?4,?5,?6,'marketplace',?7,0,1,?8,?9,?10,?11,?12) ON CONFLICT(id) DO UPDATE SET name=excluded.name, description=excluded.description, version=excluded.version, author=excluded.author, category=excluded.category, marketplace=excluded.marketplace, permissions_json=excluded.permissions_json, icon=excluded.icon, updated_at=excluded.updated_at",
        params![
            id,
            name,
            m.get("description").and_then(|v| v.as_str()).unwrap_or(""),
            m.get("version").and_then(|v| v.as_str()).unwrap_or("1.0.0"),
            m.get("author").and_then(|v| v.as_str()).unwrap_or(""),
            m.get("category").and_then(|v| v.as_str()).unwrap_or("tool"),
            marketplace,
            serde_json::to_string(&perms).unwrap_or_else(|_| "[]".into()),
            icon,
            config.to_string(),
            ts,
            ts
        ],
    )?;
    Ok(())
}

// ---------------------------------------------------------------------------
// Response styles
// ---------------------------------------------------------------------------

fn style_from_row(r: &Row) -> rusqlite::Result<Value> {
    Ok(json!({
        "id": r.get::<_, String>(0)?,
        "name": r.get::<_, String>(1)?,
        "description": r.get::<_, String>(2)?,
        "instructions": r.get::<_, String>(3)?,
        "enabled": r.get::<_, i64>(4)? != 0,
        "builtin": r.get::<_, i64>(5)? != 0,
        "created_at": r.get::<_, String>(6)?,
        "updated_at": r.get::<_, String>(7)?,
    }))
}

/// Return style instructions for a style id (or name) if enabled and configured.
pub fn style_instructions(db: &Db, style_id: &str) -> Option<String> {
    let key = style_id.trim();
    if key.is_empty() {
        return None;
    }
    let _ = ensure_schema(db);
    db.with_conn(|conn| {
        let row: Option<(String, i64)> = conn
            .query_row(
                "SELECT instructions, enabled FROM styles WHERE id = ?1 OR lower(name) = lower(?1) LIMIT 1",
                params![key],
                |r| Ok((r.get(0)?, r.get(1)?)),
            )
            .optional()?;
        Ok(row.and_then(|(instr, enabled)| if enabled != 0 && !instr.trim().is_empty() { Some(instr) } else { None }))
    })
    .ok()
    .flatten()
}

async fn list_styles(State(state): State<AppState>) -> ApiResult<Json<Value>> {
    ensure_schema(&state.db)?;
    let items = state.db.with_conn(|conn| {
        let mut stmt = conn.prepare("SELECT id,name,description,instructions,enabled,builtin,created_at,updated_at FROM styles ORDER BY builtin DESC, name ASC")?;
        let rows = stmt.query_map([], style_from_row)?;
        Ok(rows.filter_map(|r| r.ok()).collect::<Vec<_>>())
    })?;
    Ok(Json(Value::Array(items)))
}

async fn get_style_or_404(state: &AppState, id: &str) -> ApiResult<Value> {
    ensure_schema(&state.db)?;
    state
        .db
        .with_conn(|conn| {
            let mut stmt = conn.prepare("SELECT id,name,description,instructions,enabled,builtin,created_at,updated_at FROM styles WHERE id = ?1")?;
            Ok(stmt.query_row(params![id], style_from_row).optional()?)
        })?
        .ok_or_else(|| ApiError::not_found("Style not found"))
}

async fn create_style(State(state): State<AppState>, Json(body): Json<Value>) -> ApiResult<Json<Value>> {
    ensure_schema(&state.db)?;
    let name = body.get("name").and_then(|v| v.as_str()).unwrap_or("").trim().to_string();
    if name.is_empty() {
        return Err(ApiError::bad("Style name is required"));
    }
    let mut id = body.get("id").and_then(|v| v.as_str()).map(|s| slugify(s)).filter(|s| !s.is_empty()).unwrap_or_else(|| slugify(&name));
    let ts = now();
    let description = body.get("description").and_then(|v| v.as_str()).unwrap_or("").to_string();
    let instructions = body.get("instructions").and_then(|v| v.as_str()).unwrap_or("").to_string();
    state.db.with_conn(|conn| {
        let mut n = 1;
        while conn.query_row("SELECT 1 FROM styles WHERE id = ?1", params![id], |_| Ok(())).optional()?.is_some() {
            id = format!("{}-{n}", slugify(&name));
            n += 1;
        }
        conn.execute(
            "INSERT INTO styles (id,name,description,instructions,enabled,builtin,created_at,updated_at) VALUES (?1,?2,?3,?4,1,0,?5,?6)",
            params![id, name, description, instructions, ts, ts],
        )?;
        Ok(())
    })?;
    get_style_or_404(&state, &id).await.map(Json)
}

async fn update_style(State(state): State<AppState>, AxPath(id): AxPath<String>, Json(body): Json<Value>) -> ApiResult<Json<Value>> {
    let existing = get_style_or_404(&state, &id).await?;
    let mut name = existing.get("name").and_then(|v| v.as_str()).unwrap_or("").to_string();
    let mut description = existing.get("description").and_then(|v| v.as_str()).unwrap_or("").to_string();
    let mut instructions = existing.get("instructions").and_then(|v| v.as_str()).unwrap_or("").to_string();
    let mut enabled = existing.get("enabled").and_then(|v| v.as_bool()).unwrap_or(true);
    if let Some(v) = body.get("name").and_then(|v| v.as_str()) {
        if v.trim().is_empty() { return Err(ApiError::bad("Style name cannot be empty")); }
        name = v.trim().to_string();
    }
    if let Some(v) = body.get("description").and_then(|v| v.as_str()) { description = v.to_string(); }
    if let Some(v) = body.get("instructions").and_then(|v| v.as_str()) { instructions = v.to_string(); }
    if let Some(v) = body.get("enabled").and_then(|v| v.as_bool()) { enabled = v; }
    state.db.with_conn(|conn| {
        conn.execute(
            "UPDATE styles SET name=?2, description=?3, instructions=?4, enabled=?5, updated_at=?6 WHERE id=?1",
            params![id, name, description, instructions, enabled as i64, now()],
        )?;
        Ok(())
    })?;
    get_style_or_404(&state, &id).await.map(Json)
}

async fn delete_style(State(state): State<AppState>, AxPath(id): AxPath<String>) -> ApiResult<Json<Value>> {
    let existing = get_style_or_404(&state, &id).await?;
    if existing.get("builtin").and_then(|v| v.as_bool()).unwrap_or(false) {
        return Err(ApiError::bad("Built-in styles cannot be deleted"));
    }
    state.db.with_conn(|conn| {
        conn.execute("DELETE FROM styles WHERE id = ?1", params![id])?;
        Ok(())
    })?;
    Ok(Json(json!({"ok": true})))
}

async fn toggle_style(State(state): State<AppState>, AxPath(id): AxPath<String>) -> ApiResult<Json<Value>> {
    let existing = get_style_or_404(&state, &id).await?;
    let enabled = existing.get("enabled").and_then(|v| v.as_bool()).unwrap_or(false);
    state.db.with_conn(|conn| {
        conn.execute("UPDATE styles SET enabled = ?2, updated_at = ?3 WHERE id = ?1", params![id, (!enabled) as i64, now()])?;
        Ok(())
    })?;
    get_style_or_404(&state, &id).await.map(Json)
}

// ---------------------------------------------------------------------------
// Local account and usage
// ---------------------------------------------------------------------------

fn load_account(conn: &Connection) -> anyhow::Result<Value> {
    let raw: String = conn.query_row("SELECT json FROM account WHERE id = 1", [], |r| r.get(0))?;
    Ok(serde_json::from_str(&raw).unwrap_or_else(|_| json!({"signed_in": true, "name": "Local User", "plan": "Pro"})))
}

fn save_account(conn: &Connection, acc: &Value) -> anyhow::Result<()> {
    conn.execute("INSERT INTO account (id, json) VALUES (1, ?1) ON CONFLICT(id) DO UPDATE SET json = excluded.json", params![acc.to_string()])?;
    Ok(())
}

async fn get_account(State(state): State<AppState>) -> ApiResult<Json<Value>> {
    ensure_schema(&state.db)?;
    let acc = state.db.with_conn(|conn| load_account(conn))?;
    Ok(Json(acc))
}

async fn sign_in_account(State(state): State<AppState>, Json(body): Json<Value>) -> ApiResult<Json<Value>> {
    ensure_schema(&state.db)?;
    let updated = state.db.with_conn(|conn| {
        let mut acc = load_account(conn)?;
        let obj = acc.as_object_mut().unwrap();
        let name = body.get("name").and_then(|v| v.as_str()).unwrap_or("").trim().to_string();
        let email = body.get("email").and_then(|v| v.as_str()).unwrap_or("").trim().to_string();
        if name.is_empty() && email.is_empty() {
            return Err(anyhow::anyhow!("Enter a name or email address"));
        }
        if !name.is_empty() { obj.insert("name".into(), json!(name)); }
        if !email.is_empty() { obj.insert("email".into(), json!(email)); }
        if let Some(p) = body.get("plan").and_then(|v| v.as_str()).filter(|s| !s.trim().is_empty()) { obj.insert("plan".into(), json!(p)); }
        if let Some(o) = body.get("organization").and_then(|v| v.as_str()).filter(|s| !s.trim().is_empty()) { obj.insert("organization".into(), json!(o)); }
        obj.insert("signed_in".into(), json!(true));
        obj.entry("created_at".to_string()).or_insert_with(|| json!(now()));
        save_account(conn, &acc)?;
        Ok(acc)
    })?;
    Ok(Json(updated))
}

async fn sign_out_account(State(state): State<AppState>) -> ApiResult<Json<Value>> {
    ensure_schema(&state.db)?;
    let updated = state.db.with_conn(|conn| {
        let mut acc = load_account(conn)?;
        if let Some(obj) = acc.as_object_mut() {
            obj.insert("signed_in".into(), json!(false));
        }
        save_account(conn, &acc)?;
        Ok(acc)
    })?;
    Ok(Json(updated))
}

async fn patch_account(State(state): State<AppState>, Json(body): Json<Value>) -> ApiResult<Json<Value>> {
    ensure_schema(&state.db)?;
    let updated = state.db.with_conn(|conn| {
        let mut acc = load_account(conn)?;
        if let (Some(dst), Some(src)) = (acc.as_object_mut(), body.as_object()) {
            for (k, v) in src {
                if matches!(k.as_str(), "name" | "email" | "plan" | "organization" | "role" | "signed_in") {
                    dst.insert(k.clone(), v.clone());
                }
            }
        }
        save_account(conn, &acc)?;
        Ok(acc)
    })?;
    Ok(Json(updated))
}

/// Record token/message usage for the local usage dashboard.
pub fn record_usage(db: &Db, model: &str, conversation_id: &str, input_tokens: u64, output_tokens: u64, kind: &str) {
    let _ = ensure_schema(db);
    let id = new_id("use");
    let ts = now();
    let _ = db.with_conn(|conn| {
        conn.execute(
            "INSERT INTO usage_events (id, conversation_id, model, input_tokens, output_tokens, kind, created_at) VALUES (?1,?2,?3,?4,?5,?6,?7)",
            params![id, conversation_id, model, input_tokens as i64, output_tokens as i64, kind, ts],
        )?;
        Ok(())
    });
}

async fn get_usage(State(state): State<AppState>) -> ApiResult<Json<Value>> {
    ensure_schema(&state.db)?;
    let usage = state.db.with_conn(|conn| {
        let acc = load_account(conn).unwrap_or_else(|_| json!({}));
        let today = chrono::Utc::now().format("%Y-%m-%d").to_string();
        let count_usage = |sql: &str, args: &[&dyn rusqlite::ToSql]| -> i64 {
            conn.query_row(sql, args, |r| r.get::<_, Option<i64>>(0)).ok().flatten().unwrap_or(0)
        };
        let messages_today = count_usage("SELECT COUNT(*) FROM usage_events WHERE kind='chat' AND substr(created_at,1,10)=?1", &[&today])
            .max(count_usage("SELECT COUNT(*) FROM messages WHERE role='user' AND substr(created_at,1,10)=?1", &[&today]));
        let messages_total = count_usage("SELECT COUNT(*) FROM usage_events WHERE kind='chat'", &[])
            .max(count_usage("SELECT COUNT(*) FROM messages WHERE role='user'", &[]));
        let input_tokens = count_usage("SELECT COALESCE(SUM(input_tokens),0) FROM usage_events", &[]);
        let output_tokens = count_usage("SELECT COALESCE(SUM(output_tokens),0) FROM usage_events", &[]);
        let conversations = count_usage("SELECT COUNT(*) FROM conversations", &[]);
        let mut by_day: Vec<Value> = Vec::new();
        if let Ok(mut stmt) = conn.prepare("SELECT substr(created_at,1,10) AS day, COALESCE(SUM(input_tokens+output_tokens),0) FROM usage_events GROUP BY day ORDER BY day DESC LIMIT 14") {
            if let Ok(rows) = stmt.query_map([], |r| Ok((r.get::<_, String>(0)?, r.get::<_, i64>(1)?))) {
                for row in rows.flatten() {
                    by_day.push(json!({"date": row.0, "total": row.1}));
                }
            }
        }
        let mut by_model: Vec<Value> = Vec::new();
        if let Ok(mut stmt) = conn.prepare("SELECT model, COUNT(*), COALESCE(SUM(input_tokens),0), COALESCE(SUM(output_tokens),0) FROM usage_events WHERE model<>'' GROUP BY model ORDER BY COUNT(*) DESC LIMIT 10") {
            if let Ok(rows) = stmt.query_map([], |r| Ok((r.get::<_, String>(0)?, r.get::<_, i64>(1)?, r.get::<_, i64>(2)?, r.get::<_, i64>(3)?))) {
                for row in rows.flatten() {
                    by_model.push(json!({"model": row.0, "messages": row.1, "input_tokens": row.2, "output_tokens": row.3}));
                }
            }
        }
        let plan = acc.get("plan").and_then(|v| v.as_str()).unwrap_or("Pro").to_string();
        let limits = match plan.as_str() {
            "Free" => json!({"messages_per_day": 50, "tokens_per_day": 200000, "conversations_limit": 100, "reset_at": null}),
            "Pro" => json!({"messages_per_day": 1000, "tokens_per_day": 5000000, "conversations_limit": 10000, "reset_at": null}),
            _ => json!({"messages_per_day": 5000, "tokens_per_day": 50000000, "conversations_limit": 100000, "reset_at": null}),
        };
        let nested = json!({
            "messages_today": messages_today,
            "messages_total": messages_total,
            "input_tokens": input_tokens,
            "output_tokens": output_tokens,
            "total_tokens": input_tokens + output_tokens,
            "conversations": conversations,
            "limits": limits.clone(),
            "tokens_by_day": by_day.clone(),
            "by_model": by_model.clone(),
        });
        Ok(json!({
            "account": acc,
            "plan": plan,
            "messages_today": messages_today,
            "messages_total": messages_total,
            "input_tokens": input_tokens,
            "output_tokens": output_tokens,
            "total_tokens": input_tokens + output_tokens,
            "conversations": conversations,
            "limits": limits,
            "tokens_by_day": by_day,
            "by_model": by_model,
            "usage": nested,
            "generated_at": now(),
        }))
    })?;
    Ok(Json(usage))
}

// ---------------------------------------------------------------------------
// Export / import / templates
// ---------------------------------------------------------------------------

const EXPORT_TABLES: &[&str] = &[
    "settings",
    "endpoints",
    "projects",
    "conversations",
    "messages",
    "skills",
    "mcp_servers",
    "memories",
    "project_files",
    "saved_artifacts",
    "plugins",
    "plugin_marketplaces",
    "styles",
    "account",
    "usage_events",
    "scheduled_tasks",
    "scheduled_runs",
    "message_feedback",
    "shared_conversations",
    "notifications",
    "remote_state",
];

fn table_exists(conn: &Connection, table: &str) -> anyhow::Result<bool> {
    let n: i64 = conn.query_row(
        "SELECT COUNT(*) FROM sqlite_master WHERE type='table' AND name=?1",
        params![table],
        |r| r.get(0),
    )?;
    Ok(n > 0)
}

fn table_columns(conn: &Connection, table: &str) -> anyhow::Result<Vec<String>> {
    let mut stmt = conn.prepare(&format!("PRAGMA table_info(\"{table}\")"))?;
    let cols = stmt
        .query_map([], |r| r.get::<_, String>(1))?
        .filter_map(|r| r.ok())
        .collect();
    Ok(cols)
}

fn dump_table(conn: &Connection, table: &str) -> anyhow::Result<Vec<Value>> {
    if !table_exists(conn, table)? {
        return Ok(Vec::new());
    }
    let mut stmt = conn.prepare(&format!("SELECT * FROM \"{table}\""))?;
    let cols: Vec<String> = stmt.column_names().iter().map(|s| s.to_string()).collect();
    let rows = stmt.query_map([], |r| {
        let mut map = Map::new();
        for (i, name) in cols.iter().enumerate() {
            let v = match r.get_ref(i)? {
                ValueRef::Null => Value::Null,
                ValueRef::Integer(n) => json!(n),
                ValueRef::Real(f) => json!(f),
                ValueRef::Text(t) => Value::String(String::from_utf8_lossy(t).to_string()),
                ValueRef::Blob(b) => Value::String(base64::engine::general_purpose::STANDARD.encode(b)),
            };
            map.insert(name.clone(), v);
        }
        Ok(Value::Object(map))
    })?;
    Ok(rows.filter_map(|r| r.ok()).collect())
}

async fn export_data(State(state): State<AppState>) -> ApiResult<Json<Value>> {
    ensure_schema(&state.db)?;
    let data = state.db.with_conn(|conn| {
        let mut map = Map::new();
        for table in EXPORT_TABLES {
            let rows = dump_table(conn, table)?;
            if !rows.is_empty() || table_exists(conn, table)? {
                map.insert((*table).to_string(), Value::Array(rows));
            }
        }
        Ok(Value::Object(map))
    })?;
    Ok(Json(json!({
        "version": 1,
        "app_version": APP_VERSION,
        "exported_at": now(),
        "warning": "This export contains local settings and may include API keys and MCP secrets. Store it securely.",
        "data": data,
    })))
}

fn json_to_sql(v: &Value) -> SqlValue {
    match v {
        Value::Null => SqlValue::Null,
        Value::Bool(b) => SqlValue::Integer(if *b { 1 } else { 0 }),
        Value::Number(n) => {
            if let Some(i) = n.as_i64() {
                SqlValue::Integer(i)
            } else if let Some(f) = n.as_f64() {
                SqlValue::Real(f)
            } else {
                SqlValue::Text(n.to_string())
            }
        }
        Value::String(s) => SqlValue::Text(s.clone()),
        other => SqlValue::Text(other.to_string()),
    }
}

fn import_data_impl(db: &Db, data: &Value, mode: &str) -> anyhow::Result<Value> {
    ensure_schema(db)?;
    let root = data.get("data").unwrap_or(data);
    let map = root
        .as_object()
        .or_else(|| data.get("tables").and_then(|t| t.as_object()))
        .or_else(|| data.as_object())
        .ok_or_else(|| anyhow::anyhow!("Import data must be a JSON object"))?;
    let replace = mode.eq_ignore_ascii_case("replace");
    let counts = db.with_conn(|conn| {
        let mut counts = Map::new();
        for table in EXPORT_TABLES {
            let Some(val) = map.get(*table) else { continue };
            if !table_exists(conn, table)? {
                continue;
            }
            let owned: Option<Value> = match val {
                Value::String(s) => serde_json::from_str::<Value>(s).ok(),
                _ => None,
            };
            let source = owned.as_ref().unwrap_or(val);
            let rows: Vec<&Value> = match source {
                Value::Array(a) => a.iter().collect(),
                Value::Object(_) => vec![source],
                _ => continue,
            };
            if replace {
                conn.execute(&format!("DELETE FROM \"{table}\""), [])?;
            }
            let cols = table_columns(conn, table)?;
            let mut inserted = 0i64;
            for row in rows {
                let Some(obj) = row.as_object() else { continue };
                let mut allowed: Vec<&String> = obj.keys().filter(|k| cols.contains(k)).collect();
                allowed.sort();
                if allowed.is_empty() {
                    continue;
                }
                let col_sql = allowed.iter().map(|c| format!("\"{c}\"")).collect::<Vec<_>>().join(",");
                let ph = (1..=allowed.len()).map(|i| format!("?{i}")).collect::<Vec<_>>().join(",");
                let vals: Vec<SqlValue> = allowed.iter().map(|k| json_to_sql(&obj[*k])).collect();
                let sql = format!("INSERT OR REPLACE INTO \"{table}\" ({col_sql}) VALUES ({ph})");
                if conn.execute(&sql, rusqlite::params_from_iter(vals)).is_ok() {
                    inserted += 1;
                }
            }
            counts.insert((*table).to_string(), json!(inserted));
        }
        Ok(Value::Object(counts))
    })?;
    Ok(json!({"ok": true, "mode": if replace { "replace" } else { "merge" }, "imported": counts}))
}

async fn import_data_route(State(state): State<AppState>, Json(body): Json<Value>) -> ApiResult<Json<Value>> {
    let mode = body.get("mode").and_then(|v| v.as_str()).unwrap_or("merge");
    let raw = body.get("data").cloned().unwrap_or(Value::Null);
    let data = if let Some(s) = raw.as_str() {
        serde_json::from_str::<Value>(s).map_err(|e| ApiError::bad(format!("Invalid export JSON: {e}")))?
    } else {
        raw
    };
    if !data.is_object() {
        return Err(ApiError::bad("data must be an exported JSON object"));
    }
    let result = import_data_impl(&state.db, &data, mode)?;
    Ok(Json(result))
}

async fn import_from_computer(State(state): State<AppState>, Json(body): Json<Value>) -> ApiResult<Json<Value>> {
    let mode = body.get("mode").and_then(|v| v.as_str()).unwrap_or("merge");
    let data = if let Some(path_raw) = body.get("path").and_then(|v| v.as_str()).filter(|s| !s.trim().is_empty()) {
        let path = expand_tilde(path_raw);
        let raw = std::fs::read_to_string(&path).map_err(|e| ApiError::bad(format!("Cannot read export file: {e}")))?;
        serde_json::from_str::<Value>(&raw).map_err(|e| ApiError::bad(format!("Invalid export JSON: {e}")))?
    } else {
        body.get("data").cloned().unwrap_or(Value::Null)
    };
    if !data.is_object() {
        return Err(ApiError::bad("Provide an export file path or data object"));
    }
    let result = import_data_impl(&state.db, &data, mode)?;
    Ok(Json(result))
}

fn template_policy_values(settings: &crate::models::AppSettings) -> Value {
    json!({
        "disableAutoUpdates": !settings.auto_update,
        "updateChannel": settings.update_channel,
        "allowWebSearch": settings.web_search_enabled,
        "allowDeepResearch": settings.deep_research_enabled,
        "allowFetchUrl": settings.enable_fetch_url,
        "allowComputerUse": settings.computer_use_enabled,
        "allowTelemetry": settings.telemetry_enabled,
        "allowRemoteControl": settings.remote_control_enabled,
        "allowBrowserExtensions": true,
        "codeModeEnabled": settings.code_mode_enabled,
        "defaultModel": settings.default_model.clone().unwrap_or_default(),
        "customDataDir": "",
        "allowedMcpServers": [],
        "blockedMcpServers": [],
    })
}

async fn export_template(State(state): State<AppState>, Json(body): Json<Value>) -> ApiResult<Json<Value>> {
    let format = body.get("format").and_then(|v| v.as_str()).unwrap_or("json").to_lowercase();
    let settings = state.db.get_settings()?;
    let policies = template_policy_values(&settings);
    let ts = now();
    let (filename, content) = match format.as_str() {
        "admx" => {
            let p = &policies;
            let content = format!(
                r#"<?xml version="1.0" encoding="utf-8"?>
<policyDefinitions revision="1.0" schemaVersion="1.0">
  <policyNamespaces>
    <target prefix="claude" namespace="Anthropic.Claude.Desktop.Policies" />
  </policyNamespaces>
  <resources minRequiredRevision="1.0" />
  <categories>
    <category name="ClaudeDesktop" displayName="Claude Desktop" />
  </categories>
  <policies>
    <policy name="DisableAutoUpdates" class="Machine" displayName="Disable automatic updates" explainText="Prevent Claude Desktop from downloading updates automatically." key="Software\Policies\Anthropic\ClaudeDesktop" valueName="DisableAutoUpdates">
      <parentCategory ref="ClaudeDesktop" />
      <supportedOn ref="SUPPORTED_ClaudeDesktop" />
      <enabledValue><decimal value="{}" /></enabledValue>
      <disabledValue><decimal value="0" /></disabledValue>
    </policy>
    <policy name="AllowWebSearch" class="Machine" displayName="Allow web search" explainText="Allow models to use web search tools." key="Software\Policies\Anthropic\ClaudeDesktop" valueName="AllowWebSearch">
      <parentCategory ref="ClaudeDesktop" />
      <enabledValue><decimal value="{}" /></enabledValue>
      <disabledValue><decimal value="0" /></disabledValue>
    </policy>
    <policy name="AllowComputerUse" class="Machine" displayName="Allow computer use" explainText="Allow computer-use tools in full-access chats." key="Software\Policies\Anthropic\ClaudeDesktop" valueName="AllowComputerUse">
      <parentCategory ref="ClaudeDesktop" />
      <enabledValue><decimal value="{}" /></enabledValue>
      <disabledValue><decimal value="0" /></disabledValue>
    </policy>
    <policy name="AllowTelemetry" class="Machine" displayName="Allow telemetry" explainText="Allow optional local usage telemetry." key="Software\Policies\Anthropic\ClaudeDesktop" valueName="AllowTelemetry">
      <parentCategory ref="ClaudeDesktop" />
      <enabledValue><decimal value="{}" /></enabledValue>
      <disabledValue><decimal value="0" /></disabledValue>
    </policy>
    <policy name="UpdateChannel" class="Machine" displayName="Update channel" explainText="Release channel for updates." key="Software\Policies\Anthropic\ClaudeDesktop" valueName="UpdateChannel">
      <parentCategory ref="ClaudeDesktop" />
      <elements><text id="UpdateChannel" valueName="UpdateChannel" /></elements>
    </policy>
  </policies>
</policyDefinitions>
"#,
                if p["disableAutoUpdates"].as_bool().unwrap_or(false) { 1 } else { 0 },
                if p["allowWebSearch"].as_bool().unwrap_or(true) { 1 } else { 0 },
                if p["allowComputerUse"].as_bool().unwrap_or(false) { 1 } else { 0 },
                if p["allowTelemetry"].as_bool().unwrap_or(false) { 1 } else { 0 },
            );
            ("claude-desktop.admx".to_string(), content)
        }
        "plist" => {
            let p = &policies;
            let b = |v: &Value, d: bool| if v.as_bool().unwrap_or(d) { "<true/>" } else { "<false/>" };
            let content = format!(
                r#"<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>PayloadType</key><string>com.anthropic.claude.desktop.policy</string>
  <key>PayloadVersion</key><integer>1</integer>
  <key>PayloadIdentifier</key><string>com.anthropic.claude.desktop.policy.managed</string>
  <key>PayloadDisplayName</key><string>Claude Desktop Policy</string>
  <key>PayloadUUID</key><string>{}</string>
  <key>Policy</key>
  <dict>
    <key>DisableAutoUpdates</key>{}
    <key>AllowWebSearch</key>{}
    <key>AllowDeepResearch</key>{}
    <key>AllowFetchUrl</key>{}
    <key>AllowComputerUse</key>{}
    <key>AllowTelemetry</key>{}
    <key>AllowRemoteControl</key>{}
    <key>CodeModeEnabled</key>{}
    <key>UpdateChannel</key><string>{}</string>
    <key>DefaultModel</key><string>{}</string>
  </dict>
</dict>
</plist>
"#,
                uuid::Uuid::new_v4(),
                b(&p["disableAutoUpdates"], false),
                b(&p["allowWebSearch"], true),
                b(&p["allowDeepResearch"], true),
                b(&p["allowFetchUrl"], true),
                b(&p["allowComputerUse"], false),
                b(&p["allowTelemetry"], false),
                b(&p["allowRemoteControl"], false),
                b(&p["codeModeEnabled"], false),
                p["updateChannel"].as_str().unwrap_or("stable").replace('&', "&amp;").replace('<', "&lt;"),
                p["defaultModel"].as_str().unwrap_or("").replace('&', "&amp;").replace('<', "&lt;"),
            );
            ("claude-desktop-policy.plist".to_string(), content)
        }
        _ => {
            let content = serde_json::to_string_pretty(&json!({
                "$schema": "https://claude.ai/schemas/desktop-policy/v1.json",
                "schema_version": 1,
                "product": "Claude Desktop",
                "generated_at": ts,
                "policies": policies.clone(),
                "policy": policies,
            }))
            .unwrap_or_else(|_| "{}".into());
            ("claude-desktop-policy.json".to_string(), content)
        }
    };
    Ok(Json(json!({
        "format": format,
        "filename": filename,
        "content": content,
        "template": content,
        "generated_at": ts,
    })))
}

// ---------------------------------------------------------------------------
// Claude Code CLI session import
// ---------------------------------------------------------------------------

fn extract_claude_text(content: &Value) -> String {
    match content {
        Value::String(s) => s.clone(),
        Value::Array(arr) => arr
            .iter()
            .filter_map(|item| match item {
                Value::String(s) => Some(s.clone()),
                Value::Object(o) => o.get("text").and_then(|t| t.as_str()).map(|s| s.to_string()),
                _ => None,
            })
            .collect::<Vec<_>>()
            .join("\n"),
        Value::Object(o) => o.get("text").and_then(|t| t.as_str()).unwrap_or("").to_string(),
        _ => String::new(),
    }
}

fn parse_claude_session(path: &FsPath) -> Vec<(String, String)> {
    let Ok(raw) = std::fs::read_to_string(path) else { return Vec::new() };
    let mut out = Vec::new();
    for line in raw.lines().take(2000) {
        let line = line.trim();
        if line.is_empty() {
            continue;
        }
        let Ok(v) = serde_json::from_str::<Value>(line) else { continue };
        let kind = v.get("type").and_then(|t| t.as_str()).unwrap_or("");
        if !matches!(kind, "user" | "assistant") {
            continue;
        }
        let content = v
            .get("message")
            .and_then(|m| m.get("content"))
            .or_else(|| v.get("content"))
            .cloned()
            .unwrap_or(Value::Null);
        let text = extract_claude_text(&content);
        let text = text.trim();
        if text.is_empty() {
            continue;
        }
        out.push((kind.to_string(), text.to_string()));
        if out.len() >= 200 {
            break;
        }
    }
    out
}

async fn import_claude_code(State(state): State<AppState>, Json(body): Json<Value>) -> ApiResult<Json<Value>> {
    ensure_schema(&state.db)?;
    let raw = body.get("path").and_then(|v| v.as_str()).filter(|s| !s.trim().is_empty()).unwrap_or("~/.claude/projects");
    let root = expand_tilde(raw);
    if !root.exists() {
        return Err(ApiError::bad(format!("Claude Code sessions path not found: {}", root.display())));
    }
    let mut files: Vec<PathBuf> = Vec::new();
    if root.is_file() {
        files.push(root.clone());
    } else {
        for entry in walkdir::WalkDir::new(&root).max_depth(4).into_iter().filter_map(|e| e.ok()) {
            let p = entry.path();
            if p.is_file() && p.extension().and_then(|e| e.to_str()).map(|e| e.eq_ignore_ascii_case("jsonl")).unwrap_or(false) {
                if entry.metadata().map(|m| m.len() <= 10 * 1024 * 1024).unwrap_or(true) {
                    files.push(p.to_path_buf());
                }
                if files.len() >= 100 {
                    break;
                }
            }
        }
        files.sort();
    }
    let import = body.get("import").and_then(|v| v.as_bool()).unwrap_or(true);
    let mut sessions: Vec<Value> = Vec::new();
    let mut parsed_sessions: Vec<(PathBuf, String, String, Vec<(String, String)>)> = Vec::new();
    for file in &files {
        let msgs = parse_claude_session(file);
        if msgs.is_empty() {
            continue;
        }
        let first_user = msgs.iter().find(|(r, _)| r == "user").map(|(_, t)| t.clone()).unwrap_or_else(|| "Imported session".into());
        let collapsed = first_user.split_whitespace().collect::<Vec<_>>().join(" ");
        let title: String = collapsed.chars().take(80).collect();
        let updated = std::fs::metadata(file)
            .and_then(|m| m.modified())
            .map(|t| chrono::DateTime::<chrono::Utc>::from(t).to_rfc3339_opts(chrono::SecondsFormat::Millis, true))
            .unwrap_or_else(|_| now());
        let id = file.file_stem().map(|s| s.to_string_lossy().to_string()).unwrap_or_else(|| "session".into());
        parsed_sessions.push((file.clone(), title.clone(), id.clone(), msgs.clone()));
        sessions.push(json!({
            "id": id,
            "path": file.to_string_lossy(),
            "title": title,
            "messages": msgs.len(),
            "updated_at": updated,
            "imported": false,
        }));
    }

    let mut imported_ids: Vec<String> = Vec::new();
    let mut project_id: Option<String> = None;
    if import && !parsed_sessions.is_empty() {
        let pid = if let Some(p) = state.db.list_projects()?.into_iter().find(|p| p.name == "Claude Code Import") {
            p.id
        } else {
            state.db.create_project(&crate::models::ProjectInput {
                name: "Claude Code Import".into(),
                description: "Sessions imported from Claude Code CLI transcripts.".into(),
                instructions: String::new(),
            })?.id
        };
        project_id = Some(pid.clone());
        let base = chrono::Utc::now();
        state.db.with_conn(|conn| {
            for (idx, (_file, title, _id, msgs)) in parsed_sessions.iter().enumerate() {
                let conv_id = new_id("conv");
                let ts = (base + chrono::Duration::milliseconds((idx as i64) * 5)).to_rfc3339_opts(chrono::SecondsFormat::Millis, true);
                conn.execute(
                    "INSERT INTO conversations (id,title,project_id,endpoint_id,model,system_prompt,effort,thinking,incognito,mode,workspace_path,permission_mode,created_at,updated_at) VALUES (?1,?2,?3,'','','','medium',0,0,'code','','ask',?4,?4)",
                    params![conv_id, title, pid, ts],
                )?;
                for (mi, (role, text)) in msgs.iter().enumerate() {
                    let block = crate::models::Block::text(text.clone());
                    let blocks_json = serde_json::to_string(&vec![block]).unwrap_or_else(|_| "[]".into());
                    let mts = (base + chrono::Duration::milliseconds((idx as i64) * 5 + (mi as i64) + 1)).to_rfc3339_opts(chrono::SecondsFormat::Millis, true);
                    conn.execute(
                        "INSERT INTO messages (id,conversation_id,role,blocks_json,endpoint_id,model,created_at) VALUES (?1,?2,?3,?4,NULL,NULL,?5)",
                        params![new_id("msg"), conv_id, role, blocks_json, mts],
                    )?;
                }
                imported_ids.push(conv_id);
            }
            Ok(())
        })?;
        for (i, s) in sessions.iter_mut().enumerate() {
            if let Some(id) = imported_ids.get(i) {
                if let Some(obj) = s.as_object_mut() {
                    obj.insert("conversation_id".into(), json!(id));
                    obj.insert("imported".into(), json!(true));
                }
            }
        }
    }
    Ok(Json(json!({
        "ok": true,
        "root": root.to_string_lossy(),
        "scanned_files": files.len(),
        "sessions": sessions,
        "imported": imported_ids,
        "imported_count": imported_ids.len(),
        "project_id": project_id,
    })))
}

// ---------------------------------------------------------------------------
// Diagnostics & maintenance
// ---------------------------------------------------------------------------

fn dir_size(path: &FsPath, budget: &mut usize) -> u64 {
    if *budget == 0 {
        return 0;
    }
    let Ok(meta) = std::fs::metadata(path) else { return 0 };
    if meta.is_file() {
        *budget = budget.saturating_sub(1);
        return meta.len();
    }
    let mut total = 0u64;
    if let Ok(rd) = std::fs::read_dir(path) {
        for e in rd.flatten() {
            if *budget == 0 {
                break;
            }
            let p = e.path();
            if e.file_type().map(|t| t.is_dir()).unwrap_or(false) {
                total += dir_size(&p, budget);
            } else if let Ok(m) = e.metadata() {
                *budget = budget.saturating_sub(1);
                total += m.len();
            }
        }
    }
    total
}

fn collect_logs(data_dir: &FsPath) -> Value {
    let mut dirs: Vec<PathBuf> = vec![data_dir.join("logs")];
    #[cfg(target_os = "windows")]
    if let Ok(local) = std::env::var("LOCALAPPDATA") {
        dirs.push(PathBuf::from(local).join("Claude").join("logs"));
    }
    let mut files: Vec<Value> = Vec::new();
    for dir in dirs {
        let Ok(rd) = std::fs::read_dir(&dir) else { continue };
        let mut entries: Vec<PathBuf> = rd.flatten().map(|e| e.path()).filter(|p| p.is_file()).collect();
        entries.sort();
        for path in entries.into_iter().rev().take(5) {
            let meta = std::fs::metadata(&path).ok();
            let size = meta.as_ref().map(|m| m.len()).unwrap_or(0);
            let mut tail = String::new();
            if size <= 4 * 1024 * 1024 {
                if let Ok(raw) = std::fs::read_to_string(&path) {
                    let lines: Vec<&str> = raw.lines().collect();
                    let start = lines.len().saturating_sub(20);
                    tail = lines[start..].join("\n");
                }
            }
            files.push(json!({
                "name": path.file_name().map(|n| n.to_string_lossy().to_string()).unwrap_or_default(),
                "path": path.to_string_lossy(),
                "size": size,
                "tail": tail,
            }));
        }
    }
    json!({"files": files})
}

async fn diagnostics(State(state): State<AppState>) -> ApiResult<Json<Value>> {
    ensure_schema(&state.db)?;
    let data_dir = state.db.data_dir.clone();
    let db_path = data_dir.join("claude-clone.db");
    let db_size = std::fs::metadata(&db_path).map(|m| m.len()).unwrap_or(0);
    let mut budget = 20_000usize;
    let data_size = dir_size(&data_dir, &mut budget);
    let counts = state.db.with_conn(|conn| {
        let tables = [
            "conversations",
            "messages",
            "projects",
            "skills",
            "mcp_servers",
            "memories",
            "plugins",
            "scheduled_tasks",
            "saved_artifacts",
            "project_files",
        ];
        let mut map = Map::new();
        for t in tables {
            let n: i64 = if table_exists(conn, t)? {
                conn.query_row(&format!("SELECT COUNT(*) FROM \"{t}\""), [], |r| r.get(0)).unwrap_or(0)
            } else {
                0
            };
            map.insert(t.to_string(), json!(n));
        }
        Ok(Value::Object(map))
    })?;
    Ok(Json(json!({
        "version": APP_VERSION,
        "app_version": APP_VERSION,
        "os": std::env::consts::OS,
        "arch": std::env::consts::ARCH,
        "data_dir": data_dir.to_string_lossy(),
        "db_path": db_path.to_string_lossy(),
        "db_size_bytes": db_size,
        "db_size": db_size,
        "data_dir_size_bytes": data_size,
        "storage_size": data_size,
        "counts": counts,
        "logs": collect_logs(&data_dir),
        "checked_at": now(),
    })))
}

async fn clear_cache(State(state): State<AppState>, Json(body): Json<Value>) -> ApiResult<Json<Value>> {
    if !body.get("confirm").and_then(|v| v.as_bool()).unwrap_or(false) {
        return Err(ApiError::bad("confirm: true is required to clear cache"));
    }
    let mut freed = 0u64;
    let mut cleared: Vec<String> = Vec::new();
    for name in ["cache", "previews", "tmp"] {
        let p = state.db.data_dir.join(name);
        if p.exists() {
            let mut budget = 50_000usize;
            freed += dir_size(&p, &mut budget);
            if std::fs::remove_dir_all(&p).is_ok() {
                cleared.push(name.to_string());
            }
        }
    }
    Ok(Json(json!({"ok": true, "freed_bytes": freed, "freed": freed, "cleared": cleared})))
}

async fn reset_app_data(State(state): State<AppState>, Json(body): Json<Value>) -> ApiResult<Json<Value>> {
    if !body.get("confirm").and_then(|v| v.as_bool()).unwrap_or(false) {
        return Err(ApiError::bad("confirm: true is required to reset app data"));
    }
    let keep_account = body.get("keep_account").and_then(|v| v.as_bool()).unwrap_or(true);
    let data_dir = state.db.data_dir.clone();
    let db_path = data_dir.join("claude-clone.db");
    let backups = data_dir.join("backups");
    let _ = std::fs::create_dir_all(&backups);
    let backup_path = backups.join(format!("backup-{}.db", chrono::Utc::now().format("%Y%m%d-%H%M%S")));
    let _ = std::fs::copy(&db_path, &backup_path);

    let cleared = state.db.with_conn(|conn| {
        let mut map = Map::new();
        let full_clear = [
            "conversations",
            "messages",
            "projects",
            "project_files",
            "memories",
            "saved_artifacts",
            "scheduled_tasks",
            "scheduled_runs",
            "notifications",
            "shared_conversations",
            "message_feedback",
            "usage_events",
            "settings",
        ];
        for table in full_clear {
            if table_exists(conn, table)? {
                let n = conn.execute(&format!("DELETE FROM \"{table}\""), []).unwrap_or(0);
                map.insert(table.to_string(), json!(n));
            }
        }
        if table_exists(conn, "skills")? {
            let n = conn.execute("DELETE FROM skills", []).unwrap_or(0);
            map.insert("skills".into(), json!(n));
        }
        if table_exists(conn, "plugins")? {
            let n = conn.execute("DELETE FROM plugins WHERE installed = 1", []).unwrap_or(0);
            map.insert("plugins".into(), json!(n));
        }
        if table_exists(conn, "styles")? {
            let n = conn.execute("DELETE FROM styles WHERE builtin = 0", []).unwrap_or(0);
            map.insert("styles".into(), json!(n));
        }
        if !keep_account && table_exists(conn, "account")? {
            let n = conn.execute("DELETE FROM account", []).unwrap_or(0);
            map.insert("account".into(), json!(n));
        }
        Ok(Value::Object(map))
    })?;
    let _ = crate::seed::seed_all(&state.db);
    ensure_schema(&state.db)?;
    Ok(Json(json!({
        "ok": true,
        "backup_path": backup_path.to_string_lossy(),
        "cleared_tables": cleared,
        "cleared": cleared,
        "kept_account": keep_account,
    })))
}

async fn check_updates(State(state): State<AppState>) -> ApiResult<Json<Value>> {
    let settings = state.db.get_settings()?;
    Ok(Json(json!({
        "current_version": APP_VERSION,
        "current": APP_VERSION,
        "latest_version": APP_VERSION,
        "latest": APP_VERSION,
        "update_available": false,
        "available": false,
        "channel": settings.update_channel,
        "auto_update_enabled": settings.auto_update,
        "checked_at": now(),
        "changelog": [
            "Multi-provider chat with Anthropic, OpenAI-compatible and Responses API endpoints.",
            "MCP connectors, plugins/extensions, skills, projects and scheduled tasks.",
            "Computer use, browser automation, device/simulator tools and voice controls.",
            "Workspace git, diff, terminal, previews and project knowledge files."
        ],
        "url": "",
    })))
}

// ---------------------------------------------------------------------------
// Voice, remote control, enterprise policy, notifications
// ---------------------------------------------------------------------------

async fn voice_speak(Json(body): Json<Value>) -> ApiResult<Json<Value>> {
    let text = body.get("text").and_then(|v| v.as_str()).unwrap_or("");
    if text.trim().is_empty() {
        return Err(ApiError::bad("text is required"));
    }
    if text.chars().count() > 20_000 {
        return Err(ApiError::bad("text is too long (max 20,000 characters)"));
    }
    let text = text.to_string();
    #[cfg(target_os = "windows")]
    {
        let mut cmd = std::process::Command::new("powershell");
        cmd.args([
            "-NoProfile",
            "-NonInteractive",
            "-Command",
            "Add-Type -AssemblyName System.Speech; $s = New-Object System.Speech.Synthesis.SpeechSynthesizer; $s.Speak([Console]::In.ReadToEnd())",
        ]);
        cmd.stdin(std::process::Stdio::piped()).stdout(std::process::Stdio::null()).stderr(std::process::Stdio::null());
        match cmd.spawn() {
            Ok(mut child) => {
                if let Some(mut stdin) = child.stdin.take() {
                    let _ = stdin.write_all(text.as_bytes());
                }
                std::thread::spawn(move || {
                    let _ = child.wait();
                });
                return Ok(Json(json!({"ok": true, "engine": "sapi", "spawned": true})));
            }
            Err(e) => return Ok(Json(json!({"ok": false, "engine": "none", "spawned": false, "error": format!("Could not start speech engine: {e}")}))),
        }
    }
    #[cfg(target_os = "macos")]
    {
        match std::process::Command::new("say").arg(&text).stdout(std::process::Stdio::null()).stderr(std::process::Stdio::null()).spawn() {
            Ok(mut child) => {
                std::thread::spawn(move || { let _ = child.wait(); });
                return Ok(Json(json!({"ok": true, "engine": "say", "spawned": true})));
            }
            Err(e) => return Ok(Json(json!({"ok": false, "engine": "none", "spawned": false, "error": format!("say not available: {e}")}))),
        }
    }
    #[cfg(all(unix, not(target_os = "macos")))]
    {
        for engine in ["spd-say", "espeak", "espeak-ng"] {
            let mut cmd = std::process::Command::new(engine);
            cmd.arg(&text).stdout(std::process::Stdio::null()).stderr(std::process::Stdio::null());
            if let Ok(mut child) = cmd.spawn() {
                std::thread::spawn(move || { let _ = child.wait(); });
                return Ok(Json(json!({"ok": true, "engine": engine, "spawned": true})));
            }
        }
        return Ok(Json(json!({"ok": false, "engine": "none", "spawned": false, "error": "No speech engine found (install spd-say or espeak)"})));
    }
    #[allow(unreachable_code)]
    Ok(Json(json!({"ok": false, "engine": "none", "spawned": false, "error": "No TTS engine available on this platform"})))
}

async fn voice_listen(Json(body): Json<Value>) -> ApiResult<Json<Value>> {
    let seconds = body.get("seconds").and_then(|v| v.as_u64()).unwrap_or(6).clamp(1, 30);
    #[cfg(target_os = "windows")]
    {
        let script = format!(
            "Add-Type -AssemblyName System.Speech; $r = New-Object System.Speech.Recognition.SpeechRecognitionEngine; $r.LoadGrammar((New-Object System.Speech.Recognition.DictationGrammar)); $r.SetInputToDefaultAudioDevice(); $res = $r.Recognize([TimeSpan]::FromSeconds({seconds})); if ($res) {{ [Console]::Out.Write($res.Text) }}"
        );
        let fut = tokio::process::Command::new("powershell")
            .args(["-NoProfile", "-NonInteractive", "-Command", &script])
            .output();
        match tokio::time::timeout(Duration::from_secs(seconds as u64 + 15), fut).await {
            Ok(Ok(out)) if out.status.success() => {
                let text = String::from_utf8_lossy(&out.stdout).trim().to_string();
                if text.is_empty() {
                    Ok(Json(json!({"ok": false, "text": "", "error": "No speech detected"})))
                } else {
                    Ok(Json(json!({"ok": true, "text": text})))
                }
            }
            Ok(Ok(out)) => Ok(Json(json!({"ok": false, "text": "", "error": String::from_utf8_lossy(&out.stderr).trim().to_string()}))),
            Ok(Err(e)) => Ok(Json(json!({"ok": false, "text": "", "error": format!("Speech recognition failed: {e}")}))),
            Err(_) => Ok(Json(json!({"ok": false, "text": "", "error": "Speech recognition timed out"}))),
        }
    }
    #[cfg(not(target_os = "windows"))]
    {
        let _ = seconds;
        Ok(Json(json!({
            "ok": false,
            "text": "",
            "error": "Speech recognition requires an OS engine (Windows System.Speech or an external STT service)"
        })))
    }
}

fn load_remote_state(conn: &Connection) -> anyhow::Result<Value> {
    let raw: Option<String> = conn.query_row("SELECT json FROM remote_state WHERE id = 1", [], |r| r.get(0)).optional()?;
    let mut v = raw.and_then(|s| serde_json::from_str::<Value>(&s).ok()).unwrap_or_else(|| json!({}));
    if v.get("pairing_code").and_then(|c| c.as_str()).unwrap_or("").is_empty() {
        if let Some(obj) = v.as_object_mut() {
            obj.insert("pairing_code".into(), json!(gen_pairing_code()));
            obj.insert("created_at".into(), json!(now()));
        }
    }
    Ok(v)
}

fn remote_payload(settings: &crate::models::AppSettings, conn: &Connection) -> anyhow::Result<Value> {
    let remote = load_remote_state(conn)?;
    let code = remote.get("pairing_code").and_then(|v| v.as_str()).unwrap_or("").to_string();
    let host = std::env::var("COMPUTERNAME").or_else(|_| std::env::var("HOSTNAME")).unwrap_or_else(|_| "localhost".into());
    Ok(json!({
        "enabled": settings.remote_control_enabled,
        "pairing_enabled": settings.remote_control_enabled,
        "pairing_code": code,
        "code": code,
        "host": host,
        "port": DEFAULT_PORT,
        "url": format!("http://{host}:{DEFAULT_PORT}"),
        "connected_devices": remote.get("connected_devices").cloned().unwrap_or_else(|| json!([])),
        "note": "Allow pairing with the Claude mobile app or another device on your network. Keep the pairing code private.",
        "status": if settings.remote_control_enabled { "Enabled" } else { "Disabled" },
    }))
}

async fn remote_status(State(state): State<AppState>) -> ApiResult<Json<Value>> {
    ensure_schema(&state.db)?;
    let settings = state.db.get_settings()?;
    let payload = state.db.with_conn(|conn| remote_payload(&settings, conn))?;
    Ok(Json(payload))
}

async fn remote_pair(State(state): State<AppState>, Json(body): Json<Value>) -> ApiResult<Json<Value>> {
    ensure_schema(&state.db)?;
    let mut settings = state.db.get_settings()?;
    let regenerate = body.get("regenerate").and_then(|v| v.as_bool()).unwrap_or(false);
    if let Some(en) = body.get("enabled").and_then(|v| v.as_bool()) {
        settings.remote_control_enabled = en;
        state.db.save_settings(&settings)?;
    }
    let payload = state.db.with_conn(|conn| {
        let mut remote = load_remote_state(conn)?;
        if regenerate {
            if let Some(obj) = remote.as_object_mut() {
                obj.insert("pairing_code".into(), json!(gen_pairing_code()));
                obj.insert("created_at".into(), json!(now()));
            }
            conn.execute("INSERT INTO remote_state (id, json) VALUES (1, ?1) ON CONFLICT(id) DO UPDATE SET json = excluded.json", params![remote.to_string()])?;
        } else if conn.query_row("SELECT 1 FROM remote_state WHERE id=1", [], |_| Ok(())).optional()?.is_none() {
            conn.execute("INSERT INTO remote_state (id, json) VALUES (1, ?1)", params![remote.to_string()])?;
        }
        remote_payload(&settings, conn)
    })?;
    Ok(Json(payload))
}

async fn enterprise_policy(State(state): State<AppState>) -> ApiResult<Json<Value>> {
    ensure_schema(&state.db)?;
    let settings = state.db.get_settings()?;
    let acc = state.db.with_conn(|conn| load_account(conn))?;
    let policies = template_policy_values(&settings);
    let organization = acc.get("organization").and_then(|v| v.as_str()).unwrap_or("").to_string();
    let managed = std::env::var("CLAUDE_CLONE_MANAGED").map(|v| v == "1" || v.eq_ignore_ascii_case("true")).unwrap_or(false);
    Ok(Json(json!({
        "managed": managed,
        "is_managed": managed,
        "organization": organization,
        "schema_version": 1,
        "policies": policies.clone(),
        "policy": policies,
        "schema": {
            "disableAutoUpdates": {"type": "boolean", "default": false},
            "allowWebSearch": {"type": "boolean", "default": true},
            "allowDeepResearch": {"type": "boolean", "default": true},
            "allowComputerUse": {"type": "boolean", "default": false},
            "allowTelemetry": {"type": "boolean", "default": false},
            "allowRemoteControl": {"type": "boolean", "default": false},
            "codeModeEnabled": {"type": "boolean", "default": false},
            "defaultModel": {"type": "string", "default": ""},
            "allowedMcpServers": {"type": "array", "default": []},
        },
        "templates": ["json", "admx", "plist"],
        "note": "Local device is not enrolled in an MDM or Group Policy service. Export a configuration template to distribute policies.",
    })))
}

fn notification_from_row(r: &Row) -> rusqlite::Result<Value> {
    Ok(json!({
        "id": r.get::<_, String>(0)?,
        "title": r.get::<_, String>(1)?,
        "body": r.get::<_, String>(2)?,
        "kind": r.get::<_, String>(3)?,
        "read": r.get::<_, i64>(4)? != 0,
        "created_at": r.get::<_, String>(5)?,
    }))
}

/// Add a notification (used by background features).
pub fn add_notification(db: &Db, title: &str, body: &str, kind: &str) {
    let _ = ensure_schema(db);
    let id = new_id("ntf");
    let _ = db.with_conn(|conn| {
        conn.execute(
            "INSERT OR IGNORE INTO notifications (id, title, body, kind, read, created_at) VALUES (?1,?2,?3,?4,0,?5)",
            params![id, title, body, kind, now()],
        )?;
        Ok(())
    });
}

async fn list_notifications(State(state): State<AppState>) -> ApiResult<Json<Value>> {
    ensure_schema(&state.db)?;
    let items = state.db.with_conn(|conn| {
        let mut stmt = conn.prepare("SELECT id,title,body,kind,read,created_at FROM notifications ORDER BY created_at DESC LIMIT 200")?;
        let rows = stmt.query_map([], notification_from_row)?;
        Ok(rows.filter_map(|r| r.ok()).collect::<Vec<_>>())
    })?;
    Ok(Json(Value::Array(items)))
}

async fn create_notification(State(state): State<AppState>, Json(body): Json<Value>) -> ApiResult<Json<Value>> {
    ensure_schema(&state.db)?;
    let title = body.get("title").and_then(|v| v.as_str()).unwrap_or("Notification").trim().to_string();
    let body_text = body.get("body").and_then(|v| v.as_str()).unwrap_or("").to_string();
    let kind = body.get("kind").and_then(|v| v.as_str()).unwrap_or("info").to_string();
    let id = new_id("ntf");
    let ts = now();
    state.db.with_conn(|conn| {
        conn.execute(
            "INSERT INTO notifications (id,title,body,kind,read,created_at) VALUES (?1,?2,?3,?4,0,?5)",
            params![id, title, body_text, kind, ts],
        )?;
        Ok(())
    })?;
    Ok(Json(json!({"id": id, "title": title, "body": body_text, "kind": kind, "read": false, "created_at": ts})))
}

async fn read_notification(State(state): State<AppState>, AxPath(id): AxPath<String>) -> ApiResult<Json<Value>> {
    ensure_schema(&state.db)?;
    state.db.with_conn(|conn| {
        conn.execute("UPDATE notifications SET read = 1 WHERE id = ?1", params![id])?;
        Ok(())
    })?;
    Ok(Json(json!({"ok": true, "id": id})))
}

async fn read_all_notifications(State(state): State<AppState>) -> ApiResult<Json<Value>> {
    ensure_schema(&state.db)?;
    let n = state.db.with_conn(|conn| {
        let n = conn.execute("UPDATE notifications SET read = 1 WHERE read = 0", [])?;
        Ok(n)
    })?;
    Ok(Json(json!({"ok": true, "updated": n})))
}

async fn delete_notification(State(state): State<AppState>, AxPath(id): AxPath<String>) -> ApiResult<Json<Value>> {
    ensure_schema(&state.db)?;
    state.db.with_conn(|conn| {
        conn.execute("DELETE FROM notifications WHERE id = ?1", params![id])?;
        Ok(())
    })?;
    Ok(Json(json!({"ok": true})))
}

async fn clear_notifications(State(state): State<AppState>) -> ApiResult<Json<Value>> {
    ensure_schema(&state.db)?;
    let n = state.db.with_conn(|conn| {
        let n = conn.execute("DELETE FROM notifications", [])?;
        Ok(n)
    })?;
    Ok(Json(json!({"ok": true, "deleted": n})))
}

