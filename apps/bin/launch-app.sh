#!/usr/bin/env bash
set -euo pipefail

# Standalone cross-DE launcher for Concourse PyQt6 apps (zero Quickshell dependency).
# Usage: launch-app.sh <tunnel|index|manifest|lens|pulse|control|chronos> [optional-path]

APP="${1:-}"
shift || true

if [ -z "$APP" ]; then
  echo "usage: $0 <tunnel|index|manifest|lens|pulse|control|chronos> [path]"
  exit 1
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"
APP_PY="$ROOT_DIR/apps/$APP/app.py"

if [ ! -f "$APP_PY" ]; then
  echo "unknown concourse app: $APP ($APP_PY not found)"
  exit 1
fi

exec python3 "$APP_PY" "$@"
