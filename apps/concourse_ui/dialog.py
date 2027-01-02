"""Reusable flat Metro dialog components for Concourse standalone PyQt6 apps."""
from pathlib import Path
from PyQt6.QtCore import Qt
from PyQt6.QtWidgets import (
    QApplication, QDialog, QHBoxLayout, QLabel, QLineEdit, QListWidget,
    QListWidgetItem, QPushButton, QVBoxLayout, QWidget,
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


class MetroFileDialog(QDialog):
    """Compact flat Metro Open / Save As / Folder dialog matching concourse-surfaces.html."""

    def __init__(
        self,
        parent: QWidget | None,
        mode: str = "open",          # "open" | "save" | "folder"
        start_path: str = "",
        title: str = "",
        accent: str = "#8cbf26",
        exts: tuple[str, ...] | None = None,
    ) -> None:
        super().__init__(parent)
        self.setWindowFlags(
            Qt.WindowType.Tool
            | Qt.WindowType.FramelessWindowHint
            | Qt.WindowType.WindowStaysOnTopHint
        )
        self.setModal(True)
        self.mode = mode
        self.exts = tuple(e.lower() for e in exts) if exts else None
        self.selected_path: str | None = None

        p = Path(start_path).expanduser() if start_path else Path.home()
        if p.is_file():
            self.current_dir = p.parent
            initial_name = p.name
        elif p.is_dir():
            self.current_dir = p
            initial_name = ""
        else:
            self.current_dir = p.parent if p.parent.is_dir() else Path.home()
            initial_name = p.name if mode == "save" else ""

        fg_on_acc = _accent_fg(accent)
        self.setStyleSheet(
            f"""
            QDialog {{ background: #161616; border: 1px solid #333333; }}
            QLabel#fdTitle {{ color: #ffffff; font-family: "Open Sans"; font-size: 36px; font-weight: 200; background: transparent; }}
            QLabel#fdPath {{ color: #999999; font-family: "Noto Sans Mono"; font-size: 12px; background: transparent; }}
            QPushButton#placeBtn {{
                background: transparent; color: #888888; border: none;
                text-align: left; padding: 6px 4px; font-family: "Open Sans"; font-size: 18px; font-weight: 300;
            }}
            QPushButton#placeBtn:hover {{ color: #ffffff; }}
            QPushButton#placeBtn[active="true"] {{ color: #ffffff; font-weight: 400; }}
            QListWidget {{
                background: #121212; color: #e8e8e8; border: none;
                font-family: "Open Sans"; font-size: 15px; outline: none;
            }}
            QListWidget::item {{ padding: 9px 12px; border: none; }}
            QListWidget::item:hover {{ background: #222222; }}
            QListWidget::item:selected {{ background: {accent}; color: {fg_on_acc}; }}
            QLineEdit {{
                background: #ffffff; color: #000000; border: none;
                padding: 10px 12px; font-family: "Open Sans"; font-size: 14px;
            }}
            QPushButton#actBtn {{
                background: #2a2a2a; color: #ffffff; border: none;
                padding: 10px 26px; min-width: 108px; font-family: "Open Sans"; font-size: 14px;
            }}
            QPushButton#actBtn:hover {{ background: #3a3a3a; }}
            QPushButton#actBtn[primary="true"] {{ background: {accent}; color: {fg_on_acc}; }}
            """
        )

        root = QVBoxLayout(self)
        root.setContentsMargins(28, 22, 28, 24)
        root.setSpacing(12)

        hdr = QLabel(title or ("save as" if mode == "save" else ("select folder" if mode == "folder" else "open")))
        hdr.setObjectName("fdTitle")
        root.addWidget(hdr)

        self.path_lbl = QLabel(str(self.current_dir))
        self.path_lbl.setObjectName("fdPath")
        root.addWidget(self.path_lbl)

        mid = QHBoxLayout()
        mid.setSpacing(20)

        # Left places sidebar
        places_col = QVBoxLayout()
        places_col.setSpacing(2)
        self._place_btns: list[tuple[Path, QPushButton]] = []
        home = Path.home()
        for label, dpath in [
            ("home", home),
            ("documents", home / "Documents"),
            ("downloads", home / "Downloads"),
            ("pictures", home / "Pictures"),
            ("desktop", home / "Desktop"),
            ("videos", home / "Videos"),
        ]:
            if not dpath.is_dir():
                continue
            b = QPushButton(label)
            b.setObjectName("placeBtn")
            b.setCursor(Qt.CursorShape.PointingHandCursor)
            b.clicked.connect(lambda _=False, dp=dpath: self._set_dir(dp))
            places_col.addWidget(b)
            self._place_btns.append((dpath, b))
        places_col.addStretch(1)

        places_wrap = QWidget()
        places_wrap.setFixedWidth(168)
        places_wrap.setLayout(places_col)
        mid.addWidget(places_wrap)

        # Right file list
        self.list_widget = QListWidget()
        self.list_widget.itemClicked.connect(self._on_item_click)
        self.list_widget.itemDoubleClicked.connect(self._on_item_dbl)
        mid.addWidget(self.list_widget, 1)
        root.addLayout(mid, 1)

        # Filename bar (hidden in folder mode)
        self.name_edit = QLineEdit(initial_name)
        self.name_edit.setPlaceholderText("file name...")
        self.name_edit.returnPressed.connect(self._confirm)
        if mode != "folder":
            root.addWidget(self.name_edit)

        # Action row
        btn_row = QHBoxLayout()
        btn_row.setSpacing(8)
        up_btn = QPushButton("↑ up")
        up_btn.setObjectName("actBtn")
        up_btn.clicked.connect(lambda: self._set_dir(self.current_dir.parent))
        btn_row.addWidget(up_btn)
        btn_row.addStretch(1)

        ok_label = "save" if mode == "save" else ("select" if mode == "folder" else "open")
        ok_btn = QPushButton(ok_label)
        ok_btn.setObjectName("actBtn")
        ok_btn.setProperty("primary", "true")
        ok_btn.clicked.connect(self._confirm)

        cancel_btn = QPushButton("cancel")
        cancel_btn.setObjectName("actBtn")
        cancel_btn.clicked.connect(self.reject)

        btn_row.addWidget(ok_btn)
        btn_row.addWidget(cancel_btn)
        root.addLayout(btn_row)

        self.setFixedSize(920, 560)
        self._center(parent)
        self._reload()

    def _center(self, parent: QWidget | None) -> None:
        if parent is not None and parent.isVisible():
            pg = parent.frameGeometry()
            self.move(
                max(0, pg.x() + (pg.width() - self.width()) // 2),
                max(0, pg.y() + (pg.height() - self.height()) // 2),
            )
        else:
            scr = QApplication.primaryScreen()
            if scr is not None:
                sg = scr.availableGeometry()
                self.move(
                    sg.x() + (sg.width() - self.width()) // 2,
                    sg.y() + (sg.height() - self.height()) // 2,
                )

    def _set_dir(self, d: Path) -> None:
        if d.is_dir():
            self.current_dir = d
            self._reload()

    def _reload(self) -> None:
        self.path_lbl.setText(str(self.current_dir))
        for dp, b in self._place_btns:
            is_act = dp.resolve() == self.current_dir.resolve()
            b.setProperty("active", "true" if is_act else "false")
            b.style().unpolish(b)
            b.style().polish(b)

        self.list_widget.clear()
        try:
            entries = sorted(
                self.current_dir.iterdir(),
                key=lambda e: (not e.is_dir(), e.name.lower()),
            )
        except Exception:
            entries = []
        for e in entries:
            if e.name.startswith("."):
                continue
            if self.mode == "folder" and not e.is_dir():
                continue
            if self.exts and not e.is_dir() and e.suffix.lower() not in self.exts:
                continue
            it = QListWidgetItem(("▸ " if e.is_dir() else "  ") + e.name)
            it.setData(Qt.ItemDataRole.UserRole, str(e))
            self.list_widget.addItem(it)

    def _on_item_click(self, item: QListWidgetItem) -> None:
        fp = Path(item.data(Qt.ItemDataRole.UserRole))
        if fp.is_file():
            self.name_edit.setText(fp.name)

    def _on_item_dbl(self, item: QListWidgetItem) -> None:
        fp = Path(item.data(Qt.ItemDataRole.UserRole))
        if fp.is_dir():
            self._set_dir(fp)
        else:
            self.name_edit.setText(fp.name)
            self._confirm()

    def _confirm(self) -> None:
        if self.mode == "folder":
            self.selected_path = str(self.current_dir)
            self.accept()
            return
        name = self.name_edit.text().strip()
        if not name:
            return
        target = Path(name) if Path(name).is_absolute() else (self.current_dir / name)
        if target.is_dir():
            self._set_dir(target)
            return
        self.selected_path = str(target)
        self.accept()


def ask_open_file(
    parent: QWidget | None,
    start_path: str = "",
    title: str = "open file",
    accent: str = "#8cbf26",
    exts: tuple[str, ...] | None = None,
) -> str | None:
    d = MetroFileDialog(parent, "open", start_path, title, accent, exts)
    return d.selected_path if d.exec() == QDialog.DialogCode.Accepted else None


def ask_save_file(
    parent: QWidget | None,
    start_path: str = "",
    title: str = "save as",
    accent: str = "#8cbf26",
) -> str | None:
    d = MetroFileDialog(parent, "save", start_path, title, accent)
    return d.selected_path if d.exec() == QDialog.DialogCode.Accepted else None


def ask_open_folder(
    parent: QWidget | None,
    start_path: str = "",
    title: str = "select folder",
    accent: str = "#8cbf26",
) -> str | None:
    d = MetroFileDialog(parent, "folder", start_path, title, accent)
    return d.selected_path if d.exec() == QDialog.DialogCode.Accepted else None
