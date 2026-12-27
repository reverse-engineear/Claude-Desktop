# Packaging & releases

Packaged builds bundle the Rust engine and the Flutter desktop UI together so users do
not need Rust, Flutter, or a separate engine process. Both packaging scripts accept a
skip-build flag for repackaging existing release artifacts (`frontend/build/...` and
`frontend/engine/target/release/...`).

> **Verification status:** Linux packaging and the Linux CI job were validated on this
> Linux host (including a `--skip-build` tar.gz and `.deb` dry run). Windows packaging
> scripts (`package-windows.ps1`, `package-windows.iss`) and the Windows CI job are
> written for Windows but could not be executed on this Linux host.

## Prerequisites

Common:

- Rust toolchain (`cargo`) on `PATH` (or `~/.cargo/bin`)
- Flutter SDK on `PATH` (or set `FLUTTER_BIN=/path/to/flutter`)
- Python 3 at runtime (optional, recommended): the engine's bundled demo MCP server
  uses `python3` on Linux and `python` on Windows, and Computer Use needs Python 3 with
  X11 libraries on Linux.

Linux desktop build (Ubuntu/Debian package names):

```bash
sudo apt-get install -y clang cmake ninja-build pkg-config libgtk-3-dev liblzma-dev \
  python3 libx11-6 libxtst6
```

The Computer Use MCP server on Linux needs `libX11`/`libXtst` (runtime packages
`libx11-6`, `libxtst6`) and `xclip` or `xsel` for clipboard tools. To build a `.deb`
you also need `dpkg-deb` (`dpkg` package).

Windows desktop build:

- Windows 10/11
- Visual Studio 2022 with the **Desktop development with C++** workload (CMake and
  Windows SDK included)
- Flutter SDK stable (desktop support enabled; `flutter doctor` should show Windows
  toolchain ready)

## Linux packaging

`scripts/package-linux.sh` builds both release binaries, stages them, and writes a
tarball to `dist/`.

```bash
# Full build + tar.gz (architecture detected from the host)
scripts/package-linux.sh

# Repackage existing release artifacts without rebuilding
scripts/package-linux.sh --skip-build

# Explicit architecture (arm64 or x64)
scripts/package-linux.sh --skip-build --arch arm64

# Also build a .deb (skipped with a warning if dpkg-deb is missing)
scripts/package-linux.sh --skip-build --deb
```

Outputs:

- `dist/claude-desktop-clone-linux-<arch>.tar.gz`
- `dist/claude-desktop-clone_<version>_<deb-arch>.deb` (with `--deb`)

The staged folder `dist/claude-desktop-clone-linux-<arch>/` layout:

```
claude-desktop-clone-linux-<arch>/
├── bin/
│   ├── claude-desktop-clone           # Rust engine binary
│   └── claude-desktop-clone-engine   # same engine binary (explicit name)
├── frontend/                          # Flutter Linux bundle (data/, lib/, claude_desktop_clone)
├── share/applications/claude-desktop-clone.desktop
├── claude-desktop-clone.desktop
├── start.sh                           # engine + app launcher
└── README.md                          # (LICENSE included if present)
```

Run from an extracted tarball:

```bash
tar -xzf claude-desktop-clone-linux-arm64.tar.gz
./claude-desktop-clone-linux-arm64/start.sh
```

`start.sh` sets `CLAUDE_CLONE_DATA_DIR` to
`${CLAUDE_CLONE_DATA_DIR:-${XDG_DATA_HOME:-$HOME/.local/share}/claude-desktop-clone}`,
starts the engine with `--no-static` in the background (log:
`<data_dir>/engine.log`), waits for `/api/health` when `curl` is available, launches
the Flutter app, and stops the engine when the app exits. Extra arguments are passed to
the Flutter app.

The `.deb` installs the same tree under `/opt/claude-desktop-clone`, adds a
`/usr/bin/claude-desktop-clone` wrapper around `start.sh`, and installs a desktop entry
in `/usr/share/applications`. Its control file declares
`Depends: libgtk-3-0, libx11-6, libxtst6` and `Recommends: python3`.

## Windows packaging

Run from PowerShell at the repository root:

```powershell
# Full build + portable zip
.\scripts\package-windows.ps1

# Repackage existing release artifacts
.\scripts\package-windows.ps1 -SkipBuild

# Explicit architecture folder (default x64)
.\scripts\package-windows.ps1 -Arch x64
```

