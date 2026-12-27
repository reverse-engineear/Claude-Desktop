use crate::db::Db;
use crate::models::{AppSettings, Skill};
use anyhow::{anyhow, bail, Result};
use regex::Regex;
use serde_json::{json, Value};
use std::path::{Component, Path, PathBuf};
use std::time::Duration;

#[derive(Clone, Debug, serde::Serialize)]
pub struct BuiltinTool {
    pub name: String,
    pub description: String,
    pub input_schema: Value,
}

fn tool(name: &str, description: &str, schema: Value) -> BuiltinTool {
    BuiltinTool {
        name: name.into(),
        description: description.into(),
        input_schema: schema,
    }
}

pub struct ToolContext<'a> {
    pub db: &'a Db,
    pub http: &'a reqwest::Client,
    pub settings: &'a AppSettings,
    pub mode: &'a str,
    pub workspace: Option<PathBuf>,
    pub permission_mode: &'a str,
}

/// Tools exposed to the model for the supplied mode/settings.
pub fn builtin_tools(mode: &str, workspace: Option<&Path>, settings: &AppSettings) -> Vec<BuiltinTool> {
    let mut tools = Vec::new();
    tools.push(tool(
        "list_skills",
        "List all skills available on this computer with their names and descriptions.",
        json!({"type": "object", "properties": {}}),
    ));
    tools.push(tool(
        "load_skill",
        "Load the full instructions for a skill by exact name. Call this before doing work that matches a skill description.",
        json!({
            "type": "object",
            "properties": {"name": {"type": "string", "description": "Skill name from list_skills"}},
            "required": ["name"]
        }),
    ));
    if settings.enable_fetch_url {
        tools.push(tool(
            "fetch_url",
            "Fetch a public http(s) URL and return its readable text content (HTML is converted to text).",
            json!({
                "type": "object",
                "properties": {"url": {"type": "string", "description": "http or https URL"}},
                "required": ["url"]
            }),
        ));
    }
    if settings.web_search_enabled || settings.enable_fetch_url {
        tools.push(tool(
            "web_search",
            "Search the live web and return matching page titles, URLs and snippets. Use this when you need current information, facts you are unsure about, or links to authoritative sources.",
            json!({
                "type": "object",
                "properties": {
                    "query": {"type": "string", "description": "Search query (max 500 characters)"},
                    "count": {"type": "integer", "description": "Number of results to return (1-20, default 5)"}
                },
                "required": ["query"]
            }),
        ));
    }
    if settings.deep_research_enabled {
        tools.push(tool(
            "deep_research",
            "Research a topic on the live web: runs several related searches, deduplicates sources, fetches the top pages and returns a markdown summary with numbered source citations.",
            json!({
                "type": "object",
                "properties": {
                    "query": {"type": "string", "description": "Topic or question to research"}
                },
                "required": ["query"]
            }),
        ));
    }
    if settings.memory_enabled {
        tools.push(tool(
            "remember",
            "Save a durable fact or preference about the user to memory. Use only when the user shares stable preferences or explicitly asks you to remember something.",
            json!({
                "type": "object",
                "properties": {"content": {"type": "string", "description": "Concise fact to remember"}},
                "required": ["content"]
            }),
        ));
    }
    if matches!(mode, "code" | "cowork") && workspace.is_some() {
        tools.push(tool(
            "list_directory",
            "List files and folders inside the workspace. Paths are relative to the workspace root.",
            json!({
                "type": "object",
                "properties": {"path": {"type": "string", "description": "Relative directory, defaults to '.'"}}
            }),
        ));
        tools.push(tool(
            "read_file",
            "Read a text file from the workspace, optionally only a line range (1-based, inclusive).",
            json!({
                "type": "object",
                "properties": {
                    "path": {"type": "string"},
                    "start_line": {"type": "integer"},
                    "end_line": {"type": "integer"}
                },
                "required": ["path"]
            }),
        ));
        tools.push(tool(
            "write_file",
            "Create or overwrite a text file in the workspace. Requires the workspace permission mode to allow edits.",
            json!({
                "type": "object",
                "properties": {
                    "path": {"type": "string"},
                    "content": {"type": "string"}
                },
                "required": ["path", "content"]
            }),
        ));
        tools.push(tool(
            "edit_file",
            "Replace the first exact occurrence of old_text with new_text in a workspace file. Requires edit permission.",
            json!({
                "type": "object",
                "properties": {
                    "path": {"type": "string"},
                    "old_text": {"type": "string"},
                    "new_text": {"type": "string"}
                },
                "required": ["path", "old_text", "new_text"]
            }),
        ));
        tools.push(tool(
            "search_files",
            "Search workspace text files for a literal string or regular expression (case-insensitive).",
            json!({
                "type": "object",
                "properties": {
                    "pattern": {"type": "string"},
                    "path": {"type": "string", "description": "Relative subdirectory, default '.'"}
                },
                "required": ["pattern"]
            }),
        ));
        tools.push(tool(
            "run_command",
            "Run a shell command in the workspace and return stdout/stderr. Requires full command permission.",
            json!({
                "type": "object",
                "properties": {
                    "command": {"type": "string"},
                    "cwd": {"type": "string", "description": "Relative working directory, default '.'"},
                    "timeout_seconds": {"type": "integer", "description": "1-120, default 60"}
                },
                "required": ["command"]
            }),
        ));
    }
    tools
}

