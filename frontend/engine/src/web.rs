// Web search / research / browser helper module.
use crate::state::AppState;
use anyhow::{anyhow, bail, Result};
use axum::extract::{Query, State};
use axum::http::StatusCode;
use axum::response::{IntoResponse, Response};
use axum::routing::{get, post};
use axum::{Json, Router};
use futures_util::StreamExt;
use regex::Regex;
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use std::time::Duration;

const BROWSER_UA: &str = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36";
const MAX_FETCH_BYTES: usize = 3 * 1024 * 1024;
const MAX_PAGE_CHARS: usize = 80_000;
const MAX_SNIPPET_CHARS: usize = 600;

#[derive(Clone, Debug, Serialize, Deserialize, PartialEq)]
pub struct SearchResult {
    pub title: String,
    pub url: String,
    pub snippet: String,
}

// ---------------------------------------------------------------------------
// Local HTTP error type
// ---------------------------------------------------------------------------

pub struct WebError {
    status: StatusCode,
    message: String,
}

impl WebError {
    fn new(status: StatusCode, message: impl Into<String>) -> Self {
        Self { status, message: message.into() }
    }
    fn bad(message: impl Into<String>) -> Self {
        Self::new(StatusCode::BAD_REQUEST, message)
    }
    fn internal(e: impl std::fmt::Display) -> Self {
        Self::new(StatusCode::INTERNAL_SERVER_ERROR, e.to_string())
    }
}

impl From<anyhow::Error> for WebError {
    fn from(e: anyhow::Error) -> Self {
        Self::internal(format!("{e:#}"))
    }
}

impl IntoResponse for WebError {
    fn into_response(self) -> Response {
        (self.status, Json(json!({ "error": self.message }))).into_response()
    }
}

// ---------------------------------------------------------------------------
// Helpers: URL validation, entities, HTML -> text
// ---------------------------------------------------------------------------

fn allow_local_fetch() -> bool {
    std::env::var("CLAUDE_CLONE_ALLOW_LOCAL_FETCH")
        .map(|v| {
            let t = v.trim().to_lowercase();
            t == "1" || t == "true" || t == "yes"
        })
        .unwrap_or(false)
}

fn is_blocked_host(host: &str) -> bool {
    let h = host.trim().trim_start_matches('[').trim_end_matches(']').trim_end_matches('.').to_lowercase();
    if h.is_empty() {
        return true;
    }
    if h == "localhost"
        || h.ends_with(".localhost")
        || h == "localhost.localdomain"
        || h == "ip6-localhost"
        || h == "ip6-loopback"
    {
        return true;
    }
    if let Ok(ip) = h.parse::<std::net::Ipv4Addr>() {
        return ip.is_loopback()
            || ip.is_private()
            || ip.is_link_local()
            || ip.is_unspecified()
            || ip.is_broadcast()
            || ip.octets()[0] == 0;
    }
    if let Ok(ip) = h.parse::<std::net::Ipv6Addr>() {
        if ip.is_loopback() || ip.is_unspecified() || ip.is_unique_local() || ip.is_unicast_link_local() {
            return true;
        }
        if let Some(v4) = ip.to_ipv4_mapped() {
            return is_blocked_host(&v4.to_string());
        }
        return false;
    }
    // Numeric/obfuscated IPv4 forms such as 2130706433 or 127.1.
    if h.chars().all(|c| c.is_ascii_digit() || c == '.') {
        return true;
    }
    if let Some(hex) = h.strip_prefix("0x") {
        if !hex.is_empty() && hex.chars().all(|c| c.is_ascii_hexdigit()) {
            return true;
        }
    }
    false
}

pub fn validate_fetch_url(raw: &str) -> Result<reqwest::Url> {
    let trimmed = raw.trim();
    if trimmed.is_empty() {
        bail!("url is required");
    }
    let parsed = reqwest::Url::parse(trimmed).map_err(|e| anyhow!("Invalid URL: {e}"))?;
    match parsed.scheme() {
        "http" | "https" => {}
        other => bail!("Only http:// and https:// URLs can be fetched (got '{other}')"),
    }
    let host = parsed.host_str().ok_or_else(|| anyhow!("URL has no host"))?;
    if !allow_local_fetch() && is_blocked_host(host) {
        bail!("Blocked local/private address '{host}'. Set CLAUDE_CLONE_ALLOW_LOCAL_FETCH=1 to allow local fetches.");
    }
    Ok(parsed)
}

