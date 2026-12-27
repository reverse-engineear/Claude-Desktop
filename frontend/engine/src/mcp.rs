use crate::db::Db;
use crate::models::McpServer;
use anyhow::{anyhow, bail, Result};
use futures_util::StreamExt;
use serde_json::{json, Value};
use sha2::{Digest, Sha256};
use std::collections::{HashMap, VecDeque};
use std::path::Path;
use std::process::Stdio;
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{Arc, Mutex as StdMutex};
use std::time::Duration;
use tokio::io::{AsyncBufReadExt, AsyncWriteExt, BufReader};
use tokio::process::{Child, ChildStdin, Command};
use tokio::sync::{oneshot, Mutex};
use tokio::time::timeout;

const CLIENT_PROTOCOL: &str = "2025-06-18";
const CLIENT_NAME: &str = "claude-desktop-clone";
const CLIENT_VERSION: &str = env!("CARGO_PKG_VERSION");
const LOG_RING_MAX: usize = 200;

type Pending = Arc<Mutex<HashMap<u64, oneshot::Sender<std::result::Result<Value, String>>>>>;
type LogRing = Arc<StdMutex<HashMap<String, VecDeque<String>>>>;
type NotificationRing = Arc<StdMutex<HashMap<String, Vec<Value>>>>;

fn lock_ring<T>(m: &StdMutex<T>) -> std::sync::MutexGuard<'_, T> {
    m.lock().unwrap_or_else(|e| e.into_inner())
}

// ---------------------------------------------------------------------------
// In-memory per-server logs and notifications
// ---------------------------------------------------------------------------

fn push_log(logs: &LogRing, id: &str, line: impl Into<String>) {
    let line: String = line.into().chars().take(500).collect();
    let mut map = lock_ring(logs);
    let q = map.entry(id.to_string()).or_default();
    if q.len() >= LOG_RING_MAX {
        q.pop_front();
    }
    q.push_back(line);
}

fn push_notification(notifications: &NotificationRing, id: &str, raw: Value) {
    let mut map = lock_ring(notifications);
    let q = map.entry(id.to_string()).or_default();
    if q.len() >= LOG_RING_MAX {
        q.remove(0);
    }
    q.push(raw);
}

fn record_notification(
    notifications: &NotificationRing,
    logs: &LogRing,
    server_id: &str,
    method: &str,
    params: &Value,
    raw: &Value,
) {
    let summary = if params.is_null() {
        raw.to_string()
    } else {
        params.to_string()
    };
    let summary: String = summary.chars().take(300).collect();
    push_log(logs, server_id, format!("notification {method}: {summary}"));
    push_notification(notifications, server_id, raw.clone());
}

// ---------------------------------------------------------------------------
// Server-initiated JSON-RPC requests
// ---------------------------------------------------------------------------

fn configured_roots() -> Vec<String> {
    std::env::var("CLAUDE_CLONE_MCP_ROOTS")
        .ok()
        .map(|raw| {
            raw.split(';')
                .map(|s| s.trim().to_string())
                .filter(|s| !s.is_empty())
                .collect()
        })
        .unwrap_or_default()
}

fn file_uri_for_path(raw: &str) -> String {
    let p = raw.trim();
    if p.to_ascii_lowercase().starts_with("file://") {
        return p.to_string();
    }
    let normalized = p.replace('\\', "/");
    let encoded = normalized
        .replace('%', "%25")
        .replace(' ', "%20")
        .replace('#', "%23")
        .replace('?', "%3F");
    if encoded.starts_with('/') {
        format!("file://{encoded}")
    } else {
        format!("file:///{encoded}")
    }
}

fn server_request_response(id: Value, method: &str, _params: &Value) -> Value {
    match method {
        "ping" => json!({"jsonrpc": "2.0", "id": id, "result": {}}),
        "roots/list" => {
            let roots: Vec<Value> = configured_roots()
                .into_iter()
                .map(|p| {
                    let name = Path::new(&p)
                        .file_name()
                        .map(|n| n.to_string_lossy().to_string())
                        .filter(|s| !s.is_empty())
                        .unwrap_or_else(|| p.clone());
                    json!({"uri": file_uri_for_path(&p), "name": name})
                })
                .collect();
            json!({"jsonrpc": "2.0", "id": id, "result": {"roots": roots}})
        }
        "sampling/createMessage" => json!({
            "jsonrpc": "2.0",
            "id": id,
            "error": {"code": -32601, "message": "sampling not configured"}
        }),
        other => json!({
            "jsonrpc": "2.0",
            "id": id,
            "error": {"code": -32601, "message": format!("Method not found: {other}")}
        }),
    }
}

// ---------------------------------------------------------------------------
// SSE parsing
// ---------------------------------------------------------------------------

#[derive(Debug, Clone)]
struct SseEvent {
    event: Option<String>,
    data: String,
}

struct SseParser {
    buf: String,
    data_lines: Vec<String>,
    event: Option<String>,
}

impl SseParser {
    fn new() -> Self {
        Self {
            buf: String::new(),
            data_lines: Vec::new(),
            event: None,
        }
    }

    fn push_bytes(&mut self, bytes: &[u8]) -> Vec<SseEvent> {
        self.buf.push_str(&String::from_utf8_lossy(bytes));
        self.drain(false)
    }

