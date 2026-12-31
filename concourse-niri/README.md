# Concourse (Niri-Only Clean Build)

A clean, single-backend Concourse Desktop Environment built directly on **Niri**.
Legacy `Sway` and custom `concourse-compositor` glue are intentionally excluded — the original folders (`shell/`, `compositor/`) remain untouched.

## Structure
- `shell/niri/config.kdl` — Stripped Niri config (no hotkey overlay, `gaps 0`, `0px` corners, `100%` default width, no bouncing view animations, emerald `#008a00` focus ring).
- `shell/components/CompositorAdapter.qml` — Pure Niri IPC adapter (`niri msg --json` / `niri msg action`).
- `shell/components/TaskSwitcher.qml` — WP7-style Panorama switcher with normalized ratio splits (`Enter`), restore of minimized windows, and drag-down **pin to dock**.
- `shell/shell.qml` — Ribbon-free Deck, Desktop, All Apps, inline Search, profile/notifications, power menu, compact 50/50 mini dock, and scoped splash launch animations.
- `launch.sh` — Single-command launcher (`niri -c shell/niri/config.kdl`).
- `desktop/concourse-niri.desktop` — Wayland session entry for GDM/SDDM.

## Run (Fedora 45 host or VM)
```bash
sudo dnf install -y niri xwayland-satellite
./concourse-niri/launch.sh
```
In the VM:
```bash
niri validate -c /mnt/metro/concourse-niri/shell/niri/config.kdl
/mnt/metro/concourse-niri/launch.sh
```
