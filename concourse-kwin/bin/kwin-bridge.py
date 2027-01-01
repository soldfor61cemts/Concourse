#!/usr/bin/env python3
"""Concourse KWin 6 Bridge DBus Service (org.concourse.KWinBridge).

- Receives live event-driven JSON window snapshots pushed by KWin JS (`concourse-bridge`).
- Executes exact zero-workaround KWin 6 window actions (focus, maximize, minimize, close,
  exact frameGeometry split tiling, virtual desktop switch) via `org.kde.kwin.Scripting`.
- Captures window previews for Panorama cards cleanly via `org.kde.KWin.ScreenShot2` when available.
"""

from __future__ import annotations

import json
import os
import subprocess
import tempfile
import threading
from http.server import BaseHTTPRequestHandler, HTTPServer
from pathlib import Path

import dbus
import dbus.mainloop.glib
import dbus.service
from gi.repository import GLib

PREVIEW_DIR = Path("/tmp/concourse-previews")
STATE_PATH = Path("/tmp/concourse-kwin-state.json")


def _js_str(val: str) -> str:
    return json.dumps(str(val))


class KWinBridge(dbus.service.Object):
    def __init__(self, bus: dbus.SessionBus) -> None:
        self.bus = bus
        self._lock = threading.Lock()
        self._seq = 0
        self._desk_minimized_ids: list[str] = []
        self._desk_last_active_id: str = ""
        self._state: dict = {
            "activeWorkspace": 1,
            "desktopCount": 3,
            "activeId": "",
            "mru": [],
            "area": {"x": 0, "y": 0, "width": 1920, "height": 1080},
            "windows": [],
        }
        self._bus_name = dbus.service.BusName(
            "org.concourse.KWinBridge",
            bus,
            allow_replacement=True,
            replace_existing=True,
        )
        super().__init__(bus, "/Bridge")
        self._write_state()

    def _write_state(self) -> None:
        try:
            tmp = STATE_PATH.with_suffix(".tmp")
            tmp.write_text(json.dumps(self._state), encoding="utf-8")
            tmp.replace(STATE_PATH)
        except Exception:
            pass

    def _run_kwin_js(self, code: str) -> bool:
        """Load, run, and unload a one-shot KWin 6 JS snippet via org.kde.kwin.Scripting."""
        with self._lock:
            self._seq += 1
            plugin_name = f"concourse_cmd_{os.getpid()}_{self._seq}"
        tmp_path = ""
        try:
            fd, tmp_path = tempfile.mkstemp(prefix="concourse-kwin-", suffix=".js")
            with os.fdopen(fd, "w", encoding="utf-8") as fh:
                fh.write(code)
            scripting = dbus.Interface(
                self.bus.get_object("org.kde.KWin", "/Scripting"),
                "org.kde.kwin.Scripting",
            )
            sid = int(scripting.loadScript(tmp_path, plugin_name, signature="ss"))
            if sid < 0:
                print(f"[kwin-bridge] loadScript returned {sid} for {plugin_name}", flush=True)
                return False
            script_obj = self.bus.get_object("org.kde.KWin", f"/Scripting/Script{sid}")
            script_iface = dbus.Interface(script_obj, "org.kde.kwin.Script")
            script_iface.run()
            scripting.unloadScript(plugin_name, signature="s")
            return True
        except Exception as exc:
            print(f"[kwin-bridge] _run_kwin_js error: {exc}", flush=True)
            return False
        finally:
            if tmp_path:
                try:
                    os.unlink(tmp_path)
                except OSError:
                    pass

    @dbus.service.signal("org.concourse.KWinBridge", signature="s")
    def StateChanged(self, payload: str) -> None:
        pass

    @dbus.service.method("org.concourse.KWinBridge", in_signature="s", out_signature="")
    def PushState(self, payload: str) -> None:
        try:
            data = json.loads(payload)
            if isinstance(data, dict):
                self._state = data
                self._write_state()
                self.StateChanged(payload)
        except Exception:
            pass

    @dbus.service.method("org.concourse.KWinBridge", in_signature="", out_signature="s")
    def GetState(self) -> str:
        return json.dumps(self._state)

    @dbus.service.method("org.concourse.KWinBridge", in_signature="", out_signature="b")
    def Refresh(self) -> bool:
        code = """
        (function() {
            var wins = workspace.windowList ? workspace.windowList() : [];
            var active = workspace.activeWindow;
            var activeId = active ? String(active.internalId) : "";
            var out = [];
            for (var i = 0; i < wins.length; i++) {
                var w = wins[i];
                if (!w || !w.normalWindow) continue;
                var rc = (w.resourceClass || "").toString().toLowerCase();
                if (rc === "quickshell" || rc === "plasmashell" || rc === "kwin_wayland") continue;
                var d = 1;
                var list = workspace.desktops || [];
                if (w.desktops && w.desktops.length > 0) {
                    for (var k = 0; k < list.length; k++) {
                        if (list[k] === w.desktops[0]) { d = k + 1; break; }
                    }
                }
                var g = w.frameGeometry || { x: 0, y: 0, width: 0, height: 0 };
                out.push({
                    id: String(w.internalId),
                    title: String(w.caption || w.resourceClass || "window"),
                    appId: String(w.resourceClass || w.resourceName || "app"),
                    pid: Number(w.pid || 0),
                    plane: d,
                    focused: String(w.internalId) === activeId,
                    minimized: Boolean(w.minimized),
                    maximized: (w.maximizeMode === 3),
                    isFloating: Boolean(w.dialog || w.utility || w.splash || w.toolbar),
                    x: Math.round(g.x), y: Math.round(g.y),
                    width: Math.round(g.width), height: Math.round(g.height)
                });
            }
            var cur = 1;
            var dl = workspace.desktops || [];
            for (var j = 0; j < dl.length; j++) if (dl[j] === workspace.currentDesktop) cur = j + 1;
            var area = workspace.clientArea(2, workspace.activeScreen, workspace.currentDesktop);
            callDBus("org.concourse.KWinBridge", "/Bridge", "org.concourse.KWinBridge", "PushState", JSON.stringify({
                activeWorkspace: cur,
                desktopCount: dl.length || 3,
                activeId: activeId,
                mru: [],
                area: { x: Math.round(area.x), y: Math.round(area.y), width: Math.round(area.width), height: Math.round(area.height) },
                windows: out
            }));
        })();
        """
        return self._run_kwin_js(code)

    @dbus.service.method("org.concourse.KWinBridge", in_signature="s", out_signature="b")
    def FocusWindow(self, win_id: str) -> bool:
        code = f"""
        (function() {{
            var target = {_js_str(win_id)};
            var wins = workspace.windowList();
            for (var i = 0; i < wins.length; i++) {{
                if (String(wins[i].internalId) === target) {{
                    var w = wins[i];
                    if (w.minimized) w.minimized = false;
                    if (w.desktops && w.desktops.length > 0 && w.desktops.indexOf(workspace.currentDesktop) === -1) {{
                        workspace.currentDesktop = w.desktops[0];
                    }}
                    workspace.activeWindow = w;
                    break;
                }}
            }}
        }})();
        """
        return self._run_kwin_js(code)

    @dbus.service.method("org.concourse.KWinBridge", in_signature="s", out_signature="b")
    def FocusAndMaximize(self, win_id: str) -> bool:
        code = f"""
        (function() {{
            var target = {_js_str(win_id)};
            var wins = workspace.windowList();
            for (var i = 0; i < wins.length; i++) {{
                if (String(wins[i].internalId) === target) {{
                    var w = wins[i];
                    if (w.minimized) w.minimized = false;
                    w.setMaximize(true, true);
                    workspace.activeWindow = w;
                    break;
                }}
            }}
        }})();
        """
        return self._run_kwin_js(code)

    @dbus.service.method("org.concourse.KWinBridge", in_signature="s", out_signature="b")
    def MinimizeWindow(self, win_id: str) -> bool:
        code = f"""
        (function() {{
            var target = {_js_str(win_id)};
            var wins = workspace.windowList();
            for (var i = 0; i < wins.length; i++) {{
                if (String(wins[i].internalId) === target) {{
                    wins[i].minimized = true;
                    break;
                }}
            }}
        }})();
        """
        return self._run_kwin_js(code)

    @dbus.service.method("org.concourse.KWinBridge", in_signature="", out_signature="b")
    def MinimizeAll(self) -> bool:
        """Remember all currently visible managed windows and minimize them to show Desktop."""
        wins = self._state.get("windows", []) if isinstance(self._state, dict) else []
        vis = [str(w["id"]) for w in wins if not w.get("minimized")]
        if vis:
            self._desk_minimized_ids = vis
            self._desk_last_active_id = str(self._state.get("activeId", ""))
        code = """
        (function() {
            var wins = workspace.windowList ? workspace.windowList() : [];
            for (var i = 0; i < wins.length; i++) {
                var w = wins[i];
                if (!w || !w.normalWindow) continue;
                var rc = (w.resourceClass || "").toString().toLowerCase();
                if (rc === "quickshell" || rc === "plasmashell" || rc === "kwin_wayland") continue;
                if (!w.minimized) w.minimized = true;
            }
        })();
        """
        return self._run_kwin_js(code)

    @dbus.service.method("org.concourse.KWinBridge", in_signature="", out_signature="b")
    def RestoreMinimized(self) -> bool:
        """Restore the windows minimized by the previous Win+D MinimizeAll call."""
        ids = list(self._desk_minimized_ids)
        last_id = self._desk_last_active_id
        self._desk_minimized_ids = []
        self._desk_last_active_id = ""
        if not ids:
            return False
        code = f"""
        (function() {{
            var targetIds = {json.dumps(ids)};
            var lastId = {_js_str(last_id)};
            var wins = workspace.windowList ? workspace.windowList() : [];
            var foc = null;
            for (var i = 0; i < wins.length; i++) {{
                var w = wins[i];
                var wid = String(w.internalId);
                if (targetIds.indexOf(wid) !== -1) {{
                    w.minimized = false;
                    if (wid === lastId) foc = w;
                }}
            }}
            if (foc) workspace.activeWindow = foc;
        }})();
        """
        return self._run_kwin_js(code)

    @dbus.service.method("org.concourse.KWinBridge", in_signature="s", out_signature="b")
    def CloseWindow(self, win_id: str) -> bool:
        code = f"""
        (function() {{
            var target = {_js_str(win_id)};
            var wins = workspace.windowList();
            for (var i = 0; i < wins.length; i++) {{
                if (String(wins[i].internalId) === target) {{
                    wins[i].closeWindow();
                    break;
                }}
            }}
        }})();
        """
        return self._run_kwin_js(code)

    @dbus.service.method("org.concourse.KWinBridge", in_signature="ssd", out_signature="b")
    def SplitPair(self, left_id: str, right_id: str, left_ratio: float) -> bool:
        ratio = max(0.22, min(0.78, float(left_ratio)))
        code = f"""
        (function() {{
            var lId = {_js_str(left_id)};
            var rId = {_js_str(right_id)};
            var ratio = {ratio:.4f};
            var lWin = null, rWin = null;
            var wins = workspace.windowList();
            for (var i = 0; i < wins.length; i++) {{
                var wid = String(wins[i].internalId);
                if (wid === lId) lWin = wins[i];
                else if (wid === rId) rWin = wins[i];
            }}
            if (!lWin || !rWin) return;
            var area = workspace.clientArea(2, workspace.activeScreen, workspace.currentDesktop);
            var lw = Math.round(area.width * ratio);
            var rw = Math.round(area.width - lw);
            lWin.minimized = false;
            rWin.minimized = false;
            lWin.setMaximize(false, false);
            rWin.setMaximize(false, false);
            lWin.frameGeometry = {{ x: area.x, y: area.y, width: lw, height: area.height }};
            rWin.frameGeometry = {{ x: area.x + lw, y: area.y, width: rw, height: area.height }};
            workspace.activeWindow = lWin;
        }})();
        """
        return self._run_kwin_js(code)

    @dbus.service.method("org.concourse.KWinBridge", in_signature="i", out_signature="b")
    def SetDesktop(self, idx: int) -> bool:
        code = f"""
        (function() {{
            var list = workspace.desktops || [];
            var i = Math.max(0, Math.min({int(idx)} - 1, list.length - 1));
            if (list[i]) workspace.currentDesktop = list[i];
        }})();
        """
        return self._run_kwin_js(code)

    @dbus.service.method("org.concourse.KWinBridge", in_signature="s", out_signature="b")
    def ShellAction(self, action: str) -> bool:
        act = str(action or "").strip()
        shell_dir = os.environ.get("CONCOURSE_SHELL") or str(Path(__file__).resolve().parents[1] / "shell")
        try:
            if act == "screenshot":
                script = str(Path(__file__).resolve().parent / "screenshot.sh")
                subprocess.Popen(
                    ["bash", script, "full"],
                    stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                    start_new_session=True, close_fds=True,
                )
                return True
            if act == "screenshotRegion":
                script = str(Path(__file__).resolve().parent / "screenshot.sh")
                subprocess.Popen(
                    ["bash", script, "region"],
                    stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                    start_new_session=True, close_fds=True,
                )
                return True
            allowed = {
                "toggleDeck", "toggleDesktop", "toggleSearch", "toggleCheatSheet", "superTap", "openClipboard",
                "toggleTasks", "quickAltTab", "releaseAltTab",
                "toggleAppMenu", "toggleTaskbar", "toggleQuickSettings", "toggleActionCenter",
                "volumeUp", "volumeDown", "volumeMute",
                "brightnessUp", "brightnessDown", "toggleAirplane",
                "openTunnel", "openIndex", "openManifest", "openLens",
                "openPulse", "openChronos", "openControl",
            }
            if act not in allowed:
                return False
            subprocess.Popen(
                ["quickshell", "-p", shell_dir, "ipc", "call", "metro", act],
                stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                start_new_session=True, close_fds=True,
            )
            return True
        except Exception:
            return False

    @dbus.service.method("org.concourse.KWinBridge", in_signature="s", out_signature="b")
    def CapturePreview(self, win_id: str) -> bool:
        """Capture window preview via KWin ScreenShot2 DBus API (non-blocking best-effort)."""
        try:
            PREVIEW_DIR.mkdir(parents=True, exist_ok=True)
            out_file = PREVIEW_DIR / f"win-{win_id.replace('{', '').replace('}', '')}.png"
            # ScreenShot2 requires a privileged desktop or authorized pipe; invoke via helper thread
            threading.Thread(target=self._capture_screenshot2, args=(win_id, out_file), daemon=True).start()
            return True
        except Exception:
            return False

    def _capture_screenshot2(self, win_id: str, out_file: Path) -> None:
        try:
            from PIL import Image  # optional; skips silently if unavailable
            r_fd, w_fd = os.pipe()
            iface = dbus.Interface(
                self.bus.get_object("org.kde.KWin", "/org/kde/KWin/ScreenShot2"),
                "org.kde.KWin.ScreenShot2",
            )
            meta = iface.CaptureWindow(
                str(win_id),
                dbus.Dictionary({"include-cursor": dbus.Boolean(False)}, signature="sv"),
                dbus.types.UnixFd(w_fd),
            )
            os.close(w_fd)
            chunks = []
            while True:
                buf = os.read(r_fd, 65536)
                if not buf:
                    break
                chunks.append(buf)
            os.close(r_fd)
            raw = b"".join(chunks)
            w = int(meta.get("width", 0))
            h = int(meta.get("height", 0))
            stride = int(meta.get("stride", w * 4))
            qfmt = int(meta.get("format", 18))
            # Qt6 QImage::Format: 17=RGBX8888, 18=RGBA8888_Premultiplied, 19=RGBA8888
            # 4=RGB32, 5=ARGB32, 6=ARGB32_Premultiplied -> BGRA byte order on little-endian
            raw_mode = "RGBA" if qfmt in (17, 18, 19, 20) else "BGRA"
            if w > 0 and h > 0 and len(raw) >= stride * h:
                img = Image.frombytes("RGBA", (w, h), raw, "raw", raw_mode, stride, 1)
                if qfmt in (4, 17):
                    # Convert RGBX / RGB32 opaque alpha cleanly
                    img = img.convert("RGB")
                img.thumbnail((960, 600))
                tmp_file = out_file.with_suffix(".tmp.png")
                img.save(str(tmp_file), "PNG")
                tmp_file.replace(out_file)
        except Exception:
            pass


def _start_title_trigger_server(bridge: KWinBridge) -> None:
    """Tiny loopback-only trigger so Aurorae QML title clicks open AppMenuDrawer."""
    class Handler(BaseHTTPRequestHandler):
        def do_GET(self) -> None:
            if self.path == "/toggleAppMenu":
                bridge.ShellAction("toggleAppMenu")
                self.send_response(200)
                self.end_headers()
                self.wfile.write(b"ok")
            else:
                self.send_response(404)
                self.end_headers()

        def log_message(self, _fmt, *_args) -> None:
            pass

    try:
        srv = HTTPServer(("127.0.0.1", 47891), Handler)
        threading.Thread(target=srv.serve_forever, daemon=True).start()
    except OSError:
        pass


def main() -> int:
    dbus.mainloop.glib.DBusGMainLoop(set_as_default=True)
    bus = dbus.SessionBus()
    bridge = KWinBridge(bus)
    _start_title_trigger_server(bridge)
    loop = GLib.MainLoop()
    try:
        loop.run()
    except KeyboardInterrupt:
        return 0
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
