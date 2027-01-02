"""Reusable flat Metro dialog component for Concourse standalone PyQt6 apps."""
from PyQt6.QtCore import Qt
from PyQt6.QtWidgets import (
    QApplication, QDialog, QHBoxLayout, QLabel, QPushButton, QVBoxLayout, QWidget,
)


def _accent_fg(hex_color: str) -> str:
    h = hex_color.lstrip("#")
    if len(h) != 6:
        return "#ffffff"
    r, g, b = int(h[0:2], 16), int(h[2:4], 16), int(h[4:6], 16)
    return "#000000" if (0.299 * r + 0.587 * g + 0.114 * b) > 132 else "#ffffff"


class MetroDialog(QDialog):
    """Compact, flat #161616 prompt matching concourse-surfaces.html.

    Uses fixed width + Tool flag so tiling/auto-maximize rules never stretch it fullscreen.
    """

    def __init__(
        self,
        parent: QWidget | None,
        title: str,
        body: str = "",
        buttons: list[tuple[str, str, bool]] | None = None,
        accent: str = "#8cbf26",
    ) -> None:
        super().__init__(parent)
        self.setWindowFlags(
            Qt.WindowType.Tool
            | Qt.WindowType.FramelessWindowHint
            | Qt.WindowType.WindowStaysOnTopHint
        )
        self.setModal(True)
        self.chosen: str | None = None

        fg_on_acc = _accent_fg(accent)
        self.setStyleSheet(
            f"""
            QDialog {{
                background: #161616;
                border: 1px solid #333333;
            }}
            QLabel#dlgTitle {{
                color: #ffffff;
                font-family: "Open Sans";
                font-size: 38px;
                font-weight: 200;
                background: transparent;
            }}
            QLabel#dlgBody {{
                color: #c8c8c8;
                font-family: "Open Sans";
                font-size: 14px;
                background: transparent;
            }}
            QPushButton {{
                background: #2a2a2a;
                color: #ffffff;
                border: none;
                padding: 10px 26px;
                min-width: 104px;
                font-family: "Open Sans";
                font-size: 14px;
                font-weight: 400;
            }}
            QPushButton:hover {{
                background: #3a3a3a;
            }}
            QPushButton[primary="true"] {{
                background: {accent};
                color: {fg_on_acc};
            }}
            QPushButton[primary="true"]:hover {{
                background: {accent};
            }}
            """
        )

        root = QVBoxLayout(self)
        root.setContentsMargins(32, 26, 32, 28)
        root.setSpacing(12)

        t_lbl = QLabel(title)
        t_lbl.setObjectName("dlgTitle")
        root.addWidget(t_lbl)

        if body:
            b_lbl = QLabel(body)
            b_lbl.setObjectName("dlgBody")
            b_lbl.setWordWrap(True)
            root.addWidget(b_lbl)

        root.addSpacing(14)
        row = QHBoxLayout()
        row.setSpacing(8)
        row.addStretch(1)

        for bid, label, primary in (buttons or [("ok", "ok", True), ("cancel", "cancel", False)]):
            btn = QPushButton(label.lower())
            btn.setProperty("primary", "true" if primary else "false")
            btn.setCursor(Qt.CursorShape.PointingHandCursor)
            btn.clicked.connect(lambda _=False, k=bid: self._pick(k))
            row.addWidget(btn)
        root.addLayout(row)

        self.setFixedWidth(540)
        self.adjustSize()
        self.setFixedSize(540, max(190, self.sizeHint().height()))
        self._center(parent)

    def _center(self, parent: QWidget | None) -> None:
        if parent is not None and parent.isVisible():
            pg = parent.frameGeometry()
            x = pg.x() + (pg.width() - self.width()) // 2
            y = pg.y() + (pg.height() - self.height()) // 2
            self.move(max(0, x), max(0, y))
        else:
            scr = QApplication.primaryScreen()
            if scr is not None:
                sg = scr.availableGeometry()
                self.move(
                    sg.x() + (sg.width() - self.width()) // 2,
                    sg.y() + (sg.height() - self.height()) // 2,
                )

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


def ask_open_with(
    parent: QWidget | None,
    filename: str,
    apps: list[tuple[str, str]] | None = None,
    accent: str = "#8cbf26",
) -> str | None:
    choices = apps or [("firefox", "firefox"), ("okular", "okular"), ("manifest", "manifest")]
    btns = [(k, lbl, i == 0) for i, (k, lbl) in enumerate(choices)]
    btns.append(("cancel", "cancel", False))
    d = MetroDialog(parent, "open with", f"choose an app for {filename}", btns, accent)
    d.exec()
    return None if not d.chosen or d.chosen == "cancel" else d.chosen
