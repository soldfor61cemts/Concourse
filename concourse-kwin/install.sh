#!/usr/bin/env bash
set -euo pipefail

# Zero-root installer for Concourse KWin 6 backend:
#   1. Installs Metro 58px Aurorae v2 (KDecoration3) QML window decoration
#   2. Installs Concourse KWin 6 JS event bridge script
#   3. Configures kwinrc (decoration, borders, sharp corners, 3 virtual desktops, no overview noise)
#   4. Configures kdeglobals (Breeze Dark, Open Sans, MenuBar disabled for native Wayland appmenu)

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# 1) Install Metro KWin decoration into user KWin decorations path
DEC_DEST="$HOME/.local/share/kwin/decorations/kwin4_decoration_qml_concourse"
rm -rf "$DEC_DEST"
mkdir -p "$(dirname "$DEC_DEST")"
cp -r "$SCRIPT_DIR/decoration/kwin4_decoration_qml_concourse" "$DEC_DEST"

# 2) Install Concourse KWin JS bridge script
SCR_DEST="$HOME/.local/share/kwin/scripts/concourse-bridge"
rm -rf "$SCR_DEST"
mkdir -p "$(dirname "$SCR_DEST")"
cp -r "$SCRIPT_DIR/kwin-script/concourse-bridge" "$SCR_DEST"

# 3) Configure kwinrc cleanly
if command -v kwriteconfig6 >/dev/null 2>&1; then
  # Real Metro KDecoration3 title bar via Aurorae QML plugin (kwin4_decoration_qml_*)
  kwriteconfig6 --file kwinrc --group org.kde.kdecoration2 --key library "org.kde.kwin.aurorae"
  kwriteconfig6 --file kwinrc --group org.kde.kdecoration2 --key theme "kwin4_decoration_qml_concourse"
  kwriteconfig6 --file kwinrc --group org.kde.kdecoration2 --key ButtonsOnLeft "N"
  kwriteconfig6 --file kwinrc --group org.kde.kdecoration2 --key ButtonsOnRight "IX"
  kwriteconfig6 --file kwinrc --group org.kde.kdecoration2 --key BorderSize "Tiny"
  kwriteconfig6 --file kwinrc --group org.kde.kdecoration2 --key BorderSizeAuto "false"
  # 3 virtual desktops (Planes 01/02/03)
  kwriteconfig6 --file kwinrc --group Desktops --key Number 3
  kwriteconfig6 --file kwinrc --group Desktops --key Rows 1
  # Keep Concourse native apps frameless from frame 0 (they already draw their own 58px AppHeader)
  kwriteconfig6 --file kwinrulesrc --group "General" --key "count" 1
  kwriteconfig6 --file kwinrulesrc --group "General" --key "rules" "concourse-frameless"
  kwriteconfig6 --file kwinrulesrc --group "concourse-frameless" --key "Description" "Concourse Native Apps (Frameless)"
  kwriteconfig6 --file kwinrulesrc --group "concourse-frameless" --key "wmclass" "^concourse-.*"
  kwriteconfig6 --file kwinrulesrc --group "concourse-frameless" --key "wmclassmatch" 3
  kwriteconfig6 --file kwinrulesrc --group "concourse-frameless" --key "noborder" "true"
  kwriteconfig6 --file kwinrulesrc --group "concourse-frameless" --key "noborderrule" 2
  # Disable KWin screen-edge overview so Concourse Panorama owns multitasking
  kwriteconfig6 --file kwinrc --group ElectricBorders --key TopLeft "None"
  kwriteconfig6 --file kwinrc --group ElectricBorders --key Top "None"
  # Ensure KWin always draws our titlebar even on maximized SSD windows
  kwriteconfig6 --file kwinrc --group Windows --key BorderlessMaximizedWindows "false"
  # Enable Concourse bridge script
  kwriteconfig6 --file kwinrc --group Plugins --key concourse-bridgeEnabled "true"
  # Enable global AppMenu / KDE dark theme
  kwriteconfig6 --file kdeglobals --group KDE --key LookAndFeelPackage "org.kde.breezedark.desktop"
  kwriteconfig6 --file kdeglobals --group General --key ColorScheme "BreezeDark"
  kwriteconfig6 --file kdeglobals --group General --key font "Open Sans,10,-1,5,400,0,0,0,0,0"
  kwriteconfig6 --file kdeglobals --group MainWindow --key MenuBar "Disabled"
  kwriteconfig6 --file kglobalshortcutsrc --group kwin --key "Walk Through Windows" "none,Alt+Tab,Walk Through Windows"
  kwriteconfig6 --file kglobalshortcutsrc --group kwin --key "Overview" "none,Meta+W,Overview"
fi

echo "Installed Concourse KWin decoration -> $DEC_DEST"
echo "Installed Concourse KWin script     -> $SCR_DEST"
echo "Configured kwinrc & kdeglobals."
