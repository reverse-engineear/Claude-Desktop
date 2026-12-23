use crate::db::Db;
use crate::models::McpServer;
use anyhow::{anyhow, bail, Result};
use serde_json::{json, Value};
use sha2::{Digest, Sha256};
use std::collections::{HashMap, VecDeque};
use std::process::Stdio;
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::Arc;
use std::time::Duration;
use tokio::io::{AsyncBufReadExt, AsyncWriteExt, BufReader};
use tokio::process::{Child, ChildStdin, Command};
use tokio::sync::{oneshot, Mutex};
use tokio::time::timeout;

const CLIENT_PROTOCOL: &str = "2025-06-18";
const CLIENT_NAME: &str = "claude-desktop-clone";
const CLIENT_VERSION: &str = env!("CARGO_PKG_VERSION");

type Pending = Arc<Mutex<HashMap<u64, oneshot::Sender<std::result::Result<Value, String>>>>>;

struct StdioConn {
    stdin: Mutex<ChildStdin>,
    child: Mutex<Child>,
    pending: Pending,
    next_id: AtomicU64,
    stderr_tail: Arc<Mutex<VecDeque<String>>>,
}

struct HttpConn {
    client: reqwest::Client,
    url: String,
    headers: Vec<(String, String)>,
    session_id: Mutex<Option<String>>,
    next_id: AtomicU64,
}

#[derive(Clone)]
enum Conn {
    Stdio(Arc<StdioConn>),
    Http(Arc<HttpConn>),
}

impl Conn {
    async fn rpc(&self, method: &str, params: Value, notification: bool, wait: Duration) -> Result<Value> {
        match self {
            Conn::Stdio(s) => s.rpc(method, params, notification, wait).await,
            Conn::Http(h) => h.rpc(method, params, notification, wait).await,
        }
    }

    async fn close(&self) {
        if let Conn::Stdio(s) = self {
            let _ = s.child.lock().await.kill().await;
        }
    }
}

impl StdioConn {
    async fn write_message(&self, msg: &Value) -> Result<()> {
        let mut line = serde_json::to_string(msg)?;
        line.push('\n');
        let mut stdin = self.stdin.lock().await;
        stdin.write_all(line.as_bytes()).await?;
        stdin.flush().await?;
        Ok(())
    }

    async fn rpc(&self, method: &str, params: Value, notification: bool, wait: Duration) -> Result<Value> {
        let id = self.next_id.fetch_add(1, Ordering::SeqCst) + 1;
        if notification {
            self.write_message(&json!({"jsonrpc": "2.0", "method": method, "params": params})).await?;
            return Ok(Value::Null);
        }
        let (tx, rx) = oneshot::channel();
        self.pending.lock().await.insert(id, tx);
        let msg = json!({"jsonrpc": "2.0", "id": id, "method": method, "params": params});
        if let Err(e) = self.write_message(&msg).await {
            self.pending.lock().await.remove(&id);
            return Err(anyhow!("Failed to write to MCP server stdin: {e}"));
        }
        match timeout(wait, rx).await {
            Ok(Ok(Ok(v))) => Ok(v),
            Ok(Ok(Err(e))) => Err(anyhow!(e)),
            Ok(Err(_)) => Err(anyhow!("MCP server closed the connection before replying")),
            Err(_) => {
                self.pending.lock().await.remove(&id);
                let tail = self.stderr_tail.lock().await.iter().cloned().collect::<Vec<_>>().join(" | ");
                if tail.is_empty() {
                    Err(anyhow!("MCP request '{method}' timed out"))
                } else {
                    Err(anyhow!("MCP request '{method}' timed out. stderr: {tail}"))
                }
            }
        }
    }
}

fn parse_rpc_payload(value: Value) -> Option<(u64, std::result::Result<Value, String>)> {
    // Handles single responses and JSON-RPC batches.
    if let Some(arr) = value.as_array() {
        for v in arr {
            if let Some(r) = parse_rpc_payload(v.clone()) {
                return Some(r);
            }
        }
        return None;
    }
    let id = value.get("id")?.as_u64()?;
    if let Some(err) = value.get("error") {
        let message = err
            .get("message")
            .and_then(|m| m.as_str())
            .unwrap_or("MCP server returned an error")
            .to_string();
        return Some((id, Err(message)));
    }
    Some((id, Ok(value.get("result").cloned().unwrap_or(Value::Null))))
}

