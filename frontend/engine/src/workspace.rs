// Workspace / Git / terminal / file operations module.
use base64::Engine as _;
use axum::body::Body;
use axum::extract::{Path, Query, State};
use axum::http::{header, HeaderValue, StatusCode};
use axum::response::{IntoResponse, Response};
use axum::routing::{get, post};
use axum::{Json, Router};
use regex::Regex;
use serde::Deserialize;
use serde_json::{json, Value};
use std::path::{Path as FsPath, PathBuf};
use std::time::Duration;
use walkdir::WalkDir;

use crate::state::AppState;

// ---------------------------------------------------------------------------
// Errors
// ---------------------------------------------------------------------------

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

impl IntoResponse for ApiError {
    fn into_response(self) -> Response {
        (self.status, Json(json!({"error": self.message}))).into_response()
    }
}

type ApiResult<T> = std::result::Result<T, ApiError>;

// ---------------------------------------------------------------------------
// Routes
// ---------------------------------------------------------------------------

pub fn routes() -> Router<AppState> {
    Router::new()
        .route("/workspace/git", post(git_action))
        .route("/workspace/git/status", get(git_status_alias))
        .route("/workspace/terminal", post(terminal_exec))
        .route("/workspace/fs/mkdir", post(fs_mkdir))
        .route("/workspace/fs/delete", post(fs_delete))
        .route("/workspace/fs/rename", post(fs_rename))
        .route("/workspace/fs/write", post(fs_write))
        .route("/workspace/fs/search", get(fs_search))
        .route("/workspace/fs/preview", get(fs_preview))
        .route("/workspace/fs/stat", get(fs_stat))
        .route("/workspace/stats", get(workspace_stats))
        .route("/workspace/preview/open", post(preview_open))
        .route("/workspace/preview/file/{*name}", get(preview_file))
        .route("/workspace/browser/open", post(browser_open))
}

// ---------------------------------------------------------------------------
// Shared helpers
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

fn arg_bool(args: &Value, key: &str) -> bool {
    args.get(key).and_then(|v| v.as_bool()).unwrap_or(false)
}

fn arg_str<'a>(args: &'a Value, key: &str) -> Option<&'a str> {
    args.get(key).and_then(|v| v.as_str()).map(str::trim).filter(|s| !s.is_empty())
}

fn truncate_chars(s: &str, max: usize) -> String {
    if s.chars().count() <= max {
        s.to_string()
    } else {
        s.chars().take(max).collect::<String>()
    }
}

fn system_time_iso(t: std::io::Result<std::time::SystemTime>) -> Option<String> {
    t.ok().map(|st| {
        let dt: chrono::DateTime<chrono::Utc> = st.into();
        dt.to_rfc3339_opts(chrono::SecondsFormat::Millis, true)
    })
}

struct CmdResult {
    exit_code: Option<i32>,
    stdout: String,
    stderr: String,
    timed_out: bool,
    duration_ms: u64,
}

impl CmdResult {
    fn ok(&self) -> bool {
        !self.timed_out && self.exit_code == Some(0)
    }
}

async fn read_capped<R: tokio::io::AsyncRead + Unpin>(mut r: R, cap: usize) -> Vec<u8> {
    use tokio::io::AsyncReadExt;
    let mut out = Vec::new();
    let mut chunk = [0u8; 8192];
    loop {
        match r.read(&mut chunk).await {
            Ok(0) | Err(_) => break,
            Ok(n) => {
                if out.len() < cap {
                    let take = n.min(cap - out.len());
                    out.extend_from_slice(&chunk[..take]);
                }
                // Always drain the pipe so the child cannot block on a full buffer.
            }
        }
    }
    out
}

async fn run_cmd(mut cmd: tokio::process::Command, timeout_ms: u64, cap: usize) -> std::io::Result<CmdResult> {
    use std::process::Stdio;
    cmd.stdin(Stdio::null()).stdout(Stdio::piped()).stderr(Stdio::piped()).kill_on_drop(true);
    let start = std::time::Instant::now();
    let mut child = cmd.spawn()?;
    let stdout = child.stdout.take();
    let stderr = child.stderr.take();
    let mut out_task = tokio::spawn(async move {
        match stdout {
            Some(r) => read_capped(r, cap).await,
            None => Vec::new(),
        }
    });
    let mut err_task = tokio::spawn(async move {
        match stderr {
            Some(r) => read_capped(r, cap).await,
            None => Vec::new(),
        }
    });
    let wait = tokio::time::timeout(Duration::from_millis(timeout_ms), child.wait()).await;
    let (exit_code, timed_out) = match wait {
        Ok(Ok(status)) => (status.code(), false),
        Ok(Err(_)) => (None, false),
        Err(_) => {
            let _ = child.kill().await;
            let _ = child.wait().await;
            (None, true)
        }
    };
    let stdout_bytes = match tokio::time::timeout(Duration::from_secs(1), &mut out_task).await {
        Ok(Ok(v)) => v,
        _ => {
            out_task.abort();
            Vec::new()
        }
    };
    let stderr_bytes = match tokio::time::timeout(Duration::from_secs(1), &mut err_task).await {
        Ok(Ok(v)) => v,
        _ => {
            err_task.abort();
            Vec::new()
        }
    };
    Ok(CmdResult {
        exit_code,
        stdout: String::from_utf8_lossy(&stdout_bytes).to_string(),
        stderr: String::from_utf8_lossy(&stderr_bytes).to_string(),
        timed_out,
        duration_ms: start.elapsed().as_millis() as u64,
    })
}

// ---------------------------------------------------------------------------
// Git integration
// ---------------------------------------------------------------------------

async fn exec_git(canon: &FsPath, args: &[String], timeout_ms: u64, cap: usize) -> std::io::Result<CmdResult> {
    let mut cmd = tokio::process::Command::new("git");
    cmd.current_dir(canon).env("GIT_TERMINAL_PROMPT", "0");
    for a in args {
        cmd.arg(a);
    }
    run_cmd(cmd, timeout_ms, cap).await
}

fn git_json(action: &str, path: &FsPath, res: &CmdResult, parsed: Option<Value>) -> Value {
    let mut v = json!({
        "ok": res.ok(),
        "action": action,
        "exit_code": res.exit_code,
        "stdout": res.stdout,
        "stderr": res.stderr,
        "path": path.to_string_lossy(),
        "timed_out": res.timed_out,
    });
    if let Some(p) = parsed {
        v["parsed"] = p;
    }
    v
}

