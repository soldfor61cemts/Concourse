# Concourse DE — KWin 6 Backend (`concourse-kwin/`)

Standalone **KWin 6 + Quickshell** backend giving Concourse:
- **Real compositor-owned `58px` Metro title bars** (`decoration/kwin4_decoration_qml_concourse/`, loaded natively via Aurorae v2 / `KDecoration3` — zero overlap, zero `exclusiveZone` jumping, zero XWayland hacks)
- **Native Wayland global menus** (`org_kde_kwin_appmenu` via `kded6` + `appmenu` + `DecorationButtonApplicationMenu` right inside the header)
- **Event-driven KWin 6 JS bridge** (`kwin-script/concourse-bridge/` → `bin/kwin-bridge.py` on `org.concourse.KWinBridge`) for instant MRU tracking, real minimize, maximize, virtual desktops, and exact arbitrary `frameGeometry` splits (`33/67`, `50/50`, `67/33`)
- **Zero `plasmashell` bloat** — runs standalone `kwin_wayland` + `quickshell`
- Leaves `concourse-niri/` completely untouched side-by-side

## Install (zero root required)
```bash
bash concourse-kwin/install.sh
```

## Run from SDDM
```bash
sudo cp concourse-kwin/desktop/concourse-kwin.desktop /usr/share/wayland-sessions/
```
Then select **Concourse (KWin)** at login.

## Components
- `decoration/kwin4_decoration_qml_concourse/` — Aurorae v2 QML `58px` Metro window decoration
- `kwin-script/concourse-bridge/` — KWin 6 JavaScript event bridge
- `bin/kwin-bridge.py` — `org.concourse.KWinBridge` DBus service + `ScreenShot2` previews
- `bin/mod-tap-daemon.py` — Single/double-tap Super/Ctrl & Alt-release daemon
- `bin/screenshot.sh` — Full-screen screenshot (`spectacle` → `wl-copy` + notify)
- `shell/` — Pure KWin Quickshell UI (Deck, All Apps, Global Search, Panorama, Theme, Sounds)