impl StdioConn {
    fn spawn_reader(stdout: tokio::process::ChildStdout, pending: Pending) {
        tokio::spawn(async move {
            let mut lines = BufReader::new(stdout).lines();
            while let Ok(Some(line)) = lines.next_line().await {
                let trimmed = line.trim();
                if trimmed.is_empty() {
                    continue;
                }
                let Ok(value) = serde_json::from_str::<Value>(trimmed) else {
                    eprintln!("[mcp stdio] non-JSON output: {}", &trimmed[..trimmed.len().min(200)]);
                    continue;
                };
                // A batch may contain several replies; deliver all of them.
                let items: Vec<Value> = match value {
                    Value::Array(a) => a,
                    other => vec![other],
                };
                for item in items {
                    if let Some((id, result)) = parse_rpc_payload(item) {
                        if let Some(tx) = pending.lock().await.remove(&id) {
                            let _ = tx.send(result);
                        }
                    }
                }
            }
            // Fail all in-flight requests so callers do not wait for their timeout.
            let mut map = pending.lock().await;
            for (_, tx) in map.drain() {
                let _ = tx.send(Err("MCP server process exited".into()));
            }
        });
    }
}

impl HttpConn {
    async fn rpc(&self, method: &str, params: Value, notification: bool, wait: Duration) -> Result<Value> {
        let id = self.next_id.fetch_add(1, Ordering::SeqCst) + 1;
        let body = if notification {
            json!({"jsonrpc": "2.0", "method": method, "params": params})
        } else {
            json!({"jsonrpc": "2.0", "id": id, "method": method, "params": params})
        };
        let mut req = self
            .client
            .post(&self.url)
            .header("Content-Type", "application/json")
            .header("Accept", "application/json, text/event-stream")
            .header("MCP-Protocol-Version", CLIENT_PROTOCOL)
            .json(&body);
        for (k, v) in &self.headers {
            req = req.header(k, v);
        }
        if let Some(session) = self.session_id.lock().await.clone() {
            req = req.header("Mcp-Session-Id", session);
        }
        let send_fut = async {
            let resp = req.send().await.map_err(|e| anyhow!("MCP HTTP request failed: {e}"))?;
            if let Some(sid) = resp.headers().get("mcp-session-id").and_then(|v| v.to_str().ok()) {
                *self.session_id.lock().await = Some(sid.to_string());
            }
            let status = resp.status();
            let content_type = resp
                .headers()
                .get("content-type")
                .and_then(|v| v.to_str().ok())
                .unwrap_or("")
                .to_lowercase();
            if notification {
                if status.is_success() {
                    return Ok(Value::Null);
                }
                let text = resp.text().await.unwrap_or_default();
                bail!("MCP HTTP notification failed ({status}): {}", text.chars().take(300).collect::<String>());
            }
            if content_type.contains("text/event-stream") {
                let text = resp.text().await.unwrap_or_default();
                for event in parse_sse_events(&text) {
                    if let Ok(v) = serde_json::from_str::<Value>(&event) {
                        let items: Vec<Value> = match v {
                            Value::Array(a) => a,
                            other => vec![other],
                        };
                        for item in items {
                            if let Some((rid, result)) = parse_rpc_payload(item) {
                                if rid == id {
                                    return result.map_err(|e| anyhow!(e));
                                }
                            }
                        }
                    }
                }
                bail!("MCP SSE response did not include a reply to request {id}");
            }
            let text = resp.text().await.unwrap_or_default();
            if !status.is_success() {
                bail!("MCP HTTP request failed ({status}): {}", text.chars().take(400).collect::<String>());
            }
            if text.trim().is_empty() {
                bail!("MCP server returned an empty response");
            }
            let value: Value = serde_json::from_str(&text).map_err(|e| anyhow!("Invalid MCP JSON response: {e}"))?;
            let items: Vec<Value> = match value {
                Value::Array(a) => a,
                other => vec![other],
            };
            for item in items {
                if let Some((rid, result)) = parse_rpc_payload(item) {
                    if rid == id {
                        return result.map_err(|e| anyhow!(e));
                    }
                }
            }
            bail!("MCP response did not include a reply to request {id}");
        };
        timeout(wait, send_fut)
            .await
            .map_err(|_| anyhow!("MCP request '{method}' timed out"))?
    }
}

