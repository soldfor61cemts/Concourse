# Metro DE — Design Direction & Roadmap

## Core Principle: Original Identity, Not a Windows Clone
Borrow the **structural principles** of Metro (Swiss/editorial typography, flat zero-radius geometry, motion as hierarchy, content over chrome) while breaking away from Windows 8/Phone clichés:

- **No Microsoft iconography / flag / "Start" branding.** Rename surfaces to our own vocabulary:
  - Start Screen → **Deck** (or **Hub** / **Canvas**)
  - Charms Bar → **Rail** (unified quick actions, media, volume, notifications, theme)
  - Workspaces → **Planes** (horizontal spatial layers with crisp motion transitions)
- **Stronger Swiss/editorial aesthetic:** hairline rules (`1px`), typographic index numbers (`01`, `02`, `03`), disciplined accent usage (accent marks *focus and live state*, not rainbow tile soup).
- **Cleaner desktop integration:**
  - Seamless transition between **Deck** (overview/tiles) and live **active Plane** (tiled/snapped windows) — one continuous surface, not a jarring modal popup.
  - Persistent razor-thin status strip showing only live context (plane index, active app title, audio/net/battery, clock) + subtle edge triggers.

## Core Feature Pillars

### 1. Multitasking & Alt+Tab (First-Class)
- **Spatial Task Strip (Alt+Tab):** crisp horizontal card deck across the center band showing live window titles, workspace/plane tag, app glyph, and instant arrow/Tab cycling with immediate preview highlight.
- **Left-Edge Rail Switcher:** swipe/hover left edge to jump between running windows or drag into a side-by-side split.
- **Native Split / Snap Workflow:** clean 2-pane (1/2 + 1/2 or 1/3 + 2/3) layout with keyboard shortcuts (`Mod+Left/Right` or `Mod+H/L`) and a sharp draggable divider (first via Sway IPC, later native in our custom Smithay compositor).
- **Plane Overview:** quick birds-eye view of all active Planes and what windows live on each.

### 2. Satisfying UI Sound System
Minimalist, organic, non-annoying micro-sounds (synthesized as tiny `.wav` files so we control exact timbre & zero licensing issues, played asynchronously via `pw-play` / PipeWire with a single mute toggle):
- `press.wav` — soft woody/glassy micro-click on tile press
- `toggle.wav` — subtle rising/falling two-tone sweep on opening/closing Deck or Rail
- `tick.wav` — ultra-short crisp detent tick for Alt+Tab cycling and slider steps
- `plane.wav` — airy low-whoosh transition when switching Planes
- `snap.wav` — satisfying locked-in thud/click when snapping a window
- `notify.wav` — warm minimal chime for notifications

### 3. Custom Native App Suite (Background Track)
All built in QML sharing `Theme.qml`, zero border-radius, lowercase editorial headers, and Pivot navigation:
1. **Console** — clean Metro-styled terminal wrapper/shell with accent prompt and minimal chrome
2. **Settings** — real system controls (Theme, Accent, Sound toggle, Display/Scale, Network, Audio, Keyboard Shortcuts)
3. **Weather** — minimal typographic forecast tile + full app view
4. **Files** — clean column/grid file manager with Pivot bookmarks (`home`, `projects`, `downloads`)
5. **Monitor** — live `/proc` CPU, RAM, disk, and process list
6. **Music** — MPRIS-backed Zune-inspired player with clean visualizer
7. **Notes** — instant scratchpad

## Architecture Roadmap
- **Phase 1 (Current):** Quickshell (Qt6 / QML) shell + Sway inside Fedora 45 Minimal VM (`/mnt/metro` live passthrough).
- **Phase 2 (In parallel):** Custom QML app suite + synthesized UI sound pack + polished Alt+Tab & Plane switcher.
- **Phase 3 (Background):** Custom **Rust + Smithay** compositor replacing `CompositorAdapter.qml` internals for true tile-to-window morphing, live window thumbnails, and native snap divider.
