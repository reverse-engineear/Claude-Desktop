# Claude Desktop Clone

A cross-platform desktop client modeled on Claude Desktop, built as a **Flutter** desktop
app with a **Rust** backend. The backend speaks both the **Anthropic Messages API** and
**OpenAI-compatible Chat Completions** (OpenAI, Ollama, LM Studio, vLLM, OpenRouter, any
local server), manages **MCP connectors**, **skills**, **projects**, **conversations**,
**artifacts**, **memories**, and sandboxed workspace tools. The Linux desktop build is the
primary tested target.

The product shape and protocols were derived from a REA (reverse-engineering) pass over
the official Claude Desktop Linux package — see [`docs/rea-findings.md`](docs/rea-findings.md).

![Chat with tool use](docs/screenshots/chat-tool-artifact.png)

## Features

- **Chat with streaming** — SSE token streaming, extended thinking blocks with effort
  levels (`low`/`medium`/`high`/`xhigh`/`max`), markdown rendering, code blocks with copy,
  regenerate, attachments, titles.
- **Two provider families** — Anthropic (`/v1/messages`) and OpenAI-compatible
  (`/v1/chat/completions`); multiple endpoints with key/header/base-URL config, connection
  test, and remote model discovery (`/v1/models`).
- **Agent tool loop** — built-in tools (`read_file`, `write_file`, `edit_file`,
  `list_directory`, `search_files`, `run_command`, `fetch_url`, `remember`,
  `list_skills`, `load_skill`) plus every tool from connected MCP servers.
- **Workspace & permissions** — Chat / Code / Cowork modes with a workspace folder picker,
  file tree, editor, and permission modes (`ask`, `accept_edits`, `full`) enforced by the
  backend; all model file access is sandboxed to the workspace.
- **MCP connectors** — stdio and HTTP/SSE servers, connect/disconnect, live status,
  tool/resource/prompt browsers with test calls, Claude Desktop config JSON import, and a
  bundled demo stdio server (`echo`, `get_time`, `calculate`, notes tools/resources/prompt).
- **Skills** — seven bundled skills matching Claude Desktop (`docx`, `pdf`, `pdf-reading`,
  `pptx`, `xlsx`, `frontend-design`, `draft-design-system`), CRUD + toggle, Markdown/zip
  `.skill` import, composer attachment, automatic system-prompt injection.
- **Projects, artifacts, memories** — project instructions injected into chats; fenced
  code blocks surfaced in a dedicated artifact browser; persistent memories editable in
  Customize or saved by the `remember` tool.
- **Incognito chats** — kept only in backend memory, excluded from SQLite and the normal
  conversation list, gone after restart.
- **Persistence** — SQLite (WAL) in the data directory; conversations, messages, settings,
  endpoints, skills, MCP configs, projects and memories survive restarts.
- **Warm light/dark UI** — collapsible sidebar, keyboard shortcuts (`Ctrl/Cmd+K`, `B`,
  `,`, `Esc`), Enter to send / Shift+Enter newline, settings screen, responsive layout.

## Screenshots

| Home | Customize · Skills | Customize · Connectors | Customize · Models |
| --- | --- | --- | --- |
| ![](docs/screenshots/home.png) | ![](docs/screenshots/customize-skills.png) | ![](docs/screenshots/customize-connectors.png) | ![](docs/screenshots/customize-models.png) |

## Quickstart (Linux desktop)

Prerequisites:

- Rust toolchain (`cargo`) for the backend.
- Flutter SDK with Linux desktop enabled, plus `clang`, `cmake`, `ninja-build`,
  `pkg-config` and GTK 3 development headers for the frontend.
- Python 3 (for the bundled demo MCP server; optional but seeded by default).

1. **Build and start the backend** (listens on `http://127.0.0.1:8787`):

   ```bash
   scripts/build-backend.sh --release
   scripts/run-backend.sh
   ```

   Data (SQLite DB + `demo_mcp.py`) defaults to the platform user data directory
   (`~/.local/share/claude-desktop-clone` on Linux). Use `--data-dir <dir>` or
   `CLAUDE_CLONE_DATA_DIR` to change it.

2. **Build and run the Flutter Linux app** (in another terminal):

   ```bash
   scripts/build-frontend.sh
   ./frontend/build/linux/$(uname -m)/release/bundle/claude_desktop_clone
   ```

   The app connects to `http://127.0.0.1:8787` by default. Override at build time with
   `flutter build linux --release --dart-define=API_BASE_URL=http://host:port`.

