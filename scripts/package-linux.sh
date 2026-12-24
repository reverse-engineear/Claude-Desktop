#!/usr/bin/env bash
# Package the Linux desktop build into a self-contained tar.gz (and optionally .deb).
#
# Usage:
#   scripts/package-linux.sh [--skip-build] [--arch <arch>] [--deb]
#
# Options:
#   --skip-build   Reuse existing release binaries instead of rebuilding
#   --arch <arch>  Target architecture (arm64, x64; aliases aarch64/x86_64 accepted)
#   --deb          Also build a .deb package when dpkg-deb is available
#   -h, --help     Show this help
#
# Output: dist/claude-desktop-clone-linux-<arch>.tar.gz
#         dist/claude-desktop-clone_<version>_<deb-arch>.deb (with --deb)
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DIST="$ROOT/dist"
SKIP_BUILD=0
BUILD_DEB=0
ARCH=""
ARCH_EXPLICIT=0

usage() {
  sed -n '2,14p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
}

die() {
  echo "error: $*" >&2
  exit 1
}

while [ "$#" -gt 0 ]; do
  case "$1" in
    --skip-build) SKIP_BUILD=1 ;;
    --deb) BUILD_DEB=1 ;;
    --arch)
      [ "$#" -ge 2 ] || die "--arch requires a value"
      ARCH="$2"
      ARCH_EXPLICIT=1
      shift
      ;;
    --arch=*)
      ARCH="${1#*=}"
      ARCH_EXPLICIT=1
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "error: unknown option: $1" >&2
      usage >&2
      exit 2
      ;;
  esac
  shift
done

normalize_arch() {
  case "$1" in
    aarch64|arm64|arm64-v8a) echo "arm64" ;;
    x86_64|amd64|x64) echo "x64" ;;
    *) echo "$1" ;;
  esac
}

deb_arch_for() {
  case "$1" in
    arm64) echo "arm64" ;;
    x64) echo "amd64" ;;
    *) echo "$1" ;;
  esac
}

if [ -n "$ARCH" ]; then
  ARCH="$(normalize_arch "$ARCH")"
elif [ "$SKIP_BUILD" -eq 1 ]; then
  # Prefer the architecture of an existing release bundle when one is present.
  for bundle in "$ROOT"/frontend/build/linux/*/release/bundle; do
    [ -d "$bundle" ] || continue
    candidate="$(basename "$(dirname "$(dirname "$bundle")")")"
    if [ -z "$ARCH" ]; then
      ARCH="$candidate"
    elif [ "$ARCH" != "$candidate" ]; then
      ARCH=""
      break
    fi
  done
  [ -n "$ARCH" ] || ARCH="$(normalize_arch "$(uname -m)")"
else
  ARCH="$(normalize_arch "$(uname -m)")"
fi

if [ "$SKIP_BUILD" -eq 0 ]; then
  export PATH="${CARGO_HOME:-$HOME/.cargo}/bin:$HOME/.cargo/bin:$PATH"
  if ! command -v cargo >/dev/null 2>&1; then
    die "cargo not found. Install Rust or put cargo on PATH."
  fi

  echo "==> Building backend (release)..."
  (cd "$ROOT/backend" && cargo build --release)

  FLUTTER="${FLUTTER_BIN:-flutter}"
  if ! command -v "$FLUTTER" >/dev/null 2>&1 && [ ! -x "$FLUTTER" ]; then
    die "flutter not found. Put Flutter on PATH or set FLUTTER_BIN=/path/to/flutter."
  fi
  echo "==> Building Flutter Linux app (release)..."
  (cd "$ROOT/frontend" && "$FLUTTER" build linux --release)
fi

BACKEND_BIN="$ROOT/backend/target/release/claude-desktop-clone"
[ -x "$BACKEND_BIN" ] || die "backend release binary not found at $BACKEND_BIN (build it or rerun without --skip-build)"

BUNDLE="$ROOT/frontend/build/linux/$ARCH/release/bundle"
if [ ! -d "$BUNDLE" ]; then
  FOUND=""
  for candidate in "$ROOT"/frontend/build/linux/*/release/bundle; do
    [ -d "$candidate" ] || continue
    [ -x "$candidate/claude_desktop_clone" ] || continue
    if [ -n "$FOUND" ]; then
      FOUND=""
      break
    fi
    FOUND="$candidate"
  done
  if [ -n "$FOUND" ]; then
    if [ "$ARCH_EXPLICIT" -eq 1 ]; then
      die "no Flutter Linux bundle for arch '$ARCH' (found $FOUND)"
    fi
    ARCH="$(basename "$(dirname "$(dirname "$FOUND")")")"
    BUNDLE="$FOUND"
  fi
