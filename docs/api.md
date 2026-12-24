# HTTP, SSE and WebSocket API

The backend listens on `http://127.0.0.1:8787` by default and exposes every route under
`/api`. Requests and responses are JSON (`Content-Type: application/json`) unless noted.
Errors use a non-2xx status and `{"error": "message"}`.

CORS is permissive so the desktop app (or a browser during development) can connect from
any origin. There is no authentication layer: bind the backend to `127.0.0.1` unless you
intend to expose it on a trusted network.

## Health, settings and catalog

| Method | Path | Body / query | Response |
| --- | --- | --- | --- |
| GET | `/api/health` | — | `{ok, name, version, data_dir, providers, time}` |
| GET | `/api/settings` | — | `AppSettings` |
| PATCH | `/api/settings` | partial `AppSettings` | updated `AppSettings` |
| GET | `/api/catalog` | — | `{anthropic: [{id,name,description,badge}], effort_levels: [...]}` |
| GET | `/api/models` | — | `[ModelInfo]` across all configured endpoints |

`AppSettings` fields: `theme` (`system`/`light`/`dark`), `display_name`,
`default_endpoint_id`, `default_model`, `custom_instructions`, `memory_enabled`,
`send_on_enter`, `show_thinking`, `default_thinking`, `default_effort`,
`enable_fetch_url`, `show_tool_details`, `computer_use_enabled` (default `false`).

`ModelInfo` fields: `id`, `name`, `description`, `badge`, `provider`, `endpoint_id`,
`endpoint_name`, `context_window`, `capabilities` (`vision`, `tools`, `thinking`, `pdf`),
`effort_levels`.

`effort_levels` are `["low","medium","high","xhigh","max"]`. The Anthropic catalog
currently lists `claude-fable-5-2`, `claude-opus-5-6` (default), `claude-sonnet-5-6`,
`claude-haiku-5-5`, plus legacy entries.

## Endpoints (model providers)

| Method | Path | Body | Response |
| --- | --- | --- | --- |
| GET | `/api/endpoints` | — | `[EndpointView]` |
| POST | `/api/endpoints` | `EndpointInput` | `EndpointView` |
| PUT | `/api/endpoints/{id}` | `EndpointInput` | `EndpointView` |
| DELETE | `/api/endpoints/{id}` | — | `{ok: true}` |
| POST | `/api/endpoints/{id}/test` | — | `{ok, models?, error?}`; contacts the provider |
| POST | `/api/endpoints/{id}/models/refresh` | — | `{ok, models, endpoint?}`; updates the stored model list |

`EndpointInput`: `{name, provider, base_url, api_key?, models?, default_model?, headers?}`.
`provider` is normalized (`anthropic`, `claude` → `anthropic`; `openai`,
`openai-compatible`, `openai_compatible`, `openai-chat`, `ollama`, `lmstudio`,
`vllm`, `openrouter`, `local`, `local-openai`, `generic` → `openai`). Other values are
rejected with `400`.

`EndpointView` omits the key and returns `has_api_key` plus `api_key_hint` (e.g.
`••••1234`). Updates that omit `api_key` (or send an empty string) keep the stored key.

Base URL handling: Anthropic calls go to `{base}/v1/messages` (a `/v1` suffix or
`/v1/messages` in the stored URL is tolerated); OpenAI-compatible calls go to
`{base}/v1/chat/completions` (or `{base}/chat/completions` if the URL already ends in
`/v1`). Model discovery uses `GET {base}/v1/models` (with Anthropic pagination headers and
`limit` when talking to the official API).

## Projects

| Method | Path | Body | Response |
| --- | --- | --- | --- |
| GET | `/api/projects` | — | `[Project]` |
| POST | `/api/projects` | `{name, description?, instructions?}` | `Project` |
| PUT | `/api/projects/{id}` | same fields (partial updates allowed) | `Project` |
| DELETE | `/api/projects/{id}` | — | `{ok: true}`; conversations are detached, not deleted |

`Project`: `{id, name, description, instructions, created_at, updated_at}`.
Project `instructions` are injected into the system prompt of chats in that project.

## Conversations

| Method | Path | Body / query | Response |
| --- | --- | --- | --- |
| GET | `/api/conversations` | `project_id?`, `mode?`, `include_incognito?`, `q?` | `[Conversation]` newest first; `q` filters case-insensitively by title or message content |
| POST | `/api/conversations` | `ConversationCreate` | `Conversation` |
| GET | `/api/conversations/{id}` | — | `ConversationDetail` (flattened conversation fields + `messages: [Message]`) |
| PUT | `/api/conversations/{id}` | partial `ConversationUpdate` | `Conversation` |
| DELETE | `/api/conversations/{id}` | — | `{ok: true}` (messages cascade; incognito removed from memory) |
| GET | `/api/conversations/{id}/export` | — | `text/markdown` attachment |
| POST | `/api/conversations/{id}/cancel` | — | `{ok: true, cancelling: true}` — asks the active backend turn (if any) to stop; always 200 |
| POST | `/api/chat/cancel` | `{conversation_id}` | Alias of the cancel route; `400` when `conversation_id` is missing |

