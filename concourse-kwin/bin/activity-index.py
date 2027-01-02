#!/usr/bin/env python3
"""
Concourse Activity Index — unified live activity provider service.
Each provider returns: {title, subtitle, image, timestamp, action} or None.
Never reads browser history or Discord data.
"""
import configparser
import datetime
import glob
import json
import os
import re
import urllib.parse
import xml.etree.ElementTree as ET

IGNORE_STEAM_WORDS = (
    "proton", "steam linux runtime", "steamworks common",
    "redistributable", "sniper", "soldier", "scout", "soundtrack",
)

VIDEO_EXTS = (".mkv", ".mp4", ".mov", ".webm", ".flv", ".avi")
IMAGE_EXTS = (".png", ".jpg", ".jpeg", ".webp")


def _rel_time(ts: float) -> str:
    if not ts or ts <= 0:
        return ""
    now = datetime.datetime.now().timestamp()
    diff = max(0, int(now - ts))
    if diff < 60:
        return "just now"
    if diff < 3600:
        return f"{diff // 60}m ago"
    if diff < 86400:
        return f"{diff // 3600}h ago"
    days = diff // 86400
    if days == 1:
        return "yesterday"
    if days < 30:
        return f"{days}d ago"
    return datetime.datetime.fromtimestamp(ts).strftime("%b %d")


def _parse_vdf_kv(text: str, key: str) -> str:
    m = re.search(rf'"{re.escape(key)}"\s+"([^"]*)"', text, re.IGNORECASE)
    return m.group(1) if m else ""


def _steam_libraries() -> list[str]:
    roots = [
        os.path.expanduser("~/.local/share/Steam"),
        os.path.expanduser("~/.steam/steam"),
        os.path.expanduser("~/.var/app/com.valvesoftware.Steam/.local/share/Steam"),
    ]
    seen = set()
    libs = []
    for root in roots:
        if not os.path.isdir(root):
            continue
        real = os.path.realpath(root)
        if real not in seen:
            seen.add(real)
            libs.append(real)
        vdf = os.path.join(real, "steamapps", "libraryfolders.vdf")
        if os.path.isfile(vdf):
            try:
                txt = open(vdf, "r", encoding="utf-8", errors="ignore").read()
                for m in re.finditer(r'"path"\s+"([^"]+)"', txt):
                    p = os.path.realpath(m.group(1).replace("\\\\", "\\"))
                    if os.path.isdir(os.path.join(p, "steamapps")) and p not in seen:
                        seen.add(p)
                        libs.append(p)
            except Exception:
                pass
    return libs


def _steam_cover(steam_roots: list[str], appid: str) -> str:
    candidates = []
    for r in steam_roots:
        lc = os.path.join(r, "appcache", "librarycache")
        candidates.extend([
            os.path.join(lc, f"{appid}_library_hero.jpg"),
            os.path.join(lc, f"{appid}_header.jpg"),
            os.path.join(lc, f"{appid}_library_600x900.jpg"),
            os.path.join(lc, appid, "library_hero.jpg"),
            os.path.join(lc, appid, "library_header.jpg"),
            os.path.join(lc, appid, "header.jpg"),
            os.path.join(lc, appid, "library_600x900.jpg"),
        ])
        ad = os.path.join(lc, appid)
        if os.path.isdir(ad):
            candidates.extend(glob.glob(os.path.join(ad, "*", "library_header.jpg")))
            candidates.extend(glob.glob(os.path.join(ad, "*", "library_hero.jpg")))
            candidates.extend(glob.glob(os.path.join(ad, "*", "library_capsule.jpg")))
    for c in candidates:
        if os.path.isfile(c):
            return c
    return ""


def provider_steam() -> dict | None:
    libs = _steam_libraries()
    best = None
    for lib in libs:
        sapps = os.path.join(lib, "steamapps")
        for acf in glob.glob(os.path.join(sapps, "appmanifest_*.acf")):
            try:
                txt = open(acf, "r", encoding="utf-8", errors="ignore").read()
                appid = _parse_vdf_kv(txt, "appid")
                name = _parse_vdf_kv(txt, "name")
                lp = int(_parse_vdf_kv(txt, "LastPlayed") or "0")
                if not appid or not name or lp <= 0:
                    continue
                low = name.lower()
                if any(w in low for w in IGNORE_STEAM_WORDS):
                    continue
                if best is None or lp > best["timestamp"]:
                    best = {
                        "title": name,
                        "subtitle": f"steam · {_rel_time(lp)}",
                        "image": _steam_cover(libs, appid),
                        "timestamp": lp,
                        "action": f"steam://rungameid/{appid}",
                    }
            except Exception:
                continue
    return best


