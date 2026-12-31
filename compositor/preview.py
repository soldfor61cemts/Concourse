#!/usr/bin/env python3
"""Interactive visual preview client driven live by the Rust concourse-compositor IPC server."""

from __future__ import annotations

import json
import os
import socket
import subprocess
import sys
import time
from pathlib import Path

from PyQt6.QtCore import Qt, QTimer
from PyQt6.QtGui import QColor, QFont, QLinearGradient, QPainter, QPen
from PyQt6.QtWidgets import QApplication, QMainWindow, QWidget

COMP_BIN = Path(__file__).resolve().parent / "target" / "debug" / "concourse-compositor"
SOCK_PATH = "/tmp/concourse-preview.sock"
ACCENT = "#008a00"


class CompositorClient:
    def __init__(self, sock_path: str = SOCK_PATH) -> None:
        self.sock_path = sock_path
        if os.path.exists(sock_path):
            os.remove(sock_path)
        self.proc = subprocess.Popen([str(COMP_BIN), "--socket", sock_path], stderr=subprocess.DEVNULL)
        for _ in range(40):
            if os.path.exists(sock_path):
                break
            time.sleep(0.03)
        self.sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        self.sock.connect(sock_path)
        self.rfile = self.sock.makefile("r", encoding="utf-8")

    def rpc(self, payload: dict) -> dict:
        self.sock.sendall((json.dumps(payload) + "\n").encode("utf-8"))
        line = self.rfile.readline()
        return json.loads(line) if line else {}

    def close(self) -> None:
        try:
            self.sock.close()
        except OSError:
            pass
        self.proc.terminate()
        try:
            self.proc.wait(timeout=3)
        except Exception:
            self.proc.kill()
        if os.path.exists(self.sock_path):
            os.remove(self.sock_path)


