# Architecture

The clone is split into two processes:

- **Backend** — Rust (`axum` + `tokio` + `rusqlite` + `reqwest`): owns persistence, provider
  streaming, the agent/tool loop, MCP connections, skills, attachments, the filesystem
  browser and the local HTTP/SSE/WebSocket API.
- **Frontend** — Flutter desktop app (Linux target; the same code builds for Windows/macOS
  and Flutter-supported platforms): owns all presentation and talks to the backend over
  HTTP + SSE.

```
┌──────────────────────────── Flutter desktop app ────────────────────────────┐
│ AppState (ChangeNotifier)  ·  ApiClient (HTTP + SSE)  ·  screens/widgets     │
└───────────────────────────────────┬──────────────────────────────────────────┘
                                    │ REST /api/*  ·  POST /api/chat/stream (SSE)
                                    │ WS /api/ws    ·  POST /api/chat (non-streaming)
┌───────────────────────────────────▼──────────────────────────────────────────┐
│                          Rust backend (axum, 127.0.0.1:8787)                 │
│  api.rs ── HTTP/SSE/WS/static handlers                                       │
│  agent.rs ── chat pipeline: context assembly, streaming loop, tool loop      │
│  providers.rs ── Anthropic Messages SSE + OpenAI Chat Completions SSE        │
│  tools.rs ── built-in tools + workspace sandbox + permission enforcement     │
│  mcp.rs ── MCP client manager (stdio JSON-RPC, HTTP/SSE), tools/resources/    │
│  attachments.rs ── images/PDF/text attachments → provider blocks             │
│  state.rs / db.rs / seed.rs / models.rs ── state, SQLite (WAL), seed data    │
└──────────────┬───────────────────────────────┬───────────────────────────────┘
               │ HTTPS (rustls)                │ stdio / HTTP / SSE
        Anthropic or OpenAI-compatible     MCP servers (demo tools, Computer Use,
        endpoints (configurable base URL)  user-configured servers)
```

## Backend modules

