#!/usr/bin/env python3
"""Concourse Tunnel — Native Metro Terminal Emulator (GTK3 + VTE 2.91).

Visual and behavioral parity with Concourse Index / AppHeader:
- 58px elevated glass header with lowercase Open Sans "tunnel" title,
  live cwd subtitle, sharp "+ tab" / "clear" buttons, and flush top-right – / ×.
- Click "tunnel" to slide open the 264px full-height left push drawer
  (pushing terminal content right) with copy/paste/tab/font/index/about options.
- Drag "tunnel" (>10px) or hold (260ms) to open Panorama multitasking.
- Real VTE 2.91 xterm-256color/truecolor emulation (vim, btop, ssh, git, TUIs).
- Output-only pw-play sounds (zero duplex audio / zero BT HFP mic autoswitch).
- Sets app_id="concourse-tunnel" & title="tunnel — concourse" so TopAppBar hides.
"""

from __future__ import annotations

import json
import math
import os
import shutil
import subprocess
import sys
import threading
import urllib.parse
from pathlib import Path

import gi

gi.require_version("Gdk", "3.0")
gi.require_version("Gio", "2.0")
gi.require_version("GLib", "2.0")
gi.require_version("Gtk", "3.0")
gi.require_version("Pango", "1.0")
gi.require_version("Vte", "2.91")

from gi.repository import Gdk, Gio, GLib, Gtk, Pango, Vte  # noqa: E402

METRO_ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from concourse_ui.state import get_app_state, get_window_size, update_app_state  # noqa: E402
CONFIG_PATH = Path.home() / ".config" / "concourse" / "settings.json"
SOUNDS_DIR = METRO_ROOT / "shared" / "sounds"
LAUNCHER = str(METRO_ROOT / "apps" / "bin" / "launch-app.sh")
SELF_PY = str(Path(__file__).resolve())

ACCENTS: dict[str, str] = {
    "cyan": "#1ba1e2",
    "cobalt": "#0050ef",
    "teal": "#00aba9",
    "emerald": "#008a00",
    "lime": "#8cbf26",
    "amber": "#d48800",
    "crimson": "#e51400",
    "magenta": "#d80073",
    "violet": "#6a00ff",
    "steel": "#647687",
}

DEFAULT_SETTINGS = {
    "theme_mode": "dark",
    "accent_name": "emerald",
    "glass_mode": True,
    "deck_style": "minimal",
    "sounds_enabled": True,
}

# Authentic Concourse Metro 16-color ANSI palette (dark & light variants)
PALETTE_DARK = [
    "#0d1512", "#e51400", "#008a00", "#d48800",
    "#0089c7", "#d80073", "#00aba9", "#d8e4df",
    "#5f7068", "#ff4236", "#26b826", "#f0a30a",
    "#1ba1e2", "#e83c92", "#2ad1ce", "#ffffff",
]

PALETTE_LIGHT = [
    "#111111", "#c50f00", "#006e00", "#a66900",
    "#0066a3", "#a80058", "#007c7a", "#555555",
    "#666666", "#e51400", "#008a00", "#d48800",
    "#0089c7", "#d80073", "#00aba9", "#000000",
]


def rgba(hex_color: str) -> Gdk.RGBA:
    c = Gdk.RGBA()
    c.parse(hex_color)
    return c


