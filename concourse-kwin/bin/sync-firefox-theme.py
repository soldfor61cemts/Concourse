#!/usr/bin/env python3
"""
Syncs Concourse's current accent color and dark/light mode from
~/.config/concourse/settings.json into the active Firefox profile's
chrome/userChrome.css and chrome/userContent.css (with templates in themes/firefox/).
"""
import configparser
import json
import re
from pathlib import Path

ACCENTS = {
    "lime": "#8cbf26",
    "emerald": "#008a00",
    "cyan": "#1ba1e2",
    "teal": "#00aba9",
    "violet": "#6a00ff",
    "magenta": "#d80073",
    "crimson": "#e51400",
    "amber": "#f0a30a",
    "cobalt": "#0050ef",
    "steel": "#647687",
}

REPO_ROOT = Path(__file__).resolve().parent.parent.parent
TPL_DIR = REPO_ROOT / "themes" / "firefox"


def _accent_fg(hex_color: str) -> str:
    h = hex_color.lstrip("#")
    if len(h) != 6:
        return "#ffffff"
    r, g, b = int(h[0:2], 16), int(h[2:4], 16), int(h[4:6], 16)
    return "#000000" if (0.299 * r + 0.587 * g + 0.114 * b) > 132 else "#ffffff"


def _find_firefox_profiles() -> list[Path]:
    found = []
    for base in (Path.home() / ".config" / "mozilla" / "firefox", Path.home() / ".mozilla" / "firefox"):
        ini = base / "profiles.ini"
        if not ini.is_file():
            continue
        cp = configparser.ConfigParser()
        try:
            cp.read(ini)
        except Exception:
            continue
        for sec in cp.sections():
            if sec.startswith("Profile") and cp.has_option(sec, "Path"):
                p = base / cp.get(sec, "Path")
                if p.is_dir() and p not in found:
                    found.append(p)
    return found


def sync_firefox_theme(accent_hex: str | None = None, theme_mode: str | None = None) -> list[str]:
    cfg_p = Path.home() / ".config" / "concourse" / "settings.json"
    if cfg_p.is_file():
        try:
            cfg = json.loads(cfg_p.read_text(encoding="utf-8"))
        except Exception:
            cfg = {}
    else:
        cfg = {}

    if not accent_hex:
        accent_hex = ACCENTS.get(str(cfg.get("accent_name", "lime")), "#8cbf26")
    if not theme_mode:
        theme_mode = str(cfg.get("theme_mode", "dark"))

    is_dark = theme_mode != "light"
    bg = "#0c0c0c" if is_dark else "#f2f2f2"
    elev = "#161616" if is_dark else "#e6e6e6"
    border = "#333333" if is_dark else "#c8c8c8"
    fg = "#f2f2f2" if is_dark else "#111111"
    dim = "#9a9a9a" if is_dark else "#555555"
    accent_fg = _accent_fg(accent_hex)

    def _patch(text: str) -> str:
        text = re.sub(r"--concourse-accent:\s*#[0-9a-fA-F]{6};", f"--concourse-accent: {accent_hex};", text)
        text = re.sub(r"--concourse-accent-fg:\s*#[0-9a-fA-F]{6};", f"--concourse-accent-fg: {accent_fg};", text)
        text = re.sub(r"--concourse-bg:\s*#[0-9a-fA-F]{6};", f"--concourse-bg: {bg};", text)
        text = re.sub(r"--concourse-elev:\s*#[0-9a-fA-F]{6};", f"--concourse-elev: {elev};", text)
        text = re.sub(r"--concourse-border:\s*#[0-9a-fA-F]{6};", f"--concourse-border: {border};", text)
        text = re.sub(r"--concourse-fg:\s*#[0-9a-fA-F]{6};", f"--concourse-fg: {fg};", text)
        text = re.sub(r"--concourse-dim:\s*#[0-9a-fA-F]{6};", f"--concourse-dim: {dim};", text)
        text = re.sub(r"--newtab-background-color:\s*#[0-9a-fA-F]{6}\s*!important;", f"--newtab-background-color: {bg} !important;", text)
        text = re.sub(r"--newtab-background-color-secondary:\s*#[0-9a-fA-F]{6}\s*!important;", f"--newtab-background-color-secondary: {elev} !important;", text)
        text = re.sub(r"--newtab-text-primary-color:\s*#[0-9a-fA-F]{6}\s*!important;", f"--newtab-text-primary-color: {fg} !important;", text)
        text = re.sub(r"--newtab-text-secondary-color:\s*#[0-9a-fA-F]{6}\s*!important;", f"--newtab-text-secondary-color: {dim} !important;", text)
        text = re.sub(r"--newtab-border-color:\s*#[0-9a-fA-F]{6}\s*!important;", f"--newtab-border-color: {border} !important;", text)
        text = re.sub(r"--newtab-wallpaper-color:\s*#[0-9a-fA-F]{6}\s*!important;", f"--newtab-wallpaper-color: {bg} !important;", text)
        # Ensure readable foreground on accent buttons inside userChrome
        text = text.replace("color: #000000 !important;\n  font-weight: 500", f"color: {accent_fg} !important;\n    font-weight: 500")
        text = re.sub(r"(--concourse-accent\)\s*!important;\s*color:\s*)#[0-9a-fA-F]{6}", rf"\g<1>{accent_fg}", text)
        return text

    updated = []
    for prof in _find_firefox_profiles():
        cdir = prof / "chrome"
        cdir.mkdir(parents=True, exist_ok=True)
        for fname in ("userChrome.css", "userContent.css"):
            src = TPL_DIR / fname
            if src.is_file():
                dst = cdir / fname
                dst.write_text(_patch(src.read_text(encoding="utf-8")), encoding="utf-8")
                updated.append(str(dst))
    return updated


if __name__ == "__main__":
    paths = sync_firefox_theme()
    for p in paths:
        print("synced:", p)
