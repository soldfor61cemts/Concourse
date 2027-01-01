#!/usr/bin/env python3
"""Concourse Global AppMenu Registrar (com.canonical.AppMenu.Registrar).

Lets Qt/KDE (and other dbusmenu-capable) apps automatically surrender their
in-window "File Edit View..." menu bar and hand the complete live menu tree
to SsdTitleBar.qml's 264px Metro left side menu!

Also exposes org.concourse.AppMenu on the session bus for PID-keyed lookup,
submenu browsing, and item activation (zero polling, auto-cleans closed apps).
"""

from __future__ import annotations

from pathlib import Path
import json
import sys
import dbus
import dbus.mainloop.glib
import dbus.service
from gi.repository import GLib


def _comm_for_pid(pid: int) -> str:
    if pid <= 0:
        return ""
    try:
        return Path(f"/proc/{pid}/comm").read_text(encoding="utf-8", errors="ignore").strip().lower()
    except OSError:
        return ""


def _clean_label(raw: str) -> str:
    # Strip mnemonic underscores ("_File" -> "File", "&&" -> "&", "&File" -> "File")
    s = str(raw or "").replace("__", "\x00").replace("_", "").replace("\x00", "_")
    s = s.replace("&&", "\x01").replace("&", "").replace("\x01", "&")
    return s.strip()


def _parse_layout_children(layout) -> list[dict]:
    """Convert com.canonical.dbusmenu GetLayout tuple into clean JSON dicts."""
    items: list[dict] = []
    if not layout or len(layout) < 3:
        return items
    for child in layout[2]:
        try:
            cid = int(child[0])
            props = child[1] if len(child) > 1 else {}
            grand = child[2] if len(child) > 2 else []
        except Exception:
            continue
        visible = bool(props.get("visible", True))
        if not visible:
            continue
        itype = str(props.get("type", "standard"))
        if itype == "separator":
            items.append({"id": cid, "type": "separator"})
            continue
        label = _clean_label(props.get("label", ""))
        if not label:
            continue
        enabled = bool(props.get("enabled", True))
        has_sub = str(props.get("children-display", "")) == "submenu" or len(grand) > 0
        toggle_type = str(props.get("toggle-type", ""))
        toggle_state = int(props.get("toggle-state", -1)) if "toggle-state" in props else -1
        items.append({
            "id": cid,
            "type": "item",
            "label": label,
            "enabled": enabled,
            "hasSubmenu": has_sub,
            "toggleType": toggle_type,
            "checked": toggle_state == 1,
        })
    return items