fn collapse_whitespace(s: &str) -> String {
    s.split_whitespace().collect::<Vec<_>>().join(" ")
}

fn decode_entities(input: &str) -> String {
    let mut s = input.to_string();
    if let Ok(re) = Regex::new(r"&#(x?[0-9A-Fa-f]+);") {
        s = re
            .replace_all(&s, |caps: &regex::Captures| {
                let raw = caps.get(1).map(|m| m.as_str()).unwrap_or("");
                let code = if let Some(hex) = raw.strip_prefix('x').or_else(|| raw.strip_prefix('X')) {
                    u32::from_str_radix(hex, 16).ok()
                } else {
                    raw.parse::<u32>().ok()
                };
                code.and_then(char::from_u32).map(|c| c.to_string()).unwrap_or_default()
            })
            .to_string();
    }
    let replacements = [
        ("&nbsp;", " "),
        ("&amp;", "&"),
        ("&lt;", "<"),
        ("&gt;", ">"),
        ("&quot;", "\""),
        ("&apos;", "'"),
        ("&#39;", "'"),
        ("&mdash;", "—"),
        ("&ndash;", "–"),
        ("&hellip;", "…"),
        ("&rsquo;", "\u{2019}"),
        ("&lsquo;", "\u{2018}"),
        ("&ldquo;", "\u{201c}"),
        ("&rdquo;", "\u{201d}"),
        ("&copy;", "©"),
        ("&reg;", "®"),
        ("&trade;", "™"),
    ];
    for (from, to) in replacements {
        if s.contains(from) {
            s = s.replace(from, to);
        }
    }
    s
}

fn strip_tags_inline(html: &str) -> String {
    let mut s = html.to_string();
    if let Ok(re) = Regex::new(r"(?is)<script[^>]*>.*?</script>") {
        s = re.replace_all(&s, " ").to_string();
    }
    if let Ok(re) = Regex::new(r"(?is)<style[^>]*>.*?</style>") {
        s = re.replace_all(&s, " ").to_string();
    }
    if let Ok(re) = Regex::new(r"(?s)<[^>]+>") {
        s = re.replace_all(&s, " ").to_string();
    }
    collapse_whitespace(&decode_entities(&s))
}

fn html_to_readable(html: &str) -> String {
    let mut s = html.to_string();
    for pat in [
        r"(?is)<script[^>]*>.*?</script>",
        r"(?is)<style[^>]*>.*?</style>",
        r"(?is)<noscript[^>]*>.*?</noscript>",
        r"(?is)<svg[^>]*>.*?</svg>",
        r"(?is)<template[^>]*>.*?</template>",
        r"(?s)<!--.*?-->",
    ] {
        if let Ok(re) = Regex::new(pat) {
            s = re.replace_all(&s, " ").to_string();
        }
    }
    if let Ok(re) = Regex::new(r"(?i)</?(?:br|p|div|li|ul|ol|h[1-6]|tr|td|th|table|section|article|header|footer|nav|blockquote|pre|hr|form|main|aside|figure|figcaption|dd|dt|dl)[^>]*>") {
        s = re.replace_all(&s, "\n").to_string();
    }
    if let Ok(re) = Regex::new(r"(?s)<[^>]+>") {
        s = re.replace_all(&s, " ").to_string();
    }
    let decoded = decode_entities(&s);
    let lines: Vec<String> = decoded
        .lines()
        .map(|l| l.split_whitespace().collect::<Vec<_>>().join(" "))
        .filter(|l| !l.is_empty())
        .collect();
    let mut out = lines.join("\n");
    if out.chars().count() > MAX_PAGE_CHARS {
        out = out.chars().take(MAX_PAGE_CHARS).collect::<String>();
        out.push_str("\n…[truncated]");
    }
    out
}

