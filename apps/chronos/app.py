#!/usr/bin/env python3
"""Concourse Chronos — Standalone Clock, Alarm, Timer & Stopwatch (PyQt6)."""

from __future__ import annotations

import json
import sys
import time
from datetime import datetime
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from PyQt6.QtCore import Qt, QTimer
from PyQt6.QtWidgets import (
    QApplication,
    QHBoxLayout,
    QLabel,
    QLineEdit,
    QListWidget,
    QListWidgetItem,
    QMainWindow,
    QPushButton,
    QStackedWidget,
    QVBoxLayout,
    QWidget,
)

from concourse_ui import sound
from concourse_ui.state import get_window_size, save_window_size
from concourse_ui.theme import theme
from concourse_ui.widgets import AppHeader, MetroButton


ALARMS_PATH = Path.home() / ".config" / "concourse" / "alarms.json"


def is_valid_alarm_time(raw: str) -> bool:
    """Return True strictly for valid 24-hour HH:MM strings (00:00..23:59)."""
    if len(raw) != 5 or raw[2] != ":":
        return False
    hh_s, mm_s = raw[:2], raw[3:]
    if not (hh_s.isdigit() and mm_s.isdigit()):
        return False
    hh, mm = int(hh_s), int(mm_s)
    return 0 <= hh <= 23 and 0 <= mm <= 59


def load_alarms(path: Path = ALARMS_PATH) -> list[dict]:
    try:
        if path.exists():
            data = json.loads(path.read_text(encoding="utf-8"))
            if isinstance(data, list):
                out = []
                for item in data:
                    if isinstance(item, dict) and is_valid_alarm_time(str(item.get("time", ""))):
                        out.append({
                            "time": str(item["time"]),
                            "label": str(item.get("label", "")),
                            "enabled": bool(item.get("enabled", False)),
                            "fired_key": str(item.get("fired_key", "")),
                        })
                return out
    except Exception:
        pass
    return []


def save_alarms(alarms: list[dict], path: Path = ALARMS_PATH) -> None:
    try:
        path.parent.mkdir(parents=True, exist_ok=True)
        tmp = path.with_suffix(".tmp")
        tmp.write_text(json.dumps(alarms, indent=2), encoding="utf-8")
        tmp.replace(path)
    except OSError:
        pass


