#!/usr/bin/env bash
# Build the Flutter desktop app.
#   scripts/build-frontend.sh            # Linux desktop (default)
#   scripts/build-frontend.sh linux      # Linux desktop
#   scripts/build-frontend.sh windows    # Windows desktop (must run on Windows)
#
# Requirements:
#   Linux:   Flutter SDK on PATH (or FLUTTER_BIN=/path/to/flutter) plus
#            clang, cmake, ninja-build, pkg-config, libgtk-3-dev.
#   Windows: Flutter SDK on PATH plus Visual Studio 2022 with the
#            "Desktop development with C++" workload (run this from Git Bash/WSL).
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
FLUTTER="${FLUTTER_BIN:-flutter}"
TARGET="${1:-linux}"
if [ "$TARGET" != "linux" ] && [ "$TARGET" != "windows" ]; then
  echo "Usage: scripts/build-frontend.sh [linux|windows]" >&2
  exit 2
fi
if ! command -v "$FLUTTER" >/dev/null 2>&1 && ! [ -x "$FLUTTER" ]; then
  echo "flutter not found. Put it on PATH or set FLUTTER_BIN=/path/to/flutter" >&2
  exit 1
fi

cd "$ROOT/frontend"
"$FLUTTER" pub get
"$FLUTTER" analyze
"$FLUTTER" test
"$FLUTTER" build "$TARGET" --release

if [ "$TARGET" = "windows" ]; then
  OUT="$ROOT/frontend/build/windows/x64/runner/Release"
  echo
  echo "Built Windows app: $OUT\\claude_desktop_clone.exe"
else
  BUNDLE="$(find build/linux -maxdepth 3 -type d -name bundle | head -1)"
  echo
  echo "Built Linux app: $ROOT/frontend/$BUNDLE/claude_desktop_clone"
fi
echo "Start the Rust backend first; the app connects to http://127.0.0.1:8787 by default."
