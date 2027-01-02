#!/usr/bin/env python3
"""Concourse Control — Full System & Appearance Settings Drop-In (PyQt6).

Sections:
- 01 appearance   (dark/light, 10 accents, glass sheen, density, motion, splash duration, wallpaper, top bar)
- 02 sound        (live PipeWire master volume slider + mute via wpctl — output-only, zero QtMultimedia!)
- 03 network      (live nmcli Wi-Fi scanner, signal bars, lock badge, connect dialog with password)
- 04 display      (resolution / scale / refresh — supports kscreen-doctor, niri, and sway!)
- 05 system       (live CPU, memory, disk usage bars, battery, uptime, kernel, power profiles)
- 06 account      (profile card, lock timeout)
- 07 developer    (shortcut swap, glass/motion toggles, shell component triggers, backend-aware reload)
- 08 bluetooth    (power on/off, paired devices list, connect/disconnect via bluetoothctl)
"""

from __future__ import annotations

import getpass
import json
import os
import platform
import shutil
import socket
import subprocess
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from PyQt6.QtCore import Qt, QTimer
from PyQt6.QtGui import QPixmap
from PyQt6.QtWidgets import (
    QApplication,
    QDialog,
    QGridLayout,
    QHBoxLayout,
    QLabel,
    QLineEdit,
    QMainWindow,
    QProgressBar,
    QPushButton,
    QScrollArea,
    QSlider,
    QStackedWidget,
    QVBoxLayout,
    QWidget,
)

from concourse_ui import sound
from concourse_ui.state import get_window_size, save_window_size
from concourse_ui.theme import ACCENTS, METRO_ROOT, theme
from concourse_ui.widgets import AppHeader, MetroButton, MetroToggle


def fmt_gb(b: int) -> str:
    return f"{b / (1024**3):.1f} GB"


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


def read_uptime() -> str:
    try:
        secs = int(float(Path("/proc/uptime").read_text().split()[0]))
        h, rem = divmod(secs, 3600)
        m, _ = divmod(rem, 60)
        return f"{h}h {m}m" if h else f"{m}m"
    except Exception:
        return "—"


def read_battery() -> str:
    base = Path("/sys/class/power_supply")
    if not base.exists():
        return "desktop / no battery"
    for p in base.iterdir():
        if p.name.startswith("BAT"):
            try:
                cap = (p / "capacity").read_text().strip()
                status = (p / "status").read_text().strip().lower()
                return f"{cap}% · {status}"
            except OSError:
                continue
    return "desktop / AC"


def read_wpctl_volume(target: str = "@DEFAULT_AUDIO_SINK@") -> tuple[int, bool]:
    if not shutil.which("wpctl"):
        return (50, False)
    try:
        out = subprocess.check_output(
            ["wpctl", "get-volume", target],
            text=True,
            stderr=subprocess.DEVNULL,
            timeout=2,
        )
        muted = "[MUTED]" in out
        val = 50
        for part in out.split():
            try:
                val = max(0, min(150, round(float(part) * 100)))
                break
            except ValueError:
                continue
        return (val, muted)
    except Exception:
        return (50, False)


def active_shell_dir() -> str:
    env = os.environ.get("CONCOURSE_SHELL")
    if env and os.path.isdir(env):
        return env
    kwin_d = METRO_ROOT / "concourse-kwin" / "shell"
    if "concourse-kwin" in os.environ.get("DESKTOP_SESSION", "") or os.environ.get("XDG_CURRENT_DESKTOP", "").startswith("Concourse:KDE"):
        if kwin_d.is_dir():
            return str(kwin_d)
    niri_d = METRO_ROOT / "concourse-niri" / "shell"
    return str(niri_d if niri_d.is_dir() else kwin_d)


class WifiPasswordDialog(QDialog):
    def __init__(self, ssid: str, parent: QWidget | None = None) -> None:
        super().__init__(parent)
        self.setWindowTitle(f"connect {ssid}")
        self.setFixedWidth(380)
        self.setWindowFlags(Qt.WindowType.FramelessWindowHint | Qt.WindowType.Dialog)
        lay = QVBoxLayout(self)
        lay.setContentsMargins(26, 22, 26, 22)
        lay.setSpacing(12)
        t = QLabel(ssid)
        t.setStyleSheet(f"color: {theme.fg}; font-size: 20px; font-weight: 200; border: none;")
        lay.addWidget(t)
        self.pw_inp = QLineEdit()
        self.pw_inp.setPlaceholderText("wi-fi password")
        self.pw_inp.setEchoMode(QLineEdit.EchoMode.Password)
        self.pw_inp.returnPressed.connect(self.accept)
        lay.addWidget(self.pw_inp)
        br = QHBoxLayout()
        br.addStretch(1)
        bc = MetroButton("cancel")
        bc.clicked.connect(self.reject)
        bo = MetroButton("connect", primary=True)
        bo.clicked.connect(self.accept)
        br.addWidget(bc)
        br.addWidget(bo)
        lay.addLayout(br)
        self.setStyleSheet(f"QDialog {{ background: {theme.bg_elev}; border: 2px solid {theme.accent}; }}" + theme.base_qss())