fn parse_sse_events(text: &str) -> Vec<String> {
    let mut events = Vec::new();
    let mut data = Vec::new();
    for line in text.lines().chain(std::iter::once("")) {
        if line.trim().is_empty() {
            if !data.is_empty() {
                events.push(data.join("\n"));
                data.clear();
            }
            continue;
        }
        if let Some(rest) = line.strip_prefix("data:") {
            data.push(rest.trim_start().to_string());
        }
    }
    events
}

#[derive(Clone, Debug)]
pub struct ToolBinding {
    pub server_id: String,
    pub server_name: String,
    pub tool_name: String,
    pub exposed_name: String,
    pub description: String,
    pub input_schema: Value,
}

#[derive(Clone)]
pub struct McpManager {
    db: Db,
    conns: Arc<Mutex<HashMap<String, Conn>>>,
}

impl McpManager {
    pub fn new(db: Db) -> Self {
        Self {
            db,
            conns: Arc::new(Mutex::new(HashMap::new())),
        }
    }

    pub async fn connect(&self, server: &McpServer) -> Result<Value> {
        // Tear down any previous connection for this server.
        self.drop_conn(&server.id).await;

        let conn = match server.transport.as_str() {
            "stdio" => self.spawn_stdio(server).await?,
            "http" | "sse" | "streamable_http" => self.spawn_http(server).await?,
            other => bail!("Unsupported MCP transport: {other}"),
        };

        let init = conn
            .rpc(
                "initialize",
                json!({
                    "protocolVersion": CLIENT_PROTOCOL,
                    "capabilities": {"roots": {"listChanged": false}, "sampling": {}},
                    "clientInfo": {"name": CLIENT_NAME, "version": CLIENT_VERSION}
                }),
                false,
                Duration::from_secs(45),
            )
            .await?;
        let _ = conn.rpc("notifications/initialized", json!({}), true, Duration::from_secs(10)).await;

        let tools = list_all(&conn, "tools/list", "tools", 100).await.unwrap_or_default();
        let resources = list_all(&conn, "resources/list", "resources", 20).await.unwrap_or_default();
        let prompts = list_all(&conn, "prompts/list", "prompts", 20).await.unwrap_or_default();

        self.conns.lock().await.insert(server.id.clone(), conn);
        let protocol = init.get("protocolVersion").and_then(|v| v.as_str()).unwrap_or(CLIENT_PROTOCOL).to_string();
        self.db.set_mcp_runtime(
            &server.id,
            "connected",
            None,
            &tools,
            &resources,
            &prompts,
            Some(&init),
            Some(&protocol),
        )?;
        Ok(init)
    }

    async fn spawn_stdio(&self, server: &McpServer) -> Result<Conn> {
        if server.command.trim().is_empty() {
            bail!("No command configured for this stdio MCP server");
        }
        let mut cmd = Command::new(&server.command);
        cmd.args(&server.args)
            .stdin(Stdio::piped())
            .stdout(Stdio::piped())
            .stderr(Stdio::piped())
            .kill_on_drop(true);
        for (k, v) in &server.env {
            cmd.env(k, v);
        }
        let mut child = cmd
            .spawn()
            .map_err(|e| anyhow!("Could not start '{}': {e}", server.command))?;
        let stdin = child.stdin.take().ok_or_else(|| anyhow!("No stdin pipe"))?;
        let stdout = child.stdout.take().ok_or_else(|| anyhow!("No stdout pipe"))?;
        let stderr = child.stderr.take().ok_or_else(|| anyhow!("No stderr pipe"))?;
        let pending: Pending = Arc::new(Mutex::new(HashMap::new()));
        let stderr_tail = Arc::new(Mutex::new(VecDeque::<String>::new()));
        let tail_clone = stderr_tail.clone();
        let name = server.name.clone();
        tokio::spawn(async move {
            let mut lines = BufReader::new(stderr).lines();
            while let Ok(Some(line)) = lines.next_line().await {
                tracing::debug!(target: "mcp::stderr", server = %name, "{}", line);
                let mut q = tail_clone.lock().await;
                q.push_back(line.chars().take(300).collect());
                while q.len() > 6 {
                    q.pop_front();
                }
            }
        });
        StdioConn::spawn_reader(stdout, pending.clone());
        Ok(Conn::Stdio(Arc::new(StdioConn {
            stdin: Mutex::new(stdin),
            child: Mutex::new(child),
            pending,
            next_id: AtomicU64::new(0),
            stderr_tail,
        })))
    }

