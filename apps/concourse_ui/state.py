"""Persistent per-app UI state stored atomically in ~/.config/concourse/app-state.json.

Pure standard library so both PyQt6 apps and GTK3 Tunnel can share it.
"""

from __future__ import annotations

import json
import os
from pathlib import Path
from typing import Any

STATE_PATH = Path.home() / ".config" / "concourse" / "app-state.json"


def _load_all(path: Path = STATE_PATH) -> dict[str, Any]:
    try:
        if path.is_file():
            raw = json.loads(path.read_text(encoding="utf-8"))
            if isinstance(raw, dict):
                return raw
    except Exception:
        pass
    return {}


def _save_all(data: dict[str, Any], path: Path = STATE_PATH) -> None:
    try:
        path.parent.mkdir(parents=True, exist_ok=True)
        tmp = path.with_suffix(".tmp")
        tmp.write_text(json.dumps(data, indent=2), encoding="utf-8")
        os.replace(tmp, path)
    except OSError:
        pass


def get_app_state(app_name: str, path: Path = STATE_PATH) -> dict[str, Any]:
    val = _load_all(path).get(app_name)
    return dict(val) if isinstance(val, dict) else {}


def update_app_state(app_name: str, patch: dict[str, Any], path: Path = STATE_PATH) -> None:
    data = _load_all(path)
    cur = data.get(app_name)
    merged = dict(cur) if isinstance(cur, dict) else {}
    merged.update(patch)
    data[app_name] = merged
    _save_all(data, path)


def get_window_size(
    app_name: str,
    default_w: int,
    default_h: int,
    *,
    min_w: int = 420,
    min_h: int = 320,
    path: Path = STATE_PATH,
) -> tuple[int, int]:
    st = get_app_state(app_name, path)
    try:
        w = int(st.get("width", default_w))
        h = int(st.get("height", default_h))
        return (max(min_w, min(3840, w)), max(min_h, min(2160, h)))
    except (TypeError, ValueError):
        return (default_w, default_h)


def save_window_size(app_name: str, width: int, height: int, path: Path = STATE_PATH) -> None:
    if width >= 300 and height >= 200:
        update_app_state(app_name, {"width": int(width), "height": int(height)}, path)
