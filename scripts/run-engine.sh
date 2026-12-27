#!/usr/bin/env bash
# Start the engine on http://127.0.0.1:8787 (defaults) for the desktop app.
# Extra arguments are passed through, e.g.:
#   scripts/run-engine.sh --data-dir /tmp/claude-data --port 8787
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BIN="$ROOT/frontend/engine/target/release/claude-desktop-clone"
if [ ! -x "$BIN" ]; then
  BIN="$ROOT/frontend/engine/target/debug/claude-desktop-clone"
fi
if [ ! -x "$BIN" ]; then
  "$ROOT/scripts/build-engine.sh"
  BIN="$ROOT/frontend/engine/target/debug/claude-desktop-clone"
fi

exec "$BIN" "$@"
