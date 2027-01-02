#!/usr/bin/env python3
"""Concourse Index — Full Editorial Metro File Manager (PyQt6).

Features:
- Clean 3-pane editorial layout: Places rail (with live disk usage) | Tabs + Breadcrumb + cards/list | Details inspector
- Tabs system: Ctrl+T new tab, Ctrl+W close tab, Ctrl+Tab cycle, middle-click folder to open in new tab
- History navigation: Back / Forward / Up (Alt+Left / Alt+Right / Alt+Up)
- Full file operations: New, Open With (MIME-aware + set default), Copy (Ctrl+C), Cut (Ctrl+X), Paste (Ctrl+V), Rename (F2), Copy Path, Trash (Delete)
- Conflict-safe paste, safe `gio trash`, Metro modals & context menu on files, folders, and empty space
- Sort by name / modified / size / type, filter folder, toggle hidden files
- Rich inspector previews: live image thumbnails & text/code snippets, plus `open` / `open with` / `system open` / `open in tunnel`
"""

from __future__ import annotations

import configparser
import datetime
import errno
import json
import os
import shlex
import shutil
import stat
import subprocess
import sys
import urllib.parse
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from PyQt6.QtCore import Qt, QThread, pyqtSignal
from PyQt6.QtGui import QKeySequence, QPixmap, QShortcut
from PyQt6.QtWidgets import (
    QApplication,
    QCheckBox,
    QDialog,
    QGridLayout,
    QHBoxLayout,
    QLabel,
    QLineEdit,
    QListWidget,
    QListWidgetItem,
    QMainWindow,
    QMenu,
    QProgressBar,
    QPushButton,
    QScrollArea,
    QVBoxLayout,
    QWidget,
)

from concourse_ui import sound
from concourse_ui.state import get_app_state, get_window_size, update_app_state
from concourse_ui.theme import METRO_ROOT, theme
from concourse_ui.widgets import AppHeader, MetroButton

IMG_EXTS = {".png", ".jpg", ".jpeg", ".webp", ".bmp", ".gif"}
AUDIO_EXTS = {".mp3", ".wav", ".flac", ".ogg", ".m4a", ".opus"}
CODE_EXTS = {".py", ".js", ".ts", ".rs", ".qml", ".sh", ".c", ".cpp", ".h", ".json", ".kdl", ".toml", ".yaml", ".yml", ".css", ".html"}
DOC_EXTS = {".md", ".txt", ".pdf", ".doc", ".docx", ".conf", ".log", ".ini"}
TEXT_PREVIEW_EXTS = CODE_EXTS | {".md", ".txt", ".conf", ".log", ".ini", ".csv"}
LAUNCHER = str(METRO_ROOT / "apps" / "bin" / "launch-app.sh")


def fmt_size(b: int) -> str:
    if b < 1024:
        return f"{b} B"
    if b < 1024 * 1024:
        return f"{b / 1024:.1f} KB"
    if b < 1024**3:
        return f"{b / (1024 * 1024):.1f} MB"
    return f"{b / (1024**3):.1f} GB"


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


def validate_rename_target(src: Path, new_name: str) -> tuple[Path | None, str]:
    """Validate a rename destination without risking overwrites or path traversal."""
    if not new_name:
        return None, "rename failed: name cannot be empty"
    if new_name in (".", ".."):
        return None, "rename failed: '.' and '..' are not valid names"
    if "/" in new_name or "\x00" in new_name:
        return None, "rename failed: name cannot contain '/' or null bytes"
    dest = src.parent / new_name
    if dest == src:
        return None, ""
    if dest.exists() or dest.is_symlink():
        return None, f"rename refused: '{new_name}' already exists"
    return dest, ""


def unique_dest(dest: Path) -> Path:
    if not dest.exists():
        return dest
    stem = dest.stem if dest.is_file() else dest.name
    suffix = dest.suffix if dest.is_file() else ""
    idx = 1
    while True:
        tag = " (copy)" if idx == 1 else f" (copy {idx})"
        cand = dest.parent / f"{stem}{tag}{suffix}"
        if not cand.exists():
            return cand
        idx += 1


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


class RenameDialog(QDialog):
    def __init__(self, current_name: str, parent: QWidget | None = None) -> None:
        super().__init__(parent)
        self.setWindowTitle("rename")
        self.setFixedWidth(400)
        self.setWindowFlags(Qt.WindowType.FramelessWindowHint | Qt.WindowType.Dialog)

        lay = QVBoxLayout(self)
        lay.setContentsMargins(28, 24, 28, 24)
        lay.setSpacing(14)

        t = QLabel("rename")
        t.setStyleSheet(f"color: {theme.fg}; font-size: 28px; font-weight: 200; border: none;")
        lay.addWidget(t)

        self.name_inp = QLineEdit(current_name)
        self.name_inp.selectAll()
        self.name_inp.returnPressed.connect(self.accept)
        lay.addWidget(self.name_inp)

        br = QHBoxLayout()
        br.addStretch(1)
        bc = MetroButton("cancel")
        bc.clicked.connect(self.reject)
        bo = MetroButton("rename", primary=True)
        bo.clicked.connect(self.accept)
        br.addWidget(bc)
        br.addWidget(bo)
        lay.addLayout(br)
        self.setStyleSheet(f"QDialog {{ background: {theme.bg_elev}; border: 2px solid {theme.accent}; }}" + theme.base_qss())


class ConfirmTrashDialog(QDialog):
    def __init__(self, name: str, parent: QWidget | None = None) -> None:
        super().__init__(parent)
        self.setWindowTitle("move to trash")
        self.setFixedWidth(400)
        self.setWindowFlags(Qt.WindowType.FramelessWindowHint | Qt.WindowType.Dialog)

        lay = QVBoxLayout(self)
        lay.setContentsMargins(28, 24, 28, 24)
        lay.setSpacing(14)

        t = QLabel("move to trash?")
        t.setStyleSheet(f"color: {theme.fg}; font-size: 28px; font-weight: 200; border: none;")
        lay.addWidget(t)

        msg = QLabel(name)
        msg.setWordWrap(True)
        msg.setStyleSheet(f"color: {theme.fg_muted}; font-size: 14px; border: none;")
        lay.addWidget(msg)

        br = QHBoxLayout()
        br.addStretch(1)
        bc = MetroButton("cancel")
        bc.clicked.connect(self.reject)
        bo = MetroButton("trash", primary=True)
        bo.clicked.connect(self.accept)
        bo.setStyleSheet("QPushButton { background: #e51400; color: #ffffff; border: 1px solid #e51400; padding: 0 14px; font-size: 12px; }")
        br.addWidget(bc)
        br.addWidget(bo)
        lay.addLayout(br)
        self.setStyleSheet(f"QDialog {{ background: {theme.bg_elev}; border: 2px solid #e51400; }}" + theme.base_qss())


_DESKTOP_CACHE: list[dict] | None = None


def detect_mime_type(path: Path) -> str:
    if path.is_dir():
        return "inode/directory"
    if shutil.which("gio"):
        try:
            out = subprocess.check_output(
                ["gio", "info", "-a", "standard::content-type", str(path)],
                text=True, stderr=subprocess.DEVNULL, timeout=1.5,
            )
            for line in out.splitlines():
                if "standard::content-type:" in line:
                    return line.split("standard::content-type:", 1)[1].strip()
        except Exception:
            pass
    if shutil.which("xdg-mime"):
        try:
            return subprocess.check_output(
                ["xdg-mime", "query", "filetype", str(path)],
                text=True, stderr=subprocess.DEVNULL, timeout=1.5,
            ).strip()
        except Exception:
            pass
    return ""


def discover_desktop_apps(mime_type: str = "") -> tuple[list[dict], list[dict]]:
    global _DESKTOP_CACHE
    if _DESKTOP_CACHE is None:
        dirs = [
            Path.home() / ".local" / "share" / "applications",
            Path("/usr/share/applications"),
            Path("/var/lib/flatpak/exports/share/applications"),
            Path.home() / ".local" / "share" / "flatpak" / "exports" / "share" / "applications",
        ]
        seen_ids: set[str] = set()
        apps: list[dict] = []
        for d in dirs:
            if not d.is_dir():
                continue
            for fp in sorted(d.glob("*.desktop")):
                if fp.name in seen_ids:
                    continue
                try:
                    cp = configparser.ConfigParser(interpolation=None, strict=False)
                    cp.read(fp, encoding="utf-8")
                    if not cp.has_section("Desktop Entry"):
                        continue
                    sec = cp["Desktop Entry"]
                    if sec.get("Type", "").strip() != "Application":
                        continue
                    if sec.get("NoDisplay", "").strip().lower() == "true":
                        continue
                    if sec.get("Hidden", "").strip().lower() == "true":
                        continue
                    name = sec.get("Name", "").strip()
                    exec_cmd = sec.get("Exec", "").strip()
                    if not name or not exec_cmd:
                        continue
                    mimes = [m.strip() for m in sec.get("MimeType", "").split(";") if m.strip()]
                    seen_ids.add(fp.name)
                    apps.append({
                        "desktop_id": fp.name,
                        "name": name,
                        "exec": exec_cmd,
                        "mimes": mimes,
                        "terminal": sec.get("Terminal", "").strip().lower() == "true",
                    })
                except Exception:
                    continue
        apps.sort(key=lambda a: a["name"].lower())
        _DESKTOP_CACHE = apps

    rec: list[dict] = []
    other: list[dict] = []
    mt_base = mime_type.split("/", 1)[0] + "/*" if "/" in mime_type else ""
    fallback_mime = "text/plain" if mime_type.startswith("text/") else ""
    for a in _DESKTOP_CACHE:
        if mime_type and (
            mime_type in a["mimes"]
            or (mt_base and mt_base in a["mimes"])
            or (fallback_mime and fallback_mime in a["mimes"])
        ):
            rec.append(a)
        else:
            other.append(a)
    return rec, other


