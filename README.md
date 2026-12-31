# Concourse DE

A modern, Metro-inspired Linux Desktop Environment with its own transit-inspired identity (**Concourse · Tunnel · Index · Manifest · Lens · Pulse · Control**).

## Repository Structure
```
METRO/
├── shared/       # Shared Theme tokens, SoundEngine, AppHeader, and synthesized UI sound pack
├── apps/         # True standalone cross-DE Linux apps (PyQt6, zero Quickshell dependency!)
│   ├── concourse_ui/  # Shared PyQt6 theme, sounds, AppHeader, MetroButton, MetroToggle
│   ├── bin/launch-app.sh
│   ├── desktop/concourse-*.desktop
│   ├── install-desktop-entries.sh
│   ├── tunnel/app.py    # Real PTY terminal (works with sudo/dnf!)
│   ├── index/app.py     # Adaptive tile/list file manager + details inspector + +new modal
│   ├── manifest/app.py  # Notes & text editor (remembers last file, New, Save, Save As)
│   ├── lens/app.py      # Photo viewer (fit/fill, prev/next, metadata)
│   ├── pulse/app.py     # Zune-inspired music player (live equalizer, pw-play)
│   └── control/app.py   # Full settings (appearance/desktop/dock, sound, network, display, system, account)
├── shell/        # Concourse Wayland desktop shell (Quickshell + Sway Phase 1)
├── compositor/   # Rust compositor core (layout/split engine, Planes, JSON IPC, optional Smithay)
├── DESIGN.md     # Identity, motion, sound, and UX design language
└── index.html    # Original interactive HTML/CSS/JS concept prototype
```

## Run Standalone Apps on Any DE (KDE, GNOME, Sway, Hyprland, Concourse)
```bash
bash apps/install-desktop-entries.sh
bash apps/bin/launch-app.sh tunnel     # real PTY terminal
bash apps/bin/launch-app.sh index      # file manager
bash apps/bin/launch-app.sh manifest   # notes & editor
bash apps/bin/launch-app.sh lens       # photo viewer
bash apps/bin/launch-app.sh pulse      # music player
bash apps/bin/launch-app.sh control    # settings
```

## Build & Test the Rust Compositor Core
```bash
cd compositor
cargo test
cargo build --release
./target/release/concourse-compositor --socket /tmp/concourse-compositor.sock
```

## Run the Concourse Shell
```bash
# Inside Fedora Minimal VM (mounted at /mnt/metro)
WLR_RENDERER=pixman WLR_NO_HARDWARE_CURSORS=1 sway -c /mnt/metro/shell/sway-nested.conf

# Or directly on host GPU inside a nested Sway window
bash shell/run-nested.sh
```
