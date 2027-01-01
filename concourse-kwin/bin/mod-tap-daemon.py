#!/usr/bin/env python3
"""Zero-dependency single/double-tap modifier daemon for Concourse (Niri).

- Single tap of bare Super (or Ctrl when `dev_swap_ctrl_super` is enabled in Control) -> toggleDeck
- Double tap within 380ms -> toggleSearch
- Any chord (Super+D, Ctrl+C, etc.) cancels the tap so normal shortcuts are untouched!

Requires read access to /dev/input/event* (add user to `input` group once:
    sudo usermod -aG input $USER
then log out & back in). Exits cleanly without error if unavailable.
"""

from __future__ import annotations

import glob
import json
import os
import select
import struct
import subprocess
import sys
import time
from pathlib import Path

EV_KEY = 0x01
KEY_LEFTCTRL = 29
KEY_RIGHTCTRL = 97
KEY_LEFTALT = 56
KEY_RIGHTALT = 100
KEY_LEFTMETA = 125
KEY_RIGHTMETA = 126

INPUT_EVENT_FMT = "llHHi"
INPUT_EVENT_SIZE = struct.calcsize(INPUT_EVENT_FMT)
SETTINGS_PATH = Path.home() / ".config" / "concourse" / "settings.json"
SHELL_DIR = os.environ.get("CONCOURSE_SHELL") or str(Path(__file__).resolve().parents[1] / "shell")


def want_ctrl() -> bool:
    try:
        if SETTINGS_PATH.exists():
            data = json.loads(SETTINGS_PATH.read_text(encoding="utf-8"))
            return bool(data.get("dev_swap_ctrl_super", False))
    except Exception:
        pass
    return False


def fire_ipc(action: str) -> None:
    try:
        subprocess.Popen(
            ["quickshell", "-p", SHELL_DIR, "ipc", "call", "metro", action],
            stdin=subprocess.DEVNULL,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            start_new_session=True,
            close_fds=True,
        )
    except Exception:
        pass


def open_keyboards() -> list[int]:
    fds: list[int] = []
    for path in sorted(glob.glob("/dev/input/event*")):
        try:
            fd = os.open(path, os.O_RDONLY | os.O_NONBLOCK)
            fds.append(fd)
        except OSError:
            continue
    return fds


def main() -> int:
    fds = open_keyboards()
    if not fds:
        sys.stderr.write(
            "mod-tap-daemon: no readable /dev/input/event* devices "
            "(run: sudo usermod -aG input $USER, then re-login)\n"
        )
        return 0

    mod_down_at: float | None = None
    chorded = False
    alt_active = False
    last_tap_at = 0.0
    pending_single = False
    last_cfg_check = 0.0
    use_ctrl = want_ctrl()

    try:
        while True:
            timeout = 0.05 if pending_single else 1.0
            rlist, _, _ = select.select(fds, [], [], timeout)
            now = time.monotonic()

            if now - last_cfg_check > 1.5:
                use_ctrl = want_ctrl()
                last_cfg_check = now

            target_keys = (KEY_LEFTCTRL, KEY_RIGHTCTRL) if use_ctrl else (KEY_LEFTMETA, KEY_RIGHTMETA)

            if pending_single and (now - last_tap_at) > 0.34:
                pending_single = False
                fire_ipc("toggleDeck")

            for fd in rlist:
                try:
                    data = os.read(fd, INPUT_EVENT_SIZE * 16)
                except OSError:
                    continue
                for offset in range(0, len(data) - INPUT_EVENT_SIZE + 1, INPUT_EVENT_SIZE):
                    _sec, _usec, ev_type, code, value = struct.unpack_from(INPUT_EVENT_FMT, data, offset)
                    if ev_type != EV_KEY:
                        continue
                    if code in (KEY_LEFTALT, KEY_RIGHTALT):
                        if value == 1:
                            alt_active = True
                        elif value == 0 and alt_active:
                            alt_active = False
                            fire_ipc("releaseAltTab")
                    if code in target_keys:
                        if value == 1:  # press
                            mod_down_at = now
                            chorded = False
                        elif value == 0:  # release
                            if mod_down_at is not None and not chorded and (now - mod_down_at) < 0.28:
                                if pending_single and (now - last_tap_at) <= 0.34:
                                    pending_single = False
                                    last_tap_at = 0.0
                                    fire_ipc("toggleSearch")
                                else:
                                    pending_single = True
                                    last_tap_at = now
                            mod_down_at = None
                            chorded = False
                    elif value == 1 and mod_down_at is not None:
                        chorded = True
                        pending_single = False
    except KeyboardInterrupt:
        return 0
    finally:
        for fd in fds:
            try:
                os.close(fd)
            except OSError:
                pass


if __name__ == "__main__":
    raise SystemExit(main())