fn can_write(permission: &str) -> bool {
    matches!(permission, "accept_edits" | "full" | "auto" | "bypass_permissions")
}

fn can_shell(permission: &str) -> bool {
    matches!(permission, "full" | "bypass_permissions")
}

/// Normalize a possibly-relative path and ensure it stays inside the workspace root.
pub fn resolve_in_workspace(root: &Path, rel: &str) -> Result<PathBuf> {
    let root_canon = std::fs::canonicalize(root).map_err(|e| anyhow!("Workspace '{}': {e}", root.display()))?;
    let raw = Path::new(rel.trim());
    if raw.is_absolute() {
        // Allow absolute paths only when they resolve inside the workspace.
        let candidate = if raw.exists() {
            std::fs::canonicalize(raw)?
        } else {
            let parent = raw.parent().unwrap_or(Path::new("/"));
            let pc = std::fs::canonicalize(parent).unwrap_or_else(|_| parent.to_path_buf());
            pc.join(raw.file_name().unwrap_or_default())
        };
        if candidate.starts_with(&root_canon) {
            return Ok(candidate);
        }
        bail!("Path '{}' is outside the workspace", rel);
    }
    let mut clean = PathBuf::new();
    for comp in raw.components() {
        match comp {
            Component::CurDir => {}
            Component::Normal(p) => clean.push(p),
            Component::ParentDir => {
                if !clean.pop() {
                    bail!("Path '{}' escapes the workspace", rel);
                }
            }
            Component::RootDir | Component::Prefix(_) => bail!("Invalid path '{}'", rel),
        }
    }
    let candidate = root_canon.join(&clean);
    // Resolve symlinks for existing targets or existing ancestors to prevent escapes.
    let mut probe = candidate.clone();
    let mut suffix: Vec<std::ffi::OsString> = Vec::new();
    loop {
        if probe.exists() {
            let canon = std::fs::canonicalize(&probe)?;
            let mut full = canon;
            for s in suffix.into_iter().rev() {
                full.push(s);
            }
            if !full.starts_with(&root_canon) {
                bail!("Path '{}' resolves outside the workspace", rel);
            }
            return Ok(full);
        }
        match (probe.file_name().map(|s| s.to_os_string()), probe.parent()) {
            (Some(name), Some(parent)) => {
                suffix.push(name);
                probe = parent.to_path_buf();
            }
            _ => break,
        }
    }
    Ok(candidate)
}

