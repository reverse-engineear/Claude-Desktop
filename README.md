# Claude Desktop Clone

A cross-platform desktop client modeled on Claude Desktop, built as a **Flutter** desktop
app with a **Rust** engine. The engine speaks both the **Anthropic Messages API** and
**OpenAI-compatible Chat Completions** (OpenAI, Ollama, LM Studio, vLLM, OpenRouter, any
local server), manages **MCP connectors**, **skills**, **projects**, **conversations**,
**artifacts**, **memories**, and sandboxed workspace tools. **Windows and Linux** desktop
are the only targets: the Flutter project is generated with
`flutter create --platforms=linux,windows` and ships only the `frontend/linux/` and
`frontend/windows/` platform runners.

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
- **Computer use (MCP)** — bundled `Computer Use` MCP server with 67 tools modeled on
  Claude Desktop's computer-use surface: screenshots/zoom as images returned to the model,
  mouse clicks/drags/scroll/move, typing and key chords, clipboard, browser automation and
  page reading, Android/emulator device tools via ADB, Windows accessibility trees,
  app-scoped screenshots/element lists/app control, voice read-aloud/dictation, batch
  actions, access allowlist and full control requests. Opt-in via **Settings → Computer use**
  and usable only in **Full access** chats.
- **Workspace & permissions** — Chat / Code / Cowork modes with a workspace folder picker,
  file tree, editor, and permission modes (`ask`, `accept_edits`, `full`) enforced by the
  engine; all model file access is sandboxed to the workspace.
- **MCP connectors** — stdio and HTTP/SSE servers, connect/disconnect, live status,
  tool/resource/prompt browsers with test calls, Claude Desktop config JSON import, and a
  bundled demo stdio server (`echo`, `get_time`, `calculate`, notes tools/resources/prompt).
- **Skills** — seven bundled skills matching Claude Desktop (`docx`, `pdf`, `pdf-reading`,
  `pptx`, `xlsx`, `frontend-design`, `draft-design-system`), CRUD + toggle, Markdown/zip
  `.skill` import, composer attachment, automatic system-prompt injection.
- **Projects, artifacts, memories** — project instructions injected into chats; fenced
  code blocks surfaced in a dedicated artifact browser; persistent memories editable in
  Customize or saved by the `remember` tool.
- **Incognito chats** — kept only in engine memory, excluded from SQLite and the normal
  conversation list, gone after restart.
- **Persistence** — SQLite (WAL) in the data directory; conversations, messages, settings,
  endpoints, skills, MCP configs, projects and memories survive restarts.
- **Chat management** — server-side **Stop** aborts streaming mid-turn and keeps partial
  output, conversation **search** across titles and message content, regenerate, Markdown
  export, projects, artifacts and incognito chats.
- **Expanded Claude Desktop parity** — plugins/extensions directory, marketplaces and
  custom plugin installs; response styles; local account profile and usage dashboard;
  scheduled tasks with background runner and run history; web search, deep research and
  page fetch; project knowledge files; message edit/delete/branch, feedback and sharing;
  saved artifacts, rendered previews, find-in-artifact, export and open-in-browser;
  interactive tool approvals in Ask mode; Code/Cowork workspace tabs for Files, Git
  Changes/Diff, Terminal and Preview with file search/create/rename/delete; Quick Entry,
  Command Palette, Side Chat and Notifications; voice speak/dictation hooks; full
  export/import plus JSON/ADMX/plist configuration templates and Claude Code session
  import; diagnostics, cache cleanup, reset and update checks; 42-locale registry with
  RTL support; MCP reload/logs, prompt caching, retries, OpenAI Responses API and richer
  MCP transports.
- **Warm light/dark UI** — collapsible sidebar, keyboard shortcuts (`Ctrl/Cmd+K`, `B`,
  `,`, `Esc`, `Ctrl/Cmd+Shift+P/K/S`), Enter to send / Shift+Enter newline, settings screen,
  responsive layout.

## Screenshots

| Home | Customize · Skills | Customize · Connectors | Customize · Models |
| --- | --- | --- | --- |
| ![](docs/screenshots/home.png) | ![](docs/screenshots/customize-skills.png) | ![](docs/screenshots/customize-connectors.png) | ![](docs/screenshots/customize-models.png) |

## Build in Android Studio (Windows & Linux desktop)

The repository ships the complete Flutter project in `frontend/`, including the
`windows/` and `linux/` desktop platform runners (generated with
`flutter create --platforms=linux,windows`), analysis options and tests. You can open
`frontend/` directly in Android Studio with the **Flutter** and **Dart** plugins
installed.