class TunnelTheme:
    """Loads shared Concourse design tokens from ~/.config/concourse/settings.json."""

    def __init__(self) -> None:
        self.data = dict(DEFAULT_SETTINGS)
        self.load()

    def load(self) -> None:
        try:
            if CONFIG_PATH.exists():
                loaded = json.loads(CONFIG_PATH.read_text(encoding="utf-8"))
                for key in DEFAULT_SETTINGS:
                    if key in loaded:
                        self.data[key] = loaded[key]
        except Exception:
            pass

    @property
    def is_dark(self) -> bool:
        return self.data.get("theme_mode", "dark") == "dark"

    @property
    def glass_mode(self) -> bool:
        return bool(self.data.get("glass_mode", True))

    @property
    def sounds_enabled(self) -> bool:
        return bool(self.data.get("sounds_enabled", True))

    @property
    def accent(self) -> str:
        return ACCENTS.get(str(self.data.get("accent_name", "emerald")), "#008a00")

    @property
    def accent_text(self) -> str:
        if str(self.data.get("accent_name", "emerald")) == "violet":
            return "#b380ff" if self.is_dark else "#5600d6"
        return self.accent

    @property
    def is_prism(self) -> bool:
        return str(self.data.get("deck_style", "minimal")) == "prism"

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

    def build_css(self) -> str:
        sheen = (
            "linear-gradient(to bottom, rgba(255,255,255,0.075), rgba(255,255,255,0.0))"
            if self.glass_mode
            else "none"
        )
        return f"""
        window, #tunnelRoot {{
            background-color: {self.bg};
            color: {self.fg};
            font-family: "Open Sans", "Cantarell", "Noto Sans", sans-serif;
            border-radius: 0px;
        }}
        * {{
            border-radius: 0px;
            box-shadow: none;
            text-shadow: none;
            -gtk-icon-shadow: none;
        }}
        #appHeader {{
            background-color: {self.bg_elev};
            background-image: {sheen};
            border-bottom: 1px solid {self.border};
            min-height: 57px;
        }}
        #titleBtn {{
            background: transparent;
            border: none;
            color: {self.fg};
            font-family: "Open Sans", "Cantarell", "Noto Sans", sans-serif;
            font-size: 28px;
            font-weight: 300;
            letter-spacing: -1px;
            padding: 0px 6px 0px 0px;
            min-height: 0px;
            min-width: 0px;
        }}
        #titleBtn:hover, #titleBtn:active {{
            color: {self.accent};
            background: transparent;
        }}
        #subtitleLbl {{
            color: {self.fg_muted};
            font-family: "Open Sans", "Cantarell", "Noto Sans", sans-serif;
            font-size: 12px;
            font-weight: 400;
            padding-top: 3px;
        }}
        .headerAction {{
            background: transparent;
            color: {self.fg_muted};
            border: 1px solid {self.border_strong};
            font-family: "Open Sans", "Cantarell", "Noto Sans", sans-serif;
            font-size: 12px;
            font-weight: 400;
            padding: 0px 14px;
            min-height: 30px;
        }}
        .headerAction:hover {{
            background: {self.bg_hover};
            color: {self.fg};
            border-color: {self.accent};
        }}
        .headerPrimary {{
            background: {self.accent};
            color: #ffffff;
            border: 1px solid {self.accent};
            font-family: "Open Sans", "Cantarell", "Noto Sans", sans-serif;
            font-size: 12px;
            font-weight: 400;
            padding: 0px 14px;
            min-height: 30px;
        }}
        .headerPrimary:hover {{
            background: {self.accent};
            border-color: {self.fg};
            color: #ffffff;
        }}
        .winCtrl {{
            background: transparent;
            color: {self.fg_muted};
            border: none;
            font-family: "Open Sans", sans-serif;
            font-size: 14px;
            padding: 0px;
            min-width: 44px;
            min-height: 34px;
        }}
        #btnMin:hover {{
            background: {self.bg_hover};
            color: {self.fg};
        }}
        #btnClose:hover {{
            background: #e51400;
            color: #ffffff;
        }}
        #pushDrawer {{
            background-color: {self.bg_elev};
            border-right: 1px solid {self.border_strong};
            min-width: 264px;
        }}
        .drawerRow {{
            background: transparent;
            border: none;
            color: {self.fg};
            font-family: "Open Sans", "Cantarell", "Noto Sans", sans-serif;
            font-size: 20px;
            font-weight: 300;
            padding: 0px 24px;
            min-height: 48px;
        }}
        .drawerRow:hover {{
            background-color: {self.accent};
            color: #ffffff;
        }}
        .drawerSep {{
            background-color: {self.border_strong};
            min-height: 1px;
            margin: 8px 20px;
        }}
        #tabStrip {{
            background-color: {self.bg_elev};
            border-bottom: 1px solid {self.border};
            min-height: 34px;
        }}
        #suggestBar {{
            background-color: {self.bg_elev};
            border-top: 1px solid {self.border};
        }}
        #suggestHint {{
            color: {self.fg_muted};
            font-size: 12px;
        }}
        .tabItem {{
            background: transparent;
            border: none;
            border-right: 1px solid {self.border};
            border-bottom: 2px solid transparent;
            padding: 0px 4px 0px 14px;
            color: {self.fg_muted};
            min-height: 32px;
        }}
        .tabItem:hover {{
            background: {self.bg_hover};
            color: {self.fg};
        }}
        .tabItemActive {{
            background: {self.bg};
            border: none;
            border-right: 1px solid {self.border};
            border-bottom: 2px solid {self.accent};
            padding: 0px 4px 0px 14px;
            color: {self.fg};
            min-height: 32px;
        }}
        .tabLabel {{
            background: transparent;
            border: none;
            padding: 0px 8px 0px 0px;
            font-family: "Open Sans", sans-serif;
            font-size: 12px;
            color: inherit;
            min-height: 0px;
        }}
        .tabLabel:hover {{
            background: transparent;
            color: {self.fg};
        }}
        .tabClose {{
            background: transparent;
            border: none;
            color: {self.fg_dim};
            font-size: 14px;
            padding: 0px 8px;
            min-width: 22px;
            min-height: 22px;
        }}
        .tabClose:hover {{
            color: #ffffff;
            background: #e51400;
        }}
        #termWrap, #termPadBox {{
            background-color: {self.bg};
        }}
        scrolledwindow, scrolledwindow viewport {{
            background-color: {self.bg};
        }}
        scrollbar {{
            background: transparent;
            border: none;
        }}
        scrollbar slider {{
            background-color: {self.border_strong};
            min-width: 6px;
            min-height: 24px;
            border: none;
            margin: 0px;
        }}
        scrollbar slider:hover {{
            background-color: {self.accent};
        }}
        scrollbar trough {{
            background: transparent;
            border: none;
            min-width: 6px;
        }}
        menu {{
            background-color: {self.bg_elev};
            border: 1px solid {self.border_strong};
            padding: 6px 0px;
        }}
        menuitem {{
            background: transparent;
            color: {self.fg};
            font-family: "Open Sans", sans-serif;
            font-size: 14px;
            padding: 8px 20px;
        }}
        menuitem:hover {{
            background-color: {self.accent};
            color: #ffffff;
        }}
        separator {{
            background-color: {self.border};
            min-height: 1px;
            margin: 4px 12px;
        }}
        #aboutCard {{
            background-color: #161616;
            border: 1px solid #333333;
            padding: 24px 28px;
        }}
        #aboutKicker {{
            color: {self.accent};
            font-family: "Noto Sans Mono", monospace;
            font-size: 12px;
        }}
        #aboutTitle {{
            color: {self.fg};
            font-family: "Open Sans", sans-serif;
            font-size: 28px;
            font-weight: 300;
            letter-spacing: -1px;
        }}
        #aboutVer {{
            color: {self.fg_dim};
            font-family: "Noto Sans Mono", monospace;
            font-size: 12px;
        }}
        #aboutDesc {{
            color: {self.fg_muted};
            font-family: "Open Sans", sans-serif;
            font-size: 14px;
        }}
        """


def play_sound(theme: TunnelTheme, name: str) -> None:
    """Output-only sound playback using pw-play/paplay/aplay (never touches mic/HFP)."""
    if not theme.sounds_enabled:
        return
    path = SOUNDS_DIR / f"{name}.wav"
    if not path.exists():
        return
    if shutil.which("pw-play"):
        cmd = ["pw-play", str(path)]
    elif shutil.which("paplay"):
        cmd = ["paplay", str(path)]
    elif shutil.which("aplay"):
        cmd = ["aplay", "-q", str(path)]
    else:
        return

    def _run() -> None:
        try:
            proc = subprocess.Popen(
                cmd,
                stdin=subprocess.DEVNULL,
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
                start_new_session=True,
                close_fds=True,
            )
            proc.wait(timeout=5)
        except Exception:
            pass

    threading.Thread(target=_run, daemon=True).start()


def shorten_path(path: str) -> str:
    if not path:
        return ""
    home = str(Path.home())
    if path == home:
        return "~"
    if path.startswith(home + "/"):
        return "~" + path[len(home):]
    return path


