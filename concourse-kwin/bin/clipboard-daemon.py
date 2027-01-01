#!/usr/bin/env python3
"""Lightweight Wayland clipboard history daemon for Concourse DE.

Watches `wl-paste --type text --watch` (zero polling CPU) and appends unique
text snippets (max 40) to ~/.config/concourse/clipboard-history.json so
Global Search (`> clip` or Meta+V) can search and re-copy anything instantly.
"""

from __future__ import annotations

import json
import os
import shutil
import subprocess
import sys
from pathlib import Path

HISTORY_PATH = Path.home() / ".config" / "concourse" / "clipboard-history.json"
MAX_ITEMS = 40
MAX_LEN = 2000


def record_item(text: str) -> None:
    cleaned = text.replace("\r\n", "\n").strip()
    if not cleaned or len(cleaned) < 2:
        return
    if len(cleaned) > MAX_LEN:
        cleaned = cleaned[:MAX_LEN]
    try:
        HISTORY_PATH.parent.mkdir(parents=True, exist_ok=True)
        existing: list[str] = []
        if HISTORY_PATH.exists():
            data = json.loads(HISTORY_PATH.read_text(encoding="utf-8"))
            if isinstance(data, list):
                existing = [str(x) for x in data]
        items = [cleaned] + [x for x in existing if x != cleaned]
        HISTORY_PATH.write_text(json.dumps(items[:MAX_ITEMS], indent=2), encoding="utf-8")
    except Exception:
        pass


def main() -> int:
    # Mode used internally by `wl-paste --watch` callback
    if len(sys.argv) >= 2 and sys.argv[1] == "--record":
        data = sys.stdin.read()
        record_item(data)
        return 0

    if not shutil.which("wl-paste"):
        return 0

    # Snapshot current clipboard once on startup
    try:
        cur = subprocess.check_output(
            ["wl-paste", "--type", "text", "--no-newline"],
            text=True, stderr=subprocess.DEVNULL, timeout=1.5,
        )
        record_item(cur)
    except Exception:
        pass

    self_path = str(Path(__file__).resolve())
    try:
        proc = subprocess.Popen(
            ["wl-paste", "--type", "text", "--watch", sys.executable, self_path, "--record"],
            stdin=subprocess.DEVNULL,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
        )
        return proc.wait()
    except KeyboardInterrupt:
        return 0


if __name__ == "__main__":
    raise SystemExit(main())