fn git_error_json(action: &str, path: &FsPath, message: impl Into<String>) -> Value {
    json!({
        "ok": false,
        "action": action,
        "exit_code": Value::Null,
        "stdout": "",
        "stderr": message.into(),
        "path": path.to_string_lossy(),
        "timed_out": false,
    })
}

fn parse_git_status(raw: &str) -> Value {
    let mut branch = String::new();
    let mut ahead: i64 = 0;
    let mut behind: i64 = 0;
    let mut files: Vec<Value> = Vec::new();
    for line in raw.lines() {
        if let Some(rest) = line.strip_prefix("## ") {
            let head = rest.split("...").next().unwrap_or(rest);
            let head = head.split(" [").next().unwrap_or(head).trim();
            if let Some(b) = head.strip_prefix("No commits yet on ") {
                branch = b.trim().to_string();
            } else if let Some(b) = head.strip_prefix("Initial commit on ") {
                branch = b.trim().to_string();
            } else {
                branch = head.to_string();
            }
            if let Some(i) = rest.find("ahead ") {
                let digits: String = rest[i + 6..].chars().take_while(|c| c.is_ascii_digit()).collect();
                if let Ok(n) = digits.parse::<i64>() {
                    ahead = n;
                }
            }
            if let Some(i) = rest.find("behind ") {
                let digits: String = rest[i + 7..].chars().take_while(|c| c.is_ascii_digit()).collect();
                if let Ok(n) = digits.parse::<i64>() {
                    behind = n;
                }
            }
        } else if line.len() >= 3 && !line.trim().is_empty() {
            let status = line[..2].trim().to_string();
            let path = line[3..].trim().to_string();
            files.push(json!({"status": status, "path": path}));
        }
    }
    let clean = files.is_empty();
    json!({
        "branch": branch,
        "ahead": ahead,
        "behind": behind,
        "clean": clean,
        "files": files,
        "raw": raw,
    })
}

fn parse_branches(raw: &str) -> Value {
    let mut current = String::new();
    let mut branches: Vec<Value> = Vec::new();
    for line in raw.lines() {
        let l = line.trim_end();
        if l.trim().is_empty() {
            continue;
        }
        let (is_current, rest) = if let Some(r) = l.strip_prefix("* ") {
            (true, r)
        } else if let Some(r) = l.strip_prefix("+ ") {
            (false, r)
        } else {
            (false, l.trim_start())
        };
        let rest = rest.trim_start();
        if rest.is_empty() {
            continue;
        }
        let (name, info) = if rest.starts_with('(') {
            if let Some(end) = rest.find(')') {
                (rest[..=end].to_string(), rest[end + 1..].trim().to_string())
            } else {
                (rest.to_string(), String::new())
            }
        } else {
            let mut parts = rest.splitn(2, |c: char| c.is_whitespace());
            let name = parts.next().unwrap_or("").to_string();
            let info = parts.next().unwrap_or("").trim().to_string();
            (name, info)
        };
        if name.is_empty() {
            continue;
        }
        if is_current {
            current = name.clone();
        }
        branches.push(json!({"name": name, "current": is_current, "info": info}));
    }
    json!({"current": current, "branches": branches})
}

fn validate_ref(name: &str) -> ApiResult<String> {
    let b = name.trim();
    if b.is_empty() {
        return Err(ApiError::bad("branch is required"));
    }
    if b.starts_with('-') {
        return Err(ApiError::bad("Invalid branch name"));
    }
    if b.chars().any(|c| c.is_whitespace() || c.is_control()) {
        return Err(ApiError::bad("Invalid branch name"));
    }
    Ok(b.to_string())
}

fn extract_files(args: &Value) -> Vec<String> {
    args.get("files")
        .and_then(|v| v.as_array())
        .map(|arr| {
            arr.iter()
                .filter_map(|x| x.as_str())
                .map(str::trim)
                .filter(|s| !s.is_empty())
                .map(str::to_string)
                .collect()
        })
        .unwrap_or_default()
}

fn resolve_git_dir(raw_path: &str) -> ApiResult<PathBuf> {
    let path = expand_home(raw_path);
    let canon = std::fs::canonicalize(&path).map_err(|e| ApiError::bad(format!("Invalid path: {e}")))?;
    if !canon.is_dir() {
        return Err(ApiError::bad(format!("Not a directory: {}", canon.display())));
    }
    Ok(canon)
}

