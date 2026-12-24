# Claude Desktop Clone — Flutter app (Windows, Linux, Android)

Standard Flutter project for the Rust backend in `../backend`. Its desktop targets are
**Linux** and **Windows**; the standard `android/`, `ios/`, `macos/` and `web/` runners are
also included.

## Open in Android Studio

1. Start the Rust backend first (see the repository root `README.md`):
   - Linux: `../scripts/run-backend.sh`
   - Windows: `..\scripts\run-backend.ps1`
2. Android Studio → **File → Open** → choose this `frontend` folder (requires the Flutter
   and Dart plugins).
3. Wait for `flutter pub get`/indexing, pick **Linux (desktop)** or **Windows (desktop)** in
   the device selector and press **Run**.

Prerequisites: Flutter SDK >= 3.47 / Dart >= 3.13 (required by the resolved `material_ui`
1.14 dependency; declared in `pubspec.yaml`; developed on Flutter 3.52 / Dart 3.15).
3.52/Dart 3.15), `flutter` on `PATH` (or set `FLUTTER_BIN`); on Linux `clang cmake
ninja-build pkg-config libgtk-3-dev`; on Windows Visual Studio 2022 with **Desktop
development with C++**. Packaging the desktop app is covered in
[`../docs/packaging.md`](../docs/packaging.md).

## Command line

```bash
flutter pub get
flutter analyze
flutter test

flutter run -d linux       # or -d windows
flutter build linux --release
flutter build windows --release
```

Or from the repository root:

```bash
scripts/build-frontend.sh            # Linux
.\scripts\build-frontend.ps1         # Windows (PowerShell)
```

- **Computer use:** the bundled Computer Use MCP server is enabled through Settings →
  Computer use and only available in Full access chats (Linux X11/XWayland and Windows).

The app connects to `http://127.0.0.1:8787` by default. Override at build/run time:

```bash
flutter build windows --release --dart-define=API_BASE_URL=http://127.0.0.1:8787
```

## Platform folders

| Folder | Purpose |
| --- | --- |
| `windows/` | Win32/CMake runner for Windows desktop (Visual Studio toolchain) |
| `linux/` | GTK 3/CMake runner for Linux desktop |
| `android/` | Gradle runner (included; mobile not a current target) |
| `ios/`, `macos/`, `web/` | Standard Flutter runners (not current targets) |

See the repository root `README.md` and `docs/` for features, architecture and API details.
