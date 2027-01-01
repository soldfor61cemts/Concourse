#!/usr/bin/env bash
set -euo pipefail

# Full-screen screenshot -> ~/Pictures/Screenshots + clipboard (wl-copy) + Concourse notification.
OUT_DIR="${HOME}/Pictures/Screenshots"
mkdir -p "$OUT_DIR"
FILE="$OUT_DIR/concourse-$(date +%Y-%m-%d_%H-%M-%S).png"
SHELL_DIR="${CONCOURSE_SHELL:-$HOME/data/Other/Modeling/METRO/concourse-kwin/shell}"

if command -v spectacle >/dev/null 2>&1; then
  spectacle -b -f -n -o "$FILE" >/dev/null 2>&1 || true
elif command -v grim >/dev/null 2>&1; then
  grim "$FILE" >/dev/null 2>&1 || true
fi

if [ -f "$FILE" ]; then
  command -v wl-copy >/dev/null 2>&1 && wl-copy --type image/png < "$FILE" || true
  command -v pw-play >/dev/null 2>&1 && [ -f "$SHELL_DIR/sounds/screenshot.wav" ] && (pw-play "$SHELL_DIR/sounds/screenshot.wav" >/dev/null 2>&1 &)
  command -v quickshell >/dev/null 2>&1 && quickshell -p "$SHELL_DIR" ipc call metro pushNotification "screenshot saved" "$(basename "$FILE") (copied)" >/dev/null 2>&1 || true
fi
