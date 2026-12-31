#!/usr/bin/env bash
# Full-screen screenshot for Concourse (Niri): saves PNG + copies to Wayland clipboard.
set -euo pipefail

DIR="$HOME/Pictures/Screenshots"
mkdir -p "$DIR"
FILE="$DIR/concourse-$(date +%Y%m%d-%H%M%S).png"

if command -v grim >/dev/null 2>&1; then
    grim "$FILE"
elif command -v niri >/dev/null 2>&1; then
    niri msg action screenshot-screen --show-pointer false --path "$FILE"
else
    echo "Neither grim nor niri screenshot available" >&2
    exit 1
fi

if command -v wl-copy >/dev/null 2>&1 && [[ -f "$FILE" ]]; then
    wl-copy --type image/png < "$FILE"
fi

# Soft Concourse confirmation sound (non-blocking)
SOUND="$HOME/data/Other/Modeling/METRO/shared/sounds/snap.wav"
if [[ -f "$SOUND" ]] && command -v pw-play >/dev/null 2>&1; then
    pw-play "$SOUND" >/dev/null 2>&1 &
fi

# Notify Concourse shell if running
if command -v quickshell >/dev/null 2>&1; then
    quickshell -p "$HOME/data/Other/Modeling/METRO/concourse-niri/shell" ipc call metro pushNotification "screenshot" "copied to clipboard" >/dev/null 2>&1 || true
fi