class ChronosWindow(QMainWindow):
    def __init__(self) -> None:
        super().__init__()
        self.setWindowTitle("chronos — concourse")
        w, h = get_window_size("chronos", 900, 620)
        self.resize(w, h)
        self.setWindowFlags(Qt.WindowType.FramelessWindowHint | Qt.WindowType.Window)

        # Persisted alarms: list of {"time": "HH:MM", "label": str, "enabled": bool, "fired_key": str}
        self.alarms: list[dict] = load_alarms()
        # Timer state
        self.timer_total = 300
        self.timer_left = 300
        self.timer_running = False
        # Stopwatch state
        self.sw_running = False
        self.sw_start = 0.0
        self.sw_elapsed = 0.0
        self.sw_laps: list[str] = []

        central = QWidget()
        self.setCentralWidget(central)
        outer = QVBoxLayout(central)
        outer.setContentsMargins(0, 0, 0, 0)
        outer.setSpacing(0)

        self.header = AppHeader(
            "chronos",
            "time & alarms",
            window=self,
            description="Minimal Metro clock, alarms, countdown timer, and lap stopwatch.",
        )
        self.header.add_menu_item("clock", lambda: self._select(0))
        self.header.add_menu_item("alarms", lambda: self._select(1))
        self.header.add_menu_item("timer", lambda: self._select(2))
        self.header.add_menu_item("stopwatch", lambda: self._select(3))
        outer.addWidget(self.header)

        # Pivot tab bar (classic Windows Phone pivot style)
        tab_bar = QWidget()
        tab_bar.setFixedHeight(48)
        tl = QHBoxLayout(tab_bar)
        tl.setContentsMargins(24, 0, 24, 0)
        tl.setSpacing(24)
        self.tab_btns: list[QPushButton] = []
        for i, name in enumerate(("clock", "alarms", "timer", "stopwatch")):
            b = QPushButton(name)
            b.setCursor(Qt.CursorShape.PointingHandCursor)
            b.clicked.connect(lambda _=False, idx=i: self._select(idx))
            self.tab_btns.append(b)
            tl.addWidget(b)
        tl.addStretch(1)
        outer.addWidget(tab_bar)

        self.stack = QStackedWidget()
        self.stack.addWidget(self._build_clock())
        self.stack.addWidget(self._build_alarms())
        self.stack.addWidget(self._build_timer())
        self.stack.addWidget(self._build_stopwatch())
        outer.addWidget(self.stack, 1)

        # 1s master clock / alarm / timer ticker
        self._sec_timer = QTimer(self)
        self._sec_timer.setInterval(1000)
        self._sec_timer.timeout.connect(self._tick_sec)
        self._sec_timer.start()

        # 40ms stopwatch ticker
        self._sw_timer = QTimer(self)
        self._sw_timer.setInterval(40)
        self._sw_timer.timeout.connect(self._tick_sw)

        self._select(0)
        self._tick_sec()
        self.apply_theme()
        theme.changed.connect(self.apply_theme)

    def _build_clock(self) -> QWidget:
        w = QWidget()
        lay = QVBoxLayout(w)
        lay.setContentsMargins(40, 40, 40, 40)
        lay.addStretch(1)
        self.clk_time = QLabel("00:00")
        self.clk_time.setAlignment(Qt.AlignmentFlag.AlignCenter)
        self.clk_secs = QLabel(":00")
        self.clk_secs.setAlignment(Qt.AlignmentFlag.AlignCenter)
        self.clk_date = QLabel("")
        self.clk_date.setAlignment(Qt.AlignmentFlag.AlignCenter)
        row = QHBoxLayout()
        row.addStretch(1)
        row.addWidget(self.clk_time)
        row.addWidget(self.clk_secs, 0, Qt.AlignmentFlag.AlignBottom)
        row.addStretch(1)
        lay.addLayout(row)
        lay.addSpacing(8)
        lay.addWidget(self.clk_date)
        lay.addStretch(1)
        return w

    def _build_alarms(self) -> QWidget:
        w = QWidget()
        lay = QVBoxLayout(w)
        lay.setContentsMargins(32, 24, 32, 24)
        lay.setSpacing(14)

        add_row = QHBoxLayout()
        self.alarm_time_inp = QLineEdit()
        self.alarm_time_inp.setPlaceholderText("HH:MM (e.g. 08:15)")
        self.alarm_time_inp.setFixedWidth(160)
        self.alarm_lbl_inp = QLineEdit()
        self.alarm_lbl_inp.setPlaceholderText("label (optional)")
        btn_add = MetroButton("+ add alarm", primary=True)
        btn_add.clicked.connect(self._add_alarm)
        add_row.addWidget(self.alarm_time_inp)
        add_row.addWidget(self.alarm_lbl_inp, 1)
        add_row.addWidget(btn_add)
        lay.addLayout(add_row)

        self.alarm_list = QListWidget()
        self.alarm_list.itemClicked.connect(self._toggle_alarm)
        lay.addWidget(self.alarm_list, 1)

        foot = QHBoxLayout()
        self.alarm_status = QLabel("click an alarm to toggle on / off")
        btn_del = MetroButton("delete selected")
        btn_del.clicked.connect(self._delete_alarm)
        foot.addWidget(self.alarm_status, 1)
        foot.addWidget(btn_del)
        lay.addLayout(foot)
        self._refresh_alarms()
        return w

    def _build_timer(self) -> QWidget:
        w = QWidget()
        lay = QVBoxLayout(w)
        lay.setContentsMargins(32, 32, 32, 32)
        lay.setSpacing(18)
        lay.addStretch(1)
        self.tm_lbl = QLabel("05:00")
        self.tm_lbl.setAlignment(Qt.AlignmentFlag.AlignCenter)
        lay.addWidget(self.tm_lbl)

        presets = QHBoxLayout()
        presets.addStretch(1)
        for label, secs in (("1m", 60), ("5m", 300), ("10m", 600), ("25m", 1500)):
            b = MetroButton(label)
            b.clicked.connect(lambda _=False, s=secs: self._set_timer(s))
            presets.addWidget(b)
        presets.addStretch(1)
        lay.addLayout(presets)

        ctrl = QHBoxLayout()
        ctrl.addStretch(1)
        self.tm_start_btn = MetroButton("start", primary=True)
        self.tm_start_btn.clicked.connect(self._toggle_timer)
        btn_rst = MetroButton("reset")
        btn_rst.clicked.connect(lambda: self._set_timer(self.timer_total))
        ctrl.addWidget(self.tm_start_btn)
        ctrl.addWidget(btn_rst)
        ctrl.addStretch(1)
        lay.addLayout(ctrl)
        lay.addStretch(1)
        return w

    def _build_stopwatch(self) -> QWidget:
        w = QWidget()
        lay = QVBoxLayout(w)
        lay.setContentsMargins(32, 24, 32, 24)
        lay.setSpacing(16)
        self.sw_lbl = QLabel("00:00.00")
        self.sw_lbl.setAlignment(Qt.AlignmentFlag.AlignCenter)
        lay.addWidget(self.sw_lbl)

        ctrl = QHBoxLayout()
        ctrl.addStretch(1)
        self.sw_start_btn = MetroButton("start", primary=True)
        self.sw_start_btn.clicked.connect(self._toggle_sw)
        btn_lap = MetroButton("lap")
        btn_lap.clicked.connect(self._lap_sw)
        btn_rst = MetroButton("reset")
        btn_rst.clicked.connect(self._reset_sw)
        ctrl.addWidget(self.sw_start_btn)
        ctrl.addWidget(btn_lap)
        ctrl.addWidget(btn_rst)
        ctrl.addStretch(1)
        lay.addLayout(ctrl)

        self.sw_list = QListWidget()
        lay.addWidget(self.sw_list, 1)
        return w

    def _select(self, idx: int) -> None:
        self.stack.setCurrentIndex(idx)
        for i, b in enumerate(self.tab_btns):
            active = i == idx
            b.setStyleSheet(
                f"QPushButton {{ background: transparent; border: none; border-bottom: 2px solid {theme.accent if active else 'transparent'}; "
                f"color: {theme.fg if active else theme.fg_muted}; font-size: 20px; font-weight: {'300' if active else '200'}; padding: 6px 2px; }}"
                f"QPushButton:hover {{ color: {theme.fg}; }}"
            )
        sound.play("tick")

    def _tick_sec(self) -> None:
        now = datetime.now()
        self.clk_time.setText(now.strftime("%H:%M"))
        self.clk_secs.setText(now.strftime(":%S"))
        self.clk_date.setText(now.strftime("%A, %B %d").lower())

        # Check alarms
        hhmm = now.strftime("%H:%M")
        day_key = now.strftime("%Y-%m-%d %H:%M")
        for a in self.alarms:
            if a["enabled"] and a["time"] == hhmm and a["fired_key"] != day_key:
                a["fired_key"] = day_key
                save_alarms(self.alarms)
                sound.play("theme")
                self.alarm_status.setText(f"alarm: {a['time']} — {a['label'] or 'ring!'}")

        # Countdown timer
        if self.timer_running:
            self.timer_left = max(0, self.timer_left - 1)
            self._update_timer_lbl()
            if self.timer_left == 0:
                self.timer_running = False
                self.tm_start_btn.setText("start")
                sound.play("alarm")

    def _update_timer_lbl(self) -> None:
        m, s = divmod(self.timer_left, 60)
        self.tm_lbl.setText(f"{m:02d}:{s:02d}")

    def _set_timer(self, secs: int) -> None:
        sound.play("tick")
        self.timer_running = False
        self.tm_start_btn.setText("start")
        self.timer_total = secs
        self.timer_left = secs
        self._update_timer_lbl()

    def _toggle_timer(self) -> None:
        sound.play("press")
        if self.timer_left == 0:
            self.timer_left = self.timer_total
        self.timer_running = not self.timer_running
        self.tm_start_btn.setText("pause" if self.timer_running else "start")

    def _fmt_sw(self, secs: float) -> str:
        m = int(secs // 60)
        s = int(secs % 60)
        cs = int((secs - int(secs)) * 100)
        return f"{m:02d}:{s:02d}.{cs:02d}"

    def _tick_sw(self) -> None:
        cur = self.sw_elapsed + (time.monotonic() - self.sw_start if self.sw_running else 0.0)
        self.sw_lbl.setText(self._fmt_sw(cur))

    def _toggle_sw(self) -> None:
        sound.play("press")
        if self.sw_running:
            self.sw_elapsed += time.monotonic() - self.sw_start
            self.sw_running = False
            self._sw_timer.stop()
            self.sw_start_btn.setText("start")
        else:
            self.sw_start = time.monotonic()
            self.sw_running = True
            self._sw_timer.start()
            self.sw_start_btn.setText("pause")

    def _lap_sw(self) -> None:
        sound.play("tick")
        cur = self.sw_elapsed + (time.monotonic() - self.sw_start if self.sw_running else 0.0)
        self.sw_laps.insert(0, f"lap {len(self.sw_laps) + 1:02d}   ·   {self._fmt_sw(cur)}")
        self.sw_list.clear()
        self.sw_list.addItems(self.sw_laps)

    def _reset_sw(self) -> None:
        sound.play("tick")
        self.sw_running = False
        self._sw_timer.stop()
        self.sw_elapsed = 0.0
        self.sw_laps.clear()
        self.sw_lbl.setText("00:00.00")
        self.sw_list.clear()
        self.sw_start_btn.setText("start")

    def _refresh_alarms(self) -> None:
        self.alarm_list.clear()
        for a in self.alarms:
            state = "on" if a["enabled"] else "off"
            lbl = a["label"] or "alarm"
            it = QListWidgetItem(f"[{state}]   {a['time']}   ·   {lbl}")
            self.alarm_list.addItem(it)

    def _add_alarm(self) -> None:
        t = self.alarm_time_inp.text().strip()
        if is_valid_alarm_time(t):
            self.alarms.append({"time": t, "label": self.alarm_lbl_inp.text().strip(), "enabled": True, "fired_key": ""})
            save_alarms(self.alarms)
            self.alarm_time_inp.clear()
            self.alarm_lbl_inp.clear()
            self.alarm_status.setText(f"saved alarm for {t}")
            sound.play("snap")
            self._refresh_alarms()
        else:
            sound.play("error")
            self.alarm_status.setText("invalid time — use 24h HH:MM (00:00–23:59)")

    def _toggle_alarm(self, item: QListWidgetItem) -> None:
        row = self.alarm_list.row(item)
        if 0 <= row < len(self.alarms):
            self.alarms[row]["enabled"] = not self.alarms[row]["enabled"]
            save_alarms(self.alarms)
            sound.play("toggle")
            self._refresh_alarms()

    def _delete_alarm(self) -> None:
        row = self.alarm_list.currentRow()
        if 0 <= row < len(self.alarms):
            self.alarms.pop(row)
            save_alarms(self.alarms)
            sound.play("press")
            self._refresh_alarms()

    def closeEvent(self, event) -> None:  # noqa: N802
        save_window_size("chronos", self.width(), self.height())
        super().closeEvent(event)

    def apply_theme(self) -> None:
        self.setStyleSheet(theme.base_qss())
        self.clk_time.setStyleSheet(f"color: {theme.fg}; font-size: 118px; font-weight: 200; letter-spacing: -4px;")
        self.clk_secs.setStyleSheet(f"color: {theme.accent_text}; font-size: 36px; font-weight: 200; padding-bottom: 18px;")
        self.clk_date.setStyleSheet(f"color: {theme.fg_muted}; font-size: 22px; font-weight: 200;")
        self.tm_lbl.setStyleSheet(f"color: {theme.fg}; font-size: 108px; font-weight: 200; letter-spacing: -3px;")
        self.sw_lbl.setStyleSheet(f"color: {theme.fg}; font-size: 92px; font-weight: 200; letter-spacing: -2px;")
        self.alarm_status.setStyleSheet(f"color: {theme.fg_muted}; font-size: 12px;")
        for w in (self.alarm_list, self.sw_list):
            w.setStyleSheet(
                f"QListWidget {{ background: {theme.bg_elev}; border: 1px solid {theme.border}; color: {theme.fg}; font-size: 18px; font-weight: 200; }}"
                f"QListWidget::item {{ padding: 14px 18px; border-bottom: 1px solid {theme.border}; }}"
                f"QListWidget::item:selected {{ background: {theme.accent}; color: #ffffff; }}"
            )
        self._select(self.stack.currentIndex())


def main() -> int:
    app = QApplication(sys.argv)
    app.setDesktopFileName("concourse-chronos")
    win = ChronosWindow()
    win.show()
    return app.exec()


if __name__ == "__main__":
    raise SystemExit(main())