def launch_desktop_app(app_entry: dict, target: Path) -> bool:
    raw = app_entry.get("exec", "")
    if not raw:
        return False
    try:
        tokens = shlex.split(raw)
    except ValueError:
        tokens = raw.split()
    cmd: list[str] = []
    placed = False
    for tok in tokens:
        if tok in ("%f", "%F"):
            cmd.append(str(target))
            placed = True
        elif tok in ("%u", "%U"):
            cmd.append(target.as_uri())
            placed = True
        elif tok in ("%i", "%c", "%k", "%d", "%D", "%n", "%N", "%v", "%m"):
            continue
        else:
            cmd.append(tok)
    if not placed:
        cmd.append(str(target))
    if app_entry.get("terminal"):
        cmd = [LAUNCHER, "tunnel", " ".join(shlex.quote(c) for c in cmd)]
    try:
        subprocess.Popen(
            cmd,
            stdin=subprocess.DEVNULL,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            start_new_session=True,
            close_fds=True,
        )
        return True
    except Exception:
        return False


class OpenWithDialog(QDialog):
    def __init__(self, target: Path, mime_type: str, parent: QWidget | None = None) -> None:
        super().__init__(parent)
        self.target = target
        self.mime_type = mime_type
        self.selected_app: dict | None = None
        self.rec_apps, self.other_apps = discover_desktop_apps(mime_type)

        self.setWindowTitle("open with")
        self.setFixedSize(480, 520)
        self.setWindowFlags(Qt.WindowType.FramelessWindowHint | Qt.WindowType.Dialog)

        lay = QVBoxLayout(self)
        lay.setContentsMargins(24, 22, 24, 20)
        lay.setSpacing(12)

        t = QLabel("open with")
        t.setStyleSheet(f"color: {theme.fg}; font-size: 28px; font-weight: 200; border: none;")
        lay.addWidget(t)

        sub = QLabel(f"{target.name}" + (f"   ·   {mime_type}" if mime_type else ""))
        sub.setStyleSheet(f"color: {theme.fg_muted}; font-size: 12px; border: none;")
        sub.setWordWrap(True)
        lay.addWidget(sub)

        self.filter_inp = QLineEdit()
        self.filter_inp.setPlaceholderText("filter applications…")
        self.filter_inp.setFixedHeight(34)
        self.filter_inp.textChanged.connect(self._populate)
        lay.addWidget(self.filter_inp)

        self.list_w = QListWidget()
        self.list_w.setStyleSheet(
            f"QListWidget {{ background: {theme.bg}; border: 1px solid {theme.border}; font-size: 14px; }}"
            f"QListWidget::item {{ padding: 10px 14px; border-bottom: 1px solid {theme.border}; color: {theme.fg}; }}"
            f"QListWidget::item:selected {{ background: {theme.accent}; color: #ffffff; }}"
            f"QListWidget::item:hover {{ background: {theme.bg_hover}; }}"
        )
        self.list_w.itemDoubleClicked.connect(lambda _it: self._confirm())
        lay.addWidget(self.list_w, 1)

        self.chk_default = QCheckBox(f"always use for {mime_type or 'this type'}")
        self.chk_default.setVisible(bool(mime_type and shutil.which("xdg-mime")))
        self.chk_default.setStyleSheet(f"color: {theme.fg_muted}; font-size: 12px; border: none;")
        lay.addWidget(self.chk_default)

        br = QHBoxLayout()
        br.addStretch(1)
        bc = MetroButton("cancel")
        bc.clicked.connect(self.reject)
        bo = MetroButton("open", primary=True)
        bo.clicked.connect(self._confirm)
        br.addWidget(bc)
        br.addWidget(bo)
        lay.addLayout(br)

        self.setStyleSheet(f"QDialog {{ background: {theme.bg_elev}; border: 2px solid {theme.accent}; }}" + theme.base_qss())
        self._populate("")

    def _populate(self, q: str) -> None:
        ql = q.strip().lower()
        self.list_w.clear()
        items = [(True, a) for a in self.rec_apps] + [(False, a) for a in self.other_apps]
        for is_rec, a in items:
            if ql and ql not in a["name"].lower() and ql not in a["desktop_id"].lower():
                continue
            badge = "  ★ recommended" if is_rec else ""
            it = QListWidgetItem(f"{a['name']}{badge}")
            it.setData(Qt.ItemDataRole.UserRole, a)
            if is_rec:
                it.setForeground(Qt.GlobalColor.white)
            self.list_w.addItem(it)
        if self.list_w.count() > 0:
            self.list_w.setCurrentRow(0)

    def _confirm(self) -> None:
        it = self.list_w.currentItem()
        if not it:
            return
        self.selected_app = it.data(Qt.ItemDataRole.UserRole)
        if self.selected_app and self.chk_default.isChecked() and self.mime_type and shutil.which("xdg-mime"):
            try:
                subprocess.run(
                    ["xdg-mime", "default", self.selected_app["desktop_id"], self.mime_type],
                    stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=2.0,
                )
            except Exception:
                pass
        self.accept()


class _EntryCard(QWidget):
    """Crisp editorial Metro card for a folder or file (color-coded left stripe + clean hierarchy)."""

    def __init__(self, path: Path, selected: bool, on_select, on_open, on_menu, on_new_tab, parent: QWidget | None = None) -> None:
        super().__init__(parent)
        self.path = path
        self._on_select = on_select
        self._on_open = on_open
        self._on_menu = on_menu
        self._on_new_tab = on_new_tab
        self.setCursor(Qt.CursorShape.PointingHandCursor)
        self.setFixedHeight(112)
        self.setObjectName("entryCard")
        self.setAttribute(Qt.WidgetAttribute.WA_StyledBackground, True)

        is_dir = path.is_dir()
        accent = entry_accent(path)
        bg = theme.bg_hover if selected else theme.bg_elev
        border_col = theme.accent if selected else theme.border

        lay = QVBoxLayout(self)
        lay.setContentsMargins(16, 14, 14, 14)
        lay.setSpacing(6)

        top = QHBoxLayout()
        glyph = QLabel(entry_glyph(path))
        glyph.setStyleSheet(f"color: {accent}; font-size: 20px; border: none; background: transparent;")
        tag = QLabel(entry_tag(path))
        tag.setStyleSheet(f"color: {theme.fg_muted}; font-size: 12px; font-weight: 400; letter-spacing: 0.8px; border: none; background: transparent;")
        top.addWidget(glyph)
        top.addStretch(1)
        top.addWidget(tag)
        lay.addLayout(top)

        lay.addStretch(1)

        name = QLabel(path.name)
        name.setStyleSheet(f"color: {theme.fg}; font-size: 14px; font-weight: 400; border: none; background: transparent;")
        name.setWordWrap(False)
        lay.addWidget(name)

        if not is_dir:
            try:
                sz = fmt_size(path.stat().st_size)
            except OSError:
                sz = "—"
            sz_lbl = QLabel(sz)
            sz_lbl.setStyleSheet(f"color: {theme.fg_dim}; font-size: 12px; border: none; background: transparent;")
            lay.addWidget(sz_lbl)

        self.setStyleSheet(
            f"#entryCard {{ background: {bg}; border: 1px solid {border_col}; border-left: 3px solid {accent}; }}"
            f"#entryCard:hover {{ border: 1px solid {theme.fg}; border-left: 3px solid {accent}; }}"
        )

    def mousePressEvent(self, event) -> None:  # noqa: N802
        if event.button() == Qt.MouseButton.LeftButton:
            sound.play("tick")
            self._on_select(self.path)
        elif event.button() == Qt.MouseButton.MiddleButton and self.path.is_dir():
            self._on_new_tab(self.path)
        elif event.button() == Qt.MouseButton.RightButton:
            self._on_select(self.path)
            self._on_menu(self.path, event.globalPosition().toPoint())
            event.accept()
            return
        super().mousePressEvent(event)

    def mouseDoubleClickEvent(self, event) -> None:  # noqa: N802
        if event.button() == Qt.MouseButton.LeftButton:
            self._on_open(self.path)
        super().mouseDoubleClickEvent(event)


def _measure_size(path: Path) -> int:
    try:
        if path.is_symlink() or path.is_file():
            return path.lstat().st_size if path.is_symlink() else path.stat().st_size
        total = 0
        for root, dirs, files in os.walk(path, followlinks=False):
            for fn in files:
                fp = Path(root) / fn
                try:
                    if not fp.is_symlink():
                        total += fp.stat().st_size
                except OSError:
                    pass
        return total
    except OSError:
        return 0