class TunnelWindow(Gtk.Window):
    DEFAULT_FONT_SIZE = 11.5

    def __init__(self, initial_cwd: str | None = None) -> None:
        super().__init__(type=Gtk.WindowType.TOPLEVEL)
        self.theme = TunnelTheme()
        self.font_size = self.DEFAULT_FONT_SIZE
        self.force_tab_bar = False
        self.drawer_open = False
        self.tabs: list[dict] = []
        self.active_idx = -1
        self._press_pos: tuple[float, float] | None = None
        self._hold_fired = False
        self._squeeze_source: int = 0
        self._min_timer: int = 0
        self._is_maximized: bool = False
        saved_state = get_app_state("tunnel")
        if initial_cwd and os.path.isdir(initial_cwd):
            self._initial_tabs = [initial_cwd]
            self._initial_active = 0
        else:
            raw_tabs = saved_state.get("tabs", [])
            valid_tabs = [p for p in raw_tabs if isinstance(p, str) and os.path.isdir(p)]
            if valid_tabs:
                self._initial_tabs = valid_tabs[:12]
                try:
                    self._initial_active = max(0, min(len(self._initial_tabs) - 1, int(saved_state.get("active_tab", 0))))
                except (TypeError, ValueError):
                    self._initial_active = 0
            else:
                last_dir = saved_state.get("last_dir", "")
                fallback = last_dir if (isinstance(last_dir, str) and os.path.isdir(last_dir)) else str(Path.home())
                self._initial_tabs = [fallback]
                self._initial_active = 0
        self._initial_cwd = self._initial_tabs[self._initial_active]

        self.set_title("tunnel — concourse")
        self.set_decorated(False)
        w, h = get_window_size("tunnel", 1120, 720)
        self.set_default_size(w, h)

        # Install dynamic CSS provider
        self.css_provider = Gtk.CssProvider()
        Gtk.StyleContext.add_provider_for_screen(
            Gdk.Screen.get_default(),
            self.css_provider,
            Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION,
        )

        # Build UI hierarchy matching AppHeader + _PushSideDrawer
        root = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=0)
        root.set_name("tunnelRoot")
        self.add(root)

        root.pack_start(self._build_header(), False, False, 0)

        split_row = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=0)
        root.pack_start(split_row, True, True, 0)

        # Full-height LEFT push side drawer (slides in & pushes terminal content right!)
        self.drawer_revealer = Gtk.Revealer()
        self.drawer_revealer.set_transition_type(Gtk.RevealerTransitionType.SLIDE_RIGHT)
        self.drawer_revealer.set_transition_duration(220)
        self.drawer_revealer.set_reveal_child(False)
        self.drawer_box = self._build_drawer()
        self.drawer_revealer.add(self.drawer_box)
        split_row.pack_start(self.drawer_revealer, False, False, 0)

        # Right side: optional tab strip + stacked VTE terminal panes
        main_col = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=0)
        main_col.set_name("termWrap")
        split_row.pack_start(main_col, True, True, 0)

        self.tab_strip = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=0)
        self.tab_strip.set_name("tabStrip")
        self.tab_strip.set_no_show_all(True)
        main_col.pack_start(self.tab_strip, False, False, 0)

        self.stack = Gtk.Stack()
        self.stack.set_transition_type(Gtk.StackTransitionType.CROSSFADE)
        self.stack.set_transition_duration(90)
        main_col.pack_start(self.stack, True, True, 0)

        # Predictive history autofill bar (Ctrl+Right or click to accept suffix)
        self._history_cmds: list[str] = self._load_shell_history()
        self._typed_prefix: str = ""
        self._current_suggestion: str = ""

        self.suggest_bar = Gtk.EventBox()
        self.suggest_bar.set_name("suggestBar")
        self.suggest_bar.set_no_show_all(True)
        self.suggest_bar.connect("button-press-event", lambda _w, _e: self._accept_suggestion())
        sb_box = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=8)
        sb_box.set_margin_start(14)
        sb_box.set_margin_end(14)
        sb_box.set_margin_top(4)
        sb_box.set_margin_bottom(4)
        self.suggest_lbl = Gtk.Label(xalign=0.0)
        self.suggest_lbl.set_ellipsize(Pango.EllipsizeMode.END)
        sb_box.pack_start(self.suggest_lbl, True, True, 0)
        hint_lbl = Gtk.Label(label="ctrl+→ accept")
        hint_lbl.set_name("suggestHint")
        sb_box.pack_end(hint_lbl, False, False, 0)
        self.suggest_bar.add(sb_box)
        main_col.pack_start(self.suggest_bar, False, False, 0)

        self.apply_theme()
        self._watch_settings()
        self.connect("key-press-event", self._on_window_key)
        self.connect("delete-event", self._on_delete_event)
        self.connect("destroy", self._on_destroy)
        self.connect("size-allocate", self._on_resize)
        self.connect("window-state-event", self._on_window_state)

        for cwd_item in self._initial_tabs:
            self.add_tab(cwd_item)
        if 0 <= self._initial_active < len(self.tabs):
            self.select_tab(self._initial_active)
        self.show_all()
        self._sync_tab_strip()
        self._focus_active_term()

    # ── Header (exact 58px AppHeader parity) ──────────────────────────────────

    def _build_header(self) -> Gtk.Widget:
        hdr = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=0)
        hdr.set_name("appHeader")
        hdr.set_size_request(-1, 58)

        left = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=14)
        left.set_margin_start(22)
        left.set_valign(Gtk.Align.CENTER)
        hdr.pack_start(left, True, True, 0)

        self.title_btn = Gtk.Button(label="tunnel")
        self.title_btn.set_name("titleBtn")
        self.title_btn.set_can_focus(False)
        self.title_btn.set_relief(Gtk.ReliefStyle.NONE)
        self.title_btn.set_tooltip_text("Click: tunnel menu  ·  Drag: panorama multitasking")
        self.title_btn.add_events(
            Gdk.EventMask.BUTTON_PRESS_MASK
            | Gdk.EventMask.BUTTON_RELEASE_MASK
            | Gdk.EventMask.POINTER_MOTION_MASK
            | Gdk.EventMask.ENTER_NOTIFY_MASK
        )
        self.title_btn.connect("enter-notify-event", self._on_hand_cursor)
        self.title_btn.connect("button-press-event", self._on_title_press)
        self.title_btn.connect("motion-notify-event", self._on_title_motion)
        self.title_btn.connect("button-release-event", self._on_title_release)
        left.pack_start(self.title_btn, False, False, 0)

        self.subtitle_lbl = Gtk.Label(label=shorten_path(self._initial_cwd))
        self.subtitle_lbl.set_name("subtitleLbl")
        self.subtitle_lbl.set_halign(Gtk.Align.START)
        self.subtitle_lbl.set_ellipsize(Pango.EllipsizeMode.START)
        left.pack_start(self.subtitle_lbl, True, True, 0)

        # Action buttons matching index's "+ new" / "list"
        actions = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=6)
        actions.set_valign(Gtk.Align.CENTER)
        actions.set_margin_end(14)

        btn_new_tab = Gtk.Button(label="+ tab")
        btn_new_tab.get_style_context().add_class("headerPrimary")
        btn_new_tab.set_can_focus(False)
        btn_new_tab.connect("enter-notify-event", self._on_hand_cursor)
        btn_new_tab.connect("clicked", lambda _b: self.add_tab(self._current_cwd()))
        actions.pack_start(btn_new_tab, False, False, 0)

        btn_clear = Gtk.Button(label="clear")
        btn_clear.get_style_context().add_class("headerAction")
        btn_clear.set_can_focus(False)
        btn_clear.connect("enter-notify-event", self._on_hand_cursor)
        btn_clear.connect("clicked", lambda _b: self.clear_active())
        actions.pack_start(btn_clear, False, False, 0)

        hdr.pack_start(actions, False, False, 0)

        # Flush top-right minimize (–) and close (×) ONLY
        ctrls = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=0)
        ctrls.set_valign(Gtk.Align.START)

        btn_min = Gtk.Button(label="–")
        btn_min.set_name("btnMin")
        btn_min.get_style_context().add_class("winCtrl")
        btn_min.set_can_focus(False)
        btn_min.connect("enter-notify-event", self._on_hand_cursor)
        btn_min.connect("clicked", self._on_minimize)
        ctrls.pack_start(btn_min, False, False, 0)

        btn_close = Gtk.Button(label="×")
        btn_close.set_name("btnClose")
        btn_close.get_style_context().add_class("winCtrl")
        btn_close.set_can_focus(False)
        btn_close.connect("enter-notify-event", self._on_hand_cursor)
        btn_close.connect("clicked", self._on_close)
        ctrls.pack_start(btn_close, False, False, 0)

        hdr.pack_start(ctrls, False, False, 0)
        return hdr

    # ── Push side drawer (exact 264px _PushSideDrawer parity) ──────────────────

    def _build_drawer(self) -> Gtk.Widget:
        box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=0)
        box.set_name("pushDrawer")
        box.set_size_request(264, -1)

        inner = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=0)
        inner.set_margin_top(22)
        inner.set_margin_bottom(20)
        box.pack_start(inner, True, True, 0)
        self._drawer_inner = inner
        self._rebuild_drawer_items()
        return box

    def _add_drawer_row(self, label: str, callback) -> None:
        btn = Gtk.Button()
        btn.get_style_context().add_class("drawerRow")
        btn.set_can_focus(False)
        btn.set_relief(Gtk.ReliefStyle.NONE)
        lbl = Gtk.Label(label=label)
        lbl.set_halign(Gtk.Align.START)
        lbl.set_xalign(0.0)
        btn.add(lbl)
        btn.connect("enter-notify-event", self._on_hand_cursor)
        btn.connect("clicked", lambda _b, cb=callback: (play_sound(self.theme, "press"), self.close_drawer(), cb()))
        self._drawer_inner.pack_start(btn, False, False, 0)

    def _add_drawer_sep(self) -> None:
        sep = Gtk.Separator(orientation=Gtk.Orientation.HORIZONTAL)
        sep.get_style_context().add_class("drawerSep")
        self._drawer_inner.pack_start(sep, False, False, 0)

    def _rebuild_drawer_items(self) -> None:
        for child in self._drawer_inner.get_children():
            self._drawer_inner.remove(child)

        self._add_drawer_row("new tab", lambda: self.add_tab(self._current_cwd()))
        self._add_drawer_row("new window", self.new_window)
        self._add_drawer_row("copy", self.copy_selection)
        self._add_drawer_row("paste", self.paste_clipboard)
        self._add_drawer_row("clear screen", self.clear_active)
        self._add_drawer_row("reset terminal", self.reset_active)

        self._add_drawer_sep()
        self._add_drawer_row("go to home", self.cd_home)
        self._add_drawer_row("open in index", self.open_in_index)

        self._add_drawer_sep()
        self._add_drawer_row("font larger", lambda: self.adjust_font(1.0))
        self._add_drawer_row("font smaller", lambda: self.adjust_font(-1.0))
        self._add_drawer_row("font reset", lambda: self.set_font_size(self.DEFAULT_FONT_SIZE))
        tab_prefix = "✓  " if self.force_tab_bar else "○  "
        self._add_drawer_row(f"{tab_prefix}show tab bar", self.toggle_tab_bar)

        spacer = Gtk.Box()
        self._drawer_inner.pack_start(spacer, True, True, 0)
        self._add_drawer_sep()
        self._add_drawer_row("about", self.show_about)
        self._drawer_inner.show_all()

    def toggle_drawer(self) -> None:
        play_sound(self.theme, "toggle")
        self.drawer_open = not self.drawer_open
        if self.drawer_open:
            self._rebuild_drawer_items()
        self.drawer_revealer.set_reveal_child(self.drawer_open)
        if not self.drawer_open:
            self._focus_active_term()

    def close_drawer(self) -> None:
        if self.drawer_open:
            self.drawer_open = False
            self.drawer_revealer.set_reveal_child(False)
            self._focus_active_term()

    # ── Tabs & VTE terminal management ────────────────────────────────────────

    def add_tab(self, cwd: str) -> None:
        play_sound(self.theme, "tick")
        term = Vte.Terminal()
        term.set_scrollback_lines(10000)
        term.set_allow_hyperlink(True)
        term.set_mouse_autohide(True)
        term.set_audible_bell(False)
        term.set_cursor_shape(Vte.CursorShape.BLOCK)
        term.set_cursor_blink_mode(Vte.CursorBlinkMode.ON)
        term.set_bold_is_bright(True)
        term.set_scroll_on_output(False)
        term.set_scroll_on_keystroke(True)
        term.set_word_char_exceptions("-./?%&#:_~@=+")

        self._apply_term_theme(term)

        scrolled = Gtk.ScrolledWindow()
        scrolled.set_policy(Gtk.PolicyType.NEVER, Gtk.PolicyType.AUTOMATIC)
        scrolled.set_overlay_scrolling(True)
        scrolled.set_margin_start(28)
        scrolled.set_margin_end(24)
        scrolled.set_margin_top(20)
        scrolled.set_margin_bottom(18)
        scrolled.add(term)

        pad_box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=0)
        pad_box.set_name("termPadBox")
        pad_box.pack_start(scrolled, True, True, 0)

        tab_id = f"tab-{id(term)}"
        entry = {"id": tab_id, "term": term, "widget": pad_box, "cwd": cwd, "shell_pid": None}
        self.tabs.append(entry)
        self.stack.add_named(pad_box, tab_id)
        pad_box.show_all()

        term.connect("child-exited", self._on_child_exited, entry)
        term.connect("window-title-changed", self._on_term_title_changed, entry)
        term.connect("current-directory-uri-changed", self._on_term_cwd_changed, entry)
        term.connect("button-press-event", self._on_term_button_press, entry)

        shell = os.environ.get("SHELL") or "/bin/bash"
        env_list = [f"{k}={v}" for k, v in os.environ.items() if k not in ("TERM", "COLORTERM")]
        env_list.extend(["TERM=xterm-256color", "COLORTERM=truecolor"])

        term.spawn_async(
            Vte.PtyFlags.DEFAULT,
            cwd if os.path.isdir(cwd) else str(Path.home()),
            [shell, "-i"],
            env_list,
            GLib.SpawnFlags.DEFAULT,
            None,
            None,
            -1,
            None,
            self._on_term_spawned,
            entry,
        )

        self.select_tab(len(self.tabs) - 1)

    def _on_term_spawned(self, _term, pid, error, entry) -> None:
        if error is None and pid > 0:
            entry["shell_pid"] = pid

    def _running_job_name(self, entry: dict) -> str | None:
        shell_pid = entry.get("shell_pid")
        if not shell_pid:
            return None
        try:
            pty = entry["term"].get_pty()
            if pty is None:
                return None
            fd = pty.get_fd()
            if fd < 0:
                return None
            fg_pgid = os.tcgetpgrp(fd)
            if fg_pgid <= 0 or fg_pgid == shell_pid:
                return None
            comm_path = Path(f"/proc/{fg_pgid}/comm")
            if comm_path.is_file():
                name = comm_path.read_text(encoding="utf-8", errors="ignore").strip()
                if name:
                    return name
            return f"pid {fg_pgid}"
        except OSError:
            return None

    def _shell_prompt(self, title: str, body: str, buttons: list[dict]) -> tuple[bool, str | None]:
        """Invoke native Quickshell ShellDialogHost over IPC (no Qt import needed in GTK app)."""
        import json, time, uuid
        shell_dir = os.environ.get("CONCOURSE_SHELL") or str(METRO_ROOT / "concourse-kwin" / "shell")
        req_id = uuid.uuid4().hex[:16]
        resp_path = Path(f"/tmp/concourse-dialog-{req_id}.json")
        payload = json.dumps({"mode": "prompt", "title": title, "body": body, "buttons": buttons})
        try:
            res = subprocess.run(
                ["quickshell", "-p", shell_dir, "ipc", "call", "metro", "openDialog", req_id, payload],
                capture_output=True, text=True, timeout=4,
            )
            if res.returncode != 0:
                return (False, None)
        except Exception:
            return (False, None)
        deadline = time.monotonic() + 120.0
        try:
            while time.monotonic() < deadline:
                if resp_path.is_file():
                    data = json.loads(resp_path.read_text(encoding="utf-8"))
                    if data.get("status") == "ok":
                        return (True, str(data.get("value") or ""))
                    return (True, None)
                while Gtk.events_pending():
                    Gtk.main_iteration_do(False)
                time.sleep(0.03)
            return (True, None)
        finally:
            try:
                resp_path.unlink(missing_ok=True)
            except Exception:
                pass

    def _confirm_close_jobs(self, jobs: list[str], target_label: str = "tunnel") -> bool:
        listed = ", ".join(jobs[:4])
        if len(jobs) > 4:
            listed += f" (+{len(jobs) - 4} more)"
        ok, val = self._shell_prompt(
            f"close {target_label}?",
            f"still running: {listed}",
            [
                {"id": "close", "label": "close anyway", "primary": True},
                {"id": "cancel", "label": "cancel", "primary": False},
            ],
        )
        if ok:
            return val == "close"
        dlg = Gtk.Dialog(transient_for=self, modal=True)
        dlg.set_decorated(False)
        dlg.set_default_size(390, -1)
        area = dlg.get_content_area()
        area.set_border_width(0)

        card = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=12)
        card.set_name("aboutCard")
        card.set_border_width(24)
        area.add(card)

        kicker = Gtk.Label(label="active process")
        kicker.set_name("aboutKicker")
        kicker.set_halign(Gtk.Align.START)
        card.pack_start(kicker, False, False, 0)

        title = Gtk.Label(label=f"close {target_label}?")
        title.set_name("aboutTitle")
        title.set_halign(Gtk.Align.START)
        card.pack_start(title, False, False, 0)

        listed = ", ".join(jobs[:4])
        if len(jobs) > 4:
            listed += f" (+{len(jobs) - 4} more)"
        desc = Gtk.Label(label=f"still running: {listed}")
        desc.set_name("aboutDesc")
        desc.set_line_wrap(True)
        desc.set_halign(Gtk.Align.START)
        desc.set_xalign(0.0)
        card.pack_start(desc, False, False, 0)

        btn_row = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=8)
        btn_row.set_margin_top(10)
        cancel_btn = Gtk.Button(label="cancel")
        cancel_btn.get_style_context().add_class("headerAction")
        cancel_btn.connect("enter-notify-event", self._on_hand_cursor)
        cancel_btn.connect("clicked", lambda _b: dlg.response(Gtk.ResponseType.CANCEL))
        close_btn = Gtk.Button(label="close anyway")
        close_btn.get_style_context().add_class("headerPrimary")
        close_btn.connect("enter-notify-event", self._on_hand_cursor)
        close_btn.connect("clicked", lambda _b: dlg.response(Gtk.ResponseType.OK))
        btn_row.pack_end(close_btn, False, False, 0)
        btn_row.pack_end(cancel_btn, False, False, 0)
        card.pack_start(btn_row, False, False, 0)

        dlg.show_all()
        resp = dlg.run()
        dlg.destroy()
        self._focus_active_term()
        return resp == Gtk.ResponseType.OK

    def select_tab(self, idx: int) -> None:
        if not self.tabs:
            return
        idx = max(0, min(idx, len(self.tabs) - 1))
        self.active_idx = idx
        entry = self.tabs[idx]
        self.stack.set_visible_child(entry["widget"])
        self._update_subtitle()
        self._sync_tab_strip()
        self._focus_active_term()

    def close_tab(self, idx: int, *, force: bool = False) -> None:
        if idx < 0 or idx >= len(self.tabs):
            return
        if not force:
            job = self._running_job_name(self.tabs[idx])
            if job and not self._confirm_close_jobs([job], target_label="this tab"):
                return
        entry = self.tabs.pop(idx)
        self.stack.remove(entry["widget"])
        if not self.tabs:
            self._on_close(force=True)
            return
        new_idx = min(self.active_idx, len(self.tabs) - 1)
        self.select_tab(new_idx)

    def _tab_display_label(self, idx: int, entry: dict) -> str:
        raw_title = self._term_title(entry["term"])
        cwd_short = shorten_path(entry.get("cwd", ""))
        folder = os.path.basename(entry.get("cwd", "").rstrip("/")) or cwd_short or "shell"
        if raw_title and raw_title.lower() not in ("tunnel", "tunnel — concourse", "terminal"):
            # Skip default "user@host:~/path" prompt titles so tabs stay concise & readable
            if ":" in raw_title and "@" in raw_title.split(":", 1)[0]:
                name = cwd_short if cwd_short else folder
            else:
                name = raw_title
        else:
            name = cwd_short if cwd_short else folder
        if len(name) > 26:
            name = "…" + name[-25:]
        return f"{idx + 1} · {name}"

    def _sync_tab_strip(self) -> None:
        show = self.force_tab_bar or len(self.tabs) > 1
        for child in self.tab_strip.get_children():
            self.tab_strip.remove(child)
        if not show:
            self.tab_strip.hide()
            return
        for idx, entry in enumerate(self.tabs):
            item = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=2)
            item.get_style_context().add_class("tabItemActive" if idx == self.active_idx else "tabItem")

            label_text = self._tab_display_label(idx, entry)
            sel_btn = Gtk.Button(label=label_text)
            sel_btn.get_style_context().add_class("tabLabel")
            sel_btn.set_relief(Gtk.ReliefStyle.NONE)
            sel_btn.set_can_focus(False)
            sel_btn.connect("enter-notify-event", self._on_hand_cursor)
            sel_btn.connect("clicked", lambda _b, i=idx: self.select_tab(i))
            item.pack_start(sel_btn, False, False, 0)

            cls_btn = Gtk.Button(label="×")
            cls_btn.get_style_context().add_class("tabClose")
            cls_btn.set_relief(Gtk.ReliefStyle.NONE)
            cls_btn.set_can_focus(False)
            cls_btn.connect("enter-notify-event", self._on_hand_cursor)
            cls_btn.connect("clicked", lambda _b, i=idx: self.close_tab(i))
            item.pack_start(cls_btn, False, False, 0)

            self.tab_strip.pack_start(item, False, False, 0)
            item.show_all()
        # Explicitly call show() because tab_strip has set_no_show_all(True)
        self.tab_strip.show()

    def _active_entry(self) -> dict | None:
        if 0 <= self.active_idx < len(self.tabs):
            return self.tabs[self.active_idx]
        return None

    def _active_term(self) -> Vte.Terminal | None:
        e = self._active_entry()
        return e["term"] if e else None

    def _term_cwd_uri(self, term: Vte.Terminal) -> str:
        try:
            return term.get_property("current-directory-uri") or ""
        except Exception:
            return ""

    def _term_title(self, term: Vte.Terminal) -> str:
        try:
            return (term.get_property("window-title") or "").strip()
        except Exception:
            return ""

    def _current_cwd(self) -> str:
        e = self._active_entry()
        if e:
            uri = self._term_cwd_uri(e["term"])
            if uri and uri.startswith("file://"):
                parsed = urllib.parse.urlparse(uri)
                path = urllib.parse.unquote(parsed.path)
                if os.path.isdir(path):
                    return path
            if os.path.isdir(e.get("cwd", "")):
                return e["cwd"]
        return str(Path.home())

    def _update_subtitle(self) -> None:
        e = self._active_entry()
        if not e:
            self.subtitle_lbl.set_text("")
            return
        cwd = self._current_cwd()
        short = shorten_path(cwd)
        raw_title = self._term_title(e["term"])
        if raw_title and raw_title.lower() not in ("tunnel", "tunnel — concourse", "terminal"):
            text = raw_title
            if text.lower().startswith("tunnel"):
                text = short
        else:
            text = short
        self.subtitle_lbl.set_text(text)

    def _focus_active_term(self) -> None:
        term = self._active_term()
        if term is not None:
            GLib.idle_add(lambda: (term.grab_focus(), False)[1])

    # ── Actions (exposed in drawer, shortcuts, header, context menu) ──────────

    def copy_selection(self) -> None:
        term = self._active_term()
        if term is not None:
            term.copy_clipboard_format(Vte.Format.TEXT)
            self._focus_active_term()

    def paste_clipboard(self) -> None:
        term = self._active_term()
        if term is not None:
            term.paste_clipboard()
            self._focus_active_term()

    def select_all(self) -> None:
        term = self._active_term()
        if term is not None:
            term.select_all()

    def clear_active(self) -> None:
        term = self._active_term()
        if term is not None:
            play_sound(self.theme, "tick")
            term.reset(True, True)
            term.feed_child(b"\x0c")
            self._focus_active_term()

    def reset_active(self) -> None:
        term = self._active_term()
        if term is not None:
            play_sound(self.theme, "tick")
            term.reset(True, True)
            self._focus_active_term()

    def cd_home(self) -> None:
        term = self._active_term()
        if term is not None:
            term.feed_child(b"cd ~\r")
            self._focus_active_term()

    def new_window(self) -> None:
        cwd = self._current_cwd()
        subprocess.Popen(
            [sys.executable, SELF_PY, cwd],
            stdin=subprocess.DEVNULL,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            start_new_session=True,
            close_fds=True,
        )

    def open_in_index(self) -> None:
        cwd = self._current_cwd()
        cmd = [LAUNCHER, "index", cwd] if os.path.isfile(LAUNCHER) else [sys.executable, str(METRO_ROOT / "apps" / "index" / "app.py"), cwd]
        subprocess.Popen(
            cmd,
            stdin=subprocess.DEVNULL,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            start_new_session=True,
            close_fds=True,
        )

    def adjust_font(self, delta: float) -> None:
        self.set_font_size(self.font_size + delta)

    def set_font_size(self, size: float) -> None:
        self.font_size = max(8.0, min(28.0, size))
        for entry in self.tabs:
            self._apply_term_font(entry["term"])
        self._focus_active_term()

    def toggle_tab_bar(self) -> None:
        self.force_tab_bar = not self.force_tab_bar
        self._sync_tab_strip()

    def show_about(self) -> None:
        ok, _ = self._shell_prompt(
            "tunnel",
            "version 0.2.0 · vte 2.91 — metro terminal emulator with truecolor, tabs, clipboard, and push drawer options.",
            [{"id": "ok", "label": "ok", "primary": True}],
        )
        if ok:
            return
        dlg = Gtk.Dialog(transient_for=self, modal=True)
        dlg.set_decorated(False)
        dlg.set_default_size(360, -1)
        area = dlg.get_content_area()
        area.set_border_width(0)

        card = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=12)
        card.set_name("aboutCard")
        card.set_margin_start(0)
        card.set_border_width(26)
        area.add(card)

        kicker = Gtk.Label(label="concourse suite")
        kicker.set_name("aboutKicker")
        kicker.set_halign(Gtk.Align.START)
        card.pack_start(kicker, False, False, 0)

        title = Gtk.Label(label="tunnel")
        title.set_name("aboutTitle")
        title.set_halign(Gtk.Align.START)
        card.pack_start(title, False, False, 0)

        ver = Gtk.Label(label="version 0.2.0 · vte 2.91")
        ver.set_name("aboutVer")
        ver.set_halign(Gtk.Align.START)
        card.pack_start(ver, False, False, 0)

        sep = Gtk.Separator(orientation=Gtk.Orientation.HORIZONTAL)
        sep.get_style_context().add_class("drawerSep")
        card.pack_start(sep, False, False, 4)

        desc = Gtk.Label(
            label="metro terminal emulator with full xterm-256color/truecolor support, tabs, clipboard, and push drawer options."
        )
        desc.set_name("aboutDesc")
        desc.set_line_wrap(True)
        desc.set_halign(Gtk.Align.START)
        desc.set_xalign(0.0)
        card.pack_start(desc, False, False, 0)

        btn_row = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL)
        btn_row.set_margin_top(10)
        ok_btn = Gtk.Button(label="close")
        ok_btn.get_style_context().add_class("headerPrimary")
        ok_btn.connect("enter-notify-event", self._on_hand_cursor)
        ok_btn.connect("clicked", lambda _b: dlg.response(Gtk.ResponseType.OK))
        btn_row.pack_end(ok_btn, False, False, 0)
        card.pack_start(btn_row, False, False, 0)

        dlg.show_all()
        dlg.run()
        dlg.destroy()
        self._focus_active_term()

    # ── Theme application & live settings watcher ─────────────────────────────

    def _apply_term_font(self, term: Vte.Terminal) -> None:
        desc = Pango.FontDescription.from_string(f"Noto Sans Mono {self.font_size:.1f}")
        term.set_font(desc)

    def _apply_term_theme(self, term: Vte.Terminal) -> None:
        pal_hex = PALETTE_DARK if self.theme.is_dark else PALETTE_LIGHT
        palette = [rgba(c) for c in pal_hex]
        fg = rgba("#eef4f1" if self.theme.is_dark else "#111111")
        bg = rgba(self.theme.bg)
        term.set_colors(fg, bg, palette)
        term.set_color_cursor(rgba(self.theme.accent))
        term.set_color_cursor_foreground(rgba(self.theme.bg))
        term.set_color_highlight(rgba(self.theme.accent))
        term.set_color_highlight_foreground(rgba("#ffffff"))
        self._apply_term_font(term)

    def apply_theme(self) -> None:
        css = self.theme.build_css()
        self.css_provider.load_from_data(css.encode("utf-8"))
        for entry in self.tabs:
            self._apply_term_theme(entry["term"])
        if self.drawer_open:
            self._rebuild_drawer_items()
        self._sync_tab_strip()

    def _watch_settings(self) -> None:
        try:
            gfile = Gio.File.new_for_path(str(CONFIG_PATH))
            self._monitor = gfile.monitor_file(Gio.FileMonitorFlags.NONE, None)
            self._monitor.connect("changed", self._on_settings_file_changed)
        except Exception:
            self._monitor = None

    def _on_settings_file_changed(self, _mon, _f, _of, event_type) -> None:
        if event_type in (
            Gio.FileMonitorEvent.CHANGED,
            Gio.FileMonitorEvent.CHANGES_DONE_HINT,
            Gio.FileMonitorEvent.CREATED,
        ):
            GLib.timeout_add(60, self._reload_theme)

    def _reload_theme(self) -> bool:
        self.theme.load()
        self.apply_theme()
        return False

    # ── Events: title drag/hold → Panorama, click → drawer, shortcuts ─────────

    def _on_hand_cursor(self, widget: Gtk.Widget, _event) -> bool:
        win = widget.get_window()
        if win is not None:
            cursor = Gdk.Cursor.new_from_name(widget.get_display(), "pointer")
            win.set_cursor(cursor)
        return False

    def _on_title_press(self, _widget, event) -> bool:
        if event.button != 1:
            return False
        self._press_pos = (event.x, event.y)
        self._hold_fired = False
        if self._squeeze_source:
            GLib.source_remove(self._squeeze_source)
        self._squeeze_source = GLib.timeout_add(260, self._fire_panorama_squeeze)
        return True

    def _on_title_motion(self, _widget, event) -> bool:
        if self._press_pos is None or self._hold_fired:
            return False
        dx = event.x - self._press_pos[0]
        dy = event.y - self._press_pos[1]
        if math.hypot(dx, dy) > 10.0:
            if self._squeeze_source:
                GLib.source_remove(self._squeeze_source)
                self._squeeze_source = 0
            self._hold_fired = True
            self._press_pos = None
            self._trigger_panorama()
            return True
        return False

    def _on_title_release(self, _widget, event) -> bool:
        if event.button != 1:
            return False
        if self._squeeze_source:
            GLib.source_remove(self._squeeze_source)
            self._squeeze_source = 0
        was_hold = self._hold_fired
        self._press_pos = None
        self._hold_fired = False
        if not was_hold:
            self.toggle_drawer()
        return True

    def _fire_panorama_squeeze(self) -> bool:
        self._squeeze_source = 0
        if self._hold_fired:
            return False
        self._hold_fired = True
        self._press_pos = None
        self.set_opacity(0.76)
        self._trigger_panorama()
        GLib.timeout_add(260, lambda: (self.set_opacity(1.0), False)[1])
        return False

    def _trigger_panorama(self) -> None:
        play_sound(self.theme, "plane")
        shell_dir = os.environ.get("CONCOURSE_SHELL")
        if not shell_dir:
            cand = METRO_ROOT / "concourse-niri" / "shell"
            cand = METRO_ROOT / "concourse-kwin" / "shell"
            shell_dir = str(cand if cand.is_dir() else METRO_ROOT / "shell")
        if shutil.which("quickshell"):
            subprocess.Popen(
                ["quickshell", "-p", shell_dir, "ipc", "call", "metro", "toggleTasks"],
                stdin=subprocess.DEVNULL,
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
                start_new_session=True,
                close_fds=True,
            )

    def _detect_context_target(self, term, event) -> tuple[str, str]:
        """Return ('url' | 'file' | 'dir' | '', target_string) for right-click smart context."""
        import re
        raw = ""
        try:
            if term.get_has_selection():
                term.copy_primary()
                cb = Gtk.Clipboard.get(Gdk.SELECTION_PRIMARY)
                raw = (cb.wait_for_text() or "").strip()
        except Exception:
            raw = ""
        if not raw:
            try:
                hit, _tag = term.hyperlink_check_event(event), None
                if hit:
                    raw = str(hit).strip()
            except Exception:
                pass
        if raw:
            # Trim surrounding quotes/punctuation
            cand = raw.strip("<>()[]{}\"'`,;")
            if re.match(r"^(https?|mailto|steam)://", cand, re.IGNORECASE):
                return ("url", cand)
            expanded = os.path.expanduser(cand)
            if not os.path.isabs(expanded):
                rel = os.path.join(self._current_cwd(), expanded)
                if os.path.exists(rel):
                    expanded = rel
            if os.path.isdir(expanded):
                return ("dir", expanded)
            if os.path.isfile(expanded):
                return ("file", expanded)
        return ("", "")

    def _on_term_button_press(self, term, event, _entry) -> bool:
        if event.button == 3:
            menu = Gtk.Menu()
            kind, target = self._detect_context_target(term, event)
            items = []
            if kind == "url":
                items.extend([
                    ("open link in browser", lambda u=target: subprocess.Popen(["xdg-open", u], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, start_new_session=True)),
                    ("copy link", lambda u=target: Gtk.Clipboard.get(Gdk.SELECTION_CLIPBOARD).set_text(u, -1)),
                    None,
                ])
            elif kind == "file":
                opener = str(METRO_ROOT / "concourse-kwin" / "bin" / "concourse-open.py")
                items.extend([
                    ("open file", lambda f=target, o=opener: subprocess.Popen(["python3", o, f], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, start_new_session=True)),
                    ("show folder in index", lambda f=target, o=opener: subprocess.Popen(["python3", o, os.path.dirname(f)], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, start_new_session=True)),
                    None,
                ])
            elif kind == "dir":
                opener = str(METRO_ROOT / "concourse-kwin" / "bin" / "concourse-open.py")
                items.extend([
                    ("open folder in index", lambda d=target, o=opener: subprocess.Popen(["python3", o, d], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, start_new_session=True)),
                    None,
                ])
            items.extend([
                ("copy", self.copy_selection),
                ("paste", self.paste_clipboard),
                ("select all", self.select_all),
                None,
                ("new tab", lambda: self.add_tab(self._current_cwd())),
                ("clear screen", self.clear_active),
                ("open cwd in index", self.open_in_index),
                None,
                ("options drawer", self.toggle_drawer),
            ])
            for it in items:
                if it is None:
                    menu.append(Gtk.SeparatorMenuItem())
                else:
                    label, cb = it
                    mi = Gtk.MenuItem(label=label)
                    mi.connect("activate", lambda _m, fn=cb: fn())
                    menu.append(mi)
            menu.show_all()
            menu.popup_at_pointer(event)
            return True
        return False

    def _on_term_title_changed(self, _term, entry) -> None:
        if entry is self._active_entry():
            self._update_subtitle()
        if self.force_tab_bar or len(self.tabs) > 1:
            self._sync_tab_strip()

    def _on_term_cwd_changed(self, term, entry) -> None:
        uri = self._term_cwd_uri(term)
        if uri and uri.startswith("file://"):
            path = urllib.parse.unquote(urllib.parse.urlparse(uri).path)
            if os.path.isdir(path):
                entry["cwd"] = path
        if entry is self._active_entry():
            self._update_subtitle()
        if self.force_tab_bar or len(self.tabs) > 1:
            self._sync_tab_strip()

    def _on_child_exited(self, _term, _status, entry) -> None:
        if entry in self.tabs:
            self.close_tab(self.tabs.index(entry), force=True)

    def _on_window_key(self, _widget, event) -> bool:
        state = event.state & Gtk.accelerator_get_default_mod_mask()
        ctrl = bool(state & Gdk.ModifierType.CONTROL_MASK)
        shift = bool(state & Gdk.ModifierType.SHIFT_MASK)
        kv = event.keyval

        if ctrl and shift:
            if kv in (Gdk.KEY_C, Gdk.KEY_c):
                self.copy_selection()
                return True
            if kv in (Gdk.KEY_V, Gdk.KEY_v):
                self.paste_clipboard()
                return True
            if kv in (Gdk.KEY_T, Gdk.KEY_t):
                self.add_tab(self._current_cwd())
                return True
            if kv in (Gdk.KEY_W, Gdk.KEY_w):
                self.close_tab(self.active_idx)
                return True
            if kv in (Gdk.KEY_N, Gdk.KEY_n):
                self.new_window()
                return True
            if kv in (Gdk.KEY_A, Gdk.KEY_a):
                self.select_all()
                return True
            if kv in (Gdk.KEY_K, Gdk.KEY_k):
                self.clear_active()
                return True
            if kv == Gdk.KEY_ISO_Left_Tab and len(self.tabs) > 1:
                self.select_tab((self.active_idx - 1) % len(self.tabs))
                return True
        if ctrl and not shift:
            if kv in (Gdk.KEY_plus, Gdk.KEY_equal):
                self.adjust_font(1.0)
                return True
            if kv in (Gdk.KEY_minus, Gdk.KEY_underscore):
                self.adjust_font(-1.0)
                return True
            if kv == Gdk.KEY_0:
                self.set_font_size(self.DEFAULT_FONT_SIZE)
                return True
            if kv == Gdk.KEY_Tab and len(self.tabs) > 1:
                self.select_tab((self.active_idx + 1) % len(self.tabs))
                return True
            if kv == Gdk.KEY_Right and self._current_suggestion:
                self._accept_suggestion()
                return True
        if shift and not ctrl and kv in (Gdk.KEY_Return, Gdk.KEY_KP_Enter):
            # Insert literal newline (ESC+CR) for shells & multiline CLIs without submitting!
            term = self._active_term()
            if term is not None:
                term.feed_child(b"\x1b\r")
                self._typed_prefix = ""
                self._update_suggestion()
                return True
        if ctrl and shift and kv in (Gdk.KEY_plus, Gdk.KEY_equal):
            self.adjust_font(1.0)
            return True
        if kv == Gdk.KEY_Escape and self.drawer_open:
            self.close_drawer()
            return True

        # Lightweight predictive history prefix tracker (never blocks VTE input!)
        if not ctrl and not (state & Gdk.ModifierType.MOD1_MASK):
            if kv in (Gdk.KEY_Return, Gdk.KEY_KP_Enter, Gdk.KEY_Escape):
                if self._typed_prefix.strip():
                    cmd = self._typed_prefix.strip()
                    if cmd not in self._history_cmds[:12]:
                        self._history_cmds.insert(0, cmd)
                self._typed_prefix = ""
                self._update_suggestion()
            elif kv == Gdk.KEY_BackSpace:
                self._typed_prefix = self._typed_prefix[:-1]
                self._update_suggestion()
            else:
                uni = Gdk.keyval_to_unicode(kv)
                if 32 <= uni <= 126:
                    self._typed_prefix += chr(uni)
                    self._update_suggestion()
        return False

    def _load_shell_history(self) -> list[str]:
        cmds: list[str] = []
        seen: set[str] = set()
        for rel in (".zsh_history", ".bash_history"):
            hp = Path.home() / rel
            if not hp.is_file():
                continue
            try:
                lines = hp.read_text(encoding="utf-8", errors="ignore").splitlines()[-500:]
                for raw in reversed(lines):
                    c = raw.split(";", 1)[1].strip() if (rel == ".zsh_history" and raw.startswith(":") and ";" in raw) else raw.strip()
                    if len(c) >= 3 and c not in seen and "\n" not in c:
                        seen.add(c)
                        cmds.append(c)
                    if len(cmds) >= 240:
                        break
            except OSError:
                continue
        return cmds

    def _update_suggestion(self) -> None:
        pref = self._typed_prefix
        if len(pref) < 2:
            self._current_suggestion = ""
            self.suggest_bar.hide()
            return
        match = next((c for c in self._history_cmds if c.startswith(pref) and c != pref), "")
        if not match:
            self._current_suggestion = ""
            self.suggest_bar.hide()
            return
        self._current_suggestion = match
        tail = match[len(pref):]
        escaped_pref = GLib.markup_escape_text(pref)
        escaped_tail = GLib.markup_escape_text(tail)
        self.suggest_lbl.set_markup(
            f"<span foreground='{self.theme.fg_muted}'>{escaped_pref}</span>"
            f"<span foreground='{self.theme.accent_text}'>{escaped_tail}</span>"
        )
        self.suggest_bar.show_all()

    def _accept_suggestion(self) -> bool:
        if not self._current_suggestion or not self._typed_prefix:
            return False
        tail = self._current_suggestion[len(self._typed_prefix):]
        term = self._active_term()
        if term is not None and tail:
            term.feed_child(tail.encode("utf-8"))
            self._typed_prefix = self._current_suggestion
            self._update_suggestion()
            return True
        return False

    def _on_window_state(self, _widget, event) -> bool:
        self._is_maximized = bool(event.new_window_state & Gdk.WindowState.MAXIMIZED)
        return False

    def _on_resize(self, _widget, alloc) -> None:
        self.subtitle_lbl.set_visible(alloc.width >= 540)

    def _on_minimize(self, _btn=None) -> None:
        if self._min_timer:
            GLib.source_remove(self._min_timer)
            self._min_timer = 0
            play_sound(self.theme, "toggle")
            if self._is_maximized:
                self.unmaximize()
                self._is_maximized = False
            else:
                self.maximize()
                self._is_maximized = True
            return
        self._min_timer = GLib.timeout_add(230, self._do_minimize)

    def _do_minimize(self) -> bool:
        self._min_timer = 0
        play_sound(self.theme, "toggle")
        if os.environ.get("NIRI_SOCKET") and shutil.which("niri"):
            subprocess.Popen(
                ["niri", "msg", "action", "move-window-to-workspace", "minimized", "--focus", "false"],
                stdin=subprocess.DEVNULL,
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
                start_new_session=True,
                close_fds=True,
            )
        else:
            self.iconify()
        return False

    def _active_jobs(self) -> list[str]:
        jobs: list[str] = []
        for entry in self.tabs:
            job = self._running_job_name(entry)
            if job:
                jobs.append(job)
        return jobs

    def _save_ui_state(self) -> None:
        try:
            w, h = self.get_size()
            cwds = [e.get("cwd", "") for e in self.tabs if os.path.isdir(e.get("cwd", ""))]
            update_app_state("tunnel", {
                "width": int(w),
                "height": int(h),
                "last_dir": self._current_cwd(),
                "tabs": cwds[:12],
                "active_tab": int(max(0, self.active_idx)),
            })
        except Exception:
            pass

    def _on_delete_event(self, _widget, _event) -> bool:
        jobs = self._active_jobs()
        if jobs and not self._confirm_close_jobs(jobs):
            return True  # veto close
        self._save_ui_state()
        return False

    def _on_close(self, _btn=None, *, force: bool = False) -> None:
        if not force:
            jobs = self._active_jobs()
            if jobs and not self._confirm_close_jobs(jobs):
                return
        self._save_ui_state()
        play_sound(self.theme, "toggle")
        self.destroy()

    def _on_destroy(self, _widget) -> None:
        Gtk.main_quit()


def main() -> int:
    GLib.set_prgname("concourse-tunnel")
    GLib.set_application_name("tunnel")
    cwd = sys.argv[1] if len(sys.argv) > 1 and os.path.isdir(sys.argv[1]) else None
    TunnelWindow(cwd)
    Gtk.main()
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
