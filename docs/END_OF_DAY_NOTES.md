# End-of-Day Notes (2027-01-02)

Saved verbatim-inspired roadmap priorities from testing Concourse KWin.

## Feel & Visual Direction
- Overall UI still leans a bit "home console" in places — likely partly the nature of Metro, though tightening density, borders, and controls can make it feel more desktop-native.
- Noticeable visual disconnect between 1st-party Concourse apps and 3rd-party apps (theming needs more work to unify both).
- Core feel & motion direction is genuinely promising — just needs cleaner polish and tighter execution.

## First-Party Apps
- First-party apps still lack basic desktop power-user features (example: **Index** is nowhere close to Dolphin's feature set yet).
- Native apps do not scale gracefully when tiled / multitasked inside small split panes.

## Multitasking, Panorama & Gestures
- **Gestures** need to be implemented (trackpad/screen gestures suit this kind of UI very well for multitasking).
- **Panorama bug:** when only one app is open, the `panorama` title/letters aren't visible properly, as if the app opened off to the side.
- Need a **quick multitasking setting/action**, and Panorama needs stability fixes for split/multitask workflows.

## Audio / Feedback
- Current UI sounds play on too many minor actions (clicks, scrolls) — feedback is great, but loud/frequent cues get annoying fast. Replace with **much subtler feedback** (and reserve stronger cues for meaningful events).
- Some sound cues are still missing / unmapped.

## Context Menus
- Need comprehensive **right-click context menus** both inside first-party apps and across the main shell interface.