    async fn spawn_http(&self, server: &McpServer) -> Result<Conn> {
        if server.url.trim().is_empty() {
            bail!("No URL configured for this HTTP MCP server");
        }
        let client = reqwest::Client::builder()
            .connect_timeout(Duration::from_secs(15))
            .timeout(Duration::from_secs(180))
            .user_agent(format!("claude-desktop-clone/{CLIENT_VERSION}"))
            .build()?;
        let headers = server
            .headers
            .iter()
            .filter(|(k, v)| !k.trim().is_empty() && !v.trim().is_empty())
            .map(|(k, v)| (k.clone(), v.clone()))
            .collect();
        Ok(Conn::Http(Arc::new(HttpConn {
            client,
            url: server.url.clone(),
            headers,
            session_id: Mutex::new(None),
            next_id: AtomicU64::new(0),
        })))
    }

    async fn drop_conn(&self, id: &str) {
        if let Some(conn) = self.conns.lock().await.remove(id) {
            conn.close().await;
        }
    }

    pub async fn disconnect(&self, id: &str) -> Result<()> {
        self.drop_conn(id).await;
        self.db.set_mcp_runtime(id, "disconnected", None, &[], &[], &[], None, None)?;
        Ok(())
    }

    pub async fn remove(&self, id: &str) {
        self.drop_conn(id).await;
    }

    pub async fn refresh(&self, id: &str) -> Result<()> {
        let server = self.db.get_mcp(id)?.ok_or_else(|| anyhow!("MCP server not found"))?;
        self.drop_conn(id).await;
        match self.connect(&server).await {
            Ok(_) => Ok(()),
            Err(e) => {
                let msg = format!("{e:#}");
                self.db.set_mcp_runtime(id, "error", Some(&msg), &[], &[], &[], None, None)?;
                Err(anyhow!(msg))
            }
        }
    }

    pub async fn ensure_connected(&self, id: &str) -> Result<()> {
        if self.conns.lock().await.contains_key(id) {
            return Ok(());
        }
        let server = self.db.get_mcp(id)?.ok_or_else(|| anyhow!("MCP server not found"))?;
        if !server.enabled {
            bail!("MCP server '{}' is disabled", server.name);
        }
        match self.connect(&server).await {
            Ok(_) => Ok(()),
            Err(e) => {
                let msg = format!("{e:#}");
                let _ = self.db.set_mcp_runtime(id, "error", Some(&msg), &[], &[], &[], None, None);
                Err(anyhow!(msg))
            }
        }
    }

    /// Returns tools from all enabled (and optionally selected) servers. Servers that are not
    /// connected yet are connected lazily so that a freshly restarted backend still works.
    pub async fn tools_for_chat(&self, only: Option<&[String]>) -> Vec<ToolBinding> {
        let servers = match self.db.list_mcp() {
            Ok(s) => s,
            Err(_) => return vec![],
        };
        let mut out = Vec::new();
        for s in servers {
            if !s.enabled {
                continue;
            }
            if let Some(ids) = only {
                if !ids.is_empty() && !ids.iter().any(|x| x == &s.id) {
                    continue;
                }
            }
            if self.ensure_connected(&s.id).await.is_err() {
                continue;
            }
            let Some(tools) = self.server_tools(&s.id).await else {
                continue;
            };
            for t in tools {
                let Some(name) = t.get("name").and_then(|v| v.as_str()) else { continue };
                out.push(ToolBinding {
                    server_id: s.id.clone(),
                    server_name: s.name.clone(),
                    tool_name: name.to_string(),
                    exposed_name: exposed_tool_name(&s.name, name, &s.id),
                    description: t.get("description").and_then(|v| v.as_str()).unwrap_or("").to_string(),
                    input_schema: t.get("inputSchema").cloned().unwrap_or_else(|| json!({"type":"object","properties":{}})),
                });
            }
        }
        out
    }

