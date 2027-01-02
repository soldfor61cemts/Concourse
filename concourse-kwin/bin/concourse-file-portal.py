#!/usr/bin/env python3
"""
Concourse xdg-desktop-portal FileChooser backend.
Exports org.freedesktop.impl.portal.FileChooser on org.freedesktop.impl.portal.desktop.concourse
and displays Concourse's flat MetroFileDialog for third-party apps (Firefox, Steam, Discord, etc.).
Falls back cleanly to org.freedesktop.impl.portal.desktop.kde if our dialog crashes.
"""
import json
import os
import subprocess
import sys
import threading
from pathlib import Path

import dbus
import dbus.mainloop.glib
import dbus.service
from gi.repository import GLib

BUS_NAME = "org.freedesktop.impl.portal.desktop.concourse"
OBJ_PATH = "/org/freedesktop/portal/desktop"
IFACE = "org.freedesktop.impl.portal.FileChooser"

SCRIPT_DIR = Path(__file__).resolve().parent
REPO_ROOT = SCRIPT_DIR.parent.parent
DIALOG_SCRIPT = REPO_ROOT / "apps" / "concourse_ui" / "dialog.py"


def _decode_ay(val) -> str:
    if val is None:
        return ""
    if isinstance(val, (bytes, bytearray)):
        raw = bytes(val)
    else:
        try:
            raw = bytes(int(b) for b in val)
        except Exception:
            return str(val)
    return raw.rstrip(b"\x00").decode("utf-8", errors="ignore")


def _build_start_path(mode: str, options: dict) -> str:
    if mode == "save":
        cf = _decode_ay(options.get("current_file"))
        if cf:
            return cf
        folder = _decode_ay(options.get("current_folder")) or str(Path.home())
        name = str(options.get("current_name") or "")
        return str(Path(folder) / name) if name else folder
    folder = _decode_ay(options.get("current_folder"))
    return folder if folder else str(Path.home())


def _run_metro_dialog(mode: str, start_path: str, title: str) -> tuple[int, str | None]:
    """Run MetroFileDialog in an isolated PyQt6 subprocess.
    Returns:
      (0, path) on accept
      (1, None) on user cancel
      (2, None) on crash/launch failure (triggers fallback)
    """
    payload = json.dumps({
        "mode": mode,
        "start_path": start_path,
        "title": title,
    })
    env = os.environ.copy()
    env.setdefault("QT_QPA_PLATFORM", "wayland;xcb")
    env["PYTHONPATH"] = str(REPO_ROOT / "apps") + (":" + env["PYTHONPATH"] if env.get("PYTHONPATH") else "")
    try:
        proc = subprocess.run(
            [sys.executable, str(DIALOG_SCRIPT), payload],
            capture_output=True,
            text=True,
            env=env,
            timeout=300,
        )
        if proc.returncode == 0:
            chosen = (proc.stdout or "").strip()
            if chosen:
                return (0, chosen)
            return (1, None)
        if proc.returncode == 1:
            return (1, None)
        sys.stderr.write(f"[concourse-file-portal] dialog crashed ({proc.returncode}): {proc.stderr}\n")
        return (2, None)
    except Exception as exc:
        sys.stderr.write(f"[concourse-file-portal] failed to run dialog: {exc}\n")
        return (2, None)


def _fallback_kde(method: str, handle, app_id, parent_window, title, options):
    try:
        bus = dbus.SessionBus()
        kde = bus.get_object("org.freedesktop.impl.portal.desktop.kde", OBJ_PATH)
        iface = dbus.Interface(kde, IFACE)
        return getattr(iface, method)(handle, app_id, parent_window, title, options, timeout=300)
    except Exception as exc:
        sys.stderr.write(f"[concourse-file-portal] KDE fallback failed: {exc}\n")
        return (dbus.UInt32(2), dbus.Dictionary({}, signature="sv"))


class ConcourseFileChooser(dbus.service.Object):
    def _handle_async(self, method: str, mode: str, handle, app_id, parent_window, title, options, reply_cb, err_cb):
        start_path = _build_start_path(mode, dict(options or {}))
        clean_title = str(title or ("save as" if mode == "save" else ("select folder" if mode == "folder" else "open"))).lower()

        def worker():
            rc, path = _run_metro_dialog(mode, start_path, clean_title)
            if rc == 0 and path:
                uri = Path(path).resolve().as_uri() if mode != "save" else Path(path).as_uri()
                res = dbus.Dictionary({"uris": dbus.Array([dbus.String(uri)], signature="s")}, signature="sv")
                GLib.idle_add(lambda: (reply_cb(dbus.UInt32(0), res), False)[1])
            elif rc == 1:
                GLib.idle_add(lambda: (reply_cb(dbus.UInt32(1), dbus.Dictionary({}, signature="sv")), False)[1])
            else:
                fb_rc, fb_res = _fallback_kde(method, handle, app_id, parent_window, title, options)
                GLib.idle_add(lambda: (reply_cb(fb_rc, fb_res), False)[1])

        threading.Thread(target=worker, daemon=True).start()

    @dbus.service.method(
        IFACE,
        in_signature="osssa{sv}",
        out_signature="ua{sv}",
        async_callbacks=("reply_cb", "err_cb"),
    )
    def OpenFile(self, handle, app_id, parent_window, title, options, reply_cb, err_cb):
        is_dir = bool((options or {}).get("directory", False))
        mode = "folder" if is_dir else "open"
        self._handle_async("OpenFile", mode, handle, app_id, parent_window, title, options, reply_cb, err_cb)

    @dbus.service.method(
        IFACE,
        in_signature="osssa{sv}",
        out_signature="ua{sv}",
        async_callbacks=("reply_cb", "err_cb"),
    )
    def SaveFile(self, handle, app_id, parent_window, title, options, reply_cb, err_cb):
        self._handle_async("SaveFile", "save", handle, app_id, parent_window, title, options, reply_cb, err_cb)


def main() -> None:
    dbus.mainloop.glib.DBusGMainLoop(set_as_default=True)
    bus = dbus.SessionBus()
    name = dbus.service.BusName(BUS_NAME, bus, do_not_queue=True)
    _svc = ConcourseFileChooser(bus, OBJ_PATH)
    _ = name
    GLib.MainLoop().run()


if __name__ == "__main__":
    main()