async fn git_action(Json(body): Json<Value>) -> ApiResult<Json<Value>> {
    let raw_path = body
        .get("path")
        .and_then(|v| v.as_str())
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .ok_or_else(|| ApiError::bad("path is required"))?;
    let canon = resolve_git_dir(raw_path)?;
    let action_raw = body
        .get("action")
        .and_then(|v| v.as_str())
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .ok_or_else(|| ApiError::bad("action is required"))?;
    let action = action_raw.to_lowercase();
    let args = body.get("args").filter(|v| v.is_object()).cloned().unwrap_or_else(|| json!({}));
    let timeout_ms = 20_000u64;
    let cap = 128 * 1024usize;

    if action == "commit" {
        let message = arg_str(&args, "message")
            .map(str::to_string)
            .ok_or_else(|| ApiError::bad("commit requires a non-empty 'message'"))?;
        let stage_all = arg_bool(&args, "stage_all");
        let mut staged_stdout = String::new();
        if stage_all {
            let add_args = vec!["add".to_string(), "-A".to_string()];
            let add_res = match exec_git(&canon, &add_args, timeout_ms, cap).await {
                Ok(r) => r,
                Err(e) => {
                    return Ok(Json(git_error_json("commit", &canon, format!("Failed to run git: {e}"))))
                }
            };
            if !add_res.ok() {
                return Ok(Json(git_json("commit", &canon, &add_res, None)));
            }
            staged_stdout = add_res.stdout;
        }
        let argv = vec!["commit".to_string(), "-m".to_string(), message];
        let res = match exec_git(&canon, &argv, timeout_ms, cap).await {
            Ok(r) => r,
            Err(e) => {
                return Ok(Json(git_error_json("commit", &canon, format!("Failed to run git: {e}"))))
            }
        };
        let mut out = git_json("commit", &canon, &res, None);
        if !staged_stdout.is_empty() {
            out["staged_stdout"] = json!(staged_stdout);
        }
        return Ok(Json(out));
    }

    let mut want_status = false;
    let mut want_branches = false;
    let argv: Vec<String> = match action.as_str() {
        "status" => {
            want_status = true;
            vec!["status".into(), "--porcelain=v1".into(), "-b".into()]
        }
        "diff" => {
            let mut a = vec!["diff".to_string(), "--no-color".to_string()];
            if arg_bool(&args, "staged") {
                a.push("--cached".into());
            }
            if arg_bool(&args, "stat") {
                a.push("--stat".into());
            }
            if let Some(f) = arg_str(&args, "file") {
                a.push("--".into());
                a.push(f.to_string());
            }
            a
        }
        "log" => {
            let limit = args.get("limit").and_then(|v| v.as_u64()).unwrap_or(20).clamp(1, 200);
            let mut a = vec![
                "log".to_string(),
                "--oneline".into(),
                "--decorate".into(),
                "-n".into(),
                limit.to_string(),
            ];
            if let Some(f) = arg_str(&args, "file") {
                a.push("--".into());
                a.push(f.to_string());
            }
            a
        }
        "branches" => {
            want_branches = true;
            vec!["branch".into(), "-a".into(), "-vv".into()]
        }
        "checkout" => {
            let branch = validate_ref(arg_str(&args, "branch").unwrap_or(""))?;
            vec!["checkout".into(), branch]
        }
        "switch" => {
            let branch = validate_ref(arg_str(&args, "branch").unwrap_or(""))?;
            let mut a = vec!["switch".to_string()];
            if arg_bool(&args, "create") {
                a.push("-c".into());
            }
            a.push(branch);
            a
        }
        "stage" => {
            let all = arg_bool(&args, "all");
            let files = extract_files(&args);
            if all {
                vec!["add".into(), "-A".into()]
            } else if !files.is_empty() {
                let mut a = vec!["add".to_string(), "--".to_string()];
                a.extend(files);
                a
            } else {
                return Err(ApiError::bad("stage requires 'files' or all=true"));
            }
        }
        "unstage" => {
            let all = arg_bool(&args, "all");
            let files = extract_files(&args);
            if all {
                vec!["reset".into(), "HEAD".into()]
            } else if !files.is_empty() {
                let mut a = vec!["restore".to_string(), "--staged".to_string(), "--".to_string()];
                a.extend(files);
                a
            } else {
                return Err(ApiError::bad("unstage requires 'files' or all=true"));
            }
        }
        "show" => {
            let rev = validate_ref(arg_str(&args, "rev").unwrap_or("HEAD"))?;
            vec!["show".into(), "--stat".into(), "--oneline".into(), rev]
        }
        "remotes" => vec!["remote".into(), "-v".into()],
        "init" => vec!["init".into()],
        "fetch" => {
            let mut a = vec!["fetch".to_string()];
            if let Some(remote) = arg_str(&args, "remote") {
                a.push(validate_ref(remote)?);
            }
            a
        }
        other => return Err(ApiError::bad(format!("Unsupported git action: {other}"))),
    };

    let res = match exec_git(&canon, &argv, timeout_ms, cap).await {
        Ok(r) => r,
        Err(e) => {
            return Ok(Json(git_error_json(&action, &canon, format!("Failed to run git: {e}"))))
        }
    };
    let parsed = if want_status {
        Some(parse_git_status(&res.stdout))
    } else if want_branches {
        Some(parse_branches(&res.stdout))
    } else {
        None
    };
    Ok(Json(git_json(&action, &canon, &res, parsed)))
}

#[derive(Debug, Deserialize, Default)]
struct PathQ {
    path: Option<String>,
}

async fn git_status_alias(Query(q): Query<PathQ>) -> ApiResult<Json<Value>> {
    let raw_path = q.path.as_deref().map(str::trim).filter(|s| !s.is_empty()).ok_or_else(|| ApiError::bad("path is required"))?;
    let canon = resolve_git_dir(raw_path)?;
    let argv = vec!["status".to_string(), "--porcelain=v1".to_string(), "-b".to_string()];
    match exec_git(&canon, &argv, 20_000, 128 * 1024).await {
        Ok(res) if res.ok() => {
            let mut parsed = parse_git_status(&res.stdout);
            if let Some(obj) = parsed.as_object_mut() {
                obj.insert("ok".into(), json!(true));
                obj.insert("path".into(), json!(canon.to_string_lossy()));
                obj.insert("exit_code".into(), json!(res.exit_code));
            }
            Ok(Json(parsed))
        }
        Ok(res) => Ok(Json(json!({
            "ok": false,
            "path": canon.to_string_lossy(),
            "exit_code": res.exit_code,
            "stdout": res.stdout,
            "stderr": res.stderr,
            "timed_out": res.timed_out,
            "branch": "",
            "ahead": 0,
            "behind": 0,
            "clean": true,
            "files": [],
            "raw": res.stdout,
        }))),
        Err(e) => Ok(Json(json!({
            "ok": false,
            "path": canon.to_string_lossy(),
            "exit_code": Value::Null,
            "stdout": "",
            "stderr": format!("Failed to run git: {e}"),
            "timed_out": false,
            "branch": "",
            "ahead": 0,
            "behind": 0,
            "clean": true,
            "files": [],
            "raw": "",
        }))),
    }
}

// ---------------------------------------------------------------------------
// Terminal command execution
// ---------------------------------------------------------------------------

async fn terminal_exec(Json(body): Json<Value>) -> ApiResult<Json<Value>> {
    let command = body
        .get("command")
        .and_then(|v| v.as_str())
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .ok_or_else(|| ApiError::bad("command is required"))?
        .to_string();
    let cwd = match body.get("path").and_then(|v| v.as_str()).map(str::trim).filter(|s| !s.is_empty()) {
        Some(p) => {
            let p = expand_home(p);
            if p.is_dir() {
                std::fs::canonicalize(&p).unwrap_or(p)
            } else {
                std::env::current_dir().map_err(ApiError::internal)?
            }
        }
        None => std::env::current_dir().map_err(ApiError::internal)?,
    };
    let timeout_ms = body.get("timeout_ms").and_then(|v| v.as_u64()).unwrap_or(30_000).clamp(100, 300_000);

    let mut cmd = if cfg!(windows) {
        tokio::process::Command::new("cmd")
    } else {
        tokio::process::Command::new("bash")
    };
    cmd.current_dir(&cwd);
    #[cfg(windows)]
    {
        use std::os::windows::process::CommandExt;
        cmd.as_std_mut().raw_arg(format!("/C {}", command));
    }
    #[cfg(not(windows))]
    {
        cmd.args(["-lc", &command]);
    }
    if let Some(obj) = body.get("env").and_then(|v| v.as_object()) {
        for (k, v) in obj {
            if let Some(s) = v.as_str() {
                cmd.env(k, s);
            }
        }
    }

    match run_cmd(cmd, timeout_ms, 64 * 1024).await {
        Ok(res) => Ok(Json(json!({
            "ok": res.ok(),
            "exit_code": res.exit_code,
            "stdout": res.stdout,
            "stderr": res.stderr,
            "duration_ms": res.duration_ms,
            "timed_out": res.timed_out,
        }))),
        Err(e) => Err(ApiError::new(StatusCode::INTERNAL_SERVER_ERROR, format!("Failed to start command: {e}"))),
    }
}

