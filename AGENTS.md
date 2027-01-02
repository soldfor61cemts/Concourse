# Concourse DE — Engineering & Architecture Rules

Treat Concourse as a **real, shippable desktop environment**, not a prototype or collection of one-off hacks.

## Core Principles

1. **System surfaces belong in the shell (Quickshell/QML), never in ad-hoc Python windows.**
   - Notifications, OSDs, Polkit prompts, global dialogs (`confirm`, `save changes`, `open with`, `open`/`save as`/`folder`), app launcher, task switcher, and launcher covers live in `concourse-kwin/shell/` as native Wayland layer-shell `PanelWindow`s (`WlrLayer.Overlay` for prompts/toasts/OSDs, `WlrLayer.Top` for Deck/All Apps/Panorama).
   - Python helpers in `concourse-kwin/bin/` exist strictly as thin D-Bus / OS protocol shims (e.g. `kwin-bridge.py`, `concourse-file-portal.py`, `activity-index.py`) that forward UI presentation to the shell over IPC.
   - Standalone apps (`apps/*`) must route global prompts through the shell's IPC dialog host first, falling back gracefully only if the shell is unavailable.

2. **No brittle per-app hardcoding where a universal DE contract applies.**
   - Use standard freedesktop / Wayland / KWin mechanisms (`xdg-desktop-portal`, `org.freedesktop.Notifications`, `StatusNotifierItem`, MPRIS, KWin rules, global shortcuts) instead of fragile app-name lists.
   - Route shared behaviors (such as file/URL opening and Open-With MRU via `concourse-kwin/bin/concourse-open.py`) through DE-wide services — never lock reusable features inside a single app.
   - Always include safe fallbacks (e.g., `concourse;kde;` in `concourse-portals.conf`) and clean error handling so a crashed helper never locks up the user's session.

3. **Respect session isolation and existing work.**
   - Keep regular KDE Plasma config (`~/.config/`) separate from `~/.config/concourse-kwin/`. Use desktop-scoped config files (e.g. `concourse-portals.conf`) wherever supported.
   - Leave `concourse-niri/`, `shell/`, and `compositor/` untouched unless explicitly asked.

4. **Typography, theme, and motion consistency.**
   - Single UI font family: `Open Sans` (`ExtraLight` / `Light` / `Normal` — avoid stray bold weights unless genuinely needed); single monospace font: `Noto Sans Mono`.
   - Always use Qt 6 16-field font strings in `kdeglobals` (`...,400,0,0,0,0,0,0,0,0,0,0,1`) — never legacy 10-field Qt 5 strings.
   - Drive colors from `Theme.accent` / `Theme.isDark` and animations from `Motion.settleCurve`, honoring `Theme.reduceMotion`.

5. **Verify live before reporting done.**
   - Confirm Quickshell logs `INFO: Configuration Loaded` with zero errors/warnings for changed code, KWin scripts report `isScriptLoaded: true`, and Python modules compile cleanly.
   - Use `pw-play` / `wpctl` for audio (never `QtMultimedia`, to avoid Bluetooth HFP mic autoswitch).
