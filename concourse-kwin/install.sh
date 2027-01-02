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

# 3) Install Concourse Metro color scheme (available cleanly; only activated in ~/.config/concourse-kwin/)
SCHEME_DEST="$HOME/.local/share/color-schemes/ConcourseMetro.colors"
mkdir -p "$(dirname "$SCHEME_DEST")"
cp "$SCRIPT_DIR/themes/ConcourseMetro.colors" "$SCHEME_DEST"

# Install Metro GTK3/GTK4 override inside isolated Concourse config dir
mkdir -p "$KWIN_CFG_HOME/gtk-3.0" "$KWIN_CFG_HOME/gtk-4.0"
cp "$SCRIPT_DIR/themes/gtk.css" "$KWIN_CFG_HOME/gtk-3.0/gtk.css"
cp "$SCRIPT_DIR/themes/gtk.css" "$KWIN_CFG_HOME/gtk-4.0/gtk.css"

# 4) Write isolated Concourse KWin config (ZERO touch to ~/.config/kwinrc or KDE shortcuts!)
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
  # Disable KWin screen-edge overview & goofy KDE bounce/squash/wobble effects for pure crisp Metro motion
  kwriteconfig6 --file kwinrc --group ElectricBorders --key TopLeft "None"
  kwriteconfig6 --file kwinrc --group ElectricBorders --key Top "None"
  kwriteconfig6 --file kwinrc --group KDE --key AnimationDurationFactor "0.5"
  kwriteconfig6 --file kwinrc --group Plugins --key overviewEnabled "false"
  kwriteconfig6 --file kwinrc --group Plugins --key windowviewEnabled "false"
  kwriteconfig6 --file kwinrc --group Plugins --key tileseditorEnabled "false"
  kwriteconfig6 --file kwinrc --group Plugins --key squashEnabled "false"
  kwriteconfig6 --file kwinrc --group Plugins --key scaleEnabled "false"
  kwriteconfig6 --file kwinrc --group Plugins --key windowapertureEnabled "false"
  kwriteconfig6 --file kwinrc --group Plugins --key slidingpopupsEnabled "false"
  kwriteconfig6 --file kwinrc --group Plugins --key dimscreenEnabled "false"
  kwriteconfig6 --file kwinrc --group Plugins --key blurEnabled "false"
  kwriteconfig6 --file kwinrc --group Plugins --key startupfeedbackEnabled "false"
  kwriteconfig6 --file kwinrc --group Plugins --key wobblywindowsEnabled "false"
  kwriteconfig6 --file kwinrc --group Plugins --key magiclampEnabled "false"
  kwriteconfig6 --file kwinrc --group Plugins --key maximizeEnabled "false"
  kwriteconfig6 --file kwinrc --group Plugins --key fadeEnabled "true"
  kwriteconfig6 --file kwinrc --group Plugins --key slideEnabled "true"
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

  # Isolated Concourse Metro theme (sharp Fusion widgets + ConcourseMetro palette + AppMenu default)
  # Writes full [Colors:*] inside ~/.config/concourse-kwin/kdeglobals so Qt/KDE shells pick it up directly.
  python3 - "$SCRIPT_DIR/themes/ConcourseMetro.colors" "$KWIN_CFG_HOME/kdeglobals" <<'PYEOF'