// ---------------------------------------------------------------------------
// File operations & search
// ---------------------------------------------------------------------------

async fn fs_mkdir(Json(body): Json<Value>) -> ApiResult<Json<Value>> {
    let raw = body
        .get("path")
        .and_then(|v| v.as_str())
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .ok_or_else(|| ApiError::bad("path is required"))?;
    let path = expand_home(raw);
    let existed = path.exists();
    if existed && !path.is_dir() {
        return Err(ApiError::bad(format!("A file already exists at {}", path.display())));
    }
    std::fs::create_dir_all(&path).map_err(|e| ApiError::internal(format!("Cannot create directory: {e}")))?;
    Ok(Json(json!({"ok": true, "path": path.to_string_lossy(), "created": !existed})))
}

fn absolutize(path: &FsPath) -> PathBuf {
    if path.is_absolute() {
        path.to_path_buf()
    } else {
        std::env::current_dir().unwrap_or_default().join(path)
    }
}

fn paths_eq(a: &FsPath, b: &FsPath) -> bool {
    #[cfg(windows)]
    {
        a.to_string_lossy().trim_end_matches(['\\', '/']).to_lowercase()
            == b.to_string_lossy().trim_end_matches(['\\', '/']).to_lowercase()
    }
    #[cfg(not(windows))]
    {
        a == b
    }
}

fn is_protected_target(path: &FsPath, follow_links: bool) -> bool {
    let abs = absolutize(path);
    if abs.parent().is_none() || abs.file_name().is_none() {
        return true;
    }
    if let Some(home) = dirs::home_dir() {
        if paths_eq(&abs, &home) {
            return true;
        }
        if follow_links {
            let home_c = std::fs::canonicalize(&home).unwrap_or_else(|_| home.clone());
            let p_c = std::fs::canonicalize(&abs).unwrap_or_else(|_| abs.clone());
            if paths_eq(&p_c, &home_c) {
                return true;
            }
        }
    }
    false
}

async fn fs_delete(Json(body): Json<Value>) -> ApiResult<Json<Value>> {
    let raw = body
        .get("path")
        .and_then(|v| v.as_str())
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .ok_or_else(|| ApiError::bad("path is required"))?;
    let recursive = body.get("recursive").and_then(|v| v.as_bool()).unwrap_or(false);
    let path = expand_home(raw);
    let meta = std::fs::symlink_metadata(&path).map_err(|e| ApiError::bad(format!("Path not found: {e}")))?;
    let is_symlink = meta.file_type().is_symlink();
    if is_protected_target(&path, !is_symlink) {
        return Err(ApiError::bad("Refusing to delete a protected location"));
    }
    if is_symlink {
        // Remove the link itself; never follow it to delete the target.
        if std::fs::remove_file(&path).is_err() {
            std::fs::remove_dir(&path).map_err(|e| ApiError::internal(format!("Cannot delete symlink: {e}")))?;
        }
    } else if meta.is_dir() {
        if recursive {
            std::fs::remove_dir_all(&path).map_err(|e| ApiError::internal(format!("Cannot delete directory: {e}")))?;
        } else {
            match std::fs::remove_dir(&path) {
                Ok(_) => {}
                Err(e) => {
                    let non_empty = std::fs::read_dir(&path)
                        .map(|mut it| it.next().is_some())
                        .unwrap_or(false);
                    if non_empty {
                        return Err(ApiError::bad("Directory is not empty; pass recursive=true to delete it"));
                    }
                    return Err(ApiError::internal(format!("Cannot delete directory: {e}")));
                }
            }
        }
    } else {
        std::fs::remove_file(&path).map_err(|e| ApiError::internal(format!("Cannot delete file: {e}")))?;
    }
    Ok(Json(json!({"ok": true, "path": path.to_string_lossy()})))
}

async fn fs_rename(Json(body): Json<Value>) -> ApiResult<Json<Value>> {
    let from_raw = body
        .get("from")
        .and_then(|v| v.as_str())
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .ok_or_else(|| ApiError::bad("from is required"))?;
    let to_raw = body
        .get("to")
        .and_then(|v| v.as_str())
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .ok_or_else(|| ApiError::bad("to is required"))?;
    let from = expand_home(from_raw);
    let to = expand_home(to_raw);
    if !from.exists() {
        return Err(ApiError::bad(format!("Source path does not exist: {}", from.display())));
    }
    if is_protected_target(&from, true) || is_protected_target(&to, false) {
        return Err(ApiError::bad("Refusing to rename a protected location"));
    }
    if let Some(parent) = to.parent() {
        if !parent.as_os_str().is_empty() && !parent.is_dir() {
            return Err(ApiError::bad(format!("Destination folder does not exist: {}", parent.display())));
        }
    }
    std::fs::rename(&from, &to).map_err(|e| ApiError::internal(format!("Cannot rename: {e}")))?;
    Ok(Json(json!({"ok": true, "from": from.to_string_lossy(), "to": to.to_string_lossy()})))
}

async fn fs_write(Json(body): Json<Value>) -> ApiResult<Json<Value>> {
    let raw = body
        .get("path")
        .and_then(|v| v.as_str())
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .ok_or_else(|| ApiError::bad("path is required"))?;
    let content = body
        .get("content")
        .and_then(|v| v.as_str())
        .ok_or_else(|| ApiError::bad("content is required"))?;
    if content.len() > 5 * 1024 * 1024 {
        return Err(ApiError::bad("Content is too large (max 5 MB)"));
    }
    let create_parents = body.get("create_parents").and_then(|v| v.as_bool()).unwrap_or(true);
    let path = expand_home(raw);
    if path.is_dir() {
        return Err(ApiError::bad("Path is a directory"));
    }
    if let Some(parent) = path.parent() {
        if !parent.as_os_str().is_empty() {
            if create_parents {
                std::fs::create_dir_all(parent).map_err(|e| ApiError::internal(format!("Cannot create parent folder: {e}")))?;
            } else if !parent.exists() {
                return Err(ApiError::bad("Parent folder does not exist"));
            }
        }
    }
    std::fs::write(&path, content).map_err(|e| ApiError::internal(format!("Cannot write file: {e}")))?;
    Ok(Json(json!({"ok": true, "path": path.to_string_lossy(), "size": content.len()})))
}