class _FileOpWorker(QThread):
    """Background copy/move worker with byte progress and cooperative cancel."""

    progress = pyqtSignal(int, int, str)  # done_bytes, total_bytes, current_name
    finished_ok = pyqtSignal(str, str)  # mode, dest_path
    cancelled = pyqtSignal(str)  # mode
    failed = pyqtSignal(str, str)  # mode, error_msg

    CHUNK = 1024 * 1024  # 1 MiB

    def __init__(self, mode: str, src: Path, dest: Path, parent: QWidget | None = None):
        super().__init__(parent)
        self.mode = mode  # "copy" | "cut"
        self.src = src
        self.dest = dest
        self._cancel = False

    def cancel(self) -> None:
        self._cancel = True

    def _copy_file_chunked(self, src_f: Path, dst_f: Path, done_ref: list[int], total: int) -> None:
        dst_f.parent.mkdir(parents=True, exist_ok=True)
        name = src_f.name
        with open(src_f, "rb") as rf, open(dst_f, "wb") as wf:
            while True:
                if self._cancel:
                    return
                buf = rf.read(self.CHUNK)
                if not buf:
                    break
                wf.write(buf)
                done_ref[0] += len(buf)
                self.progress.emit(done_ref[0], total, name)
        try:
            shutil.copystat(src_f, dst_f)
        except OSError:
            pass

    def _copy_tree_chunked(self, src_d: Path, dst_d: Path, done_ref: list[int], total: int) -> None:
        dst_d.mkdir(parents=True, exist_ok=True)
        for root, dirs, files in os.walk(src_d, followlinks=False):
            if self._cancel:
                return
            rel = Path(root).relative_to(src_d)
            out_dir = dst_d / rel
            out_dir.mkdir(parents=True, exist_ok=True)
            for dname in dirs:
                if self._cancel:
                    return
                sd = Path(root) / dname
                dd = out_dir / dname
                if sd.is_symlink():
                    if dd.exists() or dd.is_symlink():
                        dd.unlink()
                    os.symlink(os.readlink(sd), dd)
                else:
                    dd.mkdir(parents=True, exist_ok=True)
            for fname in files:
                if self._cancel:
                    return
                sf = Path(root) / fname
                df = out_dir / fname
                if sf.is_symlink():
                    if df.exists() or df.is_symlink():
                        df.unlink()
                    os.symlink(os.readlink(sf), df)
                else:
                    self._copy_file_chunked(sf, df, done_ref, total)

    def _cleanup_partial(self) -> None:
        try:
            if self.dest.is_symlink() or self.dest.is_file():
                self.dest.unlink(missing_ok=True)
            elif self.dest.is_dir():
                shutil.rmtree(self.dest, ignore_errors=True)
        except OSError:
            pass

    def run(self) -> None:
        try:
            if self.src.is_dir():
                try:
                    self.dest.resolve().relative_to(self.src.resolve())
                    self.failed.emit(self.mode, f"cannot {self.mode} '{self.src.name}' into itself")
                    return
                except ValueError:
                    pass

            if self.mode == "cut":
                try:
                    os.rename(self.src, self.dest)
                    self.progress.emit(1, 1, self.src.name)
                    self.finished_ok.emit(self.mode, str(self.dest))
                    return
                except OSError as exc:
                    if exc.errno != errno.EXDEV:
                        raise

            total = max(1, _measure_size(self.src))
            done_ref = [0]
            self.progress.emit(0, total, self.src.name)

            if self.src.is_symlink():
                os.symlink(os.readlink(self.src), self.dest)
                self.progress.emit(total, total, self.src.name)
            elif self.src.is_dir():
                self._copy_tree_chunked(self.src, self.dest, done_ref, total)
            else:
                self._copy_file_chunked(self.src, self.dest, done_ref, total)

            if self._cancel:
                self._cleanup_partial()
                self.cancelled.emit(self.mode)
                return

            if self.mode == "cut":
                if self.src.is_dir() and not self.src.is_symlink():
                    shutil.rmtree(self.src)
                else:
                    self.src.unlink()

            self.progress.emit(total, total, self.src.name)
            self.finished_ok.emit(self.mode, str(self.dest))
        except Exception as exc:
            if self._cancel:
                self._cleanup_partial()
                self.cancelled.emit(self.mode)
            else:
                self.failed.emit(self.mode, str(exc))


