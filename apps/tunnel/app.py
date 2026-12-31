#!/usr/bin/env python3
"""Concourse Tunnel — Standalone real-PTY terminal emulator (PyQt6, zero Quickshell deps)."""

from __future__ import annotations

import errno
import fcntl
import os
import pty
import re
import signal
import struct
import sys
import termios
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from PyQt6.QtCore import QSocketNotifier, Qt
from PyQt6.QtGui import QFont, QTextCursor
from PyQt6.QtWidgets import QApplication, QMainWindow, QPlainTextEdit, QVBoxLayout, QWidget

from concourse_ui import sound
from concourse_ui.theme import theme
from concourse_ui.widgets import AppHeader, MetroButton

ANSI_RE = re.compile(r"\x1b\[[0-?]*[ -/]*[@-~]|\x1b\][^\x07\x1b]*(?:\x07|\x1b\\)|\x1b[()][A-B0-2]|\x1b[=>]")


class TerminalView(QPlainTextEdit):
    """QPlainTextEdit wired to a real controlling PTY master fd."""

    def __init__(self, cwd: str, parent: QWidget | None = None) -> None:
        super().__init__(parent)
        self.setReadOnly(False)
        self.setUndoRedoEnabled(False)
        self.setFont(QFont("Noto Sans Mono", 11))
        self.setLineWrapMode(QPlainTextEdit.LineWrapMode.WidgetWidth)
        self.setCursorWidth(8)
        self.setFocusPolicy(Qt.FocusPolicy.StrongFocus)

        self.master_fd, self.slave_fd = pty.openpty()
        self._set_pty_size(28, 96)
        env = os.environ.copy()
        env["TERM"] = "xterm-256color"
        env["COLORTERM"] = "truecolor"
        shell = env.get("SHELL", "/bin/bash")
        slave_fd = self.slave_fd

        def _setup_ctty() -> None:
            os.setsid()
            fcntl.ioctl(slave_fd, termios.TIOCSCTTY, 0)

        import subprocess
        self.child_proc = subprocess.Popen(
            [shell, "-i"],
            stdin=self.slave_fd,
            stdout=self.slave_fd,
            stderr=self.slave_fd,
            cwd=cwd,
            env=env,
            preexec_fn=_setup_ctty,
            close_fds=True,
        )
        self.child_pid = self.child_proc.pid

        os.close(self.slave_fd)
        flags = fcntl.fcntl(self.master_fd, fcntl.F_GETFL)
        fcntl.fcntl(self.master_fd, fcntl.F_SETFL, flags | os.O_NONBLOCK)

        self.notifier = QSocketNotifier(self.master_fd, QSocketNotifier.Type.Read, self)
        self.notifier.activated.connect(self._on_read)

    def _set_pty_size(self, rows: int, cols: int) -> None:
        try:
            winsize = struct.pack("HHHH", max(4, rows), max(20, cols), 0, 0)
            fcntl.ioctl(self.master_fd, termios.TIOCSWINSZ, winsize)
        except OSError:
            pass

    def resizeEvent(self, event) -> None:  # noqa: N802
        super().resizeEvent(event)
        fm = self.fontMetrics()
        cols = max(20, self.viewport().width() // max(1, fm.horizontalAdvance("M")))
        rows = max(4, self.viewport().height() // max(1, fm.height()))
        self._set_pty_size(rows, cols)

    def _on_read(self) -> None:
        try:
            data = os.read(self.master_fd, 8192)
        except OSError as exc:
            if exc.errno in (errno.EAGAIN, errno.EWOULDBLOCK):
                return
            self.notifier.setEnabled(False)
            return
        if not data:
            self.notifier.setEnabled(False)
            return
        text = ANSI_RE.sub("", data.decode("utf-8", errors="replace")).replace("\r\n", "\n")
        cursor = self.textCursor()
        cursor.movePosition(QTextCursor.MoveOperation.End)
        for ch in text:
            if ch == "\b":
                cursor.deletePreviousChar()
            elif ch == "\r":
                continue
            elif ch == "\x0c":
                self.clear()
                cursor = self.textCursor()
            else:
                cursor.insertText(ch)
        self.setTextCursor(cursor)
        self.ensureCursorVisible()

    def send_bytes(self, payload: bytes) -> None:
        try:
            os.write(self.master_fd, payload)
        except OSError:
            pass

    def keyPressEvent(self, event) -> None:  # noqa: N802
        key = event.key()
        mods = event.modifiers()
        shift = bool(mods & Qt.KeyboardModifier.ShiftModifier)
        ctrl = bool(mods & Qt.KeyboardModifier.ControlModifier)
        if ctrl and shift:
            if key == Qt.Key.Key_C:
                self.copy()
                event.accept()
                return
            if key == Qt.Key.Key_V:
                txt = QApplication.clipboard().text()
                if txt:
                    self.send_bytes(txt.encode("utf-8"))
                event.accept()
                return
        if ctrl:
            if key == Qt.Key.Key_C:
                self.send_bytes(b"\x03")
                event.accept()
                return
            if key == Qt.Key.Key_D:
                self.send_bytes(b"\x04")
                event.accept()
                return
            if key == Qt.Key.Key_L:
                self.clear()
                self.send_bytes(b"\x0c")
                event.accept()
                return
        event.accept()
        if key in (Qt.Key.Key_Return, Qt.Key.Key_Enter):
            self.send_bytes(b"\r")
            return
        if key == Qt.Key.Key_Backspace:
            self.send_bytes(b"\x7f")
            return
        if key == Qt.Key.Key_Tab:
            self.send_bytes(b"\t")
            return
        if key == Qt.Key.Key_Up:
            self.send_bytes(b"\x1b[A")
            return
        if key == Qt.Key.Key_Down:
            self.send_bytes(b"\x1b[B")
            return
        if key == Qt.Key.Key_Right:
            self.send_bytes(b"\x1b[C")
            return
        if key == Qt.Key.Key_Left:
            self.send_bytes(b"\x1b[D")
            return
        txt = event.text()
        if txt:
            self.send_bytes(txt.encode("utf-8"))

    def shutdown(self) -> None:
        self.notifier.setEnabled(False)
        for sig in (signal.SIGHUP, signal.SIGKILL):
            try:
                os.killpg(os.getpgid(self.child_pid), sig)
            except OSError:
                try:
                    os.kill(self.child_pid, sig)
                except OSError:
                    pass
        try:
            os.close(self.master_fd)
        except OSError:
            pass


class TunnelWindow(QMainWindow):
    def __init__(self, start_dir: str | None = None) -> None:
        super().__init__()
        self.setWindowTitle("tunnel — concourse")
        self.resize(960, 620)
        self.setWindowFlags(Qt.WindowType.FramelessWindowHint | Qt.WindowType.Window)

        cwd = start_dir if (start_dir and os.path.isdir(start_dir)) else str(Path.home())

        central = QWidget()
        self.setCentralWidget(central)
        layout = QVBoxLayout(central)
        layout.setContentsMargins(0, 0, 0, 0)
        layout.setSpacing(0)

        self.header = AppHeader(
            "tunnel",
            cwd,
            window=self,
            description="Native PTY-backed terminal emulator supporting interactive shells, sudo, and dnf.",
        )
        self.header.add_menu_item("clear screen", lambda: self.term.clear())
        self.header.add_menu_item("go to home", lambda: self.term.send_bytes(b"cd ~\n"))
        self.header.add_menu_item("send ctrl+c", lambda: self.term.send_bytes(b"\x03"))
        btn_clear = MetroButton("clear")
        btn_clear.clicked.connect(lambda: (sound.play("tick"), self.term.clear()))
        self.header.add_action(btn_clear)
        layout.addWidget(self.header)

        self.term = TerminalView(cwd)
        layout.addWidget(self.term, 1)
        self.term.setFocus()

        self.apply_theme()
        theme.changed.connect(self.apply_theme)

    def apply_theme(self) -> None:
        self.setStyleSheet(theme.base_qss())
        self.term.setStyleSheet(
            f"QPlainTextEdit {{ background: {'#050908' if theme.is_dark else '#f8f9f9'}; "
            f"color: {theme.fg}; border: none; padding: 16px 20px; "
            f"font-family: 'Noto Sans Mono', monospace; font-size: 13px; }}"
        )

    def closeEvent(self, event) -> None:  # noqa: N802
        self.term.shutdown()
        super().closeEvent(event)


def main() -> int:
    app = QApplication(sys.argv)
    start_dir = sys.argv[1] if len(sys.argv) > 1 else None
    win = TunnelWindow(start_dir)
    win.show()
    return app.exec()


if __name__ == "__main__":
    raise SystemExit(main())
