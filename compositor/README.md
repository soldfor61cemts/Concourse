# Concourse Compositor (`concourse-compositor`)

Rust Wayland compositor core implementing the **Concourse** design language:
- **Universal SSD Window Header** (`44px`): clickable app name on left, `–` and `×` on top-right
- **Full-Height Pushing Side Drawer** (`264px`): smoothly pushes *any* window's client surface right (including non-Concourse apps like `firefox` or `vlc`), ending with **`about`**
- **Custom Animation Engine** (`src/anim.rs`): `EaseOutExpo` (cube-expand open), `EaseOutCubic` (push drawer & split morph), `Turnstile` (Plane switching)
- **Sharp 1/2 Split Layout Engine** (`src/layout.rs`): clamped `[0.2, 0.8]` ratio with crisp `2px` divider
- **Live JSON Unix-Socket IPC** (`src/ipc.rs`): `status`, `spawn_window`, `focus_window`, `close_window`, `toggle_drawer`, `toggle_minimize`, `toggle_pin`, `window_menu`, `header_hit`, `move_to_plane`, `switch_plane`, `split_pane`, `exit_split`, `tick`, `frame_state`, `set_output_mode`

## Build & Test
```bash
cd /home/voidxd/data/Other/Modeling/METRO/compositor
cargo test
cargo build --release
```

## Live Interactive 60fps Visual Preview
```bash
python3 /home/voidxd/data/Other/Modeling/METRO/compositor/preview.py
```
Click any window's name (`firefox`, `tunnel`) in its universal header to smoothly animate the pushing side drawer open/closed, or click `–` / `×` on the top-right.

## Optional Smithay Backend
All required Fedora 45 headers (`wayland-server`, `libinput`, `libseat`, `xkbcommon`, `egl`, `gbm`, `glesv2`, `libudev`, `pixman-1`, `libdrm`) are installed on this host. Enable `--features smithay-backend` in `Cargo.toml` when attaching the nested Winit/DRM Wayland surface render loop.
