import QtQuick
import QtQuick.Effects
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Services.Mpris
import Quickshell.Services.UPower
import Quickshell.Services.Pipewire
import "."

/*
 * DeckView.qml — Horizontal 5-row Metro Panorama matching metro-motion2.html
 * Sections side-by-side: [ now ]  [ music ]  [ recent apps ]  (+ pinned widgets)
 * - Unit u = clamp(64, 10.5% height, 116), gap = 5px (Minimal) / 6px (Prism)
 * - Huge ExtraLight header (rotating word -> "search" -> date; click opens Search)
 * - Parallax layers: background squares (0.18x), title (0.30x), live #drift text (0.45-0.85x), content (1.0x)
 * - Press tilt (11°/17°, 0.96, 160ms settle), Turnstile out/in, 620ms live tile flips
 * - Right-edge overscroll meter (#push, 3 ticks -> All Apps), left edge -> Desktop
 * - Full Prism secondary theme support kept intact!
 */
PanelWindow {
    id: deckWin

    property var compositor: null
    property var sysMon: null
    property var pinnedTiles: []
    property var allDesktopApps: []
    property var notifications: []
    property bool open: false
    property bool fromSearch: false
    property string prevView: "desktop"
    property string weekdayStr: ""
    property string dateStr: ""
    property string timeStr: ""
    property int topMargin: 0
    property bool splashExpanded: false

    signal goDesktop()
    signal goAllApps()
    signal openSearch()
    signal launchBuiltin(string name)
    signal launchPinned(var tile)
    signal cyclePinnedSize(int idx, string curSize)
    signal movePinned(int idx, int delta)
    signal cyclePinnedColor(int idx)
    signal removePinned(int idx)
    signal resumeWindow(string winId)
    signal openRecentFile(string filePath)
    signal dismissNotification(int idx)

    readonly property bool isPrism: Theme.isPrism
    readonly property int animMs: Theme.reduceMotion ? 0 : 260
    readonly property int gap: isPrism ? 8 : 6
    readonly property int heroSize: isPrism ? 52 : Math.max(58, Math.min(126, Math.round(height * 0.115)))
    readonly property int secTitleSize: Math.max(24, Math.min(36, Math.round(height * 0.032)))
    readonly property real secTopY: Math.max(118, Math.min(205, Math.round(height * 0.185)))
    readonly property int u: Math.max(76, Math.min(144, Math.floor((height - secTopY - secTitleSize - 68 - 4 * gap) / 5)))
    readonly property color tileBg: isPrism ? "#20304f" : (Theme.isDark ? "#242424" : Theme.bgElev)
    readonly property color tileBorder: isPrism ? "#42ffffff" : (Theme.isDark ? "#383838" : Theme.border)
    readonly property color dimFg: isPrism ? "#e2ebf8" : (Theme.isDark ? "#a8a8a8" : "#555555")
    readonly property color bgSquareColor: Theme.accentName === "violet"
        ? "#0f091d"
        : Qt.rgba(Theme.accent.r * 0.12, Theme.accent.g * 0.12, Theme.accent.b * 0.12, 1.0)
    readonly property color driftTextColor: Theme.accentName === "violet"
        ? "#110d1f"
        : Qt.rgba(Theme.accent.r * 0.16, Theme.accent.g * 0.16, Theme.accent.b * 0.16, 1.0)

    // ── Live OS data ──────────────────────────────────────────────────────────
    property string nextAlarmText: "—"
    property string nextAlarmSub: "no alarms"
    property var recentFiles: []
    property int desktopCount: 0
    property string storageFree: "—"
    property string storageTotal: ""
    property int storagePct: 0
    property bool hasBattery: false
    property int batteryPct: 0
    property bool onAcPower: true
    property real mprisPosSec: 0
    property var clipboardEntries: []
    property string netTitle: "off"
    property string netSub: "offline"
    property string btTitle: "off"
    property string btSub: ""
    property string uptimeText: "—"
    property string latestShotPath: ""
    property string latestShotName: ""
    property string latestShotTime: ""
    property string lastNoteName: "notes"
    property var recentAppNames: []
    property var activity: ({})
    property string sortMode: "smart"   // "smart" | "recent" | "most used" | "a-z"
    property var _sortedPinned: []
    property var _musicHistory: []
    property string _lastTrackKey: ""
    property int micPct: 80
    property bool micMuted: false

    // Rotating header word -> "search" -> date (click opens Search)
    property string sessionWord: "concourse"
    property int headerPhase: 0
    property string _lastWord: ""
    readonly property var _wordPool: [
        "concourse", "welcome", "hello", "ready", "focus", "explore", "create", "today", "home"
    ]
    readonly property string headerDisplayText: {
        if (headerPhase === 1) return "search";
        if (headerPhase === 2) return dateStr || weekdayStr;
        return sessionWord;
    }

    // Motion & UI state
    property bool _animatingOut: false
    property bool turnOutActive: false
    property var _clickedTile: null
    property var _lastTileRect: null
    property color _lastTileColor: Theme.accent
    property var _hoveredTile: null
    property real _hovCx: -9999
    property real _hovCy: -9999
    property real _hovW: 0
    property real _hovH: 0
    property int revealStep: 0
    property int _pushRight: 0
    property int _pushLeft: 0
    property real driftPhase: 0.0
    property bool flipLive: false
    property int _flipTick: 0
    property bool widgetEditMode: false
    property bool deckCtxOpen: false
    property real deckCtxX: 0
    property real deckCtxY: 0

    readonly property var continueWin: {
        const wins = (compositor && compositor.openWindows) ? compositor.openWindows : [];
        const nonPip = wins.filter(w => {
            const t = String((w && w.title) || "").toLowerCase();
            return !t.includes("picture-in-picture") && !t.includes("picture in picture");
        });
        if (nonPip.length === 0) return null;
        const vis = nonPip.filter(w => !w.minimized);
        const pool = vis.length > 0 ? vis : nonPip;
        return pool.find(w => w.focused) || pool[0];
    }
    readonly property string continuePreviewUrl: {
        if (!continueWin || !continueWin.id) return "";
        return "file:///tmp/concourse-previews/win-" + String(continueWin.id).replace(/[{}]/g, "") + ".png";
    }
    readonly property var activePlayer: {
        const list = (typeof Mpris !== "undefined" && Mpris.players) ? Mpris.players.values : [];
        if (!list || list.length === 0) return null;
        return list.find(p => p.isPlaying) || list[0];
    }
    readonly property int appCount: {
        const seen = { tunnel: 1, index: 1, manifest: 1, lens: 1, pulse: 1, chronos: 1, control: 1 };
        let c = 7;
        const arr = allDesktopApps || [];
        for (let i = 0; i < arr.length; i++) {
            const e = arr[i];
            if (!e || e.noDisplay) continue;
            const k = String(e.id || "").toLowerCase().replace(/\.desktop$/i, "").replace(/^concourse-/, "");
            if (!seen[k]) { seen[k] = 1; c += 1; }
        }
        return c;
    }

    function pickUniqueWord() {
        const pool = _wordPool.concat(weekdayStr ? [weekdayStr] : []);
        const cands = pool.filter(w => w && w !== _lastWord);
        const pick = (cands.length > 0 ? cands : pool)[Math.floor(Math.random() * Math.max(1, cands.length))] || "concourse";
        _lastWord = pick;
        sessionWord = pick;
    }

    function cleanTrackTitle(raw) {
        let s = String(raw || "");
        s = s.replace(/\s*[\(\[]\s*(official\s*(music\s*)?video|official\s*audio|lyric(s)?\s*video|hd|4k|remaster(ed)?|mv|visualizer)\s*[\)\]]/gi, "");
        s = s.replace(/\s*-\s*VEVO\b/gi, "").replace(/\bVEVO\b/gi, "");
        const artist = (activePlayer && activePlayer.trackArtist) ? String(activePlayer.trackArtist).replace(/\s*-\s*Topic$/i, "").replace(/\bVEVO\b/gi, "").trim() : "";
        if (artist.length > 0 && s.toLowerCase().indexOf(artist.toLowerCase() + " - ") === 0) {
            s = s.slice(artist.length + 3);
        }
        return s.trim() || String(raw || "");
    }

    function cleanTrackArtist(raw) {
        return String(raw || "").replace(/\s*-\s*Topic$/i, "").replace(/\s*VEVO\b/gi, "").trim();
    }

    function resortPinned() {
        const arr = (pinnedTiles || []).map((t, i) => ({
            tile: t,
            origIdx: i,
            name: String((t && t.name) || "").toLowerCase(),
            uses: Number((t && t.uses) || 1),
            agoDays: Number((t && t.agoDays) || 0)
        }));
        if (sortMode === "a-z") {
            arr.sort((a, b) => a.name.localeCompare(b.name));
        } else if (sortMode === "recent") {
            arr.sort((a, b) => a.agoDays - b.agoDays || a.name.localeCompare(b.name));
        } else if (sortMode === "most used") {
            arr.sort((a, b) => b.uses - a.uses || a.name.localeCompare(b.name));
        } else {
            // Smart: pinned first, then 7-day half-life decayed usage score
            arr.sort((a, b) => {
                const sa = a.uses * Math.pow(0.5, a.agoDays / 7.0);
                const sb = b.uses * Math.pow(0.5, b.agoDays / 7.0);
                return sb - sa || a.name.localeCompare(b.name);
            });
        }
        _sortedPinned = arr;
    }

    function fmtDur(sec) {
        const s = Math.max(0, Math.floor(sec || 0));
        const m = Math.floor(s / 60);
        const r = s % 60;
        return (m < 10 ? "0" : "") + m + ":" + (r < 10 ? "0" : "") + r;
    }

    function resolveAppIcon(appIdOrName) {
        const clean = String(appIdOrName || "").toLowerCase().replace(/\.desktop$/i, "").replace(/^concourse-/, "");
        const symbolicAliases = {
            lens: "image-x-generic-symbolic",
            control: "preferences-system-symbolic",
            pulse: "audio-x-generic-symbolic",
            web: "web-browser-symbolic",
            firefox: "firefox-symbolic",
            chat: "user-available-symbolic",
            discord: "discord-symbolic",
            steam: "steam-symbolic",
            obs: "camera-video-symbolic",
            krita: "applications-graphics-symbolic",
            freecad: "applications-engineering-symbolic",
            kicad: "applications-electronics-symbolic",
            index: "folder-symbolic",
            manifest: "document-edit-symbolic",
            tunnel: "utilities-terminal-symbolic",
            chronos: "alarm-symbolic"
        };
        if (typeof Quickshell.iconPath === "function") {
            const symTry = Quickshell.iconPath(clean + "-symbolic", true) || (symbolicAliases[clean] ? Quickshell.iconPath(symbolicAliases[clean], true) : "");
            if (symTry && symTry.length > 0 && symTry.indexOf("image://icon/") === 0) {
                return { src: symTry, isSymbolic: true };
            }
        }
        const apps = allDesktopApps || [];
        const hit = apps.find(d => {
            if (!d) return false;
            const did = String(d.id || "").toLowerCase().replace(/\.desktop$/i, "").replace(/^concourse-/, "");
            const dnm = String(d.name || "").toLowerCase();
            return did === clean || did.split(".").pop() === clean || dnm === clean || dnm.indexOf(clean) === 0;
        });
        if (hit && hit.icon && typeof Quickshell.iconPath === "function") {
            const ic = Quickshell.iconPath(hit.icon, true) || "";
            if (ic.length > 0) {
                return { src: ic, isSymbolic: String(hit.icon).indexOf("-symbolic") !== -1 };
            }
        }
        if (typeof Quickshell.iconPath === "function") {
            const direct = Quickshell.iconPath(clean, true) || "";
            if (direct.length > 0) return { src: direct, isSymbolic: false };
        }
        return { src: "", isSymbolic: false };
    }

    function _widgetIconSrc(tile) {
        if (!tile) return "";
        return resolveAppIcon(tile.appId || tile.name || "").src;
    }

    function refreshLiveData() {
        if (!activityProc.running) activityProc.running = true;
        if (!alarmProc.running) alarmProc.running = true;
        if (!storageProc.running) storageProc.running = true;
        if (!clipProc.running) clipProc.running = true;
        if (!netProc.running) netProc.running = true;
        if (!btProc.running) btProc.running = true;
        if (!uptimeProc.running) uptimeProc.running = true;
        if (!recentAppsProc.running) recentAppsProc.running = true;
        if (!deskCountProc.running) deskCountProc.running = true;
        const dev = (typeof UPower !== "undefined") ? UPower.displayDevice : null;
        if (dev && dev.isPresent && dev.type === UPowerDeviceType.Battery) {
            hasBattery = true;
            batteryPct = Math.round((dev.percentage <= 1 ? dev.percentage * 100 : dev.percentage) || 0);
            onAcPower = !UPower.onBattery || dev.state === UPowerDeviceState.Charging || dev.state === UPowerDeviceState.FullyCharged;
        } else {
            hasBattery = false;
        }
        const src = (typeof Pipewire !== "undefined") ? Pipewire.defaultAudioSource : null;
        if (src && src.audio) {
            if (typeof src.audio.volume === "number" && !isNaN(src.audio.volume)) {
                micPct = Math.max(0, Math.min(100, Math.round(src.audio.volume * 100)));
            }
            if (typeof src.audio.muted === "boolean") micMuted = src.audio.muted;
        }
    }

    function launchByName(nm) {
        const clean = String(nm || "").toLowerCase();
        const builtins = ["tunnel", "index", "manifest", "lens", "pulse", "chronos", "control"];
        if (builtins.indexOf(clean) !== -1) { deckWin.launchBuiltin(clean); return; }
        const hit = (allDesktopApps || []).find(d => {
            if (!d) return false;
            const did = String(d.id || "").toLowerCase().replace(/\.desktop$/i, "");
            return String(d.name || "").toLowerCase() === clean || did === clean || did.split(".").pop() === clean;
        });
        if (hit && deckWin.compositor) { deckWin.compositor.launchDesktopEntry(hit); return; }
        deckWin.launchPinned({ name: clean, appId: clean });
    }

    // ── Lightweight Live Data Processes ───────────────────────────────────────
    Process {
        id: activityProc
        command: ["python3", (Quickshell.env("CONCOURSE_SHELL") || Quickshell.shellDir) + "/../bin/activity-index.py"]
        stdout: SplitParser {
            splitMarker: ""
            onRead: (c) => {
                try {
                    const o = JSON.parse((c || "").trim());
                    if (o && typeof o === "object") deckWin.activity = o;
                } catch (e) {}
            }
        }
    }
    Process {
        id: alarmProc
        command: ["python3", "-c", "import json,os,datetime; p=os.path.expanduser('~/.config/concourse/alarms.json'); arr=json.load(open(p)) if os.path.isfile(p) else []; now=datetime.datetime.now(); best=None\nfor a in arr:\n if not isinstance(a,dict) or not a.get('enabled'): continue\n t=str(a.get('time',''))\n if len(t)!=5 or t[2]!=':': continue\n dt=now.replace(hour=int(t[:2]),minute=int(t[3:]),second=0,microsecond=0)\n if dt<=now: dt+=datetime.timedelta(days=1)\n d=int((dt-now).total_seconds()//60)\n if best is None or d<best[0]: best=(d,t,str(a.get('label','')))\nprint(json.dumps({'none':True} if not best else {'time':best[1],'label':best[2]}))"]
        stdout: SplitParser { splitMarker: ""; onRead: (c) => { try { const o = JSON.parse(c.trim()); deckWin.nextAlarmText = o.none ? "—" : o.time; deckWin.nextAlarmSub = o.none ? "no alarms" : (o.label || "chronos"); } catch (e) {} } }
    }
    Process {
        id: recentProc
        command: ["python3", "-c", "import json,os,urllib.parse,xml.etree.ElementTree as ET; p=os.path.expanduser('~/.local/share/recently-used.xbel'); out=[]\nif os.path.isfile(p):\n bms=ET.parse(p).findall('.//bookmark'); bms.sort(key=lambda b: b.attrib.get('modified',''), reverse=True); seen=set()\n for b in bms:\n  h=b.attrib.get('href','')\n  if not h.startswith('file://'): continue\n  fp=urllib.parse.unquote(urllib.parse.urlparse(h).path)\n  if fp in seen or not os.path.exists(fp): continue\n  seen.add(fp); out.append({'name':os.path.basename(fp.rstrip('/')) or fp,'path':fp})\n  if len(out)>=4: break\nprint(json.dumps(out))"]
        stdout: SplitParser { splitMarker: ""; onRead: (c) => { try { const a = JSON.parse(c.trim()); if (Array.isArray(a)) deckWin.recentFiles = a; } catch (e) {} } }
    }
    Process {
        id: deskCountProc
        command: ["sh", "-c", "ls -1A \"$HOME/Desktop\" 2>/dev/null | wc -l"]
        stdout: SplitParser { splitMarker: ""; onRead: (c) => { deckWin.desktopCount = parseInt((c || "0").trim(), 10) || 0; } }
    }
    Process {
        id: lastNoteProc
        command: ["python3", "-c", "import json,os; p=os.path.expanduser('~/.config/concourse/settings.json'); d=json.load(open(p)) if os.path.isfile(p) else {}; f=str(d.get('last_manifest_file','')); print(os.path.basename(f) if f else 'notes')"]
        stdout: SplitParser { splitMarker: ""; onRead: (c) => { const s = (c || "").trim(); if (s) deckWin.lastNoteName = s; } }
    }
    Process {
        id: storageProc
        command: ["python3", "-c", "import json,shutil; u=shutil.disk_usage('/'); print(json.dumps({'free':f'{u.free/(1024**3):.0f} GB','total':f'{u.total/(1024**3):.0f} GB','pct':round(u.used/u.total*100) if u.total else 0}))"]
        stdout: SplitParser { splitMarker: ""; onRead: (c) => { try { const o = JSON.parse(c.trim()); deckWin.storageFree = o.free || "—"; deckWin.storageTotal = o.total || ""; deckWin.storagePct = o.pct || 0; } catch (e) {} } }
    }
    Process {
        id: clipProc
        command: ["python3", "-c", "import json,os; p=os.path.expanduser('~/.config/concourse/clipboard-history.json'); arr=json.load(open(p)) if os.path.isfile(p) else []; print(json.dumps([str(x) for x in arr[:3]]))"]
        stdout: SplitParser { splitMarker: ""; onRead: (c) => { try { const a = JSON.parse(c.trim()); if (Array.isArray(a)) deckWin.clipboardEntries = a; } catch (e) {} } }
    }
    Process {
        id: netProc
        command: ["sh", "-c", "nmcli -t -f TYPE,STATE,CONNECTION dev 2>/dev/null | grep ':connected:' | head -n 1"]
        stdout: SplitParser { splitMarker: ""; onRead: (c) => { const ln = (c || "").trim(); if (!ln) { deckWin.netTitle = "off"; deckWin.netSub = "offline"; return; } const p = ln.split(":"); deckWin.netTitle = "on"; deckWin.netSub = p.slice(2).join(":") || p[0] || "connected"; } }
    }
    Process {
        id: btProc
        command: ["sh", "-c", "pw=$(bluetoothctl show 2>/dev/null | awk '/Powered:/{print $2; exit}'); if [ \"$pw\" != \"yes\" ]; then echo 'OFF'; else dev=$(bluetoothctl devices Connected 2>/dev/null | head -n 1 | cut -d' ' -f3-); echo \"ON|${dev}\"; fi"]
        stdout: SplitParser { splitMarker: ""; onRead: (c) => { const ln = (c || "").trim(); if (!ln || ln === "OFF") { deckWin.btTitle = "off"; deckWin.btSub = ""; return; } const d = ln.replace(/^ON\|?/, "").trim(); deckWin.btTitle = "on"; deckWin.btSub = d || "ready"; } }
    }
    Process {
        id: uptimeProc
        command: ["python3", "-c", "s=int(float(open('/proc/uptime').read().split()[0])); d,r=divmod(s,86400); h,r=divmod(r,3600); m,_=divmod(r,60); print(f'{d}d {h}h' if d else f'{h}h {m}m')"]
        stdout: SplitParser { splitMarker: ""; onRead: (c) => { const s = (c || "").trim(); if (s) deckWin.uptimeText = s; } }
    }
    Process {
        id: latestShotProc
        command: ["python3", "-c", "import json,os,glob,datetime; d=os.path.expanduser('~/Pictures/Screenshots'); fs=[f for f in glob.glob(os.path.join(d,'*')) if f.lower().endswith(('.png','.jpg','.jpeg','.webp'))]; fs.sort(key=lambda x: os.path.getmtime(x), reverse=True); print(json.dumps({} if not fs else {'path':fs[0],'name':os.path.basename(fs[0]),'time':datetime.datetime.fromtimestamp(os.path.getmtime(fs[0])).strftime('%H:%M')}))"]
        stdout: SplitParser { splitMarker: ""; onRead: (c) => { try { const o = JSON.parse(c.trim()); deckWin.latestShotPath = o.path || ""; deckWin.latestShotName = o.name || ""; deckWin.latestShotTime = o.time || ""; } catch (e) {} } }
    }
    Process {
        id: recentAppsProc
        command: ["python3", "-c", "import json,os; p=os.path.expanduser('~/.config/concourse/search-history.json'); d=json.load(open(p)) if os.path.isfile(p) else {}; items=sorted([(v,k) for k,v in d.items() if isinstance(v,(int,float))], reverse=True); print(json.dumps([k for _,k in items[:7]]))"]
        stdout: SplitParser { splitMarker: ""; onRead: (c) => { try { const a = JSON.parse(c.trim()); if (Array.isArray(a)) deckWin.recentAppNames = a; } catch (e) {} } }
    }

    // ── Timers & Animations ───────────────────────────────────────────────────
    Timer { interval: 60000; repeat: true; running: deckWin.visible; onTriggered: deckWin.refreshLiveData() }
    Timer {
        interval: 1000
        repeat: true
        running: deckWin.visible && deckWin.activePlayer !== null
        onTriggered: {
            if (!deckWin.activePlayer) return;
            deckWin.mprisPosSec = deckWin.activePlayer.position || 0;
            const t = deckWin.cleanTrackTitle(deckWin.activePlayer.trackTitle || "");
            const a = deckWin.cleanTrackArtist(deckWin.activePlayer.trackArtist || "");
            const key = t + "|" + a;
            if (t.length > 0 && key !== deckWin._lastTrackKey) {
                if (deckWin._lastTrackKey.length > 0) {
                    const prev = deckWin._lastTrackKey.split("|");
                    const hist = [{ title: prev[0], artist: prev[1] || "" }].concat(deckWin._musicHistory.filter(x => x.title !== prev[0])).slice(0, 5);
                    deckWin._musicHistory = hist;
                }
                deckWin._lastTrackKey = key;
            }
        }
    }
    Timer { interval: 80; repeat: true; running: deckWin.open && !Theme.reduceMotion && !deckWin.isPrism; onTriggered: deckWin.driftPhase += 0.03 }
    Timer { interval: Motion.liveFlipIntervalMs; repeat: true; running: deckWin.open && !Theme.reduceMotion; onTriggered: { deckWin._flipTick = (deckWin._flipTick + 1) % 3; deckWin.flipLive = !deckWin.flipLive; } }
    Timer { id: headerCycleTimer; interval: 3600; repeat: true; running: deckWin.open && !Theme.reduceMotion; onTriggered: headerSwapAnim.restart() }
    Timer { id: staggerTimer; interval: Theme.reduceMotion ? 0 : 40; repeat: true; onTriggered: { deckWin.revealStep += 1; if (deckWin.revealStep >= 6) staggerTimer.stop(); } }
    Timer { id: pushDecay; interval: 600; repeat: false; onTriggered: { deckWin._pushRight = 0; deckWin._pushLeft = 0; } }
    Timer { id: toggleRefreshTimer; interval: 900; repeat: false; onTriggered: deckWin.refreshLiveData() }

    SequentialAnimation {
        id: headerSwapAnim
        ParallelAnimation {
            NumberAnimation { target: headerWordText; property: "opacity"; to: 0.0; duration: 170; easing.type: Easing.InCubic }
            NumberAnimation { target: headerWordTx; property: "y"; to: -10; duration: 170; easing.type: Easing.InCubic }
        }
        ScriptAction { script: { deckWin.headerPhase = (deckWin.headerPhase + 1) % 3; headerWordTx.y = 10; } }
        ParallelAnimation {
            NumberAnimation { target: headerWordText; property: "opacity"; to: 1.0; duration: 220; easing.type: Easing.BezierSpline; easing.bezierCurve: Motion.settleCurve }
            NumberAnimation { target: headerWordTx; property: "y"; to: 0; duration: 220; easing.type: Easing.BezierSpline; easing.bezierCurve: Motion.settleCurve }
        }
    }

    function _startEnter() {
        exitAnim.stop();
        headerSwapAnim.stop();
        _animatingOut = false;
        turnOutActive = false;
        _clickedTile = null;
        _hoveredTile = null;
        _hovCx = -9999;
        _hovCy = -9999;
        _pushRight = 0;
        _pushLeft = 0;
        headerPhase = 0;
        pickUniqueWord();
        headerWordText.opacity = 1.0;
        headerWordTx.y = 0;
        panFlick.contentX = (prevView === "apps") ? Math.max(0, panFlick.contentWidth - panFlick.width) : 0;
        revealStep = Theme.reduceMotion ? 6 : 0;
        rootWrap.opacity = Theme.reduceMotion ? 1.0 : 0.0;
        contentTx.y = fromSearch ? (Math.round(height * 0.24) || 180) : 0;
        enterAnim.restart();
        if (!Theme.reduceMotion) staggerTimer.restart();
        refreshLiveData();
        resortPinned();
        kbScope.forceActiveFocus();
    }
    function _startExit() {
        enterAnim.stop();
        staggerTimer.stop();
        if (splashExpanded) {
            _animatingOut = true;
            turnOutActive = true;
            exitAnim.restart();
            return;
        }
        _animatingOut = true;
        turnOutActive = true;
        exitAnim.restart();
    }
    onOpenChanged: { if (open) _startEnter(); else if (!_animatingOut && rootWrap.opacity > 0.01) _startExit(); }
    Component.onCompleted: { if (open) _startEnter(); }

    ParallelAnimation {
        id: enterAnim
        NumberAnimation { target: contentTx; property: "y"; to: 0; duration: deckWin.animMs; easing.type: Easing.BezierSpline; easing.bezierCurve: Motion.settleCurve }
        NumberAnimation { target: rootWrap; property: "opacity"; to: 1.0; duration: deckWin.animMs; easing.type: Easing.OutCubic }
    }
    ParallelAnimation {
        id: exitAnim
        NumberAnimation { target: rootWrap; property: "opacity"; to: 0.0; duration: Theme.reduceMotion ? 0 : Motion.turnOutMs; easing.type: Easing.BezierSpline; easing.bezierCurve: Motion.turnOutCurve }
        onFinished: deckWin._animatingOut = false
    }

    // ── Reusable dense Metro tile component ───────────────────────────────────
    component MTile: Rectangle {
        id: mt
        property int colSpan: 1
        property int rowSpan: 1
        property int col: 0
        property int row: 0
        property string label: ""
        property string big: ""
        property string sub: ""
        property string logoApp: ""
        property color tileColor: deckWin.tileBg
        property bool accentFill: false
        property bool isFlipTile: false
        property bool hasKbFocus: false
        property string imgSrc: ""
        property int step: 1
        readonly property var _logoInfo: logoApp.length > 0 ? deckWin.resolveAppIcon(logoApp) : ({ src: "", isSymbolic: false })
        readonly property bool isLogoMode: logoApp.length > 0 && big.length === 0 && imgSrc.length === 0
        property real tiltX: 0
        property real tiltY: 0
        property real pressScale: 1.0
        property real turnAngle: 0
        readonly property real screenX: {
            const pt = mt.mapToItem(rootWrap, 0, 0);
            return pt ? pt.x : mt.x;
        }
        readonly property real screenY: {
            const pt = mt.mapToItem(rootWrap, 0, 0);
            return pt ? pt.y : mt.y;
        }
        readonly property bool isClicked: deckWin._clickedTile === mt
        readonly property bool isHovSelf: deckWin._hoveredTile === mt || mt.hasKbFocus
        readonly property var _pushInfo: Motion.calcHoverPush(
            mt.screenX + mt.width / 2, mt.screenY + mt.height / 2, mt.width, mt.height,
            deckWin._hovCx, deckWin._hovCy, deckWin._hovW, deckWin._hovH,
            isHovSelf
        )
        property real hovTx: _pushInfo.tx
        property real hovTy: _pushInfo.ty
        property real hovScale: _pushInfo.scale
        z: isHovSelf ? 8 : (mt.isClicked ? 10 : 0)
        signal clicked()
        signal rightClicked()

        x: col * (deckWin.u + deckWin.gap)
        y: row * (deckWin.u + deckWin.gap)
        width: colSpan * deckWin.u + (colSpan - 1) * deckWin.gap
        height: rowSpan * deckWin.u + (rowSpan - 1) * deckWin.gap
        color: accentFill ? Theme.accent : tileColor
        clip: true
        readonly property bool isColoredTile: accentFill || (deckWin.isPrism && tileColor !== deckWin.tileBg)
        border.width: (mt.hasKbFocus || mt.isHovSelf) ? 2 : (deckWin.isPrism ? 1 : 0)
        border.color: mt.hasKbFocus
            ? "#ffffff"
            : (mt.isHovSelf ? (mt.isColoredTile ? "#ffffff" : Theme.accent) : (deckWin.isPrism ? deckWin.tileBorder : "transparent"))
        opacity: isClicked ? 1.0 : ((deckWin.turnOutActive || deckWin.revealStep < step) ? 0.0 : 1.0)

        Behavior on opacity { NumberAnimation { duration: Theme.reduceMotion ? 0 : (deckWin.turnOutActive ? Motion.turnOutMs : 280); easing.type: Easing.BezierSpline; easing.bezierCurve: deckWin.turnOutActive ? Motion.turnOutCurve : Motion.settleCurve } }
        Behavior on tiltX { NumberAnimation { duration: Theme.reduceMotion ? 0 : Motion.tiltMs; easing.type: Easing.BezierSpline; easing.bezierCurve: Motion.settleCurve } }
        Behavior on tiltY { NumberAnimation { duration: Theme.reduceMotion ? 0 : Motion.tiltMs; easing.type: Easing.BezierSpline; easing.bezierCurve: Motion.settleCurve } }
        Behavior on pressScale { NumberAnimation { duration: Theme.reduceMotion ? 0 : Motion.tiltMs; easing.type: Easing.BezierSpline; easing.bezierCurve: Motion.settleCurve } }
        Behavior on hovTx { NumberAnimation { duration: Theme.reduceMotion ? 0 : Motion.hoverPushMs; easing.type: Easing.BezierSpline; easing.bezierCurve: Motion.settleCurve } }
        Behavior on hovTy { NumberAnimation { duration: Theme.reduceMotion ? 0 : Motion.hoverPushMs; easing.type: Easing.BezierSpline; easing.bezierCurve: Motion.settleCurve } }
        Behavior on hovScale { NumberAnimation { duration: Theme.reduceMotion ? 0 : Motion.hoverPushMs; easing.type: Easing.BezierSpline; easing.bezierCurve: Motion.settleCurve } }

        SequentialAnimation {
            id: mtTurnOutAnim
            PauseAnimation {
                duration: Theme.reduceMotion ? 0 : Math.max(0, Math.min(260, Math.round((deckWin.width - mt.screenX) * Motion.turnStaggerPerPx + mt.screenY * Motion.turnStaggerPerPx)))
            }
            NumberAnimation {
                target: mt; property: "turnAngle"
                to: Motion.turnOutDeg
                duration: Theme.reduceMotion ? 0 : Motion.turnOutMs
                easing.type: Easing.BezierSpline; easing.bezierCurve: Motion.turnOutCurve
            }
        }
        SequentialAnimation {
            id: mtTurnInAnim
            PauseAnimation {
                duration: Theme.reduceMotion ? 0 : Math.max(0, Math.min(260, Math.round(Math.max(0, mt.screenX) * Motion.turnStaggerPerPx + Math.max(0, mt.screenY) * Motion.turnStaggerPerPx)))
            }
            NumberAnimation {
                target: mt; property: "turnAngle"
                to: 0
                duration: Theme.reduceMotion ? 0 : Motion.turnInMs
                easing.type: Easing.BezierSpline; easing.bezierCurve: Motion.settleCurve
            }
        }
        Connections {
            target: deckWin
            function onTurnOutActiveChanged() {
                if (Theme.reduceMotion || mt.isClicked) { mt.turnAngle = 0; return; }
                if (deckWin.turnOutActive) {
                    mtTurnInAnim.stop();
                    mtTurnOutAnim.restart();
                } else if (deckWin.open) {
                    mtTurnOutAnim.stop();
                    mt.turnAngle = Motion.turnInDeg;
                    mtTurnInAnim.restart();
                }
            }
            function onOpenChanged() {
                if (deckWin.open) {
                    mtTurnOutAnim.stop();
                    if (Theme.reduceMotion) { mt.turnAngle = 0; return; }
                    mt.turnAngle = Motion.turnInDeg;
                    mtTurnInAnim.restart();
                }
            }
        }

        transform: [
            Translate { x: mt.hovTx; y: mt.hovTy },
            Scale { origin.x: mt.width / 2; origin.y: mt.height / 2; xScale: mt.pressScale * mt.hovScale; yScale: mt.pressScale * mt.hovScale },
            Rotation { origin.x: mt.width / 2; origin.y: mt.height / 2; axis { x: 0; y: 1; z: 0 } angle: mt.tiltY },
            Rotation { origin.x: mt.width / 2; origin.y: mt.height / 2; axis { x: 1; y: 0; z: 0 } angle: mt.tiltX },
            Rotation {
                origin.x: -mt.screenX; origin.y: mt.height / 2
                axis { x: 0; y: 1; z: 0 }
                angle: Theme.reduceMotion || mt.isClicked ? 0 : mt.turnAngle
            }
        ]

        // Soft top glass sheen in Prism mode
        Rectangle {
            visible: deckWin.isPrism
            anchors.fill: parent
            gradient: Gradient { GradientStop { position: 0.0; color: "#14ffffff" } GradientStop { position: 0.42; color: "#00ffffff" } }
        }
        // Optional thumbnail image (Latest Screenshot / Continue preview)
        Image {
            anchors.fill: parent
            source: mt.imgSrc
            fillMode: Image.PreserveAspectCrop
            asynchronous: true
            cache: false
            visible: mt.imgSrc.length > 0 && status === Image.Ready
            opacity: mt.accentFill ? 0.40 : 0.50
        }
        Rectangle {
            anchors.fill: parent
            visible: mt.imgSrc.length > 0
            gradient: Gradient { GradientStop { position: 0.0; color: "#22000000" } GradientStop { position: 1.0; color: "#bb000000" } }
        }

        // Centered app logo mode for 1x1 launcher tiles (~45% tile height, white tint if symbolic)
        Item {
            anchors.fill: parent
            visible: mt.isLogoMode
            Image {
                id: mtLogoImg
                anchors.centerIn: parent
                anchors.verticalCenterOffset: -Math.round(mt.height * 0.07)
                width: Math.round(mt.height * 0.45)
                height: width
                source: mt._logoInfo.src
                fillMode: Image.PreserveAspectFit
                asynchronous: true
                smooth: true
                visible: mt._logoInfo.src.length > 0 && status === Image.Ready && !mt._logoInfo.isSymbolic
            }
            Image {
                id: mtLogoSymSrc
                anchors.centerIn: parent
                anchors.verticalCenterOffset: -Math.round(mt.height * 0.07)
                width: Math.round(mt.height * 0.45)
                height: width
                source: mt._logoInfo.isSymbolic ? mt._logoInfo.src : ""
                fillMode: Image.PreserveAspectFit
                asynchronous: true
                smooth: true
                visible: false
            }
            MultiEffect {
                anchors.fill: mtLogoSymSrc
                source: mtLogoSymSrc
                visible: mt._logoInfo.isSymbolic && mtLogoSymSrc.status === Image.Ready
                colorization: 1.0
                colorizationColor: "#ffffff"
            }
            Text {
                anchors.centerIn: parent
                anchors.verticalCenterOffset: -Math.round(mt.height * 0.07)
                visible: mt._logoInfo.src.length === 0
                text: (mt.label || mt.logoApp || "?").charAt(0).toUpperCase()
                color: "#ffffff"
                font.family: Theme.fontDisplay
                font.pixelSize: Math.round(mt.height * 0.34)
                font.weight: Font.ExtraLight
            }
            Text {
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.bottom: parent.bottom
                anchors.leftMargin: 10
                anchors.rightMargin: 10
                anchors.bottomMargin: 9
                text: mt.label
                color: mt.accentFill ? "#f5f5f5" : "#d0d0d0"
                font.family: Theme.fontUi
                font.pixelSize: 12
                elide: Text.ElideRight
                horizontalAlignment: Text.AlignLeft
            }
        }

        ColumnLayout {
            visible: !mt.isLogoMode
            anchors.fill: parent
            anchors.leftMargin: 13; anchors.rightMargin: 13; anchors.topMargin: 11; anchors.bottomMargin: 11
            spacing: 2
            transform: Scale {
                origin.x: mt.width / 2; origin.y: mt.height / 2
                yScale: 1.0
                SequentialAnimation on yScale {
                    running: mt.isFlipTile && deckWin.flipLive && !Theme.reduceMotion
                    NumberAnimation { to: 0.0; duration: 310; easing.type: Easing.InOutCubic }
                    NumberAnimation { to: 1.0; duration: 310; easing.type: Easing.InOutCubic }
                }
            }
            Text {
                text: mt.label
                color: mt.accentFill ? "#f5f5f5" : "#c8c8c8"
                font.family: Theme.fontUi
                font.pixelSize: 13
                font.weight: Font.Normal
                elide: Text.ElideRight
                Layout.fillWidth: true
            }
            Item { Layout.fillHeight: true }
            Text {
                visible: mt.big.length > 0
                text: mt.big
                color: "#ffffff"
                font.family: Theme.fontDisplay
                font.pixelSize: (mt.colSpan >= 2 && mt.rowSpan >= 2)
                    ? Math.round(deckWin.u * 0.42)
                    : (mt.colSpan >= 2 ? Math.round(deckWin.u * 0.22) : Math.round(deckWin.u * 0.24))
                font.weight: Font.Light
                wrapMode: mt.colSpan >= 2 ? Text.WordWrap : Text.NoWrap
                maximumLineCount: mt.colSpan >= 2 ? 2 : 1
                elide: Text.ElideRight
                lineHeight: 1.08
                Layout.fillWidth: true
            }
            Item { Layout.fillHeight: true; visible: mt.big.length > 0 }
            Text {
                visible: mt.sub.length > 0
                text: mt.sub
                color: mt.accentFill ? "#f2f2f2" : "#bdbdbd"
                font.family: Theme.fontUi
                font.pixelSize: 12
                elide: Text.ElideRight
                Layout.fillWidth: true
            }
        }

        MouseArea {
            anchors.fill: parent
            hoverEnabled: true
            acceptedButtons: Qt.LeftButton | Qt.RightButton
            cursorShape: Qt.PointingHandCursor
            property real _px: 0; property real _py: 0; property bool _dragged: false
            onEntered: {
                if (Theme.reduceMotion) return;
                deckWin._hoveredTile = mt;
                deckWin._hovCx = mt.screenX + mt.width / 2;
                deckWin._hovCy = mt.screenY + mt.height / 2;
                deckWin._hovW = mt.width;
                deckWin._hovH = mt.height;
            }
            onExited: {
                if (deckWin._hoveredTile === mt) {
                    deckWin._hoveredTile = null;
                    deckWin._hovCx = -9999;
                    deckWin._hovCy = -9999;
                }
            }
            onPressed: (ev) => { _dragged = false; _px = ev.x; _py = ev.y; const t = Motion.calcTilt(ev.x, ev.y, mt.width, mt.height); mt.tiltX = t.rx; mt.tiltY = t.ry; mt.pressScale = t.scale; }
            onPositionChanged: (ev) => { if (pressed && !_dragged && Math.hypot(ev.x - _px, ev.y - _py) > Motion.dragCancelPx) { _dragged = true; mt.tiltX = 0; mt.tiltY = 0; mt.pressScale = 1.0; } }
            onReleased: { mt.tiltX = 0; mt.tiltY = 0; mt.pressScale = 1.0; }
            onCanceled: { mt.tiltX = 0; mt.tiltY = 0; mt.pressScale = 1.0; }
            onClicked: (ev) => {
                if (_dragged) return;
                if (ev.button === Qt.RightButton) { mt.rightClicked(); return; }
                const pt = mt.mapToItem(rootWrap, 0, 0);
                deckWin._clickedTile = mt;
                deckWin._lastTileRect = pt ? { x: pt.x, y: pt.y, w: mt.width, h: mt.height } : null;
                deckWin._lastTileColor = mt.accentFill ? Theme.accent : mt.tileColor;
                mt.clicked();
            }
        }
    }

    // ── PanelWindow ───────────────────────────────────────────────────────────
    visible: open || _animatingOut || rootWrap.opacity > 0.01
    anchors { top: true; bottom: true; left: true; right: true }
    margins.top: topMargin
    color: "transparent"
    WlrLayershell.layer: WlrLayer.Top
    WlrLayershell.exclusionMode: ExclusionMode.Ignore
    WlrLayershell.keyboardFocus: open ? WlrKeyboardFocus.OnDemand : WlrKeyboardFocus.None

    FocusScope {
        id: kbScope
        anchors.fill: parent
        focus: deckWin.open
        Keys.onEscapePressed: {
            if (deckWin.deckCtxOpen) deckWin.deckCtxOpen = false;
            else deckWin.goDesktop();
        }
        Keys.onPressed: (ev) => {
            const maxX = Math.max(0, panFlick.contentWidth - panFlick.width);
            if (ev.key === Qt.Key_Right) {
                if (panFlick.contentX >= maxX - 4) deckWin.goAllApps();
                else panFlick.contentX = Math.min(maxX, panFlick.contentX + 420);
                ev.accepted = true;
            } else if (ev.key === Qt.Key_Left) {
                if (panFlick.contentX <= 4) deckWin.goDesktop();
                else panFlick.contentX = Math.max(0, panFlick.contentX - 420);
                ev.accepted = true;
            } else if (ev.key === Qt.Key_Up) {
                deckWin.openSearch();
                ev.accepted = true;
            }
        }

        Rectangle {
            id: rootWrap
            anchors.fill: parent
            color: deckWin.isPrism ? "#0b101b" : (Theme.isDark ? "#000000" : Theme.bg)
            opacity: 0.0

            // Full-bleed blurred wallpaper backdrop (smooth Desktop <-> Deck transition!)
            Image {
                id: deckWallSrc
                anchors.fill: parent
                source: Theme.wallpaperPath.length === 0 ? "" : (Theme.wallpaperPath.startsWith("file://") ? Theme.wallpaperPath : ("file://" + Theme.wallpaperPath))
                fillMode: Image.PreserveAspectCrop
                asynchronous: true
                visible: false
            }
            MultiEffect {
                anchors.fill: parent
                source: deckWallSrc
                visible: Theme.wallpaperPath.length > 0 && deckWallSrc.status === Image.Ready
                blurEnabled: !Theme.reduceMotion
                blur: 0.78
                blurMax: 52
                autoPaddingEnabled: false
                opacity: 0.50
            }
            Rectangle {
                anchors.fill: parent
                color: deckWin.isPrism
                       ? (Theme.wallpaperPath.length > 0 ? "#cf080c14" : "#0b101b")
                       : (Theme.isDark ? (Theme.wallpaperPath.length > 0 ? "#e2000000" : "#000000") : "#f4f4f4")
            }

            // 1) Back layer: 14 faint large accent-tinted squares (0.18x parallax)
            Item {
                visible: !deckWin.isPrism && Theme.isDark
                anchors.fill: parent
                clip: true
                transform: Translate { x: -panFlick.contentX * 0.18 }
                Repeater {
                    model: 14
                    Rectangle {
                        readonly property var tops: [0.08, 0.55, 0.28]
                        readonly property var sizes: [180, 90, 260]
                        x: index * 310 + (index % 3) * 70
                        y: parent.height * tops[index % 3]
                        width: sizes[index % 3]
                        height: sizes[index % 3]
                        color: deckWin.bgSquareColor
                    }
                }
            }

            // Architectural vertical hairlines in Prism mode
            Row {
                visible: deckWin.isPrism
                anchors.fill: parent
                spacing: Math.max(120, Math.round(parent.width / 8))
                Repeater { model: 9; Rectangle { width: 1; height: parent.height; color: "#12ffffff" } }
            }

            // 2) Live drifting background typography (#drift layer from metro-motion2.html!)
            Column {
                visible: !deckWin.isPrism && Theme.isDark
                x: 32
                y: Math.round(parent.height * 0.36)
                spacing: -6
                Text {
                    text: (deckWin.activePlayer && deckWin.activePlayer.trackArtist ? deckWin.activePlayer.trackArtist : "CONCOURSE").toUpperCase()
                    color: deckWin.driftTextColor
                    font.family: Theme.fontDisplay
                    font.pixelSize: Math.max(60, Math.round(deckWin.height * 0.14))
                    font.weight: Font.Light
                    transform: Translate { x: (640 - panFlick.contentX) * 0.70 + (Theme.reduceMotion ? 0 : Math.sin(deckWin.driftPhase) * 34) }
                }
                Text {
                    text: (deckWin.activePlayer && deckWin.activePlayer.trackTitle ? deckWin.activePlayer.trackTitle : deckWin.weekdayStr).toLowerCase()
                    color: deckWin.driftTextColor
                    font.family: Theme.fontDisplay
                    font.pixelSize: Math.max(60, Math.round(deckWin.height * 0.14))
                    font.weight: Font.Light
                    transform: Translate { x: (640 - panFlick.contentX) * 0.45 + (Theme.reduceMotion ? 0 : Math.sin(deckWin.driftPhase + 2.0) * 40) }
                }
                Text {
                    text: (deckWin.continueWin ? (deckWin.continueWin.appId || "DESKTOP").split(".").pop() : "DESKTOP").toUpperCase()
                    color: deckWin.driftTextColor
                    font.family: Theme.fontDisplay
                    font.pixelSize: Math.max(60, Math.round(deckWin.height * 0.14))
                    font.weight: Font.Light
                    transform: Translate { x: (640 - panFlick.contentX) * 0.85 + (Theme.reduceMotion ? 0 : Math.sin(deckWin.driftPhase + 4.0) * 28) }
                }
            }

            // 3) Huge Header Word (0.30x parallax, rotating word -> "search" -> date; click opens Search!)
            Item {
                id: headLayer
                x: 56
                y: Math.round(deckWin.height * 0.015)
                width: headerWordText.implicitWidth + 16
                height: headerWordText.implicitHeight
                z: 40
                transform: Translate { id: headerWordTx; x: -panFlick.contentX * 0.30; y: 0 }

                Text {
                    id: headerWordText
                    text: deckWin.headerDisplayText
                    color: headerMa.containsMouse ? Theme.accentText : Theme.fg
                    font.family: Theme.fontDisplay
                    font.pixelSize: deckWin.heroSize
                    font.weight: Font.ExtraLight
                    font.letterSpacing: deckWin.isPrism ? -2 : -Math.round(deckWin.heroSize * 0.04)
                    Behavior on color { ColorAnimation { duration: 140 } }
                }
                MouseArea {
                    id: headerMa
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: deckWin.openSearch()
                }
            }

            // Right-edge time + date badge
            Column {
                anchors.top: parent.top
                anchors.right: parent.right
                anchors.topMargin: 22
                anchors.rightMargin: 48
                spacing: 2
                z: 40
                Text { anchors.right: parent.right; text: deckWin.timeStr; color: Theme.fg; font.family: Theme.fontDisplay; font.pixelSize: 28; font.weight: Font.Light }
                Text { anchors.right: parent.right; text: deckWin.dateStr; color: deckWin.dimFg; font.family: Theme.fontMono; font.pixelSize: 12 }
            }

            // Right-click background context menu trigger
            MouseArea {
                anchors.fill: parent
                acceptedButtons: Qt.RightButton
                z: 1
                onClicked: (ev) => {
                    deckWin.deckCtxX = Math.min(deckWin.width - 210, ev.x);
                    deckWin.deckCtxY = Math.min(deckWin.height - 230, ev.y);
                    deckWin.deckCtxOpen = true;
                }
            }

            // 4) Horizontal Panorama Strip: [ now ]  [ music ]  [ recent apps ]  [ widgets ]
            Item {
                id: contentWrap
                anchors.fill: parent
                z: 10
                transform: Translate { id: contentTx; y: 0 }

                // Coherent spatial gestures matching map: Search ↑ | Desktop ← Deck → All Apps
                Timer { id: pullDecay; interval: 420; repeat: false; onTriggered: deckWheel._pullDownAcc = 0 }
                WheelHandler {
                    id: deckWheel
                    target: null
                    property real _pullDownAcc: 0
                    acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
                    onWheel: (event) => {
                        const pdy = event.pixelDelta.y;
                        const pdx = event.pixelDelta.x;
                        const ady = event.angleDelta.y;
                        const adx = event.angleDelta.x;
                        const isTouchpad = (Math.abs(pdx) > 0 || Math.abs(pdy) > 0);
                        const maxX = Math.max(0, panFlick.contentWidth - panFlick.width);

                        // On touchpad with vertical pull-down gesture (fingers down = Search sits above Deck)
                        if (isTouchpad && Math.abs(pdy) > Math.abs(pdx) * 1.4 && pdy > 0) {
                            _pullDownAcc += pdy;
                            pullDecay.restart();
                            if (_pullDownAcc >= 140) {
                                _pullDownAcc = 0;
                                deckWin.openSearch();
                            }
                            event.accepted = true;
                            return;
                        }
                        _pullDownAcc = 0;

                        const d = isTouchpad
                            ? (Math.abs(pdx) > Math.abs(pdy) ? pdx : pdy)
                            : (Math.abs(adx) > Math.abs(ady) ? adx : ady);
                        if (Math.abs(d) < 1) return;

                        pushDecay.restart();
                        if (d < 0 && panFlick.contentX >= maxX - 4) {
                            deckWin._pushRight += 1;
                            deckWin._pushLeft = 0;
                            if (deckWin._pushRight >= 4) {
                                deckWin._pushRight = 0;
                                deckWin.goAllApps();
                            }
                        } else if (d > 0 && panFlick.contentX <= 4) {
                            deckWin._pushLeft += 1;
                            deckWin._pushRight = 0;
                            if (deckWin._pushLeft >= 4) {
                                deckWin._pushLeft = 0;
                                deckWin.goDesktop();
                            }
                        } else {
                            deckWin._pushRight = 0;
                            deckWin._pushLeft = 0;
                            const mult = isTouchpad ? 2.1 : 2.6;
                            panFlick.contentX = Math.max(0, Math.min(maxX, panFlick.contentX - d * mult));
                        }
                        event.accepted = true;
                    }
                }

                PinchHandler {
                    target: null
                    property bool _fired: false
                    onActiveChanged: { if (!active) _fired = false; }
                    onActiveScaleChanged: {
                        if (_fired || !active) return;
                        if (activeScale < 0.78) {
                            _fired = true;
                            deckWin.goDesktop();
                        } else if (activeScale > 1.25) {
                            _fired = true;
                            deckWin.openSearch();
                        }
                    }
                }

                Flickable {
                    id: panFlick
                    anchors.fill: parent
                    contentWidth: stripRow.width + 180
                    contentHeight: height
                    flickableDirection: Flickable.HorizontalFlick
                    flickDeceleration: 1800
                    maximumFlickVelocity: 4500
                    clip: true
                    boundsBehavior: Flickable.StopAtBounds
                    Behavior on contentX {
                        enabled: !panFlick.dragging && !panFlick.flicking && !Theme.reduceMotion
                        NumberAnimation { duration: 95; easing.type: Easing.OutCubic }
                    }

                    Row {
                        id: stripRow
                        x: 64
                        y: deckWin.secTopY
                        spacing: 96

                        // ═════════════════════════════════════════════════════
                        // SECTION 1: NOW (dense 5-row grid + integrated pinned tiles + sort bar)
                        // ═════════════════════════════════════════════════════
                        Column {
                            spacing: 8
                            Row {
                                spacing: 18
                                Text {
                                    text: "now"
                                    color: Theme.fg
                                    font.family: Theme.fontDisplay
                                    font.pixelSize: deckWin.secTitleSize
                                    font.weight: Font.Light
                                }
                                Row {
                                    anchors.bottom: parent.bottom
                                    anchors.bottomMargin: 5
                                    spacing: 4
                                    visible: deckWin._sortedPinned.length > 0
                                    Repeater {
                                        model: ["smart", "recent", "most used", "a-z"]
                                        delegate: Rectangle {
                                            readonly property bool active: deckWin.sortMode === modelData
                                            width: sLbl.implicitWidth + 16
                                            height: 24
                                            color: active ? Theme.accent : "#242424"
                                            Text {
                                                id: sLbl
                                                anchors.centerIn: parent
                                                text: modelData
                                                color: active ? ((0.299 * Theme.accent.r + 0.587 * Theme.accent.g + 0.114 * Theme.accent.b) > 0.52 ? "#000000" : "#ffffff") : "#cfcfcf"
                                                font.family: Theme.fontUi
                                                font.pixelSize: 12
                                            }
                                            MouseArea {
                                                anchors.fill: parent
                                                cursorShape: Qt.PointingHandCursor
                                                onClicked: { deckWin.sortMode = modelData; deckWin.resortPinned(); }
                                            }
                                        }
                                    }
                                }
                            }
                            Item {
                                readonly property int pinCols: deckWin._sortedPinned.length > 0 ? Math.ceil(deckWin._sortedPinned.length / 5) : 0
                                readonly property int cols: 10 + pinCols
                                width: cols * (deckWin.u + deckWin.gap) - deckWin.gap
                                height: 5 * (deckWin.u + deckWin.gap) - deckWin.gap

                                // Col 0-1
                                MTile { col: 0; row: 0; colSpan: 2; rowSpan: 2; step: 1; accentFill: true
                                        label: deckWin.continueWin ? (deckWin.continueWin.appId || "continue").split(".").pop().toLowerCase() : "tunnel"
                                        big: deckWin.continueWin ? "" : "~ $"
                                        sub: deckWin.continueWin ? (deckWin.continueWin.title || "continue where you left off") : "continue where you left off"
                                        imgSrc: deckWin.continuePreviewUrl
                                        onClicked: { if (deckWin.continueWin) deckWin.resumeWindow(String(deckWin.continueWin.id)); else deckWin.launchBuiltin("tunnel"); } }
                                MTile { col: 0; row: 2; colSpan: 2; rowSpan: 1; step: 2; tileColor: deckWin.isPrism ? "#6e1c47" : deckWin.tileBg
                                        label: "now playing"
                                        big: (deckWin.activePlayer && deckWin.activePlayer.trackTitle) ? deckWin.cleanTrackTitle(deckWin.activePlayer.trackTitle) : "nothing"
                                        sub: (deckWin.activePlayer && deckWin.activePlayer.trackArtist) ? deckWin.cleanTrackArtist(deckWin.activePlayer.trackArtist) : "right-click for pulse"
                                        onClicked: { if (deckWin.activePlayer && deckWin.activePlayer.canTogglePlaying) deckWin.activePlayer.togglePlaying(); else deckWin.launchBuiltin("pulse"); }
                                        onRightClicked: deckWin.launchBuiltin("pulse") }
                                MTile { col: 0; row: 3; step: 2; tileColor: deckWin.isPrism ? "#214b7d" : deckWin.tileBg
                                        label: "clock"; big: deckWin.timeStr; sub: deckWin.weekdayStr
                                        onClicked: deckWin.launchBuiltin("chronos")
                                        onRightClicked: deckWin.launchBuiltin("control") }
                                MTile { col: 1; row: 3; step: 2; tileColor: deckWin.isPrism ? "#1e5c2c" : deckWin.tileBg
                                        label: deckWin.hasBattery ? "battery" : "storage"
                                        big: deckWin.hasBattery ? (deckWin.batteryPct + "%") : deckWin.storageFree
                                        sub: deckWin.hasBattery ? (deckWin.onAcPower ? "plugged in" : "on battery") : "free"
                                        onClicked: deckWin.launchBuiltin("control")
                                        onRightClicked: deckWin.launchBuiltin("control") }
                                MTile { col: 0; row: 4; step: 3; tileColor: deckWin.isPrism ? "#17566e" : deckWin.tileBg
                                        label: "cpu"; big: (deckWin.sysMon ? deckWin.sysMon.cpuPercent : 0) + "%"; sub: "ram " + (deckWin.sysMon ? deckWin.sysMon.ramPercent : 0) + "%"
                                        onClicked: deckWin.launchBuiltin("control")
                                        onRightClicked: deckWin.launchBuiltin("control") }
                                MTile { col: 1; row: 4; step: 3; tileColor: deckWin.isPrism ? "#214b7d" : deckWin.tileBg
                                        label: "alarm"; big: deckWin.nextAlarmText; sub: deckWin.nextAlarmSub
                                        onClicked: deckWin.launchBuiltin("chronos")
                                        onRightClicked: deckWin.launchBuiltin("control") }

                                // Col 2-3
                                MTile { col: 2; row: 0; colSpan: 2; step: 2; isFlipTile: true; tileColor: deckWin.isPrism ? "#6e340e" : deckWin.tileBg
                                        label: "recent"
                                        big: deckWin.activity.recent ? deckWin.activity.recent.title : "no files"
                                        sub: deckWin.activity.recent ? deckWin.activity.recent.subtitle : "empty"
                                        onClicked: { if (deckWin.activity.recent && deckWin.activity.recent.action) deckWin.openRecentFile(deckWin.activity.recent.action); else deckWin.launchBuiltin("index"); } }
                                MTile { col: 2; row: 1; colSpan: 2; step: 3; tileColor: deckWin.isPrism ? "#4d3812" : deckWin.tileBg
                                        label: "index"; big: deckWin.desktopCount + " items"; sub: "desktop"
                                        onClicked: deckWin.launchBuiltin("index") }
                                MTile { col: 2; row: 2; step: 3; tileColor: deckWin.isPrism ? "#1e5c2c" : deckWin.tileBg
                                        logoApp: "lens"; label: "lens"; onClicked: deckWin.launchBuiltin("lens") }
                                MTile { col: 3; row: 2; step: 3; tileColor: deckWin.isPrism ? "#17566e" : deckWin.tileBg
                                        logoApp: "control"; label: "control"; onClicked: deckWin.launchBuiltin("control") }
                                MTile { col: 2; row: 3; colSpan: 2; rowSpan: 2; step: 4; isFlipTile: true; tileColor: deckWin.isPrism ? "#2c244d" : deckWin.tileBg
                                        label: "screenshots"
                                        big: deckWin.activity.screenshots ? deckWin.activity.screenshots.title : "—"
                                        sub: deckWin.activity.screenshots ? deckWin.activity.screenshots.subtitle : "no screenshots"
                                        imgSrc: (deckWin.activity.screenshots && deckWin.activity.screenshots.image) ? ("file://" + deckWin.activity.screenshots.image) : ""
                                        onClicked: { if (deckWin.activity.screenshots && deckWin.activity.screenshots.action) deckWin.openRecentFile(deckWin.activity.screenshots.action); else deckWin.launchBuiltin("index"); } }

                                // Col 4-5
                                MTile { col: 4; row: 0; colSpan: 2; step: 4; tileColor: deckWin.isPrism ? "#4c2270" : deckWin.tileBg
                                        label: "notes"
                                        big: deckWin.activity.notes ? deckWin.activity.notes.title : "notes"
                                        sub: deckWin.activity.notes ? ("manifest · " + deckWin.activity.notes.subtitle) : "manifest"
                                        onClicked: { if (deckWin.activity.notes && deckWin.activity.notes.action) deckWin.openRecentFile(deckWin.activity.notes.action); else deckWin.launchBuiltin("manifest"); } }
                                MTile { col: 4; row: 1; step: 4; tileColor: deckWin.isPrism ? "#214b7d" : deckWin.tileBg
                                        logoApp: "firefox"; label: "firefox"; onClicked: deckWin.launchByName("firefox") }
                                MTile { col: 5; row: 1; step: 4; tileColor: deckWin.isPrism ? "#2c2f6e" : deckWin.tileBg
                                        logoApp: "discord"; label: "discord"; onClicked: deckWin.launchByName("discord") }
                                MTile { col: 4; row: 2; colSpan: 2; step: 4; isFlipTile: true; tileColor: deckWin.isPrism ? "#2c3f54" : deckWin.tileBg
                                        label: "clipboard"
                                        big: deckWin.clipboardEntries.length > 0 ? String(deckWin.clipboardEntries[0]).replace(/\s+/g, " ").trim() : "empty"
                                        sub: deckWin.clipboardEntries.length > 0 ? "click to copy" : "clipboard"
                                        onClicked: { if (deckWin.clipboardEntries.length > 0) { SoundEngine.play("press"); Quickshell.execDetached(["wl-copy", String(deckWin.clipboardEntries[0])]); } } }
                                MTile { col: 4; row: 3; step: 5; tileColor: deckWin.isPrism ? "#174b6e" : deckWin.tileBg
                                        accentFill: deckWin.netTitle === "on"
                                        label: "wifi"; big: deckWin.netTitle; sub: deckWin.netSub || "right-click settings"
                                        onClicked: {
                                            const turnOff = (deckWin.netTitle === "on");
                                            Quickshell.execDetached(["nmcli", "radio", "wifi", turnOff ? "off" : "on"]);
                                            deckWin.netTitle = turnOff ? "off" : "on";
                                            toggleRefreshTimer.restart();
                                        }
                                        onRightClicked: deckWin.launchBuiltin("control") }
                                MTile { col: 5; row: 3; step: 5; tileColor: deckWin.isPrism ? "#273370" : deckWin.tileBg
                                        accentFill: deckWin.btTitle === "on"
                                        label: "bt"; big: deckWin.btTitle; sub: deckWin.btSub || "right-click settings"
                                        onClicked: {
                                            const turnOff = (deckWin.btTitle === "on");
                                            Quickshell.execDetached(["bluetoothctl", "power", turnOff ? "off" : "on"]);
                                            deckWin.btTitle = turnOff ? "off" : "on";
                                            toggleRefreshTimer.restart();
                                        }
                                        onRightClicked: deckWin.launchBuiltin("control") }
                                MTile { col: 4; row: 4; step: 5; tileColor: deckWin.isPrism ? "#14574e" : deckWin.tileBg
                                        accentFill: deckWin.micMuted
                                        label: "mic"; big: deckWin.micMuted ? "mute" : (deckWin.micPct + "%"); sub: "right-click settings"
                                        onClicked: {
                                            Quickshell.execDetached(["wpctl", "set-mute", "@DEFAULT_AUDIO_SOURCE@", "toggle"]);
                                            deckWin.micMuted = !deckWin.micMuted;
                                            toggleRefreshTimer.restart();
                                        }
                                        onRightClicked: deckWin.launchBuiltin("control") }
                                MTile { col: 5; row: 4; step: 5; tileColor: deckWin.isPrism ? "#14574e" : deckWin.tileBg
                                        label: "uptime"; big: deckWin.uptimeText; sub: "linux"
                                        onClicked: deckWin.launchBuiltin("control")
                                        onRightClicked: deckWin.launchBuiltin("control") }

                                // Col 6-7
                                MTile { col: 6; row: 0; colSpan: 2; step: 5; tileColor: deckWin.isPrism ? "#1e5c2c" : deckWin.tileBg
                                        label: "storage"; big: deckWin.storageFree; sub: deckWin.storageTotal ? (deckWin.storagePct + "% of " + deckWin.storageTotal) : "free"
                                        onClicked: deckWin.launchBuiltin("index") }
                                MTile { col: 6; row: 1; colSpan: 2; step: 5; tileColor: deckWin.isPrism ? "#6b3908" : deckWin.tileBg
                                        label: "notifications"
                                        big: (deckWin.notifications && deckWin.notifications.length > 0) ? (deckWin.notifications.length + " unread") : "clear"
                                        sub: (deckWin.notifications && deckWin.notifications.length > 0) ? (deckWin.notifications[0].title || "") : "all caught up"
                                        onClicked: { if (deckWin.notifications && deckWin.notifications.length > 0) deckWin.dismissNotification(0); } }
                                MTile { col: 6; row: 2; step: 5; tileColor: deckWin.isPrism ? "#1c2f4f" : deckWin.tileBg
                                        logoApp: "steam"; label: "steam"; onClicked: deckWin.launchByName("steam") }
                                MTile { col: 7; row: 2; step: 5; tileColor: deckWin.isPrism ? "#4c2270" : deckWin.tileBg
                                        logoApp: deckWin.activity.obs ? "" : "obs"
                                        label: "obs"
                                        big: deckWin.activity.obs ? deckWin.activity.obs.title : ""
                                        sub: deckWin.activity.obs ? deckWin.activity.obs.subtitle : ""
                                        onClicked: { if (deckWin.activity.obs && deckWin.activity.obs.action) deckWin.openRecentFile(deckWin.activity.obs.action); else deckWin.launchByName("obs"); } }
                                MTile { col: 6; row: 3; colSpan: 2; rowSpan: 2; step: 5; tileColor: deckWin.isPrism ? "#2a3548" : "#2e2e2e"
                                        label: "all apps"; big: String(deckWin.appCount); sub: "browse installed →"
                                        onClicked: deckWin.goAllApps() }

                                // Col 8-9: Activity Index Live Tiles (fall back to clean logos when empty)
                                MTile { col: 8; row: 0; step: 5; tileColor: deckWin.isPrism ? "#214b7d" : deckWin.tileBg
                                        logoApp: deckWin.activity.freecad ? "" : "freecad"
                                        label: "freecad"
                                        big: deckWin.activity.freecad ? deckWin.activity.freecad.title : ""
                                        sub: deckWin.activity.freecad ? deckWin.activity.freecad.subtitle : ""
                                        onClicked: { if (deckWin.activity.freecad && deckWin.activity.freecad.action) deckWin.openRecentFile(deckWin.activity.freecad.action); else deckWin.launchByName("freecad"); } }
                                MTile { col: 9; row: 0; step: 5; tileColor: deckWin.isPrism ? "#1e5c2c" : deckWin.tileBg
                                        logoApp: deckWin.activity.kicad ? "" : "kicad"
                                        label: "kicad"
                                        big: deckWin.activity.kicad ? deckWin.activity.kicad.title : ""
                                        sub: deckWin.activity.kicad ? deckWin.activity.kicad.subtitle : ""
                                        onClicked: { if (deckWin.activity.kicad && deckWin.activity.kicad.action) deckWin.openRecentFile(deckWin.activity.kicad.action); else deckWin.launchByName("kicad"); } }
                                MTile { col: 8; row: 1; colSpan: 2; step: 5; tileColor: deckWin.isPrism ? "#4d2308" : deckWin.tileBg
                                        logoApp: deckWin.activity.games ? "" : "steam"
                                        label: "games"
                                        big: deckWin.activity.games ? deckWin.activity.games.title : ""
                                        sub: deckWin.activity.games ? deckWin.activity.games.subtitle : ""
                                        imgSrc: (deckWin.activity.games && deckWin.activity.games.image) ? ("file://" + deckWin.activity.games.image) : ""
                                        onClicked: { if (deckWin.activity.games && deckWin.activity.games.action) { SoundEngine.play("snap"); Quickshell.execDetached(["xdg-open", deckWin.activity.games.action]); } else deckWin.launchByName("steam"); } }
                                MTile { col: 8; row: 2; colSpan: 2; step: 5; tileColor: deckWin.isPrism ? "#17566e" : deckWin.tileBg
                                        label: "downloads"
                                        big: deckWin.activity.downloads ? deckWin.activity.downloads.title : "empty"
                                        sub: deckWin.activity.downloads ? deckWin.activity.downloads.subtitle : "downloads"
                                        onClicked: { if (deckWin.activity.downloads && deckWin.activity.downloads.action) deckWin.openRecentFile(deckWin.activity.downloads.action); else deckWin.launchBuiltin("index"); } }
                                MTile { col: 8; row: 3; step: 5; tileColor: deckWin.isPrism ? "#6e1c47" : deckWin.tileBg
                                        logoApp: deckWin.activity.krita ? "" : "krita"
                                        label: "krita"
                                        big: deckWin.activity.krita ? deckWin.activity.krita.title : ""
                                        sub: deckWin.activity.krita ? deckWin.activity.krita.subtitle : ""
                                        imgSrc: (deckWin.activity.krita && deckWin.activity.krita.image) ? ("file://" + deckWin.activity.krita.image) : ""
                                        onClicked: { if (deckWin.activity.krita && deckWin.activity.krita.action) deckWin.openRecentFile(deckWin.activity.krita.action); else deckWin.launchByName("krita"); } }
                                MTile { col: 9; row: 3; step: 5; tileColor: deckWin.isPrism ? "#4c2270" : deckWin.tileBg
                                        logoApp: "pulse"; label: "pulse"; onClicked: deckWin.launchBuiltin("pulse") }
                                MTile { col: 8; row: 4; colSpan: 2; step: 5; tileColor: deckWin.isPrism ? "#2c3f54" : deckWin.tileBg
                                        label: "search"; big: "super+space"; sub: "apps · files · math"
                                        onClicked: deckWin.openSearch() }

                                // Integrated Pinned Tiles (columns 10+, sorted on open)
                                Repeater {
                                    model: deckWin._sortedPinned
                                    delegate: MTile {
                                        readonly property var pTile: modelData.tile
                                        readonly property string pKey: String((pTile && (pTile.appId || pTile.name)) || "").toLowerCase().replace(/\.desktop$/i, "").replace(/^concourse-/, "")
                                        readonly property var pAct: deckWin.activity[pKey] || null
                                        col: 10 + Math.floor(index / 5)
                                        row: index % 5
                                        step: 5
                                        tileColor: deckWin.isPrism ? (pTile.color || Theme.accent) : deckWin.tileBg
                                        logoApp: pAct ? "" : (pTile.appId || pTile.name || "")
                                        label: (pTile.name || "app").toLowerCase()
                                        big: pAct ? pAct.title : ""
                                        sub: pAct ? pAct.subtitle : ""
                                        imgSrc: (pAct && pAct.image) ? ("file://" + pAct.image) : ""
                                        onClicked: {
                                            if (pAct && pAct.action) deckWin.openRecentFile(pAct.action);
                                            else deckWin.launchPinned(pTile);
                                        }
                                        onRightClicked: deckWin.removePinned(modelData.origIdx)
                                    }
                                }
                            }
                        }

                        // ═════════════════════════════════════════════════════
                        // SECTION 2: MUSIC (accent when playing + album cover + separate control tiles)
                        // ═════════════════════════════════════════════════════
                        Column {
                            readonly property bool isPlayingNow: deckWin.activePlayer !== null && deckWin.activePlayer.isPlaying
                            readonly property bool darkOnAcc: (0.299 * Theme.accent.r + 0.587 * Theme.accent.g + 0.114 * Theme.accent.b) > 0.52
                            spacing: 8
                            width: 4 * (deckWin.u + deckWin.gap) - deckWin.gap
                            Text {
                                text: "music"
                                color: Theme.fg
                                font.family: Theme.fontDisplay
                                font.pixelSize: deckWin.secTitleSize
                                font.weight: Font.Light
                            }
                            Item {
                                width: 4 * (deckWin.u + deckWin.gap) - deckWin.gap
                                height: 5 * (deckWin.u + deckWin.gap) - deckWin.gap

                                // Hero Album Cover + Playing State (accent when playing, neutral when paused!)
                                Rectangle {
                                    id: musicHeroCard
                                    readonly property bool isPlayingNow: deckWin.activePlayer !== null && deckWin.activePlayer.isPlaying
                                    x: 0; y: 0
                                    width: 2 * deckWin.u + deckWin.gap
                                    height: 2 * deckWin.u + deckWin.gap
                                    color: isPlayingNow ? Theme.accent : deckWin.tileBg
                                    border.width: mHeroMa.containsMouse ? 2 : 0
                                    border.color: isPlayingNow ? "#ffffff" : Theme.accent
                                    clip: true
                                    Image {
                                        anchors.fill: parent
                                        source: (deckWin.activePlayer && deckWin.activePlayer.trackArtUrl) ? deckWin.activePlayer.trackArtUrl : ""
                                        fillMode: Image.PreserveAspectCrop
                                        asynchronous: true
                                        visible: source.toString().length > 0 && status === Image.Ready
                                        opacity: (deckWin.activePlayer !== null && deckWin.activePlayer.isPlaying) ? 0.52 : 0.72
                                    }
                                    // Accent wash when playing so green/accent state reads clearly even over album art
                                    Rectangle {
                                        anchors.fill: parent
                                        visible: deckWin.activePlayer !== null && deckWin.activePlayer.isPlaying
                                        color: Theme.accent
                                        opacity: 0.42
                                    }
                                    Rectangle {
                                        anchors.fill: parent
                                        gradient: Gradient {
                                            GradientStop { position: 0.0; color: "#18000000" }
                                            GradientStop { position: 1.0; color: "#aa000000" }
                                        }
                                    }
                                    ColumnLayout {
                                        anchors.fill: parent
                                        anchors.margins: 14
                                        spacing: 2
                                        Text {
                                            text: deckWin.activePlayer ? (deckWin.activePlayer.isPlaying ? "playing" : "paused") : "pulse"
                                            color: "#ffffff"
                                            font.family: Theme.fontUi
                                            font.pixelSize: 12
                                            font.weight: Font.Normal
                                        }
                                        Item { Layout.fillHeight: true }
                                        Text {
                                            Layout.fillWidth: true
                                            text: (deckWin.activePlayer && deckWin.activePlayer.trackTitle) ? deckWin.cleanTrackTitle(deckWin.activePlayer.trackTitle) : "nothing playing"
                                            color: "#ffffff"
                                            font.family: Theme.fontDisplay
                                            font.pixelSize: Math.round(deckWin.u * 0.22)
                                            font.weight: Font.Light
                                            wrapMode: Text.WordWrap
                                            maximumLineCount: 2
                                            elide: Text.ElideRight
                                        }
                                        Text {
                                            Layout.fillWidth: true
                                            text: (deckWin.activePlayer && deckWin.activePlayer.trackArtist) ? deckWin.cleanTrackArtist(deckWin.activePlayer.trackArtist) : "open pulse"
                                            color: "#e6ffffff"
                                            font.family: Theme.fontUi
                                            font.pixelSize: 12
                                            elide: Text.ElideRight
                                        }
                                    }
                                    MouseArea {
                                        id: mHeroMa
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: {
                                            if (deckWin.activePlayer && deckWin.activePlayer.canTogglePlaying) deckWin.activePlayer.togglePlaying();
                                            else deckWin.launchBuiltin("pulse");
                                        }
                                    }
                                }

                                // Separate player control tiles
                                MTile { col: 2; row: 0; colSpan: 1; rowSpan: 1; step: 3
                                        tileColor: deckWin.isPrism ? "#4c2270" : deckWin.tileBg
                                        label: "previous"; big: "←"; sub: "prev"
                                        onClicked: { if (deckWin.activePlayer && deckWin.activePlayer.canGoPrevious) deckWin.activePlayer.previous(); } }
                                MTile { col: 3; row: 0; colSpan: 1; rowSpan: 1; step: 3
                                        accentFill: deckWin.activePlayer !== null && deckWin.activePlayer.isPlaying
                                        tileColor: deckWin.isPrism ? "#1e5c2c" : deckWin.tileBg
                                        label: (deckWin.activePlayer && deckWin.activePlayer.isPlaying) ? "pause" : "play"
                                        big: (deckWin.activePlayer && deckWin.activePlayer.isPlaying) ? "❚❚" : "▶"
                                        sub: ""
                                        onClicked: {
                                            if (deckWin.activePlayer && deckWin.activePlayer.canTogglePlaying) deckWin.activePlayer.togglePlaying();
                                            else deckWin.launchBuiltin("pulse");
                                        } }
                                MTile { col: 2; row: 1; colSpan: 1; rowSpan: 1; step: 4
                                        tileColor: deckWin.isPrism ? "#17566e" : deckWin.tileBg
                                        label: "next"; big: "→"; sub: "next"
                                        onClicked: { if (deckWin.activePlayer && deckWin.activePlayer.canGoNext) deckWin.activePlayer.next(); } }
                                MTile { col: 3; row: 1; colSpan: 1; rowSpan: 1; step: 4
                                        tileColor: deckWin.isPrism ? "#214b7d" : deckWin.tileBg
                                        logoApp: "pulse"; label: "pulse"
                                        onClicked: deckWin.launchBuiltin("pulse") }

                                // Seekable progress tile (4x1)
                                Rectangle {
                                    x: 0
                                    y: 2 * (deckWin.u + deckWin.gap)
                                    width: 4 * deckWin.u + 3 * deckWin.gap
                                    height: deckWin.u
                                    color: deckWin.tileBg
                                    ColumnLayout {
                                        anchors.fill: parent
                                        anchors.margins: 14
                                        spacing: 8
                                        RowLayout {
                                            Layout.fillWidth: true
                                            Text { text: "position"; color: "#c8c8c8"; font.family: Theme.fontUi; font.pixelSize: 12 }
                                            Item { Layout.fillWidth: true }
                                            Text {
                                                text: deckWin.activePlayer
                                                    ? (deckWin.fmtDur(deckWin.mprisPosSec) + (deckWin.activePlayer.length > 0 ? (" / " + deckWin.fmtDur(deckWin.activePlayer.length)) : ""))
                                                    : "00:00 / 00:00"
                                                color: deckWin.dimFg
                                                font.family: Theme.fontMono
                                                font.pixelSize: 12
                                            }
                                        }
                                        Item {
                                            Layout.fillWidth: true
                                            height: 22
                                            Rectangle {
                                                anchors.verticalCenter: parent.verticalCenter
                                                width: parent.width
                                                height: 6
                                                color: "#383838"
                                                Rectangle {
                                                    readonly property real len: (deckWin.activePlayer && deckWin.activePlayer.length > 0) ? deckWin.activePlayer.length : 0
                                                    width: len > 0 ? parent.width * Math.max(0, Math.min(1, deckWin.mprisPosSec / len)) : 0
                                                    height: parent.height
                                                    color: (deckWin.activePlayer !== null && deckWin.activePlayer.isPlaying) ? Theme.accent : "#888888"
                                                }
                                            }
                                            MouseArea {
                                                anchors.fill: parent
                                                cursorShape: Qt.PointingHandCursor
                                                onClicked: (ev) => {
                                                    if (!deckWin.activePlayer || !deckWin.activePlayer.canSeek || !(deckWin.activePlayer.length > 0)) return;
                                                    const frac = Math.max(0, Math.min(1, ev.x / width));
                                                    const target = frac * deckWin.activePlayer.length;
                                                    deckWin.activePlayer.position = target;
                                                    deckWin.mprisPosSec = target;
                                                }
                                            }
                                        }
                                    }
                                }

                                // Recently played tile (4x2)
                                Rectangle {
                                    x: 0
                                    y: 3 * (deckWin.u + deckWin.gap)
                                    width: 4 * deckWin.u + 3 * deckWin.gap
                                    height: 2 * deckWin.u + deckWin.gap
                                    color: deckWin.tileBg
                                    clip: true
                                    ColumnLayout {
                                        anchors.fill: parent
                                        anchors.margins: 14
                                        spacing: 6
                                        Text { text: "recently played"; color: "#c8c8c8"; font.family: Theme.fontUi; font.pixelSize: 12 }
                                        Text {
                                            visible: deckWin._musicHistory.length === 0
                                            text: "play a few tracks to build history"
                                            color: deckWin.dimFg
                                            font.family: Theme.fontUi
                                            font.pixelSize: 13
                                        }
                                        Repeater {
                                            model: deckWin._musicHistory
                                            delegate: RowLayout {
                                                Layout.fillWidth: true
                                                Text { text: modelData.title; color: "#e8e8e8"; font.family: Theme.fontUi; font.pixelSize: 14; font.weight: Font.Light; elide: Text.ElideRight; Layout.fillWidth: true }
                                                Text { text: modelData.artist; color: deckWin.dimFg; font.family: Theme.fontUi; font.pixelSize: 12; elide: Text.ElideRight }
                                            }
                                        }
                                        Item { Layout.fillHeight: true }
                                    }
                                }
                            }
                        }

                        // ═════════════════════════════════════════════════════
                        // SECTION 3: RECENT APPS (big ExtraLight list + all apps →)
                        // ═════════════════════════════════════════════════════
                        Column {
                            spacing: 8
                            width: 300
                            Text {
                                text: "recent apps"
                                color: Theme.fg
                                font.family: Theme.fontDisplay
                                font.pixelSize: deckWin.secTitleSize
                                font.weight: Font.Light
                            }
                            Column {
                                spacing: 2
                                Repeater {
                                    model: deckWin.recentAppNames.length > 0 ? deckWin.recentAppNames : ["tunnel", "firefox", "index", "control", "pulse", "manifest"]
                                    delegate: Text {
                                        text: String(modelData).toLowerCase()
                                        color: rAppMa.containsMouse ? Theme.accentText : Theme.fg
                                        font.family: Theme.fontDisplay
                                        font.pixelSize: Math.max(24, Math.min(44, Math.round(deckWin.height * 0.044)))
                                        font.weight: Font.ExtraLight
                                        MouseArea { id: rAppMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: deckWin.launchByName(modelData) }
                                    }
                                }
                                Text {
                                    topPadding: 14
                                    text: "all apps →"
                                    color: toAllMa.containsMouse ? "#ffffff" : Theme.accentText
                                    font.family: Theme.fontDisplay
                                    font.pixelSize: Math.max(24, Math.min(40, Math.round(deckWin.height * 0.040)))
                                    font.weight: Font.ExtraLight
                                    MouseArea { id: toAllMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: deckWin.goAllApps() }
                                }
                            }
                        }

                    }
                }
            }

            // Right-edge overscroll push meter (#push from metro-motion2.html!)
            Rectangle {
                anchors.right: parent.right; anchors.top: parent.top; anchors.bottom: parent.bottom
                width: 8; color: "transparent"; z: 60
                Rectangle {
                    anchors.right: parent.right; anchors.bottom: parent.bottom; width: parent.width
                    height: parent.height * (deckWin._pushRight / 3.0)
                    color: Theme.accent
                    Behavior on height { NumberAnimation { duration: 150 } }
                }
            }

            // Subtle bottom hint bar
            RowLayout {
                anchors.left: parent.left; anchors.right: parent.right; anchors.bottom: parent.bottom
                anchors.leftMargin: 56; anchors.rightMargin: 56; anchors.bottomMargin: 14
                z: 40
                Text { text: "← desktop"; color: deckWin.dimFg; font.family: Theme.fontMono; font.pixelSize: 12; MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: deckWin.goDesktop() } }
                Item { Layout.fillWidth: true }
                Text { text: "scroll sideways  ·  push right past end for all apps  ·  click title to search"; color: deckWin.dimFg; font.family: Theme.fontMono; font.pixelSize: 12 }
                Item { Layout.fillWidth: true }
                Text { text: "all apps →"; color: deckWin.dimFg; font.family: Theme.fontMono; font.pixelSize: 12; MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: deckWin.goAllApps() } }
            }

            // Right-click background context menu
            MouseArea { visible: deckWin.deckCtxOpen; anchors.fill: parent; z: 90; onClicked: deckWin.deckCtxOpen = false }
            Rectangle {
                visible: deckWin.deckCtxOpen; x: deckWin.deckCtxX; y: deckWin.deckCtxY; width: 204; height: ctxCol.implicitHeight + 12; z: 100
                color: Theme.bgElev; border.width: 1; border.color: Theme.accent
                Column {
                    id: ctxCol; anchors.fill: parent; anchors.margins: 6; spacing: 2
                    Repeater {
                        model: [
                            { id: "search", label: "search" },
                            { id: "apps", label: "all apps" },
                            { id: "widgets", label: deckWin.widgetEditMode ? "done editing widgets" : "edit widgets" },
                            { id: "control", label: "control settings" },
                            { id: "desktop", label: "show desktop" },
                            { id: "reload", label: "reload shell" }
                        ]
                        delegate: Rectangle {
                            width: ctxCol.width; height: 32; color: cmMa.containsMouse ? Theme.accent : "transparent"
                            Text { anchors.verticalCenter: parent.verticalCenter; anchors.left: parent.left; anchors.leftMargin: 10; text: modelData.label; color: cmMa.containsMouse ? "#ffffff" : Theme.fg; font.family: Theme.fontMono; font.pixelSize: 12 }
                            MouseArea {
                                id: cmMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    deckWin.deckCtxOpen = false;
                                    if (modelData.id === "search") deckWin.openSearch();
                                    else if (modelData.id === "apps") deckWin.goAllApps();
                                    else if (modelData.id === "widgets") deckWin.widgetEditMode = !deckWin.widgetEditMode;
                                    else if (modelData.id === "control") deckWin.launchBuiltin("control");
                                    else if (modelData.id === "desktop") deckWin.goDesktop();
                                    else if (modelData.id === "reload") Quickshell.execDetached(["pkill", "-x", "quickshell"]);
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
