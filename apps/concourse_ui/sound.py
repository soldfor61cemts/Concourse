"""Output-only UI sound engine using pw-play / paplay / aplay with daemon reaping.

Deliberately avoids QtMultimedia because initializing a duplex multimedia backend
triggers WirePlumber Bluetooth HFP/HSP autoswitch (forcing headphone mics on and
turning audio tinny). Spawning pw-play strictly for playback keeps A2DP intact.
"""

from __future__ import annotations

import shutil
import subprocess
import threading
from pathlib import Path
from .theme import SOUNDS_DIR, theme


def _find_player() -> list[str] | None:
    if shutil.which("pw-play"):
        return ["pw-play"]
    if shutil.which("paplay"):
        return ["paplay"]
    if shutil.which("aplay"):
        return ["aplay", "-q"]
    return None


def _run_and_reap(cmd: list[str]) -> None:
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


def play(name: str) -> None:
    if not theme.sounds_enabled:
        return
    path = SOUNDS_DIR / f"{name}.wav"
    if not path.exists():
        return
    player = _find_player()
    if not player:
        return
    threading.Thread(target=_run_and_reap, args=([*player, str(path)],), daemon=True).start()
