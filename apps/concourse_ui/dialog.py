"""Reusable flat Metro dialog components for Concourse standalone PyQt6 apps."""
from pathlib import Path
from PyQt6.QtCore import Qt
from PyQt6.QtWidgets import (
    QApplication, QDialog, QHBoxLayout, QLabel, QLineEdit, QListWidget,
    QListWidgetItem, QPushButton, QSizeGrip, QVBoxLayout, QWidget,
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
                padding: 10px 20px;
                min-width: 84px;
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

        self.adjustSize()
        target_w = max(540, min(820, self.sizeHint().width() + 24))
        self.setFixedWidth(target_w)
        self.adjustSize()
        target_h = max(190, self.sizeHint().height())
        self.setFixedSize(target_w, target_h)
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


def _call_shell_dialog_full(payload: dict, timeout: float = 300.0) -> tuple[bool, str | None, dict]:
    """Invoke the native Quickshell ShellDialogHost over IPC.
    Returns (handled_by_shell, chosen_value_or_None, raw_reply_dict).
    """
    import json
    import os
    import subprocess
    import time
    import uuid

    try:
        from concourse_ui.theme import active_shell_dir
        shell_dir = active_shell_dir()
    except Exception:
        shell_dir = os.environ.get("CONCOURSE_SHELL") or str(
            Path(__file__).resolve().parent.parent.parent / "concourse-kwin" / "shell"
        )
    req_id = uuid.uuid4().hex[:16]
    resp_path = Path(f"/tmp/concourse-dialog-{req_id}.json")
    try:
        res = subprocess.run(
            ["quickshell", "-p", shell_dir, "ipc", "call", "metro", "openDialog", req_id, json.dumps(payload)],
            capture_output=True,
            text=True,
            timeout=4,
        )
        if res.returncode != 0:
            return (False, None, {})
    except Exception:
        return (False, None, {})

    deadline = time.monotonic() + timeout
    try:
        while time.monotonic() < deadline:
            if resp_path.is_file():
                try:
                    data = json.loads(resp_path.read_text(encoding="utf-8"))
                except Exception:
                    return (False, None, {})
                if data.get("status") == "ok":
                    return (True, str(data.get("value") or ""), data)
                if data.get("status") == "cancel":
                    return (True, None, data)
                return (False, None, {})
            QApplication.processEvents()
            time.sleep(0.03)
        return (True, None, {})
    finally:
        try:
            resp_path.unlink(missing_ok=True)
        except Exception:
            pass


def _call_shell_dialog(payload: dict, timeout: float = 300.0) -> tuple[bool, str | None]:
    ok, val, _ = _call_shell_dialog_full(payload, timeout)
    return (ok, val)


def ask_confirm(parent: QWidget | None, title: str, body: str = "", accent: str = "#8cbf26") -> bool:
    ok, val = _call_shell_dialog({
        "mode": "prompt",
        "title": title,
        "body": body,
        "buttons": [
            {"id": "yes", "label": "confirm", "primary": True},
            {"id": "no", "label": "cancel", "primary": False},
        ],
    })
    if ok:
        return val == "yes"
    d = MetroDialog(parent, title, body, [("yes", "confirm", True), ("no", "cancel", False)], accent)
    d.exec()
    return d.chosen == "yes"


def ask_save_changes(parent: QWidget | None, filename: str, accent: str = "#8cbf26") -> str:
    ok, val = _call_shell_dialog({
        "mode": "prompt",
        "title": "save changes?",
        "body": f"{filename} has unsaved changes.",
        "buttons": [
            {"id": "save", "label": "save", "primary": True},
            {"id": "discard", "label": "discard", "primary": False},
            {"id": "cancel", "label": "cancel", "primary": False},
        ],
    })
    if ok:
        return val or "cancel"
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
    show_remember: bool = False,
):
    choices = apps or [("firefox", "firefox"), ("okular", "okular"), ("manifest", "manifest")]
    ok, val, raw = _call_shell_dialog_full({
        "mode": "prompt",
        "title": "open with",
        "body": f"choose an app for {filename}",
        "show_remember": show_remember,
        "buttons": (
            [{"id": k, "label": lbl, "primary": i == 0} for i, (k, lbl) in enumerate(choices)]
            + [{"id": "cancel", "label": "cancel", "primary": False}]
        ),
    })
    if ok:
        picked = None if not val or val == "cancel" else val
        if show_remember:
            return (picked, bool(raw.get("remember", False)))
        return picked
    btns = [(k, lbl, i == 0) for i, (k, lbl) in enumerate(choices)]
    btns.append(("cancel", "cancel", False))
    d = MetroDialog(parent, "open with", f"choose an app for {filename}", btns, accent)
    d.exec()
    picked = None if not d.chosen or d.chosen == "cancel" else d.chosen
    return (picked, False) if show_remember else picked


