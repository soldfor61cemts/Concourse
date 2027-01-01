#!/usr/bin/env bash
set -euo pipefail

# Zero-root installer for Concourse KWin 6 backend.
# Keeps ALL Concourse KWin config ISOLATED inside ~/.config/concourse-kwin/
# so your regular KDE Plasma session's shortcuts, borders, and kwinrc stay 100% untouched!

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
KWIN_CFG_HOME="$HOME/.config/concourse-kwin"
mkdir -p "$KWIN_CFG_HOME"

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

# 3) Write isolated Concourse KWin config (ZERO touch to ~/.config/kwinrc or KDE shortcuts!)
if command -v kwriteconfig6 >/dev/null 2>&1; then
  export XDG_CONFIG_HOME="$KWIN_CFG_HOME"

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
  # Disable KWin screen-edge overview & built-in overlay effects so Concourse Panorama owns multitasking
  kwriteconfig6 --file kwinrc --group ElectricBorders --key TopLeft "None"
  kwriteconfig6 --file kwinrc --group ElectricBorders --key Top "None"
  kwriteconfig6 --file kwinrc --group Plugins --key overviewEnabled "false"
  kwriteconfig6 --file kwinrc --group Plugins --key windowviewEnabled "false"
  kwriteconfig6 --file kwinrc --group Plugins --key tileseditorEnabled "false"
  # Always draw our Metro title bar even on maximized SSD windows
  kwriteconfig6 --file kwinrc --group Windows --key BorderlessMaximizedWindows "false"
  # Enable Concourse bridge script
  kwriteconfig6 --file kwinrc --group Plugins --key concourse-bridgeEnabled "true"

  # Frame-0 frameless rule for Concourse native apps (they own their own 58px AppHeader)
  kwriteconfig6 --file kwinrulesrc --group "General" --key "count" 1
  kwriteconfig6 --file kwinrulesrc --group "General" --key "rules" "concourse-frameless"
  kwriteconfig6 --file kwinrulesrc --group "concourse-frameless" --key "Description" "Concourse Native Apps (Frameless)"
  kwriteconfig6 --file kwinrulesrc --group "concourse-frameless" --key "wmclass" "^concourse-.*"
  kwriteconfig6 --file kwinrulesrc --group "concourse-frameless" --key "wmclassmatch" 3
  kwriteconfig6 --file kwinrulesrc --group "concourse-frameless" --key "noborder" "true"
  kwriteconfig6 --file kwinrulesrc --group "concourse-frameless" --key "noborderrule" 2

  # Isolated dark theme & AppMenu default
  kwriteconfig6 --file kdeglobals --group KDE --key LookAndFeelPackage "org.kde.breezedark.desktop"
  kwriteconfig6 --file kdeglobals --group General --key ColorScheme "BreezeDark"
  kwriteconfig6 --file kdeglobals --group General --key font "Open Sans,10,-1,5,400,0,0,0,0,0"
  kwriteconfig6 --file kdeglobals --group MainWindow --key MenuBar "Disabled"

  # Clean isolated shortcut file — disable KWin Alt+Tab / Overview & KDE/NB launchers without touching KDE!
  kwriteconfig6 --file kwinrc --group ModifierOnlyShortcuts --key "Meta" ""
  kwriteconfig6 --file kglobalshortcutsrc --group kwin --key "Walk Through Windows" "none,Alt+Tab,Walk Through Windows"
  kwriteconfig6 --file kglobalshortcutsrc --group kwin --key "Walk Through Windows (Reverse)" "none,Alt+Shift+Tab,Walk Through Windows (Reverse)"
  kwriteconfig6 --file kglobalshortcutsrc --group kwin --key "Overview" "none,Meta+W,Overview"
  kwriteconfig6 --file kglobalshortcutsrc --group kwin --key "Window Close" "Alt+F4,Alt+F4,Close Window"
  kwriteconfig6 --file kglobalshortcutsrc --group "services" --group "nb-launcher-2.desktop" --key "_launch" "none"
  kwriteconfig6 --file kglobalshortcutsrc --group "nb-launcher" --key "run" "none,Alt+F2,Run"
  kwriteconfig6 --file kglobalshortcutsrc --group "plasmashell" --key "activate application launcher" "none,none,Activate Application Launcher"
  kwriteconfig6 --file kglobalshortcutsrc --group "services" --group "org.kde.krunner.desktop" --key "_launch" "none"
fi

echo "Installed Concourse KWin decoration -> $DEC_DEST"
echo "Installed Concourse KWin script     -> $SCR_DEST"
echo "Isolated Concourse KWin config      -> $KWIN_CFG_HOME (regular KDE config untouched!)"