`Conversation` fields: `id`, `title`, `project_id`, `endpoint_id`, `model`,
`system_prompt`, `effort`, `thinking`, `incognito`, `mode` (`chat`/`code`/`cowork`),
`workspace_path`, `permission_mode` (`ask`/`accept_edits`/`full`; aliases normalized),
`created_at`, `updated_at`.

Every mode returns `200` — `chat`/`code`/`cowork` (the clone treats `code` and `cowork` as
first-class modes; `mode=chat` lists only plain chats when filtered).

`ConversationCreate`: `{title?, project_id?, endpoint_id?, model?, system_prompt?,
thinking?, effort?, incognito?, mode?, workspace_path?, permission_mode?}`.

`Message` fields: `id`, `conversation_id`, `role` (`user`/`assistant`/`tool`), `blocks`
(see block types below), `created_at`.

Block types (`blocks`, tagged by `type`):

- `{type: "text", text}`
- `{type: "thinking", thinking}`
- `{type: "tool_use", id, name, input}`
- `{type: "tool_result", tool_use_id, content, is_error, images?}` — `images` is an
  optional array of `{media_type, data}` (base64) returned by tools such as the Computer
  Use MCP screenshot tool
- `{type: "image", media_type, data}` (base64)

`ConversationDetail` is a flattened conversation object with an added `messages` array.
In incognito conversations the data comes from process memory; the detail endpoint works
for incognito IDs while the backend is running.

`GET /api/conversations?q=<text>` searches conversation titles and serialized message
blocks with a case-insensitive substring match (SQLite `instr(lower(...))`; ASCII
case-folding), composed with `project_id`/`mode` filters; incognito results are included
only with `include_incognito=true`. Use `POST /api/conversations/{id}/cancel` to stop a
running streaming turn: the backend aborts the provider stream, persists/emits partial
assistant blocks, and ends the stream with `done` containing `"cancelled": true`.

## Chat

| Method | Path | Body | Response |
| --- | --- | --- | --- |
| POST | `/api/chat` | `ChatRequest` | `{conversation_id, conversation, messages}` after the turn completes |
| POST | `/api/chat/stream` | `ChatRequest` | `text/event-stream` of `ChatEvent` JSON objects |
| GET | `/api/ws` | WebSocket upgrade | chat over WebSocket |

`ChatRequest` fields:

| Field | Type | Meaning |
| --- | --- | --- |
| `conversation_id` | string? | Continue an existing conversation; otherwise one is created |
| `project_id` | string? | Attach a new conversation to a project |
| `endpoint_id` | string? | Endpoint to use (ignored when continuing an existing conversation unless it has none) |
| `model` | string? | Model id for this conversation |
| `message` | string | The user's text |
| `attachments` | array | `{kind: "image"\|"pdf"\|"text", ...}` inputs (see `attachments.rs`); objects with `path`, `data`/`content`, `media_type`, `name` |
| `skill_ids` | string[] | Skills attached to this turn (full instructions injected) |
| `mcp_server_ids` | string[]? | `null` = every enabled MCP server; a list restricts MCP tools to those servers |
| `effort` | string? | `low`/`medium`/`high`/`xhigh`/`max` |
| `thinking` | bool? | Enable extended thinking / reasoning |
| `incognito` | bool? | Create an incognito conversation (memory-only) |
| `mode` | string? | `chat`/`code`/`cowork` |
| `workspace_path` | string? | Folder for the file tools |
| `permission_mode` | string? | `ask`/`accept_edits`/`full` |
| `title` | string? | Explicit title (otherwise generated from the first message) |

`POST /api/chat` returns `502` with `{"error": ...}` if the provider fails.

`POST /api/chat/stream` emits `data: {...}\n\n` framed events; a keep-alive comment is
sent every 15 seconds while the model is quiet. Event types:

| `type` | Additional fields |
| --- | --- |
| `conversation` | `conversation` |
| `user_message` | `message` |
| `history_reset` | `message?` — emitted when history was reset for a regenerate request |
| `title` | `title` |
| `message_start` | `iteration` (1-based provider call) |
| `block_start` | `iteration`, `index`, `kind` (`text`/`thinking`/`tool_use`) |
| `delta` | `iteration`, `index`, `text` |
| `thinking_delta` | `iteration`, `index`, `thinking` |
| `tool_start` | `iteration`, `index`, `id`, `name` |
| `tool_delta` | `iteration`, `index`, `partial_json` |
| `block_done` | `iteration`, `index`, `block` |
| `message` | `message` (persisted assistant or tool message) |
| `tool_exec_start` | `tool_use_id`, `name`, `input` |
| `tool_result` | `tool_use_id`, `name`, `content`, `is_error`, `images?` (`[{media_type, data}]` base64 images returned by the tool) |
| `error` | `message` |
| `done` | `conversation_id`, `title`, `cancelled` (true when stopped via the cancel endpoint; partial assistant message precedes it)

Example stream:

```
data: {"type":"conversation","conversation":{...}}

data: {"type":"user_message","message":{...}}

data: {"type":"message_start","iteration":1}
data: {"type":"block_start","iteration":1,"index":0,"kind":"thinking"}
data: {"type":"thinking_delta","iteration":1,"index":0,"thinking":"..."}
...
data: {"type":"tool_exec_start","tool_use_id":"toolu_1","name":"remember","input":{"content":"..."}}
data: {"type":"tool_result","tool_use_id":"toolu_1","name":"remember","content":"Saved memory","is_error":false}
...
data: {"type":"done","conversation_id":"conv_...","title":"..."}
```

WebSocket (`/api/ws`): send a JSON `ChatRequest` (or `{"type":"chat","request":{...}}`)
per frame. The server streams the same `ChatEvent` objects as text frames, followed by
`{"type":"stream_end"}` after a terminal `done`/`error` event. Multiple sequential chat
turns may be sent on one socket. Invalid JSON or a malformed request yields an `error`
frame.

### Built-in tools

Exposed to models as provider tool schemas and filtered by mode, settings and permission:

| Tool | When available |
| --- | --- |
| `list_skills`, `load_skill` | always |
| `remember` | `memory_enabled` |
| `fetch_url` | `enable_fetch_url` |
| `list_directory`, `read_file`, `search_files` | any chat with a workspace |
| `write_file`, `edit_file` | code/cowork with workspace and `accept_edits`/`full` |
| `run_command` | code/cowork with workspace and `full` |

MCP tools are named `mcp__<server>__<tool>` (slashes and non-alphanumerics normalized;
names longer than 64 characters are hash-truncated).

## Artifacts

| Method | Path | Response |
| --- | --- | --- |
| GET | `/api/artifacts` | `[Artifact]` newest first, max 400 assistant messages scanned |

`Artifact`: `{id, conversation_id, conversation_title, message_id, title, language,
code, created_at}`. Artifacts are derived on demand from fenced code blocks with at least
5 significant lines (html, python, rust, css, dart, sql, json, mermaid, markdown, shell,
etc.) in persisted non-incognito assistant messages.

## Skills

| Method | Path | Body | Response |
| --- | --- | --- | --- |
| GET | `/api/skills` | — | `[Skill]` |
| POST | `/api/skills` | `{name, description?, content?, enabled?, source?}` | `Skill` |
| PUT | `/api/skills/{id}` | same | `Skill` |
| DELETE | `/api/skills/{id}` | — | `{ok: true}` |
| POST | `/api/skills/{id}/toggle` | — | `Skill` (flips `enabled`) |
| POST | `/api/skills/import` | raw Markdown, or zip/`.skill` bytes; query `?name=` fallback | `Skill` |
| POST | `/api/skills/import_file` | `{path, name?}` | `Skill` |

`Skill`: `{id, name, description, content, enabled, source, created_at, updated_at}` where
`source` is `bundled`, `user` or `import`. Import parses YAML-style frontmatter
(`name`, `description`) and falls back to the first paragraph. Seven bundled skills are
seeded: `docx`, `pdf`, `pdf-reading`, `pptx`, `xlsx`, `frontend-design`,
`draft-design-system`.

## MCP connectors

| Method | Path | Body | Response |
| --- | --- | --- | --- |
| GET | `/api/mcp` | — | `[McpServer]` |
| POST | `/api/mcp` | `McpServerInput` | `McpServer` |
| PUT | `/api/mcp/{id}` | `McpServerInput` | `McpServer` |
| DELETE | `/api/mcp/{id}` | — | `{ok: true}` |
| POST | `/api/mcp/{id}/connect` | — | `McpServer` with discovered tools/resources/prompts |
| POST | `/api/mcp/{id}/disconnect` | — | `McpServer` |
| POST | `/api/mcp/{id}/call` | `{tool, arguments?}` | MCP `tools/call` result (may contain `image` content blocks; `403` while Computer Use is disabled in settings) |
| POST | `/api/mcp/{id}/read_resource` | `{uri}` | MCP `resources/read` result |
| POST | `/api/mcp/{id}/get_prompt` | `{name, arguments?}` | MCP `prompts/get` result |
| POST | `/api/mcp/import` | Claude Desktop config JSON `{"mcpServers": {...}}` | `[McpServer]` created |