fn should_skip_dir_name(name: &str) -> bool {
    matches!(
        name,
        ".git"
            | "node_modules"
            | "target"
            | "dist"
            | "build"
            | ".venv"
            | "venv"
            | "__pycache__"
            | ".next"
            | ".dart_tool"
    ) || (name.starts_with('.') && name != ".claude")
}

#[derive(Debug, Deserialize, Default)]
struct SearchQuery {
    path: Option<String>,
    q: Option<String>,
    regex: Option<bool>,
    max: Option<usize>,
}

async fn fs_search(Query(q): Query<SearchQuery>) -> ApiResult<Json<Value>> {
    let raw_path = q.path.unwrap_or_default();
    let input = if raw_path.trim().is_empty() {
        std::env::current_dir().map_err(ApiError::internal)?
    } else {
        expand_home(raw_path.trim())
    };
    let root = std::fs::canonicalize(&input).map_err(|e| ApiError::bad(format!("Cannot open folder: {e}")))?;
    if !root.is_dir() {
        return Err(ApiError::bad("Search path is not a directory"));
    }
    let needle = q.q.unwrap_or_default();
    if needle.trim().is_empty() {
        return Err(ApiError::bad("q is required"));
    }
    if needle.chars().count() > 500 {
        return Err(ApiError::bad("Search query is too long (max 500 characters)"));
    }
    let use_regex = q.regex.unwrap_or(false);
    let max_matches = q.max.unwrap_or(200).clamp(1, 2000);
    let regex = if use_regex {
        Some(Regex::new(&needle).map_err(|e| ApiError::bad(format!("Invalid regex: {e}")))?)
    } else {
        None
    };
    let needle_lower = needle.to_lowercase();

    const MAX_FILES: usize = 5000;
    const MAX_FILE_BYTES: u64 = 1024 * 1024;
    let mut matches: Vec<Value> = Vec::new();
    let mut scanned_files = 0usize;
    let mut truncated = false;

    let walker = WalkDir::new(&root).follow_links(false).into_iter().filter_entry(|e| {
        if e.depth() == 0 {
            return true;
        }
        if e.file_type().is_dir() {
            let name = e.file_name().to_string_lossy();
            return !should_skip_dir_name(&name);
        }
        true
    });
    'outer: for entry in walker {
        let Ok(entry) = entry else { continue };
        if !entry.file_type().is_file() {
            continue;
        }
        if scanned_files >= MAX_FILES {
            truncated = true;
            break;
        }
        let meta = match entry.metadata() {
            Ok(m) => m,
            Err(_) => continue,
        };
        if meta.len() > MAX_FILE_BYTES {
            continue;
        }
        scanned_files += 1;
        let bytes = match std::fs::read(entry.path()) {
            Ok(b) => b,
            Err(_) => continue,
        };
        if bytes.iter().take(8192).any(|b| *b == 0) {
            continue;
        }
        let text = String::from_utf8_lossy(&bytes);
        for (idx, line) in text.lines().enumerate() {
            let hit = match &regex {
                Some(re) => re.is_match(line),
                None => line.to_lowercase().contains(&needle_lower),
            };
            if hit {
                matches.push(json!({
                    "path": entry.path().to_string_lossy(),
                    "line": idx + 1,
                    "text": truncate_chars(line, 1000),
                }));
                if matches.len() >= max_matches {
                    truncated = true;
                    break 'outer;
                }
            }
        }
    }
    Ok(Json(json!({
        "matches": matches,
        "truncated": truncated,
        "scanned_files": scanned_files,
        "path": root.to_string_lossy(),
    })))
}

// ---------------------------------------------------------------------------
// Preview / MIME detection
// ---------------------------------------------------------------------------

const IMAGE_EXTS: &[&str] = &["png", "jpg", "jpeg", "gif", "webp", "svg", "ico", "bmp"];
const HTML_EXTS: &[&str] = &["html", "htm"];
const MARKDOWN_EXTS: &[&str] = &["md", "markdown", "mdx"];

fn mime_for_ext(ext: &str) -> Option<&'static str> {
    match ext {
        "html" | "htm" => Some("text/html"),
        "css" => Some("text/css"),
        "js" | "mjs" | "cjs" => Some("text/javascript"),
        "json" => Some("application/json"),
        "xml" => Some("application/xml"),
        "md" | "markdown" | "mdx" => Some("text/markdown"),
        "txt" | "log" | "ini" | "cfg" | "conf" | "env" | "gitignore" => Some("text/plain"),
        "csv" => Some("text/csv"),
        "svg" => Some("image/svg+xml"),
        "png" => Some("image/png"),
        "jpg" | "jpeg" => Some("image/jpeg"),
        "gif" => Some("image/gif"),
        "webp" => Some("image/webp"),
        "ico" => Some("image/x-icon"),
        "bmp" => Some("image/bmp"),
        "pdf" => Some("application/pdf"),
        "rs" => Some("text/x-rust"),
        "py" => Some("text/x-python"),
        "ts" | "tsx" => Some("text/typescript"),
        "jsx" => Some("text/javascript"),
        "yaml" | "yml" => Some("text/yaml"),
        "toml" => Some("text/plain"),
        "sh" | "bash" | "zsh" => Some("text/x-shellscript"),
        "sql" => Some("text/plain"),
        "go" => Some("text/x-go"),
        "java" => Some("text/x-java"),
        "c" | "h" => Some("text/x-c"),
        "cpp" | "cc" | "cxx" | "hpp" => Some("text/x-c++"),
        "cs" => Some("text/x-csharp"),
        "rb" => Some("text/x-ruby"),
        "php" => Some("text/x-php"),
        "dart" => Some("text/x-dart"),
        "kt" | "kts" => Some("text/x-kotlin"),
        "swift" => Some("text/x-swift"),
        "lua" => Some("text/x-lua"),
        "ps1" | "bat" | "cmd" | "properties" | "gradle" => Some("text/plain"),
        "wasm" => Some("application/wasm"),
        "zip" => Some("application/zip"),
        "gz" => Some("application/gzip"),
        "mp3" => Some("audio/mpeg"),
        "mp4" => Some("video/mp4"),
        "woff" => Some("font/woff"),
        "woff2" => Some("font/woff2"),
        "ttf" => Some("font/ttf"),
        "otf" => Some("font/otf"),
        _ => None,
    }
}

