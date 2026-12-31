# Metro DE — Native Shell (Quickshell / Qt6 QML)

Phase 1 of the Metro Desktop Environment: a real Wayland desktop shell built with **Quickshell (Qt6 / QML)** and a clean `CompositorAdapter` so we can later swap in our own **Rust + Smithay** compositor without rewriting the UI.

## Install (Fedora 45)
Both packages are in the official Fedora repos:
```bash
sudo dnf install quickshell sway
```

## Run & Test While Building (Zero Risk to KDE)

### Option A — Live directly inside KDE (fastest hot-reload)
```bash
quickshell -p /home/voidxd/data/Other/Modeling/METRO/shell
```
Save any `.qml` file in `shell/` and Quickshell reloads live.

### Option B — Nested Sway window (full DE test)
```bash
bash /home/voidxd/data/Other/Modeling/METRO/shell/run-nested.sh
```
Opens a contained window running Sway + Metro shell (real workspaces `1/2/3`, sharp borders, real app launching).

## Architecture
- `shell.qml` — Root `ShellRoot` with top WP status bar, Start Screen Panorama, All Apps jump list (reads real `.desktop` entries), Charms bar, and Quick Settings panel.
- `components/Theme.qml` — Singleton design tokens (Dark/Light, 10 Metro accents, typography, motion, tile sizing).
- `components/LiveTile.qml` — Reusable native Live Tile (`small`, `medium`, `wide`, `large`) with WP 3D edge-tilt press feedback.
- `components/SystemMonitor.qml` — Real Linux `/proc/stat` and `/proc/meminfo` polling.
- `components/CompositorAdapter.qml` — Decouples workspaces, snapping, and window actions from the compositor.
  - **Phase 1:** Sway IPC (`swaymsg`) + KDE fallback.
  - **Phase 2:** Swap internals to custom **Rust + Smithay** compositor IPC.