    fn finish(&mut self) -> Vec<SseEvent> {
        self.drain(true)
    }

    fn drain(&mut self, eof: bool) -> Vec<SseEvent> {
        let mut events = Vec::new();
        while let Some(pos) = self.buf.find('\n') {
            let line = self.buf[..pos].trim_end_matches('\r').to_string();
            self.buf.drain(..=pos);
            self.process_line(&line, &mut events);
        }
        if eof {
            if !self.buf.is_empty() {
                let line = std::mem::take(&mut self.buf);
                let line = line.trim_end_matches('\r').to_string();
                self.process_line(&line, &mut events);
            }
            self.dispatch(&mut events);
        }
        events
    }

    fn process_line(&mut self, line: &str, events: &mut Vec<SseEvent>) {
        if line.is_empty() {
            self.dispatch(events);
            return;
        }
        if line.starts_with(':') {
            return;
        }
        let (field, value) = match line.find(':') {
            Some(idx) => (
                &line[..idx],
                line[idx + 1..].strip_prefix(' ').unwrap_or(&line[idx + 1..]),
            ),
            None => (line, ""),
        };
        match field {
            "data" => self.data_lines.push(value.to_string()),
            "event" => self.event = Some(value.to_string()),
            _ => {}
        }
    }

    fn dispatch(&mut self, events: &mut Vec<SseEvent>) {
        let event = self.event.take();
        if self.data_lines.is_empty() && event.is_none() {
            return;
        }
        let data = self.data_lines.join("\n");
        self.data_lines.clear();
        events.push(SseEvent { event, data });
    }
}