`McpServerInput`: `{name, transport?, command?, args?, env?, url?, headers?, enabled?}`.
Transport is `stdio` (default when `command` is present), `http` or `sse`.

`McpServer` fields: `id`, `name`, `transport`, `command`, `args`, `env` (redacted in
responses), `url`, `headers` (redacted), `enabled`, `status` (`connected`/`connecting`/
`disconnected`/`error`), `last_error`, `tools` (`[{name, description, input_schema}]`),
`resources` (`[{uri, name, description, mime_type}]`), `prompts` (`[{name, description,
arguments}]`), `created_at`. Secrets in `env`/`headers` are replaced with `••••` on read
and preserved when an update omits them.

The seeded `Local Tools (Demo)` stdio server runs
`python3 <data_dir>/demo_mcp.py` and provides tools `echo` (`{text}`), `get_time`,
`calculate` (`{expression}`), `save_note` (`{title, content}`), `list_notes`,
`read_note` (`{title}`); resources `demo://about` and `notes://all`; prompt
`summarize_notes`. MCP transport failures return `502`.

The seeded **`Computer Use`** stdio server runs `python3 <data_dir>/computer_use_mcp.py`
(`python` on Windows) and exposes 42 tools: `request_access` (must be called first; args
`apps`, `reason`, optional `clipboardRead`, `clipboardWrite`, `systemKeyCombos`),
`list_granted_applications`, `list_apps`, `open_application`, `screenshot` (returns
`image/png` MCP image content), `zoom`, `cursor_position`, `left_click`,
`double_click`, `triple_click`, `right_click`, `middle_click`, `left_click_drag`,
`mouse_move`, `scroll`, `type`, `key`, `hold_key`, `left_mouse_down`, `left_mouse_up`,
`wait`, `switch_display`, `read_clipboard`, `write_clipboard`, `request_full_control`,
`release_full_control`, `computer_batch`, `app_list_windows`, `app_screenshot`,
`app_zoom`, `app_ax_find`, `app_click`, `app_type`, `app_key`, `app_scroll`,
`app_focus`, `app_drag`, `app_menu`, `app_read_element`, `app_batch`, `app_release`,
`app_bring_to_current_space`. Direct calls to this server return `403` until
`computer_use_enabled` is true; in chats its tools are additionally hidden unless the
conversation `permission_mode` is `full`. Chat tool results may carry `images` (see
`tool_result` above); the backend forwards MCP image content to both provider families.

## Memories

| Method | Path | Body | Response |
| --- | --- | --- | --- |
| GET | `/api/memories` | — | `[Memory]` |
| POST | `/api/memories` | `{content}` | `Memory` |
| DELETE | `/api/memories/{id}` | — | `{ok: true}` |

`Memory`: `{id, content, created_at}`. Memories (when `memory_enabled`) are included in
the system prompt. The `remember` tool writes them.

## Filesystem browser and workspace editor

Used by the desktop app's workspace picker and panel.

| Method | Path | Query / body | Response |
| --- | --- | --- | --- |
| GET | `/api/fs/roots` | — | `{home, cwd}` |
| GET | `/api/fs/list` | `?path=` | `{path, parent, entries: [{name, path, is_dir}]}` |
| GET | `/api/fs/tree` | `?path=` | `{path, name, children: [{name, path, is_dir, children}]}` |
| GET | `/api/fs/file` | `?path=` | `{path, content, size}` |
| POST | `/api/fs/file` | `{path, content}` | `{ok, path, size}` |

`~` is expanded in paths. `list` hides dotfiles; `tree` walks up to depth 4, skips
`.git`, `node_modules`, `target`, `build`, `.dart_tool`, `dist`, `.next`, `__pycache__`,
`.venv`, `venv`, and caps at 600 entries. Reading rejects files over 2 MB and binary
files; writing rejects content over 5 MB and requires the parent folder to exist.

These endpoints are for the UI's own folder browser/editor and are not sandboxed to a
workspace; the **model-facing** file tools in chats are sandboxed by
`resolve_in_workspace`.

## Static files (optional)

The backend can serve a built Flutter web bundle if `--static-dir`/`CLAUDE_CLONE_STATIC_DIR`
(or auto-detected `frontend/build/web`) exists. The Linux desktop deliverable does not use
this; it talks to the API directly.
