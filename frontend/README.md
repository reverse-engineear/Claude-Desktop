# Claude Desktop Clone — Flutter frontend

Flutter desktop client for the Rust backend in `../backend`. The Linux desktop build is the
primary target.

```bash
# from the repository root
scripts/build-frontend.sh
./frontend/build/linux/$(uname -m)/release/bundle/claude_desktop_clone
```

Or manually:

```bash
flutter pub get
flutter analyze
flutter test
flutter build linux --release
```

The app connects to `http://127.0.0.1:8787` by default. Override at build time:

```bash
flutter build linux --release --dart-define=API_BASE_URL=http://127.0.0.1:8787
```

See the repository root `README.md` and `docs/` for features, architecture and API details.
