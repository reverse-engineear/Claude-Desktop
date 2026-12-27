use crate::db::Db;
use crate::models::*;
use anyhow::Result;
use std::collections::HashMap;

pub const DEMO_MCP_SCRIPT: &str = include_str!("../scripts/demo_mcp.py");
pub const COMPUTER_USE_MCP_SCRIPT: &str = include_str!("../scripts/computer_use_mcp.py");

pub fn anthropic_models() -> Vec<String> {
    ANTHROPIC_CATALOG.iter().map(|(id, _, _, _)| id.to_string()).collect()
}

fn skill(name: &str, description: &str, content: &str) -> SkillInput {
    SkillInput {
        name: name.into(),
        description: description.into(),
        content: content.into(),
        enabled: Some(true),
        source: Some("bundled".into()),
    }
}

/// Bundled skills mirror the seven skills shipped inside Claude Desktop 19.56994.1
/// (resources/bundled-skills/manifest.json): docx, pdf, pdf-reading, pptx, xlsx,
/// draft-design-system and frontend-design. The instruction bodies here are original,
/// compact implementations written for this clone.
pub fn bundled_skills() -> Vec<SkillInput> {
    vec![
        skill(
            "docx",
            "Create, read, edit, or manipulate Word documents (.docx) and templates (.dotx). Use when the user mentions Word docs, reports, memos, tracked changes, or asks for a .docx deliverable.",
            r#"# Word document workflow
1. Clarify audience, page limit, tone, and required sections only when they materially change the deliverable.
2. Outline first, then write the document with real headings, short paragraphs, and tables for comparisons.
3. Produce a valid .docx when a file is requested. The Python `python-docx` library is the preferred tool:
   - Set page size/margins through sections, use built-in Heading and List styles, and set document core properties.
   - Use tables with a header row and explicit column widths. Repeat header rows where appropriate.
   - Insert page numbers or headers via section header paragraphs.
4. Validate the result: reopen the file, count paragraphs/tables, verify no placeholder text remains, and report the absolute path.
5. For editing existing files, preserve styles and only change requested regions. Never overwrite the source unless asked.
6. If `python-docx` is unavailable, say so and offer a Markdown/HTML alternative instead of emitting a fake .docx."#,
        ),
        skill(
            "pdf",
            "Create, edit, merge, split, fill, watermark, encrypt, or otherwise produce PDF files. Use whenever the user asks to produce or manipulate a .pdf.",
            r#"# PDF authoring workflow
1. Prefer `reportlab` for new PDFs and `pypdf`/`pikepdf` for manipulation. Check which libraries are available before writing code.
2. For generated documents: define page size, margins, typography, header/footer with page numbers, and a table of contents for long documents.
3. Use text frames or Platypus flowables so content never overflows silently; test page breaks with long paragraphs.
4. For merges/splits/rotations/watermarks: operate on copies, preserve metadata, and write to a new output file.
5. Validate with `pypdf`: page count, page size, extractable text on a sample page, and file size. Report the output path.
6. Do not claim success unless the file opens and passes validation."#,
        ),
        skill(
            "pdf-reading",
            "Read, inspect, or extract content from PDF files, including text, tables, images, forms, and scanned documents. Do not use for PDF creation.",
            r#"# PDF reading workflow
1. Identify whether the PDF has a text layer: try `pypdf` text extraction or `pdftotext` first.
2. For scanned PDFs, rasterize pages (`pdftoppm -png -r 150`) and OCR with `tesseract` when available; otherwise inspect page images directly.
3. Extract in document order. Preserve headings, lists, table structure, footnotes, and page numbers.
4. For data-heavy PDFs, extract tables separately (for example `pdfplumber`) and verify row/column counts.
5. Summarize with page references. Quote exact wording for legal, financial, or medical content and flag uncertainty from OCR.
6. Never invent text that is not present; clearly mark unreadable regions."#,
        ),
        skill(
            "pptx",
            "Create, read, edit, or manipulate PowerPoint presentations (.pptx / .potx): slide decks, pitch decks, layouts, speaker notes, and templates.",
            r#"# Presentation workflow
1. Establish audience, objective, slide count, and visual direction. Write a storyline: one message per slide.
2. Use `python-pptx` to build 16:9 decks. Define a small palette and two typefaces; keep body text at 18pt or larger.
3. Build reusable slide patterns: title, section divider, statement, bullets (max 5, max 12 words each), two-column comparison, data callout, and closing.
4. Prefer native shapes and charts. Use tables with restrained borders. Add speaker notes with the narrative for each slide.
5. Avoid walls of text, clip-art, and default Office blue. Check for text overflow by keeping character budgets per box.
6. Reopen and validate the saved deck (slide count, notes, file size). Report the absolute path."#,
        ),
        skill(
            "xlsx",
            "Create, read, edit, or manipulate Excel workbooks (.xlsx / .xlsm): spreadsheets, models, formulas, charts, cleaning, and analysis.",
            r#"# Spreadsheet workflow
1. Clarify the decision the workbook supports, the grain of one row, and required outputs.
2. Use `openpyxl` to build workbooks. Separate raw data, calculations, and presentation sheets. Use named styles and freeze panes.
3. Write formulas rather than hard-coded results for anything that should recalculate. Include input cells styled consistently and document assumptions.
4. Use tables with filters, number formats suited to the units, and charts with titles and labeled axes.
5. Validate: reopen with `data_only=False` and check formula ranges, sheet names, row counts, and for broken references (`#REF!`).
6. Report key findings in chat and the saved file path."#,
        ),
        skill(
            "draft-design-system",
            "Draft a coherent design system for a product or feature: color tokens, typography, spacing, components, states, accessibility, and usage guidance.",
            r#"# Design system drafting workflow
1. Identify product personality in three adjectives and the platform constraints.
2. Define semantic color tokens (surface, on-surface, primary, accent, success, warning, danger, borders) for light and dark modes. Check text contrast against WCAG AA (4.5:1 body, 3:1 large/UI).
3. Define a type scale (display, title, heading, body, label, caption) with line heights and weights; avoid more than two families.
4. Define spacing on a 4/8px rhythm, radii, elevation, icon sizes, and motion durations/easing.
5. Specify core components with all states: default, hover, focus-visible, active, disabled, loading, error. Cover buttons, inputs, selects, cards, dialogs, tabs, toasts, tables, and navigation.
6. Provide copy-paste design tokens (CSS variables / JSON) and a short do/don't section."#,
        ),
        skill(
            "frontend-design",
            "Design and build distinctive, production-grade frontend interfaces with strong visual direction, typography, color, motion, and accessibility.",
            r#"# Frontend design workflow
1. Commit to a specific visual direction before coding. Avoid generic purple-gradient dashboards and stock component-library defaults.
2. Define tokens first: palette (dominant, secondary, one sharp accent), type pairing, spacing rhythm, radii, shadows, and motion.
3. Build a clear hierarchy: one primary action per view, generous whitespace, deliberate alignment, and consistent density.
4. Use real content and realistic edge cases (long titles, empty states, loading, errors, mobile widths).
5. Add restrained motion for feedback and continuity (120-300ms); respect `prefers-reduced-motion`.
6. Verify accessibility: semantic elements, keyboard navigation, visible focus, contrast, labels, and responsive behavior down to 360px wide.
7. When producing HTML, keep CSS/JS in the artifact unless the user asks for separate files. When working in an existing codebase, follow its conventions."#,
        ),
    ]
}