pub async fn run_builtin(name: &str, input: &Value, ctx: &ToolContext<'_>) -> std::result::Result<String, String> {
    match name {
        "list_skills" => {
            let skills = ctx.db.list_skills().map_err(|e| e.to_string())?;
            if skills.is_empty() {
                return Ok("No skills are installed.".into());
            }
            let lines: Vec<String> = skills
                .iter()
                .map(|s| format!("- {}: {} [{}]", s.name, s.description, if s.enabled { "enabled" } else { "disabled" }))
                .collect();
            Ok(lines.join("\n"))
        }
        "load_skill" => {
            let wanted = input.get("name").and_then(|v| v.as_str()).unwrap_or("").trim();
            if wanted.is_empty() {
                return Err("name is required".into());
            }
            let skills = ctx.db.list_skills().map_err(|e| e.to_string())?;
            let found = skills.iter().find(|s| s.name.eq_ignore_ascii_case(wanted));
            match found {
                Some(Skill { enabled: true, content, .. }) => Ok(format!("# Skill: {wanted}\n\n{content}")),
                Some(_) => Err(format!("Skill '{wanted}' is disabled")),
                None => Err(format!("Skill '{wanted}' not found. Use list_skills to see available skills.")),
            }
        }
        "fetch_url" => {
            if !ctx.settings.enable_fetch_url {
                return Err("URL fetching is disabled in settings".into());
            }
            let url = input.get("url").and_then(|v| v.as_str()).unwrap_or("").trim();
            if !(url.starts_with("http://") || url.starts_with("https://")) {
                return Err("Only http:// and https:// URLs can be fetched".into());
            }
            fetch_url(ctx.http, url).await
        }
        "web_search" => {
            if !ctx.settings.web_search_enabled && !ctx.settings.enable_fetch_url {
                return Err("Web search is disabled in settings".into());
            }
            let query = input.get("query").and_then(|v| v.as_str()).unwrap_or("").trim();
            if query.is_empty() {
                return Err("query is required".into());
            }
            let count = input
                .get("count")
                .and_then(|v| v.as_u64())
                .map(|c| c.max(1).min(20) as usize)
                .unwrap_or(5);
            let results = crate::web::search(ctx.http, query, count)
                .await
                .map_err(|e| format!("Web search failed: {e:#}"))?;
            if results.is_empty() {
                return Ok(format!("No web results found for '{query}'."));
            }
            let mut out = format!("Web results for '{query}':\n");
            for (i, r) in results.iter().enumerate() {
                let title = if r.title.trim().is_empty() { r.url.as_str() } else { r.title.trim() };
                out.push_str(&format!("\n{}. {}\n   URL: {}\n", i + 1, title, r.url));
                if !r.snippet.trim().is_empty() {
                    out.push_str(&format!("   {}\n", r.snippet.trim()));
                }
            }
            Ok(out)
        }
        "deep_research" => {
            if !ctx.settings.deep_research_enabled {
                return Err("Deep research is disabled in settings".into());
            }
            let query = input.get("query").and_then(|v| v.as_str()).unwrap_or("").trim();
            if query.is_empty() {
                return Err("query is required".into());
            }
            let value = crate::web::research(ctx.http, query)
                .await
                .map_err(|e| format!("Deep research failed: {e:#}"))?;
            let summary = value.get("summary").and_then(|v| v.as_str()).unwrap_or("");
            let mut out = summary.to_string();
            if out.trim().is_empty() {
                out = serde_json::to_string_pretty(&value).unwrap_or_else(|_| value.to_string());
            } else if let Some(sources) = value.get("sources").and_then(|v| v.as_array()) {
                if !sources.is_empty() {
                    out.push_str("\n\nSources:\n");
                    for (i, s) in sources.iter().enumerate() {
                        let title = s.get("title").and_then(|v| v.as_str()).unwrap_or("");
                        let url = s.get("url").and_then(|v| v.as_str()).unwrap_or("");
                        out.push_str(&format!("[{}] {} — {}\n", i + 1, title, url));
                    }
                }
            }
            Ok(out)
        }
        "remember" => {
            if !ctx.settings.memory_enabled {
                return Err("Memory is disabled in settings".into());
            }
            let content = input.get("content").and_then(|v| v.as_str()).unwrap_or("").trim();
            if content.is_empty() {
                return Err("content is required".into());
            }
            let content: String = content.chars().take(1000).collect();
            let mem = ctx.db.add_memory(&content).map_err(|e| e.to_string())?;
            Ok(format!("Saved to memory ({})", mem.id))
        }
        "list_directory" => {
            let root = require_workspace(ctx)?;
            let rel = input.get("path").and_then(|v| v.as_str()).unwrap_or(".");
            let dir = resolve_in_workspace(&root, rel).map_err(|e| e.to_string())?;
            let mut entries: Vec<(String, bool, u64)> = Vec::new();
            for entry in std::fs::read_dir(&dir).map_err(|e| format!("Cannot list '{}': {e}", rel))? {
                let entry = entry.map_err(|e| e.to_string())?;
                let meta = entry.metadata().ok();
                let is_dir = meta.as_ref().map(|m| m.is_dir()).unwrap_or(false);
                let size = meta.as_ref().map(|m| m.len()).unwrap_or(0);
                let name = entry.file_name().to_string_lossy().to_string();
                entries.push((name, is_dir, size));
            }
            entries.sort_by(|a, b| b.1.cmp(&a.1).then(a.0.cmp(&b.0)));
            if entries.is_empty() {
                return Ok(format!("Directory '{}' is empty.", rel));
            }
            let out: Vec<String> = entries
                .into_iter()
                .take(500)
                .map(|(n, d, s)| if d { format!("{n}/") } else { format!("{n} ({s} bytes)") })
                .collect();
            Ok(out.join("\n"))
        }
        "read_file" => {
            let root = require_workspace(ctx)?;
            let rel = input.get("path").and_then(|v| v.as_str()).unwrap_or("");
            if rel.trim().is_empty() {
                return Err("path is required".into());
            }
            let path = resolve_in_workspace(&root, rel).map_err(|e| e.to_string())?;
            let meta = std::fs::metadata(&path).map_err(|e| format!("Cannot read '{}': {e}", rel))?;
            if meta.is_dir() {
                return Err(format!("'{}' is a directory; use list_directory", rel));
            }
            if meta.len() > 2 * 1024 * 1024 {
                return Err(format!("'{}' is too large to read ({} bytes)", rel, meta.len()));
            }
            let bytes = std::fs::read(&path).map_err(|e| e.to_string())?;
            let text = String::from_utf8_lossy(&bytes).to_string();
            let start = input.get("start_line").and_then(|v| v.as_u64()).unwrap_or(1).max(1) as usize;
            let end = input.get("end_line").and_then(|v| v.as_u64()).map(|v| v as usize);
            if start == 1 && end.is_none() {
                return Ok(text);
            }
            let lines: Vec<&str> = text.lines().collect();
            let end = end.unwrap_or(lines.len()).min(lines.len());
            let mut out = String::new();
            for (i, line) in lines.iter().enumerate() {
                let n = i + 1;
                if n >= start && n <= end {
                    out.push_str(&format!("{n:>5} | {line}\n"));
                }
            }
            Ok(out)
        }
        "write_file" => {
            if !can_write(ctx.permission_mode) {
                return Err(format!(
                    "Permission denied: writing files requires edit permission (current: '{}'). Ask the user to switch the permission mode.",
                    ctx.permission_mode
                ));
            }
            let root = require_workspace(ctx)?;
            let rel = input.get("path").and_then(|v| v.as_str()).unwrap_or("");
            let content = input.get("content").and_then(|v| v.as_str()).unwrap_or("");
            if rel.trim().is_empty() {
                return Err("path is required".into());
            }
            let path = resolve_in_workspace(&root, rel).map_err(|e| e.to_string())?;
            if let Some(parent) = path.parent() {
                std::fs::create_dir_all(parent).map_err(|e| e.to_string())?;
            }
            std::fs::write(&path, content).map_err(|e| format!("Cannot write '{}': {e}", rel))?;
            Ok(format!("Wrote {} bytes to {}", content.len(), path.strip_prefix(&root).unwrap_or(&path).display()))
        }
        "edit_file" => {
            if !can_write(ctx.permission_mode) {
                return Err(format!(
                    "Permission denied: editing files requires edit permission (current: '{}').",
                    ctx.permission_mode
                ));
            }
            let root = require_workspace(ctx)?;
            let rel = input.get("path").and_then(|v| v.as_str()).unwrap_or("");
            let old = input.get("old_text").and_then(|v| v.as_str()).unwrap_or("");
            let new = input.get("new_text").and_then(|v| v.as_str()).unwrap_or("");
            if old.is_empty() {
                return Err("old_text must not be empty".into());
            }
            let path = resolve_in_workspace(&root, rel).map_err(|e| e.to_string())?;
            let text = std::fs::read_to_string(&path).map_err(|e| format!("Cannot read '{}': {e}", rel))?;
            let Some(pos) = text.find(old) else {
                return Err(format!("old_text was not found in '{}'", rel));
            };
            let mut updated = String::with_capacity(text.len() - old.len() + new.len());
            updated.push_str(&text[..pos]);
            updated.push_str(new);
            updated.push_str(&text[pos + old.len()..]);
            std::fs::write(&path, &updated).map_err(|e| e.to_string())?;
            Ok(format!("Edited {} (replaced {} chars with {} chars)", rel, old.len(), new.len()))
        }
        "search_files" => {
            let root = require_workspace(ctx)?;
            let pattern = input.get("pattern").and_then(|v| v.as_str()).unwrap_or("");
            if pattern.is_empty() {
                return Err("pattern is required".into());
            }
            let rel = input.get("path").and_then(|v| v.as_str()).unwrap_or(".");
            let base = resolve_in_workspace(&root, rel).map_err(|e| e.to_string())?;
            let re = Regex::new(&format!("(?i){}", regex::escape(pattern)))
                .or_else(|_| Regex::new(pattern))
                .map_err(|e| format!("Invalid pattern: {e}"))?;
            let mut results = Vec::new();
            let mut scanned = 0usize;
            for entry in walkdir::WalkDir::new(&base).max_depth(8).into_iter().filter_entry(|e| {
                let name = e.file_name().to_string_lossy();
                !(e.file_type().is_dir() && matches!(name.as_ref(), ".git" | "node_modules" | "target" | "build" | ".dart_tool" | "dist"))
            }) {
                let Ok(entry) = entry else { continue };
                if !entry.file_type().is_file() {
                    continue;
                }
                let meta = match entry.metadata() {
                    Ok(m) => m,
                    Err(_) => continue,
                };
                if meta.len() > 512 * 1024 {
                    continue;
                }
                scanned += 1;
                let Ok(bytes) = std::fs::read(entry.path()) else { continue };
                if bytes.iter().take(4096).any(|b| *b == 0) {
                    continue;
                }
                let text = String::from_utf8_lossy(&bytes);
                for (i, line) in text.lines().enumerate() {
                    if re.is_match(line) {
                        let relp = entry.path().strip_prefix(&root).unwrap_or(entry.path());
                        results.push(format!("{}:{}: {}", relp.display(), i + 1, line.trim().chars().take(240).collect::<String>()));
                        if results.len() >= 120 {
                            break;
                        }
                    }
                }
                if results.len() >= 120 || scanned >= 5000 {
                    break;
                }
            }
            if results.is_empty() {
                Ok(format!("No matches for '{}'", pattern))
            } else {
                Ok(results.join("\n"))
            }
        }
        "run_command" => {
            if !can_shell(ctx.permission_mode) {
                return Err(format!(
                    "Permission denied: running commands requires 'full' permission mode (current: '{}').",
                    ctx.permission_mode
                ));
            }
            let root = require_workspace(ctx)?;
            let command = input.get("command").and_then(|v| v.as_str()).unwrap_or("");
            if command.trim().is_empty() {
                return Err("command is required".into());
            }
            let rel = input.get("cwd").and_then(|v| v.as_str()).unwrap_or(".");
            let cwd = resolve_in_workspace(&root, rel).unwrap_or(root.clone());
            let timeout_s = input.get("timeout_seconds").and_then(|v| v.as_u64()).unwrap_or(60).clamp(1, 120);
            // Use the platform shell: cmd.exe on Windows, bash elsewhere.
            let mut shell = if cfg!(windows) {
                let mut c = tokio::process::Command::new("cmd");
                c.arg("/C").arg(command);
                c
            } else {
                let mut c = tokio::process::Command::new("bash");
                c.arg("-lc").arg(command);
                c
            };
            let output = tokio::time::timeout(
                Duration::from_secs(timeout_s),
                shell.current_dir(&cwd).output(),
            )
            .await
            .map_err(|_| format!("Command timed out after {timeout_s}s"))?
            .map_err(|e| format!("Failed to start command: {e}"))?;
            let mut out = String::new();
            let stdout = String::from_utf8_lossy(&output.stdout);
            let stderr = String::from_utf8_lossy(&output.stderr);
            if !stdout.trim().is_empty() {
                out.push_str(&stdout.chars().take(16000).collect::<String>());
            }
            if !stderr.trim().is_empty() {
                if !out.is_empty() {
                    out.push('\n');
                }
                out.push_str("stderr:\n");
                out.push_str(&stderr.chars().take(4000).collect::<String>());
            }
            if out.is_empty() {
                out.push_str("(no output)");
            }
            let code = output.status.code().unwrap_or(-1);
            if !output.status.success() {
                return Err(format!("Exit code {code}\n{out}"));
            }
            Ok(format!("Exit code 0\n{out}"))
        }
        other => Err(format!("Unknown tool: {other}")),
    }
}

