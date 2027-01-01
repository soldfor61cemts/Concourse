#!/usr/bin/env python3
"""Concourse Lens — Standalone photo viewer (PyQt6)."""

from __future__ import annotations

import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from PyQt6.QtCore import Qt
from PyQt6.QtGui import QPixmap, QTransform
from PyQt6.QtWidgets import (
    QApplication,
    QDialog,
    QHBoxLayout,
    QLabel,
    QListWidget,
    QListWidgetItem,
    QMainWindow,
    QPushButton,
    QVBoxLayout,
    QWidget,
)

from concourse_ui import sound
from concourse_ui.theme import theme
from concourse_ui.widgets import AppHeader, MetroButton

IMG_EXTS = {".png", ".jpg", ".jpeg", ".webp", ".bmp", ".gif"}


class LensWindow(QMainWindow):
    def __init__(self, target: str | None = None) -> None:
        super().__init__()
        self.setWindowTitle("lens — concourse")
        self.resize(1024, 660)
        self.setWindowFlags(Qt.WindowType.FramelessWindowHint | Qt.WindowType.Window)

        self.images: list[Path] = []
        self.idx = 0
        self.fill_mode = False

        central = QWidget()
        self.setCentralWidget(central)
        layout = QVBoxLayout(central)
        layout.setContentsMargins(0, 0, 0, 0)
        layout.setSpacing(0)

        self.header = AppHeader(
            "lens",
            "pictures",
            window=self,
            description="Clean photo viewer with fit/fill scaling and keyboard/arrow folder navigation.",
        )
        self.header.add_menu_item("open photo / folder", self.pick_file)
        self.header.add_menu_item("toggle fit / fill", self.toggle_fit)
        self.header.add_menu_separator()
        self.header.add_menu_item("rotate left 90°", lambda: self.rotate(-90))
        self.header.add_menu_item("rotate right 90°", lambda: self.rotate(90))
        self.header.add_menu_item("crop center 4:3 (save copy)", self.crop_center)
        self.header.add_menu_separator()
        self.header.add_menu_item("previous photo", lambda: self.step(-1))
        self.header.add_menu_item("next photo", lambda: self.step(1))
        btn_open = MetroButton("open")
        btn_open.clicked.connect(self.pick_file)
        btn_rot = MetroButton("↻")
        btn_rot.setToolTip("Rotate 90° right")
        btn_rot.clicked.connect(lambda: self.rotate(90))
        btn_crop = MetroButton("crop")
        btn_crop.clicked.connect(self.crop_center)
        self.btn_fit = MetroButton("fill")
        self.btn_fit.clicked.connect(self.toggle_fit)
        self.header.add_action(btn_open)
        self.header.add_action(btn_rot)
        self.header.add_action(btn_crop)
        self.header.add_action(self.btn_fit)
        self.rotation_deg = 0
        layout.addWidget(self.header)

        self.canvas = QLabel("no images found — click open or pass a folder/image path")
        self.canvas.setAlignment(Qt.AlignmentFlag.AlignCenter)
        layout.addWidget(self.canvas, 1)

        self.footer = QWidget()
        self.footer.setFixedHeight(44)
        fl = QHBoxLayout(self.footer)
        fl.setContentsMargins(24, 0, 24, 0)
        self.btn_prev = MetroButton("← prev")
        self.btn_prev.clicked.connect(lambda: self.step(-1))
        self.count_lbl = QLabel("0 / 0")
        self.info_lbl = QLabel("")
        self.btn_next = MetroButton("next →")
        self.btn_next.clicked.connect(lambda: self.step(1))
        fl.addWidget(self.btn_prev)
        fl.addStretch(1)
        fl.addWidget(self.count_lbl)
        fl.addSpacing(16)
        fl.addWidget(self.info_lbl)
        fl.addStretch(1)
        fl.addWidget(self.btn_next)
        layout.addWidget(self.footer)

        self.apply_theme()
        theme.changed.connect(self.apply_theme)

        if target:
            self.open_target(Path(target))
        else:
            pics = Path.home() / "Pictures"
            if pics.is_dir():
                self.open_target(pics)

    def open_target(self, path: Path) -> None:
        if path.is_file() and path.suffix.lower() in IMG_EXTS:
            folder = path.parent
            self.images = sorted([p for p in folder.iterdir() if p.is_file() and p.suffix.lower() in IMG_EXTS])
            self.idx = self.images.index(path) if path in self.images else 0
        elif path.is_dir():
            self.images = sorted([p for p in path.iterdir() if p.is_file() and p.suffix.lower() in IMG_EXTS])
            self.idx = 0
        self.render_image()

    def pick_file(self) -> None:
        """Custom Metro folder/image picker (matches Index redesign — zero ugly QFileDialog!)."""
        dlg = QDialog(self)
        dlg.setWindowTitle("open photo or folder")
        dlg.setFixedSize(620, 480)
        dlg.setWindowFlags(Qt.WindowType.FramelessWindowHint | Qt.WindowType.Dialog)
        dlg.setStyleSheet(f"QDialog {{ background: {theme.bg_elev}; border: 2px solid {theme.accent}; }}")
        cur = [Path.home() / "Pictures" if (Path.home() / "Pictures").is_dir() else Path.home()]

        lay = QVBoxLayout(dlg)
        lay.setContentsMargins(24, 20, 24, 20)
        lay.setSpacing(12)
        hdr = QLabel("open image or directory")
        hdr.setStyleSheet(f"color: {theme.fg}; font-size: 26px; font-weight: 200; border: none;")
        path_lbl = QLabel(str(cur[0]))
        path_lbl.setStyleSheet(f"color: {theme.accent_text}; font-size: 11px; border: none;")
        lay.addWidget(hdr)
        lay.addWidget(path_lbl)

        quick = QHBoxLayout()
        lst = QListWidget()
        lst.setStyleSheet(
            f"QListWidget {{ background: {theme.bg}; border: 1px solid {theme.border}; color: {theme.fg}; font-size: 14px; }}"
            f"QListWidget::item {{ padding: 10px 14px; border-bottom: 1px solid {theme.border}; }}"
            f"QListWidget::item:selected {{ background: {theme.accent}; color: #ffffff; }}"
        )

        def populate(d: Path) -> None:
            cur[0] = d
            path_lbl.setText(str(d))
            lst.clear()
            try:
                items = sorted(d.iterdir(), key=lambda x: (not x.is_dir(), x.name.lower()))
            except PermissionError:
                items = []
            for it in items:
                if it.name.startswith("."):
                    continue
                if it.is_dir() or it.suffix.lower() in IMG_EXTS:
                    li = QListWidgetItem(("▸  " if it.is_dir() else "◫  ") + it.name)
                    li.setData(Qt.ItemDataRole.UserRole, str(it))
                    lst.addItem(li)

        for lbl, tgt in (("home", Path.home()), ("pictures", Path.home() / "Pictures"), ("downloads", Path.home() / "Downloads"), ("↑ up", None)):
            b = MetroButton(lbl)
            if tgt is None:
                b.clicked.connect(lambda _=False: populate(cur[0].parent))
            else:
                b.clicked.connect(lambda _=False, t=tgt: t.is_dir() and populate(t))
            quick.addWidget(b)
        quick.addStretch(1)
        lay.addLayout(quick)
        lay.addWidget(lst, 1)

        selected = [None]
        def choose_item() -> None:
            it = lst.currentItem()
            if not it:
                return
            p = Path(it.data(Qt.ItemDataRole.UserRole))
            if p.is_dir():
                populate(p)
            else:
                selected[0] = p
                dlg.accept()

        lst.itemDoubleClicked.connect(lambda _it: choose_item())
        btns = QHBoxLayout()
        btn_dir = MetroButton("open this folder")
        btn_dir.clicked.connect(lambda: (selected.__setitem__(0, cur[0]), dlg.accept()))
        btn_ok = MetroButton("open", primary=True)
        btn_ok.clicked.connect(choose_item)
        btn_cancel = MetroButton("cancel")
        btn_cancel.clicked.connect(dlg.reject)
        btns.addWidget(btn_dir)
        btns.addStretch(1)
        btns.addWidget(btn_cancel)
        btns.addWidget(btn_ok)
        lay.addLayout(btns)
        populate(cur[0])

        if dlg.exec() and selected[0] is not None:
            sound.play("press")
            self.rotation_deg = 0
            self.open_target(selected[0])

    def rotate(self, deg: int) -> None:
        if not self.images:
            return
        sound.play("tick")
        self.rotation_deg = (self.rotation_deg + deg) % 360
        self.render_image()

    def crop_center(self) -> None:
        if not self.images:
            return
        p = self.images[self.idx]
        pix = QPixmap(str(p))
        if pix.isNull():
            return
        if self.rotation_deg:
            pix = pix.transformed(QTransform().rotate(self.rotation_deg), Qt.TransformationMode.SmoothTransformation)
        w, h = pix.width(), pix.height()
        target_w = min(w, int(h * 4 / 3))
        target_h = min(h, int(w * 3 / 4))
        x = (w - target_w) // 2
        y = (h - target_h) // 2
        cropped = pix.copy(x, y, target_w, target_h)
        out = p.with_name(f"{p.stem}-crop{p.suffix}")
        cropped.save(str(out))
        sound.play("snap")
        self.rotation_deg = 0
        self.open_target(out)

    def toggle_fit(self) -> None:
        sound.play("tick")
        self.fill_mode = not self.fill_mode
        self.btn_fit.setText("fit" if self.fill_mode else "fill")
        self.render_image()

    def step(self, delta: int) -> None:
        if not self.images:
            return
        sound.play("tick")
        self.idx = (self.idx + delta) % len(self.images)
        self.render_image()

    def render_image(self) -> None:
        if not self.images:
            self.count_lbl.setText("0 / 0")
            self.info_lbl.setText("")
            return
        p = self.images[self.idx]
        pix = QPixmap(str(p))
        self.header.set_subtitle(p.name)
        self.count_lbl.setText(f"{self.idx + 1} / {len(self.images)}")
        if pix.isNull():
            self.canvas.setText(f"unable to load {p.name}")
            self.info_lbl.setText("")
            return
        if self.rotation_deg:
            pix = pix.transformed(QTransform().rotate(self.rotation_deg), Qt.TransformationMode.SmoothTransformation)
        mode = Qt.AspectRatioMode.KeepAspectRatioByExpanding if self.fill_mode else Qt.AspectRatioMode.KeepAspectRatio
        scaled = pix.scaled(max(100, self.canvas.width() - 32), max(100, self.canvas.height() - 32), mode, Qt.TransformationMode.SmoothTransformation)
        self.canvas.setPixmap(scaled)
        size_kb = p.stat().st_size / 1024.0
        self.info_lbl.setText(f"{pix.width()}×{pix.height()} · {size_kb:.1f} KB")

    def resizeEvent(self, event) -> None:  # noqa: N802
        super().resizeEvent(event)
        if self.images:
            self.render_image()

    def keyPressEvent(self, event) -> None:  # noqa: N802
        if event.key() == Qt.Key.Key_Right:
            self.step(1)
        elif event.key() == Qt.Key.Key_Left:
            self.step(-1)
        else:
            super().keyPressEvent(event)

    def apply_theme(self) -> None:
        self.setStyleSheet(theme.base_qss())
        self.canvas.setStyleSheet(f"background: {'#040706' if theme.is_dark else '#e4e8e6'}; color: {theme.fg_dim}; font-family: 'JetBrains Mono', monospace; font-size: 12px;")
        self.footer.setStyleSheet(f"background: {theme.bg_elev}; border-top: 1px solid {theme.border};")
        self.count_lbl.setStyleSheet(f"color: {theme.accent_text}; font-family: 'JetBrains Mono', monospace; font-size: 11px;")
        self.info_lbl.setStyleSheet(f"color: {theme.fg_muted}; font-family: 'JetBrains Mono', monospace; font-size: 11px;")


def main() -> int:
    app = QApplication(sys.argv)
    target = sys.argv[1] if len(sys.argv) > 1 else None
    win = LensWindow(target)
    win.show()
    return app.exec()


if __name__ == "__main__":
    raise SystemExit(main())
