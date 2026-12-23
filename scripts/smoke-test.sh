#!/usr/bin/env bash
# End-to-end smoke test: starts a mock Anthropic/OpenAI provider and the backend
# on temporary ports/data, exercises every major API (including streaming chat
# with tool loops and MCP), then restarts the backend to verify persistence.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BACKEND="$ROOT/backend"
BIN="${CLAUDE_CLONE_BIN:-$BACKEND/target/release/claude-desktop-clone}"
if [ ! -x "$BIN" ]; then
  BIN="$BACKEND/target/debug/claude-desktop-clone"
fi
if [ ! -x "$BIN" ]; then
  echo "Backend binary not found; building debug binary..."
  (cd "$BACKEND" && CARGO_HOME="${CARGO_HOME:-$HOME/.cargo}" PATH="$HOME/.cargo/bin:$PATH" cargo build)
  BIN="$BACKEND/target/debug/claude-desktop-clone"
fi

free_port() {
  python3 - <<'PY'
import socket
s = socket.socket()
s.bind(("127.0.0.1", 0))
print(s.getsockname()[1])
s.close()
PY
}

MOCK_PORT="${MOCK_PORT:-$(free_port)}"
API_PORT="${API_PORT:-$(free_port)}"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/claude-clone-smoke.XXXXXX")"
DATA_DIR="$TMP/data"
WORKSPACE="$TMP/workspace"
mkdir -p "$DATA_DIR" "$WORKSPACE" "$WORKSPACE/src"
printf 'hello workspace\n' > "$WORKSPACE/notes.txt"
printf 'fn main() {}\n' > "$WORKSPACE/src/main.rs"

MOCK_PID=""
API_PID=""

kill_descendants() {
  local pid="$1"
  [ -z "$pid" ] && return 0
  local child
  for child in $(pgrep -P "$pid" 2>/dev/null || true); do
    kill_descendants "$child"
    kill "$child" 2>/dev/null || true
  done
}

cleanup() {
  [ -n "$API_PID" ] && kill_descendants "$API_PID" || true
  [ -n "$API_PID" ] && kill "$API_PID" 2>/dev/null || true
  [ -n "$MOCK_PID" ] && kill "$MOCK_PID" 2>/dev/null || true
  wait 2>/dev/null || true
  if [ "${KEEP_TMP:-0}" = "1" ]; then
    echo "Kept temp dir: $TMP"
  else
    rm -rf "$TMP"
  fi
}
trap cleanup EXIT

echo "Mock provider on 127.0.0.1:$MOCK_PORT"
python3 "$ROOT/scripts/mock_provider.py" "$MOCK_PORT" > "$TMP/mock.log" 2>&1 &
MOCK_PID=$!

start_backend() {
  CLAUDE_CLONE_DATA_DIR="$DATA_DIR" CLAUDE_CLONE_PORT="$API_PORT" "$BIN" --no-static > "$TMP/backend.log" 2>&1 &
  API_PID=$!
  for _ in $(seq 1 80); do
    if curl -fsS "http://127.0.0.1:$API_PORT/api/health" >/dev/null 2>&1; then
      return 0
    fi
    if ! kill -0 "$API_PID" 2>/dev/null; then
      echo "Backend exited early:"
      cat "$TMP/backend.log"
      return 1
    fi
    sleep 0.25
  done
  echo "Backend did not become healthy"
  cat "$TMP/backend.log"
  return 1
}

stop_backend() {
  if [ -n "$API_PID" ]; then
    kill_descendants "$API_PID"
    kill "$API_PID" 2>/dev/null || true
    wait "$API_PID" 2>/dev/null || true
    API_PID=""
  fi
}

echo "Data dir: $DATA_DIR"
echo "Backend on 127.0.0.1:$API_PORT ($(basename "$BIN"))"
start_backend

set +e
python3 "$ROOT/scripts/smoke_test.py" "http://127.0.0.1:$API_PORT" "http://127.0.0.1:$MOCK_PORT" "$WORKSPACE" "$DATA_DIR"
RC=$?
set -e
if [ "$RC" -ne 0 ]; then
  echo "--- backend log ---"
  tail -40 "$TMP/backend.log"
  echo "--- mock log ---"
  tail -20 "$TMP/mock.log"
  exit "$RC"
fi

echo "== restarting backend to verify persistence =="
stop_backend
start_backend
python3 "$ROOT/scripts/smoke_test.py" "http://127.0.0.1:$API_PORT" "http://127.0.0.1:$MOCK_PORT" "$WORKSPACE" "$DATA_DIR" --after-restart
echo "Smoke test complete."