fn require_workspace(ctx: &ToolContext<'_>) -> std::result::Result<PathBuf, String> {
    ctx.workspace
        .clone()
        .ok_or_else(|| "No workspace folder is configured for this conversation".to_string())
}

async fn fetch_url(client: &reqwest::Client, url: &str) -> std::result::Result<String, String> {
    let (final_url, title, text) = crate::web::fetch_page(client, url)
        .await
        .map_err(|e| format!("Fetch failed: {e:#}"))?;
    let mut text = text;
    if text.chars().count() > 60000 {
        text = text.chars().take(60000).collect::<String>() + "\n…[truncated]";
    }
    let mut out = format!("URL: {url}\nFinal URL: {final_url}\n");
    if !title.trim().is_empty() {
        out.push_str(&format!("Title: {}\n", title.trim()));
    }
    out.push_str("\n");
    out.push_str(&text);
    Ok(out)
}

pub fn html_to_text(html: &str) -> String {
    let mut s = html.to_string();
    for pat in [
        r"(?is)<script[^>]*>.*?</script>",
        r"(?is)<style[^>]*>.*?</style>",
        r"(?is)<noscript[^>]*>.*?</noscript>",
        r"(?is)<svg[^>]*>.*?</svg>",
        r"(?s)<!--.*?-->",
    ] {
        if let Ok(re) = Regex::new(pat) {
            s = re.replace_all(&s, " ").to_string();
        }
    }
    if let Ok(re) = Regex::new(r"(?i)<(br|/p|/div|/li|/h[1-6]|/tr|/section|/article)[^>]*>") {
        s = re.replace_all(&s, "\n").to_string();
    }
    if let Ok(re) = Regex::new(r"(?s)<[^>]+>") {
        s = re.replace_all(&s, " ").to_string();
    }
    let s = s
        .replace("&nbsp;", " ")
        .replace("&amp;", "&")
        .replace("&lt;", "<")
        .replace("&gt;", ">")
        .replace("&quot;", "\"")
        .replace("&#39;", "'")
        .replace("&apos;", "'");
    let lines: Vec<String> = s
        .lines()
        .map(|l| l.split_whitespace().collect::<Vec<_>>().join(" "))
        .filter(|l| !l.is_empty())
        .collect();
    let mut out = lines.join("\n");
    if out.chars().count() > 50000 {
        out = out.chars().take(50000).collect::<String>() + "\n…[truncated]";
    }
    out
}
