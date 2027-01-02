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


ALIASES: dict[str, str] = {
    "notify": "notification",
    "press": "toggle",
    "plane": "toggle",
    "snap": "toggle",
    "tick": "brightness-tick",
    "click": "brightness-tick",
    "hover": "brightness-tick",
    "scroll": "brightness-tick",
}

VOLUMES: dict[str, str] = {
    "brightness-tick": "0.18",
    "toggle": "0.22",
    "startup": "0.42",
    "lock": "0.42",
    "unlock": "0.42",
    "charger-in": "0.45",
    "charger-out": "0.45",
    "trash-empty": "0.40",
    "notification": "0.62",
    "error": "0.58",
    "alarm": "0.72",
}


MUTED_UI_SOUNDS: set[str] = {
    "press", "plane", "snap", "tick", "toggle", "click", "hover", "scroll",
}


def play(name: str) -> None:
    if not theme.sounds_enabled:
        return
    if name in MUTED_UI_SOUNDS:
        return
    resolved = ALIASES.get(name, name)
    path = SOUNDS_DIR / f"{resolved}.wav"
    if not path.exists():
        return
    player = _find_player()
    if not player:
        return
    cmd = [player[0], f"--volume={VOLUMES.get(resolved, '0.30')}", str(path)] if player[0] == "pw-play" else [*player, str(path)]
    threading.Thread(target=_run_and_reap, args=(cmd,), daemon=True).start()
