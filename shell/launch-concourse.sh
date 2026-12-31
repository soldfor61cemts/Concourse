#!/usr/bin/env bash
# Smart launcher for Concourse Desktop Environment.
# Priority:
#   default   -> Niri (recommended long-term Smithay-based scrolling backend)
#   --sway    -> Sway (lightweight pixman fallback for low-RAM VMs)
#   --custom  -> concourse-compositor (our in-house Rust/Smithay R&D prototype)
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export CONCOURSE_SHELL="$SCRIPT_DIR"

MODE="${1:-auto}"

if [[ "$MODE" == "--custom" ]]; then
    BIN="$SCRIPT_DIR/../compositor/target/debug/concourse-compositor"
    if [[ ! -x "$BIN" ]]; then
        echo "Building concourse-compositor..."
        (cd "$SCRIPT_DIR/../compositor" && cargo build --features smithay-backend)
    fi
    exec "$BIN" --nested
fi

if [[ "$MODE" == "--sway" ]] || ! command -v niri >/dev/null 2>&1; then
    if command -v sway >/dev/null 2>&1; then
        echo "Launching Concourse on Sway fallback..."
        exec sway -c "$SCRIPT_DIR/sway-nested.conf"
    fi
    echo "Neither niri nor sway is installed. Install niri with: sudo dnf install niri xwayland-satellite" >&2
    exit 1
fi

echo "Launching Concourse on Niri..."
exec niri -c "$SCRIPT_DIR/niri/config.kdl"
