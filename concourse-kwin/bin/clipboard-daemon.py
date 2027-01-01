#!/usr/bin/env python3
"""Lightweight Wayland clipboard history daemon for Concourse DE.

Watches `wl-paste --type text --watch` (zero polling CPU) and stores up to
40 unique exact text entries in ~/.config/concourse/clipboard-history.json
(owner-only 0600 permissions).
- Preserves copied text verbatim (no strip, no newline rewriting, no silent truncation).
- Skips oversized entries (> 100 KB UTF-8).
- Skips entries flagged as secrets by password managers
  (e.g. `x-kde-passwordManagerHint=secret`, `application/x-keepassxc-secret`, `x-gnome-password`).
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
MAX_BYTES = 100 * 1024

SECRET_MIME_TYPES = {
    "application/x-keepassxc-secret",
    "x-gnome-password",
}


def is_secret_clipboard() -> bool:
    """Return True if the current Wayland selection is marked secret by a password manager."""
    if not shutil.which("wl-paste"):
        return False
    try:
        raw_types = subprocess.check_output(
            ["wl-paste", "--list-types"],
            text=True, stderr=subprocess.DEVNULL, timeout=1.0,
        )
        types = {ln.strip().lower() for ln in raw_types.splitlines() if ln.strip()}
        if types & SECRET_MIME_TYPES:
            return True
        if "x-kde-passwordmanagerhint" in types:
            hint = subprocess.check_output(
                ["wl-paste", "--type", "x-kde-passwordManagerHint", "--no-newline"],
                text=True, stderr=subprocess.DEVNULL, timeout=1.0,
            ).strip().lower()
            if hint == "secret" or hint == "":
                return True
    except Exception:
        pass
    return False


def write_history_private(items: list[str], path: Path = HISTORY_PATH) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_suffix(".tmp")
    payload = json.dumps(items[:MAX_ITEMS], indent=2).encode("utf-8")
    fd = os.open(str(tmp), os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    try:
        os.write(fd, payload)
    finally:
        os.close(fd)
    os.chmod(str(tmp), 0o600)
    os.replace(str(tmp), str(path))
    os.chmod(str(path), 0o600)


def record_item(text: str, path: Path = HISTORY_PATH, check_secret: bool = True) -> bool:
    if not text:
        return False
    if len(text.encode("utf-8")) > MAX_BYTES:
        return False
    if check_secret and is_secret_clipboard():
        return False
    try:
        existing: list[str] = []
        if path.exists():
            data = json.loads(path.read_text(encoding="utf-8"))
            if isinstance(data, list):
                existing = [str(x) for x in data]
        items = [text] + [x for x in existing if x != text]
        write_history_private(items, path)
        return True
    except Exception:
        return False


def main() -> int:
    # Mode used internally by `wl-paste --watch` callback
    if len(sys.argv) >= 2 and sys.argv[1] == "--record":
        raw = sys.stdin.buffer.read()
        try:
            data = raw.decode("utf-8")
        except UnicodeDecodeError:
            return 0
        record_item(data, check_secret=True)
        return 0

    if not shutil.which("wl-paste"):
        return 0

    # Enforce owner-only permissions on any pre-existing history file
    try:
        if HISTORY_PATH.exists():
            os.chmod(str(HISTORY_PATH), 0o600)
    except OSError:
        pass

    # Snapshot current clipboard once on startup
    try:
        cur = subprocess.check_output(
            ["wl-paste", "--type", "text", "--no-newline"],
            text=True, stderr=subprocess.DEVNULL, timeout=1.5,
        )
        record_item(cur, check_secret=True)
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