fn extract_title(html: &str) -> String {
    let re = match Regex::new(r"(?is)<title[^>]*>(.*?)</title>") {
        Ok(r) => r,
        Err(_) => return String::new(),
    };
    if let Some(caps) = re.captures(html) {
        let raw = caps.get(1).map(|m| m.as_str()).unwrap_or("");
        let title = strip_tags_inline(raw);
        return title.chars().take(300).collect();
    }
    String::new()
}

fn cap_chars(s: &str, max: usize) -> String {
    if s.chars().count() > max {
        let mut out: String = s.chars().take(max).collect();
        out.push_str("\n…[truncated]");
        out
    } else {
        s.to_string()
    }
}

fn clean_query(query: &str) -> Result<String> {
    let q: String = query.trim().chars().take(500).collect();
    if q.trim().is_empty() {
        bail!("query is required");
    }
    Ok(q)
}

// ---------------------------------------------------------------------------
// fetch_page
// ---------------------------------------------------------------------------

pub async fn fetch_page(http: &reqwest::Client, url: &str) -> Result<(String, String, String)> {
    let parsed = validate_fetch_url(url)?;
    let resp = http
        .get(parsed)
        .header("User-Agent", BROWSER_UA)
        .header("Accept", "text/html,application/xhtml+xml,application/xml;q=0.9,text/plain;q=0.8,*/*;q=0.5")
        .header("Accept-Language", "en-US,en;q=0.7")
        .timeout(Duration::from_secs(20))
        .send()
        .await
        .map_err(|e| anyhow!("Fetch failed: {e}"))?;

    let status = resp.status();
    if !status.is_success() {
        bail!("Fetch failed with HTTP {status}");
    }
    let final_url = resp.url().to_string();
    if !allow_local_fetch() {
        if let Some(host) = resp.url().host_str() {
            if is_blocked_host(host) {
                bail!("Blocked redirect to local/private address: {final_url}");
            }
        }
    }
    let content_type = resp
        .headers()
        .get("content-type")
        .and_then(|v| v.to_str().ok())
        .unwrap_or("")
        .to_lowercase();

    let mut stream = resp.bytes_stream();
    let mut buf: Vec<u8> = Vec::new();
    while let Some(chunk) = stream.next().await {
        let chunk = chunk.map_err(|e| anyhow!("Read failed: {e}"))?;
        if buf.len() >= MAX_FETCH_BYTES {
            break;
        }
        let remaining = MAX_FETCH_BYTES - buf.len();
        if chunk.len() > remaining {
            buf.extend_from_slice(&chunk[..remaining]);
            break;
        }
        buf.extend_from_slice(&chunk);
    }
    let body = String::from_utf8_lossy(&buf).to_string();
    let trimmed_low = body.trim_start().to_lowercase();
    let is_html = content_type.contains("html")
        || trimmed_low.starts_with("<!doctype html")
        || trimmed_low.starts_with("<html")
        || trimmed_low.starts_with("<head");
    if is_html {
        let title = extract_title(&body);
        let text = html_to_readable(&body);
        Ok((final_url, title, text))
    } else if content_type.is_empty()
        || content_type.contains("text/")
        || content_type.contains("json")
        || content_type.contains("xml")
        || content_type.contains("javascript")
    {
        Ok((final_url, String::new(), cap_chars(&body, MAX_PAGE_CHARS)))
    } else {
        bail!("Unsupported content type: {content_type}");
    }
}

// ---------------------------------------------------------------------------
// search
// ---------------------------------------------------------------------------

async fn brave_search(http: &reqwest::Client, query: &str, count: usize, key: &str) -> Result<Vec<SearchResult>> {
    let count_s = count.to_string();
    let resp = http
        .get("https://api.search.brave.com/res/v1/web/search")
        .query(&[("q", query), ("count", count_s.as_str())])
        .header("X-Subscription-Token", key)
        .header("Accept", "application/json")
        .header("User-Agent", BROWSER_UA)
        .timeout(Duration::from_secs(20))
        .send()
        .await
        .map_err(|e| anyhow!("Brave search request failed: {e}"))?;
    let status = resp.status();
    if !status.is_success() {
        bail!("Brave search failed with HTTP {status}");
    }
    let v: Value = resp.json().await.map_err(|e| anyhow!("Brave search returned invalid JSON: {e}"))?;
    let mut out = Vec::new();
    if let Some(items) = v.pointer("/web/results").and_then(|r| r.as_array()) {
        for item in items {
            let title = item.get("title").and_then(|x| x.as_str()).unwrap_or("");
            let url = item.get("url").and_then(|x| x.as_str()).unwrap_or("");
            let desc = item.get("description").and_then(|x| x.as_str()).unwrap_or("");
            if url.is_empty() {
                continue;
            }
            out.push(SearchResult {
                title: strip_tags_inline(title),
                url: url.to_string(),
                snippet: strip_tags_inline(desc),
            });
            if out.len() >= count {
                break;
            }
        }
    }
    Ok(out)
}

