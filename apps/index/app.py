#!/usr/bin/env python3
"""Concourse Index — Clean Editorial Metro File Manager (PyQt6)."""

from __future__ import annotations

import datetime
import os
import stat
import subprocess
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from PyQt6.QtCore import Qt
from PyQt6.QtWidgets import (
    QApplication,
    QDialog,
    QGridLayout,
    QHBoxLayout,
    QLabel,
    QLineEdit,
    QListWidget,
    QListWidgetItem,
    QMainWindow,
    QPushButton,
    QScrollArea,
    QVBoxLayout,
    QWidget,
)

from concourse_ui import sound
from concourse_ui.theme import METRO_ROOT, theme
from concourse_ui.widgets import AppHeader, MetroButton

IMG_EXTS = {".png", ".jpg", ".jpeg", ".webp", ".bmp", ".gif"}
AUDIO_EXTS = {".mp3", ".wav", ".flac", ".ogg", ".m4a", ".opus"}
CODE_EXTS = {".py", ".js", ".ts", ".rs", ".qml", ".sh", ".c", ".cpp", ".json", ".kdl", ".toml", ".yaml", ".yml"}
DOC_EXTS = {".md", ".txt", ".pdf", ".doc", ".docx", ".conf", ".log"}
LAUNCHER = str(METRO_ROOT / "apps" / "bin" / "launch-app.sh")


def fmt_size(b: int) -> str:
    if b < 1024:
        return f"{b} B"
    if b < 1024 * 1024:
        return f"{b / 1024:.1f} KB"
    if b < 1024**3:
        return f"{b / (1024 * 1024):.1f} MB"
    return f"{b / (1024**3):.2f} GB"


def entry_accent(path: Path) -> str:
    if path.is_dir():
        return theme.accent
    ext = path.suffix.lower()
    if ext in IMG_EXTS:
        return "#d48800"
    if ext in AUDIO_EXTS:
        return "#d80073"
    if ext in CODE_EXTS:
        return "#0089c7"
    if ext in DOC_EXTS:
        return "#6a00ff"
    return "#647687"


def entry_tag(path: Path) -> str:
    if path.is_dir():
        try:
            n = sum(1 for _ in path.iterdir())
            return f"{n} items"
        except OSError:
            return "folder"
    ext = path.suffix.lstrip(".").upper()
    return ext[:5] if ext else "FILE"


def entry_glyph(path: Path) -> str:
    custom = theme.custom_icons.get(str(path))
    if custom:
        return custom
    if path.is_dir():
        return "▤"
    ext = path.suffix.lower()
    if ext in IMG_EXTS:
        return "◫"
    if ext in AUDIO_EXTS:
        return "♪"
    if ext in CODE_EXTS:
        return ">_"
    if ext in DOC_EXTS:
        return "✎"
    return "▭"


class NewItemDialog(QDialog):
    def __init__(self, parent: QWidget | None = None) -> None:
        super().__init__(parent)
        self.setWindowTitle("new item")
        self.setFixedWidth(400)
        self.setWindowFlags(Qt.WindowType.FramelessWindowHint | Qt.WindowType.Dialog)
        self.selected_type = "folder"

        lay = QVBoxLayout(self)
        lay.setContentsMargins(28, 24, 28, 24)
        lay.setSpacing(14)

        t = QLabel("new item")
        t.setStyleSheet(f"color: {theme.fg}; font-size: 28px; font-weight: 200; border: none;")
        lay.addWidget(t)

        self.name_inp = QLineEdit()
        self.name_inp.setPlaceholderText("e.g. projects or notes.md")
        lay.addWidget(self.name_inp)

        tr = QHBoxLayout()
        tr.setSpacing(6)
        self.type_btns: dict[str, MetroButton] = {}
        for kind in ("folder", "file", "note", "script"):
            b = MetroButton(kind, primary=(kind == "folder"))
            b.clicked.connect(lambda _=False, k=kind: self._pick_type(k))
            self.type_btns[kind] = b
            tr.addWidget(b)
        lay.addLayout(tr)

        br = QHBoxLayout()
        br.addStretch(1)
        bc = MetroButton("cancel")
        bc.clicked.connect(self.reject)
        bo = MetroButton("create", primary=True)
        bo.clicked.connect(self.accept)
        br.addWidget(bc)
        br.addWidget(bo)
        lay.addLayout(br)
        self.setStyleSheet(f"QDialog {{ background: {theme.bg_elev}; border: 2px solid {theme.accent}; }}" + theme.base_qss())

    def _pick_type(self, kind: str) -> None:
        sound.play("tick")
        self.selected_type = kind
        for k, b in self.type_btns.items():
            b.primary = (k == kind)
            b.apply_theme()


