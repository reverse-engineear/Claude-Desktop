# REA analysis findings

This document summarizes the reverse-engineering pass over the official Claude Desktop
Linux package using REA (Reverse Engineering Anything). The output of that pass is the
blueprint for the clone's feature set and protocol design.

## Target under analysis

| Item | Value |
| --- | --- |
| Package | `claude-desktop_19.56994.1_arm64.deb` (official Anthropic apt repository, Linux beta) |
| Package SHA-256 | `1d48503d285e4327775e5caf5b402f8f0fa7137ecf260ba12174ad8628b86427` |
| Internal package name | `@ant/desktop` (`productName: Claude`, version `19.56994.1`) |
| Electron entry | `.vite/build/launcher.js` |
| ASAR contents | 2072 files, ~142 MB extracted (`reference/extracted/.../app.asar`; analysis tree `/tmp/opencode/claude-asar`) |
| Analysis tree digest | `sha256:55f9c75fbe7d7b175d73eecea2bb0a68c164516fbeb3ff13c9bb2f16d7b8606a` |

Supporting local documentation (rendered from the official docs site) was kept at
`/tmp/opencode/doc-desktop.md`, `/tmp/opencode/doc-desktop-linux.md`, and the public model
catalog at `/tmp/opencode/catalog.json`.

## Evidence trail

All REA output lives in `docs/rea/`:

| Artifact | Purpose |
| --- | --- |
| `docs/rea/targeted.out` | Compact JSON summary of the completed targeted analysis (21 KB) — committed |
| `docs/rea/targeted.json` | Full evidence bundle returned by REA (112 MB, ~20 MB gzip) — the gzip copy is committed as `docs/rea/targeted.json.gz`; the uncompressed file stays local due to GitHub's 100 MB per-file limit |
| `docs/rea/targeted.json.gz` | Gzip-compressed full evidence bundle (committed for auditability) — `gzip -dc docs/rea/targeted.json.gz > targeted.json` to restore |
| `docs/rea/targeted.err` | REA run diagnostics — committed |
| `docs/rea/app-summary.out` | Large exploratory run output (98 MB), later superseded by the targeted run — kept locally, excluded from git |
| `docs/rea/app-summary.err` | Exploratory run diagnostics — committed |

The official package under `reference/` (`.deb` + extracted ASAR, ~800 MB) is likewise
kept locally only as analysis input and is excluded from the repository; no official
binaries, fonts or assets are required to build or run the clone.

Evidence identifiers:

- Parent analysis: operation `analyze_javascript_application`, evidence
  `ev_8598e7798f0c5ec9d4cdbcd07d345b0487d90e6ff48231d5f81093e446b909b9`.
- Summary view (`inspect_analysis_view`, kind `summary`): evidence
  `ev_4fc7f2e188e0f78d86313761b9cf70c1c42a6a5ef89138ba71ef0a0df9e092c7`,
  view digest `7cc9f3cf3ba0ba7a1683fa81a63180b15347f5a8f60c6b5380ddd00c806d3add`.
- Source selection: `.vite/build/mainView.js`, `.vite/build/index.pre.js`,
  `.vite/build/launcher.js`, `.vite/build/mcp-runtime/directMcpHost.js`, `package.json`,
  `resources/bundled-skills/manifest.json`, `resources/frame/shell/shell-manifest.json`,
  `.vite/build/mainWindow.js`, `.vite/build/index.js`.

## Coverage and limitations

- Coverage status: `complete-within-view` (1322 / 1322 files examined by the view).
- Parsed JavaScript: 6 files, 436,982 AST nodes, 2414 findings, 0 parse failures.
- Electron surface observed: 57 `contextBridge` APIs, 9 exposed API members, 2129 IPC
  operations (8 literal channels, 2121 dynamic), 1876 renderer transmissions, 253
  renderer listeners, 0 paired renderer/main channels.
- 1370 inventoried files were outside the caller-selected source scope; relationships
  through unselected sources remain unknown.
- `mainWindow.js` and `mcp-runtime/directMcpHost.js` exceeded the parent's semantic graph
  result budget: static and module facts were retained, full semantic graphs were not.
