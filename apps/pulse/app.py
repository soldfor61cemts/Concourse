#!/usr/bin/env python3
"""Concourse Pulse — Standalone Zune-inspired music player (PyQt6)."""

from __future__ import annotations

import random
import shutil
import subprocess
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from PyQt6.QtCore import Qt, QTimer
from PyQt6.QtGui import QColor, QPainter
from PyQt6.QtWidgets import (
    QApplication,
    QHBoxLayout,
    QLabel,
    QListWidget,
    QListWidgetItem,
    QMainWindow,
    QVBoxLayout,
    QWidget,
)

from concourse_ui import sound
from concourse_ui.theme import SOUNDS_DIR, theme
from concourse_ui.widgets import AppHeader, MetroButton

AUDIO_EXTS = {".mp3", ".wav", ".flac", ".ogg", ".m4a", ".opus"}


class VisualizerTile(QWidget):
    def __init__(self, parent: QWidget | None = None) -> None:
        super().__init__(parent)
        self.setFixedSize(136, 136)
        self.playing = False
        self.bars = [10, 22, 16, 28, 14]
        self._timer = QTimer(self)
        self._timer.setInterval(180)
        self._timer.timeout.connect(self._tick)

    def set_playing(self, playing: bool) -> None:
        self.playing = playing
        if playing:
            self._timer.start()
        else:
            self._timer.stop()
            self.bars = [6, 6, 6, 6, 6]
        self.update()

    def _tick(self) -> None:
        self.bars = [random.randint(8, 44) for _ in range(5)]
        self.update()

    def paintEvent(self, event) -> None:  # noqa: N802
        p = QPainter(self)
        p.fillRect(self.rect(), QColor(theme.accent))
        p.setPen(QColor(255, 255, 255, 70))
        p.drawRect(0, 0, self.width() - 1, self.height() - 1)
        x0 = max(8, (self.width() - (5 * 8 + 4 * 5)) // 2)
        base_y = self.height() - max(18, self.height() // 4)
        for i, h in enumerate(self.bars):
            bh = min(h, base_y - 10)
            p.fillRect(x0 + i * 13, base_y - bh, 8, bh, QColor("#ffffff"))
        p.end()


class PulseWindow(QMainWindow):
    def __init__(self, initial_file: str | None = None) -> None:
        super().__init__()
        self.setWindowTitle("pulse — concourse")
        self.resize(860, 600)
        self.setWindowFlags(Qt.WindowType.FramelessWindowHint | Qt.WindowType.Window)

        self.tracks: list[Path] = []
        self.idx = 0
        self.proc: subprocess.Popen | None = None

        central = QWidget()
        self.setCentralWidget(central)
        layout = QVBoxLayout(central)
        layout.setContentsMargins(0, 0, 0, 0)
        layout.setSpacing(0)

        self.header = AppHeader(
            "pulse",
            "audio",
            window=self,
            description="Zune-inspired music player backed by PipeWire/Pulse/ALSA audio playback.",
        )
        self.header.add_menu_item("play / stop", self.toggle_play)
        self.header.add_menu_item("previous track", lambda: self.play_index(self.idx - 1))
        self.header.add_menu_item("next track", lambda: self.play_index(self.idx + 1))
        self.header.add_menu_separator()
        self.header.add_menu_item("rescan music", lambda: self.scan_tracks())
        layout.addWidget(self.header)

        # Zune-style hero
        self.hero = QWidget()
        self.hero.setObjectName("pulseHero")
        self.hero.setFixedHeight(192)
        hl = QHBoxLayout(self.hero)
        hl.setContentsMargins(28, 24, 28, 24)
        hl.setSpacing(26)

        self.vis = VisualizerTile()
        hl.addWidget(self.vis)

        meta = QVBoxLayout()
        meta.setSpacing(8)
        self.title_lbl = QLabel("no tracks")
        self.path_lbl = QLabel("drop audio files in ~/Music")
        meta.addWidget(self.title_lbl)
        meta.addWidget(self.path_lbl)
        meta.addStretch(1)

        ctrl = QHBoxLayout()
        ctrl.setSpacing(8)
        btn_prev = MetroButton("← prev")
        btn_prev.clicked.connect(lambda: self.play_index(self.idx - 1))
        self.btn_play = MetroButton("play", primary=True)
        self.btn_play.clicked.connect(self.toggle_play)
        btn_next = MetroButton("next →")
        btn_next.clicked.connect(lambda: self.play_index(self.idx + 1))
        ctrl.addWidget(btn_prev)
        ctrl.addWidget(self.btn_play)
        ctrl.addWidget(btn_next)
        ctrl.addStretch(1)
        meta.addLayout(ctrl)
        hl.addLayout(meta, 1)
        layout.addWidget(self.hero)

        self.track_list = QListWidget()
        self.track_list.itemClicked.connect(lambda item: self.play_index(self.track_list.row(item)))
        layout.addWidget(self.track_list, 1)

        # Bottom time tracker bar with play/pause + elapsed/duration
        self.tracker_bar = QWidget()
        self.tracker_bar.setObjectName("pulseTracker")
        self.tracker_bar.setFixedHeight(64)
        tb_lay = QVBoxLayout(self.tracker_bar)
        tb_lay.setContentsMargins(0, 0, 0, 0)
        tb_lay.setSpacing(0)

        self.progress_bg = QWidget()
        self.progress_bg.setFixedHeight(4)
        self.progress_bg.setStyleSheet(f"background: {theme.border};")
        self.progress_fill = QWidget(self.progress_bg)
        self.progress_fill.setFixedHeight(4)
        self.progress_fill.setFixedWidth(0)
        self.progress_fill.setStyleSheet(f"background: {theme.accent};")
        tb_lay.addWidget(self.progress_bg)

        tb_row = QHBoxLayout()
        tb_row.setContentsMargins(24, 0, 24, 0)
        tb_row.setSpacing(14)
        self.elapsed_lbl = QLabel("00:00")
        self.bot_play_btn = MetroButton("▶ play", primary=True)
        self.bot_play_btn.clicked.connect(self.toggle_play)
        self.bot_title_lbl = QLabel("ready")
        self.total_lbl = QLabel("00:00")
        tb_row.addWidget(self.bot_play_btn)
        tb_row.addWidget(self.elapsed_lbl)
        tb_row.addWidget(self.bot_title_lbl, 1)
        tb_row.addWidget(self.total_lbl)
        tb_lay.addLayout(tb_row, 1)
        layout.addWidget(self.tracker_bar)

        self._elapsed_sec = 0.0
        self._dur_sec = 180.0
        self._paused = False

        self._poll = QTimer(self)
        self._poll.setInterval(250)
        self._poll.timeout.connect(self._check_proc)
        self._poll.start()

        self.scan_tracks(initial_file)
        self.apply_theme()
        theme.changed.connect(self.apply_theme)

    def scan_tracks(self, initial_file: str | None = None) -> None:
        found: list[Path] = []
        music_dir = Path.home() / "Music"
        if music_dir.is_dir():
            found.extend(sorted([p for p in music_dir.rglob("*") if p.is_file() and p.suffix.lower() in AUDIO_EXTS]))
        if not found and SOUNDS_DIR.is_dir():
            found.extend(sorted([p for p in SOUNDS_DIR.iterdir() if p.suffix.lower() in AUDIO_EXTS]))
        if initial_file:
            ip = Path(initial_file)
            if ip.exists() and ip not in found:
                found.insert(0, ip)
        self.tracks = found[:60]
        self.track_list.clear()
        for i, p in enumerate(self.tracks):
            self.track_list.addItem(QListWidgetItem(f"{i + 1:02d}   {p.stem.lower()}"))
        self.header.set_subtitle(f"{len(self.tracks)} tracks")
        if self.tracks:
            self.idx = 0
            self.title_lbl.setText(self.tracks[0].stem.lower())
            self.path_lbl.setText(str(self.tracks[0]))
            self.track_list.setCurrentRow(0)

    def _find_player(self) -> list[str] | None:
        if shutil.which("pw-play"):
            return ["pw-play"]
        if shutil.which("paplay"):
            return ["paplay"]
        if shutil.which("aplay"):
            return ["aplay", "-q"]
        return None

    def play_index(self, idx: int) -> None:
        if not self.tracks:
            return
        self.stop_playback()
        self.idx = idx % len(self.tracks)
        track = self.tracks[self.idx]
        self.title_lbl.setText(track.stem.lower())
        self.path_lbl.setText(str(track))
        self.track_list.setCurrentRow(self.idx)
        player = self._find_player()
        if not player:
            self.header.set_subtitle("no audio player (install pipewire-utils)")
            return
        self.proc = subprocess.Popen([*player, str(track)], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, start_new_session=True, close_fds=True)
        self._elapsed_sec = 0.0
        self._dur_sec = self._probe_duration(track)
        self._paused = False
        self.vis.set_playing(True)
        self.btn_play.setText("❚❚ pause")
        self.bot_play_btn.setText("❚❚ pause")
        self.bot_title_lbl.setText(track.stem.lower())
        self.total_lbl.setText(self._fmt_time(self._dur_sec))
        self.header.set_subtitle("playing")

    def _fmt_time(self, secs: float) -> str:
        s = max(0, int(secs))
        return f"{s // 60:02d}:{s % 60:02d}"

    def _probe_duration(self, path: Path) -> float:
        if path.suffix.lower() == ".wav":
            try:
                import wave
                with wave.open(str(path), "rb") as wf:
                    return max(1.0, wf.getnframes() / float(wf.getframerate()))
            except Exception:
                pass
        try:
            return max(5.0, min(600.0, path.stat().st_size / 24000.0))
        except Exception:
            return 180.0

    def stop_playback(self) -> None:
        if self.proc is not None:
            try:
                self.proc.terminate()
            except OSError:
                pass
            self.proc = None
        self.vis.set_playing(False)
        self.btn_play.setText("▶ play")
        self.bot_play_btn.setText("▶ play")
        self.elapsed_lbl.setText("00:00")
        self.progress_fill.setFixedWidth(0)
        self.header.set_subtitle(f"{len(self.tracks)} tracks")

    def toggle_play(self) -> None:
        if self.proc is not None:
            sound.play("tick")
            self.stop_playback()
        else:
            self.play_index(self.idx)

    def _check_proc(self) -> None:
        if self.proc is not None:
            if self.proc.poll() is not None:
                self.proc = None
                self.vis.set_playing(False)
                self.btn_play.setText("▶ play")
                self.bot_play_btn.setText("▶ play")
                self.progress_fill.setFixedWidth(0)
                self.header.set_subtitle(f"{len(self.tracks)} tracks")
            else:
                self._elapsed_sec = min(self._dur_sec, self._elapsed_sec + 0.25)
                self.elapsed_lbl.setText(self._fmt_time(self._elapsed_sec))
                pct = self._elapsed_sec / max(1.0, self._dur_sec)
                self.progress_fill.setFixedWidth(int(self.progress_bg.width() * pct))

    def resizeEvent(self, event) -> None:  # noqa: N802
        super().resizeEvent(event)
        compact = self.width() < 640
        size = 92 if compact else 136
        self.vis.setFixedSize(size, size)
        self.hero.setFixedHeight(148 if compact else 192)
        self.title_lbl.setStyleSheet(
            f"color: {theme.fg}; font-size: {24 if compact else 34}px; font-weight: 200; border: none; background: transparent;"
        )

    def apply_theme(self) -> None:
        self.setStyleSheet(theme.base_qss())
        self.hero.setStyleSheet(f"#pulseHero {{ background: {theme.bg_elev}; border-bottom: 1px solid {theme.border}; }}")
        self.tracker_bar.setStyleSheet(f"#pulseTracker {{ background: {theme.bg_elev}; border-top: 1px solid {theme.border}; }}")
        self.elapsed_lbl.setStyleSheet(f"color: {theme.accent}; font-size: 12px; border: none; background: transparent;")
        self.total_lbl.setStyleSheet(f"color: {theme.fg_muted}; font-size: 12px; border: none; background: transparent;")
        self.bot_title_lbl.setStyleSheet(f"color: {theme.fg}; font-size: 13px; border: none; background: transparent;")
        self.title_lbl.setStyleSheet(f"color: {theme.fg}; font-size: 34px; font-weight: 200; border: none; background: transparent;")
        self.path_lbl.setStyleSheet(f"color: {theme.fg_muted}; font-family: 'JetBrains Mono', monospace; font-size: 10px; border: none; background: transparent;")
        self.track_list.setStyleSheet(
            f"QListWidget {{ background: {theme.bg}; border: none; padding: 8px 16px; font-size: 14px; }}"
            f"QListWidget::item {{ padding: 10px 14px; border-bottom: 1px solid {theme.border}; color: {theme.fg}; }}"
            f"QListWidget::item:selected {{ background: {theme.bg_hover}; color: {theme.accent}; }}"
            f"QListWidget::item:hover {{ background: {theme.tile_neutral}; }}"
        )
        self.vis.update()

    def closeEvent(self, event) -> None:  # noqa: N802
        self.stop_playback()
        super().closeEvent(event)


def main() -> int:
    app = QApplication(sys.argv)
    target = sys.argv[1] if len(sys.argv) > 1 else None
    win = PulseWindow(target)
    win.show()
    return app.exec()


if __name__ == "__main__":
    raise SystemExit(main())
