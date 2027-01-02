#!/usr/bin/env python3
"""
Concourse xdg-desktop-portal FileChooser backend.
Thin D-Bus protocol shim: routes OpenFile / SaveFile requests straight to the native
Quickshell layer-shell dialog host (ShellDialogHost.qml) over IPC so prompts are instant,
immune to KWin auto-maximize rules, and share live Theme/Motion tokens with the shell.
Falls back cleanly to org.freedesktop.impl.portal.desktop.kde if Quickshell is unavailable.
"""
import json
import os
import subprocess
import sys
import threading
import time
import uuid
from pathlib import Path

import dbus
import dbus.mainloop.glib
import dbus.service
from gi.repository import GLib

BUS_NAME = "org.freedesktop.impl.portal.desktop.concourse"
OBJ_PATH = "/org/freedesktop/portal/desktop"
IFACE = "org.freedesktop.impl.portal.FileChooser"

SCRIPT_DIR = Path(__file__).resolve().parent
SHELL_DIR = Path(os.environ.get("CONCOURSE_SHELL") or (SCRIPT_DIR.parent / "shell"))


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


def _build_start_path(mode: str, options: dict) -> tuple[str, str]:
    if mode == "save":
        cf = _decode_ay(options.get("current_file"))
        if cf:
            p = Path(cf)
            return str(p.parent), p.name
        folder = _decode_ay(options.get("current_folder")) or str(Path.home())
        name = str(options.get("current_name") or "")
        return folder, name
    folder = _decode_ay(options.get("current_folder")) or str(Path.home())
    return folder, ""


def _call_shell_dialog(mode: str, start_path: str, initial_name: str, title: str, timeout: float = 300.0) -> tuple[int, str | None]:
    """Send openDialog request to Quickshell ShellDialogHost over IPC and await atomic reply file.
    Returns:
      (0, path) on accept
      (1, None) on user cancel
      (2, None) if shell IPC failed (triggers KDE fallback)
    """
    req_id = uuid.uuid4().hex[:16]
    resp_path = Path(f"/tmp/concourse-dialog-{req_id}.json")
    if resp_path.exists():
        resp_path.unlink(missing_ok=True)

    payload = json.dumps({
        "mode": mode,
        "start_path": start_path,
        "initial_name": initial_name,
        "title": title,
    })

    try:
        res = subprocess.run(
            ["quickshell", "-p", str(SHELL_DIR), "ipc", "call", "metro", "openDialog", req_id, payload],
            capture_output=True,
            text=True,
            timeout=5,
        )
        if res.returncode != 0:
            sys.stderr.write(f"[concourse-file-portal] shell IPC failed ({res.returncode}): {res.stderr}\n")
            return (2, None)
    except Exception as exc:
        sys.stderr.write(f"[concourse-file-portal] shell IPC error: {exc}\n")
        return (2, None)

    deadline = time.monotonic() + timeout
    try:
        while time.monotonic() < deadline:
            if resp_path.is_file():
                try:
                    data = json.loads(resp_path.read_text(encoding="utf-8"))
                except Exception:
                    return (2, None)
                status = str(data.get("status") or "cancel")
                if status == "ok":
                    val = str(data.get("value") or "").strip()
                    return (0, val) if val else (1, None)
                if status == "cancel":
                    return (1, None)
                return (2, None)
            time.sleep(0.05)
        return (1, None)
    finally:
        try:
            resp_path.unlink(missing_ok=True)
        except Exception:
            pass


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
        start_path, initial_name = _build_start_path(mode, dict(options or {}))
        clean_title = str(title or ("save as" if mode == "save" else ("select folder" if mode == "folder" else "open"))).lower()

        def worker():
            rc, path = _call_shell_dialog(mode, start_path, initial_name, clean_title)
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
