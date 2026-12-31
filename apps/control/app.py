#!/usr/bin/env python3
"""Concourse Control — Standalone system & appearance settings (PyQt6)."""

from __future__ import annotations

import getpass
import os
import shutil
import subprocess
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from PyQt6.QtCore import Qt, QTimer
from PyQt6.QtWidgets import (
    QApplication,
    QGridLayout,
    QHBoxLayout,
    QLabel,
    QLineEdit,
    QMainWindow,
    QPushButton,
    QScrollArea,
    QStackedWidget,
    QVBoxLayout,
    QWidget,
)

from concourse_ui import sound
from concourse_ui.theme import ACCENTS, theme
from concourse_ui.widgets import AppHeader, MetroButton, MetroToggle


def read_mem_pct() -> int:
    try:
        t = Path("/proc/meminfo").read_text()
        total = avail = 0
        for line in t.splitlines():
            if line.startswith("MemTotal:"):
                total = int(line.split()[1])
            elif line.startswith("MemAvailable:"):
                avail = int(line.split()[1])
        return round(((total - avail) / total) * 100) if total else 0
    except Exception:
        return 0


class ControlWindow(QMainWindow):
    def __init__(self) -> None:
        super().__init__()
        self.setWindowTitle("control — concourse")
        self.resize(980, 640)
        self.setWindowFlags(Qt.WindowType.FramelessWindowHint | Qt.WindowType.Window)

        central = QWidget()
        self.setCentralWidget(central)
        outer = QVBoxLayout(central)
        outer.setContentsMargins(0, 0, 0, 0)
        outer.setSpacing(0)

        self.header = AppHeader(
            "control",
            "system & appearance",
            window=self,
            description="Unified system and appearance settings for the Concourse desktop and app suite.",
        )
        self.header.add_menu_item("toggle glass mode", lambda: (setattr(theme, "glass_mode", not theme.glass_mode), theme.save()), checked_getter=lambda: theme.glass_mode)
        self.header.add_menu_item("toggle dark / light", lambda: (setattr(theme, "theme_mode", "light" if theme.is_dark else "dark"), theme.save()))
        self.header.add_menu_separator()
        self.header.add_menu_item("reload settings", theme.load)
        outer.addWidget(self.header)

        body = QHBoxLayout()
        body.setContentsMargins(0, 0, 0, 0)
        body.setSpacing(0)

        # Left category rail
        self.rail = QWidget()
        self.rail.setObjectName("controlRail")
        self.rail.setFixedWidth(210)
        rl = QVBoxLayout(self.rail)
        rl.setContentsMargins(0, 20, 0, 20)
        rl.setSpacing(2)

        self.stack = QStackedWidget()
        self.nav_btns: list[QPushButton] = []
        sections = [
            ("01  appearance", self._build_appearance()),
            ("02  sound", self._build_sound()),
            ("03  network", self._build_network()),
            ("04  display", self._build_display()),
            ("05  system", self._build_system()),
            ("06  account", self._build_account()),
            ("07  developer", self._build_developer()),
            ("08  bluetooth", self._build_bluetooth()),
        ]
        for idx, (label, widget) in enumerate(sections):
            b = QPushButton(label)
            b.setFixedHeight(42)
            b.setCursor(Qt.CursorShape.PointingHandCursor)
            b.clicked.connect(lambda _=False, i=idx: self._select_tab(i))
            self.nav_btns.append(b)
            rl.addWidget(b)

            sc = QScrollArea()
            sc.setWidgetResizable(True)
            sc.setHorizontalScrollBarPolicy(Qt.ScrollBarPolicy.ScrollBarAlwaysOff)
            sc.setStyleSheet("QScrollArea { border: none; }")
            sc.setWidget(widget)
            self.stack.addWidget(sc)
        rl.addStretch(1)

        body.addWidget(self.rail)
        body.addWidget(self.stack, 1)
        outer.addLayout(body, 1)

        self._select_tab(0)
        self.apply_theme()
        theme.changed.connect(self.apply_theme)

    def _select_tab(self, idx: int) -> None:
        sound.play("tick")
        self.stack.setCurrentIndex(idx)
        for i, b in enumerate(self.nav_btns):
            on = (i == idx)
            b.setStyleSheet(
                f"QPushButton {{ background: {theme.bg_hover if on else 'transparent'}; "
                f"color: {theme.accent if on else theme.fg_muted}; border: none; "
                f"border-left: 3px solid {theme.accent if on else 'transparent'}; "
                f"text-align: left; padding-left: 22px; font-family: 'JetBrains Mono', monospace; font-size: 12px; }}"
                f"QPushButton:hover {{ color: {theme.fg}; }}"
            )

    def _page(self, title: str) -> tuple[QWidget, QVBoxLayout]:
        w = QWidget()
        l = QVBoxLayout(w)
        l.setContentsMargins(36, 28, 36, 36)
        l.setSpacing(16)
        hdr = QLabel(title)
        hdr.setStyleSheet(f"color: {theme.fg}; font-size: 30px; font-weight: 200;")
        l.addWidget(hdr)
        return w, l

    def _cap(self, text: str) -> QLabel:
        l = QLabel(text)
        l.setStyleSheet(f"color: {theme.fg_muted}; font-family: 'JetBrains Mono', monospace; font-size: 11px;")
        return l

    def _build_appearance(self) -> QWidget:
        w, l = self._page("appearance")

        # Sub-tabs: Desktop | Dock
        sub_row = QHBoxLayout()
        sub_row.setSpacing(10)
        self.ap_stack = QStackedWidget()
        btn_desk = MetroButton("desktop", primary=True)
        btn_dock = MetroButton("dock")
        btn_desk.clicked.connect(lambda: (self.ap_stack.setCurrentIndex(0), setattr(btn_desk, "primary", True), setattr(btn_dock, "primary", False), btn_desk.apply_theme(), btn_dock.apply_theme()))
        btn_dock.clicked.connect(lambda: (self.ap_stack.setCurrentIndex(1), setattr(btn_desk, "primary", False), setattr(btn_dock, "primary", True), btn_desk.apply_theme(), btn_dock.apply_theme()))
        sub_row.addWidget(btn_desk)
        sub_row.addWidget(btn_dock)
        sub_row.addStretch(1)
        l.addLayout(sub_row)

        # Desktop page
        dw = QWidget()
        dl = QVBoxLayout(dw)
        dl.setContentsMargins(0, 8, 0, 0)
        dl.setSpacing(14)
        dl.addWidget(self._cap("surface theme"))
        tr = QHBoxLayout()
        for mode in ("dark", "light"):
            mb = MetroButton(mode, primary=(theme.theme_mode == mode))
            mb.clicked.connect(lambda _=False, m=mode: (setattr(theme, "theme_mode", m), theme.save()))
            tr.addWidget(mb)
        tr.addStretch(1)
        dl.addLayout(tr)

        dl.addWidget(self._cap("accent color"))
        ag = QGridLayout()
        ag.setSpacing(8)
        for i, (name, hex_c) in enumerate(ACCENTS.items()):
            sb = QPushButton(name)
            sb.setMinimumHeight(38)
            sb.setCursor(Qt.CursorShape.PointingHandCursor)
            sb.setStyleSheet(f"background: {hex_c}; color: #ffffff; border: {'2px solid #ffffff' if theme.accent_name == name else 'none'}; font-family: 'JetBrains Mono', monospace; font-size: 10px;")
            sb.clicked.connect(lambda _=False, n=name: (sound.play("tick"), setattr(theme, "accent_name", n), theme.save()))
            ag.addWidget(sb, i // 5, i % 5)
        dl.addLayout(ag)

        for label, attr in (("glass sheen & depth", "glass_mode"), ("compact tile density", "dense"), ("reduce motion", "reduce_motion")):
            row = QHBoxLayout()
            row.addWidget(QLabel(label))
            row.addStretch(1)
            tog = MetroToggle(getattr(theme, attr))
            tog.toggled.connect(lambda val, a=attr: (setattr(theme, a, val), theme.save()))
            row.addWidget(tog)
            dl.addLayout(row)

        dl.addWidget(self._cap("app launch splash duration (0 = off, max = 1.2s)"))
        sp_row = QHBoxLayout()
        for label, ms in (("off", 0), ("250ms", 250), ("460ms", 460), ("800ms", 800), ("1.2s", 1200)):
            b = MetroButton(label, primary=(theme.splash_duration_ms == ms))
            b.clicked.connect(lambda _=False, v=ms: (sound.play("tick"), setattr(theme, "splash_duration_ms", v), theme.save()))
            sp_row.addWidget(b)
        sp_row.addStretch(1)
        dl.addLayout(sp_row)

        dl.addWidget(self._cap("desktop wallpaper path"))
        wp = QLineEdit(theme.wallpaper_path)
        wp.setPlaceholderText("/home/void/Pictures/wallpaper.jpg")
        wp.textChanged.connect(lambda t: (setattr(theme, "wallpaper_path", t.strip()), theme.save()))
        dl.addWidget(wp)
        dl.addStretch(1)

        # Dock page
        kw = QWidget()
        kl = QVBoxLayout(kw)
        kl.setContentsMargins(0, 8, 0, 0)
        kl.setSpacing(14)
        kl.addWidget(self._cap("top bar mode"))
        mr = QHBoxLayout()
        for mode in ("overlay", "push"):
            mb = MetroButton(mode, primary=(theme.bar_mode == mode))
            mb.clicked.connect(lambda _=False, m=mode: (setattr(theme, "bar_mode", m), theme.save()))
            mr.addWidget(mb)
        mr.addStretch(1)
        kl.addLayout(mr)
        kl.addWidget(self._cap("visibility"))
        vr = QHBoxLayout()
        for vis in ("deck", "always"):
            mb = MetroButton(vis, primary=(theme.bar_visibility == vis))
            mb.clicked.connect(lambda _=False, v=vis: (setattr(theme, "bar_visibility", v), theme.save()))
            vr.addWidget(mb)
        vr.addStretch(1)
        kl.addLayout(vr)
        kl.addStretch(1)

        self.ap_stack.addWidget(dw)
        self.ap_stack.addWidget(kw)
        l.addWidget(self.ap_stack, 1)
        return w

    def _build_sound(self) -> QWidget:
        w, l = self._page("sound")
        row = QHBoxLayout()
        row.addWidget(QLabel("ui sound effects"))
        row.addStretch(1)
        tog = MetroToggle(theme.sounds_enabled)
        tog.toggled.connect(lambda val: (setattr(theme, "sounds_enabled", val), theme.save()))
        row.addWidget(tog)
        l.addLayout(row)
        l.addWidget(self._cap("preview cues"))
        g = QGridLayout()
        for i, cue in enumerate(("press", "tick", "toggle", "plane", "snap", "notify")):
            b = MetroButton(f"▶  {cue}")
            b.clicked.connect(lambda _=False, c=cue: sound.play(c))
            g.addWidget(b, i // 3, i % 3)
        l.addLayout(g)
        l.addStretch(1)
        return w

    def _build_network(self) -> QWidget:
        w, l = self._page("network")
        out = QLabel("checking nmcli...")
        out.setWordWrap(True)
        out.setStyleSheet(f"color: {theme.fg_muted}; font-family: 'JetBrains Mono', monospace; font-size: 12px;")
        if shutil.which("nmcli"):
            try:
                res = subprocess.check_output(["nmcli", "-t", "-f", "DEVICE,TYPE,STATE,CONNECTION", "dev"], text=True, timeout=3)
                out.setText(res.strip() or "no devices")
            except Exception as exc:
                out.setText(f"nmcli error: {exc}")
        else:
            out.setText("nmcli not installed.")
        l.addWidget(out)
        l.addStretch(1)
        return w

    def _build_display(self) -> QWidget:
        w, l = self._page("display")
        self.disp_res = "1280x720"
        self.disp_scale = "1.0"
        self.disp_rate = "60"
        l.addWidget(self._cap("resolution"))
        rr = QHBoxLayout()
        for r in ("1920x1080", "1600x900", "1280x720", "1024x768"):
            b = MetroButton(r)
            b.clicked.connect(lambda _=False, v=r: setattr(self, "disp_res", v))
            rr.addWidget(b)
        rr.addStretch(1)
        l.addLayout(rr)
        l.addWidget(self._cap("scale"))
        sr = QHBoxLayout()
        for s in ("1.0", "1.25", "1.5", "2.0"):
            b = MetroButton(f"{s}×")
            b.clicked.connect(lambda _=False, v=s: setattr(self, "disp_scale", v))
            sr.addWidget(b)
        sr.addStretch(1)
        l.addLayout(sr)
        status = QLabel("")
        status.setStyleSheet(f"color: {theme.accent}; font-family: 'JetBrains Mono', monospace; font-size: 11px;")
        btn_apply = MetroButton("apply", primary=True)
        btn_apply.clicked.connect(lambda: self._apply_display(status))
        l.addWidget(btn_apply)
        l.addWidget(status)
        l.addStretch(1)
        return w

    def _apply_display(self, status: QLabel) -> None:
        sound.play("snap")
        if os.environ.get("SWAYSOCK") and shutil.which("swaymsg"):
            subprocess.Popen(["swaymsg", "output", "*", "resolution", f"{self.disp_res}@{self.disp_rate}Hz", "scale", self.disp_scale])
            status.setText(f"applied {self.disp_res} ({self.disp_scale}×)")
        else:
            status.setText(f"saved preference: {self.disp_res} ({self.disp_scale}×) — applies on sway/concourse")

    def _build_system(self) -> QWidget:
        w, l = self._page("system")
        self.mem_lbl = QLabel(f"memory: {read_mem_pct()}%")
        self.mem_lbl.setStyleSheet(f"color: {theme.accent}; font-size: 32px; font-weight: 200;")
        l.addWidget(self.mem_lbl)
        t = QTimer(self)
        t.setInterval(4000)
        t.timeout.connect(lambda: self.mem_lbl.setText(f"memory: {read_mem_pct()}%"))
        t.start()
        info = QLabel(f"user: {getpass.getuser()}\ndesktop: {os.environ.get('XDG_CURRENT_DESKTOP', 'unknown')}\nsession: {os.environ.get('XDG_SESSION_TYPE', 'unknown')}\nconfig: ~/.config/concourse/settings.json")
        info.setStyleSheet(f"color: {theme.fg_muted}; font-family: 'JetBrains Mono', monospace; font-size: 12px;")
        l.addWidget(info)
        l.addStretch(1)
        return w

    def _build_account(self) -> QWidget:
        w, l = self._page("account")
        row = QHBoxLayout()
        av = QLabel(getpass.getuser()[:1].upper())
        av.setFixedSize(64, 64)
        av.setAlignment(Qt.AlignmentFlag.AlignCenter)
        av.setStyleSheet(f"background: {theme.accent}; color: #ffffff; font-size: 28px; font-weight: 300;")
        row.addWidget(av)
        nm = QLabel(f"{getpass.getuser()}\nlocal account · concourse suite")
        nm.setStyleSheet(f"color: {theme.fg}; font-size: 16px;")
        row.addWidget(nm)
        row.addStretch(1)
        l.addLayout(row)
        l.addWidget(self._cap("lock timeout"))
        lr = QHBoxLayout()
        for v in ("never", "5m", "15m", "30m"):
            b = MetroButton(v, primary=(theme.lock_timeout == v))
            b.clicked.connect(lambda _=False, x=v: (setattr(theme, "lock_timeout", x), theme.save()))
            lr.addWidget(b)
        lr.addStretch(1)
        l.addLayout(lr)
        l.addStretch(1)
        return w

    def _build_developer(self) -> QWidget:
        w, l = self._page("developer")
        l.addWidget(self._cap("shortcut overrides"))
        def _add_toggle(label_txt: str, attr: str) -> None:
            row = QHBoxLayout()
            lbl = QLabel(label_txt)
            lbl.setStyleSheet(f"color: {theme.fg}; font-size: 14px; font-weight: 300;")
            tog = MetroToggle(bool(getattr(theme, attr)))
            tog.toggled.connect(lambda on, a=attr: (setattr(theme, a, on), theme.save()))
            row.addWidget(lbl, 1)
            row.addWidget(tog)
            l.addLayout(row)

        _add_toggle("swap super ↔ ctrl pull-up (testing mode)", "dev_swap_ctrl_super")
        _add_toggle("glass sheen across suite", "glass_mode")
        _add_toggle("reduce motion", "reduce_motion")

        l.addSpacing(14)
        l.addWidget(self._cap("component triggers"))
        status = QLabel("trigger individual concourse shell components directly")
        status.setStyleSheet(f"color: {theme.fg_muted}; font-size: 12px;")
        grid = QGridLayout()
        grid.setSpacing(8)
        shell_dir = os.environ.get("CONCOURSE_SHELL") or os.path.expanduser("~/data/Other/Modeling/METRO/concourse-niri/shell")
        actions = [
            ("toggle deck", ["quickshell", "-p", shell_dir, "ipc", "call", "metro", "toggleDeck"]),
            ("toggle search", ["quickshell", "-p", shell_dir, "ipc", "call", "metro", "toggleSearch"]),
            ("toggle panorama", ["quickshell", "-p", shell_dir, "ipc", "call", "metro", "toggleTasks"]),
            ("toggle desktop", ["quickshell", "-p", shell_dir, "ipc", "call", "metro", "toggleDesktop"]),
            ("reload niri", ["niri", "msg", "action", "load-config-file"]),
            ("test sound", None),
        ]
        for i, (label, cmd) in enumerate(actions):
            b = MetroButton(label)
            if cmd is None:
                b.clicked.connect(lambda _=False: (sound.play("notify"), status.setText("played notify chime")))
            else:
                def _run(checked=False, c=cmd, lbl=label):
                    sound.play("press")
                    try:
                        subprocess.Popen(c, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, start_new_session=True, close_fds=True)
                        status.setText(f"triggered: {lbl}")
                    except Exception as exc:
                        status.setText(f"failed: {exc}")
                b.clicked.connect(_run)
            grid.addWidget(b, i // 3, i % 3)
        l.addLayout(grid)
        l.addWidget(status)
        l.addStretch(1)
        return w

    def _build_bluetooth(self) -> QWidget:
        w, l = self._page("bluetooth")
        status = QLabel("checking bluetoothctl…")
        status.setStyleSheet(f"color: {theme.fg_muted}; font-size: 12px;")

        top_row = QHBoxLayout()
        btn_refresh = MetroButton("refresh")
        btn_on = MetroButton("power on", primary=True)
        btn_off = MetroButton("power off")
        top_row.addWidget(btn_on)
        top_row.addWidget(btn_off)
        top_row.addWidget(btn_refresh)
        top_row.addStretch(1)
        l.addLayout(top_row)

        dev_box = QVBoxLayout()
        dev_box.setSpacing(8)
        l.addLayout(dev_box)
        l.addWidget(status)
        l.addStretch(1)

        def _clear_devs() -> None:
            while dev_box.count():
                it = dev_box.takeAt(0)
                if it.widget():
                    it.widget().deleteLater()

        def _run_bt(args: list[str], msg: str) -> None:
            sound.play("press")
            try:
                subprocess.Popen(
                    ["bluetoothctl", *args],
                    stdin=subprocess.DEVNULL,
                    stdout=subprocess.DEVNULL,
                    stderr=subprocess.DEVNULL,
                    start_new_session=True,
                    close_fds=True,
                )
                status.setText(msg)
                QTimer.singleShot(1200, _refresh)
            except Exception as exc:
                status.setText(f"error: {exc}")

        def _refresh() -> None:
            _clear_devs()
            if not shutil.which("bluetoothctl"):
                status.setText("bluetoothctl not installed")
                return
            try:
                out = subprocess.check_output(
                    ["bluetoothctl", "devices"],
                    text=True,
                    stderr=subprocess.DEVNULL,
                    timeout=3,
                )
            except Exception as exc:
                status.setText(f"unable to query bluetooth: {exc}")
                return
            lines = [ln.strip() for ln in out.splitlines() if ln.strip().startswith("Device ")]
            if not lines:
                status.setText("no paired devices found (use bluetoothctl scan on)")
                return
            for ln in lines:
                parts = ln.split(" ", 2)
                if len(parts) < 3:
                    continue
                mac, name = parts[1], parts[2]
                connected = False
                try:
                    info = subprocess.check_output(
                        ["bluetoothctl", "info", mac],
                        text=True,
                        stderr=subprocess.DEVNULL,
                        timeout=2,
                    )
                    connected = "Connected: yes" in info
                except Exception:
                    pass
                card = QWidget()
                card.setStyleSheet(f"background: {theme.bg_elev}; border: 1px solid {theme.accent if connected else theme.border};")
                cl = QHBoxLayout(card)
                cl.setContentsMargins(16, 12, 16, 12)
                lbl = QLabel(f"{name.lower()}\n{mac}  ·  {'connected' if connected else 'paired'}")
                lbl.setStyleSheet(f"color: {theme.accent if connected else theme.fg}; font-size: 13px; border: none;")
                cl.addWidget(lbl, 1)
                action_btn = MetroButton("disconnect" if connected else "connect", primary=not connected)
                if connected:
                    action_btn.clicked.connect(lambda _=False, m=mac, n=name: _run_bt(["disconnect", m], f"disconnecting {n.lower()}…"))
                else:
                    action_btn.clicked.connect(lambda _=False, m=mac, n=name: _run_bt(["connect", m], f"connecting {n.lower()}…"))
                cl.addWidget(action_btn)
                dev_box.addWidget(card)
            status.setText(f"{len(lines)} paired device(s)")

        btn_on.clicked.connect(lambda: _run_bt(["power", "on"], "turning bluetooth on…"))
        btn_off.clicked.connect(lambda: _run_bt(["power", "off"], "turning bluetooth off…"))
        btn_refresh.clicked.connect(_refresh)
        QTimer.singleShot(50, _refresh)
        return w

    def resizeEvent(self, event) -> None:  # noqa: N802
        super().resizeEvent(event)
        compact = self.width() < 720
        self.rail.setFixedWidth(136 if compact else 210)

    def apply_theme(self) -> None:
        self.setStyleSheet(theme.base_qss())
        self.rail.setStyleSheet(f"#controlRail {{ background: {theme.bg_elev}; border-right: 1px solid {theme.border}; }}")


def main() -> int:
    app = QApplication(sys.argv)
    win = ControlWindow()
    win.show()
    return app.exec()


if __name__ == "__main__":
    raise SystemExit(main())