class CompositorCanvas(QWidget):
    def __init__(self, client: CompositorClient, parent: QWidget | None = None) -> None:
        super().__init__(parent)
        self.client = client
        self.frames: list[dict] = []
        self.menus: dict[int, list[dict]] = {}
        self.active_plane = 1
        self.panorama: dict | None = None
        self.win_titles: dict[int, str] = {}
        self.setMinimumSize(1280, 720)
        self.setMouseTracking(True)
        self.setFocusPolicy(Qt.FocusPolicy.StrongFocus)

        self._timer = QTimer(self)
        self._timer.setInterval(16)
        self._timer.timeout.connect(self._tick)
        self._timer.start()
        self._last_snapshot = ""

    def _tick(self) -> None:
        resp = self.client.rpc({"cmd": "tick", "dt_ms": float(self._timer.interval())})
        animating = bool(resp.get("animating", False))
        new_frames = resp.get("frames") or []
        snap = json.dumps((resp.get("active_plane", 1), new_frames, self.panorama), sort_keys=True)

        # Keep polling at 16ms while Panorama is active or animating
        target_ms = 16 if (animating or (self.panorama and self.panorama.get("mode") != "off")) else 120
        if self._timer.interval() != target_ms:
            self._timer.setInterval(target_ms)

        if self.panorama and self.panorama.get("mode") != "off":
            p_resp = self.client.rpc({"cmd": "panorama_scroll", "delta_px": 0.0})
            if p_resp.get("panorama"):
                self.panorama = p_resp["panorama"]

        if snap != self._last_snapshot or animating:
            self._last_snapshot = snap
            self.frames = new_frames
            self.active_plane = resp.get("active_plane", 1)
            for f in self.frames:
                self.win_titles[f["id"]] = f["title"]
            self.update()

    def keyPressEvent(self, event) -> None:  # noqa: N802
        k = event.key()
        if k == Qt.Key.Key_P:
            self.panorama = self.client.rpc({"cmd": "panorama_enter"}).get("panorama")
            self._timer.setInterval(16)
            self.update()
        elif k == Qt.Key.Key_Tab:
            self.panorama = self.client.rpc({"cmd": "panorama_alt_tab"}).get("panorama")
            self._timer.setInterval(16)
            self.update()
        elif k in (Qt.Key.Key_Return, Qt.Key.Key_Enter, Qt.Key.Key_Space, Qt.Key.Key_Escape):
            self.client.rpc({"cmd": "panorama_release"})
            self.panorama = None
            self._timer.setInterval(16)
            self.update()
        else:
            super().keyPressEvent(event)

    def wheelEvent(self, event) -> None:  # noqa: N802
        if self.panorama and self.panorama.get("mode") != "off":
            delta = -event.angleDelta().y() * 2.2
            self.panorama = self.client.rpc({"cmd": "panorama_scroll", "delta_px": delta}).get("panorama")
            self._timer.setInterval(16)
            self.update()

    def refresh_menus(self) -> None:
        for f in self.frames:
            wid = f["id"]
            if wid not in self.menus:
                r = self.client.rpc({"cmd": "window_menu", "id": wid})
                self.menus[wid] = r.get("menu") or []

    def mousePressEvent(self, event) -> None:  # noqa: N802
        px, py = int(event.position().x()), int(event.position().y())
        for f in reversed(self.frames):
            g = f["geometry"]["outer"]
            if g["x"] <= px < g["x"] + g["width"] and g["y"] <= py < g["y"] + g["height"]:
                rel_x, rel_y = px - g["x"], py - g["y"]
                hit = self.client.rpc({"cmd": "header_hit", "id": f["id"], "x": rel_x, "y": rel_y})
                act = hit.get("header_action")
                if act == "app_name":
                    self.client.rpc({"cmd": "toggle_drawer", "id": f["id"]})
                    self._timer.setInterval(16)
                    self.refresh_menus()
                elif act == "minimize":
                    self.client.rpc({"cmd": "toggle_minimize", "id": f["id"]})
                    self._timer.setInterval(16)
                elif act == "close":
                    self.client.rpc({"cmd": "close_window", "id": f["id"]})
                    self._timer.setInterval(16)
                return

    def paintEvent(self, event) -> None:  # noqa: N802
        self.refresh_menus()
        p = QPainter(self)
        p.setRenderHint(QPainter.RenderHint.Antialiasing)

        # Atmospheric Concourse glass backdrop
        p.fillRect(self.rect(), QColor("#050a08"))
        grad = QLinearGradient(0, 0, 0, self.height())
        grad.setColorAt(0.0, QColor(0, 138, 0, 58))
        grad.setColorAt(0.55, QColor(0, 138, 0, 18))
        grad.setColorAt(1.0, QColor(0, 0, 0, 180))
        p.fillRect(self.rect(), grad)

        # If Panorama / Alt+Tab mode is active, render the horizontal WP7 Panorama strip!
        if self.panorama and self.panorama.get("mode") != "off":
            self._draw_panorama(p, self.panorama)
            p.end()
            return

        # Subtle watermark plane index
        p.setPen(QColor(255, 255, 255, 16))
        p.setFont(QFont("Noto Sans", 220, QFont.Weight.ExtraLight))
        p.drawText(36, 260, f"0{self.active_plane}")

        for f in self.frames:
            self._draw_window(p, f)

        p.end()

    def _draw_panorama(self, p: QPainter, pan: dict) -> None:
        mode = pan.get("mode", "strip")
        title = "alt · tab" if mode == "alt_tab" else "panorama"
        tx = int(max(-60, 36 + float(pan.get("title_offset_x", 0.0)) * 0.22))
        p.setPen(QColor("#ffffff"))
        p.setFont(QFont("Noto Sans", 56, QFont.Weight.ExtraLight))
        p.drawText(tx, 72, title)

        p.setPen(QColor("#8aa096"))
        p.setFont(QFont("JetBrains Mono", 10))
        p.drawText(self.width() - 445, 56, "P strip  ·  Tab alt-tab  ·  scroll  ·  Enter release")

        focused = pan.get("focused_index", 0)
        for i, card in enumerate(pan.get("cards", [])):
            r = card["rect"]
            wid = card["window_id"]
            label = self.win_titles.get(wid, f"window {wid}")
            is_foc = (i == focused)

            p.fillRect(r["x"], r["y"], r["width"], r["height"], QColor("#0d1512"))
            p.setPen(QPen(QColor(ACCENT if is_foc else "#283831"), 2 if is_foc else 1))
            p.drawRect(r["x"], r["y"], r["width"] - 1, r["height"] - 1)

            # Top glass sheen
            g = QLinearGradient(r["x"], r["y"], r["x"], r["y"] + 80)
            g.setColorAt(0.0, QColor(255, 255, 255, 28 if is_foc else 12))
            g.setColorAt(1.0, QColor(0, 0, 0, 0))
            p.fillRect(r["x"], r["y"], r["width"], 80, g)

            # Large WP7 app card title
            p.setPen(QColor("#ffffff" if is_foc else "#9ab0a5"))
            p.setFont(QFont("Noto Sans", 38, QFont.Weight.ExtraLight))
            p.drawText(r["x"] + 32, r["y"] + 84, label)

            p.setPen(QColor(ACCENT if is_foc else "#5f7068"))
            p.setFont(QFont("JetBrains Mono", 10))
            peek = int(float(card.get("peek_fraction", 1.0)) * 100)
            p.drawText(r["x"] + 32, r["y"] + 114, f"visible: {peek}%  ·  {r['width']}×{r['height']}")

    def _draw_window(self, p: QPainter, f: dict) -> None:
        p.save()
        p.setOpacity(max(0.05, min(1.0, float(f.get("opacity", 1.0)))))
        g = f["geometry"]
        outer, hdr, drawer, client = g["outer"], g["header"], g["drawer"], g["client"]

        # Apply cube-expand scale around window center
        sc = float(f.get("scale", 1.0))
        if abs(sc - 1.0) > 0.002:
            cx = outer["x"] + outer["width"] / 2.0
            cy = outer["y"] + outer["height"] / 2.0
            p.translate(cx, cy)
            p.scale(sc, sc)
            p.translate(-cx, -cy)

        # Outer border
        p.fillRect(outer["x"], outer["y"], outer["width"], outer["height"], QColor("#090f0c"))
        p.setPen(QPen(QColor(ACCENT if f.get("focused") else "#2a3832"), 2 if f.get("focused") else 1))
        p.drawRect(outer["x"], outer["y"], outer["width"] - 1, outer["height"] - 1)

        # Universal Concourse SSD Header
        p.fillRect(hdr["x"], hdr["y"], hdr["width"], hdr["height"], QColor("#101714"))
        p.setPen(QColor(255, 255, 255, 45))
        p.drawLine(hdr["x"], hdr["y"], hdr["x"] + hdr["width"], hdr["y"])
        p.setPen(QColor("#26352f"))
        p.drawLine(hdr["x"], hdr["y"] + hdr["height"] - 1, hdr["x"] + hdr["width"], hdr["y"] + hdr["height"] - 1)

        # App Name (clickable trigger for push side drawer)
        p.setPen(QColor(ACCENT if f.get("drawer_open") else "#ffffff"))
        p.setFont(QFont("Noto Sans", 16, QFont.Weight.Light))
        p.drawText(hdr["x"] + 18, hdr["y"] + 29, f["title"])

        p.setPen(QColor("#6a7a73"))
        p.setFont(QFont("JetBrains Mono", 9))
        p.drawText(hdr["x"] + 130, hdr["y"] + 27, f"plane 0{f['plane']}  ·  {f['app_id']}")

        # Top-right – and × controls ONLY
        bx = hdr["x"] + hdr["width"]
        p.setPen(QColor("#384a42"))
        p.drawRect(bx - 70, hdr["y"] + 10, 26, 24)
        p.drawRect(bx - 38, hdr["y"] + 10, 26, 24)
        p.setPen(QColor("#a0aba6"))
        p.drawText(bx - 61, hdr["y"] + 26, "–")
        p.drawText(bx - 29, hdr["y"] + 26, "×")

        # Pushing Left Side Drawer
        if drawer["width"] > 4:
            p.save()
            p.setClipRect(drawer["x"], drawer["y"], drawer["width"], drawer["height"])
            p.fillRect(drawer["x"], drawer["y"], drawer["width"], drawer["height"], QColor("#101714"))
            p.setPen(QColor("#384a42"))
            p.drawLine(drawer["x"] + drawer["width"] - 1, drawer["y"], drawer["x"] + drawer["width"] - 1, drawer["y"] + drawer["height"])

            menu = self.menus.get(f["id"], [])
            y_cursor = drawer["y"] + 34
            p.setFont(QFont("Noto Sans", 12, QFont.Weight.Light))
            for item in menu:
                if item.get("separator_before"):
                    p.setPen(QColor("#2c3c36"))
                    p.drawLine(drawer["x"] + 20, y_cursor - 14, drawer["x"] + drawer["width"] - 20, y_cursor - 14)
                    y_cursor += 12
                if item["id"] == "about":
                    y_cursor = drawer["y"] + drawer["height"] - 26
                    p.setPen(QColor("#2c3c36"))
                    p.drawLine(drawer["x"] + 20, y_cursor - 28, drawer["x"] + drawer["width"] - 20, y_cursor - 28)
                prefix = ""
                if item.get("checked") is True:
                    prefix = "✓  "
                elif item.get("checked") is False:
                    prefix = "○  "
                p.setPen(QColor("#e8f0ec"))
                p.drawText(drawer["x"] + 22, y_cursor, f"{prefix}{item['label']}")
                y_cursor += 34
            p.restore()

        # Client surface (pushed right by drawer.width, strictly clipped!)
        p.save()
        p.setClipRect(client["x"], client["y"], client["width"], client["height"])
        p.fillRect(client["x"], client["y"], client["width"], client["height"], QColor("#060b09"))
        p.setPen(QColor(255, 255, 255, 36))
        p.setFont(QFont("Noto Sans", 30, QFont.Weight.ExtraLight))
        p.drawText(client["x"] + 36, client["y"] + 88, f["title"])
        p.setPen(QColor("#6a7a73"))
        p.setFont(QFont("JetBrains Mono", 10))
        p.drawText(client["x"] + 36, client["y"] + 118, f"surface: {client['width']}×{client['height']}  (x={client['x']})")
        p.drawText(client["x"] + 36, client["y"] + 140, f"ssd universal frame · click '{f['title']}' in header to toggle drawer")
        p.restore()

        p.restore()


class PreviewWindow(QMainWindow):
    def __init__(self, client: CompositorClient) -> None:
        super().__init__()
        self.client = client
        self.setWindowTitle("concourse-compositor — live preview")
        self.resize(1280, 720)
        self.canvas = CompositorCanvas(client)
        self.setCentralWidget(self.canvas)

    def closeEvent(self, event) -> None:  # noqa: N802
        self.canvas._timer.stop()
        self.client.close()
        super().closeEvent(event)


def main() -> int:
    app = QApplication(sys.argv)
    client = CompositorClient()
    w1 = client.rpc({"cmd": "spawn_window", "title": "firefox", "app_id": "firefox"})["window_id"]
    w2 = client.rpc({"cmd": "spawn_window", "title": "tunnel", "app_id": "concourse-tunnel"})["window_id"]
    w3 = client.rpc({"cmd": "spawn_window", "title": "index", "app_id": "concourse-index"})["window_id"]
    client.rpc({"cmd": "split_pane", "left_id": w1, "right_id": w2, "ratio": 0.5})
    win = PreviewWindow(client)
    win.canvas.win_titles = {w1: "firefox", w2: "tunnel", w3: "index"}
    win.show()
    return app.exec()


if __name__ == "__main__":
    raise SystemExit(main())
