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


def _write_qtquickcontrols2_conf(accent: str, is_dark: bool) -> None:
    """Write isolated Qt Quick Controls 2 config for Concourse-only portal-kde.
    Never touches ~/.config/qtquickcontrols2.conf (Plasma untouched!).
    """
    bg = "#0c0c0c" if is_dark else "#f2f2f2"
    fg = "#f2f2f2" if is_dark else "#111111"
    conf = f"""[Controls]
Style=org.kde.desktop

[Universal]
Theme={'Dark' if is_dark else 'Light'}
Accent={accent}
Background={bg}
Foreground={fg}
"""
    KWIN_CFG_HOME.mkdir(parents=True, exist_ok=True)
    (KWIN_CFG_HOME / "qtquickcontrols2.conf").write_text(conf, encoding="utf-8")


def _kv_map_hex(raw: str, accent: str, is_dark: bool) -> str:
    """Map any 3/6-digit hex color from KvFlat.svg onto flat Concourse Metro tokens."""
    s = raw.lstrip("#").lower()
    if len(s) == 3:
        s = "".join(c * 2 for c in s)
    if len(s) != 6:
        return raw
    try:
        r, g, b = int(s[0:2], 16), int(s[2:4], 16), int(s[4:6], 16)
    except ValueError:
        return raw
    spread = max(r, g, b) - min(r, g, b)
    if spread >= 24:
        return accent
    lum = (0.299 * r + 0.587 * g + 0.114 * b) / 255.0
    if is_dark:
        if lum < 0.14:
            return "#0c0c0c"  # bg
        if lum < 0.24:
            return "#161616"  # surface
        if lum < 0.36:
            return "#2a2a2a"  # button
        if lum < 0.50:
            return "#333333"  # border
        if lum < 0.72:
            return "#9a9a9a"  # dim
        return "#f2f2f2"      # fg
    else:
        if lum < 0.14:
            return "#111111"
        if lum < 0.24:
            return "#555555"
        if lum < 0.36:
            return "#c0c0c0"
        if lum < 0.50:
            return "#d6d6d6"
        if lum < 0.72:
            return "#e6e6e6"
        return "#f2f2f2"


