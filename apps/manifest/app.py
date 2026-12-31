#!/usr/bin/env python3
"""Concourse Manifest — Standalone minimalist notes & text editor (PyQt6)."""

from __future__ import annotations

import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from PyQt6.QtCore import Qt
from PyQt6.QtGui import QFont, QKeySequence, QShortcut
from PyQt6.QtWidgets import (
    QApplication,
    QFileDialog,
    QHBoxLayout,
    QLabel,
    QMainWindow,
    QPlainTextEdit,
    QVBoxLayout,
    QWidget,
)

from concourse_ui import sound
from concourse_ui.theme import theme
from concourse_ui.widgets import AppHeader, MetroButton


class ManifestWindow(QMainWindow):
    def __init__(self, initial_file: str | None = None) -> None:
        super().__init__()
        self.setWindowTitle("manifest — concourse")
        self.resize(920, 640)
        self.setWindowFlags(Qt.WindowType.FramelessWindowHint | Qt.WindowType.Window)

        self.current_file = initial_file or theme.last_manifest_file
        self.dirty = False

        central = QWidget()
        self.setCentralWidget(central)
        layout = QVBoxLayout(central)
        layout.setContentsMargins(0, 0, 0, 0)
        layout.setSpacing(0)

        self.header = AppHeader(
            "manifest",
            self.current_file,
            window=self,
            description="Minimalist notes and plain-text editor with persistent last-file memory.",
        )
        self.header.add_menu_item("new file", self.new_file)
        self.header.add_menu_item("open file", self.open_dialog)
        self.header.add_menu_separator()
        self.header.add_menu_item("save", self.save_file)
        self.header.add_menu_item("save as", self.save_as_dialog)
        btn_new = MetroButton("new")
        btn_new.clicked.connect(self.new_file)
        btn_open = MetroButton("open")
        btn_open.clicked.connect(self.open_dialog)
        btn_save_as = MetroButton("save as")
        btn_save_as.clicked.connect(self.save_as_dialog)
        btn_save = MetroButton("save", primary=True)
        btn_save.clicked.connect(self.save_file)
        for b in (btn_new, btn_open, btn_save_as, btn_save):
            self.header.add_action(b)
        layout.addWidget(self.header)

        self.editor = QPlainTextEdit()
        self.editor.setFont(QFont("JetBrains Mono", 12))
        self.editor.setPlaceholderText("start typing... (ctrl+s to save)")
        self.editor.textChanged.connect(self._on_changed)
        layout.addWidget(self.editor, 1)

        # Clean status footer
        self.footer = QWidget()
        self.footer.setFixedHeight(30)
        fl = QHBoxLayout(self.footer)
        fl.setContentsMargins(22, 0, 22, 0)
        self.stats_lbl = QLabel("0 lines · 0 words")
        self.status_lbl = QLabel("ready")
        fl.addWidget(self.stats_lbl)
        fl.addStretch(1)
        fl.addWidget(self.status_lbl)
        layout.addWidget(self.footer)

        QShortcut(QKeySequence("Ctrl+S"), self, activated=self.save_file)
        QShortcut(QKeySequence("Ctrl+N"), self, activated=self.new_file)
        QShortcut(QKeySequence("Ctrl+O"), self, activated=self.open_dialog)

        self.apply_theme()
        theme.changed.connect(self.apply_theme)
        self.load_file(self.current_file)

    def load_file(self, path: str) -> None:
        self.current_file = path
        p = Path(path)
        if p.exists() and p.is_file():
            try:
                self.editor.blockSignals(True)
                self.editor.setPlainText(p.read_text(encoding="utf-8", errors="replace"))
                self.editor.blockSignals(False)
                self.status_lbl.setText("loaded")
            except OSError as exc:
                self.status_lbl.setText(f"error: {exc}")
        else:
            self.editor.blockSignals(True)
            self.editor.setPlainText("")
            self.editor.blockSignals(False)
            self.status_lbl.setText("new file")
        self.dirty = False
        theme.last_manifest_file = path
        theme.save()
        self._update_header()
        self._update_stats()

    def new_file(self) -> None:
        sound.play("tick")
        name = f"note-{int(time.time()) % 10000:04d}.md"
        self.load_file(str(Path.home() / name))
        self.editor.setFocus()

    def open_dialog(self) -> None:
        path, _ = QFileDialog.getOpenFileName(
            self,
            "Open file",
            str(Path.home()),
            options=QFileDialog.Option.DontUseNativeDialog,
        )
        if path:
            sound.play("press")
            self.load_file(path)

    def save_as_dialog(self) -> None:
        path, _ = QFileDialog.getSaveFileName(
            self,
            "Save file as",
            self.current_file,
            options=QFileDialog.Option.DontUseNativeDialog,
        )
        if path:
            self.current_file = path
            self.save_file()

    def save_file(self) -> None:
        try:
            p = Path(self.current_file)
            p.parent.mkdir(parents=True, exist_ok=True)
            p.write_text(self.editor.toPlainText(), encoding="utf-8")
            self.dirty = False
            self.status_lbl.setText("saved")
            theme.last_manifest_file = str(p)
            theme.save()
            sound.play("tick")
            self._update_header()
        except OSError as exc:
            self.status_lbl.setText(f"save error: {exc}")

    def _on_changed(self) -> None:
        self.dirty = True
        self.status_lbl.setText("modified")
        self._update_header()
        self._update_stats()

    def _update_header(self) -> None:
        dot = "  •" if self.dirty else ""
        self.header.set_subtitle(f"{self.current_file}{dot}")

    def _update_stats(self) -> None:
        txt = self.editor.toPlainText()
        lines = txt.count("\n") + (1 if txt else 0)
        words = len(txt.split())
        self.stats_lbl.setText(f"{lines} lines · {words} words")

    def apply_theme(self) -> None:
        self.setStyleSheet(theme.base_qss())
        self.editor.setStyleSheet(
            f"QPlainTextEdit {{ background: {theme.bg}; color: {theme.fg}; border: none; "
            f"padding: 24px 32px; font-family: 'JetBrains Mono', monospace; font-size: 13px; }}"
        )
        self.footer.setStyleSheet(
            f"background: {theme.bg_elev}; border-top: 1px solid {theme.border};"
        )
        self.stats_lbl.setStyleSheet(f"color: {theme.fg_dim}; font-family: 'JetBrains Mono', monospace; font-size: 10px;")
        self.status_lbl.setStyleSheet(f"color: {theme.accent}; font-family: 'JetBrains Mono', monospace; font-size: 10px;")


def main() -> int:
    app = QApplication(sys.argv)
    path = sys.argv[1] if len(sys.argv) > 1 else None
    win = ManifestWindow(path)
    win.show()
    return app.exec()


if __name__ == "__main__":
    raise SystemExit(main())