fn is_known_text_ext(ext: &str) -> bool {
    matches!(
        ext,
        "txt"
            | "md"
            | "markdown"
            | "mdx"
            | "html"
            | "htm"
            | "css"
            | "scss"
            | "sass"
            | "less"
            | "js"
            | "mjs"
            | "cjs"
            | "jsx"
            | "ts"
            | "tsx"
            | "json"
            | "jsonc"
            | "yaml"
            | "yml"
            | "toml"
            | "xml"
            | "rs"
            | "py"
            | "go"
            | "java"
            | "c"
            | "h"
            | "cpp"
            | "cc"
            | "cxx"
            | "hpp"
            | "cs"
            | "rb"
            | "php"
            | "sh"
            | "bash"
            | "zsh"
            | "fish"
            | "ps1"
            | "bat"
            | "cmd"
            | "sql"
            | "ini"
            | "cfg"
            | "conf"
            | "env"
            | "log"
            | "csv"
            | "tsv"
            | "lock"
            | "dart"
            | "kt"
            | "kts"
            | "swift"
            | "lua"
            | "r"
            | "scala"
            | "vue"
            | "svelte"
            | "gradle"
            | "properties"
            | "graphql"
            | "gql"
            | "proto"
            | "gitignore"
            | "dockerignore"
            | "editorconfig"
    )
}

async fn fs_preview(Query(q): Query<PathQ>) -> ApiResult<Json<Value>> {
    let raw = q
        .path
        .as_deref()
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .ok_or_else(|| ApiError::bad("path is required"))?;
    let path = expand_home(raw);
    let meta = match std::fs::metadata(&path) {
        Ok(m) => m,
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => {
            return Err(ApiError::not_found(format!("File not found: {}", path.display())))
        }
        Err(e) => return Err(ApiError::bad(format!("Cannot open file: {e}"))),
    };
    if meta.is_dir() {
        return Err(ApiError::bad("Path is a directory"));
    }
    let canon = std::fs::canonicalize(&path).unwrap_or_else(|_| path.clone());
    let size = meta.len();
    let path_str = canon.to_string_lossy().to_string();
    let file_name = canon.file_name().map(|n| n.to_string_lossy().to_lowercase()).unwrap_or_default();
    let ext = canon.extension().map(|e| e.to_string_lossy().to_lowercase()).unwrap_or_default();
    let mime_opt = mime_for_ext(&ext);

    if IMAGE_EXTS.contains(&ext.as_str()) {
        let mime = mime_opt.unwrap_or("application/octet-stream");
        if size > 20 * 1024 * 1024 {
            return Err(ApiError::bad("Image is too large to preview (max 20 MB)"));
        }
        let bytes = std::fs::read(&canon).map_err(ApiError::internal)?;
        let data = base64::engine::general_purpose::STANDARD.encode(&bytes);
        return Ok(Json(json!({
            "kind": "image",
            "path": path_str,
            "mime": mime,
            "data_base64": data,
            "size": size,
        })));
    }

    if ext == "pdf" {
        let mime = "application/pdf";
        if size <= 15 * 1024 * 1024 {
            let bytes = std::fs::read(&canon).map_err(ApiError::internal)?;
            let data = base64::engine::general_purpose::STANDARD.encode(&bytes);
            return Ok(Json(json!({
                "kind": "pdf",
                "path": path_str,
                "mime": mime,
                "size": size,
                "data_base64": data,
            })));
        }
        return Ok(Json(json!({
            "kind": "pdf",
            "path": path_str,
            "mime": mime,
            "size": size,
            "too_large": true,
        })));
    }

    let is_html = HTML_EXTS.contains(&ext.as_str());
    let is_md = MARKDOWN_EXTS.contains(&ext.as_str());
    let known_text = is_known_text_ext(&ext)
        || matches!(
            file_name.as_str(),
            "makefile" | "dockerfile" | "license" | "readme" | "procfile" | "gemfile" | "rakefile" | "justfile"
        )
        || file_name.starts_with(".env")
        || file_name == ".gitignore"
        || file_name == ".dockerignore";

    if !known_text {
        use std::io::Read;
        let mut head = [0u8; 8192];
        let mut f = std::fs::File::open(&canon).map_err(ApiError::internal)?;
        let n = f.read(&mut head).unwrap_or(0);
        let slice = &head[..n];
        if slice.iter().any(|b| *b == 0) || std::str::from_utf8(slice).is_err() {
            return Ok(Json(json!({
                "kind": "binary",
                "path": path_str,
                "size": size,
                "mime": mime_opt.unwrap_or("application/octet-stream"),
            })));
        }
    }

    const TEXT_CAP: u64 = 2 * 1024 * 1024;
    let mut bytes = Vec::new();
    {
        use std::io::Read;
        let f = std::fs::File::open(&canon).map_err(ApiError::internal)?;
        let mut limited = f.take(TEXT_CAP);
        limited.read_to_end(&mut bytes).map_err(ApiError::internal)?;
    }
    let content = String::from_utf8_lossy(&bytes).to_string();
    let mime = mime_opt.unwrap_or("text/plain");
    let mut obj = json!({
        "kind": "text",
        "path": path_str,
        "mime": mime,
        "content": content,
        "size": size,
        "truncated": size > TEXT_CAP,
    });
    if is_html || is_md {
        obj["renderable"] = json!(true);
    }
    Ok(Json(obj))
}

async fn fs_stat(Query(q): Query<PathQ>) -> ApiResult<Json<Value>> {
    let raw = q
        .path
        .as_deref()
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .ok_or_else(|| ApiError::bad("path is required"))?;
    let path = expand_home(raw);
    match std::fs::metadata(&path) {
        Ok(meta) => {
            let canon = std::fs::canonicalize(&path).unwrap_or_else(|_| path.clone());
            let modified_ms = meta
                .modified()
                .ok()
                .and_then(|t| t.duration_since(std::time::UNIX_EPOCH).ok())
                .map(|d| d.as_millis() as u64);
            Ok(Json(json!({
                "path": canon.to_string_lossy(),
                "exists": true,
                "is_dir": meta.is_dir(),
                "is_file": meta.is_file(),
                "size": meta.len(),
                "modified": system_time_iso(meta.modified()),
                "created": system_time_iso(meta.created()),
                "modified_ms": modified_ms,
            })))
        }
        Err(_) => Ok(Json(json!({
            "path": path.to_string_lossy(),
            "exists": false,
            "is_dir": false,
            "size": 0,
            "modified": null,
            "created": null,
        }))),
    }
}