// ---------------------------------------------------------------------------
// Incoming JSON-RPC message classification
// ---------------------------------------------------------------------------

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
    if value.get("method").is_some() {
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

enum Incoming {
    Response(u64, std::result::Result<Value, String>),
    Request { id: Value, method: String, params: Value },
    Notification { method: String, params: Value },
    Ignore,
}

fn classify_incoming(item: &Value) -> Incoming {
    if let Some(method) = item.get("method").and_then(|m| m.as_str()) {
        let params = item.get("params").cloned().unwrap_or(Value::Null);
        if let Some(id) = item.get("id").filter(|v| !v.is_null()) {
            return Incoming::Request {
                id: id.clone(),
                method: method.to_string(),
                params,
            };
        }
        return Incoming::Notification {
            method: method.to_string(),
            params,
        };
    }
    if let Some((id, result)) = parse_rpc_payload(item.clone()) {
        return Incoming::Response(id, result);
    }
    Incoming::Ignore
}

fn http_error_message(
    status: reqwest::StatusCode,
    www_authenticate: Option<&str>,
    body: &str,
    server_name: &str,
) -> String {
    let excerpt: String = body.trim().chars().take(400).collect();
    if status == reqwest::StatusCode::UNAUTHORIZED {
        let hint = www_authenticate
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .map(|s| format!(" (WWW-Authenticate: {})", s.chars().take(240).collect::<String>()))
            .unwrap_or_default();
        let detail = if excerpt.is_empty() {
            String::new()
        } else {
            format!(" Response: {excerpt}")
        };
        return format!("OAuth sign-in required for MCP server '{server_name}': HTTP 401{hint}.{detail}");
    }
    if excerpt.is_empty() {
        format!(
            "MCP HTTP request failed ({}) for MCP server '{server_name}'",
            status.as_u16()
        )
    } else {
        format!(
            "MCP HTTP request failed ({}) for MCP server '{server_name}': {excerpt}",
            status.as_u16()
        )
    }
}

// ---------------------------------------------------------------------------
// Transports
// ---------------------------------------------------------------------------

struct StdioConn {
    stdin: Arc<Mutex<ChildStdin>>,
    child: Mutex<Child>,
    pending: Pending,
    next_id: AtomicU64,
    stderr_tail: Arc<Mutex<VecDeque<String>>>,
}

struct LegacySse {
    pending: Pending,
    abort: StdMutex<Option<tokio::task::AbortHandle>>,
}

struct HttpConn {
    client: reqwest::Client,
    /// POST endpoint (the original URL for streamable HTTP, or the resolved
    /// message endpoint discovered during the legacy SSE handshake).
    url: String,
    original_url: String,
    server_id: String,
    server_name: String,
    headers: Vec<(String, String)>,
    session_id: Arc<Mutex<Option<String>>>,
    next_id: AtomicU64,
    legacy: Option<LegacySse>,
    logs: LogRing,
    notifications: NotificationRing,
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
        match self {
            Conn::Stdio(s) => {
                let _ = s.child.lock().await.kill().await;
            }
            Conn::Http(h) => h.close().await,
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

    fn spawn_reader(
        server_id: String,
        stdout: tokio::process::ChildStdout,
        stdin: Arc<Mutex<ChildStdin>>,
        pending: Pending,
        logs: LogRing,
        notifications: NotificationRing,
    ) {
        tokio::spawn(async move {
            let mut lines = BufReader::new(stdout).lines();
            while let Ok(Some(line)) = lines.next_line().await {
                let trimmed = line.trim();
                if trimmed.is_empty() {
                    continue;
                }
                let Ok(value) = serde_json::from_str::<Value>(trimmed) else {
                    let clipped: String = trimmed.chars().take(200).collect();
                    eprintln!("[mcp stdio] non-JSON output: {clipped}");
                    push_log(&logs, &server_id, format!("non-JSON output: {clipped}"));
                    continue;
                };
                // A batch may contain several messages; handle all of them.
                let items: Vec<Value> = match value {
                    Value::Array(a) => a,
                    other => vec![other],
                };
                for item in items {
                    match classify_incoming(&item) {
                        Incoming::Response(id, result) => {
                            if let Some(tx) = pending.lock().await.remove(&id) {
                                let _ = tx.send(result);
                            }
                        }
                        Incoming::Request { id, method, params } => {
                            push_log(&logs, &server_id, format!("server request: {method}"));
                            let response = server_request_response(id, &method, &params);
                            let Ok(mut encoded) = serde_json::to_string(&response) else {
                                continue;
                            };
                            encoded.push('\n');
                            let write_res: std::io::Result<()> = async {
                                let mut guard = stdin.lock().await;
                                guard.write_all(encoded.as_bytes()).await?;
                                guard.flush().await
                            }
                            .await;
                            if let Err(e) = write_res {
                                push_log(
                                    &logs,
                                    &server_id,
                                    format!("failed to answer server request '{method}': {e}"),
                                );
                            }
                        }
                        Incoming::Notification { method, params } => {
                            record_notification(&notifications, &logs, &server_id, &method, &params, &item);
                        }
                        Incoming::Ignore => {
                            let raw: String = item.to_string().chars().take(200).collect();
                            push_log(&logs, &server_id, format!("unhandled message: {raw}"));
                        }
                    }
                }
            }
            push_log(&logs, &server_id, "stdio reader closed");
            // Fail all in-flight requests so callers do not wait for their timeout.
            let mut map = pending.lock().await;
            for (_, tx) in map.drain() {
                let _ = tx.send(Err("MCP server process exited".into()));
            }
        });
    }
}

fn resolve_endpoint_url(base: &str, endpoint: &str) -> String {
    let ep = endpoint.trim();
    if ep.starts_with("http://") || ep.starts_with("https://") {
        return ep.to_string();
    }
    if let Ok(url) = reqwest::Url::parse(base) {
        if let Ok(joined) = url.join(ep) {
            return joined.to_string();
        }
    }
    if let Some(scheme_end) = base.find("://") {
        let after = &base[scheme_end + 3..];
        let host_end = after.find('/').map(|i| scheme_end + 3 + i).unwrap_or(base.len());
        let suffix = if ep.starts_with('/') {
            ep.to_string()
        } else {
            format!("/{ep}")
        };
        return format!("{}{}", &base[..host_end], suffix);
    }
    ep.to_string()
}

async fn post_legacy_fire(
    client: &reqwest::Client,
    url: &str,
    headers: &[(String, String)],
    session: Option<&str>,
    body: &Value,
) -> Result<()> {
    let mut req = client
        .post(url)
        .header("Content-Type", "application/json")
        .header("Accept", "application/json, text/event-stream")
        .header("MCP-Protocol-Version", CLIENT_PROTOCOL)
        .json(body);
    for (k, v) in headers {
        req = req.header(k, v);
    }
    if let Some(s) = session {
        req = req.header("Mcp-Session-Id", s);
    }
    let resp = req.send().await.map_err(|e| anyhow!("MCP HTTP request failed: {e}"))?;
    let status = resp.status();
    if !status.is_success() {
        let text = resp.text().await.unwrap_or_default();
        bail!(
            "MCP HTTP POST failed ({}): {}",
            status.as_u16(),
            text.chars().take(300).collect::<String>()
        );
    }
    Ok(())
}

#[allow(clippy::too_many_arguments)]
async fn handle_legacy_sse_event(
    event: SseEvent,
    endpoint_tx: &mut Option<oneshot::Sender<Option<String>>>,
    post_url: &mut Option<String>,
    base_url: &str,
    client: &reqwest::Client,
    headers: &[(String, String)],
    session_id: &Arc<Mutex<Option<String>>>,
    pending: &Pending,
    server_id: &str,
    logs: &LogRing,
    notifications: &NotificationRing,
) {
    let event_name = event.event.as_deref().unwrap_or("").trim().to_ascii_lowercase();
    let data = event.data.trim();
    if event_name == "endpoint" {
        if data.is_empty() {
            return;
        }
        let resolved = resolve_endpoint_url(base_url, data);
        push_log(logs, server_id, format!("legacy SSE endpoint: {resolved}"));
        *post_url = Some(resolved.clone());
        if let Some(tx) = endpoint_tx.take() {
            let _ = tx.send(Some(resolved));
        }
        return;
    }
    if data.is_empty() || data == "[DONE]" || event_name == "ping" {
        return;
    }
    let value: Value = match serde_json::from_str::<Value>(data) {
        Ok(v) => v,
        Err(_) => {
            // Some legacy servers send the endpoint URL as plain data without an event name.
            if endpoint_tx.is_some()
                && post_url.is_none()
                && (data.starts_with('/') || data.starts_with("http"))
            {
                let resolved = resolve_endpoint_url(base_url, data);
                push_log(logs, server_id, format!("legacy SSE endpoint (implicit): {resolved}"));
                *post_url = Some(resolved.clone());
                if let Some(tx) = endpoint_tx.take() {
                    let _ = tx.send(Some(resolved));
                }
            }
            return;
        }
    };
    let items: Vec<Value> = match value {
        Value::Array(a) => a,
        other => vec![other],
    };
    for item in items {
        match classify_incoming(&item) {
            Incoming::Response(id, result) => {
                if let Some(tx) = pending.lock().await.remove(&id) {
                    let _ = tx.send(result);
                }
            }
            Incoming::Request { id, method, params } => {
                push_log(logs, server_id, format!("server request over legacy SSE: {method}"));
                let response = server_request_response(id, &method, &params);
                if let Some(url) = post_url.as_deref() {
                    let session = session_id.lock().await.clone();
                    let fut = post_legacy_fire(client, url, headers, session.as_deref(), &response);
                    match timeout(Duration::from_secs(10), fut).await {
                        Ok(Ok(())) => {}
                        Ok(Err(e)) => push_log(
                            logs,
                            server_id,
                            format!("failed to answer server request '{method}': {e:#}"),
                        ),
                        Err(_) => push_log(
                            logs,
                            server_id,
                            format!("timed out answering server request '{method}'"),
                        ),
                    }
                } else {
                    push_log(
                        logs,
                        server_id,
                        format!("cannot answer server request '{method}': SSE endpoint not established yet"),
                    );
                }
            }
            Incoming::Notification { method, params } => {
                record_notification(notifications, logs, server_id, &method, &params, &item);
            }
            Incoming::Ignore => {}
        }
    }
}

async fn try_legacy_sse(
    client: &reqwest::Client,
    original_url: &str,
    headers: &[(String, String)],
    server_id: &str,
    server_name: &str,
    logs: &LogRing,
    notifications: &NotificationRing,
    session_id: &Arc<Mutex<Option<String>>>,
) -> Result<Option<HttpConn>> {
    // A dedicated client without a total-request timeout so the long-lived SSE
    // GET stream is not cut off after the normal request timeout.
    let sse_client = reqwest::Client::builder()
        .connect_timeout(Duration::from_secs(15))
        .user_agent(format!("claude-desktop-clone/{CLIENT_VERSION}"))
        .build()?;

    let mut req = sse_client
        .get(original_url)
        .header("Accept", "text/event-stream")
        .header("Cache-Control", "no-cache")
        .header("MCP-Protocol-Version", CLIENT_PROTOCOL);
    for (k, v) in headers {
        req = req.header(k, v);
    }
    let resp = match timeout(Duration::from_secs(10), req.send()).await {
        Ok(Ok(r)) => r,
        Ok(Err(e)) => {
            push_log(logs, server_id, format!("legacy SSE handshake failed: {e}"));
            return Ok(None);
        }
        Err(_) => {
            push_log(logs, server_id, "legacy SSE handshake timed out");
            return Ok(None);
        }
    };
    let status = resp.status();
    if status == reqwest::StatusCode::UNAUTHORIZED || status == reqwest::StatusCode::FORBIDDEN {
        let www = resp
            .headers()
            .get(reqwest::header::WWW_AUTHENTICATE)
            .and_then(|v| v.to_str().ok())
            .map(|s| s.to_string());
        let text = resp.text().await.unwrap_or_default();
        let msg = http_error_message(status, www.as_deref(), &text, server_name);
        push_log(logs, server_id, msg.clone());
        bail!("{msg}");
    }
    if !status.is_success() {
        push_log(
            logs,
            server_id,
            format!(
                "legacy SSE handshake returned HTTP {}; falling back to streamable HTTP",
                status.as_u16()
            ),
        );
        return Ok(None);
    }
    let content_type = resp
        .headers()
        .get(reqwest::header::CONTENT_TYPE)
        .and_then(|v| v.to_str().ok())
        .unwrap_or("")
        .to_lowercase();
    if !content_type.contains("text/event-stream") {
        push_log(
            logs,
            server_id,
            "legacy SSE endpoint did not return text/event-stream; falling back to streamable HTTP",
        );
        return Ok(None);
    }
    if let Some(sid) = resp.headers().get("mcp-session-id").and_then(|v| v.to_str().ok()) {
        *session_id.lock().await = Some(sid.to_string());
    }

    let pending: Pending = Arc::new(Mutex::new(HashMap::new()));
    let (endpoint_tx, endpoint_rx) = oneshot::channel::<Option<String>>();
    let mut endpoint_tx = Some(endpoint_tx);

    let base_url = original_url.to_string();
    let headers_c = headers.to_vec();
    let session_c = session_id.clone();
    let pending_c = pending.clone();
    let sid = server_id.to_string();
    let logs_c = logs.clone();
    let notif_c = notifications.clone();
    let client_c = sse_client.clone();

    let handle = tokio::spawn(async move {
        let mut stream = resp.bytes_stream();
        let mut parser = SseParser::new();
        let mut post_url: Option<String> = None;
        while let Some(chunk) = stream.next().await {
            let chunk = match chunk {
                Ok(c) => c,
                Err(e) => {
                    push_log(&logs_c, &sid, format!("legacy SSE stream error: {e}"));
                    break;
                }
            };
            let events = parser.push_bytes(&chunk);
            for ev in events {
                handle_legacy_sse_event(
                    ev,
                    &mut endpoint_tx,
                    &mut post_url,
                    &base_url,
                    &client_c,
                    &headers_c,
                    &session_c,
                    &pending_c,
                    &sid,
                    &logs_c,
                    &notif_c,
                )
                .await;
            }
        }
        for ev in parser.finish() {
            handle_legacy_sse_event(
                ev,
                &mut endpoint_tx,
                &mut post_url,
                &base_url,
                &client_c,
                &headers_c,
                &session_c,
                &pending_c,
                &sid,
                &logs_c,
                &notif_c,
            )
            .await;
        }
        if let Some(tx) = endpoint_tx.take() {
            let _ = tx.send(None);
        }
        push_log(&logs_c, &sid, "legacy SSE stream closed");
        let mut map = pending_c.lock().await;
        for (_, tx) in map.drain() {
            let _ = tx.send(Err("Legacy MCP SSE stream closed".into()));
        }
    });
    let abort = handle.abort_handle();

    match timeout(Duration::from_secs(8), endpoint_rx).await {
        Ok(Ok(Some(post_url))) => Ok(Some(HttpConn {
            client: client.clone(),
            url: post_url,
            original_url: original_url.to_string(),
            server_id: server_id.to_string(),
            server_name: server_name.to_string(),
            headers: headers.to_vec(),
            session_id: session_id.clone(),
            next_id: AtomicU64::new(0),
            legacy: Some(LegacySse {
                pending,
                abort: StdMutex::new(Some(abort)),
            }),
            logs: logs.clone(),
            notifications: notifications.clone(),
        })),
        _ => {
            abort.abort();
            push_log(
                logs,
                server_id,
                "legacy SSE handshake did not yield an endpoint; falling back to streamable HTTP",
            );
            Ok(None)
        }
    }
}

impl HttpConn {
    async fn post_json(&self, url: &str, body: &Value) -> Result<reqwest::Response> {
        let mut req = self
            .client
            .post(url)
            .header("Content-Type", "application/json")
            .header("Accept", "application/json, text/event-stream")
            .header("MCP-Protocol-Version", CLIENT_PROTOCOL)
            .json(body);
        for (k, v) in &self.headers {
            req = req.header(k, v);
        }
        if let Some(session) = self.session_id.lock().await.clone() {
            req = req.header("Mcp-Session-Id", session);
        }
        req.send().await.map_err(|e| anyhow!("MCP HTTP request failed: {e}"))
    }

    async fn capture_session(&self, resp: &reqwest::Response) {
        if let Some(sid) = resp.headers().get("mcp-session-id").and_then(|v| v.to_str().ok()) {
            *self.session_id.lock().await = Some(sid.to_string());
        }
    }

    async fn send_server_response(&self, payload: &Value) {
        let fut = async {
            let resp = self.post_json(&self.url, payload).await?;
            let status = resp.status();
            if !status.is_success() {
                let text = resp.text().await.unwrap_or_default();
                bail!(
                    "MCP response POST failed ({}): {}",
                    status.as_u16(),
                    text.chars().take(300).collect::<String>()
                );
            }
            Ok::<(), anyhow::Error>(())
        };
        match timeout(Duration::from_secs(10), fut).await {
            Ok(Ok(())) => {}
            Ok(Err(e)) => push_log(
                &self.logs,
                &self.server_id,
                format!("failed to send response to server request: {e:#}"),
            ),
            Err(_) => push_log(
                &self.logs,
                &self.server_id,
                "timed out sending response to server request",
            ),
        }
    }

    async fn process_value_items(
        &self,
        value: Value,
        expected_id: Option<u64>,
        pending: Option<&Pending>,
    ) -> Result<Option<Value>> {
        let items: Vec<Value> = match value {
            Value::Array(a) => a,
            other => vec![other],
        };
        for item in items {
            match classify_incoming(&item) {
                Incoming::Response(id, result) => {
                    if expected_id == Some(id) {
                        return result.map(Some).map_err(|e| anyhow!(e));
                    }
                    if let Some(p) = pending {
                        if let Some(tx) = p.lock().await.remove(&id) {
                            let _ = tx.send(result);
                        }
                    }
                }
                Incoming::Request { id, method, params } => {
                    push_log(
                        &self.logs,
                        &self.server_id,
                        format!("server request over HTTP: {method}"),
                    );
                    let response = server_request_response(id, &method, &params);
                    self.send_server_response(&response).await;
                }
                Incoming::Notification { method, params } => {
                    record_notification(&self.notifications, &self.logs, &self.server_id, &method, &params, &item);
                }
                Incoming::Ignore => {}
            }
        }
        Ok(None)
    }

    async fn process_payload_text(
        &self,
        data: &str,
        expected_id: Option<u64>,
        pending: Option<&Pending>,
    ) -> Result<Option<Value>> {
        let trimmed = data.trim();
        if trimmed.is_empty() || trimmed == "[DONE]" {
            return Ok(None);
        }
        let value: Value = match serde_json::from_str(trimmed) {
            Ok(v) => v,
            Err(e) => {
                push_log(
                    &self.logs,
                    &self.server_id,
                    format!("invalid JSON payload ({e}): {}", trimmed.chars().take(200).collect::<String>()),
                );
                return Ok(None);
            }
        };
        self.process_value_items(value, expected_id, pending).await
    }

    async fn rpc(&self, method: &str, params: Value, notification: bool, wait: Duration) -> Result<Value> {
        if let Some(legacy) = &self.legacy {
            self.rpc_legacy(legacy, method, params, notification, wait).await
        } else {
            self.rpc_streamable(method, params, notification, wait).await
        }
    }

    async fn rpc_streamable(&self, method: &str, params: Value, notification: bool, wait: Duration) -> Result<Value> {
        let id = self.next_id.fetch_add(1, Ordering::SeqCst) + 1;
        let body = if notification {
            json!({"jsonrpc": "2.0", "method": method, "params": params})
        } else {
            json!({"jsonrpc": "2.0", "id": id, "method": method, "params": params})
        };
        let fut = async {
            let resp = self.post_json(&self.url, &body).await?;
            self.capture_session(&resp).await;
            let status = resp.status();
            let www = resp
                .headers()
                .get(reqwest::header::WWW_AUTHENTICATE)
                .and_then(|v| v.to_str().ok())
                .map(|s| s.to_string());
            let content_type = resp
                .headers()
                .get(reqwest::header::CONTENT_TYPE)
                .and_then(|v| v.to_str().ok())
                .unwrap_or("")
                .to_lowercase();
            if notification {
                if status.is_success() {
                    return Ok(Value::Null);
                }
                let text = resp.text().await.unwrap_or_default();
                let msg = http_error_message(status, www.as_deref(), &text, &self.server_name);
                push_log(&self.logs, &self.server_id, msg.clone());
                bail!("{msg}");
            }
            if !status.is_success() {
                let text = resp.text().await.unwrap_or_default();
                let msg = http_error_message(status, www.as_deref(), &text, &self.server_name);
                push_log(&self.logs, &self.server_id, msg.clone());
                bail!("{msg}");
            }
            if content_type.contains("text/event-stream") {
                let mut stream = resp.bytes_stream();
                let mut parser = SseParser::new();
                while let Some(chunk) = stream.next().await {
                    let chunk = chunk.map_err(|e| anyhow!("MCP SSE stream error: {e}"))?;
                    for ev in parser.push_bytes(&chunk) {
                        if let Some(v) = self.process_payload_text(&ev.data, Some(id), None).await? {
                            return Ok(v);
                        }
                    }
                }
                for ev in parser.finish() {
                    if let Some(v) = self.process_payload_text(&ev.data, Some(id), None).await? {
                        return Ok(v);
                    }
                }
                bail!("MCP SSE response did not include a reply to request {id}");
            }
            let text = resp.text().await.unwrap_or_default();
            if text.trim().is_empty() {
                bail!("MCP server returned an empty response");
            }
            if let Some(v) = self.process_payload_text(&text, Some(id), None).await? {
                return Ok(v);
            }
            bail!(
                "MCP response did not include a reply to request {id}: {}",
                text.chars().take(200).collect::<String>()
            );
        };
        match timeout(wait, fut).await {
            Ok(r) => r,
            Err(_) => {
                push_log(
                    &self.logs,
                    &self.server_id,
                    format!("request '{method}' timed out after {:?}", wait),
                );
                Err(anyhow!("MCP request '{method}' timed out"))
            }
        }
    }

    async fn rpc_legacy(
        &self,
        legacy: &LegacySse,
        method: &str,
        params: Value,
        notification: bool,
        wait: Duration,
    ) -> Result<Value> {
        let id = self.next_id.fetch_add(1, Ordering::SeqCst) + 1;
        let body = if notification {
            json!({"jsonrpc": "2.0", "method": method, "params": params})
        } else {
            json!({"jsonrpc": "2.0", "id": id, "method": method, "params": params})
        };
        if notification {
            let fut = async {
                let resp = self.post_json(&self.url, &body).await?;
                self.capture_session(&resp).await;
                let status = resp.status();
                if status.is_success() {
                    return Ok(Value::Null);
                }
                let www = resp
                    .headers()
                    .get(reqwest::header::WWW_AUTHENTICATE)
                    .and_then(|v| v.to_str().ok())
                    .map(|s| s.to_string());
                let text = resp.text().await.unwrap_or_default();
                let msg = http_error_message(status, www.as_deref(), &text, &self.server_name);
                push_log(&self.logs, &self.server_id, msg.clone());
                bail!("{msg}");
            };
            return match timeout(wait, fut).await {
                Ok(r) => r,
                Err(_) => Err(anyhow!("MCP request '{method}' timed out")),
            };
        }

        let (tx, rx) = oneshot::channel();
        legacy.pending.lock().await.insert(id, tx);
        let fut = async {
            let resp = match self.post_json(&self.url, &body).await {
                Ok(r) => r,
                Err(e) => {
                    legacy.pending.lock().await.remove(&id);
                    return Err(e);
                }
            };
            self.capture_session(&resp).await;
            let status = resp.status();
            let www = resp
                .headers()
                .get(reqwest::header::WWW_AUTHENTICATE)
                .and_then(|v| v.to_str().ok())
                .map(|s| s.to_string());
            let content_type = resp
                .headers()
                .get(reqwest::header::CONTENT_TYPE)
                .and_then(|v| v.to_str().ok())
                .unwrap_or("")
                .to_lowercase();
            if !status.is_success() {
                legacy.pending.lock().await.remove(&id);
                let text = resp.text().await.unwrap_or_default();
                let msg = http_error_message(status, www.as_deref(), &text, &self.server_name);
                push_log(&self.logs, &self.server_id, msg.clone());
                bail!("{msg}");
            }
            // Legacy servers normally return 202/empty from the POST and deliver
            // the reply over the GET SSE stream. Some hybrid servers return an
            // inline JSON reply; support that when present.
            if !content_type.contains("text/event-stream") {
                let text = resp.text().await.unwrap_or_default();
                if !text.trim().is_empty() {
                    if let Some(v) = self
                        .process_payload_text(&text, Some(id), Some(&legacy.pending))
                        .await?
                    {
                        legacy.pending.lock().await.remove(&id);
                        return Ok(v);
                    }
                }
            } else {
                // Replies for legacy SSE arrive on the GET stream; release the POST body.
                drop(resp);
            }
            match rx.await {
                Ok(Ok(v)) => Ok(v),
                Ok(Err(e)) => Err(anyhow!(e)),
                Err(_) => Err(anyhow!("MCP server closed the connection before replying")),
            }
        };
        match timeout(wait, fut).await {
            Ok(Ok(v)) => Ok(v),
            Ok(Err(e)) => {
                legacy.pending.lock().await.remove(&id);
                Err(e)
            }
            Err(_) => {
                legacy.pending.lock().await.remove(&id);
                push_log(
                    &self.logs,
                    &self.server_id,
                    format!("request '{method}' timed out after {:?}", wait),
                );
                Err(anyhow!("MCP request '{method}' timed out"))
            }
        }
    }

    async fn close(&self) {
        if let Some(legacy) = &self.legacy {
            if let Some(handle) = lock_ring(&legacy.abort).take() {
                handle.abort();
            }
        }
        let session = self.session_id.lock().await.clone();
        if let Some(sid) = session {
            let mut req = self
                .client
                .delete(&self.original_url)
                .header("Mcp-Session-Id", sid)
                .header("MCP-Protocol-Version", CLIENT_PROTOCOL)
                .timeout(Duration::from_secs(5));
            for (k, v) in &self.headers {
                req = req.header(k, v);
            }
            if let Ok(resp) = req.send().await {
                let _ = resp.status();
            }
        }
    }
}

// ---------------------------------------------------------------------------
// Manager
// ---------------------------------------------------------------------------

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
    logs: LogRing,
    notifications: NotificationRing,
    connect_locks: Arc<Mutex<HashMap<String, Arc<Mutex<()>>>>>,
}

impl McpManager {
    pub fn new(db: Db) -> Self {
        Self {
            db,
            conns: Arc::new(Mutex::new(HashMap::new())),
            logs: Arc::new(StdMutex::new(HashMap::new())),
            notifications: Arc::new(StdMutex::new(HashMap::new())),
            connect_locks: Arc::new(Mutex::new(HashMap::new())),
        }
    }

    fn clear_buffers(&self, id: &str) {
        lock_ring(&self.logs).remove(id);
        lock_ring(&self.notifications).remove(id);
    }

    /// Last (up to 200) log/notification lines captured for a server.
    pub fn server_logs(&self, id: &str) -> Vec<String> {
        lock_ring(&self.logs)
            .get(id)
            .map(|q| q.iter().cloned().collect())
            .unwrap_or_default()
    }

    /// Drain captured notifications (including progress updates) for a server.
    pub async fn notifications_drain(&self, id: &str) -> Vec<Value> {
        lock_ring(&self.notifications)
            .remove(id)
            .map(|q| q.into_iter().collect())
            .unwrap_or_default()
    }

    async fn server_lock(&self, id: &str) -> Arc<Mutex<()>> {
        let mut map = self.connect_locks.lock().await;
        map.entry(id.to_string())
            .or_insert_with(|| Arc::new(Mutex::new(())))
            .clone()
    }

    pub async fn connect(&self, server: &McpServer) -> Result<Value> {
        // Tear down any previous connection for this server.
        self.drop_conn(&server.id).await;
        self.clear_buffers(&server.id);

        let conn = match server.transport.as_str() {
            "stdio" => self.spawn_stdio(server).await?,
            "http" | "sse" | "streamable_http" => self.spawn_http(server).await?,
            other => bail!("Unsupported MCP transport: {other}"),
        };

        // Advertise only the capabilities we actually handle: ping + roots/list.
        let init = conn
            .rpc(
                "initialize",
                json!({
                    "protocolVersion": CLIENT_PROTOCOL,
                    "capabilities": {"roots": {"listChanged": false}},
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
        let protocol = init
            .get("protocolVersion")
            .and_then(|v| v.as_str())
            .unwrap_or(CLIENT_PROTOCOL)
            .to_string();
        if let Err(e) = self.db.set_mcp_runtime(
            &server.id,
            "connected",
            None,
            &tools,
            &resources,
            &prompts,
            Some(&init),
            Some(&protocol),
        ) {
            self.drop_conn(&server.id).await;
            return Err(e);
        }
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
        let server_id = server.id.clone();
        let logs = self.logs.clone();
        let logs_stderr = self.logs.clone();
        let id_stderr = server.id.clone();
        tokio::spawn(async move {
            let mut lines = BufReader::new(stderr).lines();
            while let Ok(Some(line)) = lines.next_line().await {
                tracing::debug!(target: "mcp::stderr", server = %name, "{}", line);
                let clipped: String = line.chars().take(300).collect();
                push_log(&logs_stderr, &id_stderr, format!("stderr: {clipped}"));
                let mut q = tail_clone.lock().await;
                q.push_back(clipped);
                while q.len() > 6 {
                    q.pop_front();
                }
            }
        });
        let stdin = Arc::new(Mutex::new(stdin));
        StdioConn::spawn_reader(
            server_id,
            stdout,
            stdin.clone(),
            pending.clone(),
            logs,
            self.notifications.clone(),
        );
        Ok(Conn::Stdio(Arc::new(StdioConn {
            stdin,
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

        // Resolve headers, including the optional token-file indirection:
        // `X-Mcp-Token-File: <path>` reads a bearer token at connect time and
        // is stripped before the request is sent.
        let mut headers: Vec<(String, String)> = Vec::new();
        let mut token_file: Option<(String, String)> = None;
        for (k, v) in &server.headers {
            let key = k.trim();
            let val = v.trim();
            if key.is_empty() || val.is_empty() {
                continue;
            }
            if key.eq_ignore_ascii_case("x-mcp-token-file") {
                let path = val.to_string();
                let token = tokio::fs::read_to_string(&path)
                    .await
                    .map_err(|e| anyhow!("Could not read MCP token file '{}': {e}", path))?;
                let token = token.trim().to_string();
                if token.is_empty() {
                    bail!("MCP token file '{}' is empty", path);
                }
                token_file = Some((path, token));
                continue;
            }
            headers.push((key.to_string(), val.to_string()));
        }
        if let Some((path, token)) = token_file {
            headers.retain(|(k, _)| !k.eq_ignore_ascii_case("authorization"));
            headers.push(("Authorization".to_string(), format!("Bearer {token}")));
            push_log(
                &self.logs,
                &server.id,
                format!("using MCP bearer token loaded from '{}'", path),
            );
        }

        let session_id: Arc<Mutex<Option<String>>> = Arc::new(Mutex::new(None));
        let logs = self.logs.clone();
        let notifications = self.notifications.clone();

        if server.transport == "sse" {
            match try_legacy_sse(
                &client,
                &server.url,
                &headers,
                &server.id,
                &server.name,
                &logs,
                &notifications,
                &session_id,
            )
            .await
            {
                Ok(Some(conn)) => return Ok(Conn::Http(Arc::new(conn))),
                Ok(None) => {
                    push_log(
                        &logs,
                        &server.id,
                        "falling back to streamable HTTP POST transport",
                    );
                }
                Err(e) => return Err(e),
            }
        }

        Ok(Conn::Http(Arc::new(HttpConn {
            client,
            url: server.url.clone(),
            original_url: server.url.clone(),
            server_id: server.id.clone(),
            server_name: server.name.clone(),
            headers,
            session_id,
            next_id: AtomicU64::new(0),
            legacy: None,
            logs,
            notifications,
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
        self.clear_buffers(id);
        self.connect_locks.lock().await.remove(id);
    }

    pub async fn refresh(&self, id: &str) -> Result<()> {
        let lock = self.server_lock(id).await;
        let _guard = lock.lock().await;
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

    /// Disconnect every live transport and reconnect all enabled servers.
    pub async fn reload(&self) -> Result<()> {
        let servers = self.db.list_mcp().unwrap_or_default();
        let live_ids: Vec<String> = self.conns.lock().await.keys().cloned().collect();
        for id in live_ids {
            let lock = self.server_lock(&id).await;
            let _guard = lock.lock().await;
            self.drop_conn(&id).await;
        }
        for s in &servers {
            if !s.enabled && s.status != "disconnected" {
                let _ = self.db.set_mcp_runtime(&s.id, "disconnected", None, &[], &[], &[], None, None);
            }
        }
        self.reconnect_enabled().await
    }

    /// Reconnect all currently enabled servers, collecting per-server errors.
    pub async fn reconnect_enabled(&self) -> Result<()> {
        let servers = self.db.list_mcp()?;
        let mut errors = Vec::new();
        for s in servers.into_iter().filter(|s| s.enabled) {
            if let Err(e) = self.refresh(&s.id).await {
                errors.push(format!("{}: {e:#}", s.name));
            }
        }
        if errors.is_empty() {
            Ok(())
        } else {
            Err(anyhow!("Failed to reconnect MCP servers: {}", errors.join("; ")))
        }
    }

    pub async fn ensure_connected(&self, id: &str) -> Result<()> {
        let lock = self.server_lock(id).await;
        let _guard = lock.lock().await;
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
                    input_schema: t
                        .get("inputSchema")
                        .cloned()
                        .unwrap_or_else(|| json!({"type":"object","properties":{}})),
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
            if msg.contains("timed out")
                || msg.contains("closed")
                || msg.contains("exited")
                || msg.contains("Failed to write")
                || msg.contains("OAuth sign-in required")
            {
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
