# Concourse Architecture & Compositor Decision

## Decision: **Niri** as the Primary Long-Term Wayland Backend

After evaluating **Niri**, **Hyprland**, **Sway**, **Labwc**, and our custom **Smithay** prototype (`compositor/`), **Niri (`26.04`)** is the best long-term foundation for Concourse:

| Criterion | Niri | Hyprland | Sway | Custom Smithay (`compositor/`) |
|---|---|---|---|---|
| **Panorama scrolling strip** | **Native core paradigm** | Plugin / manual | Grid only | Prototype only |
| **Exact ratio splits (`Enter`)** | `set-column-width "XX%"` | Manual dispatch | Resize scripts | Implemented |
| **Live app-content Overview** | **Built-in `toggle-overview`** | Plugin | None | Screencopy needed |
| **Layer-shell blur (glass)** | **Native `ext-background-effect` (26.04)** | Built-in | None | Not yet |
| **Browser / X11 / clipboard** | **Full + `xwayland-satellite`** | Full | Full | Missing protocols |
| **Fedora 45 packaging** | Official repo (`niri`) | COPR/updates | Official repo | Local build |
| **Codebase alignment** | **Rust + Smithay** | C++ | C (wlroots) | Rust + Smithay |
| **VM software fallback** | `llvmpipe` | Heavy | Best (`pixman`) | Winit/GLES |

## Backend Strategy (`CompositorAdapter.qml`)

Concourse keeps all three backends decoupled behind [CompositorAdapter.qml](shell/components/CompositorAdapter.qml):

1. **Primary (`NIRI_SOCKET`):** `shell/niri/config.kdl` — native horizontal Panorama strip, exact ratio splits, `toggle-overview`, sharp `0px` emerald `#008a00` focus ring, workspace-9 minimize/parking, `Mod` + `Ctrl+Alt` fallback bindings.
2. **VM Fallback (`SWAYSOCK`):** `shell/sway-nested.conf` — `WLR_RENDERER=pixman` lightweight fallback when QEMU lacks 3D acceleration.
3. **R&D Prototype (`CONCOURSE_SOCK`):** `compositor/` — our standalone Rust + Smithay crate (18/18 unit tests passing), kept cleanly for long-term custom compositor development once the shell and apps are mature.

## Running Concourse

```bash
# Install Niri once on Fedora 45 (host or VM)
sudo dnf install niri xwayland-satellite

# Primary (Niri)
./shell/launch-concourse.sh

# Software-rendered VM fallback (Sway + pixman)
./shell/launch-concourse.sh --sway

# Custom Rust/Smithay R&D prototype
./shell/launch-concourse.sh --custom
```
