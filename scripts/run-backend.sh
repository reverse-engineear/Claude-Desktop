#!/usr/bin/env bash
# Start the backend on http://127.0.0.1:8787 (defaults) for the desktop app.
# Extra arguments are passed through, e.g.:
#   scripts/run-backend.sh --data-dir /tmp/claude-data --port 8787
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BIN="$ROOT/backend/target/release/claude-desktop-clone"
if [ ! -x "$BIN" ]; then
  BIN="$ROOT/backend/target/debug/claude-desktop-clone"
fi
if [ ! -x "$BIN" ]; then
  "$ROOT/scripts/build-backend.sh"
  BIN="$ROOT/backend/target/debug/claude-desktop-clone"
fi

exec "$BIN" "$@"