async fn workspace_stats(Query(q): Query<PathQ>) -> ApiResult<Json<Value>> {
    let raw = q.path.as_deref().map(str::trim).filter(|s| !s.is_empty()).unwrap_or("");
    let input = if raw.is_empty() {
        std::env::current_dir().map_err(ApiError::internal)?
    } else {
        expand_home(raw)
    };
    let root = std::fs::canonicalize(&input).map_err(|e| ApiError::bad(format!("Cannot open folder: {e}")))?;
    if !root.is_dir() {
        return Err(ApiError::bad("Path is not a directory"));
    }
    const MAX_FILES: u64 = 50_000;
    let mut files = 0u64;
    let mut dirs = 0u64;
    let mut bytes = 0u64;
    let mut truncated = false;
    for entry in WalkDir::new(&root).follow_links(false).into_iter() {
        let Ok(entry) = entry else { continue };
        if entry.depth() == 0 {
            continue;
        }
        if entry.file_type().is_dir() {
            dirs += 1;
        } else if entry.file_type().is_file() {
            if files >= MAX_FILES {
                truncated = true;
                break;
            }
            files += 1;
            if let Ok(m) = entry.metadata() {
                bytes = bytes.saturating_add(m.len());
            }
        }
    }
    Ok(Json(json!({
        "path": root.to_string_lossy(),
        "files": files,
        "dirs": dirs,
        "bytes": bytes,
        "truncated": truncated,
    })))
}

// ---------------------------------------------------------------------------
// Preview launcher / browser opener
// ---------------------------------------------------------------------------

fn sanitize_name(input: &str) -> String {
    let mut out = String::new();
    for ch in input.chars() {
        if ch.is_ascii_alphanumeric() || ch == '-' || ch == '_' {
            out.push(ch);
        } else if ch == ' ' || ch == '.' {
            out.push('-');
        }
        if out.len() >= 60 {
            break;
        }
    }
    let trimmed = out.trim_matches('-').to_string();
    if trimmed.is_empty() {
        "preview".into()
    } else {
        trimmed
    }
}

fn escape_html(s: &str) -> String {
    let mut out = String::with_capacity(s.len());
    for ch in s.chars() {
        match ch {
            '&' => out.push_str("&amp;"),
            '<' => out.push_str("&lt;"),
            '>' => out.push_str("&gt;"),
            '"' => out.push_str("&quot;"),
            '\'' => out.push_str("&#39;"),
            _ => out.push(ch),
        }
    }
    out
}

fn html_shell(title: &str, body: &str) -> String {
    format!(
        "<!doctype html>\n<html lang=\"en\">\n<head>\n<meta charset=\"utf-8\"/>\n<meta name=\"viewport\" content=\"width=device-width, initial-scale=1\"/>\n<title>{}</title>\n<style>body{{font-family:system-ui,-apple-system,\"Segoe UI\",Roboto,sans-serif;margin:0;padding:24px;background:#0f1115;color:#e6e6e6;line-height:1.55}}pre{{background:#171a21;padding:16px;border-radius:8px;overflow:auto}}code{{font-family:ui-monospace,SFMono-Regular,Consolas,monospace}}a{{color:#7aa2f7}}img,svg{{max-width:100%;height:auto}}blockquote{{border-left:3px solid #3b4252;margin-left:0;padding-left:12px;color:#aab2bf}}</style>\n</head>\n<body>\n{}\n</body>\n</html>\n",
        escape_html(title),
        body
    )
}

fn inline_md(s: &str) -> String {
    let esc = escape_html(s);
    let bold = Regex::new(r"\*\*([^*]+)\*\*").unwrap();
    let esc = bold.replace_all(&esc, "<strong>$1</strong>").to_string();
    let italic = Regex::new(r"\*([^*]+)\*").unwrap();
    let esc = italic.replace_all(&esc, "<em>$1</em>").to_string();
    let code = Regex::new(r"`([^`]+)`").unwrap();
    let esc = code.replace_all(&esc, "<code>$1</code>").to_string();
    let link = Regex::new(r"\[([^\]]+)\]\((https?://[^)\s]+)\)").unwrap();
    link.replace_all(&esc, "<a href=\"$2\" target=\"_blank\" rel=\"noreferrer\">$1</a>").to_string()
}

fn markdown_to_html(md: &str) -> String {
    let mut out = String::new();
    let mut in_code = false;
    let mut para: Vec<String> = Vec::new();
    fn flush(out: &mut String, para: &mut Vec<String>) {
        if !para.is_empty() {
            let joined = para.join(" ");
            out.push_str(&format!("<p>{}</p>\n", inline_md(&joined)));
            para.clear();
        }
    }
    for line in md.lines() {
        let trimmed = line.trim_end();
        if trimmed.trim_start().starts_with("```") {
            if !in_code {
                flush(&mut out, &mut para);
                in_code = true;
                out.push_str("<pre><code>");
            } else {
                in_code = false;
                out.push_str("</code></pre>\n");
            }
            continue;
        }
        if in_code {
            out.push_str(&escape_html(line));
            out.push('\n');
            continue;
        }
        if trimmed.trim().is_empty() {
            flush(&mut out, &mut para);
            continue;
        }
        let t = trimmed.trim_start();
        let hashes = t.chars().take_while(|c| *c == '#').count();
        if hashes > 0 && hashes <= 6 && t.chars().nth(hashes) == Some(' ') {
            flush(&mut out, &mut para);
            let text = t[hashes..].trim();
            out.push_str(&format!("<h{0}>{1}</h{0}>\n", hashes, inline_md(text)));
            continue;
        }
        if t == "---" || t == "***" {
            flush(&mut out, &mut para);
            out.push_str("<hr/>\n");
            continue;
        }
        if let Some(item) = t.strip_prefix("- ").or_else(|| t.strip_prefix("* ")) {
            flush(&mut out, &mut para);
            out.push_str(&format!("<div class=\"li\">• {}</div>\n", inline_md(item)));
            continue;
        }
        if let Some(item) = t.strip_prefix("> ") {
            flush(&mut out, &mut para);
            out.push_str(&format!("<blockquote>{}</blockquote>\n", inline_md(item)));
            continue;
        }
        para.push(trimmed.trim().to_string());
    }
    if in_code {
        out.push_str("</code></pre>\n");
    }
    flush(&mut out, &mut para);
    out
}

