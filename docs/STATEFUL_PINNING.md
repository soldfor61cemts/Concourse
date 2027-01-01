# Stateful Pinning & Workspace Snapshots — Design & Viability Notes

> **Status:** Proposal only (not implemented yet).

## Concept
Instead of treating a pin as a plain launcher shortcut, **pinning saves the exact live state of an app (or a 2-app split setup)**, hides/closes it out of active multitasking and the taskbar, and clicking the pin later **wakes that exact state back up** — even while a separate fresh instance of the same app runs alongside it.

Example:
- Firefox window A has 3 research tabs → **Pin to Dock** → saves state & removes it from taskbar.
- Open Firefox window B for normal browsing.
- Click the pin later → window A wakes right back up with those exact 3 tabs.
- Extend to **2-app split setups** (e.g. `tunnel` 40% + `index` 60% in a project folder) pinned as a single tile.

---

## Viability on Linux / Wayland / KWin 6

| Approach | Exact Tab/RAM State? | Works for Arbitrary 3rd-Party Apps? | Reliability | Verdict |
| :--- | :--- | :--- | :--- | :--- |
| **1. CRIU (process checkpoint/restore)** | Yes (full RAM) | Fails on GPU/Wayland sockets, PipeWire, D-Bus | Very low on desktop | **Not viable** for GUI Wayland apps |
| **2. "Freeze" in hidden KWin workspace (`SIGSTOP` + hide)** | Yes (exact live tabs/scroll/state!) | **Yes — works for almost everything** | Medium-High (watch audio/network timeouts) | **Best true "suspend & wake" option!** |
| **3. Per-app session snapshots + isolated profiles** | Tabs/CWDs/files saved to disk, zero RAM used | Needs adapters (Firefox profiles, Concourse IPC, VS Code workspaces) | **Very high** | **Best long-term for pinned workspaces & splits** |

---

## Recommended Hybrid Architecture

### Phase 1 — **Workspace / Split-Pair Snapshots (Pure, Bulletproof)**
Save a JSON snapshot in `~/.config/concourse/workspace-pins.json`:
```json
{
  "id": "research-split",
  "name": "research",
  "kind": "split",
  "ratio": 0.42,
  "left":  { "app": "firefox", "profile": "pin-research", "urls": ["..."] },
  "right": { "app": "manifest", "file": "~/notes/research.md" }
}
```
- **Concourse native apps** (`index`, `tunnel`, `manifest`, `lens`, `pulse`, `chronos`) support exact state restore natively (tabs, cwd, open file, playlist position).
- **Firefox / Chromium** use isolated `--no-remote -profile ~/.config/concourse/pin-profiles/<id>` so pinned instances never collide with your main browsing session — closing saves `sessionstore.jsonlz4` and reopening restores every single tab verbatim!
- **Split pairs** call `KWinBridge.SplitPair(leftId, rightId, ratio)` right after both windows spawn.

### Phase 2 — **"Park / Unpark" True Live Suspend (Optional Toggle)**
For apps that don't expose clean session APIs (games, PDF readers, arbitrary Electron apps):
1. Move the window to a hidden KWin virtual desktop (e.g. `parked`) and set `skipTaskbar = true`, `skipSwitcher = true` — **gone from taskbar, Panorama, and Alt+Tab**, instant wake!
2. Optional `SIGSTOP` after parking to drop CPU usage to 0% (with a safety whitelist excluding PipeWire/DBus-heavy apps or auto-mute before freezing).
3. Clicking the pin moves it back to the active plane, clears `skipTaskbar`, sends `SIGCONT`, and focuses/splits it.

---

## Gotchas to Watch Out For
- **RAM vs Disk:** Parking keeps RAM allocated (fine with 16–32 GB RAM, can warn above threshold). Profile snapshots free 100% of RAM at the cost of a ~1s relaunch.
- **Browser file locks:** Two Firefox processes cannot share one profile dir; isolated pin profiles solve this completely.
- **Network timeouts:** `SIGSTOP`ped sockets may disconnect chat/SSH sessions when woken — profile/snapshot mode handles `ssh`/web apps more gracefully.
- **Auth/cookies:** Isolated Firefox profiles start logged out unless you clone cookies/session once when pinning (with a clear privacy notice).
- **Clean exit:** On logout/reboot, parked apps should either gracefully unpark/save or warn before closing.

---

## Suggested UX
- Right-click any card in **Panorama** → **`pin state to deck`** (single app) or **`pin this split`** (both visible apps + exact ratio).
- Pinned tiles display a subtle **`parked`** / **`snapshot`** badge in the corner; **middle-click** removes/closes the saved state.