| File | Responsibility |
| --- | --- |
| `src/main.rs` | CLI/env parsing (`--host`, `--port`, `--data-dir`, `--static-dir`, `--no-static`, `--version`, `--help`; `CLAUDE_CLONE_*` env vars), startup banner, background MCP connection, graceful shutdown. |
| `src/lib.rs` | `serve(state, addr, static_dir)`: mounts the API router, optional static SPA fallback, CORS, trace layer, Ctrl-C shutdown. Re-exports `AppState`, `APP_VERSION`, `DEFAULT_PORT`. |
| `src/models.rs` | Serde models: `AppSettings`, `Endpoint`, `EndpointView`, `Project`, `Conversation`, `ConversationDetail` (flattened conversation + messages), `Message`, `Block`, `Skill`, `McpServer`, `Memory`, `Artifact`, chat request/event types, seeded Anthropic catalog and effort levels. |
| `src/db.rs` | SQLite store (`<data_dir>/claude-clone.db`, WAL). Schema: `settings`, `endpoints`, `projects`, `conversations`, `messages`, `skills`, `mcp_servers`, `memories`. Also provider name normalization and fenced-code artifact extraction. |
| `src/seed.rs` | First-run/startup seed: settings defaults, bundled skills, three endpoints (Anthropic, OpenAI, local OpenAI-compatible), demo MCP server script and the bundled `Computer Use` MCP server script (`<data_dir>/computer_use_mcp.py`, `computer_use_mcp.py` embedded via `include_str!`). |
| `src/state.rs` | `AppState`: db, HTTP client, MCP manager, and the in-memory `incognito` conversation map. |
| `src/providers.rs` | `stream_turn` for both providers, SSE parsing, tool schemas, thinking/effort mapping, remote model discovery (`fetch_remote_models`, `/v1/models`), endpoint URL helpers. Tool results with images are sent as Anthropic `tool_result` image content blocks; for OpenAI-compatible endpoints a user message with `image_url` parts follows the contiguous tool messages. |
| `src/agent.rs` | `run_chat`: loads/creates conversation, assembles system prompt (mode, project, skills, memories, permission modes, computer-use instructions when active), resolves tools (built-ins + MCP + skills), runs provider streaming loop, emits events, executes tools, persists messages, updates title/artifacts/memories. Parses MCP content into text + `ToolImage` blocks, gates Computer Use MCP tools behind `computer_use_enabled` + full-access permission, and handles incognito turns without touching SQLite. |
| `src/tools.rs` | Built-in tool definitions and execution; workspace path sandbox (`resolve_in_workspace`); file listing/read/write/edit/search; `run_command`; `remember`; `fetch_url` + HTML→text; `list_skills` / `load_skill`. |
| `src/mcp.rs` | MCP client manager: stdio child process JSON-RPC (Content-Length/newline framing), Streamable HTTP / SSE transport, initialize handshake, `tools/list`, `tools/call`, `resources/list`, `resources/read`, `prompts/list`, `prompts/get`; per-server status and error tracking; chat tool bindings named `mcp__{server}__{tool}` (hash-truncated to 64 chars). |
| `src/attachments.rs` | Resolves attachments by path or text snippet into text blocks or base64 image/PDF blocks with size limits. |
| `src/api.rs` | All `/api/*` routes (see `docs/api.md`), SSE chat streaming, WebSocket chat, incognito merge on list/get, export to Markdown, filesystem browser, skill import. |
| `scripts/demo_mcp.py` | Bundled demo MCP stdio server (`echo`, `get_time`, `calculate`, `save_note`, `list_notes`, `read_note`; resources `demo://about`, `notes://all`; prompt `summarize_notes`). Embedded into the binary via `include_str!` and written on first run. |
| `scripts/computer_use_mcp.py` | Bundled **Computer Use MCP** stdio server (zero-dependency Python + ctypes). 42 tools aligned with Claude Desktop's computer-use surface: `request_access`, `list_granted_applications`, `list_apps`, `open_application`, `screenshot`, `zoom`, `cursor_position`, `left_click`/`double_click`/`triple_click`/`right_click`/`middle_click`, `mouse_move`, `left_click_drag`, `scroll`, `type`, `key`, `hold_key`, `left_mouse_down`/`left_mouse_up`, `wait`, `switch_display`, `read_clipboard`/`write_clipboard`, `request_full_control`/`release_full_control`, `computer_batch`, and app-scoped tools (`app_list_windows`, `app_screenshot`, `app_zoom`, `app_ax_find`, `app_click`, `app_type`, `app_key`, `app_scroll`, `app_focus`, `app_drag`, `app_menu`, `app_read_element`, `app_batch`, `app_release`, `app_bring_to_current_space`). Linux uses `libX11` + `libXtst`; Windows uses `user32`/`gdi32`/`dwmapi` via ctypes. Returns screenshots as MCP image blocks (`image/png`, downscaled to max 1280px wide; coordinates are in the reported frame and scaled to native pixels). |

## Chat pipeline

1. **Request** arrives at `POST /api/chat/stream` (SSE), `POST /api/chat` (single JSON
   response), or `WS /api/ws`. The body is a `ChatRequest` (see `docs/api.md`).
2. **Conversation setup** — `agent::run_chat` loads the existing conversation (SQLite or
   incognito memory), or creates one from the project/endpoint/model/mode defaults. The
   first user message generates a title (unless provided). Empty conversations use
   settings defaults for endpoint, model, effort and thinking.
3. **Context assembly**
   - System prompt: product identity, mode instructions (chat/code/cowork), project
     instructions, custom instructions from settings, memories when memory is enabled,
     skill catalog + attached skills, permission-mode description and workspace path.
   - History: persisted messages replayed in provider-neutral `Block` form (text,
     thinking, tool_use, tool_result, image).
   - Attachments: resolved with `attachments.rs`, appended to the new user turn.
   - Tools: built-ins filtered by mode/settings/permission + MCP tools from connected
     servers (all enabled servers, or only `mcp_server_ids` when provided).
