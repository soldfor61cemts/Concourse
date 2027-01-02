#!/usr/bin/env bash
set -euo pipefail

# Standalone Concourse DE on KWin 6 Wayland (zero plasmashell bloat!).
# Runs KWin + kded6 under an ISOLATED XDG_CONFIG_HOME (~/.config/concourse-kwin)
# so regular KDE Plasma shortcuts, kwinrc, and rules stay 100% separate!
# Normal user apps get the regular XDG_CONFIG_HOME (~/.config) restored.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
KWIN_CFG_HOME="$HOME/.config/concourse-kwin"
USER_CFG_HOME="$HOME/.config"
export CONCOURSE_SHELL="$SCRIPT_DIR/shell"
export XDG_CURRENT_DESKTOP="Concourse:KDE"
export XDG_SESSION_DESKTOP="Concourse"
export XDG_SESSION_TYPE="wayland"
export QT_QPA_PLATFORM="wayland;xcb"
export QT_QPA_PLATFORMTHEME="kde"
export MOZ_ENABLE_WAYLAND=1

bash "$SCRIPT_DIR/install.sh" >/dev/null 2>&1 || true

# Helper executed INSIDE KWin once WAYLAND_DISPLAY is exported.
# Supervises quickshell so restarting/reloading quickshell NEVER logs you out!
SESSION_INIT="$(mktemp /tmp/concourse-kwin-init.XXXXXX.sh)"
cat > "$SESSION_INIT" <<EOF
#!/usr/bin/env bash
export CONCOURSE_SHELL="$SCRIPT_DIR/shell"
export XDG_CURRENT_DESKTOP="Concourse:KDE"
export XDG_SESSION_DESKTOP="Concourse"
export XDG_SESSION_TYPE="wayland"
export QT_QPA_PLATFORMTHEME="kde"
export MOZ_ENABLE_WAYLAND=1

LOGOUT_FLAG="/tmp/concourse-kwin-logout-\$\$"
rm -f "\$LOGOUT_FLAG"

# Keep kded6 (AppMenu) reading Concourse's isolated config, then restore ~/.config for user apps!
XDG_CONFIG_HOME="$KWIN_CFG_HOME" kded6 >/dev/null 2>&1 &
sleep 0.4
command -v busctl >/dev/null 2>&1 && busctl --user call org.kde.kded6 /kded org.kde.kded6 loadModule s appmenu >/dev/null 2>&1 || true

# Restore normal user XDG_CONFIG_HOME so Firefox, Steam, tunnel, index, agy use ~/.config as usual!
export XDG_CONFIG_HOME="$USER_CFG_HOME"
# Clear any leftover Concourse-only theme vars from a previous crashed session first
systemctl --user unset-environment QT_STYLE_OVERRIDE GTK_THEME QT_QUICK_CONTROLS_STYLE QT_QUICK_CONTROLS_UNIVERSAL_THEME >/dev/null 2>&1 || true
# Session-only Kvantum Qt style (applied only when Kvantum is installed; never touches ~/.config/kdeglobals)
if [ -f /usr/lib64/qt6/plugins/styles/libkvantum.so ] || [ -f /usr/lib/qt6/plugins/styles/libkvantum.so ]; then
  export QT_STYLE_OVERRIDE="kvantum"
  dbus-update-activation-environment --systemd WAYLAND_DISPLAY XDG_CURRENT_DESKTOP XDG_CONFIG_HOME QT_QPA_PLATFORMTHEME QT_STYLE_OVERRIDE >/dev/null 2>&1 || true
else
  unset QT_STYLE_OVERRIDE
  dbus-update-activation-environment --systemd WAYLAND_DISPLAY XDG_CURRENT_DESKTOP XDG_CONFIG_HOME QT_QPA_PLATFORMTHEME >/dev/null 2>&1 || true
fi
command -v kwalletd6 >/dev/null 2>&1 && (kwalletd6 >/dev/null 2>&1 &)

# Event-driven Concourse <-> KWin DBus bridge
python3 "$SCRIPT_DIR/bin/kwin-bridge.py" >/tmp/concourse-kwin-bridge.log 2>&1 &
BRIDGE_PID=\$!
sleep 0.35
qdbus-qt6 org.kde.KWin /Scripting loadScript "$HOME/.local/share/kwin/scripts/concourse-bridge/contents/code/main.js" concourse-bridge >/dev/null 2>&1 || true
qdbus-qt6 org.kde.KWin /Scripting start >/dev/null 2>&1 || true
# Clear colliding KDE app shortcuts live in kglobalaccel & ensure all Concourse shortcuts are bound
python3 "$SCRIPT_DIR/bin/apply-shortcuts.py" >/tmp/concourse-shortcuts.log 2>&1 || true

# Single/double-tap Super/Ctrl & Alt-release daemon
python3 "$SCRIPT_DIR/bin/mod-tap-daemon.py" >/tmp/concourse-modtap.log 2>&1 &
TAP_PID=\$!

# Wayland clipboard history daemon (for Search > clip / Meta+V)
python3 "$SCRIPT_DIR/bin/clipboard-daemon.py" >/tmp/concourse-clipboard.log 2>&1 &
CLIP_PID=\$!

# Wayland ScreenCast / Screenshot portal (enables Discord/browser/OBS screensharing!)
# Concourse FileChooser portal handles Open/Save As dialogs in Metro style with KDE fallback.
env XDG_CONFIG_HOME="$KWIN_CFG_HOME" QT_QPA_PLATFORM=wayland XDG_SESSION_TYPE=wayland XDG_CURRENT_DESKTOP=KDE \
  QT_QUICK_CONTROLS_STYLE=org.kde.desktop QT_QUICK_CONTROLS_CONF="$KWIN_CFG_HOME/qtquickcontrols2.conf" \
  /usr/libexec/xdg-desktop-portal-kde >/tmp/concourse-portal-kde.log 2>&1 &
PORTAL_KDE_PID=\$!
python3 "$SCRIPT_DIR/bin/concourse-file-portal.py" >/tmp/concourse-file-portal.log 2>&1 &
FILE_PORTAL_PID=\$!
sleep 0.6
env QT_QPA_PLATFORM=wayland XDG_SESSION_TYPE=wayland XDG_CURRENT_DESKTOP=Concourse:KDE \
  /usr/libexec/xdg-desktop-portal >/tmp/concourse-portal.log 2>&1 &
PORTAL_PID=\$!

trap 'systemctl --user unset-environment QT_STYLE_OVERRIDE GTK_THEME QT_QUICK_CONTROLS_STYLE QT_QUICK_CONTROLS_UNIVERSAL_THEME >/dev/null 2>&1 || true; kill "\$BRIDGE_PID" "\$TAP_PID" "\$CLIP_PID" "\$PORTAL_PID" "\$FILE_PORTAL_PID" "\$PORTAL_KDE_PID" 2>/dev/null || true; rm -f "$SESSION_INIT" "\$LOGOUT_FLAG"' EXIT

# Supervisor loop: reloading/restarting quickshell restarts cleanly instead of ending the session!
while [ ! -f "\$LOGOUT_FLAG" ]; do
  quickshell -p "$CONCOURSE_SHELL" >/tmp/concourse-qs.log 2>&1 || true
  sleep 0.25
done
EOF
chmod +x "$SESSION_INIT"

exec env XDG_CONFIG_HOME="$KWIN_CFG_HOME" kwin_wayland --xwayland --exit-with-session="$SESSION_INIT"