class _EntryCard(QWidget):
    """Crisp editorial Metro card for a folder or file (color-coded left stripe + clean hierarchy)."""

    def __init__(self, path: Path, on_select, on_open, parent: QWidget | None = None) -> None:
        super().__init__(parent)
        self.path = path
        self._on_select = on_select
        self._on_open = on_open
        self.setCursor(Qt.CursorShape.PointingHandCursor)
        self.setFixedHeight(112)
        self.setObjectName("entryCard")
        self.setAttribute(Qt.WidgetAttribute.WA_StyledBackground, True)

        is_dir = path.is_dir()
        accent = entry_accent(path)
        bg = theme.accent if (is_dir and theme.glass_mode) else theme.bg_elev
        fg = "#ffffff" if (is_dir and theme.glass_mode) else theme.fg
        sub_fg = "#d8f0d8" if (is_dir and theme.glass_mode) else theme.fg_muted

        lay = QVBoxLayout(self)
        lay.setContentsMargins(16, 14, 14, 14)
        lay.setSpacing(6)

        top = QHBoxLayout()
        glyph = QLabel(entry_glyph(path))
        glyph.setStyleSheet(f"color: {fg if is_dir else accent}; font-size: 20px; border: none; background: transparent;")
        tag = QLabel(entry_tag(path))
        tag.setStyleSheet(f"color: {sub_fg}; font-size: 10px; font-weight: 600; letter-spacing: 0.8px; border: none; background: transparent;")
        top.addWidget(glyph)
        top.addStretch(1)
        top.addWidget(tag)
        lay.addLayout(top)

        lay.addStretch(1)

        name = QLabel(path.name)
        name.setStyleSheet(f"color: {fg}; font-size: 15px; font-weight: 300; border: none; background: transparent;")
        name.setWordWrap(False)
        lay.addWidget(name)

        if not is_dir:
            try:
                sz = fmt_size(path.stat().st_size)
            except OSError:
                sz = "—"
            sz_lbl = QLabel(sz)
            sz_lbl.setStyleSheet(f"color: {sub_fg}; font-size: 11px; border: none; background: transparent;")
            lay.addWidget(sz_lbl)

        self.setStyleSheet(
            f"#entryCard {{ background: {bg}; border: 1px solid {theme.border}; border-left: 3px solid {accent}; }}"
            f"#entryCard:hover {{ border: 1px solid {theme.fg}; border-left: 3px solid {accent}; }}"
        )

    def mousePressEvent(self, event) -> None:  # noqa: N802
        if event.button() == Qt.MouseButton.LeftButton:
            sound.play("tick")
            self._on_select(self.path)
        super().mousePressEvent(event)

    def mouseDoubleClickEvent(self, event) -> None:  # noqa: N802
        if event.button() == Qt.MouseButton.LeftButton:
            self._on_open(self.path)
        super().mouseDoubleClickEvent(event)