3. **Configure an endpoint** — open **Customize → Models & endpoints**. Three endpoints
   are seeded (Anthropic, OpenAI, local OpenAI-compatible); edit one to add your API key
   or point `base_url` at a local server, press **Test**, and set it as default (or pick a
   model from the composer's model menu). Then start chatting.

A prebuilt Linux arm64 bundle from the verification run is at
`frontend/build/linux/arm64/release/bundle/`.

### Backend CLI and environment

```
claude-desktop-clone [--host HOST] [--port PORT] [--data-dir DIR]
                     [--static-dir DIR] [--no-static] [--version] [--help]
```

| Env var | CLI flag | Default |
| --- | --- | --- |
| `CLAUDE_CLONE_HOST` | `--host` | `127.0.0.1` |
| `CLAUDE_CLONE_PORT` | `--port`, `-p` | `8787` |
| `CLAUDE_CLONE_DATA_DIR` | `--data-dir` | platform user data dir |
| `CLAUDE_CLONE_STATIC_DIR` | `--static-dir` | optional built web bundle |
| `RUST_LOG` | — | `info,claude_desktop_clone_backend=debug,tower_http=warn` |

`--no-static` disables serving a static bundle entirely (used when running the desktop
app). `--static-dir` is only needed if you also want a browser-served frontend; the Linux
desktop app does not require it.

## Testing

```bash
# Backend unit/integration tests (mock Anthropic & OpenAI SSE servers, DB, sandbox, tools)
cd backend && cargo test --test core

# Frontend static analysis and widget tests
cd frontend && flutter analyze && flutter test

# End-to-end smoke test: mock provider + fresh backend + full API/tool/incognito/restart checks
bash scripts/smoke-test.sh
```

The smoke test starts `scripts/mock_provider.py` (a fake Anthropic/OpenAI SSE provider)
and a backend on temporary ports/data dir, then exercises chat streaming for both
provider types, tool calls (`remember`, `write_file`, MCP `echo`/`calculate`), thinking
blocks, artifact extraction, projects, skills, incognito isolation, workspace permissions,
and persistence across a backend restart. The full log of the last verified run was 85
checks before restart + 6 checks after restart, all passing.

### Manual GUI test without a display

On a headless Linux box:

```bash
Xvfb :77 -screen 0 1400x900x24 &
CLAUDE_CLONE_DATA_DIR=/tmp/claude-data ./backend/target/release/claude-desktop-clone --no-static &
DISPLAY=:77 ./frontend/build/linux/arm64/release/bundle/claude_desktop_clone &
```

## Project layout

```
claude-desktop-clone/
├── backend/                 Rust backend (axum + tokio + rusqlite + reqwest)
│   ├── src/
│   │   ├── main.rs          CLI/env startup
│   │   ├── lib.rs           router + server
│   │   ├── api.rs           /api/* routes, SSE/WS chat, static files
│   │   ├── agent.rs         chat pipeline, system prompt, tool loop, persistence
│   │   ├── providers.rs     Anthropic + OpenAI streaming & model discovery
│   │   ├── tools.rs         built-in tools, workspace sandbox, permissions
│   │   ├── mcp.rs           MCP client manager (stdio + HTTP/SSE)
│   │   ├── attachments.rs   image/PDF/text attachment resolution
│   │   ├── db.rs            SQLite schema + CRUD + artifacts
│   │   ├── seed.rs          first-run defaults, skills, demo MCP
│   │   ├── state.rs         AppState + incognito store
│   │   └── models.rs        shared serde models + catalog
│   ├── scripts/demo_mcp.py  bundled demo MCP server (embedded at build time)
│   └── tests/core.rs        integration tests with mock providers
├── frontend/                Flutter desktop app
│   ├── lib/
│   │   ├── main.dart        app entry
│   │   ├── app_state.dart   ChangeNotifier state + chat streaming
│   │   ├── api.dart         HTTP client + SSE parser
│   │   ├── models.dart      Dart data models
│   │   ├── theme.dart       colors/theme
│   │   ├── screens/         home_shell, chat_view, projects, artifacts,
│   │   │                    customize (skills/connectors/models/memories), settings
│   │   └── widgets/         composer, message_view, markdown_view, sidebar,
│   │                        workspace_panel, common
│   ├── linux/               Linux runner (GTK)
│   └── test/                widget tests
├── scripts/
│   ├── build-backend.sh     cargo build helper
│   ├── run-backend.sh       start backend (release if built, else debug)
│   ├── build-frontend.sh    pub get, analyze, test, flutter build linux --release
│   ├── mock_provider.py     mock Anthropic/OpenAI SSE provider
│   ├── smoke_test.py        end-to-end API assertions
│   └── smoke-test.sh        orchestrates mock + backend + restart check
├── docs/
│   ├── architecture.md      module map, chat/tool loop, storage, frontend state
│   ├── api.md               all HTTP routes, SSE/WS chat protocol, tool list
│   ├── rea-findings.md      REA method, evidence, coverage, findings, adoption
│   ├── rea/                 raw REA evidence bundles and summaries
│   └── screenshots/         screenshots captured from the Linux build under Xvfb
├── reference/               official Claude Desktop .deb + extracted ASAR (analysis only)
└── README.md
```

## Documentation

- [`docs/architecture.md`](docs/architecture.md) — system design and data flow
- [`docs/api.md`](docs/api.md) — complete API, SSE/WS event protocol, tool reference
- [`docs/rea-findings.md`](docs/rea-findings.md) — what REA found in Claude Desktop and
  how the clone maps to it

## Known limitations

- **Streaming cancel** — the Stop button in the composer unlocks the UI immediately, but
  the backend finishes (and persists) the in-flight model turn; there is no server-side
  abort endpoint yet.
- **Web build** — the deliverable is the Linux desktop app; the Flutter web build target
  was not validated and the backend no longer auto-serves a web bundle (use the desktop
  bundle or build web yourself with `--static-dir`).
- **Incognito and tools** — incognito conversations never touch SQLite, but built-in tools
  still run normally, so an incognito turn that explicitly calls `remember` will save a
  memory if memory is enabled. The UI hides the memory toggle for incognito drafts.
- **Attachments** — image/PDF attachments are forwarded as provider blocks for
  vision-capable Anthropic models; OpenAI-compatible endpoints receive text attachments and
  images only when the model is vision-capable (the clone sends image parts; support
  depends on the server).
- **MCP** — stdio, Streamable HTTP and SSE transports are implemented; OAuth flows for
  remote MCP servers and MCP sampling/elicitation are not.
- **Not affiliated with Anthropic.** No official binaries, fonts, or assets are bundled or
  required at runtime; `reference/` contains the downloaded package only as analysis input.
