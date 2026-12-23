#!/usr/bin/env bash
# Build the Flutter Linux desktop app.
# Output: frontend/build/linux/<arch>/release/bundle/claude_desktop_clone
#
# Requirements: Flutter SDK on PATH (or FLUTTER_BIN=/path/to/flutter) and the
# Linux desktop toolchain (clang, cmake, ninja-build, pkg-config, libgtk-3-dev).
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
FLUTTER="${FLUTTER_BIN:-flutter}"
if ! command -v "$FLUTTER" >/dev/null 2>&1 && ! [ -x "$FLUTTER" ]; then
  echo "flutter not found. Put it on PATH or set FLUTTER_BIN=/path/to/flutter" >&2
  exit 1
fi

cd "$ROOT/frontend"
"$FLUTTER" pub get
"$FLUTTER" analyze
"$FLUTTER" test
"$FLUTTER" build linux --release

BUNDLE="$(find build/linux -maxdepth 3 -type d -name bundle | head -1)"
echo
echo "Built Linux app: $ROOT/frontend/$BUNDLE/claude_desktop_clone"
echo "Start the backend, then run that binary (it connects to http://127.0.0.1:8787 by default)."