fi
[ -d "$BUNDLE" ] || die "Flutter Linux release bundle not found for arch '$ARCH' under frontend/build/linux/"
[ -x "$BUNDLE/claude_desktop_clone" ] || die "Flutter app executable missing in $BUNDLE"

VERSION="$(sed -n 's/^version:[[:space:]]*\([0-9][0-9A-Za-z._-]*\).*/\1/p' "$ROOT/frontend/pubspec.yaml" | head -n 1)"
VERSION="${VERSION:-1.0.0}"

NAME="claude-desktop-clone-linux-$ARCH"
STAGE="$DIST/$NAME"
TARBALL="$DIST/$NAME.tar.gz"

echo "==> Assembling $STAGE ..."
mkdir -p "$DIST"
rm -rf "$STAGE" "$TARBALL"
mkdir -p "$STAGE/bin" "$STAGE/frontend" "$STAGE/share/applications"

install -m 0755 "$BACKEND_BIN" "$STAGE/bin/claude-desktop-clone-backend"
install -m 0755 "$BACKEND_BIN" "$STAGE/bin/claude-desktop-clone"
cp -a "$BUNDLE"/. "$STAGE/frontend/"

[ -f "$ROOT/README.md" ] && cp "$ROOT/README.md" "$STAGE/README.md"
if [ -f "$ROOT/LICENSE" ]; then
  cp "$ROOT/LICENSE" "$STAGE/LICENSE"
fi

cat > "$STAGE/start.sh" <<'LAUNCHER'
#!/usr/bin/env bash
# Start the bundled Rust backend and Flutter desktop app.
set -euo pipefail

APP_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DATA_DIR="${CLAUDE_CLONE_DATA_DIR:-${XDG_DATA_HOME:-$HOME/.local/share}/claude-desktop-clone}"
mkdir -p "$DATA_DIR"
export CLAUDE_CLONE_DATA_DIR="$DATA_DIR"

BACKEND_BIN="$APP_DIR/bin/claude-desktop-clone-backend"
APP_BIN="$APP_DIR/frontend/claude_desktop_clone"
if [ ! -x "$BACKEND_BIN" ]; then
  echo "Backend executable not found: $BACKEND_BIN" >&2
  exit 1
fi
if [ ! -x "$APP_BIN" ]; then
  echo "App executable not found: $APP_BIN" >&2
  exit 1
fi

BACKEND_LOG="$DATA_DIR/backend.log"
"$BACKEND_BIN" --no-static >>"$BACKEND_LOG" 2>&1 &
BACKEND_PID=$!

