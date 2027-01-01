#!/usr/bin/env bash
set -euo pipefail

# Install Concourse Metro userChrome.css into Firefox profiles.
# Usage:
#   bash concourse-niri/bin/apply-app-themes.sh          # Concourse profile only (safe while default Firefox is running)
#   bash concourse-niri/bin/apply-app-themes.sh --all    # Also apply to default ~/.config/mozilla/firefox/* profiles (close Firefox first!)

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CSS_SRC="$SCRIPT_DIR/../themes/firefox/userChrome.css"

apply_profile() {
  local prof="$1"
  [ -d "$prof" ] || return 0
  mkdir -p "$prof/chrome"
  cp "$CSS_SRC" "$prof/chrome/userChrome.css"
  local user_js="$prof/user.js"
  local pref_line='user_pref("toolkit.legacyUserProfileCustomizations.stylesheets", true);'
  local csd_line='user_pref("browser.tabs.inTitlebar", 1);'
  touch "$user_js"
  grep -qxF "$pref_line" "$user_js" || echo "$pref_line" >> "$user_js"
  grep -qxF "$csd_line" "$user_js" || echo "$csd_line" >> "$user_js"
  echo "Applied Concourse Metro theme -> $prof"
}

apply_profile "$HOME/.config/concourse/firefox-profile"

if [ "${1:-}" = "--all" ]; then
  if pgrep -x firefox >/dev/null 2>&1; then
    echo "NOTE: Firefox is running; user.js will take effect on next restart."
  fi
  for base in "$HOME/.config/mozilla/firefox" "$HOME/.mozilla/firefox"; do
    [ -d "$base" ] || continue
    for p in "$base"/*.default* "$base"/*.default-release*; do
      apply_profile "$p"
    done
  done
fi