class ControlWindow(QMainWindow):
    def __init__(self) -> None:
        super().__init__()
        self.setWindowTitle("control — concourse")
        w, h = get_window_size("control", 1040, 680)
        self.resize(w, h)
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
            description="Full system, audio, network, power, display, Bluetooth, and appearance settings for Concourse.",
        )
        self.header.add_menu_item("toggle glass mode", lambda: (setattr(theme, "glass_mode", not theme.glass_mode), theme.save()), checked_getter=lambda: theme.glass_mode)
        self.header.add_menu_item("toggle dark / light", lambda: (setattr(theme, "theme_mode", "light" if theme.is_dark else "dark"), theme.save()))
        self.header.add_menu_separator()
        self.header.add_menu_item("reload settings", theme.load)

        self.filter_inp = QLineEdit()
        self.filter_inp.setPlaceholderText("find setting…")
        self.filter_inp.setFixedHeight(30)
        self.filter_inp.setFixedWidth(180)
        self.filter_inp.textChanged.connect(self._filter_sections)
        self.header.add_action(self.filter_inp)
        outer.addWidget(self.header)

        body = QHBoxLayout()
        body.setContentsMargins(0, 0, 0, 0)
        body.setSpacing(0)

        self.rail = QWidget()
        self.rail.setObjectName("controlRail")
        self.rail.setFixedWidth(236)
        rl = QVBoxLayout(self.rail)
        rl.setContentsMargins(0, 22, 0, 22)
        rl.setSpacing(2)

        self.stack = QStackedWidget()
        self.nav_btns: list[tuple[str, QPushButton]] = []
        sections = [
            ("00  home", self._build_home()),
            ("01  appearance", self._build_appearance()),
            ("02  sound", self._build_sound()),
            ("03  network", self._build_network()),
            ("04  display", self._build_display()),
            ("05  system", self._build_system()),
            ("06  account", self._build_account()),
            ("07  developer", self._build_developer()),
            ("08  bluetooth", self._build_bluetooth()),
            ("09  date & time", self._build_datetime()),
            ("10  default apps", self._build_default_apps()),
            ("11  input", self._build_input()),
            ("12  power", self._build_power()),
            ("13  startup", self._build_startup()),
            ("14  shortcuts", self._build_shortcuts()),
            ("15  about", self._build_about()),
        ]
        for idx, (label, widget) in enumerate(sections):
            b = QPushButton(label)
            b.setFixedHeight(42)
            b.setCursor(Qt.CursorShape.PointingHandCursor)
            b.clicked.connect(lambda _=False, i=idx: self._select_tab(i))
            self.nav_btns.append((label, b))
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

    def _filter_sections(self, text: str) -> None:
        q = text.strip().lower()
        first_visible = -1
        for i, (label, btn) in enumerate(self.nav_btns):
            match = not q or q in label.lower()
            btn.setVisible(match)
            if match and first_visible == -1:
                first_visible = i
        if q and first_visible != -1:
            self._select_tab(first_visible)

    def select_page(self, query: str) -> None:
        q = str(query or "").strip().lower()
        if not q:
            return
        for i, (label, _btn) in enumerate(self.nav_btns):
            if q in label.lower():
                self._select_tab(i)
                return

    def _select_tab(self, idx: int) -> None:
        self.stack.setCurrentIndex(idx)
        for i, (_lbl, b) in enumerate(self.nav_btns):
            on = (i == idx)
            b.setStyleSheet(
                f"QPushButton {{ background: {theme.bg_hover if on else 'transparent'}; "
                f"color: {theme.fg if on else theme.fg_muted}; border: none; "
                f"border-left: 3px solid {theme.accent if on else 'transparent'}; "
                f"text-align: left; padding-left: 24px; font-size: 14px; font-weight: 400; }}"
                f"QPushButton:hover {{ background: {theme.bg_hover}; color: {theme.fg}; }}"
            )
        # Subtle Deck-inspired entrance fade on page switch (honors reduce_motion)
        if not theme.reduce_motion:
            from PyQt6.QtCore import QEasingCurve, QPropertyAnimation
            from PyQt6.QtWidgets import QGraphicsOpacityEffect
            cur_w = self.stack.currentWidget()
            if cur_w is not None:
                eff = cur_w.graphicsEffect()
                if not isinstance(eff, QGraphicsOpacityEffect):
                    eff = QGraphicsOpacityEffect(cur_w)
                    cur_w.setGraphicsEffect(eff)
                anim = QPropertyAnimation(eff, b"opacity", cur_w)
                anim.setDuration(200)
                anim.setStartValue(0.0)
                anim.setEndValue(1.0)
                anim.setEasingCurve(QEasingCurve.Type.OutCubic)
                anim.start()
                self._page_anim = anim  # keep alive

    def _build_home(self) -> QWidget:
        w, l = self._page("quick settings")
        status = QLabel("")
        status.setStyleSheet(f"color: {theme.fg_muted}; font-size: 12px;")

        # Quick action tiles (Wi-Fi, Bluetooth, Dark/Light, Mute)
        t_grid = QGridLayout()
        t_grid.setSpacing(8)
        def _quick_wifi() -> None:
            subprocess.Popen(["sh", "-c", "s=$(nmcli radio wifi); [ \"$s\" = enabled ] && nmcli radio wifi off || nmcli radio wifi on"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            status.setText("toggled wi-fi")
        def _quick_bt() -> None:
            subprocess.Popen(["sh", "-c", "bluetoothctl show | grep -q 'Powered: yes' && bluetoothctl power off || bluetoothctl power on"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            status.setText("toggled bluetooth")
        def _quick_mode() -> None:
            theme.theme_mode = "light" if theme.is_dark else "dark"
            theme.save()
            status.setText(f"switched to {theme.theme_mode} mode")
        def _quick_mute() -> None:
            subprocess.Popen(["wpctl", "set-mute", "@DEFAULT_AUDIO_SINK@", "toggle"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            status.setText("toggled output mute")
        for i, (lbl, fn, prim) in enumerate([
            ("toggle wi-fi", _quick_wifi, False),
            ("toggle bluetooth", _quick_bt, False),
            ("dark / light mode", _quick_mode, False),
            ("mute / unmute audio", _quick_mute, True),
        ]):
            b = MetroButton(lbl, primary=prim)
            b.setMinimumHeight(52)
            b.clicked.connect(lambda _=False, f=fn: f())
            t_grid.addWidget(b, i // 2, i % 2)
        l.addLayout(t_grid)

        l.addSpacing(8)
        l.addWidget(self._cap("BRIGHTNESS"))
        bri_row = QHBoxLayout()
        bri_slider = QSlider(Qt.Orientation.Horizontal)
        bri_slider.setRange(10, 100)
        cur_bri = 80
        if shutil.which("brightnessctl"):
            try:
                cur_bri = int(subprocess.check_output(["sh", "-c", "brightnessctl -m | cut -d, -f4 | tr -d %"], text=True, stderr=subprocess.DEVNULL, timeout=1.5).strip())
            except Exception:
                pass
        bri_slider.setValue(max(10, min(100, cur_bri)))
        bri_lbl = QLabel(f"{bri_slider.value()}%")
        bri_lbl.setFixedWidth(48)
        def _set_bri(v: int) -> None:
            bri_lbl.setText(f"{v}%")
            if shutil.which("brightnessctl"):
                subprocess.Popen(["brightnessctl", "set", f"{v}%"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        bri_slider.valueChanged.connect(_set_bri)
        bri_row.addWidget(bri_slider, 1)
        bri_row.addWidget(bri_lbl)
        l.addLayout(bri_row)

        l.addSpacing(8)
        l.addWidget(self._cap("ACCENT COLOR"))
        sw_row = QHBoxLayout()
        sw_row.setSpacing(6)
        from concourse_ui.theme import ACCENTS
        for name, hx in ACCENTS.items():
            sw = QPushButton("")
            sw.setFixedSize(36, 36)
            sw.setCursor(Qt.CursorShape.PointingHandCursor)
            sw.setToolTip(name)
            sw.setStyleSheet(f"QPushButton {{ background: {hx}; border: {2 if name == theme.accent_name else 0}px solid #ffffff; }}")
            sw.clicked.connect(lambda _=False, n=name: (setattr(theme, "accent_name", n), theme.save(), status.setText(f"accent: {n}")))
            sw_row.addWidget(sw)
        sw_row.addStretch(1)
        l.addLayout(sw_row)

        l.addSpacing(10)
        l.addWidget(self._cap("JUMP TO"))
        j_grid = QGridLayout()
        j_grid.setSpacing(8)
        for i, (lbl, target) in enumerate([
            ("appearance", "appearance"),
            ("sound & mixer", "sound"),
            ("network", "network"),
            ("bluetooth", "bluetooth"),
            ("display", "display"),
            ("date & time", "date & time"),
            ("default apps", "default apps"),
            ("power", "power"),
        ]):
            jb = MetroButton(lbl)
            jb.setMinimumHeight(44)
            jb.clicked.connect(lambda _=False, t=target: self.select_page(t))
            j_grid.addWidget(jb, i // 4, i % 4)
        l.addLayout(j_grid)
        l.addWidget(status)
        l.addStretch(1)
        return w

    def _page(self, title: str) -> tuple[QWidget, QVBoxLayout]:
        w = QWidget()
        l = QVBoxLayout(w)
        l.setContentsMargins(46, 32, 46, 40)
        l.setSpacing(14)
        hdr = QLabel(title)
        hdr.setStyleSheet(f"color: {theme.fg}; font-family: 'Open Sans'; font-size: 38px; font-weight: 300; letter-spacing: -0.8px;")
        l.addWidget(hdr)
        return w, l

    def _cap(self, text: str) -> QLabel:
        l = QLabel(text)
        l.setStyleSheet(f"color: {theme.accent_text}; font-size: 12px; font-weight: 400; letter-spacing: 0.9px;")
        return l

    def _build_appearance(self) -> QWidget:
        w, l = self._page("appearance")

        sub_row = QHBoxLayout()
        sub_row.setSpacing(8)
        self.ap_stack = QStackedWidget()
        btn_desk = MetroButton("desktop", primary=True)
        btn_wp = MetroButton("wallpaper")
        btn_dock = MetroButton("dock")
        ap_btns = (btn_desk, btn_wp, btn_dock)

        def _set_ap_tab(idx: int) -> None:
            sound.play("tick")
            self.ap_stack.setCurrentIndex(idx)
            for bi, b in enumerate(ap_btns):
                b.primary = (bi == idx)
                b.apply_theme()

        btn_desk.clicked.connect(lambda: _set_ap_tab(0))
        btn_wp.clicked.connect(lambda: _set_ap_tab(1))
        btn_dock.clicked.connect(lambda: _set_ap_tab(2))
        sub_row.addWidget(btn_desk)
        sub_row.addWidget(btn_wp)
        sub_row.addWidget(btn_dock)
        sub_row.addStretch(1)
        l.addLayout(sub_row)

        dw = QWidget()
        dl = QVBoxLayout(dw)
        dl.setContentsMargins(0, 8, 0, 0)
        dl.setSpacing(14)
        dl.addWidget(self._cap("SURFACE THEME"))
        tr = QHBoxLayout()
        for mode in ("dark", "light"):
            mb = MetroButton(mode, primary=(theme.theme_mode == mode))
            mb.clicked.connect(lambda _=False, m=mode: (setattr(theme, "theme_mode", m), theme.save()))
            tr.addWidget(mb)
        tr.addStretch(1)
        dl.addLayout(tr)

        dl.addWidget(self._cap("ACCENT COLOR"))
        ag = QGridLayout()
        ag.setSpacing(8)
        for i, (name, hex_c) in enumerate(ACCENTS.items()):
            sb = QPushButton(name)
            sb.setMinimumHeight(40)
            sb.setCursor(Qt.CursorShape.PointingHandCursor)
            sb.setStyleSheet(f"background: {hex_c}; color: #ffffff; border: {'2px solid #ffffff' if theme.accent_name == name else 'none'}; font-size: 12px;")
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

        prism_row = QHBoxLayout()
        prism_row.addWidget(QLabel("prism theme (glossy color across system)"))
        prism_row.addStretch(1)
        prism_tog = MetroToggle(theme.deck_style == "prism")
        prism_tog.toggled.connect(lambda val: (setattr(theme, "deck_style", "prism" if val else "minimal"), theme.save()))
        prism_row.addWidget(prism_tog)
        dl.addLayout(prism_row)

        pano_row = QHBoxLayout()
        pano_row.addWidget(QLabel("panorama deck layout (5-row horizontal strip)"))
        pano_row.addStretch(1)
        pano_tog = MetroToggle(theme.deck_layout == "panorama")
        pano_tog.toggled.connect(lambda val: (setattr(theme, "deck_layout", "panorama" if val else "classic"), theme.save()))
        pano_row.addWidget(pano_tog)
        dl.addLayout(pano_row)

        dl.addWidget(self._cap("APP LAUNCH SPLASH DURATION"))
        sp_row = QHBoxLayout()
        for label, ms in (("off", 0), ("250ms", 250), ("460ms", 460), ("800ms", 800), ("1.2s", 1200)):
            b = MetroButton(label, primary=(theme.splash_duration_ms == ms))
            b.clicked.connect(lambda _=False, v=ms: (sound.play("tick"), setattr(theme, "splash_duration_ms", v), theme.save()))
            sp_row.addWidget(b)
        sp_row.addStretch(1)
        dl.addLayout(sp_row)

        dl.addStretch(1)

        # Dedicated Wallpaper Browser & Selector sub-tab
        ww = QWidget()
        wl = QVBoxLayout(ww)
        wl.setContentsMargins(0, 8, 0, 0)
        wl.setSpacing(12)

        wl.addWidget(self._cap("ACTIVE WALLPAPER"))
        wp_preview = QLabel("no wallpaper selected  ·  pure metro canvas")
        wp_preview.setFixedHeight(190)
        wp_preview.setAlignment(Qt.AlignmentFlag.AlignCenter)
        wp_preview.setStyleSheet(f"background: {theme.bg_elev}; border: 1px solid {theme.border}; color: {theme.fg_dim}; font-size: 12px;")
        wl.addWidget(wp_preview)

        wp_row = QHBoxLayout()
        wp_row.setSpacing(8)
        wp = QLineEdit(theme.wallpaper_path)
        wp.setPlaceholderText("/home/void/Pictures/wallpaper.jpg")
        btn_wp_browse = MetroButton("browse image…", primary=True)
        btn_wp_folder = MetroButton("scan folder…")
        btn_wp_clear = MetroButton("clear")
        wp_row.addWidget(wp, 1)
        wp_row.addWidget(btn_wp_browse)
        wp_row.addWidget(btn_wp_folder)
        wp_row.addWidget(btn_wp_clear)
        wl.addLayout(wp_row)

        wl.addWidget(self._cap("WALLPAPER LIBRARY"))
        wp_grid_host = QWidget()
        wp_grid = QGridLayout(wp_grid_host)
        wp_grid.setContentsMargins(8, 8, 8, 8)
        wp_grid.setSpacing(10)
        wp_scroll = QScrollArea()
        wp_scroll.setWidgetResizable(True)
        wp_scroll.setMinimumHeight(260)
        wp_scroll.setHorizontalScrollBarPolicy(Qt.ScrollBarPolicy.ScrollBarAlwaysOff)
        wp_scroll.setStyleSheet("QScrollArea { border: 1px solid " + theme.border + "; background: " + theme.bg + "; }")
        wp_scroll.setWidget(wp_grid_host)
        wl.addWidget(wp_scroll, 1)

        wp_status = QLabel("")
        wp_status.setStyleSheet(f"color: {theme.fg_muted}; font-size: 12px;")
        wl.addWidget(wp_status)

        wp_exts = {".jpg", ".jpeg", ".png", ".webp", ".bmp"}
        wp_cards: dict[str, QPushButton] = {}
        wp_scan_dirs: list[Path] = [
            Path.home() / "Pictures" / "Wallpapers",
            Path.home() / "Pictures",
            Path("/usr/share/backgrounds"),
        ]

        def _update_wp_preview(path_str: str) -> None:
            p = Path(path_str) if path_str else None
            if p and p.is_file():
                pm = QPixmap(str(p))
                if not pm.isNull():
                    wp_preview.setPixmap(pm.scaled(900, 186, Qt.AspectRatioMode.KeepAspectRatio, Qt.TransformationMode.SmoothTransformation))
                    wp_status.setText(f"active: {p.name}  ({pm.width()}×{pm.height()})  ·  {p.parent}")
                    return
            wp_preview.clear()
            wp_preview.setText("no wallpaper selected  ·  pure metro canvas")
            wp_status.setText("using pure metro ambient background")

        def _select_wp(path_str: str) -> None:
            sound.play("snap")
            setattr(theme, "wallpaper_path", path_str)
            theme.save()
            wp.blockSignals(True)
            wp.setText(path_str)
            wp.blockSignals(False)
            _update_wp_preview(path_str)
            for k, btn in wp_cards.items():
                sel = (k == path_str)
                btn.setStyleSheet(
                    f"QPushButton {{ background: {theme.bg_elev}; border: {'2px solid ' + theme.accent if sel else '1px solid ' + theme.border}; padding: 2px; }}"
                    f"QPushButton:hover {{ border-color: {theme.accent}; }}"
                )

        def _scan_wallpapers(extra_dir: Path | None = None) -> None:
            while wp_grid.count():
                it = wp_grid.takeAt(0)
                w_old = it.widget()
                if w_old is not None:
                    w_old.hide()
                    w_old.setParent(None)
                    w_old.deleteLater()
            wp_cards.clear()
            dirs = ([extra_dir] if extra_dir else []) + wp_scan_dirs
            found: list[Path] = []
            seen: set[str] = set()
            for d in dirs:
                if not d.is_dir():
                    continue
                try:
                    for fp in sorted(d.rglob("*")) if d == extra_dir else sorted(d.iterdir()):
                        if fp.is_file() and fp.suffix.lower() in wp_exts:
                            sp = str(fp)
                            if sp not in seen:
                                seen.add(sp)
                                found.append(fp)
                        if len(found) >= 32:
                            break
                except OSError:
                    pass
                if len(found) >= 32:
                    break

            if not found:
                lbl = QLabel("no images found — click 'browse image…' or 'scan folder…'")
                lbl.setStyleSheet(f"color: {theme.fg_dim}; font-size: 12px; padding: 18px;")
                wp_grid.addWidget(lbl, 0, 0, 1, 4)
                return

            from PyQt6.QtCore import QSize
            from PyQt6.QtGui import QIcon
            cols = 4
            for idx, img_path in enumerate(found):
                sp = str(img_path)
                card = QPushButton()
                card.setFixedHeight(108)
                card.setCursor(Qt.CursorShape.PointingHandCursor)
                card.setToolTip(img_path.name)
                pm = QPixmap(sp)
                if not pm.isNull():
                    card.setIcon(QIcon(pm.scaled(210, 102, Qt.AspectRatioMode.KeepAspectRatioByExpanding, Qt.TransformationMode.SmoothTransformation)))
                    card.setIconSize(QSize(210, 102))
                else:
                    card.setText(img_path.name[:14])
                sel = (sp == theme.wallpaper_path)
                card.setStyleSheet(
                    f"QPushButton {{ background: {theme.bg_elev}; border: {'2px solid ' + theme.accent if sel else '1px solid ' + theme.border}; padding: 2px; }}"
                    f"QPushButton:hover {{ border-color: {theme.accent}; }}"
                )
                card.clicked.connect(lambda _=False, p_str=sp: _select_wp(p_str))
                wp_cards[sp] = card
                wp_grid.addWidget(card, idx // cols, idx % cols)
            for c in range(cols):
                wp_grid.setColumnStretch(c, 1)

        def _browse_image() -> None:
            from concourse_ui.dialog import ask_open_file
            start = str(Path.home() / "Pictures") if (Path.home() / "Pictures").is_dir() else str(Path.home())
            chosen = ask_open_file(w, start, "select wallpaper", theme.accent, (".png", ".jpg", ".jpeg", ".webp", ".bmp"))
            if chosen:
                _select_wp(chosen)
                _scan_wallpapers(Path(chosen).parent)

        def _browse_folder() -> None:
            from concourse_ui.dialog import ask_open_folder
            start = str(Path.home() / "Pictures") if (Path.home() / "Pictures").is_dir() else str(Path.home())
            chosen = ask_open_folder(w, start, "select wallpaper folder", theme.accent)
            if chosen:
                _scan_wallpapers(Path(chosen))

        wp.textChanged.connect(lambda t: (setattr(theme, "wallpaper_path", t.strip()), theme.save(), _update_wp_preview(t.strip())))
        btn_wp_browse.clicked.connect(_browse_image)
        btn_wp_folder.clicked.connect(_browse_folder)
        btn_wp_clear.clicked.connect(lambda: _select_wp(""))

        _update_wp_preview(theme.wallpaper_path)
        _scan_wallpapers()

        kw = QWidget()
        kl = QVBoxLayout(kw)
        kl.setContentsMargins(0, 8, 0, 0)
        kl.setSpacing(14)
        kl.addWidget(self._cap("TOP BAR MODE"))
        mr = QHBoxLayout()
        for mode in ("overlay", "push"):
            mb = MetroButton(mode, primary=(theme.bar_mode == mode))
            mb.clicked.connect(lambda _=False, m=mode: (setattr(theme, "bar_mode", m), theme.save()))
            mr.addWidget(mb)
        mr.addStretch(1)
        kl.addLayout(mr)
        kl.addWidget(self._cap("VISIBILITY"))
        vr = QHBoxLayout()
        for vis in ("deck", "always"):
            mb = MetroButton(vis, primary=(theme.bar_visibility == vis))
            mb.clicked.connect(lambda _=False, v=vis: (setattr(theme, "bar_visibility", v), theme.save()))
            vr.addWidget(mb)
        vr.addStretch(1)
        kl.addLayout(vr)
        kl.addStretch(1)

        self.ap_stack.addWidget(dw)
        self.ap_stack.addWidget(ww)
        self.ap_stack.addWidget(kw)
        l.addWidget(self.ap_stack, 1)
        return w

    def _build_sound(self) -> QWidget:
        w, l = self._page("sound")

        # Live PipeWire output volume slider (strictly wpctl — ZERO QtMultimedia / zero BT mic autoswitch!)
        l.addWidget(self._cap("MASTER OUTPUT VOLUME"))
        vol_pct, muted = read_wpctl_volume()
        vol_row = QHBoxLayout()
        vol_row.setSpacing(12)
        self.vol_slider = QSlider(Qt.Orientation.Horizontal)
        self.vol_slider.setRange(0, 100)
        self.vol_slider.setValue(min(100, vol_pct))
        self.vol_slider.setStyleSheet(
            f"QSlider::groove:horizontal {{ background: {theme.border_strong}; height: 4px; }}"
            f"QSlider::sub-page:horizontal {{ background: {theme.accent}; height: 4px; }}"
            f"QSlider::handle:horizontal {{ background: #ffffff; width: 14px; margin: -5px 0; border: 1px solid {theme.accent}; }}"
        )
        self.vol_lbl = QLabel(f"{vol_pct}%" + (" (muted)" if muted else ""))
        self.vol_lbl.setFixedWidth(96)
        self.vol_lbl.setStyleSheet(f"color: {theme.accent_text}; font-size: 14px; font-weight: 500;")
        btn_mute = MetroButton("unmute" if muted else "mute", primary=muted)

        def _set_vol(val: int) -> None:
            self.vol_lbl.setText(f"{val}%")
            if shutil.which("wpctl"):
                subprocess.Popen(
                    ["wpctl", "set-volume", "@DEFAULT_AUDIO_SINK@", f"{val / 100:.2f}"],
                    stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                    start_new_session=True, close_fds=True,
                )

        def _toggle_mute() -> None:
            sound.play("tick")
            if shutil.which("wpctl"):
                subprocess.run(["wpctl", "set-mute", "@DEFAULT_AUDIO_SINK@", "toggle"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
                v, m = read_wpctl_volume()
                self.vol_lbl.setText(f"{v}%" + (" (muted)" if m else ""))
                btn_mute.setText("unmute" if m else "mute")
                btn_mute.primary = m
                btn_mute.apply_theme()

        self.vol_slider.valueChanged.connect(_set_vol)
        btn_mute.clicked.connect(_toggle_mute)
        vol_row.addWidget(self.vol_slider, 1)
        vol_row.addWidget(self.vol_lbl)
        vol_row.addWidget(btn_mute)
        l.addLayout(vol_row)

        # Live PipeWire microphone input slider (strictly wpctl — never opens a duplex stream!)
        l.addWidget(self._cap("MICROPHONE INPUT VOLUME"))
        mic_pct, mic_muted = read_wpctl_volume("@DEFAULT_AUDIO_SOURCE@")
        mic_row = QHBoxLayout()
        mic_row.setSpacing(12)
        self.mic_slider = QSlider(Qt.Orientation.Horizontal)
        self.mic_slider.setRange(0, 100)
        self.mic_slider.setValue(min(100, mic_pct))
        self.mic_slider.setStyleSheet(
            f"QSlider::groove:horizontal {{ background: {theme.border_strong}; height: 4px; }}"
            f"QSlider::sub-page:horizontal {{ background: {theme.accent}; height: 4px; }}"
            f"QSlider::handle:horizontal {{ background: #ffffff; width: 14px; margin: -5px 0; border: 1px solid {theme.accent}; }}"
        )
        self.mic_lbl = QLabel(f"{mic_pct}%" + (" (muted)" if mic_muted else ""))
        self.mic_lbl.setFixedWidth(96)
        self.mic_lbl.setStyleSheet(f"color: {theme.accent_text}; font-size: 14px; font-weight: 500;")
        btn_mic_mute = MetroButton("unmute" if mic_muted else "mute", primary=mic_muted)

        def _set_mic(val: int) -> None:
            self.mic_lbl.setText(f"{val}%")
            if shutil.which("wpctl"):
                subprocess.Popen(
                    ["wpctl", "set-volume", "@DEFAULT_AUDIO_SOURCE@", f"{val / 100:.2f}"],
                    stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                    start_new_session=True, close_fds=True,
                )

        def _toggle_mic_mute() -> None:
            sound.play("tick")
            if shutil.which("wpctl"):
                subprocess.run(["wpctl", "set-mute", "@DEFAULT_AUDIO_SOURCE@", "toggle"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
                v, m = read_wpctl_volume("@DEFAULT_AUDIO_SOURCE@")
                self.mic_lbl.setText(f"{v}%" + (" (muted)" if m else ""))
                btn_mic_mute.setText("unmute" if m else "mute")
                btn_mic_mute.primary = m
                btn_mic_mute.apply_theme()

        self.mic_slider.valueChanged.connect(_set_mic)
        btn_mic_mute.clicked.connect(_toggle_mic_mute)
        mic_row.addWidget(self.mic_slider, 1)
        mic_row.addWidget(self.mic_lbl)
        mic_row.addWidget(btn_mic_mute)
        l.addLayout(mic_row)

        l.addSpacing(8)
        row = QHBoxLayout()
        row.addWidget(QLabel("ui sound effects (output-only pw-play)"))
        row.addStretch(1)
        tog = MetroToggle(theme.sounds_enabled)
        tog.toggled.connect(lambda val: (setattr(theme, "sounds_enabled", val), theme.save()))
        row.addWidget(tog)
        l.addLayout(row)

        l.addWidget(self._cap("PREVIEW CUES  ·  CUSTOM METRO SOUND PACK"))
        g = QGridLayout()
        g.setSpacing(6)
        cues = (
            "startup", "shutdown", "lock", "unlock",
            "notification", "message", "reminder", "alarm",
            "theme", "success", "error", "volume-tick",
            "brightness-tick", "toggle", "airplane-on", "airplane-off",
            "wifi-connected", "charger-in", "charger-out", "battery-low",
            "battery-critical", "device-connect", "device-disconnect", "screenshot",
            "trash-empty",
        )
        for i, cue in enumerate(cues):
            b = MetroButton(f"▶  {cue}")
            b.clicked.connect(lambda _=False, c=cue: sound.play(c))
            g.addWidget(b, i // 4, i % 4)
        l.addLayout(g)

        l.addSpacing(14)
        l.addWidget(self._cap("DEVICES & PER-APP AUDIO MIXER (PIPEWIRE / PULSE)"))
        dev_status = QLabel("")
        dev_status.setStyleSheet(f"color: {theme.fg_muted}; font-size: 12px;")
        dev_box = QVBoxLayout()
        dev_box.setSpacing(6)
        btn_rf = MetroButton("refresh audio devices & apps")
        l.addWidget(btn_rf)
        l.addLayout(dev_box)
        l.addWidget(dev_status)

        def _clear_dev_box() -> None:
            while dev_box.count():
                it = dev_box.takeAt(0)
                cw = it.widget()
                if cw is not None:
                    cw.hide(); cw.setParent(None); cw.deleteLater()

        def _refresh_audio() -> None:
            _clear_dev_box()
            if not shutil.which("pactl"):
                dev_status.setText("pactl not installed (install pipewire-pulse for per-app routing)")
                return
            try:
                sinks_out = subprocess.check_output(["pactl", "list", "short", "sinks"], text=True, stderr=subprocess.DEVNULL, timeout=2)
                sinks = [ln.split("\t")[1] for ln in sinks_out.splitlines() if len(ln.split("\t")) >= 2]
            except Exception:
                sinks = []
            try:
                def_sink = subprocess.check_output(["pactl", "get-default-sink"], text=True, stderr=subprocess.DEVNULL, timeout=2).strip()
            except Exception:
                def_sink = ""
            try:
                srcs_out = subprocess.check_output(["pactl", "list", "short", "sources"], text=True, stderr=subprocess.DEVNULL, timeout=2)
                sources = [ln.split("\t")[1] for ln in srcs_out.splitlines() if len(ln.split("\t")) >= 2 and ".monitor" not in ln]
            except Exception:
                sources = []
            try:
                def_src = subprocess.check_output(["pactl", "get-default-source"], text=True, stderr=subprocess.DEVNULL, timeout=2).strip()
            except Exception:
                def_src = ""

            if sinks:
                s_lbl = QLabel("default output device")
                s_lbl.setStyleSheet(f"color: {theme.fg_muted}; font-size: 12px;")
                dev_box.addWidget(s_lbl)
                for sk in sinks:
                    b = MetroButton(sk, primary=(sk == def_sink))
                    b.clicked.connect(lambda _=False, s=sk: (subprocess.run(["pactl", "set-default-sink", s], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL), dev_status.setText(f"output → {s}"), _refresh_audio()))
                    dev_box.addWidget(b)
            if sources:
                m_lbl = QLabel("default input device (microphone)")
                m_lbl.setStyleSheet(f"color: {theme.fg_muted}; font-size: 12px;")
                dev_box.addWidget(m_lbl)
                for sc in sources:
                    b = MetroButton(sc, primary=(sc == def_src))
                    b.clicked.connect(lambda _=False, s=sc: (subprocess.run(["pactl", "set-default-source", s], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL), dev_status.setText(f"input → {s}"), _refresh_audio()))
                    dev_box.addWidget(b)

            # Per-app playback streams (sink-inputs)
            try:
                si_out = subprocess.check_output(["pactl", "list", "sink-inputs"], text=True, stderr=subprocess.DEVNULL, timeout=2)
            except Exception:
                si_out = ""
            streams = []
            cur_id = ""
            cur_name = ""
            cur_vol = 100
            for ln in si_out.splitlines():
                s = ln.strip()
                if s.startswith("Sink Input #"):
                    if cur_id:
                        streams.append((cur_id, cur_name or f"stream #{cur_id}", cur_vol))
                    cur_id = s.split("#", 1)[1].strip()
                    cur_name = ""
                    cur_vol = 100
                elif s.startswith("application.name ="):
                    cur_name = s.split("=", 1)[1].strip().strip('"')
                elif s.startswith("Volume:") and "%" in s:
                    import re
                    m = re.search(r"(\d+)%", s)
                    if m:
                        cur_vol = int(m.group(1))
            if cur_id:
                streams.append((cur_id, cur_name or f"stream #{cur_id}", cur_vol))

            if streams:
                al = QLabel("running apps (per-app volume & mute)")
                al.setStyleSheet(f"color: {theme.fg_muted}; font-size: 12px;")
                dev_box.addWidget(al)
                for sid, sname, svol in streams:
                    card = QWidget()
                    card.setAttribute(Qt.WidgetAttribute.WA_StyledBackground, True)
                    card.setStyleSheet(f"background: {theme.bg_elev}; border: 1px solid {theme.border};")
                    cl = QHBoxLayout(card)
                    cl.setContentsMargins(14, 10, 14, 10)
                    cl.addWidget(QLabel(sname.lower()))
                    sl = QSlider(Qt.Orientation.Horizontal)
                    sl.setRange(0, 100)
                    sl.setValue(max(0, min(100, svol)))
                    sl.valueChanged.connect(lambda v, i=sid: subprocess.Popen(["pactl", "set-sink-input-volume", i, f"{v}%"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL))
                    cl.addWidget(sl, 1)
                    bm = MetroButton("mute")
                    bm.clicked.connect(lambda _=False, i=sid: subprocess.Popen(["pactl", "set-sink-input-mute", i, "toggle"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL))
                    cl.addWidget(bm)
                    dev_box.addWidget(card)
            dev_status.setText(f"{len(sinks)} output(s)  ·  {len(sources)} input(s)  ·  {len(streams)} active app stream(s)")

        btn_rf.clicked.connect(_refresh_audio)
        QTimer.singleShot(80, _refresh_audio)
        l.addStretch(1)
        return w

    def _build_network(self) -> QWidget:
        w, l = self._page("network")
        top = QHBoxLayout()
        btn_scan = MetroButton("scan wi-fi", primary=True)
        top.addWidget(btn_scan)
        top.addStretch(1)
        l.addLayout(top)

        status = QLabel("scanning interfaces…")
        status.setStyleSheet(f"color: {theme.fg_muted}; font-size: 12px;")
        dev_box = QVBoxLayout()
        dev_box.setSpacing(6)
        l.addLayout(dev_box)
        l.addWidget(status)
        l.addStretch(1)

        def _clear() -> None:
            while dev_box.count():
                it = dev_box.takeAt(0)
                w = it.widget()
                if w is not None:
                    w.hide()
                    w.setParent(None)
                    w.deleteLater()

        def _connect_wifi(ssid: str, secured: bool) -> None:
            pw = ""
            if secured:
                from concourse_ui.dialog import ask_input
                entered = ask_input(self, "wi-fi password", f"enter password for {ssid}", placeholder="password…", secret=True, ok_label="connect", accent=theme.accent)
                if entered is None:
                    return
                pw = entered
            cmd = ["nmcli", "device", "wifi", "connect", ssid]
            if pw:
                cmd.extend(["password", pw])
            status.setText(f"connecting to {ssid}…")
            sound.play("press")
            try:
                subprocess.Popen(cmd, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, start_new_session=True, close_fds=True)
                QTimer.singleShot(2500, _scan)
            except Exception as exc:
                status.setText(f"error: {exc}")

        def _scan() -> None:
            _clear()
            if not shutil.which("nmcli"):
                status.setText("nmcli not installed")
                return
            try:
                out = subprocess.check_output(
                    ["nmcli", "-t", "-f", "ACTIVE,SSID,SIGNAL,SECURITY", "device", "wifi", "list"],
                    text=True, stderr=subprocess.DEVNULL, timeout=5,
                )
            except Exception as exc:
                status.setText(f"nmcli error: {exc}")
                return
            seen: set[str] = set()
            count = 0
            for ln in out.splitlines():
                parts = ln.split(":")
                if len(parts) < 4:
                    continue
                active = (parts[0] == "yes")
                ssid = parts[1].strip()
                if not ssid or ssid in seen:
                    continue
                seen.add(ssid)
                sig = parts[2].strip()
                sec = parts[3].strip()
                secured = bool(sec and sec != "--")
                card = QWidget()
                card.setAttribute(Qt.WidgetAttribute.WA_StyledBackground, True)
                card.setStyleSheet(f"background: {theme.bg_elev}; border: 1px solid {theme.accent if active else theme.border}; border-left: 3px solid {theme.accent if active else theme.border_strong};")
                cl = QHBoxLayout(card)
                cl.setContentsMargins(16, 10, 16, 10)
                badge = "connected" if active else (f"locked ({sec})" if secured else "open")
                lbl = QLabel(f"{ssid}\n{sig}% signal  ·  {badge}")
                lbl.setStyleSheet(f"color: {theme.accent if active else theme.fg}; font-size: 14px; border: none;")
                cl.addWidget(lbl, 1)
                if not active:
                    cb = MetroButton("connect", primary=True)
                    cb.clicked.connect(lambda _=False, s=ssid, lk=secured: _connect_wifi(s, lk))
                    cl.addWidget(cb)
                dev_box.addWidget(card)
                count += 1
                if count >= 12:
                    break
            status.setText(f"{count} network(s) found")

        btn_scan.clicked.connect(_scan)
        QTimer.singleShot(80, _scan)
        return w

    def _build_display(self) -> QWidget:
        w, l = self._page("display")
        self.disp_res = "1920x1080"
        self.disp_scale = "1.0"
        self.disp_rate = "60"
        l.addWidget(self._cap("RESOLUTION"))
        rr = QHBoxLayout()
        for r in ("1920x1080", "1600x900", "1280x720", "1024x768"):
            b = MetroButton(r)
            b.clicked.connect(lambda _=False, v=r: setattr(self, "disp_res", v))
            rr.addWidget(b)
        rr.addStretch(1)
        l.addLayout(rr)
        l.addWidget(self._cap("SCALE"))
        sr = QHBoxLayout()
        for s in ("1.0", "1.25", "1.5", "2.0"):
            b = MetroButton(f"{s}×")
            b.clicked.connect(lambda _=False, v=s: setattr(self, "disp_scale", v))
            sr.addWidget(b)
        sr.addStretch(1)
        l.addLayout(sr)
        l.addWidget(self._cap("REFRESH RATE"))
        fr = QHBoxLayout()
        for hz in ("60", "120", "144", "165"):
            b = MetroButton(f"{hz} Hz")
            b.clicked.connect(lambda _=False, v=hz: setattr(self, "disp_rate", v))
            fr.addWidget(b)
        fr.addStretch(1)
        l.addLayout(fr)
        l.addWidget(self._cap("BRIGHTNESS"))
        d_bri_row = QHBoxLayout()
        d_bri = QSlider(Qt.Orientation.Horizontal)
        d_bri.setRange(10, 100)
        d_bri_val = 80
        if shutil.which("brightnessctl"):
            try:
                d_bri_val = int(subprocess.check_output(["sh", "-c", "brightnessctl -m | cut -d, -f4 | tr -d %"], text=True, stderr=subprocess.DEVNULL, timeout=1.5).strip())
            except Exception:
                pass
        d_bri.setValue(max(10, min(100, d_bri_val)))
        d_bri_lbl = QLabel(f"{d_bri.value()}%")
        d_bri_lbl.setFixedWidth(48)
        d_bri.valueChanged.connect(lambda v: (d_bri_lbl.setText(f"{v}%"), subprocess.Popen(["brightnessctl", "set", f"{v}%"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL) if shutil.which("brightnessctl") else None))
        d_bri_row.addWidget(d_bri, 1)
        d_bri_row.addWidget(d_bri_lbl)
        l.addLayout(d_bri_row)

        l.addWidget(self._cap("DETECTED MONITORS (WAYLAND / X11)"))
        mon_lbl = QLabel("detecting…")
        mon_lbl.setStyleSheet(f"color: {theme.fg_muted}; font-family: 'Noto Sans Mono'; font-size: 12px;")
        mon_lbl.setWordWrap(True)
        try:
            if shutil.which("kscreen-doctor"):
                mo = subprocess.check_output(["kscreen-doctor", "-o"], text=True, stderr=subprocess.DEVNULL, timeout=2)
                lines = [ln.strip() for ln in mo.splitlines() if any(k in ln for k in ("Output:", "enabled", "Geometry:", "Scale:"))][:12]
                mon_lbl.setText("\n".join(lines) or "no monitors reported")
            elif shutil.which("xrandr"):
                xo = subprocess.check_output(["xrandr", "--query"], text=True, stderr=subprocess.DEVNULL, timeout=2)
                lines = [ln.strip() for ln in xo.splitlines() if " connected" in ln]
                mon_lbl.setText("\n".join(lines) or "no monitors reported")
            else:
                mon_lbl.setText("kscreen-doctor / xrandr not installed")
        except Exception as exc:
            mon_lbl.setText(f"detection failed: {exc}")
        l.addWidget(mon_lbl)

        status = QLabel("")
        status.setStyleSheet(f"color: {theme.accent_text}; font-size: 12px;")
        btn_apply = MetroButton("apply", primary=True)
        btn_apply.clicked.connect(lambda: self._apply_display(status))
        l.addWidget(btn_apply)
        l.addWidget(status)
        l.addStretch(1)
        return w

    def _apply_display(self, status: QLabel) -> None:
        sound.play("snap")
        if shutil.which("kscreen-doctor") and "KDE" in os.environ.get("XDG_CURRENT_DESKTOP", ""):
            subprocess.Popen(
                ["kscreen-doctor", f"output.1.mode.{self.disp_res}@{self.disp_rate}", f"output.1.scale.{self.disp_scale}"],
                stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, start_new_session=True, close_fds=True,
            )
            status.setText(f"applied via kscreen-doctor: {self.disp_res} @{self.disp_rate}Hz ({self.disp_scale}×)")
        elif os.environ.get("NIRI_SOCKET") and shutil.which("niri"):
            subprocess.Popen(
                ["niri", "msg", "output", "*", "mode", f"{self.disp_res}@{self.disp_rate}"],
                stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, start_new_session=True, close_fds=True,
            )
            status.setText(f"applied via niri: {self.disp_res} @{self.disp_rate}Hz ({self.disp_scale}×)")
        elif os.environ.get("SWAYSOCK") and shutil.which("swaymsg"):
            subprocess.Popen(["swaymsg", "output", "*", "resolution", f"{self.disp_res}@{self.disp_rate}Hz", "scale", self.disp_scale])
            status.setText(f"applied via sway: {self.disp_res} ({self.disp_scale}×)")
        else:
            status.setText(f"saved preference: {self.disp_res} @{self.disp_rate}Hz ({self.disp_scale}×)")

    def _build_system(self) -> QWidget:
        w, l = self._page("system")

        # Live stat cards
        stats_row = QHBoxLayout()
        stats_row.setSpacing(12)
        self.mem_val = QLabel(f"{read_mem_pct()}%")
        self.bat_val = QLabel(read_battery())
        self.up_val = QLabel(read_uptime())
        for label_txt, val_lbl in (("memory", self.mem_val), ("battery", self.bat_val), ("uptime", self.up_val)):
            card = QWidget()
            card.setAttribute(Qt.WidgetAttribute.WA_StyledBackground, True)
            card.setStyleSheet(f"background: {theme.bg_elev}; border: 1px solid {theme.border}; border-left: 3px solid {theme.accent};")
            cl = QVBoxLayout(card)
            cl.setContentsMargins(16, 12, 16, 12)
            c_lbl = QLabel(label_txt)
            c_lbl.setStyleSheet(f"color: {theme.fg_muted}; font-size: 12px; border: none;")
            val_lbl.setStyleSheet(f"color: {theme.fg}; font-size: 20px; font-weight: 200; border: none;")
            cl.addWidget(c_lbl)
            cl.addWidget(val_lbl)
            stats_row.addWidget(card, 1)
        l.addLayout(stats_row)

        # Disk usage bar
        l.addWidget(self._cap("STORAGE (HOME)"))
        try:
            u = shutil.disk_usage(Path.home())
            pct = round((u.used / u.total) * 100) if u.total else 0
            d_lbl = QLabel(f"{fmt_gb(u.used)} used  /  {fmt_gb(u.total)} total  ({fmt_gb(u.free)} free)")
        except OSError:
            pct, d_lbl = 0, QLabel("unable to read disk usage")
        d_lbl.setStyleSheet(f"color: {theme.fg_muted}; font-size: 12px;")
        d_bar = QProgressBar()
        d_bar.setFixedHeight(6)
        d_bar.setTextVisible(False)
        d_bar.setValue(pct)
        d_bar.setStyleSheet(f"QProgressBar {{ background: {theme.border}; border: none; }} QProgressBar::chunk {{ background: {theme.accent}; }}")
        l.addWidget(d_lbl)
        l.addWidget(d_bar)

        # Power profile switcher (powerprofilesctl or Fedora tuned-adm)
        pp_cmd = None
        pp_profiles: list[tuple[str, str]] = []
        active_prof = ""
        if shutil.which("powerprofilesctl"):
            pp_cmd = ["powerprofilesctl", "set"]
            pp_profiles = [("power saver", "power-saver"), ("balanced", "balanced"), ("performance", "performance")]
            try:
                active_prof = subprocess.check_output(["powerprofilesctl", "get"], text=True, stderr=subprocess.DEVNULL, timeout=1.5).strip()
            except Exception:
                active_prof = ""
        elif shutil.which("tuned-adm"):
            pp_cmd = ["tuned-adm", "profile"]
            pp_profiles = [("power saver", "powersave"), ("balanced", "balanced"), ("performance", "throughput-performance")]
            try:
                out = subprocess.check_output(["tuned-adm", "active"], text=True, stderr=subprocess.DEVNULL, timeout=1.5).strip()
                if ":" in out:
                    active_prof = out.split(":", 1)[1].strip()
            except Exception:
                active_prof = ""
        if pp_cmd:
            l.addWidget(self._cap("POWER PROFILE"))
            pr = QHBoxLayout()
            p_status = QLabel(f"active: {active_prof}" if active_prof else "")
            p_status.setStyleSheet(f"color: {theme.accent_text}; font-size: 12px;")
            for label, prof in pp_profiles:
                pb = MetroButton(label, primary=(prof == active_prof))
                pb.clicked.connect(lambda _=False, cmd=pp_cmd, pf=prof, lbl=label: (
                    sound.play("tick"),
                    subprocess.Popen(cmd + [pf], stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, start_new_session=True, close_fds=True),
                    p_status.setText(f"active: {pf} ({lbl})"),
                ))
                pr.addWidget(pb)
            pr.addStretch(1)
            l.addLayout(pr)
            l.addWidget(p_status)

        t = QTimer(self)
        t.setInterval(4000)
        t.timeout.connect(lambda: (
            self.mem_val.setText(f"{read_mem_pct()}%"),
            self.bat_val.setText(read_battery()),
            self.up_val.setText(read_uptime()),
        ))
        t.start()

        l.addWidget(self._cap("ENVIRONMENT"))
        info = QLabel(
            f"host: {socket.gethostname()}\n"
            f"user: {getpass.getuser()}\n"
            f"kernel: {platform.release()}\n"
            f"desktop: {os.environ.get('XDG_CURRENT_DESKTOP', 'unknown')}\n"
            f"session: {os.environ.get('XDG_SESSION_TYPE', 'unknown')}\n"
            f"config: ~/.config/concourse/settings.json"
        )
        info.setStyleSheet(f"color: {theme.fg_muted}; font-family: 'Noto Sans Mono', monospace; font-size: 12px;")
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
        nm.setStyleSheet(f"color: {theme.fg}; font-size: 14px;")
        row.addWidget(nm)
        row.addStretch(1)
        l.addLayout(row)
        l.addWidget(self._cap("LOCK TIMEOUT"))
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
        l.addWidget(self._cap("SHORTCUT OVERRIDES"))

        def _add_toggle(label_txt: str, attr: str) -> None:
            row = QHBoxLayout()
            lbl = QLabel(label_txt)
            lbl.setStyleSheet(f"color: {theme.fg}; font-size: 14px; font-weight: 400;")
            tog = MetroToggle(bool(getattr(theme, attr)))
            tog.toggled.connect(lambda on, a=attr: (setattr(theme, a, on), theme.save()))
            row.addWidget(lbl, 1)
            row.addWidget(tog)
            l.addLayout(row)

        _add_toggle("swap super ↔ ctrl pull-up (testing mode)", "dev_swap_ctrl_super")
        _add_toggle("glass sheen across suite", "glass_mode")
        _add_toggle("reduce motion", "reduce_motion")

        l.addSpacing(12)
        l.addWidget(self._cap("COMPONENT TRIGGERS"))
        status = QLabel("trigger individual concourse shell components directly")
        status.setStyleSheet(f"color: {theme.fg_muted}; font-size: 12px;")
        grid = QGridLayout()
        grid.setSpacing(8)
        shell_dir = active_shell_dir()
        actions = [
            ("toggle deck", ["quickshell", "-p", shell_dir, "ipc", "call", "metro", "toggleDeck"]),
            ("toggle search", ["quickshell", "-p", shell_dir, "ipc", "call", "metro", "toggleSearch"]),
            ("toggle panorama", ["quickshell", "-p", shell_dir, "ipc", "call", "metro", "toggleTasks"]),
            ("toggle taskbar", ["quickshell", "-p", shell_dir, "ipc", "call", "metro", "toggleTaskbar"]),
            ("toggle quick settings", ["quickshell", "-p", shell_dir, "ipc", "call", "metro", "toggleQuickSettings"]),
            ("toggle app menu", ["quickshell", "-p", shell_dir, "ipc", "call", "metro", "toggleAppMenu"]),
            ("test notification", ["quickshell", "-p", shell_dir, "ipc", "call", "metro", "pushNotification", "control", "hello from concourse — toast popups are live"]),
            ("reconfigure kwin", ["qdbus-qt6", "org.kde.KWin", "/KWin", "reconfigure"]),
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

        l.addSpacing(12)
        l.addWidget(self._cap("DIALOG & PROMPT PREVIEWS"))
        pgrid = QGridLayout()
        pgrid.setSpacing(8)

        def _test_save():
            from concourse_ui.dialog import ask_save_changes
            res = ask_save_changes(self, "notes.txt", theme.accent)
            status.setText(f"save changes result: {res}")

        def _test_open_with():
            from concourse_ui.dialog import ask_open_with
            res = ask_open_with(self, "report.pdf", [("firefox", "firefox"), ("okular", "okular"), ("manifest", "manifest"), ("more", "more apps…")], theme.accent, show_remember=True)
            status.setText(f"open with result: {res}")

        def _test_confirm():
            from concourse_ui.dialog import ask_confirm
            res = ask_confirm(self, "log out?", "any unsaved work will be closed.", theme.accent)
            status.setText(f"confirm result: {res}")

        def _test_save_as():
            from concourse_ui.dialog import ask_save_file
            res = ask_save_file(self, str(Path.home() / "Documents" / "report.pdf"), "save as", theme.accent)
            status.setText(f"save as result: {res or 'cancelled'}")

        def _test_open_file():
            from concourse_ui.dialog import ask_open_file
            res = ask_open_file(self, str(Path.home() / "Downloads"), "open file", theme.accent)
            status.setText(f"open file result: {res or 'cancelled'}")

        def _test_input():
            from concourse_ui.dialog import ask_input
            res = ask_input(self, "rename", "enter a new name", initial="draft.md", placeholder="file name…", ok_label="rename", accent=theme.accent)
            status.setText(f"input result: {res or 'cancelled'}")

        for i, (lbl, fn) in enumerate([
            ("test: save changes", _test_save),
            ("test: open with", _test_open_with),
            ("test: confirm", _test_confirm),
            ("test: save as", _test_save_as),
            ("test: open file", _test_open_file),
            ("test: input prompt", _test_input),
        ]):
            pb = MetroButton(lbl)
            pb.clicked.connect(lambda _=False, f=fn: f())
            pgrid.addWidget(pb, i // 3, i % 3)
        l.addLayout(pgrid)
        l.addStretch(1)
        return w

    def _build_bluetooth(self) -> QWidget:
        w, l = self._page("bluetooth")
        status = QLabel("checking bluetoothctl…")
        status.setStyleSheet(f"color: {theme.fg_muted}; font-size: 12px;")

        top_row = QHBoxLayout()
        btn_on = MetroButton("power on", primary=True)
        btn_off = MetroButton("power off")
        btn_scan = MetroButton("scan nearby (8s)")
        btn_pair_mac = MetroButton("pair by mac…")
        btn_disc = MetroButton("discoverable on")
        btn_refresh = MetroButton("refresh")
        top_row.addWidget(btn_on)
        top_row.addWidget(btn_off)
        top_row.addWidget(btn_scan)
        top_row.addWidget(btn_pair_mac)
        top_row.addWidget(btn_disc)
        top_row.addWidget(btn_refresh)
        top_row.addStretch(1)
        l.addLayout(top_row)

        l.addWidget(self._cap("PAIRED DEVICES"))
        paired_box = QVBoxLayout()
        paired_box.setSpacing(6)
        l.addLayout(paired_box)

        l.addSpacing(10)
        l.addWidget(self._cap("NEARBY / DISCOVERED"))
        nearby_box = QVBoxLayout()
        nearby_box.setSpacing(6)
        l.addLayout(nearby_box)

        l.addWidget(status)
        l.addStretch(1)

        def _clear_layout(box: QVBoxLayout) -> None:
            while box.count():
                it = box.takeAt(0)
                cw = it.widget()
                if cw is not None:
                    cw.hide()
                    cw.setParent(None)
                    cw.deleteLater()

        def _run_bt(args: list[str], msg: str, delay_ms: int = 1200) -> None:
            try:
                subprocess.Popen(
                    ["bluetoothctl", *args],
                    stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                    start_new_session=True, close_fds=True,
                )
                status.setText(msg)
                QTimer.singleShot(delay_ms, _refresh)
            except Exception as exc:
                status.setText(f"error: {exc}")

        def _pair_and_connect(mac: str, name: str) -> None:
            status.setText(f"pairing & connecting {name.lower()}…")
            def _worker():
                try:
                    script = f"agent NoInputNoOutput\ndefault-agent\npair {mac}\ntrust {mac}\nconnect {mac}\nquit\n"
                    subprocess.run(["bluetoothctl"], input=script, capture_output=True, text=True, timeout=25)
                except Exception:
                    pass
            import threading
            threading.Thread(target=_worker, daemon=True).start()
            QTimer.singleShot(5000, _refresh)

        def _forget_device(mac: str, name: str) -> None:
            from concourse_ui.dialog import ask_confirm
            if ask_confirm(self, "forget device?", f"remove pairing for {name} ({mac})?", theme.accent):
                _run_bt(["remove", mac], f"removing {name.lower()}…", 1000)

        def _scan_nearby() -> None:
            if not shutil.which("bluetoothctl"):
                status.setText("bluetoothctl not installed")
                return
            btn_scan.setEnabled(False)
            status.setText("scanning for nearby bluetooth devices (8s)…")
            import threading
            def _do_scan():
                try:
                    subprocess.run(["bluetoothctl", "--timeout", "8", "scan", "on"], capture_output=True, text=True, timeout=12)
                except Exception:
                    pass
            threading.Thread(target=_do_scan, daemon=True).start()
            QTimer.singleShot(8500, lambda: (btn_scan.setEnabled(True), _refresh()))

        def _make_card(mac: str, name: str, paired: bool, connected: bool) -> QWidget:
            card = QWidget()
            card.setAttribute(Qt.WidgetAttribute.WA_StyledBackground, True)
            card.setStyleSheet(
                f"background: {theme.bg_elev}; "
                f"border: 1px solid {theme.accent if connected else theme.border}; "
                f"border-left: 3px solid {theme.accent if connected else theme.border_strong};"
            )
            cl = QHBoxLayout(card)
            cl.setContentsMargins(16, 12, 16, 12)
            state_txt = "connected" if connected else ("paired" if paired else "available")
            lbl = QLabel(f"{name.lower()}\n{mac}  ·  {state_txt}")
            lbl.setStyleSheet(f"color: {theme.accent_text if connected else theme.fg}; font-size: 13px; border: none;")
            cl.addWidget(lbl, 1)
            if paired:
                action_btn = MetroButton("disconnect" if connected else "connect", primary=not connected)
                if connected:
                    action_btn.clicked.connect(lambda _=False, m=mac, n=name: _run_bt(["disconnect", m], f"disconnecting {n.lower()}…"))
                else:
                    action_btn.clicked.connect(lambda _=False, m=mac, n=name: _run_bt(["connect", m], f"connecting {n.lower()}…"))
                cl.addWidget(action_btn)
                forget_btn = MetroButton("forget")
                forget_btn.clicked.connect(lambda _=False, m=mac, n=name: _forget_device(m, n))
                cl.addWidget(forget_btn)
            else:
                pair_btn = MetroButton("pair & connect", primary=True)
                pair_btn.clicked.connect(lambda _=False, m=mac, n=name: _pair_and_connect(m, n))
                cl.addWidget(pair_btn)
            return card

        def _refresh() -> None:
            _clear_layout(paired_box)
            _clear_layout(nearby_box)
            if not shutil.which("bluetoothctl"):
                status.setText("bluetoothctl not installed")
                return
            powered = False
            try:
                show_out = subprocess.check_output(["bluetoothctl", "show"], text=True, stderr=subprocess.DEVNULL, timeout=3)
                powered = "Powered: yes" in show_out
                all_out = subprocess.check_output(["bluetoothctl", "devices"], text=True, stderr=subprocess.DEVNULL, timeout=3)
                paired_out = subprocess.check_output(["bluetoothctl", "devices", "Paired"], text=True, stderr=subprocess.DEVNULL, timeout=3)
            except Exception as exc:
                status.setText(f"unable to query bluetooth: {exc}")
                return

            paired_macs = set()
            for ln in paired_out.splitlines():
                parts = ln.strip().split(" ", 2)
                if len(parts) >= 2 and parts[0] == "Device":
                    paired_macs.add(parts[1])

            p_count = 0
            n_count = 0
            for ln in all_out.splitlines():
                parts = ln.strip().split(" ", 2)
                if len(parts) < 3 or parts[0] != "Device":
                    continue
                mac, name = parts[1], parts[2]
                is_paired = mac in paired_macs
                connected = False
                if is_paired:
                    try:
                        info = subprocess.check_output(["bluetoothctl", "info", mac], text=True, stderr=subprocess.DEVNULL, timeout=2)
                        connected = "Connected: yes" in info
                    except Exception:
                        pass
                    paired_box.addWidget(_make_card(mac, name, True, connected))
                    p_count += 1
                else:
                    # Skip unnamed raw MAC-only advertisements unless user scans
                    if name.replace(":", "-").lower() == mac.replace(":", "-").lower():
                        continue
                    nearby_box.addWidget(_make_card(mac, name, False, False))
                    n_count += 1

            if p_count == 0:
                empty_p = QLabel("no paired devices")
                empty_p.setStyleSheet(f"color: {theme.fg_dim}; font-size: 13px;")
                paired_box.addWidget(empty_p)
            if n_count == 0:
                empty_n = QLabel("no nearby devices discovered — click scan nearby (8s)")
                empty_n.setStyleSheet(f"color: {theme.fg_dim}; font-size: 13px;")
                nearby_box.addWidget(empty_n)
            status.setText(f"bluetooth {'on' if powered else 'off'}  ·  {p_count} paired  ·  {n_count} nearby")

        btn_on.clicked.connect(lambda: _run_bt(["power", "on"], "turning bluetooth on…"))
        btn_off.clicked.connect(lambda: _run_bt(["power", "off"], "turning bluetooth off…"))
        btn_scan.clicked.connect(_scan_nearby)
        def _pair_mac_prompt() -> None:
            from concourse_ui.dialog import ask_input
            mac = ask_input(self, "pair bluetooth device", "enter MAC address (e.g. AA:BB:CC:DD:EE:FF)", placeholder="XX:XX:XX:XX:XX:XX", ok_label="pair", accent=theme.accent)
            if mac and mac.strip():
                _pair_and_connect(mac.strip().upper(), mac.strip().upper())
        btn_pair_mac.clicked.connect(_pair_mac_prompt)
        btn_disc.clicked.connect(lambda: _run_bt(["discoverable", "on"], "device is now discoverable for 3 minutes"))
        btn_refresh.clicked.connect(_refresh)
        QTimer.singleShot(50, _refresh)
        return w

    def _build_datetime(self) -> QWidget:
        import datetime
        w, l = self._page("date & time")

        clock_lbl = QLabel("")
        clock_lbl.setStyleSheet(f"color: {theme.fg}; font-family: 'Open Sans'; font-size: 46px; font-weight: 300;")
        date_lbl = QLabel("")
        date_lbl.setStyleSheet(f"color: {theme.accent_text}; font-family: 'Noto Sans Mono'; font-size: 13px;")
        l.addWidget(clock_lbl)
        l.addWidget(date_lbl)
        l.addSpacing(12)

        status = QLabel("")
        status.setStyleSheet(f"color: {theme.fg_muted}; font-size: 12px;")

        l.addWidget(self._cap("CLOCK FORMAT (GLOBAL — DECK, TASKBAR & CONTROL)"))
        r_24 = QHBoxLayout()
        r_24.addWidget(QLabel("24-hour clock format (off = 12-hour am/pm)"))
        r_24.addStretch(1)
        t_24 = MetroToggle(theme.clock_24h)
        t_24.toggled.connect(lambda v: (setattr(theme, "clock_24h", v), theme.save(), _tick(), status.setText("clock set to 24-hour" if v else "clock set to 12-hour (am/pm)")))
        r_24.addWidget(t_24)
        l.addLayout(r_24)

        r_sec = QHBoxLayout()
        r_sec.addWidget(QLabel("show seconds in clock"))
        r_sec.addStretch(1)
        t_sec = MetroToggle(theme.clock_show_seconds)
        t_sec.toggled.connect(lambda v: (setattr(theme, "clock_show_seconds", v), theme.save(), _tick(), status.setText("seconds shown" if v else "seconds hidden")))
        r_sec.addWidget(t_sec)
        l.addLayout(r_sec)

        l.addSpacing(8)
        l.addWidget(self._cap("AUTOMATIC TIME (NTP)"))
        ntp_row = QHBoxLayout()
        ntp_lbl = QLabel("set date & time automatically")
        ntp_row.addWidget(ntp_lbl)
        ntp_row.addStretch(1)
        ntp_on = False
        tz_cur = "UTC"
        try:
            td = subprocess.check_output(["timedatectl", "show"], text=True, stderr=subprocess.DEVNULL, timeout=2)
            for ln in td.splitlines():
                if ln.startswith("NTP="):
                    ntp_on = ln.split("=", 1)[1].strip() == "yes"
                elif ln.startswith("Timezone="):
                    tz_cur = ln.split("=", 1)[1].strip()
        except Exception:
            pass
        ntp_tog = MetroToggle(ntp_on)
        def _set_ntp(val: bool) -> None:
            try:
                res = subprocess.run(["timedatectl", "set-ntp", "true" if val else "false"], capture_output=True, text=True, timeout=10)
                status.setText("automatic time updated" if res.returncode == 0 else (res.stderr.strip() or "permission denied"))
            except Exception as exc:
                status.setText(f"failed: {exc}")
        ntp_tog.toggled.connect(_set_ntp)
        ntp_row.addWidget(ntp_tog)
        l.addLayout(ntp_row)

        l.addSpacing(8)
        l.addWidget(self._cap("TIMEZONE"))
        tz_lbl = QLabel(f"current:  {tz_cur}")
        tz_lbl.setStyleSheet(f"color: {theme.fg}; font-family: 'Noto Sans Mono'; font-size: 13px;")
        l.addWidget(tz_lbl)

        tz_btns = QHBoxLayout()
        def _set_tz(zone: str) -> None:
            try:
                res = subprocess.run(["timedatectl", "set-timezone", zone], capture_output=True, text=True, timeout=15)
                if res.returncode == 0:
                    tz_lbl.setText(f"current:  {zone}")
                    status.setText(f"timezone set to {zone}")
                else:
                    status.setText(res.stderr.strip() or "failed to set timezone")
            except Exception as exc:
                status.setText(f"failed: {exc}")

        for z_lbl, z_val in (("UTC", "UTC"), ("India (IST)", "Asia/Kolkata"), ("US East", "America/New_York"), ("US West", "America/Los_Angeles"), ("London", "Europe/London")):
            b = MetroButton(z_lbl)
            b.clicked.connect(lambda _=False, z=z_val: _set_tz(z))
            tz_btns.addWidget(b)
        b_custom = MetroButton("custom…", primary=True)
        def _custom_tz() -> None:
            from concourse_ui.dialog import ask_input
            val = ask_input(self, "set timezone", "enter an IANA timezone (e.g. Asia/Tokyo, Europe/Berlin)", initial=tz_cur, placeholder="Region/City", ok_label="apply", accent=theme.accent)
            if val and val.strip():
                _set_tz(val.strip())
        b_custom.clicked.connect(_custom_tz)
        tz_btns.addWidget(b_custom)
        tz_btns.addStretch(1)
        l.addLayout(tz_btns)

        l.addSpacing(8)
        l.addWidget(self._cap("MANUAL DATE / TIME"))
        b_man = MetroButton("set date & time manually…")
        def _manual_time() -> None:
            from concourse_ui.dialog import ask_input
            now_s = datetime.datetime.now().strftime("%Y-%m-%d %H:%M:%S")
            val = ask_input(self, "set date & time", "format: YYYY-MM-DD HH:MM:SS (disable NTP first)", initial=now_s, ok_label="apply", accent=theme.accent)
            if val and val.strip():
                try:
                    res = subprocess.run(["timedatectl", "set-time", val.strip()], capture_output=True, text=True, timeout=15)
                    status.setText("time updated" if res.returncode == 0 else (res.stderr.strip() or "failed"))
                except Exception as exc:
                    status.setText(f"failed: {exc}")
        b_man.clicked.connect(_manual_time)
        l.addWidget(b_man)

        l.addWidget(status)
        l.addStretch(1)

        def _tick() -> None:
            now = datetime.datetime.now()
            if theme.clock_24h:
                fmt = "%H:%M:%S" if theme.clock_show_seconds else "%H:%M"
            else:
                fmt = "%I:%M:%S %p" if theme.clock_show_seconds else "%I:%M %p"
            clock_lbl.setText(now.strftime(fmt).lower())
            date_lbl.setText(now.strftime("%A, %B %d, %Y"))
        _tick()
        t = QTimer(w)
        t.setInterval(1000)
        t.timeout.connect(_tick)
        t.start()
        return w

    def _build_default_apps(self) -> QWidget:
        w, l = self._page("default apps")
        status = QLabel("defaults sync with xdg-mime and concourse-open.py")
        status.setStyleSheet(f"color: {theme.fg_muted}; font-size: 12px;")

        l.addWidget(self._cap("SYSTEM MIME DEFAULTS"))
        rows_box = QVBoxLayout()
        rows_box.setSpacing(6)
        l.addLayout(rows_box)

        l.addSpacing(12)
        l.addWidget(self._cap("PER-EXTENSION OVERRIDES (e.g. .fcstd → freecad)"))
        ext_box = QVBoxLayout()
        ext_box.setSpacing(6)
        l.addLayout(ext_box)

        l.addWidget(status)
        l.addStretch(1)

        mru_path = Path.home() / ".config" / "concourse" / "open-with-mru.json"
        categories = [
            ("web browser", "text/html"),
            ("folders / files", "inode/directory"),
            ("plain text", "text/plain"),
            ("pdf documents", "application/pdf"),
            ("images", "image/png"),
            ("archives (.zip)", "application/zip"),
            ("audio", "audio/mpeg"),
            ("video", "video/mp4"),
        ]

        def _clear(box: QVBoxLayout) -> None:
            while box.count():
                it = box.takeAt(0)
                cw = it.widget()
                if cw is not None:
                    cw.hide(); cw.setParent(None); cw.deleteLater()

        def _list_desktop_apps() -> list[tuple[str, str]]:
            out = []
            seen = set()
            for base in (Path.home() / ".local/share/applications", Path("/usr/share/applications")):
                if not base.is_dir():
                    continue
                for fp in sorted(base.glob("*.desktop")):
                    if fp.name in seen:
                        continue
                    try:
                        name = ""
                        in_e = False
                        for ln in fp.read_text(encoding="utf-8", errors="ignore").splitlines():
                            s = ln.strip()
                            if s.startswith("["):
                                in_e = (s == "[Desktop Entry]")
                                continue
                            if in_e and s.startswith("Name=") and not name:
                                name = s.split("=", 1)[1].strip()
                            if in_e and s.startswith("NoDisplay=true"):
                                name = ""
                                break
                        if name:
                            seen.add(fp.name)
                            out.append((fp.name, name.lower()))
                    except Exception:
                        continue
            out.sort(key=lambda x: x[1])
            return out

        def _change_mime(label: str, mime: str) -> None:
            from concourse_ui.dialog import ask_input
            val = ask_input(self, f"default for {label}", f"enter .desktop id for {mime} (e.g. org.mozilla.firefox.desktop)", placeholder="app.desktop", ok_label="set default", accent=theme.accent)
            if val and val.strip():
                did = val.strip()
                if not did.endswith(".desktop"):
                    did += ".desktop"
                try:
                    res = subprocess.run(["xdg-mime", "default", did, mime], capture_output=True, text=True, timeout=5)
                    status.setText(f"set {mime} → {did}" if res.returncode == 0 else (res.stderr.strip() or "failed"))
                except Exception as exc:
                    status.setText(f"failed: {exc}")
                _refresh()

        def _clear_ext(ext_k: str) -> None:
            try:
                data = json.loads(mru_path.read_text(encoding="utf-8")) if mru_path.is_file() else {}
                data.get("ext_defaults", {}).pop(ext_k, None)
                mru_path.write_text(json.dumps(data, indent=2), encoding="utf-8")
                status.setText(f"cleared override for {ext_k}")
            except Exception as exc:
                status.setText(f"failed: {exc}")
            _refresh()

        def _refresh() -> None:
            _clear(rows_box)
            _clear(ext_box)
            for label, mime in categories:
                cur = "unset"
                if shutil.which("xdg-mime"):
                    try:
                        cur = subprocess.check_output(["xdg-mime", "query", "default", mime], text=True, stderr=subprocess.DEVNULL, timeout=1.5).strip() or "unset"
                    except Exception:
                        pass
                card = QWidget()
                card.setAttribute(Qt.WidgetAttribute.WA_StyledBackground, True)
                card.setStyleSheet(f"background: {theme.bg_elev}; border: 1px solid {theme.border};")
                cl = QHBoxLayout(card)
                cl.setContentsMargins(16, 10, 16, 10)
                lbl = QLabel(f"{label}  ·  {mime}")
                lbl.setStyleSheet(f"color: {theme.fg}; font-size: 13px; border: none;")
                val = QLabel(cur)
                val.setStyleSheet(f"color: {theme.accent_text}; font-family: 'Noto Sans Mono'; font-size: 12px; border: none;")
                btn = MetroButton("change")
                btn.clicked.connect(lambda _=False, lb=label, m=mime: _change_mime(lb, m))
                cl.addWidget(lbl, 1)
                cl.addWidget(val)
                cl.addWidget(btn)
                rows_box.addWidget(card)

            ext_defs = {}
            try:
                if mru_path.is_file():
                    ext_defs = json.loads(mru_path.read_text(encoding="utf-8")).get("ext_defaults", {})
            except Exception:
                ext_defs = {}
            if not ext_defs:
                emp = QLabel("no per-extension overrides saved yet (check 'always open with' in Index)")
                emp.setStyleSheet(f"color: {theme.fg_dim}; font-size: 12px;")
                ext_box.addWidget(emp)
            else:
                for ek, did in sorted(ext_defs.items()):
                    card = QWidget()
                    card.setAttribute(Qt.WidgetAttribute.WA_StyledBackground, True)
                    card.setStyleSheet(f"background: {theme.bg_elev}; border: 1px solid {theme.border};")
                    cl = QHBoxLayout(card)
                    cl.setContentsMargins(16, 10, 16, 10)
                    lbl = QLabel(f"{ek}  →  {did}")
                    lbl.setStyleSheet(f"color: {theme.fg}; font-family: 'Noto Sans Mono'; font-size: 12px; border: none;")
                    btn = MetroButton("clear")
                    btn.clicked.connect(lambda _=False, k=ek: _clear_ext(k))
                    cl.addWidget(lbl, 1)
                    cl.addWidget(btn)
                    ext_box.addWidget(card)

        QTimer.singleShot(50, _refresh)
        return w

    def _build_input(self) -> QWidget:
        import configparser
        w, l = self._page("input & touchpad")
        cfg_path = Path.home() / ".config" / "concourse-kwin" / "kcminputrc"
        status = QLabel("changes write to isolated ~/.config/concourse-kwin/kcminputrc")
        status.setStyleSheet(f"color: {theme.fg_muted}; font-size: 12px;")

        cp = configparser.ConfigParser()
        cp.optionxform = str  # preserve KDE key casing
        tp_sec = ""
        if cfg_path.is_file():
            try:
                cp.read(cfg_path, encoding="utf-8")
                for sec in cp.sections():
                    if "touchpad" in sec.lower():
                        tp_sec = sec
                        break
            except Exception:
                pass

        nat_on = cp.get(tp_sec, "NaturalScroll", fallback="true").lower() == "true" if tp_sec else True
        tap_on = cp.get(tp_sec, "TapToClick", fallback="false").lower() == "true" if tp_sec else False
        dwt_on = cp.get(tp_sec, "DisableWhileTyping", fallback="true").lower() == "true" if tp_sec else True
        accel_val = 0.0
        if tp_sec:
            try:
                accel_val = float(cp.get(tp_sec, "PointerAcceleration", fallback="0.0"))
            except Exception:
                accel_val = 0.0

        def _apply_live_tp(dbus_prop: str, variant_str: str) -> None:
            script = (
                "for s in $(qdbus-qt6 org.kde.KWin /org/kde/KWin/InputDevice "
                "org.freedesktop.DBus.Properties.Get org.kde.KWin.InputDeviceManager devicesSysNames 2>/dev/null); do "
                "tp=$(qdbus-qt6 org.kde.KWin \"/org/kde/KWin/InputDevice/$s\" "
                "org.freedesktop.DBus.Properties.Get org.kde.KWin.InputDevice touchpad 2>/dev/null); "
                f"[ \"$tp\" = true ] && gdbus call --session --dest org.kde.KWin --object-path \"/org/kde/KWin/InputDevice/$s\" "
                f"--method org.freedesktop.DBus.Properties.Set org.kde.KWin.InputDevice {dbus_prop} '{variant_str}' >/dev/null 2>&1; done"
            )
            subprocess.Popen(["sh", "-c", script], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, start_new_session=True)

        def _write_tp(key: str, val: str) -> None:
            if not tp_sec:
                status.setText("no touchpad section found in kcminputrc")
                return
            try:
                cp.set(tp_sec, key, val)
                with cfg_path.open("w", encoding="utf-8") as fh:
                    cp.write(fh, space_around_delimiters=False)
                # Apply instantaneously on running KWin InputDevice via DBus
                prop_map = {
                    "NaturalScroll": ("naturalScroll", f"<{val.lower()}>"),
                    "TapToClick": ("tapToClick", f"<{val.lower()}>"),
                    "DisableWhileTyping": ("disableWhileTyping", f"<{val.lower()}>"),
                    "PointerAcceleration": ("pointerAcceleration", f"<double {val}>"),
                }
                if key in prop_map:
                    _apply_live_tp(*prop_map[key])
                status.setText(f"applied live & saved {key}={val}")
            except Exception as exc:
                status.setText(f"failed: {exc}")

        l.addWidget(self._cap(tp_sec or "TOUCHPAD"))
        r1 = QHBoxLayout()
        r1.addWidget(QLabel("natural scrolling"))
        r1.addStretch(1)
        t_nat = MetroToggle(nat_on)
        t_nat.toggled.connect(lambda v: _write_tp("NaturalScroll", "true" if v else "false"))
        r1.addWidget(t_nat)
        l.addLayout(r1)

        r2 = QHBoxLayout()
        r2.addWidget(QLabel("tap to click"))
        r2.addStretch(1)
        t_tap = MetroToggle(tap_on)
        t_tap.toggled.connect(lambda v: _write_tp("TapToClick", "true" if v else "false"))
        r2.addWidget(t_tap)
        l.addLayout(r2)

        r3 = QHBoxLayout()
        r3.addWidget(QLabel("disable touchpad while typing"))
        r3.addStretch(1)
        t_dwt = MetroToggle(dwt_on)
        t_dwt.toggled.connect(lambda v: _write_tp("DisableWhileTyping", "true" if v else "false"))
        r3.addWidget(t_dwt)
        l.addLayout(r3)

        r4 = QHBoxLayout()
        r4.addWidget(QLabel("pointer speed"))
        p_sl = QSlider(Qt.Orientation.Horizontal)
        p_sl.setRange(-10, 10)
        p_sl.setValue(max(-10, min(10, round(accel_val * 10))))
        p_lbl = QLabel(f"{p_sl.value() / 10:.1f}")
        p_lbl.setFixedWidth(40)
        p_sl.valueChanged.connect(lambda v: p_lbl.setText(f"{v / 10:.1f}"))
        p_sl.sliderReleased.connect(lambda: _write_tp("PointerAcceleration", f"{p_sl.value() / 10:.2f}"))
        r4.addWidget(p_sl, 1)
        r4.addWidget(p_lbl)
        l.addLayout(r4)

        l.addSpacing(8)
        l.addWidget(self._cap("KEYBOARD REPEAT"))
        kb_sec = "Keyboard"
        kb_delay = cp.get(kb_sec, "RepeatDelay", fallback="600")
        kb_rate = cp.get(kb_sec, "RepeatRate", fallback="25")
        kr = QHBoxLayout()
        kr.addWidget(QLabel("repeat rate (chars/sec):"))
        for r_v in ("20", "25", "35", "50"):
            rb = MetroButton(r_v, primary=(kb_rate == r_v))
            def _set_kb(v: str) -> None:
                try:
                    cp.setdefault(kb_sec, {})
                    cp.set(kb_sec, "RepeatRate", v)
                    with cfg_path.open("w", encoding="utf-8") as fh:
                        cp.write(fh, space_around_delimiters=False)
                    status.setText(f"keyboard RepeatRate={v}")
                except Exception as exc:
                    status.setText(f"failed: {exc}")
            rb.clicked.connect(lambda _=False, v=r_v: _set_kb(v))
            kr.addWidget(rb)
        kr.addStretch(1)
        l.addLayout(kr)
        kd_note = QLabel(f"current repeat delay: {kb_delay} ms")
        kd_note.setStyleSheet(f"color: {theme.fg_dim}; font-size: 12px;")
        l.addWidget(kd_note)

        l.addSpacing(8)
        b_re = MetroButton("reconfigure kwin", primary=True)
        b_re.clicked.connect(lambda: (subprocess.Popen(["qdbus-qt6", "org.kde.KWin", "/KWin", "reconfigure"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL), status.setText("kwin reconfigured")))
        l.addWidget(b_re)
        l.addWidget(status)
        l.addStretch(1)
        return w

    def _build_power(self) -> QWidget:
        w, l = self._page("power & battery")
        status = QLabel("")
        status.setStyleSheet(f"color: {theme.fg_muted}; font-size: 12px;")

        # Live battery health / capacity readout
        bat_dirs = sorted(Path("/sys/class/power_supply").glob("BAT*")) if Path("/sys/class/power_supply").is_dir() else []
        if bat_dirs:
            bd = bat_dirs[0]
            def _rf(name: str) -> str:
                fp = bd / name
                return fp.read_text(encoding="utf-8", errors="ignore").strip() if fp.is_file() else ""
            cap = _rf("capacity")
            st = _rf("status").lower()
            cycles = _rf("cycle_count") or "—"
            ef = _rf("energy_full") or _rf("charge_full")
            ed = _rf("energy_full_design") or _rf("charge_full_design")
            health = "—"
            if ef.isdigit() and ed.isdigit() and int(ed) > 0:
                health = f"{round(int(ef) / int(ed) * 100)}%"
            card = QWidget()
            card.setAttribute(Qt.WidgetAttribute.WA_StyledBackground, True)
            card.setStyleSheet(f"background: {theme.bg_elev}; border-left: 3px solid {theme.accent};")
            cl = QVBoxLayout(card)
            cl.setContentsMargins(20, 16, 20, 16)
            big = QLabel(f"{cap}%  ·  {st}" if cap else "battery present")
            big.setStyleSheet(f"color: {theme.fg}; font-size: 26px; font-weight: 300; border: none;")
            sub = QLabel(f"health {health}   ·   cycles {cycles}")
            sub.setStyleSheet(f"color: {theme.fg_muted}; font-family: 'Noto Sans Mono'; font-size: 12px; border: none;")
            cl.addWidget(big)
            cl.addWidget(sub)
            l.addWidget(card)
        else:
            nb = QLabel("desktop / AC power (no battery detected)")
            nb.setStyleSheet(f"color: {theme.fg_muted}; font-size: 13px;")
            l.addWidget(nb)

        l.addSpacing(8)
        l.addWidget(self._cap("POWER PROFILE"))
        prof_row = QHBoxLayout()
        cur_prof = ""
        if shutil.which("powerprofilesctl"):
            try:
                cur_prof = subprocess.check_output(["powerprofilesctl", "get"], text=True, stderr=subprocess.DEVNULL, timeout=2).strip()
            except Exception:
                pass
        def _set_prof(p: str) -> None:
            if shutil.which("powerprofilesctl"):
                res = subprocess.run(["powerprofilesctl", "set", p], capture_output=True, text=True, timeout=5)
                status.setText(f"power profile set to {p}" if res.returncode == 0 else (res.stderr.strip() or "failed"))
            else:
                status.setText("powerprofilesctl not installed")
        for p_id, p_lbl in (("power-saver", "power saver"), ("balanced", "balanced"), ("performance", "performance")):
            b = MetroButton(p_lbl, primary=(p_id == cur_prof))
            b.clicked.connect(lambda _=False, p=p_id: _set_prof(p))
            prof_row.addWidget(b)
        prof_row.addStretch(1)
        l.addLayout(prof_row)

        l.addSpacing(8)
        l.addWidget(self._cap("AUTO-LOCK & AUTO-SLEEP"))
        lock_row = QHBoxLayout()
        lock_row.addWidget(QLabel("lock screen after:"))
        for val in ("5m", "15m", "30m", "never"):
            b = MetroButton(val, primary=(theme.lock_timeout == val))
            b.clicked.connect(lambda _=False, v=val: (setattr(theme, "lock_timeout", v), theme.save(), status.setText(f"lock timeout: {v}")))
            lock_row.addWidget(b)
        lock_row.addStretch(1)
        l.addLayout(lock_row)

        sleep_row = QHBoxLayout()
        sleep_row.addWidget(QLabel("suspend after:     "))
        for val in ("15m", "30m", "60m", "never"):
            b = MetroButton(val, primary=(theme.sleep_timeout == val))
            b.clicked.connect(lambda _=False, v=val: (setattr(theme, "sleep_timeout", v), theme.save(), status.setText(f"sleep timeout: {v}")))
            sleep_row.addWidget(b)
        sleep_row.addStretch(1)
        l.addLayout(sleep_row)

        l.addSpacing(10)
        l.addWidget(self._cap("POWER ACTIONS"))
        pa_row = QHBoxLayout()
        b_lock = MetroButton("lock now")
        b_lock.clicked.connect(lambda: subprocess.Popen(["loginctl", "lock-session"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL))
        b_slp = MetroButton("sleep now")
        b_slp.clicked.connect(lambda: subprocess.Popen(["systemctl", "suspend"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL))
        b_rst = MetroButton("restart…")
        def _confirm_reboot() -> None:
            from concourse_ui.dialog import ask_confirm
            if ask_confirm(self, "restart computer?", "close apps and restart now?", theme.accent):
                subprocess.Popen(["systemctl", "reboot"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        b_rst.clicked.connect(_confirm_reboot)
        pa_row.addWidget(b_lock)
        pa_row.addWidget(b_slp)
        pa_row.addWidget(b_rst)
        pa_row.addStretch(1)
        l.addLayout(pa_row)

        l.addWidget(status)
        l.addStretch(1)
        return w

    def _build_startup(self) -> QWidget:
        import configparser
        w, l = self._page("startup apps")
        auto_dir = Path.home() / ".config" / "autostart"
        status = QLabel("manages ~/.config/autostart/*.desktop")
        status.setStyleSheet(f"color: {theme.fg_muted}; font-size: 12px;")

        rows_box = QVBoxLayout()
        rows_box.setSpacing(6)
        l.addLayout(rows_box)
        l.addWidget(status)
        l.addStretch(1)

        def _clear() -> None:
            while rows_box.count():
                it = rows_box.takeAt(0)
                cw = it.widget()
                if cw is not None:
                    cw.hide(); cw.setParent(None); cw.deleteLater()

        def _toggle(fp: Path, enable: bool) -> None:
            try:
                cp = configparser.ConfigParser(interpolation=None)
                cp.optionxform = str
                cp.read(fp, encoding="utf-8")
                cp.setdefault("Desktop Entry", {})
                cp["Desktop Entry"]["Hidden"] = "false" if enable else "true"
                with fp.open("w", encoding="utf-8") as fh:
                    cp.write(fh, space_around_delimiters=False)
                status.setText(f"{'enabled' if enable else 'disabled'} {fp.name}")
            except Exception as exc:
                status.setText(f"failed: {exc}")

        def _remove(fp: Path) -> None:
            from concourse_ui.dialog import ask_confirm
            if ask_confirm(self, "remove startup entry?", f"delete {fp.name} from autostart?", theme.accent):
                try:
                    fp.unlink(missing_ok=True)
                    status.setText(f"removed {fp.name}")
                    _refresh()
                except Exception as exc:
                    status.setText(f"failed: {exc}")

        def _refresh() -> None:
            _clear()
            auto_dir.mkdir(parents=True, exist_ok=True)
            files = sorted(auto_dir.glob("*.desktop"))
            if not files:
                emp = QLabel("no custom autostart entries")
                emp.setStyleSheet(f"color: {theme.fg_dim}; font-size: 13px;")
                rows_box.addWidget(emp)
                return
            for fp in files:
                cp = configparser.ConfigParser(interpolation=None)
                cp.optionxform = str
                try:
                    cp.read(fp, encoding="utf-8")
                    sec = cp["Desktop Entry"] if "Desktop Entry" in cp else {}
                    name = sec.get("Name", fp.stem)
                    cmd = sec.get("Exec", "")
                    hidden = sec.get("Hidden", "false").lower() == "true"
                except Exception:
                    name, cmd, hidden = fp.stem, "", False
                card = QWidget()
                card.setAttribute(Qt.WidgetAttribute.WA_StyledBackground, True)
                card.setStyleSheet(f"background: {theme.bg_elev}; border: 1px solid {theme.border};")
                cl = QHBoxLayout(card)
                cl.setContentsMargins(16, 10, 16, 10)
                lbl = QLabel(f"{name.lower()}\n{cmd[:64]}")
                lbl.setStyleSheet(f"color: {theme.fg}; font-size: 13px; border: none;")
                cl.addWidget(lbl, 1)
                tog = MetroToggle(not hidden)
                tog.toggled.connect(lambda v, p=fp: _toggle(p, v))
                cl.addWidget(tog)
                rm = MetroButton("remove")
                rm.clicked.connect(lambda _=False, p=fp: _remove(p))
                cl.addWidget(rm)
                rows_box.addWidget(card)

        QTimer.singleShot(40, _refresh)
        return w

    def _build_shortcuts(self) -> QWidget:
        w, l = self._page("shortcuts")
        filt = QLineEdit()
        filt.setPlaceholderText("filter shortcuts…")
        l.addWidget(filt)

        rows_box = QVBoxLayout()
        rows_box.setSpacing(4)
        l.addLayout(rows_box)

        b_row = QHBoxLayout()
        b_cs = MetroButton("open cheat sheet (super+/)", primary=True)
        b_cs.clicked.connect(lambda: subprocess.Popen(["quickshell", "-p", active_shell_dir(), "ipc", "call", "metro", "toggleCheatSheet"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL))
        b_row.addWidget(b_cs)
        b_row.addStretch(1)
        l.addLayout(b_row)
        l.addStretch(1)

        items = [
            ("super (tap)", "open search (double tap → deck)"),
            ("super + space", "global search"),
            ("super + d", "show desktop"),
            ("super + tab", "panorama task switcher"),
            ("alt + tab", "quick window switcher"),
            ("super + q", "close active window"),
            ("super + /", "shortcut cheat sheet"),
            ("super + v", "clipboard history"),
            ("super + b", "toggle taskbar"),
            ("super + a", "quick settings"),
            ("super + shift + p", "toggle PiP top / bottom corner"),
            ("print", "full screenshot"),
            ("super + shift + s", "region screenshot"),
            ("super + return", "open tunnel"),
            ("super + e", "open index (files)"),
            ("super + i", "open control (settings)"),
            ("super + n", "open manifest (notes)"),
            ("super + p", "open pulse (music)"),
            ("super + g", "open lens (photos)"),
            ("super + c", "open chronos (time)"),
            ("super + 1 / 2 / 3", "switch workspace plane"),
        ]
        cards: list[tuple[str, QWidget]] = []
        for keys, desc in items:
            card = QWidget()
            card.setAttribute(Qt.WidgetAttribute.WA_StyledBackground, True)
            card.setStyleSheet(f"background: {theme.bg_elev}; border: 1px solid {theme.border};")
            cl = QHBoxLayout(card)
            cl.setContentsMargins(16, 9, 16, 9)
            dl = QLabel(desc)
            dl.setStyleSheet(f"color: {theme.fg}; font-size: 13px; border: none;")
            kl = QLabel(keys)
            kl.setStyleSheet(f"color: {theme.accent_text}; font-family: 'Noto Sans Mono'; font-size: 12px; border: none;")
            cl.addWidget(dl, 1)
            cl.addWidget(kl)
            rows_box.addWidget(card)
            cards.append((f"{keys} {desc}".lower(), card))

        def _filter(txt: str) -> None:
            q = txt.strip().lower()
            for hay, c in cards:
                c.setVisible(not q or q in hay)
        filt.textChanged.connect(_filter)
        return w

    def _build_about(self) -> QWidget:
        w, l = self._page("about concourse")
        os_name = "Linux"
        try:
            for ln in Path("/etc/os-release").read_text(encoding="utf-8", errors="ignore").splitlines():
                if ln.startswith("PRETTY_NAME="):
                    os_name = ln.split("=", 1)[1].strip().strip('"')
                    break
        except Exception:
            pass
        cpu_name = platform.processor() or "—"
        try:
            for ln in Path("/proc/cpuinfo").read_text(encoding="utf-8", errors="ignore").splitlines():
                if ln.startswith("model name"):
                    cpu_name = ln.split(":", 1)[1].strip()
                    break
        except Exception:
            pass
        ram_str = "—"
        try:
            for ln in Path("/proc/meminfo").read_text(encoding="utf-8", errors="ignore").splitlines():
                if ln.startswith("MemTotal:"):
                    kb = int(ln.split()[1])
                    ram_str = f"{kb / (1024 * 1024):.1f} GB"
                    break
        except Exception:
            pass
        git_rev = "—"
        try:
            git_rev = subprocess.check_output(
                ["git", "-C", str(Path(__file__).resolve().parents[2]), "rev-parse", "--short", "HEAD"],
                text=True, stderr=subprocess.DEVNULL, timeout=2,
            ).strip()
        except Exception:
            pass

        rows = [
            ("desktop", "Concourse DE (KWin 6 + Quickshell)"),
            ("revision", git_rev),
            ("host", socket.gethostname()),
            ("user", getpass.getuser()),
            ("os", os_name),
            ("kernel", platform.release()),
            ("cpu", cpu_name),
            ("memory", ram_str),
            ("session", os.environ.get("XDG_SESSION_TYPE", "wayland")),
            ("accent", theme.accent_name),
            ("deck layout", theme.deck_layout),
        ]
        for k, v in rows:
            card = QWidget()
            card.setAttribute(Qt.WidgetAttribute.WA_StyledBackground, True)
            card.setStyleSheet(f"background: {theme.bg_elev}; border: 1px solid {theme.border};")
            cl = QHBoxLayout(card)
            cl.setContentsMargins(16, 9, 16, 9)
            kl = QLabel(k)
            kl.setFixedWidth(130)
            kl.setStyleSheet(f"color: {theme.fg_muted}; font-family: 'Noto Sans Mono'; font-size: 12px; border: none;")
            vl = QLabel(v)
            vl.setStyleSheet(f"color: {theme.fg}; font-family: 'Noto Sans Mono'; font-size: 12px; border: none;")
            cl.addWidget(kl)
            cl.addWidget(vl, 1)
            l.addWidget(card)

        summary = "\n".join(f"{k}: {v}" for k, v in rows)
        b_cp = MetroButton("copy system info", primary=True)
        b_cp.clicked.connect(lambda: QApplication.clipboard().setText(summary))
        l.addSpacing(8)
        l.addWidget(b_cp)
        l.addStretch(1)
        return w

    def closeEvent(self, event) -> None:  # noqa: N802
        save_window_size("control", self.width(), self.height())
        super().closeEvent(event)

    def resizeEvent(self, event) -> None:  # noqa: N802
        super().resizeEvent(event)
        compact = self.width() < 740
        self.rail.setFixedWidth(148 if compact else 236)

    def apply_theme(self) -> None:
        self.setStyleSheet(theme.base_qss())
        self.rail.setStyleSheet(f"#controlRail {{ background: {theme.bg_elev}; border-right: 1px solid {theme.border}; }}")


def main() -> int:
    from PyQt6.QtNetwork import QLocalServer, QLocalSocket

    app = QApplication(sys.argv)
    app.setDesktopFileName("concourse-control")
    req_page = sys.argv[1].strip() if len(sys.argv) > 1 else ""

    # Single-instance guard: never allow two Control windows fighting over settings!
    sock_name = "concourse-control-single"
    probe = QLocalSocket()
    probe.connectToServer(sock_name)
    if probe.waitForConnected(200):
        probe.write(req_page.encode("utf-8"))
        probe.flush()
        probe.waitForBytesWritten(200)
        probe.disconnectFromServer()
        return 0

    QLocalServer.removeServer(sock_name)
    server = QLocalServer()
    server.listen(sock_name)

    win = ControlWindow()
    if req_page:
        win.select_page(req_page)

    def _on_conn() -> None:
        conn = server.nextPendingConnection()
        if conn is None:
            return
        conn.waitForReadyRead(150)
        page = bytes(conn.readAll()).decode("utf-8", errors="ignore").strip()
        conn.close()
        if page:
            win.select_page(page)
        win.show()
        win.raise_()
        win.activateWindow()

    server.newConnection.connect(_on_conn)
    win.show()
    return app.exec()


if __name__ == "__main__":
    raise SystemExit(main())