class AppMenuRegistrar(dbus.service.Object):
    def __init__(self, bus: dbus.SessionBus) -> None:
        self.bus = bus
        self.dbus_iface = dbus.Interface(
            bus.get_object("org.freedesktop.DBus", "/org/freedesktop/DBus"),
            "org.freedesktop.DBus",
        )
        # wid -> (sender, path, pid, comm)
        self.windows: dict[int, tuple[str, str, int, str]] = {}
        # pid -> (sender, path, wid, comm)
        self.by_pid: dict[int, tuple[str, str, int, str]] = {}
        # comm -> (sender, path, wid, pid)  (critical for Niri xwayland-satellite where window.pid is satellite's PID!)
        self.by_comm: dict[str, tuple[str, str, int, int]] = {}

        self._bus_names = [
            dbus.service.BusName("com.canonical.AppMenu.Registrar", bus),
            dbus.service.BusName("org.concourse.AppMenu", bus),
        ]
        super().__init__(bus, "/com/canonical/AppMenu/Registrar")

        bus.add_signal_receiver(
            self._on_name_owner_changed,
            dbus_interface="org.freedesktop.DBus",
            signal_name="NameOwnerChanged",
        )

    def _on_name_owner_changed(self, name: str, old_owner: str, new_owner: str) -> None:
        if old_owner and not new_owner:
            dead_wids = [w for w, (s, _p, _pid, _c) in self.windows.items() if s == old_owner]
            for w in dead_wids:
                _s, _p, pid, comm = self.windows.pop(w)
                cur = self.by_pid.get(pid)
                if cur and cur[2] == w:
                    self.by_pid.pop(pid, None)
                cur_c = self.by_comm.get(comm)
                if cur_c and cur_c[2] == w:
                    self.by_comm.pop(comm, None)

    def _resolve(self, pid: int, app_name: str = "") -> tuple[str, str] | None:
        info = self.by_pid.get(int(pid))
        if info:
            return (info[0], info[1])
        key = str(app_name or "").strip().lower()
        if key:
            info_c = self.by_comm.get(key)
            if info_c:
                return (info_c[0], info_c[1])
            for comm, val in self.by_comm.items():
                if comm == key or key in comm or comm in key:
                    return (val[0], val[1])
        return None

    def _pid_for_sender(self, sender: str) -> int:
        try:
            return int(self.dbus_iface.GetConnectionUnixProcessID(sender))
        except Exception:
            return 0

    @dbus.service.method("com.canonical.AppMenu.Registrar", in_signature="uo", out_signature="", sender_keyword="sender")
    def RegisterWindow(self, wid, path, sender=None) -> None:
        w = int(wid)
        s = str(sender or "")
        p = str(path)
        pid = self._pid_for_sender(s)
        comm = _comm_for_pid(pid)
        self.windows[w] = (s, p, pid, comm)
        if pid > 0:
            self.by_pid[pid] = (s, p, w, comm)
        if comm:
            self.by_comm[comm] = (s, p, w, pid)

    @dbus.service.method("com.canonical.AppMenu.Registrar", in_signature="u", out_signature="")
    def UnregisterWindow(self, wid) -> None:
        w = int(wid)
        info = self.windows.pop(w, None)
        if info:
            _s, _p, pid, comm = info
            cur = self.by_pid.get(pid)
            if cur and cur[2] == w:
                self.by_pid.pop(pid, None)
            cur_c = self.by_comm.get(comm)
            if cur_c and cur_c[2] == w:
                self.by_comm.pop(comm, None)

    @dbus.service.method("com.canonical.AppMenu.Registrar", in_signature="u", out_signature="so")
    def GetMenuForWindow(self, wid):
        info = self.windows.get(int(wid))
        if not info:
            return ("", dbus.ObjectPath("/"))
        return (info[0], dbus.ObjectPath(info[1]))

    @dbus.service.method("org.concourse.AppMenu", in_signature="usi", out_signature="s")
    def GetMenuForApp(self, pid, app_name, parent_id) -> str:
        resolved = self._resolve(int(pid), str(app_name))
        if not resolved:
            return json.dumps({"found": False, "items": []})
        sender, path = resolved
        parent = int(parent_id)
        try:
            obj = self.bus.get_object(sender, path)
            iface = dbus.Interface(obj, "com.canonical.dbusmenu")
            if parent != 0:
                try:
                    iface.AboutToShow(parent)
                except Exception:
                    pass
            _rev, layout = iface.GetLayout(
                parent,
                1,
                dbus.Array(["label", "type", "enabled", "visible", "children-display", "toggle-type", "toggle-state"], signature="s"),
            )
            items = _parse_layout_children(layout)
            return json.dumps({"found": True, "sender": sender, "path": path, "items": items})
        except Exception as exc:
            return json.dumps({"found": False, "error": str(exc), "items": []})

    @dbus.service.method("org.concourse.AppMenu", in_signature="usi", out_signature="b")
    def ActivateItemForApp(self, pid, app_name, item_id) -> bool:
        resolved = self._resolve(int(pid), str(app_name))
        if not resolved:
            return False
        sender, path = resolved
        try:
            obj = self.bus.get_object(sender, path)
            iface = dbus.Interface(obj, "com.canonical.dbusmenu")
            iface.Event(int(item_id), "clicked", dbus.String("", variant_level=1), dbus.UInt32(0))
            return True
        except Exception:
            return False

    @dbus.service.method("org.concourse.AppMenu", in_signature="ui", out_signature="s")
    def GetMenuJson(self, pid, parent_id) -> str:
        return self.GetMenuForApp(pid, "", parent_id)

    @dbus.service.method("org.concourse.AppMenu", in_signature="ui", out_signature="b")
    def ActivateItem(self, pid, item_id) -> bool:
        return self.ActivateItemForApp(pid, "", item_id)

    @dbus.service.method("org.concourse.AppMenu", in_signature="", out_signature="s")
    def DumpState(self) -> str:
        return json.dumps({
            "by_pid": {str(pid): {"sender": s, "path": p, "wid": w, "comm": c} for pid, (s, p, w, c) in self.by_pid.items()},
            "by_comm": {c: {"sender": s, "path": p, "wid": w, "pid": pid} for c, (s, p, w, pid) in self.by_comm.items()},
        })


def main() -> int:
    dbus.mainloop.glib.DBusGMainLoop(set_as_default=True)
    bus = dbus.SessionBus()
    AppMenuRegistrar(bus)
    loop = GLib.MainLoop()
    try:
        loop.run()
    except KeyboardInterrupt:
        return 0
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
