# Concourse DE — Next 4 Unique Ideas (Notes Only)

> Planned features recorded for future work (not yet implemented).

## 1. Stateful Pinning & Workspace Snapshots
Save the exact live state of an app (e.g. a Firefox window with 3 research tabs) or a 2-app split pair as a single Deck pin, remove it from active multitasking/taskbar, and wake that exact state later alongside fresh instances.
- Full technical viability & hybrid architecture: see [`STATEFUL_PINNING.md`](STATEFUL_PINNING.md).

## 2. Focus / Do-Not-Disturb Timer (`chronos` ↔ Taskbar)
Link `chronos` Pomodoro/focus sessions directly to the taskbar's **Do Not Disturb** toggle:
- Starting a focus timer in `chronos` (or quick tile in `control` flyout) auto-enables DND, silences popup toasts, shows a subtle countdown readout next to the taskbar clock, and sends one gentle completion toast when time expires.
- Optional "dim non-focused apps" or "hide distracting Deck pins" focus profile.

## 3. Quick Window Tiling Shortcuts (`Meta+← / → / ↑`)
Route native KWin quick-tiling combos directly through `KWinBridge.SplitPair` with crisp Metro snapping:
- `Meta+←` / `Meta+→` snap the active window to exact left/right half (cycle `50% → 33% → 67%`) and optionally offer the remaining space to the next MRU window.
- `Meta+↑` maximizes; `Meta+↓` minimizes or restores.
- Respects Concourse's `0px` frame geometry with zero KWin bouncy animations.

## 4. Pulse → Custom Metro `mpv` / `libmpv` Media Player
Upgrade `pulse` from basic audio playback to a sleek frameless Metro media engine powered by `mpv`/`libmpv` (`python-mpv`):
- Hardware-accelerated video + every audio codec, live waveform/progress bar, subtitles, drag-and-drop playlists, speed control, and album art extraction.
- Lighter and far easier to theme completely flat Metro (`0px`, lowercase Open Sans, no widget chrome) than embedding VLC's Qt interface.