class IndexWindow(QMainWindow):
    def __init__(self, start_path: str | None = None) -> None:
        super().__init__()
        self.setWindowTitle("index — concourse")
        self.resize(1120, 700)
        self.setWindowFlags(Qt.WindowType.FramelessWindowHint | Qt.WindowType.Window)

        self.current_path = Path(start_path) if (start_path and os.path.isdir(start_path)) else Path.home()
        self.entries: list[Path] = []
        self.selected: Path | None = None
        self.view_pref = "tiles"
        self.show_hidden = False

        central = QWidget()
        self.setCentralWidget(central)
        outer = QVBoxLayout(central)
        outer.setContentsMargins(0, 0, 0, 0)
        outer.setSpacing(0)

        # Clean Metro header with search + actions
        self.header = AppHeader(
            "index",
            "",
            window=self,
            description="Clean editorial Metro file manager with pinned places, color-coded cards, and live details.",
        )
        self.header.add_menu_item("new item", self.open_new_dialog)
        self.header.add_menu_item("pin current folder", self._pin_current)
        self.header.add_menu_item("open in tunnel", self._open_in_tunnel)
        self.header.add_menu_separator()
        self.header.add_menu_item("see hidden files", self._toggle_hidden, checked_getter=lambda: self.show_hidden)

        self.search_inp = QLineEdit()
        self.search_inp.setPlaceholderText("filter folder…")
        self.search_inp.setFixedHeight(32)
        self.search_inp.setFixedWidth(220)
        self.search_inp.textChanged.connect(lambda _t: self._render_entries(self._current_filtered()))
        self.header.add_action(self.search_inp)

        btn_new = MetroButton("+ new", primary=True)
        btn_new.clicked.connect(self.open_new_dialog)
        self.btn_mode = MetroButton("list")
        self.btn_mode.clicked.connect(self._toggle_view)
        self.header.add_action(btn_new)
        self.header.add_action(self.btn_mode)
        outer.addWidget(self.header)

        # Main 3-pane editorial body: Places Rail | Content | Inspector
        body = QHBoxLayout()
        body.setContentsMargins(0, 0, 0, 0)
        body.setSpacing(0)

        # Left Places sidebar (clean, airy, zero ribbon clutter!)
        self.rail = QWidget()
        self.rail.setObjectName("indexRail")
        self.rail.setFixedWidth(190)
        rl = QVBoxLayout(self.rail)
        rl.setContentsMargins(0, 18, 0, 18)
        rl.setSpacing(2)
        cap = QLabel("places")
        cap.setStyleSheet(f"color: {theme.accent}; font-size: 10px; font-weight: 600; letter-spacing: 1px; padding: 0 22px 10px 22px; border: none;")
        rl.addWidget(cap)
        self.places_lay = QVBoxLayout()
        self.places_lay.setSpacing(2)
        rl.addLayout(self.places_lay)
        rl.addStretch(1)

        btn_pin = QPushButton("+  pin this folder")
        btn_pin.setFixedHeight(38)
        btn_pin.setCursor(Qt.CursorShape.PointingHandCursor)
        btn_pin.setStyleSheet(
            f"QPushButton {{ background: transparent; color: {theme.fg_muted}; border: none; text-align: left; padding: 0 22px; font-size: 13px; }}"
            f"QPushButton:hover {{ color: {theme.accent}; }}"
        )
        btn_pin.clicked.connect(self._pin_current)
        rl.addWidget(btn_pin)
        body.addWidget(self.rail)

        # Center area: Path breadcrumb + scrollable cards / spacious list
        self.center = QWidget()
        cl = QVBoxLayout(self.center)
        cl.setContentsMargins(0, 0, 0, 0)
        cl.setSpacing(0)

        path_bar = QWidget()
        path_bar.setObjectName("indexPathBar")
        path_bar.setFixedHeight(44)
        pbl = QHBoxLayout(path_bar)
        pbl.setContentsMargins(24, 0, 20, 0)
        pbl.setSpacing(10)
        btn_up = QPushButton("↑")
        btn_up.setFixedSize(28, 28)
        btn_up.setCursor(Qt.CursorShape.PointingHandCursor)
        btn_up.setStyleSheet(f"QPushButton {{ color: {theme.fg_muted}; border: 1px solid {theme.border}; font-size: 14px; }} QPushButton:hover {{ border-color: {theme.accent}; color: {theme.accent}; }}")
        btn_up.clicked.connect(lambda: self.load_dir(self.current_path.parent))
        self.path_lbl = QLabel("")
        self.path_lbl.setStyleSheet(f"color: {theme.fg}; font-size: 14px; font-weight: 200; border: none;")
        pbl.addWidget(btn_up)
        pbl.addWidget(self.path_lbl, 1)
        self.count_lbl = QLabel("")
        self.count_lbl.setStyleSheet(f"color: {theme.fg_dim}; font-size: 11px; border: none;")
        pbl.addWidget(self.count_lbl)
        cl.addWidget(path_bar)

        self.scroll_tiles = QScrollArea()
        self.scroll_tiles.setWidgetResizable(True)
        self.scroll_tiles.setHorizontalScrollBarPolicy(Qt.ScrollBarPolicy.ScrollBarAlwaysOff)
        self.scroll_tiles.setStyleSheet("QScrollArea { border: none; background: transparent; }")
        self.tiles_host = QWidget()
        self.tiles_grid = QGridLayout(self.tiles_host)
        self.tiles_grid.setContentsMargins(24, 22, 24, 24)
        self.tiles_grid.setSpacing(14)
        self.scroll_tiles.setWidget(self.tiles_host)

        self.list_view = QListWidget()
        self.list_view.itemClicked.connect(lambda it: self._select(Path(it.data(Qt.ItemDataRole.UserRole))))
        self.list_view.itemDoubleClicked.connect(lambda it: self._open_path(Path(it.data(Qt.ItemDataRole.UserRole))))

        cl.addWidget(self.scroll_tiles, 1)
        cl.addWidget(self.list_view, 1)
        body.addWidget(self.center, 1)

        # Sleek right details inspector
        self.inspector = QWidget()
        self.inspector.setObjectName("indexInspector")
        self.inspector.setFixedWidth(252)
        il = QVBoxLayout(self.inspector)
        il.setContentsMargins(22, 22, 22, 22)
        il.setSpacing(12)
        self.ins_cap = QLabel("details")
        self.ins_icon = QLabel("◎")
        self.ins_icon.setFixedHeight(92)
        self.ins_icon.setAlignment(Qt.AlignmentFlag.AlignCenter)
        self.ins_name = QLabel("select an item")
        self.ins_name.setWordWrap(True)
        self.ins_meta = QLabel("double-click a card to open")
        self.ins_meta.setWordWrap(True)
        self.btn_open_item = MetroButton("open", primary=True)
        self.btn_open_item.clicked.connect(lambda: self.selected and self._open_path(self.selected))
        self.btn_open_tunnel = MetroButton("open in tunnel")
        self.btn_open_tunnel.clicked.connect(self._open_in_tunnel)
        il.addWidget(self.ins_cap)
        il.addWidget(self.ins_icon)
        il.addWidget(self.ins_name)
        il.addWidget(self.ins_meta)
        il.addStretch(1)
        il.addWidget(self.btn_open_item)
        il.addWidget(self.btn_open_tunnel)
        body.addWidget(self.inspector)

        outer.addLayout(body, 1)
        self.apply_theme()
        theme.changed.connect(self.apply_theme)
        self._rebuild_places()
        self.load_dir(self.current_path)

    def _toggle_hidden(self) -> None:
        self.show_hidden = not self.show_hidden
        self.load_dir(self.current_path)

    def _toggle_view(self) -> None:
        sound.play("tick")
        self.view_pref = "list" if self.view_pref == "tiles" else "tiles"
        self.btn_mode.setText("tiles" if self.view_pref == "list" else "list")
        self._render_entries(self._current_filtered())

    def _rebuild_places(self) -> None:
        while self.places_lay.count():
            it = self.places_lay.takeAt(0)
            if it.widget():
                it.widget().deleteLater()
        for raw in theme.pinned_folders[:10]:
            p = Path(raw)
            if not p.is_dir():
                continue
            label = "home" if p == Path.home() else (p.name.lower() or "/")
            active = (p == self.current_path)
            b = QPushButton(label)
            b.setFixedHeight(40)
            b.setCursor(Qt.CursorShape.PointingHandCursor)
            b.setStyleSheet(
                f"QPushButton {{ background: {'transparent' if not active else theme.bg_hover}; "
                f"color: {theme.accent if active else theme.fg}; border: none; "
                f"border-left: 3px solid {theme.accent if active else 'transparent'}; "
                f"text-align: left; padding: 0 20px; font-size: 15px; font-weight: {'400' if active else '200'}; }}"
                f"QPushButton:hover {{ background: {theme.bg_hover}; color: {theme.fg}; }}"
            )
            b.clicked.connect(lambda _=False, t=p: self.load_dir(t))
            self.places_lay.addWidget(b)

    def _pin_current(self) -> None:
        s = str(self.current_path)
        if s not in theme.pinned_folders:
            theme.pinned_folders.append(s)
            theme.save()
            sound.play("snap")
            self._rebuild_places()

    def load_dir(self, path: Path) -> None:
        if not path.is_dir():
            return
        self.current_path = path
        self.selected = None
        rel = str(path).replace(str(Path.home()), "home", 1) if str(path).startswith(str(Path.home())) else str(path)
        self.path_lbl.setText(rel.replace("/", "  /  "))
        try:
            items = [p for p in path.iterdir() if self.show_hidden or not p.name.startswith(".")]
            items.sort(key=lambda p: (not p.is_dir(), p.name.lower()))
            self.entries = items[:180]
        except OSError:
            self.entries = []
        self._rebuild_places()
        self._render_entries(self._current_filtered())
        self.ins_name.setText("select an item")
        self.ins_icon.setText("◎")
        self.ins_meta.setText("double-click a card to open")

    def _current_filtered(self) -> list[Path]:
        q = self.search_inp.text().strip().lower()
        return self.entries if not q else [p for p in self.entries if q in p.name.lower()]

    def _render_entries(self, items: list[Path]) -> None:
        self.count_lbl.setText(f"{len(items)} items")
        use_tiles = (self.view_pref == "tiles")
        self.scroll_tiles.setVisible(use_tiles)
        self.list_view.setVisible(not use_tiles)

        while self.tiles_grid.count():
            child = self.tiles_grid.takeAt(0)
            if child.widget():
                child.widget().deleteLater()

        if use_tiles:
            avail_w = max(240, self.center.width() - 48)
            cols = max(1, avail_w // 196)
            for i, p in enumerate(items):
                card = _EntryCard(p, self._select, self._open_path)
                self.tiles_grid.addWidget(card, i // cols, i % cols)
            for c in range(cols):
                self.tiles_grid.setColumnStretch(c, 1)
            self.tiles_grid.setRowStretch((len(items) // max(1, cols)) + 1, 1)
        else:
            self.list_view.clear()
            for p in items:
                tag = entry_tag(p)
                sz = "" if p.is_dir() else fmt_size(p.stat().st_size) if p.exists() else ""
                it = QListWidgetItem(f"{entry_glyph(p)}    {p.name}    ·    {tag}    {sz}")
                it.setData(Qt.ItemDataRole.UserRole, str(p))
                self.list_view.addItem(it)

    def _select(self, path: Path) -> None:
        self.selected = path
        self.ins_name.setText(path.name)
        self.ins_icon.setText(entry_glyph(path))
        self.ins_icon.setStyleSheet(f"background: {entry_accent(path)}; color: #ffffff; font-size: 38px; border: none;")
        try:
            st = path.stat()
            kind = "folder" if path.is_dir() else (f"{path.suffix[1:].lower()} file" if path.suffix else "file")
            perms = stat.filemode(st.st_mode)
            mod = datetime.datetime.fromtimestamp(st.st_mtime).strftime("%Y-%m-%d %H:%M")
            self.ins_meta.setText(f"type      {kind}\nsize      {fmt_size(st.st_size)}\nmode      {perms}\nmodified  {mod}")
        except OSError:
            self.ins_meta.setText("unable to read metadata")

    def _open_path(self, path: Path) -> None:
        sound.play("press")
        if path.is_dir():
            self.load_dir(path)
            return
        ext = path.suffix.lower()
        target_app = "lens" if ext in IMG_EXTS else ("pulse" if ext in AUDIO_EXTS else "manifest")
        subprocess.Popen(
            [LAUNCHER, target_app, str(path)],
            stdin=subprocess.DEVNULL,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            start_new_session=True,
            close_fds=True,
        )

    def _open_in_tunnel(self) -> None:
        sound.play("press")
        target = self.selected if (self.selected and self.selected.is_dir()) else self.current_path
        subprocess.Popen(
            [LAUNCHER, "tunnel", str(target)],
            stdin=subprocess.DEVNULL,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            start_new_session=True,
            close_fds=True,
        )

    def open_new_dialog(self) -> None:
        sound.play("tick")
        dlg = NewItemDialog(self)
        if dlg.exec() == QDialog.DialogCode.Accepted:
            raw = dlg.name_inp.text().strip()
            if not raw:
                return
            if dlg.selected_type == "note" and "." not in raw:
                raw += ".md"
            elif dlg.selected_type == "script" and "." not in raw:
                raw += ".sh"
            target = self.current_path / raw
            if dlg.selected_type == "folder":
                target.mkdir(parents=True, exist_ok=True)
            elif dlg.selected_type == "script":
                target.write_text("#!/usr/bin/env bash\n", encoding="utf-8")
                target.chmod(0o755)
            else:
                target.touch()
            sound.play("snap")
            self.load_dir(self.current_path)

    def resizeEvent(self, event) -> None:  # noqa: N802
        super().resizeEvent(event)
        self.inspector.setVisible(self.width() >= 820)
        self.rail.setVisible(self.width() >= 640)
        self._render_entries(self._current_filtered())

    def apply_theme(self) -> None:
        self.setStyleSheet(theme.base_qss())
        self.rail.setStyleSheet(f"#indexRail {{ background: {theme.bg_elev}; border-right: 1px solid {theme.border}; }}")
        self.inspector.setStyleSheet(f"#indexInspector {{ background: {theme.bg_elev}; border-left: 1px solid {theme.border}; }}")
        self.center.findChild(QWidget, "indexPathBar").setStyleSheet(f"#indexPathBar {{ background: {theme.bg}; border-bottom: 1px solid {theme.border}; }}")
        self.ins_cap.setStyleSheet(f"color: {theme.accent}; font-size: 10px; font-weight: 600; letter-spacing: 1px; border: none;")
        self.ins_icon.setStyleSheet(f"background: {theme.tile_neutral}; color: {theme.accent}; font-size: 38px; border: none;")
        self.ins_name.setStyleSheet(f"color: {theme.fg}; font-size: 18px; font-weight: 200; border: none;")
        self.ins_meta.setStyleSheet(f"color: {theme.fg_muted}; font-size: 12px; border: none;")
        self.list_view.setStyleSheet(
            f"QListWidget {{ background: {theme.bg}; border: none; padding: 8px 18px; font-size: 14px; font-weight: 200; }}"
            f"QListWidget::item {{ padding: 12px 16px; border-bottom: 1px solid {theme.border}; color: {theme.fg}; }}"
            f"QListWidget::item:selected {{ background: {theme.accent}; color: #ffffff; }}"
            f"QListWidget::item:hover {{ background: {theme.bg_hover}; }}"
        )


def main() -> int:
    app = QApplication(sys.argv)
    app.setDesktopFileName("concourse-index")
    target = sys.argv[1] if len(sys.argv) > 1 else None
    win = IndexWindow(target)
    win.show()
    return app.exec()


if __name__ == "__main__":
    raise SystemExit(main())
