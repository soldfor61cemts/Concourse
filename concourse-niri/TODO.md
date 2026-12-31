# Concourse (Niri) — Design Notes & Backlog

## Future Gesture Notes
- **Vertical drag up/down for Desktop / Deck reveal** — User liked the feel of dragging up/down to reveal desktop functionality, with modifications to match Concourse's aesthetic. *Disabled for now; do not implement until the core Panorama & window controls are rock-solid.*

## Long-Term Roadmap
- Resume custom Rust/Smithay compositor in `../compositor/` once the Concourse shell and apps are mature.
- Fork `../apps/` into `concourse-niri/apps/` if full standalone isolation from the legacy `shell/` folder is desired.