Prerequisites:

- **Rust** (`cargo`) for the engine and **Flutter SDK** (3.47+ / Dart 3.13+, required by
  the resolved `material_ui` 1.14 dependency; developed on 3.52/Dart 3.15 and CI tracks
  stable).
- **Linux desktop:** `clang`, `cmake`, `ninja-build`, `pkg-config`, `libgtk-3-dev`.
- **Windows desktop:** Windows 10/11 and Visual Studio 2022 with the
  **Desktop development with C++** workload (includes CMake and the Windows SDK).
- **Python 3** (optional, for the seeded demo MCP server; on Windows the engine runs
  `python`, on Linux/macOS `python3`).

Steps:

1. **Start the Rust engine first** (it listens on `http://127.0.0.1:8787`):

   Windows (PowerShell):

   ```powershell
   .\scripts\build-engine.ps1 --release
   .\scripts\run-engine.ps1
   ```

   Linux:

   ```bash
   scripts/build-engine.sh --release
   scripts/run-engine.sh
   ```

   The engine can also be started from any terminal with
   `cargo run --release --manifest-path frontend/engine/Cargo.toml`.

2. **Open `frontend/` in Android Studio** (File → Open → select the `frontend` folder,
   not the repository root). Wait for pub get / indexing to finish. The Flutter device
   selector in the toolbar will list **Linux (desktop)** and/or **Windows (desktop)** once
   the corresponding toolchain is detected.

3. **Select a desktop device and press Run** (▶), or run from a terminal:

   ```bash
   cd frontend
   flutter pub get
   flutter run -d linux      # Linux
   flutter run -d windows    # Windows
   ```

4. **Release builds from the command line:**

   ```bash
   # Linux
   scripts/build-frontend.sh
   # Windows (PowerShell)
   .\scripts\build-frontend.ps1
   ```

   Outputs:

   - Linux: `frontend/build/linux/<arch>/release/bundle/claude_desktop_clone`
   - Windows: `frontend\build\windows\x64\runner\Release\claude_desktop_clone.exe`

   The app connects to `http://127.0.0.1:8787` by default. Point it at another engine at
   build/run time with `--dart-define=API_BASE_URL=http://host:port` (for example
   `flutter run -d windows --dart-define=API_BASE_URL=http://127.0.0.1:8787`).