def ask_create(
    parent: QWidget | None,
    title: str = "create item",
    body: str = "enter a name — extensions like hello.txt auto-select file",
    accent: str = "#8cbf26",
) -> tuple[str | None, str]:
    """Smart create dialog (Enter submits, dropdown picks auto/folder/file/note/script)."""
    ok, val, raw = _call_shell_dialog_full({
        "mode": "create",
        "title": title,
        "body": body,
        "placeholder": "e.g. hello.txt or projects/",
        "ok_label": "create",
    })
    if ok:
        if not val or not val.strip():
            return (None, "folder")
        item_type = str(raw.get("item_type") or "file")
        return (val.strip(), item_type)
    name = ask_input(parent, title, body, placeholder="e.g. hello.txt or projects/", ok_label="create", accent=accent)
    if not name or not name.strip():
        return (None, "folder")
    s = name.strip()
    if s.endswith("/"):
        return (s, "folder")
    base = s.split("/")[-1]
    if "." in base and not base.startswith("."):
        return (s, "note" if base.lower().endswith(".md") else ("script" if base.lower().endswith(".sh") else "file"))
    return (s, "folder")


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
            QLabel#fdTitle {{ color: #ffffff; font-family: "Open Sans"; font-size: 36px; font-weight: 300; background: transparent; }}
            QLabel#fdPath {{ color: #999999; font-family: "Noto Sans Mono"; font-size: 12px; font-weight: 400; background: transparent; }}
            QPushButton#placeBtn {{
                background: transparent; color: #888888; border: none;
                text-align: left; padding: 6px 4px; font-family: "Open Sans"; font-size: 18px; font-weight: 300;
            }}
            QPushButton#placeBtn:hover {{ color: #ffffff; }}
            QPushButton#placeBtn[active="true"] {{ color: #ffffff; font-weight: 400; }}
            QListWidget {{
                background: #121212; color: #e8e8e8; border: none;
                font-family: "Open Sans"; font-size: 14px; font-weight: 400; outline: none;
            }}
            QListWidget::item {{ padding: 9px 12px; border: none; font-weight: 400; }}
            QListWidget::item:hover {{ background: #222222; }}
            QListWidget::item:selected {{ background: {accent}; color: {fg_on_acc}; }}
            QLineEdit {{
                background: #0d0d0d; color: #f2f2f2; border: 1px solid #3a3a3a;
                padding: 10px 12px; font-family: "Open Sans"; font-size: 14px; font-weight: 400;
                selection-background-color: {accent}; selection-color: {fg_on_acc};
            }}
            QLineEdit:focus {{
                border: 1px solid {accent};
                background: #101010;
            }}
            QPushButton#actBtn {{
                background: #2a2a2a; color: #ffffff; border: none;
                padding: 10px 26px; min-width: 108px; font-family: "Open Sans"; font-size: 14px; font-weight: 400;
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
        grip = QSizeGrip(self)
        grip.setFixedSize(16, 16)
        btn_row.addWidget(grip, 0, Qt.AlignmentFlag.AlignBottom | Qt.AlignmentFlag.AlignRight)
        root.addLayout(btn_row)

        self._drag_offset = None
        self.setMinimumSize(640, 420)
        self.resize(920, 560)
        self._center(parent)
        self._reload()

    def mousePressEvent(self, event) -> None:
        if event.button() == Qt.MouseButton.LeftButton and event.position().y() <= 84:
            self._drag_offset = event.globalPosition().toPoint() - self.frameGeometry().topLeft()
            event.accept()
            return
        super().mousePressEvent(event)

    def mouseMoveEvent(self, event) -> None:
        if self._drag_offset is not None and event.buttons() & Qt.MouseButton.LeftButton:
            self.move(event.globalPosition().toPoint() - self._drag_offset)
            event.accept()
            return
        super().mouseMoveEvent(event)

    def mouseReleaseEvent(self, event) -> None:
        self._drag_offset = None
        super().mouseReleaseEvent(event)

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
    ok, val = _call_shell_dialog({
        "mode": "open",
        "start_path": start_path,
        "title": title,
        "exts": list(exts) if exts else [],
    })
    if ok:
        return val
    d = MetroFileDialog(parent, "open", start_path, title, accent, exts)
    return d.selected_path if d.exec() == QDialog.DialogCode.Accepted else None


def ask_save_file(
    parent: QWidget | None,
    start_path: str = "",
    title: str = "save as",
    accent: str = "#8cbf26",
) -> str | None:
    ok, val = _call_shell_dialog({
        "mode": "save",
        "start_path": start_path,
        "title": title,
    })
    if ok:
        return val
    d = MetroFileDialog(parent, "save", start_path, title, accent)
    return d.selected_path if d.exec() == QDialog.DialogCode.Accepted else None


def ask_open_folder(
    parent: QWidget | None,
    start_path: str = "",
    title: str = "select folder",
    accent: str = "#8cbf26",
) -> str | None:
    ok, val = _call_shell_dialog({
        "mode": "folder",
        "start_path": start_path,
        "title": title,
    })
    if ok:
        return val
    d = MetroFileDialog(parent, "folder", start_path, title, accent)
    return d.selected_path if d.exec() == QDialog.DialogCode.Accepted else None


def ask_input(
    parent: QWidget | None,
    title: str,
    body: str = "",
    initial: str = "",
    placeholder: str = "",
    secret: bool = False,
    ok_label: str = "ok",
    accent: str = "#8cbf26",
) -> str | None:
    """Ask for a single-line text or password value via the native ShellDialogHost."""
    ok, val = _call_shell_dialog({
        "mode": "input",
        "title": title,
        "body": body,
        "initial_value": initial,
        "placeholder": placeholder,
        "secret": secret,
        "ok_label": ok_label,
    })
    if ok:
        return val
    # Graceful compact PyQt6 fallback if shell IPC is unreachable
    d = MetroDialog(parent, title, body, [("ok", ok_label, True), ("cancel", "cancel", False)], accent)
    inp = QLineEdit(initial)
    inp.setPlaceholderText(placeholder)
    if secret:
        inp.setEchoMode(QLineEdit.EchoMode.Password)
    inp.setStyleSheet(
        f"QLineEdit {{ background: #0d0d0d; color: #f2f2f2; border: 1px solid #3a3a3a; "
        f"padding: 10px 12px; font-family: 'Open Sans'; font-size: 14px; font-weight: 400; }}"
        f"QLineEdit:focus {{ border: 1px solid {accent}; }}"
    )
    d.layout().insertWidget(d.layout().count() - 2, inp)
    d.setFixedSize(d.width(), d.height() + 52)
    inp.setFocus()
    inp.selectAll()
    if d.exec() == QDialog.DialogCode.Accepted and d.chosen == "ok":
        return inp.text()
    return None


if __name__ == "__main__":
    # CLI mode used by concourse-file-portal.py (prints chosen path or exits 1)
    import json
    import sys

    req = json.loads(sys.argv[1]) if len(sys.argv) > 1 else {}
    app = QApplication(sys.argv[:1])
    app.setApplicationName("concourse-dialog")
    app.setDesktopFileName("concourse-dialog")
    app.setStyle("Fusion")
    from PyQt6.QtGui import QFont
    app.setFont(QFont("Open Sans", 10, QFont.Weight.Normal))
    accent_hex = str(req.get("accent") or "#8cbf26")
    try:
        cfg_p = Path.home() / ".config" / "concourse" / "settings.json"
        if cfg_p.is_file():
            cfg = json.loads(cfg_p.read_text(encoding="utf-8"))
            acc_map = {
                "lime": "#8cbf26", "emerald": "#008a00", "cyan": "#1ba1e2",
                "teal": "#00aba9", "violet": "#6a00ff", "magenta": "#d80073",
                "crimson": "#e51400", "amber": "#f0a30a", "cobalt": "#0050ef",
            }
            accent_hex = acc_map.get(str(cfg.get("accent_name", "lime")), accent_hex)
    except Exception:
        pass
    mode = str(req.get("mode") or "open")
    start = str(req.get("start_path") or str(Path.home()))
    title = str(req.get("title") or ("save as" if mode == "save" else ("select folder" if mode == "folder" else "open")))
    dlg = MetroFileDialog(None, mode, start, title, accent_hex)
    if dlg.exec() == QDialog.DialogCode.Accepted and dlg.selected_path:
        print(dlg.selected_path, flush=True)
        sys.exit(0)
    sys.exit(1)
