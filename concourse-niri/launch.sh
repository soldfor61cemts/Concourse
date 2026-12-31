#!/usr/bin/env bash
# Launch the clean Niri-only Concourse Desktop Environment.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export CONCOURSE_SHELL="$ROOT/shell"

if ! command -v niri >/dev/null 2>&1; then
    echo "Niri is not installed. Run: sudo dnf install -y niri xwayland-satellite" >&2
    exit 1
fi

exec niri -c "$ROOT/shell/niri/config.kdl"
