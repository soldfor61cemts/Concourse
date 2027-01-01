#!/usr/bin/env python3
"""Clear colliding KDE app/window shortcuts LIVE via org.kde.KGlobalAccel and
ensure Concourse's KWin bridge script shortcuts are active immediately.

Safe to run inside a live Concourse KWin session — does NOT touch quickshell
or regular KDE Plasma configs (~/.config/).
"""

from __future__ import annotations

import os
import sys
from pathlib import Path

import dbus

STRIP_COMPONENTS = {
    "org.kde.dolphin.desktop",
    "org.kde.konsole.desktop",
    "org.kde.spectacle.desktop",
    "systemsettings.desktop",
    "org.kde.krunner.desktop",
    "org.kde.kcalc.desktop",
    "org.kde.kwrite.desktop",
    "org.kde.plasma-systemmonitor.desktop",
    "nb-launcher",
    "nb-launcher-2.desktop",
}

STRIP_KMIX_ACTIONS = {
    "increase_volume",
    "decrease_volume",
    "increase_volume_small",
    "decrease_volume_small",
    "mute",
}

STRIP_KWIN_ACTIONS = {
    "Show Desktop",
    "Overview",
    "Cycle Overview",
    "Cycle Overview Opposite",
    "Grid View",
    "Edit Tiles",
    "Walk Through Windows",
    "Walk Through Windows (Reverse)",
    "Walk Through Windows of Current Application",
    "Walk Through Windows of Current Application (Reverse)",
    "Window Quick Tile Left",
    "Window Quick Tile Right",
    "Window Quick Tile Top",
    "Window Quick Tile Bottom",
    "Window Maximize",
    "Window Minimize",
    "Window Restore",
    "Window Operations Menu",
    "MoveMouseToCenter",
    "MoveMouseToFocus",
    "Switch to Desktop 1",
    "Switch to Desktop 2",
    "Switch to Desktop 3",
    "Switch to Desktop 4",
    "Switch Window Left",
    "Switch Window Right",
    "Switch Window Up",
    "Switch Window Down",
    "view_zoom_in",
    "view_zoom_out",
    "view_actual_size",
}


