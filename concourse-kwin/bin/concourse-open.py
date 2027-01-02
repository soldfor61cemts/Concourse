#!/usr/bin/env python3
"""
Concourse DE unified file/URL opener & Open-With MRU service.
Single source of truth for Index, Manifest, Tunnel, Deck, and Search so every
file/URL opens consistently with per-file and per-extension MRU ranking and
container-MIME protection (e.g. .fcstd -> FreeCAD never hijacks .zip!).

Usage:
  concourse-open.py <path_or_url>
  concourse-open.py --record <path> <desktop_id> [--default]
"""
from __future__ import annotations

import json
import mimetypes
import os
import re
import shlex
import shutil
import subprocess
import sys
from pathlib import Path

MRU_PATH = Path.home() / ".config" / "concourse" / "open-with-mru.json"
CONTAINER_MIMES = {
    "application/zip",
    "application/octet-stream",
    "application/x-ole-storage",
    "application/gzip",
    "application/x-tar",
}
IMG_EXTS = {".png", ".jpg", ".jpeg", ".webp", ".gif", ".bmp"}
AUDIO_EXTS = {".mp3", ".flac", ".wav", ".ogg", ".m4a", ".opus", ".mp4", ".mkv", ".webm", ".mov"}
TEXT_EXTS = {
    ".txt", ".md", ".markdown", ".py", ".js", ".ts", ".json", ".toml",
    ".yaml", ".yml", ".sh", ".css", ".ini", ".cfg", ".log", ".rs",
    ".c", ".h", ".cpp", ".hpp", ".qml", ".xml", ".csv",
}
LAUNCHER = Path(__file__).resolve().parent / "concourse-app"


def load_mru() -> dict:
    try:
        return json.loads(MRU_PATH.read_text(encoding="utf-8")) if MRU_PATH.is_file() else {}
    except Exception:
        return {}


def save_mru(data: dict) -> None:
    try:
        MRU_PATH.parent.mkdir(parents=True, exist_ok=True)
        tmp = MRU_PATH.with_suffix(".tmp")
        tmp.write_text(json.dumps(data, indent=2), encoding="utf-8")
        tmp.chmod(0o600)
        tmp.replace(MRU_PATH)
    except Exception:
        pass


def detect_mime(path: Path) -> str:
    if shutil.which("xdg-mime"):
        try:
            out = subprocess.check_output(
                ["xdg-mime", "query", "filetype", str(path)],
                text=True, stderr=subprocess.DEVNULL, timeout=1.5,
            ).strip()
            if out:
                return out
        except Exception:
            pass
    guess, _ = mimetypes.guess_type(str(path))
    return guess or ""


def find_desktop_file(desktop_id: str) -> Path | None:
    name = desktop_id if desktop_id.endswith(".desktop") else desktop_id + ".desktop"
    for base in (
        Path.home() / ".local" / "share" / "applications",
        Path("/usr/local/share/applications"),
        Path("/usr/share/applications"),
        Path("/var/lib/flatpak/exports/share/applications"),
        Path.home() / ".local" / "share" / "flatpak" / "exports" / "share" / "applications",
    ):
        cand = base / name
        if cand.is_file():
            return cand
    return None


def launch_desktop_id(desktop_id: str, target: str) -> bool:
    fp = find_desktop_file(desktop_id)
    if not fp:
        return False
    exec_line = ""
    try:
        in_entry = False
        for ln in fp.read_text(encoding="utf-8", errors="ignore").splitlines():
            s = ln.strip()
            if s.startswith("[") and s.endswith("]"):
                in_entry = s == "[Desktop Entry]"
                continue
            if in_entry and s.startswith("Exec="):
                exec_line = s.split("=", 1)[1].strip()
                break
    except Exception:
        return False
    if not exec_line:
        return False
    try:
        tokens = shlex.split(exec_line)
    except ValueError:
        tokens = exec_line.split()
    cmd: list[str] = []
    placed = False
    for tok in tokens:
        if tok in ("%f", "%F", "%u", "%U"):
            cmd.append(target)
            placed = True
        elif tok.startswith("%"):
            continue
        else:
            cmd.append(tok)
    if not placed:
        cmd.append(target)
    if not cmd:
        return False
    subprocess.Popen(cmd, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, start_new_session=True, close_fds=True)
    return True


def record_used(path: Path, desktop_id: str, set_default: bool = False, mime: str = "") -> None:
    if not desktop_id:
        return
    did = desktop_id if desktop_id.endswith(".desktop") else desktop_id + ".desktop"
    ext = path.suffix.lower()
    data = load_mru()
    data.setdefault("files", {})[str(path.resolve())] = did
    if ext:
        data.setdefault("exts", {})[ext] = did
    if set_default and ext:
        data.setdefault("ext_defaults", {})[ext] = did
    save_mru(data)
    if set_default:
        mt = mime or detect_mime(path)
        if mt and mt not in CONTAINER_MIMES and shutil.which("xdg-mime"):
            subprocess.run(["xdg-mime", "default", did, mt], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)


def open_target(raw: str) -> None:
    s = str(raw or "").strip()
    if not s:
        return
    # URLs always go to system default handler (browser / Steam / etc.)
    if re.match(r"^(https?|mailto|steam|heroic)://", s, re.IGNORECASE):
        subprocess.Popen(["xdg-open", s], stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, start_new_session=True, close_fds=True)
        return

    p = Path(os.path.expanduser(s))
    if p.is_dir():
        if LAUNCHER.is_file():
            subprocess.Popen([str(LAUNCHER), "index", str(p)], stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, start_new_session=True, close_fds=True)
        else:
            subprocess.Popen(["xdg-open", str(p)], stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, start_new_session=True, close_fds=True)
        return

    ext = p.suffix.lower()
    mru = load_mru()
    # 1) Exact per-extension default (protects .fcstd vs .zip!)
    ext_def = str(mru.get("ext_defaults", {}).get(ext) or "") if ext else ""
    if ext_def and launch_desktop_id(ext_def, str(p)):
        return

    # 2) Standard freedesktop xdg-mime default
    mime = detect_mime(p)
    if mime and shutil.which("xdg-mime"):
        try:
            dflt = subprocess.check_output(["xdg-mime", "query", "default", mime], text=True, stderr=subprocess.DEVNULL, timeout=1.5).strip()
            if dflt and launch_desktop_id(dflt, str(p)):
                return
        except Exception:
            pass

    # 3) Concourse suite defaults when no user override exists
    if ext in IMG_EXTS and LAUNCHER.is_file():
        subprocess.Popen([str(LAUNCHER), "lens", str(p)], stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, start_new_session=True, close_fds=True)
        return
    if ext in AUDIO_EXTS and LAUNCHER.is_file():
        subprocess.Popen([str(LAUNCHER), "pulse", str(p)], stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, start_new_session=True, close_fds=True)
        return
    if ext in TEXT_EXTS and LAUNCHER.is_file():
        subprocess.Popen([str(LAUNCHER), "manifest", str(p)], stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, start_new_session=True, close_fds=True)
        return

    # 4) Safe system fallback
    if shutil.which("xdg-open"):
        subprocess.Popen(["xdg-open", str(p)], stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, start_new_session=True, close_fds=True)


def main() -> None:
    if len(sys.argv) >= 4 and sys.argv[1] == "--record":
        record_used(Path(sys.argv[2]), sys.argv[3], set_default=("--default" in sys.argv[4:]))
        return
    if len(sys.argv) >= 2:
        open_target(sys.argv[1])


if __name__ == "__main__":
    main()
