#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TARGET_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/applications"
mkdir -p "$TARGET_DIR"

for f in "$SCRIPT_DIR"/desktop/concourse-*.desktop; do
  base="$(basename "$f")"
  sed "s|@ROOT@|$SCRIPT_DIR/..|g" "$f" > "$TARGET_DIR/$base"
  echo "installed $TARGET_DIR/$base"
done

update-desktop-database "$TARGET_DIR" 2>/dev/null || true
echo "Done. Concourse standalone apps are now available in any DE launcher."