async fn tavily_search(http: &reqwest::Client, query: &str, count: usize, key: &str) -> Result<Vec<SearchResult>> {
    let body = json!({
        "api_key": key,
        "query": query,
        "max_results": count,
    });
    let resp = http
        .post("https://api.tavily.com/search")
        .header("Content-Type", "application/json")
        .header("User-Agent", BROWSER_UA)
        .timeout(Duration::from_secs(20))
        .json(&body)
        .send()
        .await
        .map_err(|e| anyhow!("Tavily search request failed: {e}"))?;
    let status = resp.status();
    if !status.is_success() {
        bail!("Tavily search failed with HTTP {status}");
    }
    let v: Value = resp.json().await.map_err(|e| anyhow!("Tavily search returned invalid JSON: {e}"))?;
    let mut out = Vec::new();
    if let Some(items) = v.get("results").and_then(|r| r.as_array()) {
        for item in items {
            let title = item.get("title").and_then(|x| x.as_str()).unwrap_or("");
            let url = item.get("url").and_then(|x| x.as_str()).unwrap_or("");
            let content = item.get("content").and_then(|x| x.as_str()).unwrap_or("");
            if url.is_empty() {
                continue;
            }
            out.push(SearchResult {
                title: strip_tags_inline(title),
                url: url.to_string(),
                snippet: strip_tags_inline(content),
            });
            if out.len() >= count {
                break;
            }
        }
    }
    Ok(out)
}

fn decode_ddg_url(href: &str) -> String {
    let mut url = decode_entities(href.trim());
    if url.starts_with("//") {
        url = format!("https:{url}");
    } else if url.starts_with("/l/?") || url.starts_with("/l?") {
        url = format!("https://duckduckgo.com{url}");
    }
    if url.contains("uddg=") {
        if let Ok(parsed) = reqwest::Url::parse(&url) {
            for (k, v) in parsed.query_pairs() {
                if k == "uddg" {
                    return v.into_owned();
                }
            }
        }
        // Fallback manual extraction.
        if let Some(idx) = url.find("uddg=") {
            let rest = &url[idx + 5..];
            let encoded = rest.split('&').next().unwrap_or(rest);
            if let Ok(parsed) = reqwest::Url::parse(&format!("https://example.invalid/?u={encoded}")) {
                for (k, v) in parsed.query_pairs() {
                    if k == "u" {
                        return v.into_owned();
                    }
                }
            }
        }
    }
    url
}