def provider_heroic() -> dict | None:
    roots = [
        os.path.expanduser("~/.config/heroic"),
        os.path.expanduser("~/.var/app/com.heroicgameslauncher.hgl/config/heroic"),
    ]
    best = None
    for root in roots:
        ts_path = os.path.join(root, "store", "timestamp.json")
        if not os.path.isfile(ts_path):
            continue
        try:
            data = json.load(open(ts_path, "r", encoding="utf-8", errors="ignore"))
            if not isinstance(data, dict):
                continue
            for app_name, info in data.items():
                if not isinstance(info, dict):
                    continue
                lp_raw = info.get("lastPlayed")
                if not lp_raw:
                    continue
                ts = 0.0
                if isinstance(lp_raw, (int, float)):
                    ts = float(lp_raw) / (1000.0 if lp_raw > 1e12 else 1.0)
                elif isinstance(lp_raw, str):
                    try:
                        dt = datetime.datetime.fromisoformat(lp_raw.replace("Z", "+00:00"))
                        ts = dt.timestamp()
                    except Exception:
                        continue
                if ts > 0 and (best is None or ts > best["timestamp"]):
                    best = {
                        "title": str(app_name),
                        "subtitle": f"heroic · {_rel_time(ts)}",
                        "image": "",
                        "timestamp": int(ts),
                        "action": f"heroic://launch/{app_name}",
                    }
        except Exception:
            continue
    return best


def provider_games() -> dict | None:
    cands = [x for x in (provider_steam(), provider_heroic()) if x]
    if not cands:
        return None
    cands.sort(key=lambda x: x["timestamp"], reverse=True)
    return cands[0]


def provider_freecad() -> dict | None:
    for cfg in ("~/.config/FreeCAD/user.cfg", "~/.FreeCAD/user.cfg"):
        p = os.path.expanduser(cfg)
        if not os.path.isfile(p):
            continue
        try:
            txt = open(p, "r", encoding="utf-8", errors="ignore").read()
            m = re.search(r'<FCText Name="MRU0">([^<]+)</FCText>', txt)
            if m and os.path.exists(m.group(1)):
                fp = m.group(1)
                ts = int(os.path.getmtime(fp))
                return {
                    "title": os.path.basename(fp),
                    "subtitle": _rel_time(ts),
                    "image": "",
                    "timestamp": ts,
                    "action": fp,
                }
        except Exception:
            pass
    return None


def provider_kicad() -> dict | None:
    kdir = os.path.expanduser("~/.config/kicad")
    if not os.path.isdir(kdir):
        return None
    vers = sorted(os.listdir(kdir), reverse=True)
    for v in vers:
        pj = os.path.join(kdir, v, "kicad.json")
        if not os.path.isfile(pj):
            continue
        try:
            data = json.load(open(pj, "r", encoding="utf-8", errors="ignore"))
            files = []
            if isinstance(data.get("system"), dict):
                fh = data["system"].get("file_history")
                if isinstance(fh, list):
                    files.extend(fh)
            if isinstance(data.get("session"), dict):
                rp = data["session"].get("recent_projects")
                if isinstance(rp, list):
                    files.extend(rp)
            for fp in files:
                if isinstance(fp, str) and os.path.exists(fp):
                    ts = int(os.path.getmtime(fp))
                    return {
                        "title": os.path.basename(fp),
                        "subtitle": _rel_time(ts),
                        "image": "",
                        "timestamp": ts,
                        "action": fp,
                    }
        except Exception:
            pass
    return None


def provider_krita() -> dict | None:
    p = os.path.expanduser("~/.config/kritarc")
    if not os.path.isfile(p):
        return None
    try:
        txt = open(p, "r", encoding="utf-8", errors="ignore").read()
        in_sec = False
        best = None
        for ln in txt.splitlines():
            s = ln.strip()
            if s.startswith("[") and s.endswith("]"):
                in_sec = s.lower() == "[recent files]"
                continue
            if in_sec and s.startswith("File") and "=" in s:
                val = s.split("=", 1)[1].strip()
                if val.startswith("file://"):
                    val = urllib.parse.unquote(urllib.parse.urlparse(val).path)
                if os.path.isfile(val):
                    ts = int(os.path.getmtime(val))
                    if best is None or ts > best["timestamp"]:
                        best = {
                            "title": os.path.basename(val),
                            "subtitle": _rel_time(ts),
                            "image": val if val.lower().endswith(IMAGE_EXTS) else "",
                            "timestamp": ts,
                            "action": val,
                        }
        return best
    except Exception:
        return None