4. **Streaming loop** — for each provider iteration (`MAX_ITERATIONS` bounded):
   - `providers::stream_turn` calls the endpoint:
     - **Anthropic**: `POST {base}/v1/messages`, `stream: true`, `x-api-key` and
       `anthropic-version` headers, SSE events `message_start`, `content_block_*`,
       `message_delta`, `message_stop`. Thinking enabled maps effort to budget tokens
       (`low` 2048, `medium` 6000, `high` 12000, `xhigh` 24000, `max` 32000) with
       `max_tokens = budget + 8192`; non-thinking uses 8192. Custom `headers` are merged.
     - **OpenAI-compatible**: `POST {base}/v1/chat/completions` (or `{base}/chat/completions`
       when the URL already points at the endpoint), `stream: true`, SSE `choices[0].delta`
       chunks with `tool_calls` deltas, `reasoning_content`/`reasoning` mapped to thinking
       blocks, `[DONE]` terminator. `reasoning_effort` is sent only for reasoning-capable
       model names (`gpt-5`, `o1`, `o3`, `o4`) when thinking is on.
   - Provider events (`BlockStart`, `TextDelta`, `ThinkingDelta`, `ToolDelta`, `BlockDone`,
     `ToolStart`) are converted into `ChatEvent`s and forwarded to the client immediately.
   - When the assistant turn contains tool calls, `agent.rs` executes each tool:
     built-ins locally, MCP tools through `mcp.call_tool`. Each call produces
     `tool_exec_start` and `tool_result` events and a persisted `tool` message with
     `Block::ToolResult`. The loop then sends the updated history back to the provider.
5. **Persistence** — user message, each assistant tool-use turn, tool results and final
   assistant message are stored. Assistant text blocks are scanned for fenced code blocks
   (languages such as html, python, rust, css, dart, sql, json, mermaid, markdown, …) with
   at least 5 significant lines; those become artifacts tied to the message/conversation.
   Incognito conversations stay entirely in `AppState.incognito`.
6. **Events** — the stream ends with `done` (with `conversation_id`, `title`) or `error`.
   Errors are reported as an `error` event (and non-2xx for `/api/chat`).

### Chat event protocol

Each SSE `data:` line or WebSocket text frame is a JSON object with a `type` field plus
flattened fields (Rust `#[serde(tag = "type", rename_all = "snake_case")]`, flattened map):

| `type` | Fields |
| --- | --- |
| `conversation` | `conversation` (conversation object) |
| `user_message` | `message` (persisted user message with blocks) |
| `history_reset` | `message`? / cleared history notice for regenerate |
| `title` | `title` |
| `message_start` | `iteration` (1-based provider call index) |
| `block_start` | `iteration`, `index`, `kind` (`text`, `thinking`, `tool_use`) |
| `delta` | `iteration`, `index`, `text` |
| `thinking_delta` | `iteration`, `index`, `thinking` |
| `tool_start` | `iteration`, `index`, `id`, `name` |
| `tool_delta` | `iteration`, `index`, `partial_json` |
| `block_done` | `iteration`, `index`, `block` |
| `message` | `message` (persisted assistant message) |
| `tool_exec_start` | `tool_use_id`, `name`, `input` |
| `tool_result` | `tool_use_id`, `name`, `content`, `is_error` |
| `error` | `message` |
| `done` | `conversation_id`, `title` |

## Provider abstraction

`Endpoint.provider` is normalized (`anthropic`, `claude` → `anthropic`; `openai`,
`openai-compatible`, `ollama`, `lmstudio`, `vllm`, `openrouter`, `local` → `openai`).
Every endpoint has `base_url`, optional `api_key` (never returned by the API; only a
`has_api_key` flag and `api_key_hint`), optional `headers`, `models` list and
`default_model`. `/api/endpoints/{id}/test` and `/models/refresh` call the provider's
model listing (`GET {base}/v1/models`, with Anthropic `limit`/pagination for the official
API) and update the model list.

