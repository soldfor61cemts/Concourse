"""Shared Concourse design tokens and persistent preferences (~/.config/concourse/settings.json)."""

from __future__ import annotations

import json
import os
from pathlib import Path
from PyQt6.QtCore import QObject, pyqtSignal

ACCENTS: dict[str, str] = {
    "cyan": "#1ba1e2",
    "cobalt": "#0050ef",
    "teal": "#00aba9",
    "emerald": "#008a00",
    "lime": "#8cbf26",
    "amber": "#f0a30a",
    "crimson": "#e51400",
    "magenta": "#d80073",
    "violet": "#6a00ff",
    "steel": "#647687",
}

CONFIG_PATH = Path.home() / ".config" / "concourse" / "settings.json"
METRO_ROOT = Path(__file__).resolve().parents[2]
SOUNDS_DIR = METRO_ROOT / "shared" / "sounds"


class Theme(QObject):
    changed = pyqtSignal()

    def __init__(self) -> None:
        super().__init__()
        self.theme_mode: str = "dark"
        self.accent_name: str = "emerald"
        self.glass_mode: bool = True
        self.deck_style: str = "minimal"  # "minimal" | "prism"
        self.deck_layout: str = "panorama"  # "panorama" (default) | "classic"
        self.clock_24h: bool = True
        self.clock_show_seconds: bool = False
        self.dense: bool = False
        self.reduce_motion: bool = False
        self.sounds_enabled: bool = True
        self.wallpaper_path: str = ""
        self.bar_mode: str = "overlay"
        self.bar_visibility: str = "deck"
        self.lock_timeout: str = "15m"
        self.sleep_timeout: str = "30m"
        self.splash_duration_ms: int = 460
        self.last_manifest_file: str = str(Path.home() / "manifest-notes.md")
        self.custom_icons: dict[str, str] = {}
        self.dev_swap_ctrl_super: bool = False
        self.pinned_folders: list[str] = [
            str(Path.home()),
            str(Path.home() / "Desktop"),
            str(Path.home() / "Documents"),
            str(Path.home() / "Downloads"),
            str(Path.home() / "Pictures"),
            str(Path.home() / "Music"),
        ]
        self.load()

    def load(self) -> None:
        try:
            if CONFIG_PATH.exists():
                data = json.loads(CONFIG_PATH.read_text(encoding="utf-8"))
                for key in (
                    "theme_mode", "accent_name", "glass_mode", "deck_style", "deck_layout",
                    "clock_24h", "clock_show_seconds", "dense",
                    "reduce_motion", "sounds_enabled", "wallpaper_path",
                    "bar_mode", "bar_visibility", "lock_timeout",
                    "sleep_timeout", "splash_duration_ms", "last_manifest_file",
                    "custom_icons", "dev_swap_ctrl_super", "pinned_folders",
                ):
                    if key in data:
                        setattr(self, key, data[key])
        except Exception:
            pass

    def save(self) -> None:
        try:
            CONFIG_PATH.parent.mkdir(parents=True, exist_ok=True)
            CONFIG_PATH.write_text(
                json.dumps(
                    {
                        "theme_mode": self.theme_mode,
                        "accent_name": self.accent_name,
                        "glass_mode": self.glass_mode,
                        "deck_style": self.deck_style,
                        "deck_layout": self.deck_layout,
                        "clock_24h": self.clock_24h,
                        "clock_show_seconds": self.clock_show_seconds,
                        "dense": self.dense,
                        "reduce_motion": self.reduce_motion,
                        "sounds_enabled": self.sounds_enabled,
                        "wallpaper_path": self.wallpaper_path,
                        "bar_mode": self.bar_mode,
                        "bar_visibility": self.bar_visibility,
                        "lock_timeout": self.lock_timeout,
                        "sleep_timeout": self.sleep_timeout,
                        "splash_duration_ms": self.splash_duration_ms,
                        "last_manifest_file": self.last_manifest_file,
                        "custom_icons": self.custom_icons,
                        "dev_swap_ctrl_super": self.dev_swap_ctrl_super,
                        "pinned_folders": self.pinned_folders,
                    },
                    indent=2,
                ),
                encoding="utf-8",
            )
        except Exception:
            pass
        try:
            import subprocess, sys
            sync_script = Path(__file__).resolve().parent.parent.parent / "concourse-kwin" / "bin" / "sync-theme.py"
            if not sync_script.is_file():
                sync_script = Path(__file__).resolve().parent.parent.parent / "concourse-kwin" / "bin" / "sync-firefox-theme.py"
            if sync_script.is_file():
                subprocess.Popen(
                    [sys.executable, str(sync_script)],
                    stdout=subprocess.DEVNULL,
                    stderr=subprocess.DEVNULL,
                    start_new_session=True,
                    close_fds=True,
                )
        except Exception:
            pass
        self.changed.emit()

    @property
    def is_dark(self) -> bool:
        return self.theme_mode == "dark"

    @property
    def accent(self) -> str:
        return ACCENTS.get(self.accent_name, "#008a00")

    @property
    def accent_text(self) -> str:
        if self.accent_name == "violet":
            return "#b380ff" if self.is_dark else "#5600d6"
        return self.accent

    @property
    def is_prism(self) -> bool:
        return self.deck_style == "prism"

    @property
    def bg(self) -> str:
        if not self.is_dark:
            return "#eef2f8" if self.is_prism else "#f4f4f4"
        return "#0e1628" if self.is_prism else "#000000"

    @property
    def bg_elev(self) -> str:
        if not self.is_dark:
            return "#ffffff"
        return "#16223b" if self.is_prism else "#111111"

    @property
    def bg_hover(self) -> str:
        if not self.is_dark:
            return "#d8e1f0" if self.is_prism else "#e0e0e0"
        return "#213357" if self.is_prism else "#1f1f1f"

    @property
    def tile_neutral(self) -> str:
        if not self.is_dark:
            return "#e1e8f2" if self.is_prism else "#e6e6e6"
        return "#1b2a47" if self.is_prism else "#161616"

    @property
    def fg(self) -> str:
        return "#ffffff" if self.is_dark else "#111111"

    @property
    def fg_muted(self) -> str:
        if self.is_prism and self.is_dark:
            return "#c8d6eb"
        return "#c2c2c2" if self.is_dark else "#444444"

    @property
    def fg_dim(self) -> str:
        if self.is_prism and self.is_dark:
            return "#9fb1cf"
        return "#969696" if self.is_dark else "#595959"

    @property
    def border(self) -> str:
        if not self.is_dark:
            return "#c3cfe3" if self.is_prism else "#d0d0d0"
        return "#2d436b" if self.is_prism else "#262626"

    @property
    def border_strong(self) -> str:
        if not self.is_dark:
            return "#8fa3c4" if self.is_prism else "#a8a8a8"
        return "#446296" if self.is_prism else "#3f3f3f"

    @property
    def font_display(self) -> str:
        return '"Open Sans", "Noto Sans", sans-serif'

    @property
    def font_ui(self) -> str:
        return '"Open Sans", "Cantarell", "Noto Sans", sans-serif'

    @property
    def font_mono(self) -> str:
        return '"Noto Sans Mono", monospace'

    def base_qss(self) -> str:
        return f"""
        QWidget {{
            background-color: transparent;
            color: {self.fg};
            font-family: "Open Sans", "Noto Sans", sans-serif;
            font-size: 13px;
            font-weight: 400;
            border-radius: 0px;
        }}
        QLabel {{
            font-weight: 400;
        }}
        QPushButton {{
            font-weight: 500;
        }}
        QListWidget::item {{
            font-weight: 400;
        }}
        QMainWindow, QDialog {{
            background-color: {self.bg};
        }}
        QScrollBar:vertical {{
            background: transparent;
            width: 6px;
            margin: 0px;
        }}
        QScrollBar::handle:vertical {{
            background: {self.border_strong};
            min-height: 24px;
        }}
        QScrollBar::handle:vertical:hover {{
            background: {self.accent};
        }}
        QScrollBar::add-line:vertical, QScrollBar::sub-line:vertical {{
            height: 0px;
        }}
        QLineEdit, QTextEdit, QPlainTextEdit {{
            background-color: {self.bg_elev};
            color: {self.fg};
            border: 1px solid {self.border_strong};
            selection-background-color: {self.accent};
            selection-color: #ffffff;
            padding: 6px 10px;
        }}
        QLineEdit:focus, QTextEdit:focus, QPlainTextEdit:focus {{
            border: 1px solid {self.accent};
        }}
        """


theme = Theme()