def provider_downloads() -> dict | None:
    d = os.path.expanduser("~/Downloads")
    if not os.path.isdir(d):
        return None
    entries = []
    for name in os.listdir(d):
        if name.startswith("."):
            continue
        fp = os.path.join(d, name)
        if os.path.isfile(fp):
            entries.append((os.path.getmtime(fp), fp))
    if not entries:
        return None
    entries.sort(reverse=True)
    ts, fp = entries[0]
    return {
        "title": os.path.basename(fp),
        "subtitle": _rel_time(ts),
        "image": "",
        "timestamp": int(ts),
        "action": fp,
    }


def provider_recent(exclude_paths: set[str] | None = None) -> dict | None:
    p = os.path.expanduser("~/.local/share/recently-used.xbel")
    if not os.path.isfile(p):
        return None
    excl = exclude_paths or set()
    try:
        bms = ET.parse(p).findall(".//bookmark")
        bms.sort(key=lambda b: b.attrib.get("modified", ""), reverse=True)
        for b in bms:
            h = b.attrib.get("href", "")
            if not h.startswith("file://"):
                continue
            fp = urllib.parse.unquote(urllib.parse.urlparse(h).path)
            if not os.path.isfile(fp):
                continue
            # Avoid duplicating latest screenshot, download, or note on the Deck
            if "/Pictures/Screenshots/" in fp or fp in excl:
                continue
            ts = int(os.path.getmtime(fp))
            return {
                "title": os.path.basename(fp),
                "subtitle": _rel_time(ts),
                "image": "",
                "timestamp": ts,
                "action": fp,
            }
    except Exception:
        pass
    return None


def provider_screenshots() -> dict | None:
    d = os.path.expanduser("~/Pictures/Screenshots")
    if not os.path.isdir(d):
        return None
    files = []
    for name in os.listdir(d):
        if name.lower().endswith(IMAGE_EXTS):
            fp = os.path.join(d, name)
            if os.path.isfile(fp):
                files.append((os.path.getmtime(fp), fp))
    if not files:
        return None
    files.sort(reverse=True)
    ts, fp = files[0]
    return {
        "title": datetime.datetime.fromtimestamp(ts).strftime("%H:%M"),
        "subtitle": f"capture · {_rel_time(ts)}",
        "image": fp,
        "timestamp": int(ts),
        "action": fp,
    }


def provider_obs() -> dict | None:
    dirs = [os.path.expanduser("~/Videos"), os.path.expanduser("~/Videos/videos")]
    prof_root = os.path.expanduser("~/.config/obs-studio/basic/profiles")
    if os.path.isdir(prof_root):
        for prof in os.listdir(prof_root):
            ini = os.path.join(prof_root, prof, "basic.ini")
            if os.path.isfile(ini):
                try:
                    cp = configparser.ConfigParser(interpolation=None)
                    cp.read(ini)
                    for sec in ("SimpleOutput", "AdvOut"):
                        for k in ("FilePath", "RecFilePath"):
                            if cp.has_option(sec, k):
                                v = os.path.expanduser(cp.get(sec, k).strip())
                                if os.path.isdir(v) and v not in dirs:
                                    dirs.insert(0, v)
                except Exception:
                    pass
    best = None
    for d in dirs:
        if not os.path.isdir(d):
            continue
        for name in os.listdir(d):
            if not name.lower().endswith(VIDEO_EXTS):
                continue
            fp = os.path.join(d, name)
            if not os.path.isfile(fp):
                continue
            ts = int(os.path.getmtime(fp))
            if best is None or ts > best["timestamp"]:
                best = {
                    "title": os.path.basename(fp),
                    "subtitle": _rel_time(ts),
                    "image": "",
                    "timestamp": ts,
                    "action": fp,
                }
    return best


def provider_notes() -> dict | None:
    p = os.path.expanduser("~/.config/concourse/settings.json")
    if not os.path.isfile(p):
        return None
    try:
        d = json.load(open(p, "r", encoding="utf-8", errors="ignore"))
        fp = str(d.get("last_manifest_file", "") or "")
        if fp and os.path.isfile(fp):
            ts = int(os.path.getmtime(fp))
            return {
                "title": os.path.basename(fp),
                "subtitle": _rel_time(ts),
                "image": "",
                "timestamp": ts,
                "action": fp,
            }
    except Exception:
        pass
    return None


def main() -> None:
    downloads = provider_downloads()
    notes = provider_notes()
    excl = set()
    if downloads and downloads.get("action"):
        excl.add(downloads["action"])
    if notes and notes.get("action"):
        excl.add(notes["action"])
    out = {
        "games": provider_games(),
        "freecad": provider_freecad(),
        "kicad": provider_kicad(),
        "krita": provider_krita(),
        "downloads": downloads,
        "recent": provider_recent(excl),
        "screenshots": provider_screenshots(),
        "obs": provider_obs(),
        "notes": notes,
    }
    print(json.dumps(out))


if __name__ == "__main__":
    main()