## Tools and permissions

Built-in tools are filtered by mode and settings:

| Tool | Availability | Notes |
| --- | --- | --- |
| `list_skills`, `load_skill` | all chats | load full instructions for an enabled skill |
| `remember` | `memory_enabled` | saves a memory (unless incognito? see note below) |
| `fetch_url` | `enable_fetch_url` | HTTP GET + HTML→text conversion |
| `list_directory`, `read_file`, `search_files` | any chat with a workspace | read-only |
| `write_file`, `edit_file` | code/cowork with workspace | requires `accept_edits` or `full` |
| `run_command` | code/cowork with workspace | requires `full` |

Permission modes: `ask` (read-only; write/shell blocked with a clear tool error),
`accept_edits` (writes/edits allowed), `full` (shell allowed as well). Aliases such as
`bypass_permissions` and `auto` are normalized. All workspace file paths are resolved
through `resolve_in_workspace`, which canonicalizes paths and rejects traversal (`..`,
absolute paths) and symlinks escaping the workspace root. `run_command` uses `bash -lc`
on Linux/macOS and `cmd /C` on Windows.

## Computer use

Parity feature for Claude Desktop's local computer-use MCP server (`@ant/computer-use-mcp`
and `computerUseTeach.js` were observed in the REA pass; tool names in the renderer
included `screen_*`, `left_click`, `type`, `key`, `computer_batch`, `app_*`, full-control
requests, clipboard tools and app grants).

- **Transport & seed:** `seed.rs` writes `computer_use_mcp.py` to the data dir on every
  start (so updates ship automatically) and creates an enabled MCP server named
  `Computer Use` (command `python3` on Unix, `python` on Windows). It appears in
  Customize → Connectors and connects in the background like any stdio server.
- **Gating:** `AppSettings.computer_use_enabled` defaults to `false`. In chat, computer-use
  tools are filtered out unless the setting is true **and** the conversation permission
  mode is `full`. `POST /api/mcp/{id}/call` returns `403` for this server while the setting
  is off. Enabling in Settings shows a consent dialog.
- **Session allowlist:** The MCP server keeps in-memory session state: `request_access`
  records granted apps plus optional clipboard/system-key grants. Every other action tool
  requires access; `app_*` requires the app to be granted. `open_application`,
  `app_list_windows`, `app_screenshot`, etc. validate against the grant list.
- **Screenshots & coordinates:** `screenshot` captures the desktop, stores the native
  full-resolution RGB frame for `zoom`, downscales the returned PNG to at most 1280px
  wide, and records the frame/source ratio. Click/move/scroll coordinates are given in
  the latest screenshot's frame and mapped back to native coordinates. `app_screenshot`
  crops to the target window and stores window-local coordinates.
- **Image tool results:** MCP `image` content blocks (from any MCP server, not just
  Computer Use) are parsed in `agent.rs::parse_mcp_result` into `ToolImage { media_type,
  data }` (max 4 images, ≤8 MB base64 each), stored on `Block::ToolResult.images`,
  emitted in the `tool_result` SSE event, and persisted. Anthropic requests embed them as
  `image` blocks inside `tool_result.content`; OpenAI-compatible requests append a user
  message with `image_url` parts after the tool messages (vision models see the
  screenshot). The Flutter `ToolResultCard` shows an image count and renders the images
  when expanded; tool messages are rendered after the assistant's tool-use card.
- **Tool implementation (`computer_use_mcp.py`):**
  - Linux X11 (`ctypes` + `libX11.so.6`/`libXtst.so.6`): `XGetImage` capture decoded from
    the XImage buffer, XTest input, XQueryTree window enumeration, `XSetInputFocus`/
    `XRaiseWindow` for app focus, `xclip`/`xsel` for clipboard (or an error if absent).
  - Windows Win32 (`ctypes`): DPI-aware GDI `BitBlt`/`GetDIBits` capture across the
    virtual desktop, `SetCursorPos`/`mouse_event`/`keybd_event`/`SendInput` (Unicode
    typing), `EnumWindows`/`EnumChildWindows`, `DwmGetWindowAttribute` bounds, clipboard
    via Win32, classic `GetMenu*`/`WM_COMMAND` for `app_menu`.
  - `computer_batch` / `app_batch` execute up to 10/20 actions in order, return
    interleaved image blocks and stop on the first error.