cleanup() {
  if kill -0 "$BACKEND_PID" 2>/dev/null; then
    kill "$BACKEND_PID" 2>/dev/null || true
    wait "$BACKEND_PID" 2>/dev/null || true
  fi
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

if command -v curl >/dev/null 2>&1; then
  for _ in $(seq 1 40); do
    if ! kill -0 "$BACKEND_PID" 2>/dev/null; then
      echo "Backend exited early; see $BACKEND_LOG" >&2
      tail -n 20 "$BACKEND_LOG" >&2 || true
      exit 1
    fi
    if curl -fsS "http://127.0.0.1:${CLAUDE_CLONE_PORT:-8787}/api/health" >/dev/null 2>&1; then
      break
    fi
    sleep 0.25
  done
fi

"$APP_BIN" "$@"
LAUNCHER
chmod 0755 "$STAGE/start.sh"

cat > "$STAGE/share/applications/claude-desktop-clone.desktop" <<'DESKTOP'
[Desktop Entry]
Type=Application
Name=Claude Desktop Clone
Comment=Local AI desktop client
Exec=claude-desktop-clone
Terminal=false
Categories=Development;Utility;
StartupWMClass=claude_desktop_clone
DESKTOP
# Also place a copy at the package root for convenience when unpacking a tarball.
cp "$STAGE/share/applications/claude-desktop-clone.desktop" "$STAGE/claude-desktop-clone.desktop"

echo "==> Creating $TARBALL ..."
tar -C "$DIST" -czf "$TARBALL" "$NAME"

if [ "$BUILD_DEB" -eq 1 ]; then
  if ! command -v dpkg-deb >/dev/null 2>&1; then
    echo "warning: dpkg-deb not found; skipping .deb build" >&2
  else
    DEB_ARCH="$(deb_arch_for "$ARCH")"
    DEB_ROOT="$DIST/deb-root-$ARCH"
    DEB_FILE="$DIST/claude-desktop-clone_${VERSION}_${DEB_ARCH}.deb"
    echo "==> Building $DEB_FILE ..."
    rm -rf "$DEB_ROOT" "$DEB_FILE"
    mkdir -p "$DEB_ROOT/DEBIAN" "$DEB_ROOT/opt" "$DEB_ROOT/usr/bin" "$DEB_ROOT/usr/share/applications"
    cp -a "$STAGE" "$DEB_ROOT/opt/claude-desktop-clone"

    cat > "$DEB_ROOT/usr/bin/claude-desktop-clone" <<'WRAPPER'
#!/bin/sh
exec /opt/claude-desktop-clone/start.sh "$@"
WRAPPER
    chmod 0755 "$DEB_ROOT/usr/bin/claude-desktop-clone"

    cat > "$DEB_ROOT/usr/share/applications/claude-desktop-clone.desktop" <<'DESKTOP'
[Desktop Entry]
Type=Application
Name=Claude Desktop Clone
Comment=Local AI desktop client
Exec=/opt/claude-desktop-clone/start.sh
Terminal=false
Categories=Development;Utility;
StartupWMClass=claude_desktop_clone
DESKTOP

    INSTALLED_SIZE="$(du -sk "$DEB_ROOT/opt/claude-desktop-clone" | cut -f1)"
    cat > "$DEB_ROOT/DEBIAN/control" <<CONTROL
Package: claude-desktop-clone
Version: $VERSION
Section: devel
Priority: optional
Architecture: $DEB_ARCH
Installed-Size: $INSTALLED_SIZE
Maintainer: Claude Desktop Clone contributors <noreply@localhost>
Depends: libgtk-3-0, libx11-6, libxtst6
Recommends: python3
Description: Cross-platform Claude Desktop clone (Flutter + Rust)
 Local AI desktop client with a bundled Rust backend, MCP connectors,
 skills, projects, artifacts and computer-use tools.
CONTROL
    chmod 0644 "$DEB_ROOT/DEBIAN/control"

    if dpkg-deb --build --root-owner-group "$DEB_ROOT" "$DEB_FILE" >/dev/null 2>&1; then
      echo "    $DEB_FILE"
    elif dpkg-deb --build "$DEB_ROOT" "$DEB_FILE" >/dev/null 2>&1; then
      echo "    $DEB_FILE"
    else
      echo "warning: dpkg-deb failed; .deb was not created (tar.gz is available)" >&2
    fi
    rm -rf "$DEB_ROOT"
  fi
fi

echo
echo "Packaged:"
echo "  $TARBALL"
if [ "$BUILD_DEB" -eq 1 ] && [ -f "$DIST/claude-desktop-clone_${VERSION}_$(deb_arch_for "$ARCH").deb" ]; then
  echo "  $DIST/claude-desktop-clone_${VERSION}_$(deb_arch_for "$ARCH").deb"
fi
echo "Run from the extracted directory: ./claude-desktop-clone-linux-$ARCH/start.sh"