fn parse_ddg_html(html: &str, count: usize) -> Vec<SearchResult> {
    let mut out: Vec<SearchResult> = Vec::new();
    let anchor_re = match Regex::new(r#"(?is)<a\b[^>]*class="[^"]*result__a[^"]*"[^>]*>(.*?)</a>"#) {
        Ok(r) => r,
        Err(_) => return out,
    };
    let href_re = Regex::new(r#"(?i)href="([^"]+)""#).ok();
    let mut urls: Vec<String> = Vec::new();
    let mut titles: Vec<String> = Vec::new();
    for caps in anchor_re.captures_iter(html) {
        let whole = caps.get(0).map(|m| m.as_str()).unwrap_or("");
        let inner = caps.get(1).map(|m| m.as_str()).unwrap_or("");
        let href = href_re
            .as_ref()
            .and_then(|re| re.captures(whole))
            .and_then(|c| c.get(1))
            .map(|m| m.as_str())
            .unwrap_or("");
        if href.is_empty() {
            continue;
        }
        urls.push(decode_ddg_url(href));
        titles.push(strip_tags_inline(inner));
        if urls.len() >= count {
            break;
        }
    }
    if urls.is_empty() {
        return out;
    }
    let mut snippets: Vec<String> = Vec::new();
    for pat in [
        r#"(?is)<a\b[^>]*class="[^"]*result__snippet[^"]*"[^>]*>(.*?)</a>"#,
        r#"(?is)<div\b[^>]*class="[^"]*result__snippet[^"]*"[^>]*>(.*?)</div>"#,
        r#"(?is)<span\b[^>]*class="[^"]*result__snippet[^"]*"[^>]*>(.*?)</span>"#,
    ] {
        if !snippets.is_empty() {
            break;
        }
        if let Ok(re) = Regex::new(pat) {
            for caps in re.captures_iter(html) {
                let inner = caps.get(1).map(|m| m.as_str()).unwrap_or("");
                snippets.push(strip_tags_inline(inner));
                if snippets.len() >= urls.len() {
                    break;
                }
            }
        }
    }
    for (i, (title, url)) in titles.into_iter().zip(urls.into_iter()).enumerate() {
        if url.is_empty() || url.starts_with("javascript:") {
            continue;
        }
        out.push(SearchResult {
            title: if title.is_empty() { url.clone() } else { title },
            url,
            snippet: snippets.get(i).cloned().unwrap_or_default(),
        });
    }
    out
}

async fn ddg_scrape(http: &reqwest::Client, query: &str, count: usize) -> Result<Vec<SearchResult>> {
    let resp = http
        .get("https://html.duckduckgo.com/html/")
        .query(&[("q", query)])
        .header("User-Agent", BROWSER_UA)
        .header("Accept", "text/html,application/xhtml+xml")
        .header("Accept-Language", "en-US,en;q=0.7")
        .timeout(Duration::from_secs(20))
        .send()
        .await
        .map_err(|e| anyhow!("DuckDuckGo request failed: {e}"))?;
    let status = resp.status();
    if !status.is_success() {
        bail!("DuckDuckGo HTML search failed with HTTP {status}");
    }
    let body = resp.text().await.map_err(|e| anyhow!("DuckDuckGo read failed: {e}"))?;
    let results = parse_ddg_html(&body, count);
    if results.is_empty() {
        bail!("DuckDuckGo HTML search returned no results");
    }
    Ok(results)
}

fn collect_related(item: &Value, out: &mut Vec<SearchResult>, count: usize) {
    if out.len() >= count {
        return;
    }
    if let Some(topics) = item.get("Topics").and_then(|t| t.as_array()) {
        for t in topics {
            collect_related(t, out, count);
            if out.len() >= count {
                return;
            }
        }
        return;
    }
    let url = item.get("FirstURL").and_then(|u| u.as_str()).unwrap_or("");
    let text = item.get("Text").and_then(|t| t.as_str()).unwrap_or("");
    if url.is_empty() || text.is_empty() {
        return;
    }
    let title = text.split(" - ").next().unwrap_or(text);
    out.push(SearchResult {
        title: strip_tags_inline(title).chars().take(160).collect(),
        url: url.to_string(),
        snippet: strip_tags_inline(text),
    });
}

async fn ddg_instant_answer(http: &reqwest::Client, query: &str, count: usize) -> Result<Vec<SearchResult>> {
    let resp = http
        .get("https://api.duckduckgo.com/")
        .query(&[
            ("q", query),
            ("format", "json"),
            ("no_html", "1"),
            ("skip_disambig", "1"),
        ])
        .header("User-Agent", BROWSER_UA)
        .header("Accept", "application/json")
        .timeout(Duration::from_secs(20))
        .send()
        .await
        .map_err(|e| anyhow!("DuckDuckGo Instant Answer request failed: {e}"))?;
    let status = resp.status();
    if !status.is_success() {
        bail!("DuckDuckGo Instant Answer failed with HTTP {status}");
    }
    let v: Value = resp.json().await.map_err(|e| anyhow!("DuckDuckGo Instant Answer returned invalid JSON: {e}"))?;
    let mut out: Vec<SearchResult> = Vec::new();
    let abstract_text = v.get("AbstractText").and_then(|x| x.as_str()).unwrap_or("");
    let abstract_url = v.get("AbstractURL").and_then(|x| x.as_str()).unwrap_or("");
    let heading = v.get("Heading").and_then(|x| x.as_str()).unwrap_or("");
    if !abstract_text.is_empty() && !abstract_url.is_empty() {
        out.push(SearchResult {
            title: if heading.is_empty() { "Instant Answer".to_string() } else { strip_tags_inline(heading) },
            url: abstract_url.to_string(),
            snippet: strip_tags_inline(abstract_text),
        });
    }
    if let Some(results) = v.get("Results").and_then(|x| x.as_array()) {
        for item in results {
            if out.len() >= count {
                break;
            }
            collect_related(item, &mut out, count);
        }
    }
    if let Some(topics) = v.get("RelatedTopics").and_then(|x| x.as_array()) {
        for item in topics {
            if out.len() >= count {
                break;
            }
            collect_related(item, &mut out, count);
        }
    }
    // Dedupe by URL.
    let mut seen = std::collections::HashSet::new();
    out.retain(|r| seen.insert(r.url.clone()));
    out.truncate(count);
    Ok(out)
}

pub async fn search(http: &reqwest::Client, query: &str, count: usize) -> Result<Vec<SearchResult>> {
    let q = clean_query(query)?;
    let count = count.max(1).min(20);

    if let Ok(key) = std::env::var("BRAVE_SEARCH_API_KEY") {
        let key = key.trim();
        if !key.is_empty() {
            match brave_search(http, &q, count, key).await {
                Ok(results) if !results.is_empty() => return Ok(results),
                Ok(_) => {}
                Err(e) => tracing::warn!("Brave search failed, trying fallback: {e:#}"),
            }
        }
    }
    if let Ok(key) = std::env::var("TAVILY_API_KEY") {
        let key = key.trim();
        if !key.is_empty() {
            match tavily_search(http, &q, count, key).await {
                Ok(results) if !results.is_empty() => return Ok(results),
                Ok(_) => {}
                Err(e) => tracing::warn!("Tavily search failed, trying fallback: {e:#}"),
            }
        }
    }

    let scrape_result = ddg_scrape(http, &q, count).await;
    match scrape_result {
        Ok(results) if !results.is_empty() => return Ok(results),
        Ok(_) => {}
        Err(e) => tracing::warn!("DuckDuckGo HTML scrape failed, falling back to Instant Answer: {e:#}"),
    }
    ddg_instant_answer(http, &q, count).await
}

// ---------------------------------------------------------------------------
// research
// ---------------------------------------------------------------------------

fn looks_codeish(q: &str) -> bool {
    let low = q.to_lowercase();
    [
        "github",
        "source code",
        "code",
        "api",
        "sdk",
        "library",
        "framework",
        "crate",
        "npm",
        "pip",
        "python",
        "rust",
        "javascript",
        "typescript",
        "java",
        "kotlin",
        "function",
        "compile",
        "compiler",
        "error",
        "exception",
        "install",
        "repository",
        "programming",
        "syntax",
    ]
    .iter()
    .any(|kw| low.contains(kw))
}

pub async fn research(http: &reqwest::Client, query: &str) -> Result<Value> {
    let q = clean_query(query)?;
    let mut queries: Vec<String> = vec![
        q.clone(),
        format!("{q} overview"),
        format!("{q} latest details"),
    ];
    if looks_codeish(&q) {
        queries.push(format!("site:github.com {q}"));
    }

    let searches = futures_util::future::join_all(queries.iter().map(|sq| search(http, sq, 6))).await;
    let mut candidates: Vec<SearchResult> = Vec::new();
    for res in searches.into_iter().flatten() {
        for item in res {
            if !candidates.iter().any(|c| c.url == item.url) {
                candidates.push(item);
            }
        }
    }
    candidates.truncate(6);

    let fetch_targets: Vec<SearchResult> = candidates.iter().take(4).cloned().collect();
    let fetched = futures_util::future::join_all(fetch_targets.iter().map(|r| fetch_page(http, &r.url))).await;
    let mut excerpts: Vec<Option<String>> = vec![None; candidates.len()];
    for (i, res) in fetched.into_iter().enumerate() {
        if let Ok((_final_url, _title, text)) = res {
            let excerpt: String = text.chars().take(MAX_SNIPPET_CHARS).collect();
            excerpts[i] = Some(collapse_whitespace(&excerpt));
        }
    }

    let sources: Vec<Value> = candidates
        .iter()
        .enumerate()
        .map(|(i, r)| {
            json!({
                "title": r.title,
                "url": r.url,
                "snippet": r.snippet,
                "excerpt": excerpts[i].clone().unwrap_or_default(),
            })
        })
        .collect();

    let mut summary = String::new();
    summary.push_str(&format!("# Research: {q}\n\n"));
    if candidates.is_empty() {
        summary.push_str("No search results were found for this query.\n");
    } else {
        summary.push_str(&format!(
            "_{} source(s) gathered from {} search queries; top {} page(s) fetched._\n\n## Findings\n\n",
            candidates.len(),
            queries.len(),
            fetched_count(&excerpts)
        ));
        for (i, r) in candidates.iter().enumerate() {
            let n = i + 1;
            let cite = format!("[{n}]");
            summary.push_str(&format!("### {n}. {} {cite}\n\n", if r.title.is_empty() { r.url.as_str() } else { r.title.as_str() }));
            summary.push_str(&format!("- URL: {}\n", r.url));
            if !r.snippet.is_empty() {
                summary.push_str(&format!("- Snippet: {}\n", r.snippet));
            }
            if let Some(Some(ex)) = excerpts.get(i) {
                if !ex.is_empty() {
                    summary.push_str(&format!("- Excerpt: {ex}\n"));
                }
            }
            summary.push('\n');
        }
        summary.push_str("## Sources\n\n");
        for (i, r) in candidates.iter().enumerate() {
            let title = if r.title.is_empty() { r.url.as_str() } else { r.title.as_str() };
            summary.push_str(&format!("[{}] {} — {}\n", i + 1, title, r.url));
        }
    }

    Ok(json!({
        "query": q,
        "summary": summary,
        "sources": sources,
        "queries": queries,
    }))
}

fn fetched_count(excerpts: &[Option<String>]) -> usize {
    excerpts.iter().filter(|e| matches!(e, Some(s) if !s.is_empty())).count()
}

// ---------------------------------------------------------------------------
// Routes
// ---------------------------------------------------------------------------

#[derive(Debug, Deserialize, Default)]
struct WebSearchQuery {
    q: Option<String>,
    query: Option<String>,
    count: Option<usize>,
}

async fn web_search_route(
    State(state): State<AppState>,
    Query(params): Query<WebSearchQuery>,
) -> std::result::Result<Json<Value>, WebError> {
    let raw = params.query.or(params.q).unwrap_or_default();
    let q = clean_query(&raw).map_err(|e| WebError::bad(format!("{e}")))?;
    let count = params.count.unwrap_or(5).clamp(1, 20);
    let results = search(&state.http, &q, count).await?;
    Ok(Json(json!({ "query": q, "results": results })))
}

async fn web_fetch_route(
    State(state): State<AppState>,
    Json(body): Json<Value>,
) -> std::result::Result<Json<Value>, WebError> {
    let url = body
        .get("url")
        .and_then(|v| v.as_str())
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .ok_or_else(|| WebError::bad("url is required"))?;
    let (final_url, title, text) = fetch_page(&state.http, url).await?;
    Ok(Json(json!({
        "url": url,
        "final_url": final_url,
        "title": title,
        "text": text,
    })))
}

async fn web_research_route(
    State(state): State<AppState>,
    Json(body): Json<Value>,
) -> std::result::Result<Json<Value>, WebError> {
    let query = body
        .get("query")
        .or_else(|| body.get("q"))
        .and_then(|v| v.as_str())
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .ok_or_else(|| WebError::bad("query is required"))?;
    let result = research(&state.http, query).await?;
    Ok(Json(result))
}

pub fn routes() -> Router<AppState> {
    Router::new()
        .route("/web/search", get(web_search_route))
        .route("/web/fetch", post(web_fetch_route))
        .route("/web/research", post(web_research_route))
}