- **Known limitations:** screenshots mask non-granted windows as solid rectangles rather
  than compositor filtering; app actions foreground the target window instead of true
  background control; accessibility element lists are coarse (window + named child
  windows, no UIA/AX trees); `app_menu` is Windows-only; display switching is best-effort
  (XRandR on Linux / monitor enumeration on Windows, primary fallback); X11 Unicode typing
  uses temporary keycode remapping; Windows backend is implemented but not exercised in
  this Linux test environment.

## Incognito chats

- `incognito: true` creates a conversation kept only in `AppState.incognito: HashMap<String, IncognitoChat>`.
- It can be continued by id and exported during the process lifetime, and appears in
  `GET /api/conversations?include_incognito=true`; the normal list hides it.
- Nothing is written to SQLite (messages, artifacts, titles). On backend restart the
  conversation is gone. The ID is generated in memory.
- Note: built-in tools run normally, so an incognito chat can still explicitly call
  `remember` if memory is enabled — the UI hides the memory toggle in incognito drafts.

## MCP integration

- Servers support `stdio` (`command`, `args`, `env`), `http` and `sse` (`url`, `headers`)
  transports. Secrets in `env` and `headers` are redacted in API responses (`McpServer::redacted`).
- On startup, enabled servers connect in the background; failures set `status: "error"`
  and `last_error` without blocking application startup.
- Each server exposes discovered `tools`, `resources`, `prompts` with JSON schemas.
- Connecting runs `initialize`, then `notifications/initialized`, then lists tools,
  resources and prompts.
- Chat exposes MCP tools as `mcp__{serverSlug}__{tool}`; the agent routes those names back
  to the owning server and tool.
- The bundled `Local Tools (Demo)` server is created on first run and starts connected.
  Its command is `python3` on Linux/macOS and `python` on Windows.

## Skills

- Seeded from the same seven skill names as Claude Desktop (`docx`, `pdf`, `pdf-reading`,
  `pptx`, `xlsx`, `frontend-design`, `draft-design-system`) with original compact content.
- APIs: CRUD, toggle, import raw Markdown/zip/`.skill` (`POST /api/skills/import`), import
  from a local path (`POST /api/skills/import_file`). Zip/`.skill` archives are read with
  the `zip` crate and locate `SKILL.md` (frontmatter `name`/`description` parsed).
- In a chat, enabled skills are injected into the system prompt (catalog + full text for
  attached `skill_ids`); the model can also call `list_skills`/`load_skill`.

## Persistence

SQLite database `<data_dir>/claude-clone.db` in WAL mode with foreign keys on. Messages
store blocks as JSON. Conversations cascade-delete messages; deleting a project detaches
conversations (sets `project_id = NULL`). Endpoints and MCP servers preserve stored
secrets when an update omits them or sends an empty key. Data directory defaults to the
platform user data directory (`AppState::default_data_dir`, e.g.
`~/.local/share/claude-desktop-clone` on Linux; `/tmp/opencode/...` used in tests).

## Frontend architecture