def main() -> int:
    bus = dbus.SessionBus()
    ga = dbus.Interface(bus.get_object("org.kde.kglobalaccel", "/kglobalaccel"), "org.kde.KGlobalAccel")

    # 1) Unbind all colliding/default KDE app & KWin shortcuts LIVE in memory
    cleared = 0
    for path in ga.allComponents():
        comp = dbus.Interface(bus.get_object("org.kde.kglobalaccel", path), "org.kde.kglobalaccel.Component")
        for info in comp.allShortcutInfos():
            action_name, friendly, comp_name, comp_friendly, ctx, ctx_friendly, keys, _def_keys = info
            cn = str(comp_name)
            an = str(action_name)
            if not keys:
                continue
            should_clear = (
                cn in STRIP_COMPONENTS
                or (cn == "plasmashell" and an == "activate application launcher")
                or (cn == "kwin" and an in STRIP_KWIN_ACTIONS)
                or (cn == "kmix" and an in STRIP_KMIX_ACTIONS)
            )
            if should_clear:
                action_id = dbus.Array([cn, an, str(comp_friendly), str(friendly)], signature="s")
                try:
                    ga.setForeignShortcut(action_id, dbus.Array([], signature="i"))
                    cleared += 1
                except Exception as exc:
                    print(f"[apply-shortcuts] failed to clear {cn}::{an}: {exc}", file=sys.stderr)

    # Also ensure Concourse actions are updated cleanly with their exact Qt key codes
    # (in case kglobalaccel remembered older bindings)
    print(f"[apply-shortcuts] cleared {cleared} colliding KDE shortcut(s)")

    # 2) Reload concourse-bridge KWin script so new registerShortcut(...) bindings register right now
    script_path = str(Path.home() / ".local" / "share" / "kwin" / "scripts" / "concourse-bridge" / "contents" / "code" / "main.js")
    if os.path.exists(script_path):
        scripting = dbus.Interface(bus.get_object("org.kde.KWin", "/Scripting"), "org.kde.kwin.Scripting")
        try:
            scripting.unloadScript("concourse-bridge", signature="s")
        except Exception:
            pass
        sid = int(scripting.loadScript(script_path, "concourse-bridge", signature="ss"))
        if sid >= 0:
            s_iface = dbus.Interface(bus.get_object("org.kde.KWin", f"/Scripting/Script{sid}"), "org.kde.kwin.Script")
            s_iface.run()
            print(f"[apply-shortcuts] reloaded concourse-bridge (script id {sid})")
        else:
            print(f"[apply-shortcuts] loadScript returned {sid}", file=sys.stderr)

    # 3) Explicitly verify / bind Concourse shortcuts that might have been left unbound on reload
    # Qt::Key / Modifier constants: Meta=0x10000000, Ctrl=0x04000000, Alt=0x08000000, Shift=0x02000000
    META = 0x10000000
    CTRL = 0x04000000
    ALT = 0x08000000
    SHIFT = 0x02000000
    KEY_TAB = 0x01000001
    KEY_RETURN = 0x01000004
    KEY_PRINT = 0x01000009
    KEY_SPACE = 0x20

    desired = {
        "ConcourseDeck": ("Concourse: Toggle Deck", [META | ord("D")]),
        "ConcourseTaskbar": ("Concourse: Toggle Taskbar", [META | ord("B")]),
        "ConcourseQuickSettings": ("Concourse: Quick Settings", [META | ord("A")]),
        "ConcourseAppMenu": ("Concourse: App Menu Drawer", [META | ord("M")]),
        "ConcourseSearch": ("Concourse: Global Search", [META | KEY_SPACE]),
        "ConcourseSearchAlt": ("Concourse: Global Search (Alt)", [CTRL | ALT | KEY_SPACE]),
        "ConcourseCheatSheet": ("Concourse: Shortcut Cheat Sheet", [META | ord("/")]),
        "ConcourseClipboard": ("Concourse: Clipboard History", [META | ord("V")]),
        "ConcoursePanorama": ("Concourse: Panorama Tasks", [META | KEY_TAB]),
        "ConcourseQuickAltTab": ("Concourse: Quick Alt+Tab", [ALT | KEY_TAB]),
        "ConcourseCloseWindow": ("Concourse: Close Active Window", [META | ord("Q")]),
        "ConcourseScreenshot": ("Concourse: Screenshot", [KEY_PRINT]),
        "ConcourseScreenshotAlt": ("Concourse: Screenshot (Alt)", [META | SHIFT | ord("S")]),
        "ConcourseTunnel": ("Concourse: Open Tunnel", [META | KEY_RETURN]),
        "ConcourseTunnelAlt": ("Concourse: Open Tunnel (Alt)", [CTRL | ALT | ord("T")]),
        "ConcourseIndex": ("Concourse: Open Index (Files)", [META | ord("E")]),
        "ConcourseControl": ("Concourse: Open Control (Settings)", [META | ord("I")]),
        "ConcourseManifest": ("Concourse: Open Manifest (Notes)", [META | ord("N")]),
        "ConcoursePulse": ("Concourse: Open Pulse (Music)", [META | ord("P")]),
        "ConcourseLens": ("Concourse: Open Lens (Photos)", [META | ord("G")]),
        "ConcourseChronos": ("Concourse: Open Chronos (Time)", [META | ord("C")]),
        "ConcoursePlane1": ("Concourse: Plane 01", [META | ord("1")]),
        "ConcoursePlane2": ("Concourse: Plane 02", [META | ord("2")]),
        "ConcoursePlane3": ("Concourse: Plane 03", [META | ord("3")]),
        "ConcourseVolDown": ("Concourse: Volume Down", [16777328]),
        "ConcourseVolMute": ("Concourse: Volume Mute", [16777329]),
        "ConcourseVolUp": ("Concourse: Volume Up", [16777330]),
        "ConcourseBriUp": ("Concourse: Brightness Up", [16777394]),
        "ConcourseBriDown": ("Concourse: Brightness Down", [16777395]),
    }

    for action_name, (friendly, keys) in desired.items():
        action_id = dbus.Array(["kwin", action_name, "KWin", friendly], signature="s")
        try:
            ga.setForeignShortcut(action_id, dbus.Array(keys, signature="i"))
        except Exception:
            pass

    # Print verified Concourse shortcuts
    comp_kwin = dbus.Interface(bus.get_object("org.kde.kglobalaccel", "/component/kwin"), "org.kde.kglobalaccel.Component")
    active = []
    for info in comp_kwin.allShortcutInfos():
        an, _fr, _cn, _cf, _ctx, _ctxf, keys, _dk = info
        if str(an).startswith("Concourse"):
            active.append((str(an), [int(k) for k in keys]))
    print(f"[apply-shortcuts] active Concourse shortcuts ({len(active)}):")
    for an, ks in sorted(active):
        print(f"  {an}: {ks}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