def _write_kvantum_theme(accent: str, is_dark: bool) -> None:
    """Generate a complete, flat 0px Metro Kvantum theme in ~/.config/Kvantum/ConcourseMetro/.
    Derived from /usr/share/Kvantum/KvFlat/ so all 662 SVG element IDs & 41 config sections
    exist (preventing Kvantum's glossy Oxygen built-in fallback), with all gradients flattened,
    all corners zeroed, and all colors mapped to Concourse design tokens.
    """
    import re

    acc_fg = _accent_fg(accent)
    bg = "#0c0c0c" if is_dark else "#f2f2f2"
    surface = "#161616" if is_dark else "#e6e6e6"
    btn = "#2a2a2a" if is_dark else "#d6d6d6"
    border = "#333333" if is_dark else "#c0c0c0"
    fg = "#f2f2f2" if is_dark else "#111111"
    dim = "#9a9a9a" if is_dark else "#555555"

    kdir = Path.home() / ".config" / "Kvantum"
    tdir = kdir / "ConcourseMetro"
    tdir.mkdir(parents=True, exist_ok=True)

    base_dir = Path("/usr/share/Kvantum/KvFlat")
    base_svg = base_dir / "KvFlat.svg"
    base_cfg = base_dir / "KvFlat.kvconfig"

    if not base_svg.is_file() or not base_cfg.is_file():
        raise FileNotFoundError(f"Missing Kvantum KvFlat base theme at {base_dir}")

    # 1) Transform KvFlat.svg: remap colors, flatten all gradients, zero all rx/ry radii.
    svg = base_svg.read_text(encoding="utf-8")

    # Zero out all non-zero rounded corners (rx / ry XML attrs)
    svg = re.sub(r'(\br[xy]=")[^"]*(")', r'\g<1>0\2', svg)

    # Remap every 3- or 6-digit hex color token (preserving URLs / IDs)
    svg = re.sub(
        r'#[0-9a-fA-F]{6}(?![0-9a-fA-F])|#[0-9a-fA-F]{3}(?![0-9a-fA-F])',
        lambda m: _kv_map_hex(m.group(0), accent, is_dark),
        svg,
    )

    # Flatten every multi-stop <linearGradient>/<radialGradient> to a single solid color
    def _flatten_grad(match: re.Match) -> str:
        block = match.group(0)
        stops = re.findall(r'stop-color:(#[0-9a-fA-F]{6})', block)
        if len(set(stops)) <= 1:
            return block
        # Prefer accent if present; otherwise pick the darkest surface/neutral stop (no gloss!)
        chosen = accent if accent.lower() in [s.lower() for s in stops] else stops[-1]
        return re.sub(r'stop-color:#[0-9a-fA-F]{6}', f'stop-color:{chosen}', block)

    svg = re.sub(r'<(linearGradient|radialGradient)\b[^>]*>.*?</\1>', _flatten_grad, svg, flags=re.S)

    # Explicitly ensure crisp flat Metro active/selected fills & neutral button/lineedit base
    svg = re.sub(
        r'(<path[^>]*id="button-pressed"[^>]*style=")[^"]*(")',
        rf'\g<1>fill:{surface};fill-rule:evenodd\2',
        svg,
    )
    svg = re.sub(
        r'(<path[^>]*id="button-focused"[^>]*style=")[^"]*(")',
        rf'\g<1>fill:{surface};fill-rule:evenodd\2',
        svg,
    )
    svg = re.sub(
        r'(<path[^>]*id="button-normal"[^>]*style=")[^"]*(")',
        rf'\g<1>fill:{btn};fill-rule:evenodd\2',
        svg,
    )
    svg = re.sub(
        r'(<path[^>]*id="button-toggled"[^>]*style=")[^"]*(")',
        rf'\g<1>fill:{accent};fill-rule:evenodd\2',
        svg,
    )
    svg = re.sub(
        r'(<rect[^>]*id="tab-toggled"[^/>]*?)(/?)>',
        lambda m: (
            re.sub(r'style="[^"]*"', f'style="fill:{accent}"', m.group(1))
            if 'style="' in m.group(1)
            else m.group(1) + f' style="fill:{accent}"'
        ) + m.group(2) + '>',
        svg,
    )
    svg = re.sub(
        r'(<path[^>]*id="itemview-toggled"[^>]*style=")[^"]*(")',
        rf'\g<1>fill:{accent}\2',
        svg,
    )

    # 2) Transform KvFlat.kvconfig: exact Concourse tokens, zero shadows/animations/bold/cyan
    cfg_lines = base_cfg.read_text(encoding="utf-8").splitlines()
    general_overrides = {
        "author": "Concourse DE",
        "comment": "Flat 0px Metro Kvantum theme (generated from KvFlat by sync-theme.py)",
        "composite": "false",
        "menu_shadow_depth": "0",
        "tooltip_shadow_depth": "0",
        "blurring": "false",
        "popup_blurring": "false",
        "animate_states": "false",
        "button_contents_shift": "false",
        "scroll_width": "10",
        "scroll_arrows": "false",
        "transient_scrollbar": "false",
        "transient_groove": "false",
        "slider_width": "4",
        "slider_handle_width": "8",
        "slider_handle_length": "20",
        "progressbar_thickness": "4",
        "shadowless_popup": "true",
        "no_inactiveness": "true",
        "no_window_pattern": "true",
        "respect_DE": "false",
        "left_tabs": "false",
        "attach_active_tab": "false",
        "combo_as_lineedit": "true",
        "inline_spin_indicators": "true",
    }
    color_overrides = {
        "window.color": bg,
        "base.color": bg,
        "alt.base.color": surface,
        "button.color": btn,
        "light.color": border,
        "mid.light.color": border,
        "dark.color": bg,
        "mid.color": border,
        "highlight.color": accent,
        "inactive.highlight.color": accent,
        "text.color": fg,
        "window.text.color": fg,
        "button.text.color": fg,
        "disabled.text.color": dim,
        "tooltip.text.color": fg,
        "highlight.text.color": acc_fg,
        "link.color": accent,
        "link.visited.color": dim,
        "progress.indicator.text.color": acc_fg,
    }
    accent_fg_sections = {"MenuItem", "MenuBarItem", "Tab", "ItemView", "Progressbar", "PanelButtonCommand"}

    out: list[str] = []
    sec = ""
    seen_general: set[str] = set()
    seen_colors: set[str] = set()

    def _flush_missing(cur: str) -> None:
        if cur == "%General":
            for k, v in general_overrides.items():
                if k not in seen_general:
                    out.append(f"{k}={v}")
        elif cur == "GeneralColors":
            for k, v in color_overrides.items():
                if k not in seen_colors:
                    out.append(f"{k}={v}")

    for line in cfg_lines:
        stripped = line.strip()
        if stripped.startswith("[") and stripped.endswith("]"):
            _flush_missing(sec)
            sec = stripped[1:-1]
            out.append(line)
            continue
        if "=" in line and not stripped.startswith("#"):
            k, v = line.split("=", 1)
            key = k.strip()
            if sec == "%General" and key in general_overrides:
                seen_general.add(key)
                out.append(f"{key}={general_overrides[key]}")
                continue
            if sec == "GeneralColors" and key in color_overrides:
                seen_colors.add(key)
                out.append(f"{key}={color_overrides[key]}")
                continue
            if key == "text.bold":
                out.append("text.bold=false")
                continue
            if key == "text.italic":
                out.append("text.italic=false")
                continue
            if key == "text.shadow":
                out.append("text.shadow=0")
                continue
            if key == "text.focus.color":
                out.append(f"text.focus.color={acc_fg if sec in ('MenuItem', 'MenuBarItem', 'ItemView') else fg}")
                continue
            if key in ("text.press.color", "text.toggle.color") and sec in accent_fg_sections:
                out.append(f"{key}={acc_fg}")
                continue
            if key == "text.normal.color" and v.strip().lower() in ("white", "black"):
                out.append(f"text.normal.color={fg}")
                continue
            if key == "respect_darkness":
                out.append("respect_darkness=true")
                continue
            if key == "tint_on_mouseover":
                out.append("tint_on_mouseover=0")
                continue
        out.append(line)
    _flush_missing(sec)

    (tdir / "ConcourseMetro.kvconfig").write_text("\n".join(out) + "\n", encoding="utf-8")
    (tdir / "ConcourseMetro.svg").write_text(svg, encoding="utf-8")
    (kdir / "kvantum.kvconfig").write_text("[General]\ntheme=ConcourseMetro\n", encoding="utf-8")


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
    _write_qtquickcontrols2_conf(accent, is_dark)
    _write_kvantum_theme(accent, is_dark)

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
