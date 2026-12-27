use crate::models::{AttachmentInput, Block, ResolvedAttachment};
use anyhow::{anyhow, bail, Result};
use base64::Engine;
use std::path::Path;

pub const MAX_ATTACHMENT_BYTES: usize = 8 * 1024 * 1024;
pub const MAX_ATTACHMENTS: usize = 8;

fn ext_of(name: &str) -> String {
    Path::new(name)
        .extension()
        .and_then(|e| e.to_str())
        .unwrap_or("")
        .to_lowercase()
}

pub fn mime_from_name(name: &str) -> String {
    match ext_of(name).as_str() {
        "png" => "image/png",
        "jpg" | "jpeg" => "image/jpeg",
        "gif" => "image/gif",
        "webp" => "image/webp",
        "pdf" => "application/pdf",
        "json" => "application/json",
        "csv" => "text/csv",
        "html" | "htm" => "text/html",
        "md" | "markdown" => "text/markdown",
        "txt" | "log" => "text/plain",
        "rs" => "text/x-rust",
        "py" => "text/x-python",
        "js" | "mjs" | "cjs" => "text/javascript",
        "ts" | "tsx" => "text/typescript",
        "jsx" => "text/jsx",
        "dart" => "text/x-dart",
        "go" => "text/x-go",
        "java" => "text/x-java",
        "c" | "h" => "text/x-c",
        "cpp" | "cc" | "hpp" => "text/x-c++",
        "css" => "text/css",
        "xml" => "application/xml",
        "yaml" | "yml" => "text/yaml",
        "toml" => "text/toml",
        "sh" | "bash" => "text/x-shellscript",
        "sql" => "text/x-sql",
        "svg" => "image/svg+xml",
        _ => "text/plain",
    }
    .to_string()
}

pub fn is_image_mime(mime: &str) -> bool {
    matches!(mime, "image/png" | "image/jpeg" | "image/gif" | "image/webp")
}

fn decode_data_url(s: &str) -> Option<(String, String)> {
    let rest = s.strip_prefix("data:")?;
    let (meta, data) = rest.split_once(',')?;
    let mime = meta.split(';').next().unwrap_or("text/plain").to_string();
    if meta.contains(";base64") {
        Some((mime, data.to_string()))
    } else {
        let decoded = percent_decode(data);
        let b64 = base64::engine::general_purpose::STANDARD.encode(decoded.as_bytes());
        Some((mime, b64))
    }
}

fn percent_decode(s: &str) -> String {
    let bytes = s.as_bytes();
    let mut out = Vec::with_capacity(bytes.len());
    let mut i = 0;
    while i < bytes.len() {
        if bytes[i] == b'%' && i + 2 < bytes.len() {
            if let Ok(v) = u8::from_str_radix(&s[i + 1..i + 3], 16) {
                out.push(v);
                i += 3;
                continue;
            }
        }
        out.push(bytes[i]);
        i += 1;
    }
    String::from_utf8_lossy(&out).to_string()
}

pub fn resolve_attachments(inputs: &[AttachmentInput]) -> Result<Vec<ResolvedAttachment>> {
    if inputs.len() > MAX_ATTACHMENTS {
        bail!("Too many attachments (max {MAX_ATTACHMENTS})");
    }
    let mut out = Vec::new();
    for input in inputs {
        out.push(resolve_one(input)?);
    }
    Ok(out)
}

fn resolve_one(input: &AttachmentInput) -> Result<ResolvedAttachment> {
    // 1) File on disk.
    if let Some(path) = input.path.as_deref().filter(|p| !p.trim().is_empty()) {
        let p = Path::new(path);
        let meta = std::fs::metadata(p).map_err(|e| anyhow!("Attachment '{}': {e}", path))?;
        if meta.len() as usize > MAX_ATTACHMENT_BYTES {
            bail!("Attachment '{}' is too large (max {} MB)", path, MAX_ATTACHMENT_BYTES / 1024 / 1024);
        }
        let bytes = std::fs::read(p)?;
        let name = input
            .name
            .clone()
            .filter(|n| !n.trim().is_empty())
            .unwrap_or_else(|| p.file_name().and_then(|f| f.to_str()).unwrap_or("attachment").to_string());
        let mime = input.mime.clone().filter(|m| !m.trim().is_empty()).unwrap_or_else(|| mime_from_name(&name));
        if is_image_mime(&mime) || mime == "application/pdf" {
            let kind = if mime == "application/pdf" { "pdf".into() } else { "image".into() };
            return Ok(ResolvedAttachment {
                name,
                mime,
                kind,
                text: None,
                data_base64: Some(base64::engine::general_purpose::STANDARD.encode(&bytes)),
                size: bytes.len(),
            });
        }
        let text = String::from_utf8_lossy(&bytes).to_string();
        return Ok(ResolvedAttachment {
            name,
            mime,
            kind: "text".into(),
            text: Some(text),
            data_base64: None,
            size: bytes.len(),
        });
    }

    // 2) Inline content.
    let raw = input.content.clone().unwrap_or_default();
    let name = input
        .name
        .clone()
        .filter(|n| !n.trim().is_empty())
        .unwrap_or_else(|| "pasted.txt".to_string());
    let mut mime = input.mime.clone().filter(|m| !m.trim().is_empty()).unwrap_or_else(|| mime_from_name(&name));

    if raw.starts_with("data:") {
        if let Some((dm, data)) = decode_data_url(&raw) {
            let bytes_estimate = data.len() * 3 / 4;
            if bytes_estimate > MAX_ATTACHMENT_BYTES {
                bail!("Attachment '{name}' is too large");
            }
            let is_pdf = dm == "application/pdf";
            return Ok(ResolvedAttachment {
                name,
                mime: dm.clone(),
                kind: if is_pdf { "pdf".into() } else if is_image_mime(&dm) { "image".into() } else { "text".into() },
                text: None,
                data_base64: Some(data),
                size: bytes_estimate,
            });
        }
    }

    if mime == "application/octet-stream" || mime.is_empty() {
        mime = mime_from_name(&name);
    }
    if is_image_mime(&mime) {
        let looks_b64 = !raw.contains('\n') && raw.len() > 32 && raw.chars().all(|c| c.is_ascii_alphanumeric() || "+/=".contains(c));
        if !looks_b64 {
            bail!("Image attachment '{name}' must be base64 or a data URL");
        }
        let size = raw.len() * 3 / 4;
        if size > MAX_ATTACHMENT_BYTES {
            bail!("Attachment '{name}' is too large");
        }
        return Ok(ResolvedAttachment {
            name,
            mime,
            kind: "image".into(),
            text: None,
            data_base64: Some(raw),
            size,
        });
    }
    if raw.len() > MAX_ATTACHMENT_BYTES {
        bail!("Attachment '{name}' is too large");
    }
    Ok(ResolvedAttachment {
        name,
        mime,
        kind: "text".into(),
        text: Some(raw.clone()),
        data_base64: None,
        size: raw.len(),
    })
}

impl ResolvedAttachment {
    pub fn to_block(&self) -> Block {
        Block::Attachment {
            name: self.name.clone(),
            mime: self.mime.clone(),
            text: self.text.clone(),
            data: self.data_base64.clone(),
        }
    }
}