import configparser, sys
src, dst = sys.argv[1], sys.argv[2]
cp = configparser.ConfigParser(interpolation=None, strict=False)
cp.optionxform = str
cp.read(src, encoding="utf-8")
cp.setdefault("General", {})
cp["General"]["ColorScheme"] = "ConcourseMetro"
cp["General"]["font"] = "Open Sans,10,-1,5,400,0,0,0,0,0,0,0,0,0,0,1"
cp["General"]["fixed"] = "Noto Sans Mono,10,-1,5,400,0,0,0,0,0,0,0,0,0,0,1"
cp["General"]["menuFont"] = "Open Sans,10,-1,5,400,0,0,0,0,0,0,0,0,0,0,1"
cp["General"]["toolBarFont"] = "Open Sans,10,-1,5,400,0,0,0,0,0,0,0,0,0,0,1"
cp["General"]["smallestReadableFont"] = "Open Sans,8,-1,5,400,0,0,0,0,0,0,0,0,0,0,1"
cp.setdefault("KDE", {})
cp["KDE"]["widgetStyle"] = "Fusion"
cp["KDE"]["SingleClick"] = "false"
cp["KDE"]["contrast"] = "4"
cp.setdefault("MainWindow", {})
cp["MainWindow"]["MenuBar"] = "Disabled"
with open(dst, "w", encoding="utf-8") as fh:
    cp.write(fh, space_around_delimiters=False)
PYEOF

  # Clean isolated shortcut file — strip colliding & unused KDE defaults, bind Concourse shortcuts!
  kwriteconfig6 --file kwinrc --group ModifierOnlyShortcuts --key "Meta" ""
  # Remove colliding KDE window/desktop shortcuts
  for key in \
    "Show Desktop" "Overview" "Cycle Overview" "Cycle Overview Opposite" \
    "Grid View" "Edit Tiles" "Walk Through Windows" "Walk Through Windows (Reverse)" \
    "Walk Through Windows of Current Application" "Walk Through Windows of Current Application (Reverse)" \
    "Window Quick Tile Left" "Window Quick Tile Right" "Window Quick Tile Top" "Window Quick Tile Bottom" \
    "Window Maximize" "Window Minimize" "Window Restore" "Window Operations Menu" \
    "MoveMouseToCenter" "MoveMouseToFocus" \
    "Switch to Desktop 1" "Switch to Desktop 2" "Switch to Desktop 3" "Switch to Desktop 4" \
    "Switch Window Left" "Switch Window Right" "Switch Window Up" "Switch Window Down" \
    "view_zoom_in" "view_zoom_out" "view_actual_size"; do
    kwriteconfig6 --file kglobalshortcutsrc --group kwin --key "$key" "none,none,$key"
  done
  kwriteconfig6 --file kglobalshortcutsrc --group kwin --key "Window Close" "Alt+F4,Alt+F4,Close Window"

  # Disable KDE / 3rd-party launcher & app global shortcuts inside Concourse ONLY
  kwriteconfig6 --file kglobalshortcutsrc --group "services" --group "nb-launcher-2.desktop" --key "_launch" "none"
  kwriteconfig6 --file kglobalshortcutsrc --group "nb-launcher" --key "run" "none,none,Run"
  kwriteconfig6 --file kglobalshortcutsrc --group "plasmashell" --key "activate application launcher" "none,none,Activate Application Launcher"
  for svc in \
    "org.kde.krunner.desktop" \
    "org.kde.dolphin.desktop" \
    "org.kde.konsole.desktop" \
    "org.kde.spectacle.desktop" \
    "systemsettings.desktop" \
    "org.kde.kcalc.desktop" \
    "org.kde.kwrite.desktop" \
    "org.kde.plasma-systemmonitor.desktop"; do
    kwriteconfig6 --file kglobalshortcutsrc --group "services" --group "$svc" --key "_launch" "none"
  done

  # Disable kmix default volume shortcuts so Concourse owns physical Volume keys + Metro OSD
  for kact in "increase_volume" "decrease_volume" "increase_volume_small" "decrease_volume_small" "mute"; do
    kwriteconfig6 --file kglobalshortcutsrc --group "kmix" --key "$kact" "none,none,$kact"
  done
fi

echo "Installed Concourse KWin decoration -> $DEC_DEST"
echo "Installed Concourse KWin script     -> $SCR_DEST"
echo "Installed Concourse Metro theme     -> $SCHEME_DEST"
echo "Isolated Concourse KWin config      -> $KWIN_CFG_HOME (regular KDE config untouched!)"
