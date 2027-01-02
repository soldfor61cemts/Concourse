"""Reusable flat Metro dialog component for Concourse standalone PyQt6 apps."""
from PyQt6.QtCore import Qt
from PyQt6.QtGui import QFont
from PyQt6.QtWidgets import (
    QDialog, QHBoxLayout, QLabel, QPushButton, QVBoxLayout, QWidget,
)


def _accent_fg(hex_color: str) -> str:
    h = hex_color.lstrip("#")
    if len(h) != 6:
        return "#ffffff"
    r, g, b = int(h[0:2], 16), int(h[2:4], 16), int(h[4:6], 16)
    return "#000000" if (0.299 * r + 0.587 * g + 0.114 * b) > 132 else "#ffffff"


class MetroDialog(QDialog):
    """Flat, borderless #161616 prompt matching concourse-surfaces.html."""

    def __init__(
        self,
        parent: QWidget | None,
        title: str,
        body: str = "",
        buttons: list[tuple[str, str, bool]] | None = None,
        accent: str = "#8cbf26",
    ) -> None:
        super().__init__(parent)
        self.setWindowFlags(Qt.WindowType.Dialog | Qt.WindowType.FramelessWindowHint)
        self.setModal(True)
        self.chosen: str | None = None
        self.setMinimumWidth(460)

        fg_on_acc = _accent_fg(accent)
        self.setStyleSheet(
            f"""
            QDialog {{ background: #161616; color: #ffffff; border: 1px solid #2e2e2e; }}
            QLabel {{ color: #d0d0d0; font-family: "Open Sans"; font-size: 14px; }}
            QPushButton {{
                background: #2a2a2a; color: #ffffff; border: none;
                padding: 10px 24px; min-width: 100px; font-family: "Open Sans"; font-size: 14px;
            }}
            QPushButton:hover {{ background: #383838; }}
            QPushButton[primary="true"] {{ background: {accent}; color: {fg_on_acc}; }}
            QPushButton[primary="true"]:hover {{ background: {accent}; }}
            """
        )

        root = QVBoxLayout(self)
        root.setContentsMargins(28, 24, 28, 24)
        root.setSpacing(12)

        t_lbl = QLabel(title)
        t_font = QFont("Open Sans", 28)
        t_font.setWeight(QFont.Weight.ExtraLight)
        t_lbl.setFont(t_font)
        t_lbl.setStyleSheet("color: #ffffff;")
        root.addWidget(t_lbl)

        if body:
            b_lbl = QLabel(body)
            b_lbl.setWordWrap(True)
            root.addWidget(b_lbl)

        root.addSpacing(8)
        row = QHBoxLayout()
        row.setSpacing(8)
        row.addStretch(1)

        for bid, label, primary in (buttons or [("ok", "ok", True), ("cancel", "cancel", False)]):
            btn = QPushButton(label.lower())
            btn.setProperty("primary", "true" if primary else "false")
            btn.clicked.connect(lambda _=False, k=bid: self._pick(k))
            row.addWidget(btn)
        root.addLayout(row)

    def _pick(self, bid: str) -> None:
        self.chosen = bid
        self.accept()


def ask_confirm(parent: QWidget | None, title: str, body: str = "", accent: str = "#8cbf26") -> bool:
    d = MetroDialog(parent, title, body, [("yes", "confirm", True), ("no", "cancel", False)], accent)
    d.exec()
    return d.chosen == "yes"


def ask_save_changes(parent: QWidget | None, filename: str, accent: str = "#8cbf26") -> str:
    d = MetroDialog(
        parent,
        "save changes?",
        f"{filename} has unsaved changes.",
        [("save", "save", True), ("discard", "discard", False), ("cancel", "cancel", False)],
        accent,
    )
    d.exec()
    return d.chosen or "cancel"