Outputs:

- `dist\claude-desktop-clone-windows-<arch>\` staging folder:
  - `bin\claude-desktop-clone-engine.exe`
  - `frontend\` — all Flutter Windows runner Release files (`claude_desktop_clone.exe`,
    DLLs, `data\`)
  - `start.ps1` and `start.cmd` launchers
  - `README.md` (`LICENSE` if present)
- `dist\claude-desktop-clone-windows-<arch>.zip` (via `Compress-Archive`)

Run from an extracted folder:

```powershell
.\claude-desktop-clone-windows-x64\start.cmd
# or
.\claude-desktop-clone-windows-x64\start.ps1
```

`start.ps1` exports `CLAUDE_CLONE_DATA_DIR` (default `%APPDATA%\claude-desktop-clone`),
starts `bin\claude-desktop-clone-engine.exe --no-static` hidden with logs in the data
dir (`engine.log`, `engine.err.log`), launches
`frontend\claude_desktop_clone.exe`, waits for it to exit, and terminates the engine.
`start.cmd` is a thin wrapper that runs `start.ps1` with
`-ExecutionPolicy Bypass`.

### Optional Inno Setup installer

After running `package-windows.ps1`, compile the included template with
[Inno Setup](https://jrsoftware.org/isinfo.php) 6:

```powershell
ISCC.exe scripts\package-windows.iss
```

This reads `dist\claude-desktop-clone-windows-x64\` and writes
`dist\claude-desktop-clone-windows-x64-setup.exe` with Start Menu and optional desktop
shortcuts pointing at `start.cmd`, plus a standard uninstaller. Update
`#define MyAppVersion` in the `.iss` file when cutting a release (the script defaults to
`1.0.0`, matching `frontend/pubspec.yaml`). The template assumes the `x64` staging
folder.

## CI

`.github/workflows/ci.yml` runs two jobs on pushes, pull requests and manual dispatch:

- **Linux (`ubuntu-latest`)** — installs Rust stable, Flutter stable and apt build/runtime
  dependencies (`clang cmake ninja-build pkg-config libgtk-3-dev liblzma-dev python3 xvfb
  libx11-6 libxtst6`); runs `cargo test --test core` in `frontend/engine`; builds the engine
  release; runs `flutter pub get`, `flutter analyze`, `flutter test`, and
  `flutter build linux --release` in `frontend`; runs `bash scripts/smoke-test.sh`; and
  runs `python3 scripts/test_computer_use.py` (which starts its own Xvfb display).
- **Windows (`windows-latest`, PowerShell default shell)** — installs Rust stable and
  Flutter stable; runs `cargo test --test core` in `frontend/engine`; runs `flutter pub get`,
  `flutter analyze`, `flutter test`, and `flutter build windows --release` in `frontend`.
  All steps use PowerShell-native commands; no Bash-specific steps are used.

Actions are pinned at major versions (`actions/checkout@v4`,
`dtolnay/rust-toolchain@stable`, `Swatinem/rust-cache@v2`,
`subosito/flutter-action@v2` channel `stable`).

## Releasing

1. Update `version` in `frontend/pubspec.yaml` and `MyAppVersion` in
   `scripts/package-windows.iss` if needed.
2. Run the CI workflow and confirm both jobs pass.
3. On Linux: `scripts/package-linux.sh --deb` and publish the `.tar.gz` / `.deb`.
4. On Windows: `scripts/package-windows.ps1`, then optionally compile the Inno Setup
   script and publish the `.zip` / setup `.exe`.
5. Sign the artifacts if distributing to end users.

## Known limitations

- **Unsigned builds** — packaged Linux and Windows artifacts (including the Inno Setup
  installer) are unsigned unless you configure code signing (Linux package signing/GPG
  or Windows Authenticode/SignTool). Users may see SmartScreen or package signature
  warnings.
- **Platform testing** — Linux artifacts are built and tested on Linux; the Windows
  packaging PowerShell/Inno scripts have not been run on a Windows machine in this
  environment.
- **Computer Use runtime deps** — Linux computer use expects X11/XWayland
  (`libx11-6`, `libxtst6`) and Python 3; clipboard tools need `xclip` or `xsel`.
- **Python MCP servers** — the seeded demo MCP server and Computer Use server need
  Python 3 (`python3` on Linux, `python` on Windows).
