#!/usr/bin/env bash
# Build the Rust backend.
#   scripts/build-backend.sh            # debug build
#   scripts/build-backend.sh --release  # optimized build
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export PATH="$HOME/.cargo/bin:$PATH"
cd "$ROOT/backend"
cargo build "$@"
