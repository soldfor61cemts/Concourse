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
    QDialog,
    QHBoxLayout,
    QLabel,
    QMainWindow,
    QPlainTextEdit,
    QVBoxLayout,
    QWidget,
)

from concourse_ui import sound
from concourse_ui.state import get_window_size, save_window_size
from concourse_ui.theme import theme
from concourse_ui.widgets import AppHeader, MetroButton


class UnsavedChangesDialog(QDialog):
    def __init__(self, filename: str, parent: QWidget | None = None) -> None:
        super().__init__(parent)
        self.choice = "cancel"
        self.setWindowTitle("unsaved changes")
        self.setFixedWidth(440)
        self.setWindowFlags(Qt.WindowType.FramelessWindowHint | Qt.WindowType.Dialog)

        lay = QVBoxLayout(self)
        lay.setContentsMargins(28, 24, 28, 24)
        lay.setSpacing(14)

        t = QLabel("unsaved changes")
        t.setStyleSheet(f"color: {theme.fg}; font-size: 28px; font-weight: 200; border: none;")
        lay.addWidget(t)

        msg = QLabel(f"save changes to {filename} before continuing?")
        msg.setWordWrap(True)
        msg.setStyleSheet(f"color: {theme.fg_muted}; font-size: 14px; border: none;")
        lay.addWidget(msg)

        br = QHBoxLayout()
        br.setSpacing(8)
        b_disc = MetroButton("discard")
        b_disc.clicked.connect(lambda: self._pick("discard"))
        b_cancel = MetroButton("cancel")
        b_cancel.clicked.connect(lambda: self._pick("cancel"))
        b_save = MetroButton("save", primary=True)
        b_save.clicked.connect(lambda: self._pick("save"))
        br.addWidget(b_disc)
        br.addStretch(1)
        br.addWidget(b_cancel)
        br.addWidget(b_save)
        lay.addLayout(br)
        self.setStyleSheet(f"QDialog {{ background: {theme.bg_elev}; border: 2px solid {theme.accent}; }}" + theme.base_qss())

    def _pick(self, val: str) -> None:
        self.choice = val
        self.accept()


class ManifestWindow(QMainWindow):
    def __init__(self, initial_file: str | None = None) -> None:
        super().__init__()
        self.setWindowTitle("manifest — concourse")
        w, h = get_window_size("manifest", 920, 640)
        self.resize(w, h)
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

    _INCOMPAT_EXTS = {
        ".zip", ".tar", ".gz", ".bz2", ".xz", ".7z", ".rar", ".zst",
        ".fcstd", ".kicad_pcb", ".kicad_sch", ".kicad_pro", ".step", ".stl", ".blend",
        ".pdf", ".png", ".jpg", ".jpeg", ".webp", ".gif", ".bmp", ".svg",
        ".mp4", ".mkv", ".webm", ".mov", ".avi", ".mp3", ".flac", ".wav", ".ogg",
        ".iso", ".bin", ".appimage", ".exe", ".so", ".o", ".pyc", ".db", ".sqlite",
    }

    def _is_incompatible_file(self, p: Path) -> bool:
        if p.suffix.lower() in self._INCOMPAT_EXTS:
            return True
        try:
            with p.open("rb") as fh:
                chunk = fh.read(2048)
            return b"\x00" in chunk
        except OSError:
            return False

    def load_file(self, path: str) -> None:
        # Smart URL routing: web/app links should never open in a text editor
        low = str(path or "").strip().lower()
        if low.startswith(("http://", "https://", "mailto:", "steam://")):
            import subprocess
            subprocess.Popen(["xdg-open", path], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, start_new_session=True)
            return

        p = Path(path)
        if p.exists() and p.is_file() and self._is_incompatible_file(p):
            import mimetypes, shutil, subprocess
            from concourse_ui.dialog import ask_open_with
            mime, _ = mimetypes.guess_type(str(p))
            choices = [("xdg", "default system app"), ("index", "show in index")]
            if p.suffix.lower() in {".png", ".jpg", ".jpeg", ".webp", ".gif", ".bmp"}:
                choices.insert(0, ("lens", "lens (photos)"))
            elif p.suffix.lower() in {".mp4", ".mkv", ".webm", ".mov", ".mp3", ".flac", ".wav"}:
                choices.insert(0, ("pulse", "pulse (media)"))
            picked, remember = ask_open_with(self, p.name, choices, theme.accent, show_remember=True)
            if picked == "xdg":
                opener = Path(__file__).resolve().parents[2] / "concourse-kwin" / "bin" / "concourse-open.py"
                subprocess.Popen(["python3", str(opener), str(p)], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, start_new_session=True)
            elif picked == "index":
                subprocess.Popen(["xdg-open", str(p.parent)], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, start_new_session=True)
            elif picked in ("lens", "pulse"):
                launcher = Path(__file__).resolve().parents[2] / "concourse-kwin" / "bin" / "concourse-app"
                if launcher.is_file():
                    subprocess.Popen([str(launcher), picked, str(p)], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, start_new_session=True)
                if remember and mime and shutil.which("xdg-mime"):
                    subprocess.Popen(["xdg-mime", "default", f"concourse-{picked}.desktop", mime], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            self.status_lbl.setText(f"routed {p.name}")
            return

        self.current_file = path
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

    def _confirm_discard_if_dirty(self) -> bool:
        """Return True if safe to proceed (clean, saved, or discarded); False on cancel or save failure."""
        if not self.dirty:
            return True
        from concourse_ui.dialog import ask_save_changes
        choice = ask_save_changes(self, Path(self.current_file).name, theme.accent)
        if choice == "save":
            return self.save_file()
        if choice == "discard":
            return True
        return False

    def new_file(self) -> None:
        if not self._confirm_discard_if_dirty():
            return
        sound.play("tick")
        name = f"note-{int(time.time()) % 10000:04d}.md"
        self.load_file(str(Path.home() / name))
        self.editor.setFocus()

    def open_dialog(self) -> None:
        if not self._confirm_discard_if_dirty():
            return
        from concourse_ui.dialog import ask_open_file
        path = ask_open_file(self, str(Path(self.current_file).parent), "open file", theme.accent)
        if path:
            self.load_file(path)

    def save_as_dialog(self) -> None:
        from concourse_ui.dialog import ask_save_file
        path = ask_save_file(self, self.current_file, "save as", theme.accent)
        if path:
            self.current_file = path
            self.save_file()

    def save_file(self) -> bool:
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
            return True
        except OSError as exc:
            sound.play("error")
            self.status_lbl.setText(f"save error: {exc}")
            return False

    def closeEvent(self, event) -> None:  # noqa: N802
        if self._confirm_discard_if_dirty():
            save_window_size("manifest", self.width(), self.height())
            event.accept()
        else:
            event.ignore()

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
            f"padding: 24px 32px; font-family: 'JetBrains Mono', monospace; font-size: 14px; }}"
        )
        self.footer.setStyleSheet(
            f"background: {theme.bg_elev}; border-top: 1px solid {theme.border};"
        )
        self.stats_lbl.setStyleSheet(f"color: {theme.fg_dim}; font-family: 'JetBrains Mono', monospace; font-size: 12px;")
        self.status_lbl.setStyleSheet(f"color: {theme.accent_text}; font-family: 'JetBrains Mono', monospace; font-size: 12px;")


def main() -> int:
    app = QApplication(sys.argv)
    path = sys.argv[1] if len(sys.argv) > 1 else None
    win = ManifestWindow(path)
    win.show()
    return app.exec()


if __name__ == "__main__":
    raise SystemExit(main())
