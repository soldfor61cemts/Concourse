#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

if ! command -v quickshell >/dev/null 2>&1; then
  echo "quickshell is not installed yet."
  echo "Install on Fedora 45 with: sudo dnf install quickshell sway"
  exit 1
fi

if ! command -v sway >/dev/null 2>&1; then
  echo "sway is not installed — launching Metro shell directly on current Wayland session instead..."
  exec quickshell -p "$SCRIPT_DIR"
fi

echo "Launching Metro DE inside a nested Sway window (safe inside KDE)..."
exec sway -c "$SCRIPT_DIR/sway-nested.conf"
