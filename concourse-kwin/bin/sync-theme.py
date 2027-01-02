#!/usr/bin/env python3
"""
Concourse DE — Unified Global Theme Generator (`sync-theme.py`).
Reads ~/.config/concourse/settings.json (`accent_name`, `theme_mode`) and emits
exact matching flat Metro palettes (zero Breeze blue, 0px corners, 16-field Open Sans 400)
into:
  1. ~/.local/share/color-schemes/ConcourseMetro.colors
  2. ~/.config/concourse-kwin/kdeglobals  (isolated from regular KDE Plasma!)
  3. ~/.config/concourse-kwin/gtk-3.0/gtk.css & gtk-4.0/gtk.css & settings.ini
  4. Firefox userChrome.css / userContent.css (via sync-firefox-theme.py)
  5. Live KWin reconfigure (if running)
"""
from __future__ import annotations

import configparser
import json
import subprocess
import sys
from pathlib import Path

ACCENTS = {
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

SETTINGS_PATH = Path.home() / ".config" / "concourse" / "settings.json"
KWIN_CFG_HOME = Path.home() / ".config" / "concourse-kwin"
COLOR_SCHEME_PATH = Path.home() / ".local" / "share" / "color-schemes" / "ConcourseMetro.colors"
SCRIPT_DIR = Path(__file__).resolve().parent


def _hex_to_rgb(h: str) -> tuple[int, int, int]:
    s = h.lstrip("#")
    return (int(s[0:2], 16), int(s[2:4], 16), int(s[4:6], 16))


def _rgb_str(h: str) -> str:
    r, g, b = _hex_to_rgb(h)
    return f"{r},{g},{b}"


def _accent_fg(h: str) -> str:
    r, g, b = _hex_to_rgb(h)
    return "#000000" if (0.299 * r + 0.587 * g + 0.114 * b) > 132 else "#ffffff"


def _write_kde_colors(accent: str, is_dark: bool) -> None:
    acc_fg = _accent_fg(accent)
    bg_win = "#161616" if is_dark else "#e6e6e6"
    bg_view = "#111111" if is_dark else "#f4f4f4"
    bg_btn = "#2a2a2a" if is_dark else "#d6d6d6"
    bg_alt = "#1c1c1c" if is_dark else "#dcdcdc"
    fg = "#f2f2f2" if is_dark else "#111111"
    fg_dim = "#9a9a9a" if is_dark else "#555555"
    border = "#333333" if is_dark else "#c0c0c0"

    content = f"""[ColorEffects:Disabled]
Color={_rgb_str(border)}
ColorAmount=0
ColorEffect=0
ContrastAmount=0.65
ContrastEffect=1
IntensityAmount=0.1
IntensityEffect=2

[ColorEffects:Inactive]
ChangeSelectionColor=true
Color={_rgb_str(bg_alt)}
ColorAmount=0.025
ColorEffect=2
ContrastAmount=0.1
ContrastEffect=2
Enable=false
IntensityAmount=0
IntensityEffect=0

[Colors:Button]
BackgroundAlternate={_rgb_str(bg_alt)}
BackgroundNormal={_rgb_str(bg_btn)}
DecorationFocus={_rgb_str(accent)}
DecorationHover={_rgb_str(accent)}
ForegroundActive={_rgb_str(accent)}
ForegroundInactive={_rgb_str(fg_dim)}
ForegroundLink={_rgb_str(accent)}
ForegroundNegative=229,20,0
ForegroundNeutral=240,163,10
ForegroundNormal={_rgb_str(fg)}
ForegroundPositive=140,191,38
ForegroundVisited={_rgb_str(fg_dim)}

[Colors:Selection]
BackgroundAlternate={_rgb_str(accent)}
BackgroundNormal={_rgb_str(accent)}
DecorationFocus={_rgb_str(accent)}
DecorationHover={_rgb_str(accent)}
ForegroundActive={_rgb_str(acc_fg)}
ForegroundInactive={_rgb_str(acc_fg)}
ForegroundLink={_rgb_str(acc_fg)}
ForegroundNegative=229,20,0
ForegroundNeutral=240,163,10
ForegroundNormal={_rgb_str(acc_fg)}
ForegroundPositive=140,191,38
ForegroundVisited={_rgb_str(acc_fg)}

[Colors:Tooltip]
BackgroundAlternate={_rgb_str(bg_alt)}
BackgroundNormal={_rgb_str(bg_win)}
DecorationFocus={_rgb_str(accent)}
DecorationHover={_rgb_str(accent)}
ForegroundNormal={_rgb_str(fg)}

[Colors:View]
BackgroundAlternate={_rgb_str(bg_alt)}
BackgroundNormal={_rgb_str(bg_view)}
DecorationFocus={_rgb_str(accent)}
DecorationHover={_rgb_str(accent)}
ForegroundActive={_rgb_str(accent)}
ForegroundInactive={_rgb_str(fg_dim)}
ForegroundLink={_rgb_str(accent)}
ForegroundNegative=229,20,0
ForegroundNeutral=240,163,10
ForegroundNormal={_rgb_str(fg)}
ForegroundPositive=140,191,38
ForegroundVisited={_rgb_str(fg_dim)}

[Colors:Window]
BackgroundAlternate={_rgb_str(bg_alt)}
BackgroundNormal={_rgb_str(bg_win)}
DecorationFocus={_rgb_str(accent)}
DecorationHover={_rgb_str(accent)}
ForegroundActive={_rgb_str(accent)}
ForegroundInactive={_rgb_str(fg_dim)}
ForegroundLink={_rgb_str(accent)}
ForegroundNegative=229,20,0
ForegroundNeutral=240,163,10
ForegroundNormal={_rgb_str(fg)}
ForegroundPositive=140,191,38
ForegroundVisited={_rgb_str(fg_dim)}

[General]
ColorScheme=ConcourseMetro
Name=Concourse Metro
shadeSortColumn=true

[WM]
activeBackground={_rgb_str(bg_win)}
activeBlend={_rgb_str(fg)}
activeForeground={_rgb_str(fg)}
inactiveBackground={_rgb_str(bg_view)}
inactiveBlend={_rgb_str(fg_dim)}
inactiveForeground={_rgb_str(fg_dim)}
"""
    COLOR_SCHEME_PATH.parent.mkdir(parents=True, exist_ok=True)
    COLOR_SCHEME_PATH.write_text(content, encoding="utf-8")

    # Patch isolated ~/.config/concourse-kwin/kdeglobals (preserving non-color keys!)
    kdeglobals = KWIN_CFG_HOME / "kdeglobals"
    KWIN_CFG_HOME.mkdir(parents=True, exist_ok=True)
    cp = configparser.ConfigParser(interpolation=None)
    cp.optionxform = str
    if kdeglobals.is_file():
        try:
            cp.read(kdeglobals, encoding="utf-8")
        except Exception:
            pass
    colors_cp = configparser.ConfigParser(interpolation=None)
    colors_cp.optionxform = str
    colors_cp.read_string(content)
    for sec in ("Colors:Button", "Colors:Selection", "Colors:Tooltip", "Colors:View", "Colors:Window", "WM"):
        cp.remove_section(sec)
        cp.add_section(sec)
        for k, v in colors_cp.items(sec):
            cp.set(sec, k, v)
    cp.setdefault("General", {})
    cp.set("General", "ColorScheme", "ConcourseMetro")
    cp.set("General", "Name", "Concourse Metro")
    cp.set("General", "font", "Open Sans,10,-1,5,400,0,0,0,0,0,0,0,0,0,0,1")
    cp.set("General", "fixed", "Noto Sans Mono,10,-1,5,400,0,0,0,0,0,0,0,0,0,0,1")
    cp.set("General", "menuFont", "Open Sans,10,-1,5,400,0,0,0,0,0,0,0,0,0,0,1")
    cp.set("General", "toolBarFont", "Open Sans,10,-1,5,400,0,0,0,0,0,0,0,0,0,0,1")
    cp.set("General", "smallestReadableFont", "Open Sans,8,-1,5,400,0,0,0,0,0,0,0,0,0,0,1")
    cp.setdefault("KDE", {})
    cp.set("KDE", "widgetStyle", "Fusion")
    with kdeglobals.open("w", encoding="utf-8") as fh:
        cp.write(fh, space_around_delimiters=False)


def _write_gtk_theme(accent: str, is_dark: bool) -> None:
    acc_fg = _accent_fg(accent)
    bg = "#161616" if is_dark else "#e6e6e6"
    view = "#111111" if is_dark else "#f4f4f4"
    btn = "#2a2a2a" if is_dark else "#d6d6d6"
    fg = "#f2f2f2" if is_dark else "#111111"
    border = "#333333" if is_dark else "#c0c0c0"

    css = f"""/* Auto-generated by concourse-kwin/bin/sync-theme.py — flat Metro GTK theme */
* {{
    border-radius: 0px;
    font-family: "Open Sans", system-ui, sans-serif;
}}
window, dialog, .background {{
    background-color: {bg};
    color: {fg};
}}
entry, textview, list, treeview {{
    background-color: {view};
    color: {fg};
    border: 1px solid {border};
}}
entry:focus {{
    border-color: {accent};
}}
button {{
    background-color: {btn};
    color: {fg};
    border: 1px solid {border};
    box-shadow: none;
}}
button:hover {{
    border-color: {accent};
}}
button.suggested-action, selection, row:selected, menuitem:hover {{
    background-color: {accent};
    color: {acc_fg};
    border-color: {accent};
}}
"""
    ini = f"""[Settings]
gtk-application-prefer-dark-theme={'1' if is_dark else '0'}
gtk-font-name=Open Sans 10
gtk-enable-animations=1
"""
    for sub in ("gtk-3.0", "gtk-4.0"):
        d = KWIN_CFG_HOME / sub
        d.mkdir(parents=True, exist_ok=True)
        (d / "gtk.css").write_text(css, encoding="utf-8")
        (d / "settings.ini").write_text(ini, encoding="utf-8")


def _write_kwin_decoration(accent: str, is_dark: bool) -> None:
    import re
    bg_elev = "#161616" if is_dark else "#e6e6e6"
    bg_hover = "#262626" if is_dark else "#d6d6d6"
    fg_act = "#f2f2f2" if is_dark else "#111111"
    fg_inact = "#888888" if is_dark else "#666666"
    b_act = "#333333" if is_dark else "#c0c0c0"
    b_inact = "#222222" if is_dark else "#d4d4d4"
    dec_path = Path.home() / ".local" / "share" / "kwin" / "decorations" / "kwin4_decoration_qml_concourse" / "contents" / "ui" / "main.qml"
    if not dec_path.is_file():
        return
    txt = dec_path.read_text(encoding="utf-8")
    repls = {
        "accentColor": accent,
        "bgElev": bg_elev,
        "bgHover": bg_hover,
        "fgActive": fg_act,
        "fgInactive": fg_inact,
        "borderActive": b_act,
        "borderInactive": b_inact,
    }
    for prop, val in repls.items():
        txt = re.sub(
            rf'(readonly property color {prop}:\s*)"#[0-9a-fA-F]{{6}}"',
            rf'\1"{val}"',
            txt,
        )
    dec_path.write_text(txt, encoding="utf-8")


def sync_all() -> None:
    cfg = {}
    if SETTINGS_PATH.is_file():
        try:
            cfg = json.loads(SETTINGS_PATH.read_text(encoding="utf-8"))
        except Exception:
            cfg = {}
    accent_name = str(cfg.get("accent_name", "lime"))
    accent = ACCENTS.get(accent_name, "#8cbf26")
    is_dark = str(cfg.get("theme_mode", "dark")) != "light"

    _write_kde_colors(accent, is_dark)
    _write_gtk_theme(accent, is_dark)
    _write_kwin_decoration(accent, is_dark)

    ff_sync = SCRIPT_DIR / "sync-firefox-theme.py"
    if ff_sync.is_file():
        subprocess.run([sys.executable, str(ff_sync)], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)

    # Notify running KWin to reload colors/borders live
    subprocess.Popen(
        ["qdbus-qt6", "org.kde.KWin", "/KWin", "reconfigure"],
        stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, start_new_session=True,
    )
    print(f"synced ConcourseMetro global theme: accent={accent_name} ({accent}) mode={'dark' if is_dark else 'light'}")


if __name__ == "__main__":
    sync_all()