| File | Role |
| --- | --- |
| `lib/main.dart` | App entry, `ClaudeCloneApp`, binds `AppState` + `AppScope`, applies theme. |
| `lib/theme.dart` | Warm light/dark `AppColors`, `buildTheme`, effort levels/labels. |
| `lib/api.dart` | `ApiClient` for JSON endpoints and the SSE parser (`streamChat`) for `/api/chat/stream`. |
| `lib/models.dart` | Dart mirrors of backend models plus `ChatEvent`, `LiveState`, `LiveBlock`. |
| `lib/app_state.dart` | Central `ChangeNotifier`: bootstrap, loaders, section routing, chat send/regenerate, live event application, selection/endpoint/model sync, skills/MCP/projects/memories/fs/settings helpers. |
| `lib/screens/home_shell.dart` | Boot/error screens, responsive sidebar + content routing, keyboard shortcuts (`Ctrl/Cmd+K`, `B`, `,`, `Esc`). |
| `lib/screens/chat_view.dart` | Empty-state welcome + suggestions, message list, live streaming blocks, workspace panel, composer. |
| `lib/widgets/composer.dart` | Rich composer: Enter to send / Shift+Enter newline, attachments, model picker, thinking toggle + effort menu, skills picker, incognito, workspace/permission selectors, file/folder picker dialogs. |
| `lib/widgets/message_view.dart` | User/assistant messages, thinking blocks, tool use/result cards, copy/regenerate actions, artifact-style code blocks. |
| `lib/widgets/markdown_view.dart` | Hand-written Markdown renderer (headings, emphasis, lists, quotes, tables, code fences with copy, inline code, links). |
| `lib/widgets/sidebar.dart` | Mode switcher (Chat/Code/Cowork), new chat, navigation, conversation list with rename/delete, endpoint/model footer. |
| `lib/widgets/workspace_panel.dart` | Workspace file tree with viewer/editor dialog for Code/Cowork. |
| `lib/screens/projects_view.dart` | Project cards, create/edit/delete, project instructions, start project chat. |
| `lib/screens/artifacts_view.dart` | Artifact master-detail with code viewer, copy, jump to source chat. |
| `lib/screens/customize_view.dart` | Tabbed Customize: Skills, Connectors, Models & endpoints, Memories. |
| `lib/screens/models_tab.dart` | Endpoint cards, add/edit dialog, test connection, refresh models, delete. |
| `lib/screens/connectors_tab.dart` | MCP server cards, status, tools/resources/prompts browser, test tool calls/resource reads/prompt fetches, JSON import. |
| `lib/screens/settings_view.dart` | Theme, name, send-on-enter, default endpoint/model/thinking/effort, custom instructions, memory/fetch/thinking/tool toggles, backend info. |

State flow: `AppState.bootstrap()` loads settings, endpoints, models, projects,
conversations, skills, MCP servers, artifacts and memories in parallel, then selects a
default endpoint/model and effort/thinking from settings. Sending a chat appends a live
user message, opens an SSE stream, and applies each `ChatEvent` to `LiveState` and the
message list; on `done` it reloads conversations, artifacts, memories and the active
conversation.

## Configuration

Backend environment variables:

| Variable | Default | Meaning |
| --- | --- | --- |
| `CLAUDE_CLONE_HOST` | `127.0.0.1` | Bind host |
| `CLAUDE_CLONE_PORT` | `8787` | Bind port |
| `CLAUDE_CLONE_DATA_DIR` | platform data dir | SQLite + demo MCP directory |
| `CLAUDE_CLONE_STATIC_DIR` | auto-detected `frontend/build/web` | Optional static bundle |
| `RUST_LOG` | `info,claude_desktop_clone_backend=debug,tower_http=warn` | Log filter |

CLI flags mirror these: `--host`, `--port`/`-p`, `--data-dir`, `--static-dir`,
`--no-static`, `-V`/`--version`, `-h`/`--help`.

The Flutter app uses `http://127.0.0.1:8787` by default on Windows and Linux (and
`http://10.0.2.2:8787` on the Android emulator); override at build time with
`--dart-define=API_BASE_URL=http://host:port`. Standard desktop runners are in
`frontend/linux/` and `frontend/windows/`; the project can be opened directly in Android
Studio from the `frontend/` folder.

Windows helpers: `scripts/build-backend.ps1`, `scripts/run-backend.ps1` and
`scripts/build-frontend.ps1` (PowerShell). Linux helpers: `scripts/build-backend.sh`,
`scripts/run-backend.sh` and `scripts/build-frontend.sh [linux|windows]`.