pub fn seed_all(db: &Db) -> Result<()> {
    if db.list_endpoints()?.is_empty() {
        let anthropic_key = std::env::var("ANTHROPIC_API_KEY").unwrap_or_default();
        db.create_endpoint(&EndpointInput {
            name: "Anthropic".into(),
            provider: "anthropic".into(),
            base_url: "https://api.anthropic.com".into(),
            api_key: Some(anthropic_key),
            models: Some(anthropic_models()),
            default_model: Some("claude-sonnet-5-6".into()),
            headers: Some(HashMap::new()),
        })?;

        let openai_key = std::env::var("OPENAI_API_KEY").unwrap_or_default();
        db.create_endpoint(&EndpointInput {
            name: "OpenAI".into(),
            provider: "openai".into(),
            base_url: "https://api.openai.com/v1".into(),
            api_key: Some(openai_key),
            models: Some(vec![
                "gpt-5.2".into(),
                "gpt-5.1".into(),
                "gpt-4.1".into(),
                "gpt-4o".into(),
                "o4-mini".into(),
            ]),
            default_model: Some("gpt-5.2".into()),
            headers: Some(HashMap::new()),
        })?;

        db.create_endpoint(&EndpointInput {
            name: "Local (OpenAI-compatible)".into(),
            provider: "openai".into(),
            base_url: "http://localhost:11434/v1".into(),
            api_key: Some("ollama".into()),
            models: Some(vec![
                "qwen3-coder".into(),
                "llama3.3".into(),
                "deepseek-r1".into(),
            ]),
            default_model: Some("qwen3-coder".into()),
            headers: Some(HashMap::new()),
        })?;
    }

    if db.list_skills()?.is_empty() {
        for s in bundled_skills() {
            // Ignore a duplicate only if a concurrent seed inserted it first.
            let _ = db.create_skill(&s);
        }
    }

    if db.list_mcp()?.is_empty() {
        let script = db.data_dir.join("demo_mcp.py");
        if !script.exists() {
            std::fs::write(&script, DEMO_MCP_SCRIPT)?;
        }
        db.create_mcp(&McpServerInput {
            name: "Local Tools (Demo)".into(),
            transport: Some("stdio".into()),
            // Windows Python installs provide `python`; Unix systems use `python3`.
            command: Some(if cfg!(windows) { "python" } else { "python3" }.into()),
            args: Some(vec![script.to_string_lossy().to_string()]),
            env: Some(HashMap::from([(
                "CLAUDE_CLONE_DEMO_DIR".to_string(),
                db.data_dir.to_string_lossy().to_string(),
            )])),
            url: None,
            headers: None,
            enabled: Some(true),
        })?;
    }

    // Bundled Computer Use MCP server. The server is written on every start so
    // upgrades pick up the latest script; it only becomes visible to chats when
    // Settings -> Computer use is enabled and the chat uses full access.
    let cu_script = db.data_dir.join("computer_use_mcp.py");
    let _ = std::fs::write(&cu_script, COMPUTER_USE_MCP_SCRIPT);
    if !db.list_mcp()?.iter().any(|s| s.is_computer_use()) {
        db.create_mcp(&McpServerInput {
            name: "Computer Use".into(),
            transport: Some("stdio".into()),
            command: Some(if cfg!(windows) { "python" } else { "python3" }.into()),
            args: Some(vec![cu_script.to_string_lossy().to_string()]),
            env: Some(HashMap::from([(
                "CLAUDE_CLONE_COMPUTER_USE".to_string(),
                "1".to_string(),
            )])),
            url: None,
            headers: None,
            enabled: Some(true),
        })?;
    }

    // A first-run settings row lets the UI PATCH against a stable record.
    let _ = db.get_settings()?;
    Ok(())
}