- Alias-selection expansion was capped at 512 states; 1372 application-graph and 47385
  semantic-graph unknowns remain in the parent evidence. Findings are therefore treated
  as observed behavior and architecture facts, not a complete call graph.

## Observed structure

### Process layout

The app is a bundled Electron application whose Vite output is split across a main
launcher, preload bridges, and multiple renderer entry points. Notable build outputs
observed in `.vite/build/`:

- `launcher.js`, `index.js`, `index.pre.js` — main-process startup and preload layers.
- `mainView.js` (276 KB) — the primary desktop UI bridge surface.
- `mainWindow.js`, `quickWindow.js`, `aboutWindow.js`, `extensionWindow.js`,
  `extensionWorker.js`, `findInPage.js`, `configTemplateWindow.js`, `designWindow.js`,
  `artifactAppWindow.js`, `coworkArtifact.js`, `localExecConsent.js`,
  `webStorePage.js`, `computerUseTeach.js`, `buddy.js` — separate window/worker roles.
- `mcp-runtime/directMcpHost.js` — a dedicated MCP host runtime.

### Network hosts

The analyzed renderer/main bundles reference the Claude web/app origins and Anthropic API
origin, including `claude.ai`, `preview.claude.ai`, `preview.claude.com`, and the
documented `api.anthropic.com` (via the docs and endpoint configuration). The clone
replaces the proprietary cloud backend with a local Rust service and makes all endpoint
URLs configurable.

### MCP integration

The preload bridge exposed MCP management over Electron IPC. Literal channel names
recovered from `mainView.js`:

- `MCP_$_getMcpServersConfig`
- `MCP_$_getMcpServersConfigWithStatus`
- `MCP_$_isLocalDevMcpEnabled`
- `MCP_$_mcpConfigChange`
- `MCP_$_mcpStatusChanged`
- `MCP_$_revealConfig`
- `MCP_$_revealLogs`
- `MCP_$_revealServerLog`
- `MCP_$_setMcpServerConfigs`

This confirmed MCP as a first-class connector system: servers are configured, connected
and disconnected at runtime, expose tools/resources/prompts with status, and can be local
(stdio) or remote. The clone implements this as a native MCP manager with stdio JSON-RPC
and HTTP/SSE transports, server status, logs/errors, tool calls, resource reads and prompt
fetches.

### Skills

`resources/bundled-skills/manifest.json` lists the seven skills shipped with Claude
Desktop, all at tier `always`:

`docx`, `pdf`, `pdf-reading`, `pptx`, `xlsx`, `frontend-design`, `draft-design-system`.

Each ships a SKILL.md with YAML frontmatter. The clone seeds skills with the same names
and triggers, using original compact instruction bodies written for this project.

### Artifacts, connectors and windows

Window entry points such as `artifactAppWindow.js`, `coworkArtifact.js`, `designWindow.js`
and the `resources/artifact-libs` directory confirm artifacts as a separate rendering
surface. `resources/office365-mcp`, `@ant/claude-for-chrome-mcp`, `@ant/computer-use-mcp`
and `@ant/claude-native` / `@ant/claude-swift` in `package.json` show the connector and
native-capability surface (M365, browser control, computer use, local execution consent,
native helpers). The clone keeps the same product shape — Skills, Connectors (MCP),
Artifacts, Projects, Chat/Code/Cowork modes, incognito — and implements it with open
technologies instead of the proprietary Electron/native bridges.

### Computer use

The package depends on `@ant/computer-use-mcp` and ships `.vite/build/computerUseTeach.js`
(a `SableOtterHud` preload bridge). Renderer chunks also contain the computer-use tool
surface and guards:

- Local computer-use tools observed in `.vite/build/index.chunk-effvmm4k.js`:
  `request_access`, `list_granted_applications`, `list_apps`, `open_application`,
  `screenshot`, `zoom`, `cursor_position`, `left_click`, `double_click`, `triple_click`,
  `right_click`, `middle_click`, `type`, `key`, `scroll`, `left_click_drag`, `mouse_move`,
  `switch_display`, `read_clipboard`, `write_clipboard`, `wait`, `hold_key`,
  `left_mouse_down`, `left_mouse_up`, `computer_batch`, `request_full_control`,
  `release_full_control`, plus app-scoped tools `app_list_windows`, `app_ax_find`,
  `app_screenshot`, `app_zoom`, `app_click`, `app_type`, `app_key`, `app_scroll`,
  `app_focus`, `app_drag`, `app_menu`, `app_batch`, `app_release`,
  `app_bring_to_current_space`, `app_read_element`.
- A separate `screen_*` toolset (`screen_list`, `screen_show`, `screen_shot`,
  `screen_zoom`, `screen_cursor_position`, `screen_click`, `screen_move`,
  `screen_drag`, `screen_scroll`, `screen_type`, `screen_key`, `screen_hold_key`,
  `screen_batch`) targets framebuffer / VNC "screens" configured in
  `.claude/launch.json`.
- Tool descriptions show key design points: `request_access` must precede other actions
  and lists apps with a reason plus separate clipboard grants; screenshots establish a
  coordinate frame; clicks validate against the latest screenshot; app tools use
  element indexes from accessibility summaries; full-screen vs. background control have
  separate approvals (`request_full_control` / `release_full_control`).

### Modes and local execution

The official desktop docs describe the Code tab (parallel sessions, diff review, app
previews, computer use, connectors, enterprise configuration). The clone's Code and
Cowork modes, workspace sandbox, permission modes (`ask`, `accept_edits`, `full`), file
tree/editor and code-block artifact extraction are modeled on that documented workflow.

### Model catalog

The public model catalog (saved at `/tmp/opencode/catalog.json`) lists the current
Anthropic models and effort levels (`low`, `medium`, `high`, `xhigh`, `max`). The clone's
catalog mirrors the current list (`claude-fable-5-2`, `claude-opus-5-6`,
`claude-sonnet-5-6`, `claude-haiku-5-5`, plus legacy entries) while allowing arbitrary
remote model lists via discovery for both Anthropic and OpenAI-compatible endpoints.

## How findings map to the clone

| Observed in Claude Desktop / docs | Clone implementation |
| --- | --- |
| Electron multi-window app with renderer bridge | Flutter Linux desktop app + state layer talking to a local HTTP/SSE/WS API |
| Cloud Anthropic endpoints with configurable enterprise gateways | Rust backend with Anthropic Messages and OpenAI Chat Completions providers; base URL, key, headers per endpoint |
| MCP config/status IPC channels | `/api/mcp` CRUD, connect/disconnect, status, tools/resources/prompts, stdio + HTTP/SSE transports, JSON import |
| Seven bundled skills | Seeded skills + skill editor/import, composer picker, automatic skill injection and `load_skill` |
| Separate artifact windows/libs | Derived artifacts list/detail, copy, open source chat; code blocks styled in chat |
| Code tab, diffs, local execution consent | Code/Cowork modes, workspace picker, sandboxed file tools, `run_command` behind permission modes |
| Computer use / `@ant/computer-use-mcp` | Bundled `Computer Use` MCP server with 42 tools (screenshots as images, zoom, mouse/keyboard/clipboard, batch, apps, access allowlist, full-control requests, display switching, Linux Unicode typing); opt-in setting + full-access chat gating; allowlist window masking; image tool results persisted and rendered in chat. Linux X11 tested; Windows Win32 implemented. See limitations in README (rect masks instead of compositor filtering, foreground app_* control rather than background AX, app_menu Windows-only). |
| Connectors / computer use / browser tools | MCP connectors plus built-in `fetch_url` and workspace tools |
| Streaming answers, extended thinking | SSE streaming with text/thinking/tool delta events and effort levels |
| Incognito / temporary chats | In-memory incognito conversations that never touch SQLite |

## Reuse and attribution

No Claude Desktop binaries, assets, fonts, or proprietary JavaScript are included in the
clone or required at runtime; `reference/` only holds the downloaded package and REA
inputs for auditability. The clone is an independent reimplementation and is not
affiliated with or endorsed by Anthropic.