class IndexWindow(QMainWindow):
    SORT_MODES = ("name", "modified", "size", "type")

    def __init__(self, start_path: str | None = None) -> None:
        super().__init__()
        self.setWindowTitle("index — concourse")
        w, h = get_window_size("index", 1180, 720)
        self.resize(w, h)
        self.setWindowFlags(Qt.WindowType.FramelessWindowHint | Qt.WindowType.Window)

        saved_state = get_app_state("index")
        if start_path and os.path.isdir(start_path):
            initial_dirs = [Path(start_path)]
            initial_active = 0
        else:
            raw_tabs = saved_state.get("tabs", [])
            initial_dirs = [Path(p) for p in raw_tabs if isinstance(p, str) and os.path.isdir(p)]
            if not initial_dirs:
                last_dir = saved_state.get("last_dir", "")
                initial_dirs = [Path(last_dir)] if (isinstance(last_dir, str) and os.path.isdir(last_dir)) else [Path.home()]
            try:
                initial_active = max(0, min(len(initial_dirs) - 1, int(saved_state.get("active_tab", 0))))
            except (TypeError, ValueError):
                initial_active = 0

        self.current_path = initial_dirs[initial_active]
        self.history: list[Path] = [self.current_path]
        self.hist_idx: int = 0
        self.tabs: list[dict] = [
            {
                "path": d,
                "history": [d],
                "hist_idx": 0,
                "sort_mode": "name",
                "filter": "",
            }
            for d in initial_dirs
        ]
        self.active_tab: int = initial_active
        self.entries: list[Path] = []
        self.selected: Path | None = None
        self.clipboard: tuple[str, Path] | None = None  # ("copy" | "cut", path)
        self._trash_undo_stack: list[tuple[Path, Path, Path]] = []  # (orig, trash_file, trash_info)
        self._file_worker: _FileOpWorker | None = None
        self.view_pref = "tiles"
        self.show_hidden = False
        self.sort_mode = "name"

        central = QWidget()
        self.setCentralWidget(central)
        outer = QVBoxLayout(central)
        outer.setContentsMargins(0, 0, 0, 0)
        outer.setSpacing(0)

        # Clean Metro header
        self.header = AppHeader(
            "index",
            "",
            window=self,
            description="Full editorial Metro file manager with history, copy/cut/paste, rename, safe trash, previews, and pinned places.",
        )
        self.header.add_menu_item("new tab", lambda: self.add_tab(self.current_path))
        self.header.add_menu_item("new item", self.open_new_dialog)
        self.header.add_menu_item("paste here", self._paste, checked_getter=None)
        self.header.add_menu_item("undo trash", self._undo_trash)
        self.header.add_menu_item("pin current folder", self._pin_current)
        self.header.add_menu_item("open in tunnel", self._open_in_tunnel)
        self.header.add_menu_separator()
        self.header.add_menu_item("sort: name", lambda: self._set_sort("name"), checked_getter=lambda: self.sort_mode == "name")
        self.header.add_menu_item("sort: modified", lambda: self._set_sort("modified"), checked_getter=lambda: self.sort_mode == "modified")
        self.header.add_menu_item("sort: size", lambda: self._set_sort("size"), checked_getter=lambda: self.sort_mode == "size")
        self.header.add_menu_item("sort: type", lambda: self._set_sort("type"), checked_getter=lambda: self.sort_mode == "type")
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

        # Main 3-pane editorial body
        body = QHBoxLayout()
        body.setContentsMargins(0, 0, 0, 0)
        body.setSpacing(0)

        # Left Places sidebar + live disk usage bar
        self.rail = QWidget()
        self.rail.setObjectName("indexRail")
        self.rail.setFixedWidth(200)
        rl = QVBoxLayout(self.rail)
        rl.setContentsMargins(0, 18, 0, 16)
        rl.setSpacing(2)
        cap = QLabel("places")
        cap.setStyleSheet(f"color: {theme.accent_text}; font-size: 12px; font-weight: 400; letter-spacing: 1px; padding: 0 22px 10px 22px; border: none;")
        rl.addWidget(cap)
        self.places_lay = QVBoxLayout()
        self.places_lay.setSpacing(2)
        rl.addLayout(self.places_lay)
        rl.addStretch(1)

        btn_pin = QPushButton("+  pin this folder")
        btn_pin.setFixedHeight(36)
        btn_pin.setCursor(Qt.CursorShape.PointingHandCursor)
        btn_pin.setStyleSheet(
            f"QPushButton {{ background: transparent; color: {theme.fg_muted}; border: none; text-align: left; padding: 0 22px; font-size: 14px; }}"
            f"QPushButton:hover {{ color: {theme.accent_text}; }}"
        )
        btn_pin.clicked.connect(self._pin_current)
        rl.addWidget(btn_pin)

        # Disk usage readout
        disk_wrap = QWidget()
        dwl = QVBoxLayout(disk_wrap)
        dwl.setContentsMargins(22, 10, 22, 4)
        dwl.setSpacing(5)
        self.disk_lbl = QLabel("")
        self.disk_lbl.setStyleSheet(f"color: {theme.fg_dim}; font-size: 12px; border: none;")
        self.disk_bar = QProgressBar()
        self.disk_bar.setFixedHeight(3)
        self.disk_bar.setTextVisible(False)
        dwl.addWidget(self.disk_lbl)
        dwl.addWidget(self.disk_bar)
        rl.addWidget(disk_wrap)
        body.addWidget(self.rail)

        # Center area: Tabs + Breadcrumb + back/fwd/up + sort + clipboard status
        self.center = QWidget()
        cl = QVBoxLayout(self.center)
        cl.setContentsMargins(0, 0, 0, 0)
        cl.setSpacing(0)

        self.tab_strip = QWidget()
        self.tab_strip.setObjectName("indexTabStrip")
        self.tab_strip.setFixedHeight(36)
        self.tab_lay = QHBoxLayout(self.tab_strip)
        self.tab_lay.setContentsMargins(0, 0, 0, 0)
        self.tab_lay.setSpacing(0)
        cl.addWidget(self.tab_strip)

        path_bar = QWidget()
        path_bar.setObjectName("indexPathBar")
        path_bar.setFixedHeight(44)
        pbl = QHBoxLayout(path_bar)
        pbl.setContentsMargins(18, 0, 18, 0)
        pbl.setSpacing(6)

        nav_style = f"QPushButton {{ color: {theme.fg_muted}; border: 1px solid {theme.border}; font-size: 14px; background: transparent; }} QPushButton:hover {{ border-color: {theme.accent}; color: {theme.accent_text}; }} QPushButton:disabled {{ color: {theme.border}; }}"
        self.btn_back = QPushButton("←")
        self.btn_back.setFixedSize(28, 28)
        self.btn_back.setCursor(Qt.CursorShape.PointingHandCursor)
        self.btn_back.setStyleSheet(nav_style)
        self.btn_back.clicked.connect(self._go_back)

        self.btn_fwd = QPushButton("→")
        self.btn_fwd.setFixedSize(28, 28)
        self.btn_fwd.setCursor(Qt.CursorShape.PointingHandCursor)
        self.btn_fwd.setStyleSheet(nav_style)
        self.btn_fwd.clicked.connect(self._go_forward)

        btn_up = QPushButton("↑")
        btn_up.setFixedSize(28, 28)
        btn_up.setCursor(Qt.CursorShape.PointingHandCursor)
        btn_up.setStyleSheet(nav_style)
        btn_up.clicked.connect(lambda: self.load_dir(self.current_path.parent))

        self.path_lbl = QLabel("")
        self.path_lbl.setStyleSheet(f"color: {theme.fg}; font-size: 14px; font-weight: 500; border: none; padding-left: 8px;")

        self.clip_lbl = QLabel("")
        self.clip_lbl.setStyleSheet(f"color: {theme.accent_text}; font-size: 12px; border: none;")

        self.btn_sort = QPushButton("sort: name")
        self.btn_sort.setFixedHeight(26)
        self.btn_sort.setCursor(Qt.CursorShape.PointingHandCursor)
        self.btn_sort.setStyleSheet(f"QPushButton {{ color: {theme.fg_muted}; border: 1px solid {theme.border}; padding: 0 10px; font-size: 12px; background: transparent; }} QPushButton:hover {{ border-color: {theme.accent}; color: {theme.accent_text}; }}")
        self.btn_sort.clicked.connect(self._cycle_sort)

        self.count_lbl = QLabel("")
        self.count_lbl.setStyleSheet(f"color: {theme.fg_dim}; font-size: 12px; border: none; padding-left: 6px;")

        pbl.addWidget(self.btn_back)
        pbl.addWidget(self.btn_fwd)
        pbl.addWidget(btn_up)
        pbl.addWidget(self.path_lbl, 1)
        pbl.addWidget(self.clip_lbl)
        pbl.addWidget(self.btn_sort)
        pbl.addWidget(self.count_lbl)
        cl.addWidget(path_bar)

        # Background file operation progress bar (hidden when idle)
        self.op_bar_wrap = QWidget()
        self.op_bar_wrap.setVisible(False)
        self.op_bar_wrap.setStyleSheet(f"background: {theme.bg_elev}; border-bottom: 1px solid {theme.border};")
        obl = QHBoxLayout(self.op_bar_wrap)
        obl.setContentsMargins(24, 6, 24, 6)
        obl.setSpacing(12)
        self.op_lbl = QLabel("")
        self.op_lbl.setStyleSheet(f"color: {theme.fg_muted}; font-size: 12px; border: none;")
        self.op_progress = QProgressBar()
        self.op_progress.setTextVisible(False)
        self.op_progress.setFixedHeight(6)
        self.op_progress.setRange(0, 100)
        self.op_progress.setStyleSheet(f"QProgressBar {{ background: {theme.border}; border: none; }} QProgressBar::chunk {{ background: {theme.accent}; }}")
        self.op_cancel_btn = QPushButton("cancel")
        self.op_cancel_btn.setFixedHeight(22)
        self.op_cancel_btn.setCursor(Qt.CursorShape.PointingHandCursor)
        self.op_cancel_btn.setStyleSheet(f"QPushButton {{ color: {theme.fg_muted}; border: 1px solid {theme.border}; padding: 0 10px; font-size: 12px; background: transparent; }} QPushButton:hover {{ border-color: {theme.accent}; color: {theme.fg}; }}")
        self.op_cancel_btn.clicked.connect(self._cancel_file_op)
        obl.addWidget(self.op_lbl, 2)
        obl.addWidget(self.op_progress, 3)
        obl.addWidget(self.op_cancel_btn)
        cl.addWidget(self.op_bar_wrap)

        self.scroll_tiles = QScrollArea()
        self.scroll_tiles.setWidgetResizable(True)
        self.scroll_tiles.setHorizontalScrollBarPolicy(Qt.ScrollBarPolicy.ScrollBarAlwaysOff)
        self.scroll_tiles.setStyleSheet("QScrollArea { border: none; background: transparent; }")
        self.tiles_host = QWidget()
        self.tiles_host.setContextMenuPolicy(Qt.ContextMenuPolicy.CustomContextMenu)
        self.tiles_host.customContextMenuRequested.connect(self._on_empty_menu)
        self.tiles_grid = QGridLayout(self.tiles_host)
        self.tiles_grid.setContentsMargins(24, 22, 24, 24)
        self.tiles_grid.setSpacing(14)
        self.scroll_tiles.setWidget(self.tiles_host)

        self.list_view = QListWidget()
        self.list_view.setContextMenuPolicy(Qt.ContextMenuPolicy.CustomContextMenu)
        self.list_view.customContextMenuRequested.connect(self._on_list_menu)
        self.list_view.itemClicked.connect(lambda it: self._select(Path(it.data(Qt.ItemDataRole.UserRole))))
        self.list_view.itemDoubleClicked.connect(lambda it: self._open_path(Path(it.data(Qt.ItemDataRole.UserRole))))

        cl.addWidget(self.scroll_tiles, 1)
        cl.addWidget(self.list_view, 1)
        body.addWidget(self.center, 1)

        # Rich right details inspector (with live image thumb & text snippet preview!)
        self.inspector = QWidget()
        self.inspector.setObjectName("indexInspector")
        self.inspector.setFixedWidth(268)
        il = QVBoxLayout(self.inspector)
        il.setContentsMargins(22, 22, 22, 20)
        il.setSpacing(10)

        self.ins_cap = QLabel("details")
        self.ins_icon = QLabel("◎")
        self.ins_icon.setFixedHeight(112)
        self.ins_icon.setAlignment(Qt.AlignmentFlag.AlignCenter)
        self.ins_name = QLabel("select an item")
        self.ins_name.setWordWrap(True)
        self.ins_meta = QLabel("double-click a card to open\nright-click for file actions")
        self.ins_meta.setWordWrap(True)
        self.ins_preview = QLabel("")
        self.ins_preview.setWordWrap(True)
        self.ins_preview.setVisible(False)
        self.ins_preview.setStyleSheet(f"background: {theme.bg}; color: {theme.fg_muted}; border: 1px solid {theme.border}; padding: 8px; font-family: 'Noto Sans Mono', monospace; font-size: 12px;")

        self.btn_open_item = MetroButton("open", primary=True)
        self.btn_open_item.clicked.connect(lambda: self.selected and self._open_path(self.selected))

        act_row = QHBoxLayout()
        act_row.setSpacing(6)
        b_copy = MetroButton("copy")
        b_copy.clicked.connect(lambda: self._copy_selected(cut=False))
        b_ren = MetroButton("rename")
        b_ren.clicked.connect(self._rename_selected)
        b_del = MetroButton("trash")
        b_del.clicked.connect(self._trash_selected)
        act_row.addWidget(b_copy)
        act_row.addWidget(b_ren)
        act_row.addWidget(b_del)

        self.btn_open_with = MetroButton("open with…")
        self.btn_open_with.clicked.connect(lambda: self.selected and self._open_with_dialog(self.selected))
        self.btn_sys_open = MetroButton("system open")
        self.btn_sys_open.clicked.connect(self._system_open)
        self.btn_open_tunnel = MetroButton("open in tunnel")
        self.btn_open_tunnel.clicked.connect(self._open_in_tunnel)

        il.addWidget(self.ins_cap)
        il.addWidget(self.ins_icon)
        il.addWidget(self.ins_name)
        il.addWidget(self.ins_meta)
        il.addWidget(self.ins_preview)
        il.addStretch(1)
        il.addWidget(self.btn_open_item)
        il.addLayout(act_row)
        il.addWidget(self.btn_open_with)
        il.addWidget(self.btn_sys_open)
        il.addWidget(self.btn_open_tunnel)
        body.addWidget(self.inspector)

        outer.addLayout(body, 1)

        # Keyboard shortcuts
        QShortcut(QKeySequence("Ctrl+C"), self, lambda: self._copy_selected(cut=False))
        QShortcut(QKeySequence("Ctrl+X"), self, lambda: self._copy_selected(cut=True))
        QShortcut(QKeySequence("Ctrl+V"), self, self._paste)
        QShortcut(QKeySequence("F2"), self, self._rename_selected)
        QShortcut(QKeySequence("Delete"), self, self._trash_selected)
        QShortcut(QKeySequence("Alt+Left"), self, self._go_back)
        QShortcut(QKeySequence("Alt+Right"), self, self._go_forward)
        QShortcut(QKeySequence("Alt+Up"), self, lambda: self.load_dir(self.current_path.parent))
        QShortcut(QKeySequence("Ctrl+H"), self, self._toggle_hidden)
        QShortcut(QKeySequence("Ctrl+F"), self, lambda: self.search_inp.setFocus())
        QShortcut(QKeySequence("Ctrl+N"), self, self.open_new_dialog)
        QShortcut(QKeySequence("Ctrl+T"), self, lambda: self.add_tab(self.current_path))
        QShortcut(QKeySequence("Ctrl+W"), self, lambda: self.close_tab(self.active_tab))
        QShortcut(QKeySequence("Ctrl+Tab"), self, lambda: self._cycle_tab(1))
        QShortcut(QKeySequence("Ctrl+Shift+Tab"), self, lambda: self._cycle_tab(-1))
        QShortcut(QKeySequence("Ctrl+Z"), self, self._on_ctrl_z)

        self.apply_theme()
        theme.changed.connect(self.apply_theme)
        self._rebuild_places()
        self._rebuild_tabs()
        self.load_dir(self.current_path, push_history=False)

    # ── Tabs system ───────────────────────────────────────────────────────────

    def _save_active_tab(self) -> None:
        if 0 <= self.active_tab < len(self.tabs):
            self.tabs[self.active_tab] = {
                "path": self.current_path,
                "history": list(self.history),
                "hist_idx": self.hist_idx,
                "sort_mode": self.sort_mode,
                "filter": self.search_inp.text(),
            }

    def add_tab(self, path: Path | None = None) -> None:
        target = path if (path and path.is_dir()) else self.current_path
        self._save_active_tab()
        self.tabs.append({
            "path": target,
            "history": [target],
            "hist_idx": 0,
            "sort_mode": self.sort_mode,
            "filter": "",
        })
        sound.play("tick")
        self.switch_tab(len(self.tabs) - 1)

    def switch_tab(self, idx: int) -> None:
        if idx < 0 or idx >= len(self.tabs):
            return
        self._save_active_tab()
        self.active_tab = idx
        t = self.tabs[idx]
        self.current_path = t["path"]
        self.history = list(t["history"])
        self.hist_idx = t["hist_idx"]
        self.sort_mode = t["sort_mode"]
        self.btn_sort.setText(f"sort: {self.sort_mode}")
        self.search_inp.blockSignals(True)
        self.search_inp.setText(t["filter"])
        self.search_inp.blockSignals(False)
        self._rebuild_tabs()
        self.load_dir(self.current_path, push_history=False)

    def close_tab(self, idx: int) -> None:
        if len(self.tabs) <= 1:
            return
        sound.play("toggle")
        self.tabs.pop(idx)
        next_idx = min(self.active_tab, len(self.tabs) - 1)
        if idx < self.active_tab:
            next_idx = max(0, self.active_tab - 1)
        self.active_tab = next_idx
        t = self.tabs[next_idx]
        self.current_path = t["path"]
        self.history = list(t["history"])
        self.hist_idx = t["hist_idx"]
        self.sort_mode = t["sort_mode"]
        self.btn_sort.setText(f"sort: {self.sort_mode}")
        self.search_inp.blockSignals(True)
        self.search_inp.setText(t["filter"])
        self.search_inp.blockSignals(False)
        self._rebuild_tabs()
        self.load_dir(self.current_path, push_history=False)

    def _cycle_tab(self, delta: int) -> None:
        if len(self.tabs) <= 1:
            return
        sound.play("tick")
        self.switch_tab((self.active_tab + delta) % len(self.tabs))

    def _rebuild_tabs(self) -> None:
        while self.tab_lay.count():
            it = self.tab_lay.takeAt(0)
            w = it.widget()
            if w is not None:
                w.hide()
                w.setParent(None)
                w.deleteLater()
        for i, t in enumerate(self.tabs):
            p: Path = t["path"]
            title = "home" if p == Path.home() else (p.name.lower() or "/")
            active = (i == self.active_tab)
            holder = QWidget()
            holder.setFixedHeight(36)
            holder.setAttribute(Qt.WidgetAttribute.WA_StyledBackground, True)
            holder.setStyleSheet(
                f"background: {theme.bg if active else theme.bg_elev}; "
                f"border-right: 1px solid {theme.border}; "
                f"border-bottom: {'2px solid ' + theme.accent if active else '1px solid ' + theme.border};"
            )
            hl = QHBoxLayout(holder)
            hl.setContentsMargins(14, 0, 6 if len(self.tabs) > 1 else 14, 0)
            hl.setSpacing(6)
            tb = QPushButton(title[:18])
            tb.setCursor(Qt.CursorShape.PointingHandCursor)
            tb.setStyleSheet(
                f"QPushButton {{ background: transparent; border: none; color: {theme.fg if active else theme.fg_muted}; "
                f"font-size: 12px; font-weight: {'400' if active else '200'}; text-align: left; padding: 0; }}"
                f"QPushButton:hover {{ color: {theme.fg}; }}"
            )
            tb.clicked.connect(lambda _=False, idx=i: self.switch_tab(idx))
            hl.addWidget(tb)
            if len(self.tabs) > 1:
                cb = QPushButton("×")
                cb.setFixedSize(22, 22)
                cb.setCursor(Qt.CursorShape.PointingHandCursor)
                cb.setStyleSheet(
                    f"QPushButton {{ background: transparent; border: none; color: {theme.fg_dim}; font-size: 14px; }}"
                    f"QPushButton:hover {{ background: #e51400; color: #ffffff; }}"
                )
                cb.clicked.connect(lambda _=False, idx=i: self.close_tab(idx))
                hl.addWidget(cb)
            self.tab_lay.addWidget(holder)

        add_btn = QPushButton("+")
        add_btn.setFixedSize(36, 36)
        add_btn.setCursor(Qt.CursorShape.PointingHandCursor)
        add_btn.setToolTip("new tab (ctrl+t)")
        add_btn.setStyleSheet(
            f"QPushButton {{ background: {theme.bg_elev}; border: none; border-right: 1px solid {theme.border}; "
            f"border-bottom: 1px solid {theme.border}; color: {theme.fg_muted}; font-size: 14px; }}"
            f"QPushButton:hover {{ background: {theme.bg_hover}; color: {theme.accent_text}; }}"
        )
        add_btn.clicked.connect(lambda: self.add_tab(self.current_path))
        self.tab_lay.addWidget(add_btn)

        spacer = QWidget()
        spacer.setStyleSheet(f"background: {theme.bg_elev}; border-bottom: 1px solid {theme.border};")
        self.tab_lay.addWidget(spacer, 1)

    # ── Navigation & sorting ──────────────────────────────────────────────────

    def _go_back(self) -> None:
        if self.hist_idx > 0:
            self.hist_idx -= 1
            self.load_dir(self.history[self.hist_idx], push_history=False)

    def _go_forward(self) -> None:
        if self.hist_idx < len(self.history) - 1:
            self.hist_idx += 1
            self.load_dir(self.history[self.hist_idx], push_history=False)

    def _update_nav_btns(self) -> None:
        self.btn_back.setEnabled(self.hist_idx > 0)
        self.btn_fwd.setEnabled(self.hist_idx < len(self.history) - 1)

    def _set_sort(self, mode: str) -> None:
        sound.play("tick")
        self.sort_mode = mode
        self.btn_sort.setText(f"sort: {mode}")
        self._sort_entries()
        self._render_entries(self._current_filtered())

    def _cycle_sort(self) -> None:
        idx = self.SORT_MODES.index(self.sort_mode)
        self._set_sort(self.SORT_MODES[(idx + 1) % len(self.SORT_MODES)])

    def _sort_entries(self) -> None:
        def key_fn(p: Path):
            is_file = not p.is_dir()
            if self.sort_mode == "modified":
                try:
                    return (is_file, -p.stat().st_mtime)
                except OSError:
                    return (is_file, 0)
            if self.sort_mode == "size":
                try:
                    return (is_file, -p.stat().st_size if is_file else 0, p.name.lower())
                except OSError:
                    return (is_file, 0, p.name.lower())
            if self.sort_mode == "type":
                return (is_file, p.suffix.lower(), p.name.lower())
            return (is_file, p.name.lower())
        self.entries.sort(key=key_fn)

    def _update_disk_usage(self) -> None:
        try:
            u = shutil.disk_usage(self.current_path)
            pct = round((u.used / u.total) * 100) if u.total else 0
            self.disk_bar.setValue(pct)
            self.disk_lbl.setText(f"{fmt_size(u.free)} free / {fmt_size(u.total)}")
        except OSError:
            self.disk_lbl.setText("")

    # ── File operations (Copy / Cut / Paste / Rename / Trash) ─────────────────

    def _update_clip_badge(self) -> None:
        if not self.clipboard:
            self.clip_lbl.setText("")
            return
        mode, p = self.clipboard
        self.clip_lbl.setText(f"{mode}: {p.name[:18]}  (ctrl+v)")

    def _copy_selected(self, cut: bool = False) -> None:
        if not self.selected or not self.selected.exists():
            return
        sound.play("tick")
        self.clipboard = ("cut" if cut else "copy", self.selected)
        self._update_clip_badge()

    def _cancel_file_op(self) -> None:
        if self._file_worker and self._file_worker.isRunning():
            self.op_lbl.setText("cancelling…")
            self.op_cancel_btn.setEnabled(False)
            self._file_worker.cancel()

    def _on_file_op_progress(self, done: int, total: int, name: str) -> None:
        pct = int((done / total) * 100) if total > 0 else 0
        self.op_progress.setValue(max(0, min(100, pct)))
        mode_word = "moving" if (self._file_worker and self._file_worker.mode == "cut") else "copying"
        self.op_lbl.setText(f"{mode_word} {name}  —  {fmt_size(done)} / {fmt_size(total)} ({pct}%)")

    def _on_file_op_done(self, mode: str, dest_str: str) -> None:
        self.op_bar_wrap.setVisible(False)
        self.op_cancel_btn.setEnabled(True)
        self._file_worker = None
        if mode == "cut":
            self.clipboard = None
            self._update_clip_badge()
        sound.play("snap")
        dest = Path(dest_str)
        if dest.parent == self.current_path:
            self.load_dir(self.current_path, push_history=False)
            self._select(dest)
        else:
            self.load_dir(self.current_path, push_history=False)

    def _on_file_op_cancelled(self, mode: str) -> None:
        self.op_bar_wrap.setVisible(False)
        self.op_cancel_btn.setEnabled(True)
        self._file_worker = None
        self.ins_meta.setText(f"{'move' if mode == 'cut' else 'copy'} cancelled")
        self.load_dir(self.current_path, push_history=False)

    def _on_file_op_failed(self, mode: str, err: str) -> None:
        self.op_bar_wrap.setVisible(False)
        self.op_cancel_btn.setEnabled(True)
        self._file_worker = None
        sound.play("error")
        self.ins_meta.setText(f"paste failed: {err}")

    def _paste(self) -> None:
        if not self.clipboard:
            return
        if self._file_worker and self._file_worker.isRunning():
            self.ins_meta.setText("another file operation is already running")
            return
        mode, src = self.clipboard
        if not (src.exists() or src.is_symlink()):
            self.clipboard = None
            self._update_clip_badge()
            return
        dest = unique_dest(self.current_path / src.name)
        worker = _FileOpWorker(mode, src, dest, self)
        worker.progress.connect(self._on_file_op_progress)
        worker.finished_ok.connect(self._on_file_op_done)
        worker.cancelled.connect(self._on_file_op_cancelled)
        worker.failed.connect(self._on_file_op_failed)
        self._file_worker = worker
        self.op_progress.setValue(0)
        self.op_lbl.setText(f"{'moving' if mode == 'cut' else 'copying'} {src.name}…")
        self.op_cancel_btn.setEnabled(True)
        self.op_bar_wrap.setVisible(True)
        worker.start()

    def _rename_selected(self) -> None:
        if not self.selected or not self.selected.exists():
            return
        src = self.selected
        from concourse_ui.dialog import ask_input
        new_name = ask_input(self, "rename", src.name, initial=src.name, placeholder="new name…", ok_label="rename", accent=theme.accent)
        if new_name is not None:
            new_name = new_name.strip()
            dest, err = validate_rename_target(src, new_name)
            if err:
                sound.play("error")
                self.ins_meta.setText(err)
                return
            if dest is None:
                return
            try:
                src.rename(dest)
                sound.play("snap")
                self.load_dir(self.current_path, push_history=False)
                self._select(dest)
            except Exception as exc:
                sound.play("error")
                self.ins_meta.setText(f"rename failed: {exc}")

    def _trash_selected(self) -> None:
        if not self.selected or not self.selected.exists():
            return
        target = self.selected
        from concourse_ui.dialog import ask_confirm
        if not ask_confirm(self, "move to trash?", f"move '{target.name}' to trash?", theme.accent):
            return
        if not shutil.which("gio"):
            sound.play("error")
            self.ins_meta.setText("trash unavailable: 'gio' is not installed (refusing permanent delete)")
            return
        try:
            subprocess.run(["gio", "trash", str(target)], check=True, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE, text=True)
            entry = self._find_latest_trash_entry(target)
            if entry is not None:
                self._trash_undo_stack.append((target, entry[0], entry[1]))
            sound.play("trash-empty")
            self.load_dir(self.current_path, push_history=False)
            if entry is not None:
                self.ins_meta.setText(f"moved to trash: {target.name}\npress ctrl+z to undo")
        except subprocess.CalledProcessError as exc:
            sound.play("error")
            detail = (exc.stderr or "").strip() or str(exc)
            self.ins_meta.setText(f"trash failed: {detail}")
        except Exception as exc:
            sound.play("error")
            self.ins_meta.setText(f"trash failed: {exc}")

    def _on_ctrl_z(self) -> None:
        fw = self.focusWidget()
        if isinstance(fw, QLineEdit):
            fw.undo()
            return
        self._undo_trash()

    def _find_latest_trash_entry(self, orig_path: Path) -> tuple[Path, Path] | None:
        trash_root = Path.home() / ".local" / "share" / "Trash"
        info_dir = trash_root / "info"
        files_dir = trash_root / "files"
        if not info_dir.is_dir():
            return None
        target_str = os.path.normpath(os.path.abspath(str(orig_path)))
        best: tuple[float, Path, Path] | None = None
        for info_file in info_dir.glob("*.trashinfo"):
            try:
                for ln in info_file.read_text(encoding="utf-8", errors="ignore").splitlines():
                    if ln.startswith("Path="):
                        decoded = os.path.normpath(urllib.parse.unquote(ln[5:].strip()))
                        if decoded == target_str:
                            tf = files_dir / info_file.stem
                            if tf.exists() or tf.is_symlink():
                                mt = info_file.stat().st_mtime
                                if best is None or mt > best[0]:
                                    best = (mt, tf, info_file)
                        break
            except OSError:
                continue
        return (best[1], best[2]) if best else None

    def _undo_trash(self) -> None:
        if not self._trash_undo_stack:
            self.ins_meta.setText("nothing to undo")
            return
        orig, tf, info = self._trash_undo_stack[-1]
        if orig.exists() or orig.is_symlink():
            sound.play("error")
            self.ins_meta.setText(f"cannot undo: '{orig.name}' already exists")
            return
        if not (tf.exists() or tf.is_symlink()):
            self._trash_undo_stack.pop()
            self.ins_meta.setText("cannot undo: item no longer in trash")
            return
        try:
            orig.parent.mkdir(parents=True, exist_ok=True)
            shutil.move(str(tf), str(orig))
            try:
                info.unlink(missing_ok=True)
            except OSError:
                pass
            self._trash_undo_stack.pop()
            sound.play("snap")
            self.load_dir(orig.parent, push_history=False)
            self._select(orig)
        except Exception as exc:
            sound.play("error")
            self.ins_meta.setText(f"undo failed: {exc}")

    def _open_with_dialog(self, path: Path) -> None:
        mime = detect_mime_type(path)
        rec_apps, other_apps = discover_desktop_apps(mime)
        all_apps = rec_apps + other_apps
        ext_key = path.suffix.lower()
        mru_path = Path.home() / ".config" / "concourse" / "open-with-mru.json"
        container_mimes = {"application/zip", "application/octet-stream", "application/x-ole-storage", "application/gzip"}

        def _load_mru() -> dict:
            try:
                return json.loads(mru_path.read_text(encoding="utf-8")) if mru_path.is_file() else {}
            except Exception:
                return {}

        def _save_mru(data: dict) -> None:
            try:
                mru_path.parent.mkdir(parents=True, exist_ok=True)
                tmp = mru_path.with_suffix(".tmp")
                tmp.write_text(json.dumps(data, indent=2), encoding="utf-8")
                tmp.chmod(0o600)
                tmp.replace(mru_path)
            except Exception:
                pass

        def _record_used(app_entry: dict, set_default: bool = False) -> None:
            desk_id = str(app_entry.get("desktop_id") or "")
            if not desk_id:
                return
            if not desk_id.endswith(".desktop"):
                desk_id += ".desktop"
            data = _load_mru()
            files_map = data.setdefault("files", {})
            ext_map = data.setdefault("exts", {})
            files_map[str(path.resolve())] = desk_id
            if ext_key:
                ext_map[ext_key] = desk_id
            if set_default and ext_key:
                ext_defs = data.setdefault("ext_defaults", {})
                ext_defs[ext_key] = desk_id
            _save_mru(data)
            # Only write global xdg-mime default if not a shared container MIME (so .fcstd never hijacks .zip!)
            if set_default and mime and mime not in container_mimes and shutil.which("xdg-mime"):
                subprocess.run(
                    ["xdg-mime", "default", desk_id, mime],
                    stdout=subprocess.DEVNULL,
                    stderr=subprocess.DEVNULL,
                )

        # Rank: 1) exact file MRU, 2) extension MRU, 3) MIME recommended, 4) rest
        mru = _load_mru()
        prioritized_ids = []
        for k in (
            mru.get("files", {}).get(str(path.resolve())),
            mru.get("ext_defaults", {}).get(ext_key) if ext_key else None,
            mru.get("exts", {}).get(ext_key) if ext_key else None,
        ):
            if k and k not in prioritized_ids:
                prioritized_ids.append(k)

        ranked: list[dict] = []
        seen_d: set[str] = set()
        for did in prioritized_ids:
            hit = next((a for a in all_apps if a.get("desktop_id") == did), None)
            if hit and did not in seen_d:
                ranked.append(hit)
                seen_d.add(did)
        for a in all_apps:
            did = str(a.get("desktop_id") or "")
            if did and did not in seen_d:
                ranked.append(a)
                seen_d.add(did)

        pool = ranked[:3]
        if pool:
            from concourse_ui.dialog import ask_open_with
            choices = [(str(i), str(a.get("name", "app")).lower()) for i, a in enumerate(pool)]
            choices.append(("__more__", "more apps…"))
            picked, remember = ask_open_with(self, path.name, choices, theme.accent, show_remember=True)
            if picked == "__more__":
                dlg = OpenWithDialog(path, mime, self)
                if dlg.exec() == QDialog.DialogCode.Accepted and dlg.selected_app:
                    _record_used(dlg.selected_app, set_default=dlg.chk_default.isChecked())
                    launch_desktop_app(dlg.selected_app, path)
                return
            if picked is not None and picked.isdigit():
                idx = int(picked)
                if 0 <= idx < len(pool):
                    app_entry = pool[idx]
                    _record_used(app_entry, set_default=remember)
                    launch_desktop_app(app_entry, path)
            return

        dlg = OpenWithDialog(path, mime, self)
        if dlg.exec() == QDialog.DialogCode.Accepted and dlg.selected_app:
            _record_used(dlg.selected_app, set_default=dlg.chk_default.isChecked())
            launch_desktop_app(dlg.selected_app, path)

    def _show_empty_menu(self, global_pos) -> None:
        menu = QMenu(self)
        menu.setStyleSheet(
            f"QMenu {{ background: {theme.bg_elev}; border: 1px solid {theme.border_strong}; color: {theme.fg}; padding: 4px 0; }}"
            f"QMenu::item {{ padding: 8px 20px; font-size: 14px; }}"
            f"QMenu::item:selected {{ background: {theme.accent}; color: #ffffff; }}"
            f"QMenu::separator {{ height: 1px; background: {theme.border}; margin: 4px 12px; }}"
        )
        a_paste = menu.addAction("paste here")
        a_paste.setEnabled(self.clipboard is not None)
        a_new = menu.addAction("new item")
        menu.addSeparator()
        a_tab = menu.addAction("open in new tab")
        a_tun = menu.addAction("open in tunnel")
        a_ref = menu.addAction("refresh")
        chosen = menu.exec(global_pos)
        if chosen == a_paste:
            self._paste()
        elif chosen == a_new:
            self.open_new_dialog()
        elif chosen == a_tab:
            self.add_tab(self.current_path)
        elif chosen == a_tun:
            self._open_in_tunnel()
        elif chosen == a_ref:
            self.load_dir(self.current_path, push_history=False)

    def _on_empty_menu(self, pos) -> None:
        self._show_empty_menu(self.tiles_host.mapToGlobal(pos))

    def _show_context_menu(self, path: Path, global_pos) -> None:
        menu = QMenu(self)
        menu_qss = (
            f"QMenu {{ background: {theme.bg_elev}; border: 1px solid {theme.border_strong}; color: {theme.fg}; padding: 4px 0; }}"
            f"QMenu::item {{ padding: 8px 20px; font-size: 14px; }}"
            f"QMenu::item:selected {{ background: {theme.accent}; color: #ffffff; }}"
            f"QMenu::separator {{ height: 1px; background: {theme.border}; margin: 4px 12px; }}"
        )
        menu.setStyleSheet(menu_qss)
        a_open = menu.addAction("open")
        a_new_tab = menu.addAction("open in new tab") if path.is_dir() else None

        open_with_menu = menu.addMenu("open with")
        open_with_menu.setStyleSheet(menu_qss)
        mime = detect_mime_type(path)
        rec_apps, _other = discover_desktop_apps(mime)
        ow_actions: dict = {}
        for app_entry in rec_apps[:6]:
            act = open_with_menu.addAction(app_entry["name"].lower())
            ow_actions[act] = app_entry
        if rec_apps:
            open_with_menu.addSeparator()
        a_ow_choose = open_with_menu.addAction("choose application…")

        a_sys = menu.addAction("system open")
        a_tun = menu.addAction("open in tunnel")
        menu.addSeparator()
        a_copy = menu.addAction("copy")
        a_cut = menu.addAction("cut")
        a_paste = menu.addAction("paste here")
        a_paste.setEnabled(self.clipboard is not None)
        a_cpath = menu.addAction("copy path")
        menu.addSeparator()
        a_ren = menu.addAction("rename")
        a_del = menu.addAction("move to trash")

        chosen = menu.exec(global_pos)
        if chosen is None:
            return
        if chosen in ow_actions:
            sound.play("press")
            launch_desktop_app(ow_actions[chosen], path)
        elif chosen == a_ow_choose:
            self._open_with_dialog(path)
        elif chosen == a_open:
            self._open_path(path)
        elif a_new_tab is not None and chosen == a_new_tab:
            self.add_tab(path)
        elif chosen == a_sys:
            self._system_open()
        elif chosen == a_tun:
            self._open_in_tunnel()
        elif chosen == a_copy:
            self._copy_selected(cut=False)
        elif chosen == a_cut:
            self._copy_selected(cut=True)
        elif chosen == a_paste:
            self._paste()
        elif chosen == a_cpath:
            QApplication.clipboard().setText(str(path))
            sound.play("tick")
        elif chosen == a_ren:
            self._rename_selected()
        elif chosen == a_del:
            self._trash_selected()

    def _on_list_menu(self, pos) -> None:
        it = self.list_view.itemAt(pos)
        if not it:
            self._show_empty_menu(self.list_view.viewport().mapToGlobal(pos))
            return
        p = Path(it.data(Qt.ItemDataRole.UserRole))
        self._select(p)
        self._show_context_menu(p, self.list_view.viewport().mapToGlobal(pos))

    # ── Directory listing, rendering, & inspector previews ────────────────────

    def _toggle_hidden(self) -> None:
        self.show_hidden = not self.show_hidden
        self.load_dir(self.current_path, push_history=False)

    def _toggle_view(self) -> None:
        sound.play("tick")
        self.view_pref = "list" if self.view_pref == "tiles" else "tiles"
        self.btn_mode.setText("tiles" if self.view_pref == "list" else "list")
        self._render_entries(self._current_filtered())

    def _rebuild_places(self) -> None:
        while self.places_lay.count():
            it = self.places_lay.takeAt(0)
            w = it.widget()
            if w is not None:
                w.hide()
                w.setParent(None)
                w.deleteLater()
        for raw in theme.pinned_folders[:10]:
            p = Path(raw)
            if not p.is_dir():
                continue
            label = "home" if p == Path.home() else (p.name.lower() or "/")
            active = (p == self.current_path)
            b = QPushButton(label)
            b.setFixedHeight(38)
            b.setCursor(Qt.CursorShape.PointingHandCursor)
            b.setStyleSheet(
                f"QPushButton {{ background: {'transparent' if not active else theme.bg_hover}; "
                f"color: {theme.accent if active else theme.fg}; border: none; "
                f"border-left: 3px solid {theme.accent if active else 'transparent'}; "
                f"text-align: left; padding: 0 20px; font-size: 14px; font-weight: {'400' if active else '200'}; }}"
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

    def load_dir(self, path: Path, push_history: bool = True) -> None:
        if not path.is_dir():
            return
        self.current_path = path
        if push_history and (not self.history or self.history[self.hist_idx] != path):
            self.history = self.history[:self.hist_idx + 1]
            self.history.append(path)
            self.hist_idx = len(self.history) - 1
        self._update_nav_btns()
        self.selected = None
        rel = str(path).replace(str(Path.home()), "home", 1) if str(path).startswith(str(Path.home())) else str(path)
        self.path_lbl.setText(rel.replace("/", "  /  "))
        try:
            items = [p for p in path.iterdir() if self.show_hidden or not p.name.startswith(".")]
            self.entries = items[:240]
            self._sort_entries()
        except OSError:
            self.entries = []
        self._rebuild_places()
        self._save_active_tab()
        self._rebuild_tabs()
        self._update_disk_usage()
        self._render_entries(self._current_filtered())
        self.ins_name.setText("select an item")
        self.ins_icon.clear()
        self.ins_icon.setText("◎")
        self.ins_icon.setStyleSheet(f"background: {theme.tile_neutral}; color: {theme.accent_text}; font-size: 28px; border: none;")
        self.ins_meta.setText("double-click a card to open\nright-click for file actions")
        self.ins_preview.setVisible(False)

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
            w = child.widget()
            if w is not None:
                w.hide()
                w.setParent(None)
                w.deleteLater()

        if use_tiles:
            avail_w = max(240, self.center.width() - 48)
            cols = max(1, avail_w // 196)
            for i, p in enumerate(items):
                card = _EntryCard(p, p == self.selected, self._select, self._open_path, self._show_context_menu, self.add_tab)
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
        self.ins_preview.setVisible(False)
        self.ins_icon.clear()

        if path.is_file() and path.suffix.lower() in IMG_EXTS:
            pm = QPixmap(str(path))
            if not pm.isNull():
                self.ins_icon.setPixmap(pm.scaled(224, 112, Qt.AspectRatioMode.KeepAspectRatio, Qt.TransformationMode.SmoothTransformation))
                self.ins_icon.setStyleSheet(f"background: {theme.bg}; border: 1px solid {theme.border};")
            else:
                self.ins_icon.setText(entry_glyph(path))
                self.ins_icon.setStyleSheet(f"background: {entry_accent(path)}; color: #ffffff; font-size: 28px; border: none;")
        else:
            self.ins_icon.setText(entry_glyph(path))
            self.ins_icon.setStyleSheet(f"background: {entry_accent(path)}; color: #ffffff; font-size: 28px; border: none;")

        if path.is_file() and path.suffix.lower() in TEXT_PREVIEW_EXTS:
            try:
                lines = path.read_text(encoding="utf-8", errors="replace").splitlines()[:8]
                snippet = "\n".join(ln[:40] for ln in lines)
                if snippet.strip():
                    self.ins_preview.setText(snippet)
                    self.ins_preview.setVisible(True)
            except OSError:
                pass

        try:
            st = path.stat()
            kind = "folder" if path.is_dir() else (f"{path.suffix[1:].lower()} file" if path.suffix else "file")
            perms = stat.filemode(st.st_mode)
            mod = datetime.datetime.fromtimestamp(st.st_mtime).strftime("%Y-%m-%d %H:%M")
            self.ins_meta.setText(f"type      {kind}\nsize      {fmt_size(st.st_size)}\nmode      {perms}\nmodified  {mod}")
        except OSError:
            self.ins_meta.setText("unable to read metadata")

    def _open_path(self, path: Path) -> None:
        if path.is_dir():
            self.load_dir(path)
            return
        ext = path.suffix.lower()
        mime = detect_mime_type(path)
        # 0) Check exact per-extension default first (solves .fcstd sniffing as application/zip!)
        mru_path = Path.home() / ".config" / "concourse" / "open-with-mru.json"
        ext_default = ""
        if ext and mru_path.is_file():
            try:
                ext_default = str(json.loads(mru_path.read_text(encoding="utf-8")).get("ext_defaults", {}).get(ext) or "")
            except Exception:
                ext_default = ""
        if ext_default:
            rec_apps, other_apps = discover_desktop_apps(mime)
            hit = next((a for a in (rec_apps + other_apps) if a.get("desktop_id") == ext_default), None)
            if hit:
                launch_desktop_app(hit, path)
                return
        # 1) Honor user's configured default handler via xdg-mime (universal freedesktop contract!)
        default_desk = ""
        if mime and shutil.which("xdg-mime"):
            try:
                default_desk = subprocess.check_output(
                    ["xdg-mime", "query", "default", mime],
                    text=True,
                    stderr=subprocess.DEVNULL,
                    timeout=1.5,
                ).strip()
            except Exception:
                default_desk = ""
        if default_desk:
            rec_apps, other_apps = discover_desktop_apps(mime)
            hit = next((a for a in (rec_apps + other_apps) if a.get("desktop_id") == default_desk), None)
            if hit:
                launch_desktop_app(hit, path)
                return
            if shutil.which("xdg-open"):
                subprocess.Popen(["xdg-open", str(path)], stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, start_new_session=True, close_fds=True)
                return

        # 2) Sensible Concourse defaults when no xdg-mime handler is set
        text_exts = {
            ".txt", ".md", ".markdown", ".py", ".js", ".ts", ".json", ".toml",
            ".yaml", ".yml", ".sh", ".css", ".ini", ".cfg", ".log", ".rs",
            ".c", ".h", ".cpp", ".hpp", ".qml", ".xml", ".csv",
        }
        if ext in IMG_EXTS:
            target_app = "lens"
        elif ext in AUDIO_EXTS:
            target_app = "pulse"
        elif ext in text_exts:
            target_app = "manifest"
        else:
            self._open_with_dialog(path)
            return
        subprocess.Popen(
            [LAUNCHER, target_app, str(path)],
            stdin=subprocess.DEVNULL,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            start_new_session=True,
            close_fds=True,
        )

    def _system_open(self) -> None:
        if not self.selected:
            return
        sound.play("press")
        if shutil.which("xdg-open"):
            subprocess.Popen(
                ["xdg-open", str(self.selected)],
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
        from concourse_ui.dialog import ask_create
        raw, item_type = ask_create(self, "new item", "e.g. hello.txt (auto file) or projects/ (folder)", theme.accent)
        if not raw:
            return
        raw = raw.rstrip("/") if item_type == "folder" else raw
        if item_type == "note" and "." not in raw:
            raw += ".md"
        elif item_type == "script" and "." not in raw:
            raw += ".sh"
        target = self.current_path / raw
        try:
            if item_type == "folder":
                target.mkdir(parents=True, exist_ok=True)
            elif item_type == "script":
                target.parent.mkdir(parents=True, exist_ok=True)
                target.write_text("#!/usr/bin/env bash\n", encoding="utf-8")
                target.chmod(0o755)
            else:
                target.parent.mkdir(parents=True, exist_ok=True)
                target.touch()
            self.load_dir(self.current_path, push_history=False)
            self._select(target)
        except OSError as exc:
            self.ins_meta.setText(f"create failed: {exc}")

    def _save_ui_state(self) -> None:
        self._save_active_tab()
        tab_paths = [str(t["path"]) for t in self.tabs if isinstance(t.get("path"), Path)]
        update_app_state("index", {
            "width": int(self.width()),
            "height": int(self.height()),
            "last_dir": str(self.current_path),
            "tabs": tab_paths[:12],
            "active_tab": int(self.active_tab),
        })

    def closeEvent(self, event) -> None:  # noqa: N802
        self._save_ui_state()
        if self._file_worker and self._file_worker.isRunning():
            self._file_worker.cancel()
        super().closeEvent(event)

    def resizeEvent(self, event) -> None:  # noqa: N802
        super().resizeEvent(event)
        self.inspector.setVisible(self.width() >= 840)
        self.rail.setVisible(self.width() >= 660)
        self._render_entries(self._current_filtered())

    def apply_theme(self) -> None:
        self.setStyleSheet(theme.base_qss())
        self.rail.setStyleSheet(f"#indexRail {{ background: {theme.bg_elev}; border-right: 1px solid {theme.border}; }}")
        self.inspector.setStyleSheet(f"#indexInspector {{ background: {theme.bg_elev}; border-left: 1px solid {theme.border}; }}")
        self.center.findChild(QWidget, "indexPathBar").setStyleSheet(f"#indexPathBar {{ background: {theme.bg}; border-bottom: 1px solid {theme.border}; }}")
        self.tab_strip.setStyleSheet(f"#indexTabStrip {{ background: {theme.bg_elev}; border-bottom: 1px solid {theme.border}; }}")
        self._rebuild_tabs()
        self.ins_cap.setStyleSheet(f"color: {theme.accent_text}; font-size: 12px; font-weight: 400; letter-spacing: 1px; border: none;")
        self.ins_name.setStyleSheet(f"color: {theme.fg}; font-size: 20px; font-weight: 400; border: none;")
        self.ins_meta.setStyleSheet(f"color: {theme.fg_muted}; font-size: 12px; border: none;")
        self.disk_bar.setStyleSheet(f"QProgressBar {{ background: {theme.border}; border: none; }} QProgressBar::chunk {{ background: {theme.accent}; }}")
        self.list_view.setStyleSheet(
            f"QListWidget {{ background: {theme.bg}; border: none; padding: 8px 18px; font-size: 14px; font-weight: 400; }}"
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