5. **Configure an endpoint** — open **Customize → Models & endpoints**. Three endpoints
   are seeded (Anthropic, OpenAI, local OpenAI-compatible); edit one to add your API key
   or point `base_url` at a local server, press **Test**, and set it as default (or pick a
   model from the composer's model menu). Then start chatting.

If the engine is not running, the app shows a "Cannot reach the engine" screen with a
**Retry connection** button; start the engine and retry.

> **Platform status:** the Linux desktop build is built and exercised end-to-end in this
> repository's test environment. The Windows runner and cross-platform Rust code paths
> (`cmd /C` for `run_command`, `python` for the demo MCP server, Windows path handling) are
> included and configured, but a Windows binary could not be compiled on the Linux build
> host. Only Windows and Linux desktop platforms are included (no Android, iOS, macOS or
> web runners).

### Command-line quickstart (Linux desktop)

Data (SQLite DB + `demo_mcp.py`) defaults to the platform user data directory
(`~/.local/share/claude-desktop-clone` on Linux, `%APPDATA%\claude-desktop-clone` on
Windows). Use `--data-dir <dir>` or `CLAUDE_CLONE_DATA_DIR` to change it.

A prebuilt Linux arm64 bundle from the verification run is at
`frontend/build/linux/arm64/release/bundle/`.

## Packaging & releases

Build self-contained desktop packages that bundle the Rust engine and Flutter app with a
launcher, data directory handling and cleanup on exit. See
[`docs/packaging.md`](docs/packaging.md) for prerequisites, layout and installer details.

```bash
# Linux: dist/claude-desktop-clone-linux-<arch>.tar.gz
scripts/package-linux.sh                 # full release build
scripts/package-linux.sh --skip-build    # repackage existing release artifacts
scripts/package-linux.sh --skip-build --deb   # also build a .deb (needs dpkg-deb)
```

```powershell
# Windows: dist\claude-desktop-clone-windows-<arch>\ and .zip
.\scripts\package-windows.ps1
.\scripts\package-windows.ps1 -SkipBuild
# Optional Inno Setup installer after packaging:
ISCC.exe scripts\package-windows.iss
```

Linux packages include `bin/claude-desktop-clone` (engine),
`bin/claude-desktop-clone-engine`, `frontend/` (Flutter bundle), `start.sh` and a
`.desktop` entry. `start.sh` stores data in
`${XDG_DATA_HOME:-$HOME/.local/share}/claude-desktop-clone` and manages the engine
process. Windows packages include `frontend\` (Flutter Release files),
`bin\claude-desktop-clone-engine.exe`, `start.ps1` / `start.cmd`, and default the data
directory to `%APPDATA%\claude-desktop-clone`.

Packaged builds and the Inno Setup installer are **unsigned** unless you configure
signing (Authenticode/SignTool or Linux package signing), so SmartScreen or package
signature warnings may appear. Linux packaging was verified on this host; the Windows
scripts and Windows CI job are written for Windows but not executed in this Linux
environment.

## Computer use (MCP)

The bundled **Computer Use** connector is seeded on first run as a stdio MCP server
(`<data_dir>/computer_use_mcp.py`, embedded in the engine binary) and is disabled for
chats by default. It mirrors the tool surface observed in Claude Desktop's computer-use
MCP (screenshots, zoom, cursor, clicks, drags, scroll, type, key, clipboards, apps,
batch, access control).

To use it:

1. **Customize → Connectors** should show `Computer Use` connected with 42 tools (it
   needs Python 3 on PATH: `python3` on Linux/macOS, `python` on Windows).
2. **Settings → Computer use** → enable and confirm the consent dialog. This is stored as
   `computer_use_enabled` and defaults to off.
3. In a chat, set the permission chip in the composer to **Full access**. Computer-use
   tools are only exposed to the model when the setting is on *and* the chat is Full
   access; with **Ask before edits** or **Accept edits** the tools are hidden and any call
   is rejected as an unknown tool.
4. Ask the model to perform a desktop task. The system prompt instructs it to call
   `mcp__Computer_Use__request_access` first with the apps/window it needs, then take a
   `screenshot` and act on frame coordinates. Screenshots are returned as MCP image
   blocks, forwarded to the model as images (Anthropic `tool_result` image blocks; an
   image user message after tool results on OpenAI-compatible endpoints), persisted with
   the tool result, and shown in the chat's tool-result card (expand to view).

![Computer use tool cards](docs/screenshots/computer-use-tools.png)

Example tool flow: `request_access` → `screenshot` → `left_click` / `type` / `key` →
`screenshot`. The mock provider in `scripts/mock_provider.py` has a `COMPUTER_USE_TEST`
prompt that exercises request_access → screenshot → mouse_move end-to-end, and
`scripts/test_computer_use.py` runs it (plus direct MCP and persistence checks) under a
private Xvfb on Linux.

Safety and platform notes:

- Enabling requires an explicit confirmation dialog; API calls to the Computer Use MCP
  server return `403` while the setting is off, and chat tool exposure additionally
  requires Full access.
- `request_access` records the session allowlist and clipboard grants; other tools fail
  until it is called. `request_full_control` / `release_full_control` track full-screen
  control state. `app_read_element` never returns password fields.
- **Linux:** X11 via `libX11`/`libXtst` (works on X11 and XWayland). Screen capture and
  input use the X display in `DISPLAY`. Clipboard tools require `xclip` or `xsel`.
- **Windows:** Win32 via ctypes (GDI capture, SendInput/keybd_event, EnumWindows,
  clipboard, classic menu bar). The Windows path is implemented but was not executable in
  the Linux test environment.
- **Limitations vs. Claude Desktop's native computer use:** non-granted windows are
  masked with solid rectangles rather than filtered at the compositor (the desktop
  background remains); `app_*` tools bring the target window to the foreground rather than
  acting in the background; app element lists are coarse (window + child windows, not
  full platform accessibility trees such as macOS AX / Windows UIA); `app_menu` only reads
  classic Win32 menus; display switching is best-effort (XRandR on Linux / monitor
  enumeration on Windows, falling back to the primary display); Linux clipboard requires
  `xclip`/`xsel`; Unicode typing on X11 uses a temporary keycode remap that can fail on
  unusual layouts. This is an independent implementation, not Anthropic's native helper.

### Engine CLI and environment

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
| `RUST_LOG` | — | `info,claude_clone_engine=debug,tower_http=warn` |

`--no-static` disables serving a static bundle entirely (used when running the desktop
app). `--static-dir` is only needed if you also want a browser-served frontend; the
desktop apps do not require it.

## Testing

```bash
# Engine unit/integration tests (mock Anthropic & OpenAI SSE servers, DB, sandbox, tools)
cd frontend/engine && cargo test --test core

# Frontend static analysis and widget tests
cd frontend && flutter analyze && flutter test

# End-to-end smoke test: mock provider + fresh engine + full API/tool/incognito/restart checks
bash scripts/smoke-test.sh

# Computer Use MCP E2E test (starts its own Xvfb on Linux; 41 checks)
python3 scripts/test_computer_use.py
```

The smoke test starts `scripts/mock_provider.py` (a fake Anthropic/OpenAI SSE provider)
and a engine on temporary ports/data dir, then exercises chat streaming for both
provider types, tool calls (`remember`, `write_file`, MCP `echo`/`calculate`), thinking
blocks, artifact extraction, projects, skills, incognito isolation, workspace permissions,
and persistence across a engine restart. The full log of the last verified run was 85
checks before restart + 6 checks after restart, all passing.

### Continuous integration

[`.github/workflows/ci.yml`](.github/workflows/ci.yml) runs on pushes and pull requests:

- **Linux (`ubuntu-latest`)** — `cargo test --test core`, engine release build,
  `flutter pub get`/`analyze`/`test`, `flutter build linux --release`,
  `bash scripts/smoke-test.sh`, and `python3 scripts/test_computer_use.py` (with Xvfb and
  the GTK/X11 apt dependencies installed).
- **Windows (`windows-latest`)** — `cargo test --test core`,
  `flutter pub get`/`analyze`/`test`, and `flutter build windows --release` using the
  PowerShell shell.

### Manual GUI test without a display

On a headless Linux box:

```bash
Xvfb :77 -screen 0 1400x900x24 &
CLAUDE_CLONE_DATA_DIR=/tmp/claude-data ./frontend/engine/target/release/claude-desktop-clone --no-static &
DISPLAY=:77 ./frontend/build/linux/arm64/release/bundle/claude_desktop_clone &
```

## Project layout

```
claude-desktop-clone/
├── frontend/                Flutter desktop app + Rust engine (open this in Android Studio)
│   ├── lib/
│   │   ├── main.dart        app entry
│   │   ├── app_state.dart   ChangeNotifier state + chat streaming
│   │   ├── api.dart         HTTP client + SSE parser
│   │   ├── models.dart      Dart data models
│   │   ├── theme.dart       colors/theme
│   │   ├── screens/         home_shell, chat_view, projects, artifacts,
│   │   │                    scheduled_view, plugins/styles, customize, settings
│   │   └── widgets/         composer, message_view, markdown_view, sidebar,
│   │                        workspace_panel, command_palette, quick_entry, common
│   ├── linux/               Linux runner (GTK 3, CMake; flutter create --platforms=linux)
│   ├── windows/             Windows runner (Win32/C++, CMake; flutter create --platforms=windows)
│   ├── test/                widget tests
│   └── engine/              Rust engine (axum + tokio + rusqlite + reqwest)
│       ├── src/
│       │   ├── main.rs          CLI/env startup
│       │   ├── lib.rs           router + server
│       │   ├── api.rs           /api/* routes, SSE/WS chat, static files
│       │   ├── agent.rs         chat pipeline, system prompt, tool loop, persistence
│       │   ├── providers.rs     Anthropic + OpenAI streaming & model discovery
│       │   ├── tools.rs         built-in tools, workspace sandbox, permissions
│       │   ├── mcp.rs           MCP client manager (stdio + HTTP/SSE)
│       │   ├── attachments.rs   image/PDF/text attachment resolution
│       │   ├── db.rs            SQLite schema + CRUD + artifacts
│       │   ├── seed.rs          first-run defaults, skills, demo MCP
│       │   ├── features.rs      plugins, styles, account/usage, export/import, diagnostics
│       │   ├── scheduler.rs     scheduled tasks + background runner
│       │   ├── workspace.rs     git, terminal, file ops, previews
│       │   ├── web.rs           web search, fetch, deep research
│       │   ├── state.rs         AppState + incognito store
│       │   └── models.rs        shared serde models + catalog
│       ├── scripts/demo_mcp.py  bundled demo MCP server (embedded at build time)
│       ├── scripts/computer_use_mcp.py  bundled Computer Use MCP server (67 tools, ctypes)
│       └── tests/core.rs        integration tests with mock providers
├── scripts/
│   ├── build-engine.sh / .ps1   cargo build helper (Bash / PowerShell)
│   ├── run-engine.sh / .ps1     start engine (release if built, else debug)
│   ├── build-frontend.sh         pub get, analyze, test, flutter build linux|windows
│   ├── build-frontend.ps1        Windows PowerShell build (default target: windows)
│   ├── package-linux.sh     Linux tar.gz (+ optional .deb) packager
│   ├── package-windows.ps1  Windows portable zip packager
│   ├── package-windows.iss  optional Inno Setup installer template
│   ├── mock_provider.py     mock Anthropic/OpenAI SSE provider
│   ├── smoke_test.py        end-to-end API assertions
│   ├── smoke_extended.py    extended feature API assertions
│   ├── smoke-test.sh        orchestrates mock + engine + restart check
│   ├── test_computer_use.py Computer Use MCP E2E test (uses Xvfb on Linux)
├── .github/workflows/ci.yml  Linux + Windows CI (tests, builds, smoke, computer use)
├── docs/
│   ├── architecture.md      module map, chat/tool loop, storage, frontend state
│   ├── api.md               all HTTP routes, SSE/WS chat protocol, tool list
│   ├── packaging.md         Linux/Windows packaging, installers, CI, releases
│   ├── rea-findings.md      REA method, evidence, coverage, findings, adoption
│   ├── rea/                 raw REA evidence bundles and summaries
│   └── screenshots/         screenshots captured from the Linux build under Xvfb
├── reference/               official Claude Desktop .deb + extracted ASAR (analysis only)
└── README.md
```

## Documentation

- [`docs/architecture.md`](docs/architecture.md) — system design and data flow
- [`docs/api.md`](docs/api.md) — complete API, SSE/WS event protocol, tool reference
- [`docs/packaging.md`](docs/packaging.md) — Linux/Windows packaging, Inno Setup, CI, releases
- [`docs/rea-findings.md`](docs/rea-findings.md) — what REA found in Claude Desktop and
  how the clone maps to it

## Known limitations

- **Local-first substitutes** — accounts, usage limits, plugin directory, remote pairing,
  and update checks are implemented locally rather than backed by Anthropic cloud services.
  Plugin installs register manifest metadata and permissions; arbitrary third-party plugin
  code is not executed. Cowork remains a local agent mode rather than a hardware-isolated
  VM. Browser/device tools require a desktop browser, Python 3, and ADB for device actions;
  dictation/read-aloud require OS speech engines (Windows System.Speech, `spd-say`/`espeak`,
  or macOS `say`).
- **Streaming cancel** — the Stop button aborts the in-flight provider stream and keeps
  partial output; a built-in tool already executing (for example a long `run_command`)
  may finish before the turn stops.
- **Platform scope** — Windows and Linux desktop only (generated with
  `flutter create --platforms=linux,windows`); Android, iOS, macOS and web runners are not
  included.
- **Windows build** — source and runner files target Windows desktop, but the Windows
  binary is not compiled/tested in this Linux-only build environment.
- **Incognito and tools** — incognito conversations never touch SQLite, but built-in tools
  still run normally, so an incognito turn that explicitly calls `remember` will save a
  memory if memory is enabled. The UI hides the memory toggle for incognito drafts.
- **Attachments** — image/PDF attachments are forwarded as provider blocks for
  vision-capable Anthropic models; OpenAI-compatible endpoints receive text attachments and
  images only when the model is vision-capable (the clone sends image parts; support
  depends on the server).
- **MCP** — stdio, Streamable HTTP and SSE transports are implemented; OAuth flows for
  remote MCP servers and MCP sampling/elicitation are not.
- **Computer use** — works on Linux X11/XWayland (verified end-to-end under Xvfb: MCP
  tools, mock tool loop, image persistence, chat rendering, real click/type into the
  Flutter app, allowlist window masking, Unicode typing) and is implemented for Windows
  Win32 via ctypes (not runnable in this Linux environment). Compared with Claude
  Desktop's native helper it lacks compositor-level filtering (window rectangles are
  masked instead), true background app control (app_* foregrounds the window), full
  accessibility trees, and Linux app menus; display switching is best-effort.
- **Unsigned builds** — packaged Linux/Windows artifacts and the Inno Setup installer are
  unsigned unless you configure signing; users may see SmartScreen or package signature
  warnings.
- **Not affiliated with Anthropic.** No official binaries, fonts, or assets are bundled or
  required at runtime; `reference/` contains the downloaded package only as analysis input.