    async fn server_tools(&self, id: &str) -> Option<Vec<Value>> {
        // The latest catalog is in the DB after connect/refresh; fall back to listing live.
        if let Ok(Some(server)) = self.db.get_mcp(id) {
            if !server.tools.is_empty() {
                return Some(server.tools);
            }
        }
        let conn = self.conns.lock().await.get(id).cloned()?;
        let res = conn.rpc("tools/list", json!({}), false, Duration::from_secs(30)).await.ok()?;
        Some(res.get("tools").and_then(|v| v.as_array()).cloned().unwrap_or_default())
    }

    pub async fn call_tool(&self, server_id: &str, tool: &str, arguments: Value) -> Result<Value> {
        self.ensure_connected(server_id).await?;
        let conn = self
            .conns
            .lock()
            .await
            .get(server_id)
            .cloned()
            .ok_or_else(|| anyhow!("MCP server is not connected"))?;
        let result = conn
            .rpc("tools/call", json!({"name": tool, "arguments": arguments}), false, Duration::from_secs(180))
            .await;
        if let Err(e) = &result {
            // A transport-level failure leaves the cached connection unusable; drop it.
            let msg = format!("{e:#}");
            if msg.contains("timed out") || msg.contains("closed") || msg.contains("exited") || msg.contains("Failed to write") {
                self.drop_conn(server_id).await;
                let _ = self.db.set_mcp_runtime(server_id, "error", Some(&msg), &[], &[], &[], None, None);
            }
        }
        result
    }

    pub async fn read_resource(&self, server_id: &str, uri: &str) -> Result<Value> {
        self.ensure_connected(server_id).await?;
        let conn = self
            .conns
            .lock()
            .await
            .get(server_id)
            .cloned()
            .ok_or_else(|| anyhow!("MCP server is not connected"))?;
        conn.rpc("resources/read", json!({"uri": uri}), false, Duration::from_secs(60)).await
    }

    pub async fn get_prompt(&self, server_id: &str, name: &str, arguments: Value) -> Result<Value> {
        self.ensure_connected(server_id).await?;
        let conn = self
            .conns
            .lock()
            .await
            .get(server_id)
            .cloned()
            .ok_or_else(|| anyhow!("MCP server is not connected"))?;
        conn.rpc("prompts/get", json!({"name": name, "arguments": arguments}), false, Duration::from_secs(60)).await
    }

    pub async fn connect_enabled_on_startup(&self) {
        let servers = self.db.list_mcp().unwrap_or_default();
        for s in servers.into_iter().filter(|s| s.enabled) {
            let mgr = self.clone();
            tokio::spawn(async move {
                // Startup failures are persisted so the UI can display them.
                let _ = mgr.refresh(&s.id).await;
            });
        }
    }

    pub async fn shutdown(&self) {
        let conns: Vec<Conn> = self.conns.lock().await.drain().map(|(_, c)| c).collect();
        for c in conns {
            c.close().await;
        }
    }
}

async fn list_all(conn: &Conn, method: &str, key: &str, max_pages: usize) -> Result<Vec<Value>> {
    let mut out = Vec::new();
    let mut cursor: Option<String> = None;
    for _ in 0..max_pages {
        let params = match &cursor {
            Some(c) => json!({"cursor": c}),
            None => json!({}),
        };
        let res = conn.rpc(method, params, false, Duration::from_secs(35)).await?;
        if let Some(arr) = res.get(key).and_then(|v| v.as_array()) {
            out.extend(arr.iter().cloned());
        }
        cursor = res.get("nextCursor").and_then(|v| v.as_str()).map(|s| s.to_string());
        if cursor.is_none() {
            break;
        }
    }
    Ok(out)
}

fn sanitize_tool_part(s: &str) -> String {
    s.chars()
        .map(|c| if c.is_ascii_alphanumeric() || c == '_' || c == '-' { c } else { '_' })
        .collect()
}

pub fn exposed_tool_name(server_name: &str, tool_name: &str, server_id: &str) -> String {
    let raw = format!("mcp__{}__{}", sanitize_tool_part(server_name), sanitize_tool_part(tool_name));
    if raw.len() <= 64 {
        return raw;
    }
    let mut hasher = Sha256::new();
    hasher.update(server_id.as_bytes());
    hasher.update(b":");
    hasher.update(tool_name.as_bytes());
    let digest = format!("{:x}", hasher.finalize());
    let prefix: String = raw.chars().take(55).collect();
    format!("{prefix}_{}", &digest[..8])
}
