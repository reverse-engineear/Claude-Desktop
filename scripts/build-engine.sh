#!/usr/bin/env bash
# Build the Rust engine.
#   scripts/build-engine.sh            # debug build
#   scripts/build-engine.sh --release  # optimized build
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export PATH="$HOME/.cargo/bin:$PATH"
cd "$ROOT/frontend/engine"
cargo build "$@"