fn build_preview_html(content: &str, language: &str, title: &str) -> String {
    let lang = language.trim().to_lowercase();
    match lang.as_str() {
        "html" | "htm" => {
            let lower = content.to_lowercase();
            if lower.contains("<html") || lower.contains("<!doctype") {
                content.to_string()
            } else {
                format!(
                    "<!doctype html>\n<html lang=\"en\">\n<head>\n<meta charset=\"utf-8\"/>\n<meta name=\"viewport\" content=\"width=device-width, initial-scale=1\"/>\n<title>{}</title>\n</head>\n<body>\n{}\n</body>\n</html>\n",
                    escape_html(title),
                    content
                )
            }
        }
        "svg" => html_shell(
            title,
            &format!("<div style=\"display:flex;justify-content:center;padding:16px\">{content}</div>"),
        ),
        "markdown" | "md" => html_shell(title, &markdown_to_html(content)),
        _ => html_shell(title, &format!("<pre><code>{}</code></pre>", escape_html(content))),
    }
}

fn file_url(path: &FsPath) -> String {
    let s = path.to_string_lossy().replace('\\', "/");
    let mut encoded = String::new();
    for ch in s.chars() {
        match ch {
            ' ' => encoded.push_str("%20"),
            '#' => encoded.push_str("%23"),
            '%' => encoded.push_str("%25"),
            '?' => encoded.push_str("%3F"),
            _ => encoded.push(ch),
        }
    }
    if encoded.starts_with('/') {
        format!("file://{encoded}")
    } else {
        format!("file:///{encoded}")
    }
}

fn open_with_os(target: &str) -> std::io::Result<()> {
    #[cfg(windows)]
    {
        use std::os::windows::process::CommandExt;
        let mut cmd = std::process::Command::new("cmd");
        cmd.raw_arg(format!("/C start \"\" \"{}\"", target.replace('"', "")));
        cmd.spawn().map(|_| ())
    }
    #[cfg(target_os = "macos")]
    {
        std::process::Command::new("open").arg(target).spawn().map(|_| ())
    }
    #[cfg(all(unix, not(target_os = "macos")))]
    {
        std::process::Command::new("xdg-open").arg(target).spawn().map(|_| ())
    }
}

async fn preview_open(State(state): State<AppState>, Json(body): Json<Value>) -> ApiResult<Json<Value>> {
    if let Some(content) = body.get("content").and_then(|v| v.as_str()) {
        if content.len() > 10 * 1024 * 1024 {
            return Err(ApiError::bad("Content is too large for preview (max 10 MB)"));
        }
        let language = body.get("language").and_then(|v| v.as_str()).unwrap_or("").trim().to_lowercase();
        let title = body.get("title").and_then(|v| v.as_str()).map(str::trim).filter(|s| !s.is_empty()).unwrap_or("Preview").to_string();
        let previews_dir = state.db.data_dir.join("previews");
        std::fs::create_dir_all(&previews_dir).map_err(ApiError::internal)?;
        let base = sanitize_name(&title);
        let ts = chrono::Utc::now().timestamp_millis();
        let filename = format!("{base}-{ts}.html");
        let file_path = previews_dir.join(&filename);
        let html = build_preview_html(content, &language, &title);
        std::fs::write(&file_path, html.as_bytes()).map_err(ApiError::internal)?;
        let target = file_path.to_string_lossy().to_string();
        let opened = open_with_os(&target).is_ok();
        let url = file_url(&file_path);
        return Ok(Json(json!({
            "ok": true,
            "opened": opened,
            "file_path": target,
            "url": url,
            "name": filename,
        })));
    }

    let raw_path = body
        .get("path")
        .and_then(|v| v.as_str())
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .ok_or_else(|| ApiError::bad("Either path or content is required"))?;
    let path = expand_home(raw_path);
    if !path.exists() {
        return Err(ApiError::not_found(format!("Path not found: {}", path.display())));
    }
    let canon = std::fs::canonicalize(&path).unwrap_or_else(|_| path.clone());
    let target = canon.to_string_lossy().to_string();
    let opened = open_with_os(&target).is_ok();
    let url = file_url(&canon);
    Ok(Json(json!({
        "ok": true,
        "opened": opened,
        "file_path": target,
        "url": url,
    })))
}

async fn preview_file(State(state): State<AppState>, Path(name): Path<String>) -> ApiResult<Response> {
    let previews = state.db.data_dir.join("previews");
    let trimmed = name.trim_start_matches('/');
    if trimmed.is_empty()
        || trimmed.contains("..")
        || trimmed.contains('/')
        || trimmed.contains('\\')
        || trimmed.contains(':')
    {
        return Err(ApiError::bad("Invalid preview file name"));
    }
    let canon_dir = std::fs::canonicalize(&previews).map_err(|_| ApiError::not_found("Preview not found"))?;
    let candidate = previews.join(trimmed);
    let canon = std::fs::canonicalize(&candidate).map_err(|_| ApiError::not_found("Preview file not found"))?;
    if !canon.starts_with(&canon_dir) || !canon.is_file() {
        return Err(ApiError::not_found("Preview file not found"));
    }
    let bytes = std::fs::read(&canon).map_err(ApiError::internal)?;
    let ext = canon.extension().map(|e| e.to_string_lossy().to_lowercase()).unwrap_or_default();
    let mime = mime_for_ext(&ext).unwrap_or("application/octet-stream");
    let content_type = if mime.starts_with("text/") || mime == "image/svg+xml" {
        format!("{mime}; charset=utf-8")
    } else {
        mime.to_string()
    };
    let mut resp = Body::from(bytes).into_response();
    if let Ok(v) = HeaderValue::from_str(&content_type) {
        resp.headers_mut().insert(header::CONTENT_TYPE, v);
    }
    Ok(resp)
}

async fn browser_open(Json(body): Json<Value>) -> ApiResult<Json<Value>> {
    let url = body
        .get("url")
        .and_then(|v| v.as_str())
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .ok_or_else(|| ApiError::bad("url is required"))?;
    let lower = url.to_lowercase();
    if !(lower.starts_with("http://") || lower.starts_with("https://")) {
        return Err(ApiError::bad("Only http and https URLs can be opened"));
    }
    if url.chars().any(|c| c.is_control() || c.is_whitespace()) {
        return Err(ApiError::bad("URL must not contain whitespace or control characters"));
    }
    let host_part = url.split_once("://").map(|(_, r)| r).unwrap_or("");
    if host_part.is_empty() || host_part.starts_with('/') {
        return Err(ApiError::bad("URL is missing a host"));
    }
    let opened = open_with_os(url).is_ok();
    Ok(Json(json!({"ok": true, "url": url, "opened": opened})))
}
