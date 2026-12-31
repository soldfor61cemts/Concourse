# Concourse DE

A modern, Metro-inspired Linux Desktop Environment with its own transit-inspired identity (**Concourse · Tunnel · Index · Manifest · Lens · Pulse · Chronos · Control**).

Built on **Niri** + **Quickshell** (`concourse-niri/`) with a matching suite of standalone **GTK3/VTE & PyQt6** apps (`apps/`), sharp `0px` geometry, lowercase `Open Sans` typography, subtle glass depth, output-only UI micro-sounds, and a unified `58px` header + `264px` push side drawer pattern across the suite.

## Screenshots

### Desktop Shell & Multitasking
![Concourse Deck](docs/screenshots/01-deck.png)

| Global Search | Panorama Multitasking |
| :---: | :---: |
| ![Global Search](docs/screenshots/02-search.png) | ![Panorama Multitasking](docs/screenshots/03-panorama.png) |

### 50/50 Split View (`index` + `tunnel`)
![50/50 Split View](docs/screenshots/04-split-view.png)

### Standalone Concourse App Suite

| `index` — File Manager | `index` — Push Side Drawer |
| :---: | :---: |
| ![Index](docs/screenshots/05-index.png) | ![Index Push Drawer](docs/screenshots/06-index-drawer.png) |

| `tunnel` — VTE 2.91 Terminal | `tunnel` — Push Side Drawer |
| :---: | :---: |
| ![Tunnel](docs/screenshots/07-tunnel.png) | ![Tunnel Push Drawer](docs/screenshots/08-tunnel-drawer.png) |

| `manifest` — Notes & Editor | `lens` — Photo Viewer |
| :---: | :---: |
| ![Manifest](docs/screenshots/09-manifest.png) | ![Lens](docs/screenshots/10-lens.png) |

| `pulse` — Audio Player | `chronos` — Clock, Alarms & Timer |
| :---: | :---: |
| ![Pulse](docs/screenshots/11-pulse.png) | ![Chronos](docs/screenshots/12-chronos.png) |

### `control` — System, Appearance, Developer & Bluetooth
![Control](docs/screenshots/13-control.png)

---

## Repository Structure
```text
METRO/
├── concourse-niri/   # Primary Wayland DE (Niri config, Quickshell shell, mod-tap daemon, screenshot script)
├── apps/             # Standalone Concourse apps (shared theme/widgets/output-only pw-play sounds)
│   ├── concourse_ui/ # Shared PyQt6 Theme, Sound, AppHeader, _PushSideDrawer, MetroButton, MetroToggle
│   ├── bin/launch-app.sh
│   ├── desktop/concourse-*.desktop
│   ├── install-desktop-entries.sh
│   ├── tunnel/app.py    # Native GTK3 + VTE 2.91 terminal (tabs, clipboard, font zoom, push drawer)
│   ├── index/app.py     # Editorial 3-pane file manager (places rail, color-coded cards, details inspector)
│   ├── manifest/app.py  # Notes & text editor (remembers last file, New, Save, Save As)
│   ├── lens/app.py      # Photo viewer (fit/fill, rotate, 4:3 crop, prev/next, Metro picker)
│   ├── pulse/app.py     # Zune-inspired audio player (play/pause bar, time tracker, pw-play)
│   ├── chronos/app.py   # Clock, alarms (chime), timer, and lap stopwatch
│   └── control/app.py   # Appearance, accents, sound, network, display, system, account, developer, bluetooth
├── shared/           # Shared tokens & synthesized Metro UI sound pack (.wav)
├── shell/            # Legacy Quickshell + Sway prototype
├── compositor/       # Rust compositor core prototype (layout/split engine, IPC, optional Smithay)
├── docs/screenshots/ # Showcase screenshots displayed above
├── ARCHITECTURE.md   # Architecture notes
├── DESIGN.md         # Identity, motion, sound, and UX design language
└── index.html        # Original interactive HTML/CSS/JS concept prototype
```

## Run Standalone Apps (Any DE)
```bash
bash apps/install-desktop-entries.sh
bash apps/bin/launch-app.sh tunnel     # native VTE 2.91 Metro terminal
bash apps/bin/launch-app.sh index      # editorial 3-pane file manager
bash apps/bin/launch-app.sh manifest   # notes & editor
bash apps/bin/launch-app.sh lens       # photo viewer
bash apps/bin/launch-app.sh pulse      # audio player
bash apps/bin/launch-app.sh chronos    # clock, alarms, timer, stopwatch
bash apps/bin/launch-app.sh control    # settings
```

## Run the Concourse Niri Session
See [concourse-niri/README.md](concourse-niri/README.md) for session setup, SDDM desktop entry, and keybinds.

## Build & Test the Rust Compositor Prototype
```bash
cd compositor
cargo test
cargo build --release
./target/release/concourse-compositor --socket /tmp/concourse-compositor.sock
```
