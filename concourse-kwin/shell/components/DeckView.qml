import QtQuick
import QtQuick.Effects
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Services.Mpris
import Quickshell.Services.UPower
import "."

/*
 * DeckView.qml — Concourse 4-column Metro Deck
 * - Reference layout: 1920x1080, fills available height, 6px gaps, 0px corners, pure #000000 bg.
 * - Colour means something: ONLY the Continue tile uses Theme.accent; all other tiles are #181818.
 * - No icon-only tiles, no watermark, no glass light ribbons, nothing under 12px.
 * - Real live data: last window + preview, MPRIS, alarms.json, UPower/storage, recently-used.xbel, CPU/RAM.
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
    readonly property int gap: isPrism ? 6 : 5
    readonly property int denseUnit: Math.max(64, Math.min(116, Math.round(height * 0.105)))
    readonly property int heroTitleSize: isPrism ? 64 : Math.max(72, Math.min(168, Math.round(height * 0.145)))
    readonly property color tileBg: isPrism ? "#1b2434" : (Theme.isDark ? "#1b1b1b" : Theme.bgElev)
    readonly property color tileBorder: isPrism ? "#2effffff" : (Theme.isDark ? "#262626" : Theme.border)
    readonly property color dimFg: isPrism ? "#dde6f5" : (Theme.isDark ? "#888888" : "#666666")

    property bool widgetEditMode: false
    property bool deckCtxOpen: false
    property real deckCtxX: 0
    property real deckCtxY: 0

    function _widgetIconSrc(tile) {
        if (!tile) return "";
        const aid = String(tile.appId || "").toLowerCase().replace(/\.desktop$/i, "").replace(/^concourse-/, "");
        const nm = String(tile.name || "").toLowerCase();
        const apps = allDesktopApps || [];
        const hit = apps.find(d => {
            if (!d) return false;
            const did = String(d.id || "").toLowerCase().replace(/\.desktop$/i, "").replace(/^concourse-/, "");
            const dnm = String(d.name || "").toLowerCase();
            return did === aid || did.split(".").pop() === aid || dnm === nm;
        });
        if (hit && hit.icon && typeof Quickshell.iconPath === "function") {
            return Quickshell.iconPath(hit.icon, true) || "";
        }
        return "";
    }

    function _widgetRunningWin(tile) {
        if (!tile || !compositor || !compositor.openWindows) return null;
        const aid = String(tile.appId || "").toLowerCase().replace(/\.desktop$/i, "").replace(/^concourse-/, "");
        const nm = String(tile.name || "").toLowerCase();
        return compositor.openWindows.find(w => {
            const wid = String(w.appId || "").toLowerCase().replace(/^concourse-/, "");
            const shortW = wid.split(".").pop();
            return wid === aid || shortW === aid || (nm.length > 2 && (w.title || "").toLowerCase().includes(nm));
        }) || null;
    }

    // Ambient live-flip state (toggles smoothly on offset intervals when idle)
    property bool flipAlarm: false
    property bool flipPower: false
    property bool flipSystem: false
    property bool flipApps: false
    property bool flipNet: false
    property bool flipBt: false
    property bool flipUptime: false
    property int _flipTick: 0

    Timer {
        id: ambientFlipTimer
        interval: Motion.liveFlipIntervalMs
        repeat: true
        running: deckWin.open && !Theme.reduceMotion
        onTriggered: {
            deckWin._flipTick = (deckWin._flipTick + 1) % 7;
            if (deckWin._flipTick === 0) deckWin.flipPower = !deckWin.flipPower;
            else if (deckWin._flipTick === 1) deckWin.flipSystem = !deckWin.flipSystem;
            else if (deckWin._flipTick === 2) deckWin.flipApps = !deckWin.flipApps;
            else if (deckWin._flipTick === 3) deckWin.flipAlarm = !deckWin.flipAlarm;
            else if (deckWin._flipTick === 4) deckWin.flipNet = !deckWin.flipNet;
            else if (deckWin._flipTick === 5) deckWin.flipBt = !deckWin.flipBt;
            else if (deckWin._flipTick === 6) deckWin.flipUptime = !deckWin.flipUptime;
        }
    }

    // ── Real Data State ───────────────────────────────────────────────────────
    property string nextAlarmText: "no alarms"
    property string nextAlarmSub: "open chronos"
    property var recentFiles: []         // [{ name, path, dir }]
    property string storageFree: "—"
    property string storageTotal: ""
    property int storagePct: 0
    property bool hasBattery: false
    property int batteryPct: 0
    property bool onAcPower: true
    property real mprisPosSec: 0
    property var clipboardEntries: []
    property string netTitle: "offline"
    property string netSub: "no connection"
    property string btTitle: "bluetooth off"
    property string btSub: "no device"
    property string uptimeText: "—"
    property string latestShotPath: ""
    property string latestShotName: ""
    property string latestShotTime: ""
    property var recentAppNames: []
    property real driftPhase: 0.0
    readonly property color driftTextColor: Theme.accentName === "violet"
        ? "#17122a"
        : Qt.rgba(Theme.accent.r * 0.28, Theme.accent.g * 0.28, Theme.accent.b * 0.28, 1.0)
    property string kernelText: ""

    // Rotating header word: unique word every Deck open -> cycles "word" -> "search" -> dateStr
    property string sessionWord: "welcome"
    property int headerPhase: 0          // 0 = unique word, 1 = "search", 2 = dateStr
    property string _lastWord: ""
    readonly property var _wordPool: [
        "welcome", "hello", "ready", "focus", "begin", "explore",
        "create", "today", "concourse", "onward", "home", "drift"
    ]
    readonly property string headerDisplayText: {
        if (headerPhase === 1) return "search";
        if (headerPhase === 2) return dateStr || weekdayStr;
        return sessionWord;
    }

    function pickUniqueWord() {
        const pool = _wordPool.concat(weekdayStr ? [weekdayStr] : []);
        const candidates = pool.filter(w => w && w !== _lastWord);
        const list = candidates.length > 0 ? candidates : pool;
        const chosen = list[Math.floor(Math.random() * list.length)] || "welcome";
        _lastWord = chosen;
        sessionWord = chosen;
    }
    property int kbIdx: -1
    property int revealStep: 0
    property bool _animatingOut: false
    property bool turnOutActive: false
    readonly property color bgSquareColor: Theme.accentName === "violet"
        ? "#130a24"
        : Qt.rgba(Theme.accent.r * 0.22, Theme.accent.g * 0.22, Theme.accent.b * 0.22, 1.0)
    // Time-based parallax source (scroll + horizontal transition offset)
    readonly property real parallaxX: Theme.reduceMotion ? 0 : (deckScroll.contentY * 0.45 + Math.abs(tx.x))
    property int _overscrollRight: 0
    property int _overscrollLeft: 0

    // Continue tile target (last focused unminimized window, else most recent window)
    readonly property var continueWin: {
        const wins = (compositor && compositor.openWindows) ? compositor.openWindows : [];
        if (wins.length === 0) return null;
        const vis = wins.filter(w => !w.minimized);
        const pool = vis.length > 0 ? vis : wins;
        const foc = pool.find(w => w.focused);
        return foc || pool[0];
    }
    readonly property string continuePreviewUrl: {
        if (!continueWin || !continueWin.id) return "";
        const cleanId = String(continueWin.id).replace(/[{}]/g, "");
        return "file:///tmp/concourse-previews/win-" + cleanId + ".png";
    }

    // Active MPRIS player
    readonly property var activePlayer: {
        const list = (typeof Mpris !== "undefined" && Mpris.players) ? Mpris.players.values : [];
        if (!list || list.length === 0) return null;
        const playing = list.find(p => p.isPlaying);
        return playing || list[0];
    }

    // Deduped total app count (built-ins + .desktop entries)
    readonly property int appCount: {
        const seen = {};
        const builtins = ["tunnel", "index", "manifest", "lens", "pulse", "chronos", "control"];
        for (let i = 0; i < builtins.length; i++) seen[builtins[i]] = true;
        const arr = allDesktopApps || [];
        let count = builtins.length;
        for (let i = 0; i < arr.length; i++) {
            const e = arr[i];
            if (!e || e.noDisplay) continue;
            const id = String(e.id || "").toLowerCase().replace(/\.desktop$/i, "").replace(/^concourse-/, "");
            if (!seen[id]) {
                seen[id] = true;
                count += 1;
            }
        }
        return count;
    }

    readonly property int totalKbItems: 7 + (pinnedTiles ? pinnedTiles.length : 0)

    function fmtDur(sec) {
        const s = Math.max(0, Math.floor(sec || 0));
        const m = Math.floor(s / 60);
        const r = s % 60;
        return (m < 10 ? "0" : "") + m + ":" + (r < 10 ? "0" : "") + r;
    }

    function refreshLiveData() {
        if (!alarmProc.running) alarmProc.running = true;
        if (!recentProc.running) recentProc.running = true;
        if (!storageProc.running) storageProc.running = true;
        if (!clipProc.running) clipProc.running = true;
        if (!netProc.running) netProc.running = true;
        if (!btProc.running) btProc.running = true;
        if (!uptimeProc.running) uptimeProc.running = true;
        if (!latestShotProc.running) latestShotProc.running = true;
        if (!recentAppsProc.running) recentAppsProc.running = true;
        syncBattery();
        if (activePlayer && activePlayer.position !== undefined) {
            mprisPosSec = activePlayer.position;
        }
    }

    function syncBattery() {
        const dev = (typeof UPower !== "undefined") ? UPower.displayDevice : null;
        if (dev && dev.isPresent && dev.type === UPowerDeviceType.Battery) {
            hasBattery = true;
            batteryPct = Math.round((dev.percentage <= 1 ? dev.percentage * 100 : dev.percentage) || 0);
            onAcPower = !UPower.onBattery || dev.state === UPowerDeviceState.Charging || dev.state === UPowerDeviceState.FullyCharged;
        } else {
            hasBattery = false;
        }
    }

    function activateKb(idx) {
        if (idx === 0) {
            if (continueWin) resumeWindow(String(continueWin.id));
            else openSearch();
        } else if (idx === 1) {
            if (activePlayer && activePlayer.canTogglePlaying) activePlayer.togglePlaying();
            else launchBuiltin("pulse");
        } else if (idx === 2) {
            if (recentFiles.length > 0) openRecentFile(recentFiles[0].path);
            else launchBuiltin("index");
        } else if (idx === 3) {
            launchBuiltin("chronos");
        } else if (idx === 4) {
            launchBuiltin("control");
        } else if (idx === 5) {
            launchBuiltin("control");
        } else if (idx === 6) {
            goAllApps();
        } else {
            const pi = idx - 7;
            if (pinnedTiles && pi >= 0 && pi < pinnedTiles.length) {
                launchPinned(pinnedTiles[pi]);
            }
        }
    }

    // ── Processes for real OS data ────────────────────────────────────────────
    Process {
        id: alarmProc
        command: [
            "python3", "-c",
            "import json,os,datetime; p=os.path.expanduser('~/.config/concourse/alarms.json'); " +
            "arr=json.load(open(p)) if os.path.isfile(p) else []; " +
            "now=datetime.datetime.now(); best=None; " +
            "\nfor a in arr:\n" +
            " if not isinstance(a,dict) or not a.get('enabled'): continue\n" +
            " t=str(a.get('time',''))\n" +
            " if len(t)!=5 or t[2]!=':': continue\n" +
            " hh,mm=int(t[:2]),int(t[3:])\n" +
            " dt=now.replace(hour=hh,minute=mm,second=0,microsecond=0)\n" +
            " if dt<=now: dt+=datetime.timedelta(days=1)\n" +
            " diff=int((dt-now).total_seconds()//60)\n" +
            " if best is None or diff<best[0]: best=(diff,t,str(a.get('label','')))\n" +
            "print(json.dumps({'none':True} if not best else {'time':best[1],'label':best[2],'mins':best[0]}))"
        ]
        stdout: SplitParser {
            splitMarker: ""
            onRead: (chunk) => {
                try {
                    const obj = JSON.parse(chunk.trim());
                    if (obj.none) {
                        deckWin.nextAlarmText = "no alarms";
                        deckWin.nextAlarmSub = "open chronos";
                    } else {
                        deckWin.nextAlarmText = obj.time;
                        const h = Math.floor(obj.mins / 60);
                        const m = obj.mins % 60;
                        const eta = h > 0 ? ("in " + h + "h " + m + "m") : ("in " + m + "m");
                        deckWin.nextAlarmSub = (obj.label ? obj.label + " · " : "") + eta;
                    }
                } catch (e) {
                    deckWin.nextAlarmText = "no alarms";
                    deckWin.nextAlarmSub = "open chronos";
                }
            }
        }
    }

    Process {
        id: recentProc
        command: [
            "python3", "-c",
            "import json,os,urllib.parse,xml.etree.ElementTree as ET; " +
            "p=os.path.expanduser('~/.local/share/recently-used.xbel'); out=[]; " +
            "\nif os.path.isfile(p):\n" +
            " tree=ET.parse(p); bms=tree.findall('.//bookmark')\n" +
            " bms.sort(key=lambda b: b.attrib.get('modified',''), reverse=True)\n" +
            " seen=set()\n" +
            " for b in bms:\n" +
            "  href=b.attrib.get('href','')\n" +
            "  if not href.startswith('file://'): continue\n" +
            "  fp=urllib.parse.unquote(urllib.parse.urlparse(href).path)\n" +
            "  if fp in seen or not os.path.exists(fp): continue\n" +
            "  seen.add(fp)\n" +
            "  nm=os.path.basename(fp.rstrip('/')) or fp\n" +
            "  out.append({'name':nm,'path':fp,'dir':os.path.dirname(fp)})\n" +
            "  if len(out)>=4: break\n" +
            "print(json.dumps(out))"
        ]
        stdout: SplitParser {
            splitMarker: ""
            onRead: (chunk) => {
                try {
                    const arr = JSON.parse(chunk.trim());
                    if (Array.isArray(arr)) deckWin.recentFiles = arr;
                } catch (e) {}
            }
        }
    }

    Process {
        id: storageProc
        command: [
            "python3", "-c",
            "import json,shutil; u=shutil.disk_usage('/'); " +
            "gb=lambda b: f'{b/(1024**3):.0f} gb'; " +
            "print(json.dumps({'free':gb(u.free),'total':gb(u.total),'pct':round(u.used/u.total*100) if u.total else 0}))"
        ]
        stdout: SplitParser {
            splitMarker: ""
            onRead: (chunk) => {
                try {
                    const o = JSON.parse(chunk.trim());
                    deckWin.storageFree = o.free || "—";
                    deckWin.storageTotal = o.total || "";
                    deckWin.storagePct = o.pct || 0;
                } catch (e) {}
            }
        }
    }

    Process {
        id: clipProc
        command: [
            "python3", "-c",
            "import json,os; p=os.path.expanduser('~/.config/concourse/clipboard-history.json'); " +
            "arr=json.load(open(p)) if os.path.isfile(p) else []; " +
            "print(json.dumps([str(x) for x in arr[:4]]))"
        ]
        stdout: SplitParser {
            splitMarker: ""
            onRead: (chunk) => {
                try {
                    const arr = JSON.parse(chunk.trim());
                    if (Array.isArray(arr)) deckWin.clipboardEntries = arr;
                } catch (e) {}
            }
        }
    }

    Process {
        id: netProc
        command: [
            "sh", "-c",
            "nmcli -t -f TYPE,STATE,CONNECTION dev 2>/dev/null | grep ':connected:' | head -n 1"
        ]
        stdout: SplitParser {
            splitMarker: ""
            onRead: (chunk) => {
                const ln = (chunk || "").trim();
                if (!ln) {
                    deckWin.netTitle = "offline";
                    deckWin.netSub = "no connection";
                    return;
                }
                const parts = ln.split(":");
                const kind = parts[0] || "net";
                const conn = parts.slice(2).join(":") || kind;
                deckWin.netTitle = conn;
                deckWin.netSub = kind + " · connected";
            }
        }
    }

    Process {
        id: btProc
        command: [
            "sh", "-c",
            "pw=$(bluetoothctl show 2>/dev/null | awk '/Powered:/{print $2; exit}'); " +
            "if [ \"$pw\" != \"yes\" ]; then echo 'OFF'; else dev=$(bluetoothctl devices Connected 2>/dev/null | head -n 1 | cut -d' ' -f3-); echo \"ON|${dev}\"; fi"
        ]
        stdout: SplitParser {
            splitMarker: ""
            onRead: (chunk) => {
                const ln = (chunk || "").trim();
                if (!ln || ln === "OFF") {
                    deckWin.btTitle = "off";
                    deckWin.btSub = "open control";
                } else {
                    const dev = ln.replace(/^ON\|?/, "").trim();
                    deckWin.btTitle = dev ? dev : "on";
                    deckWin.btSub = dev ? "connected" : "no device connected";
                }
            }
        }
    }

    Process {
        id: uptimeProc
        command: [
            "python3", "-c",
            "import json; " +
            "secs=int(float(open('/proc/uptime').read().split()[0])); " +
            "d,r=divmod(secs,86400); h,r=divmod(r,3600); m,_=divmod(r,60); " +
            "u=(f'{d}d {h}h' if d else f'{h}h {m}m'); " +
            "k=open('/proc/sys/kernel/osrelease').read().strip().split('-')[0]; " +
            "print(json.dumps({'uptime':u,'kernel':k}))"
        ]
        stdout: SplitParser {
            splitMarker: ""
            onRead: (chunk) => {
                try {
                    const o = JSON.parse(chunk.trim());
                    deckWin.uptimeText = o.uptime || "—";
                    deckWin.kernelText = o.kernel ? ("linux " + o.kernel) : "";
                } catch (e) {}
            }
        }
    }

    Process {
        id: latestShotProc
        command: [
            "python3", "-c",
            "import json,os,glob,datetime; " +
            "d=os.path.expanduser('~/Pictures/Screenshots'); " +
            "fs=[f for f in glob.glob(os.path.join(d,'*')) if f.lower().endswith(('.png','.jpg','.jpeg','.webp'))]; " +
            "fs.sort(key=lambda x: os.path.getmtime(x), reverse=True); " +
            "print(json.dumps({} if not fs else {'path':fs[0],'name':os.path.basename(fs[0]),'time':datetime.datetime.fromtimestamp(os.path.getmtime(fs[0])).strftime('%H:%M')}))"
        ]
        stdout: SplitParser {
            splitMarker: ""
            onRead: (chunk) => {
                try {
                    const o = JSON.parse(chunk.trim());
                    deckWin.latestShotPath = o.path || "";
                    deckWin.latestShotName = o.name || "";
                    deckWin.latestShotTime = o.time || "";
                } catch (e) {}
            }
        }
    }

    Process {
        id: recentAppsProc
        command: [
            "python3", "-c",
            "import json,os; p=os.path.expanduser('~/.config/concourse/search-history.json'); " +
            "d=json.load(open(p)) if os.path.isfile(p) else {}; " +
            "items=sorted([(v,k) for k,v in d.items() if isinstance(v,(int,float))], reverse=True); " +
            "print(json.dumps([k for _,k in items[:6]]))"
        ]
        stdout: SplitParser {
            splitMarker: ""
            onRead: (chunk) => {
                try {
                    const arr = JSON.parse(chunk.trim());
                    if (Array.isArray(arr)) deckWin.recentAppNames = arr;
                } catch (e) {}
            }
        }
    }

    Timer {
        interval: 80
        repeat: true
        running: deckWin.open && !Theme.reduceMotion && !deckWin.isPrism
        onTriggered: deckWin.driftPhase += 0.03
    }

    Timer {
        id: headerCycleTimer
        interval: 3400
        repeat: true
        running: deckWin.open && !Theme.reduceMotion
        onTriggered: {
            headerSwapAnim.restart();
        }
    }

    SequentialAnimation {
        id: headerSwapAnim
        ParallelAnimation {
            NumberAnimation { target: headerWordText; property: "opacity"; to: 0.0; duration: 180; easing.type: Easing.InCubic }
            NumberAnimation { target: headerWordTx; property: "y"; to: -10; duration: 180; easing.type: Easing.InCubic }
        }
        ScriptAction {
            script: {
                deckWin.headerPhase = (deckWin.headerPhase + 1) % 3;
                headerWordTx.y = 10;
            }
        }
        ParallelAnimation {
            NumberAnimation { target: headerWordText; property: "opacity"; to: 1.0; duration: 220; easing.type: Easing.OutCubic }
            NumberAnimation { target: headerWordTx; property: "y"; to: 0; duration: 220; easing.type: Easing.OutCubic }
        }
    }

    Timer {
        interval: 30000
        repeat: true
        running: deckWin.visible
        onTriggered: deckWin.refreshLiveData()
    }

    Timer {
        interval: 1000
        repeat: true
        running: deckWin.visible && deckWin.activePlayer !== null && deckWin.activePlayer.isPlaying
        onTriggered: {
            if (deckWin.activePlayer && deckWin.activePlayer.position !== undefined) {
                deckWin.mprisPosSec = deckWin.activePlayer.position;
            }
        }
    }

    Timer {
        id: staggerTimer
        interval: Theme.reduceMotion ? 0 : 45
        repeat: true
        onTriggered: {
            deckWin.revealStep += 1;
            if (deckWin.revealStep >= 8) staggerTimer.stop();
        }
    }

    Timer {
        id: overscrollDecay
        interval: 450
        repeat: false
        onTriggered: {
            deckWin._overscrollRight = 0;
            deckWin._overscrollLeft = 0;
        }
    }

    // ── Enter / Exit Animations (one consistent timing) ───────────────────────
    function _startEnter() {
        exitAnim.stop();
        headerSwapAnim.stop();
        _animatingOut = false;
        _overscrollRight = 0;
        _overscrollLeft = 0;
        kbIdx = -1;
        headerPhase = 0;
        pickUniqueWord();
        headerWordText.opacity = 1.0;
        headerWordTx.y = 0;
        deckScroll.contentY = 0;
        turnOutActive = false;
        revealStep = Theme.reduceMotion ? 8 : 0;
        if (fromSearch) {
            tx.x = 0;
            tx.y = Math.round(height * 0.28) || 260;
        } else if (prevView === "apps") {
            tx.x = -Math.round(width * 0.38) || -360;
            tx.y = 0;
        } else {
            tx.x = Math.round(width * 0.38) || 360;
            tx.y = 0;
        }
        rootWrap.opacity = Theme.reduceMotion ? 1.0 : 0.0;
        enterAnim.restart();
        if (!Theme.reduceMotion) staggerTimer.restart();
        refreshLiveData();
        kbScope.forceActiveFocus();
    }

    function _startExit() {
        enterAnim.stop();
        staggerTimer.stop();
        if (splashExpanded) {
            rootWrap.opacity = 0.0;
            _animatingOut = false;
            return;
        }
        _animatingOut = true;
        turnOutActive = true;
        exitX.to = (prevView === "apps") ? -(Math.round(width * 0.38) || 360) : (Math.round(width * 0.38) || 360);
        exitY.to = 0;
        exitAnim.restart();
    }

    onOpenChanged: {
        if (open) _startEnter();
        else if (!_animatingOut && rootWrap.opacity > 0.01) _startExit();
    }

    ParallelAnimation {
        id: enterAnim
        NumberAnimation { target: tx; property: "x"; to: 0; duration: deckWin.animMs; easing.type: Easing.OutExpo }
        NumberAnimation { target: tx; property: "y"; to: 0; duration: deckWin.animMs; easing.type: Easing.OutExpo }
        NumberAnimation { target: rootWrap; property: "opacity"; to: 1.0; duration: deckWin.animMs; easing.type: Easing.OutCubic }
    }

    ParallelAnimation {
        id: exitAnim
        NumberAnimation { id: exitX; target: tx; property: "x"; to: 120; duration: deckWin.animMs; easing.type: Easing.OutCubic }
        NumberAnimation { id: exitY; target: tx; property: "y"; to: 0; duration: deckWin.animMs; easing.type: Easing.OutCubic }
        NumberAnimation { target: rootWrap; property: "opacity"; to: 0.0; duration: deckWin.animMs; easing.type: Easing.OutCubic }
        onFinished: deckWin._animatingOut = false
    }

    // ── PanelWindow Geometry ──────────────────────────────────────────────────
    visible: open || _animatingOut || rootWrap.opacity > 0.01
    anchors { top: true; bottom: true; left: true; right: true }
    margins.top: topMargin
    color: "transparent"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.exclusionMode: ExclusionMode.Ignore
    WlrLayershell.keyboardFocus: open ? WlrKeyboardFocus.OnDemand : WlrKeyboardFocus.None

    FocusScope {
        id: kbScope
        anchors.fill: parent
        focus: deckWin.open
        Keys.onEscapePressed: {
            if (deckWin.kbIdx >= 0) deckWin.kbIdx = -1;
            else deckWin.goDesktop();
        }
        Keys.onPressed: (ev) => {
            const total = deckWin.totalKbItems;
            if (total <= 0) return;
            if (ev.key === Qt.Key_Right) {
                deckWin.kbIdx = deckWin.kbIdx < 0 ? 0 : (deckWin.kbIdx + 1) % total;
                ev.accepted = true;
            } else if (ev.key === Qt.Key_Left) {
                deckWin.kbIdx = deckWin.kbIdx <= 0 ? total - 1 : deckWin.kbIdx - 1;
                ev.accepted = true;
            } else if (ev.key === Qt.Key_Down) {
                if (deckWin.kbIdx < 0) deckWin.kbIdx = 0;
                else if (deckWin.kbIdx === 0) deckWin.kbIdx = 3;
                else if (deckWin.kbIdx === 1) deckWin.kbIdx = 2;
                else if (deckWin.kbIdx === 2) deckWin.kbIdx = 5;
                else if (deckWin.kbIdx <= 6 && deckWin.pinnedTiles.length > 0) deckWin.kbIdx = 7;
                else deckWin.kbIdx = Math.min(total - 1, deckWin.kbIdx + 1);
                ev.accepted = true;
            } else if (ev.key === Qt.Key_Up) {
                if (deckWin.kbIdx < 0) deckWin.kbIdx = 0;
                else if (deckWin.kbIdx >= 7) deckWin.kbIdx = 3;
                else if (deckWin.kbIdx === 3 || deckWin.kbIdx === 4) deckWin.kbIdx = 0;
                else if (deckWin.kbIdx === 5 || deckWin.kbIdx === 6) deckWin.kbIdx = 2;
                else if (deckWin.kbIdx === 2) deckWin.kbIdx = 1;
                else deckWin.openSearch();
                ev.accepted = true;
            } else if ((ev.key === Qt.Key_Return || ev.key === Qt.Key_Enter || ev.key === Qt.Key_Space) && deckWin.kbIdx >= 0) {
                deckWin.activateKb(deckWin.kbIdx);
                ev.accepted = true;
            }
        }

        Rectangle {
            id: rootWrap
            anchors.fill: parent
            color: Theme.isDark ? "#000000" : Theme.bg
            opacity: 1.0

            // Continuous full-bleed blurred wallpaper backdrop (eliminates transparent edge flash!)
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
                opacity: 0.55
            }
            Rectangle {
                anchors.fill: parent
                color: deckWin.isPrism
                       ? (Theme.wallpaperPath.length > 0 ? "#c2090e18" : "#0b101b")
                       : (Theme.isDark ? (Theme.wallpaperPath.length > 0 ? "#c8000000" : "#000000") : (Theme.wallpaperPath.length > 0 ? "#ccf4f4f4" : Theme.bg))
            }

            // Faint large accent-tinted squares (0.18x parallax, Minimal mode — matches metro-motion.html)
            Item {
                visible: !deckWin.isPrism && Theme.isDark
                anchors.fill: parent
                clip: true
                transform: Translate {
                    x: -deckWin.parallaxX * 0.18
                    Behavior on x { NumberAnimation { duration: Theme.reduceMotion ? 0 : 180; easing.type: Easing.BezierSpline; easing.bezierCurve: Motion.settleCurve } }
                }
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

            // Barely-visible drifting live typography (#drift layer from metro-motion.html, real live data!)
            Column {
                visible: !deckWin.isPrism && Theme.isDark
                anchors.left: parent.left
                anchors.leftMargin: 32
                y: Math.round(parent.height * 0.34)
                spacing: -8
                opacity: 0.92
                Text {
                    text: (deckWin.activePlayer && deckWin.activePlayer.trackArtist ? deckWin.activePlayer.trackArtist : "CONCOURSE").toUpperCase()
                    color: deckWin.driftTextColor
                    font.family: Theme.fontDisplay
                    font.pixelSize: Math.max(60, Math.round(deckWin.height * 0.14))
                    font.weight: Font.Bold
                    transform: Translate { x: -deckWin.parallaxX * 0.45 + (Theme.reduceMotion ? 0 : Math.sin(deckWin.driftPhase) * 32) }
                }
                Text {
                    text: (deckWin.activePlayer && deckWin.activePlayer.trackTitle ? deckWin.activePlayer.trackTitle : deckWin.weekdayStr).toLowerCase()
                    color: deckWin.driftTextColor
                    font.family: Theme.fontDisplay
                    font.pixelSize: Math.max(60, Math.round(deckWin.height * 0.14))
                    font.weight: Font.Bold
                    transform: Translate { x: -deckWin.parallaxX * 0.65 + (Theme.reduceMotion ? 0 : Math.sin(deckWin.driftPhase + 2.1) * 38) }
                }
                Text {
                    text: (deckWin.continueWin ? (deckWin.continueWin.appId || "ACTIVE").split(".").pop() : "DESKTOP").toUpperCase()
                    color: deckWin.driftTextColor
                    font.family: Theme.fontDisplay
                    font.pixelSize: Math.max(60, Math.round(deckWin.height * 0.14))
                    font.weight: Font.Bold
                    transform: Translate { x: -deckWin.parallaxX * 0.85 + (Theme.reduceMotion ? 0 : Math.sin(deckWin.driftPhase + 4.2) * 28) }
                }
            }

            // Subtle architectural vertical hairlines in Prism theme
            Row {
                visible: deckWin.isPrism
                anchors.fill: parent
                spacing: Math.max(120, Math.round(parent.width / 8))
                Repeater {
                    model: 9
                    Rectangle { width: 1; height: parent.height; color: "#12ffffff" }
                }
            }

            // Right-click anywhere on empty Deck background opens quick context menu
            MouseArea {
                anchors.fill: parent
                acceptedButtons: Qt.RightButton
                z: 0
                onClicked: (ev) => {
                    deckWin.deckCtxX = Math.min(deckWin.width - 210, ev.x);
                    deckWin.deckCtxY = Math.min(deckWin.height - 230, ev.y);
                    deckWin.deckCtxOpen = true;
                }
            }

            // Smart wheel handler: scrolls extra Deck widgets vertically first,
            // only switches Desktop <-> Deck <-> All Apps after 5 deliberate overscroll ticks!
            MouseArea {
                anchors.fill: parent
                acceptedButtons: Qt.NoButton
                z: 50
                onWheel: (wheel) => {
                    const dy = wheel.angleDelta.y;
                    const dx = wheel.angleDelta.x;
                    const maxY = Math.max(0, deckScroll.contentHeight - deckScroll.height);

                    if (Math.abs(dy) >= Math.abs(dx) && maxY > 8) {
                        if (dy < 0 && deckScroll.contentY < maxY - 4) {
                            deckScroll.contentY = Math.min(maxY, deckScroll.contentY - dy * 1.15);
                            deckWin._overscrollRight = 0;
                            deckWin._overscrollLeft = 0;
                            wheel.accepted = true;
                            return;
                        }
                        if (dy > 0 && deckScroll.contentY > 4) {
                            deckScroll.contentY = Math.max(0, deckScroll.contentY - dy * 1.15);
                            deckWin._overscrollRight = 0;
                            deckWin._overscrollLeft = 0;
                            wheel.accepted = true;
                            return;
                        }
                    }

                    const delta = Math.abs(dx) > Math.abs(dy) ? dx : dy;
                    if (Math.abs(delta) < 15) return;
                    overscrollDecay.restart();
                    if (delta < 0) {
                        deckWin._overscrollRight += 1;
                        deckWin._overscrollLeft = 0;
                        if (deckWin._overscrollRight >= 5) {
                            deckWin._overscrollRight = 0;
                            SoundEngine.play("plane");
                            deckWin.goAllApps();
                        }
                    } else {
                        deckWin._overscrollLeft += 1;
                        deckWin._overscrollRight = 0;
                        if (deckWin._overscrollLeft >= 5) {
                            deckWin._overscrollLeft = 0;
                            SoundEngine.play("plane");
                            deckWin.goDesktop();
                        }
                    }
                    wheel.accepted = true;
                }
            }

            ColumnLayout {
                anchors.fill: parent
                anchors.leftMargin: Math.round(Math.max(28, parent.width * 0.032))
                anchors.rightMargin: Math.round(Math.max(28, parent.width * 0.032))
                anchors.topMargin: Math.round(Math.max(22, parent.height * 0.028))
                anchors.bottomMargin: Math.round(Math.max(24, parent.height * 0.03))
                spacing: 20
                transform: Translate { id: tx; x: 0; y: 0 }

                // ── HEADER: rotating word -> "search" -> date (click opens Search!) ──
                RowLayout {
                    Layout.fillWidth: true
                    spacing: 24

                    Item {
                        Layout.preferredWidth: headerWordText.implicitWidth + 8
                        Layout.preferredHeight: headerWordText.implicitHeight

                        Text {
                            id: headerWordText
                            text: deckWin.headerDisplayText
                            color: headerMa.containsMouse ? Theme.accentText : Theme.fg
                            font.family: Theme.fontDisplay
                            font.pixelSize: deckWin.heroTitleSize
                            font.weight: Font.ExtraLight
                            font.letterSpacing: deckWin.isPrism ? -2 : -Math.round(deckWin.heroTitleSize * 0.04)
                            transform: Translate { id: headerWordTx; x: -deckWin.parallaxX * 0.30; y: 0; Behavior on x { NumberAnimation { duration: Theme.reduceMotion ? 0 : 180; easing.type: Easing.BezierSpline; easing.bezierCurve: Motion.settleCurve } } }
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

                    Text {
                        visible: deckWin.headerPhase !== 1
                        Layout.alignment: Qt.AlignBottom
                        Layout.bottomMargin: 12
                        text: "click to search"
                        color: headerMa.containsMouse ? Theme.fg : deckWin.dimFg
                        font.family: Theme.fontMono
                        font.pixelSize: 12
                    }

                    Item { Layout.fillWidth: true }

                    Column {
                        Layout.alignment: Qt.AlignBottom
                        spacing: 2
                        Text {
                            anchors.right: parent.right
                            text: deckWin.timeStr
                            color: Theme.fg
                            font.family: Theme.fontDisplay
                            font.pixelSize: 28
                            font.weight: Font.Light
                        }
                        Text {
                            anchors.right: parent.right
                            text: deckWin.dateStr
                            color: deckWin.dimFg
                            font.family: Theme.fontMono
                            font.pixelSize: 12
                        }
                    }
                }

                // ── SCROLLABLE 4-COLUMN GRID (core fills viewport, scroll for extra widgets!) ──
                Flickable {
                    id: deckScroll
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    contentWidth: width
                    contentHeight: gridHost.height + extraWidgetsHost.height + 24
                    clip: true
                    boundsBehavior: Flickable.StopAtBounds

                    Item {
                        id: gridHost
                        width: deckScroll.width
                        height: Math.max(460, deckScroll.height)

                    readonly property real colW: (width - deckWin.gap * 3) / 4
                    readonly property bool hasPins: deckWin.pinnedTiles && deckWin.pinnedTiles.length > 0
                    readonly property real pinRowH: hasPins ? Math.max(96, Math.round(height * 0.16)) : 0
                    readonly property real mainH: hasPins ? (height - pinRowH - deckWin.gap) : height
                    readonly property real rowH: (mainH - deckWin.gap * 2) / 3

                    // ── 0: CONTINUE (2x2) — ONLY tile filled with Theme.accent in minimal ──
                    Rectangle {
                        id: tileContinue
                        x: 0
                        y: 0
                        width: gridHost.colW * 2 + deckWin.gap
                        height: gridHost.rowH * 2 + deckWin.gap
                        color: deckWin.isPrism ? "#311b92" : Theme.accent
                        gradient: deckWin.isPrism ? prismContGrad : null
                        Gradient {
                            id: prismContGrad
                            GradientStop { position: 0.0; color: "#431f87" }
                            GradientStop { position: 1.0; color: "#211245" }
                        }
                        border.width: deckWin.kbIdx === 0 ? 3 : (deckWin.isPrism ? 1 : 0)
                        border.color: deckWin.kbIdx === 0 ? "#ffffff" : "#44ffffff"
                        clip: true
                        opacity: deckWin.revealStep >= 1 ? 1.0 : 0.0
                        transform: [
                            Scale { origin.x: tileContinue.width / 2; origin.y: tileContinue.height / 2; xScale: tileContinue.pressScale; yScale: tileContinue.pressScale },
                            Rotation { origin.x: tileContinue.width / 2; origin.y: tileContinue.height / 2; axis { x: 0; y: 1; z: 0 } angle: tileContinue.tiltY },
                            Rotation { origin.x: tileContinue.width / 2; origin.y: tileContinue.height / 2; axis { x: 1; y: 0; z: 0 } angle: tileContinue.tiltX },
                            Rotation {
                            origin.x: -tileContinue.x - 36; origin.y: tileContinue.height / 2
                            axis { x: 0; y: 1; z: 0 }
                            angle: Theme.reduceMotion ? 0 : (deckWin.turnOutActive ? Motion.turnOutDeg : (deckWin.revealStep >= 1 ? 0 : Motion.turnInDeg))
                            Behavior on angle { NumberAnimation { duration: Theme.reduceMotion ? 0 : (deckWin.turnOutActive ? Motion.turnOutMs : Motion.turnInMs); easing.type: Easing.BezierSpline; easing.bezierCurve: deckWin.turnOutActive ? Motion.turnOutCurve : Motion.settleCurve } }
                        }
                        ]
                        property real tiltX: 0
                        property real tiltY: 0
                        property real pressScale: 1.0
                        Behavior on tiltX { NumberAnimation { duration: Theme.reduceMotion ? 0 : Motion.tiltMs; easing.type: Easing.BezierSpline; easing.bezierCurve: Motion.settleCurve } }
                        Behavior on tiltY { NumberAnimation { duration: Theme.reduceMotion ? 0 : Motion.tiltMs; easing.type: Easing.BezierSpline; easing.bezierCurve: Motion.settleCurve } }
                        Behavior on pressScale { NumberAnimation { duration: Theme.reduceMotion ? 0 : Motion.tiltMs; easing.type: Easing.BezierSpline; easing.bezierCurve: Motion.settleCurve } }
                        Behavior on opacity { NumberAnimation { duration: deckWin.animMs; easing.type: Easing.OutCubic } }

                        Image {
                            id: contPreview
                            anchors.fill: parent
                            source: deckWin.continuePreviewUrl
                            fillMode: Image.PreserveAspectCrop
                            asynchronous: true
                            cache: false
                            visible: status === Image.Ready && deckWin.continueWin !== null
                            opacity: 0.42
                        }

                        Rectangle {
                            anchors.fill: parent
                            gradient: Gradient {
                                GradientStop { position: 0.0; color: "#22000000" }
                                GradientStop { position: 1.0; color: "#aa000000" }
                            }
                        }

                        ColumnLayout {
                            anchors.fill: parent
                            anchors.margins: 28
                            spacing: 6

                            Text {
                                text: "continue"
                                color: "#e6ffffff"
                                font.family: Theme.fontMono
                                font.pixelSize: 12
                            }

                            Item { Layout.fillHeight: true }

                            Text {
                                Layout.fillWidth: true
                                text: deckWin.continueWin ? (deckWin.continueWin.title || deckWin.continueWin.appId || "active window") : "nothing open"
                                color: "#ffffff"
                                font.family: Theme.fontDisplay
                                font.pixelSize: 28
                                font.weight: Font.Light
                                elide: Text.ElideRight
                                maximumLineCount: 2
                                wrapMode: Text.WordWrap
                            }

                            Text {
                                Layout.fillWidth: true
                                text: deckWin.continueWin
                                      ? ((deckWin.continueWin.appId || "window").toLowerCase() + "  ·  enter or click to resume")
                                      : "press super + space to search or open an app"
                                color: "#ddffffff"
                                font.family: Theme.fontMono
                                font.pixelSize: 12
                                elide: Text.ElideRight
                            }
                        }

                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            property real _px: 0; property real _py: 0; property bool _dragged: false
                            onPressed: (ev) => { _dragged = false; _px = ev.x; _py = ev.y; const t = Motion.calcTilt(ev.x, ev.y, tileContinue.width, tileContinue.height); tileContinue.tiltX = t.rx; tileContinue.tiltY = t.ry; tileContinue.pressScale = t.scale; }
                            onPositionChanged: (ev) => { if (pressed && !_dragged && Math.hypot(ev.x - _px, ev.y - _py) > Motion.dragCancelPx) { _dragged = true; tileContinue.tiltX = 0; tileContinue.tiltY = 0; tileContinue.pressScale = 1.0; } }
                            onReleased: { tileContinue.tiltX = 0; tileContinue.tiltY = 0; tileContinue.pressScale = 1.0; }
                            onCanceled: { tileContinue.tiltX = 0; tileContinue.tiltY = 0; tileContinue.pressScale = 1.0; }
                            onClicked: if (!_dragged) deckWin.activateKb(0)
                        }
                    }

                    // ── 1: NOW PLAYING (2x1) — MPRIS ──────────────────────────
                    Rectangle {
                        id: tileNowPlaying
                        x: (gridHost.colW + deckWin.gap) * 2
                        y: 0
                        width: gridHost.colW * 2 + deckWin.gap
                        height: gridHost.rowH
                        color: deckWin.isPrism ? "#6e1c47" : deckWin.tileBg
                        gradient: deckWin.isPrism ? prismMediaGrad : null
                        Gradient {
                            id: prismMediaGrad
                            GradientStop { position: 0.0; color: "#6e1c47" }
                            GradientStop { position: 1.0; color: "#331024" }
                        }
                        clip: true
                        border.width: deckWin.kbIdx === 1 ? 2 : 1
                        border.color: deckWin.kbIdx === 1 ? "#ffffff" : deckWin.tileBorder
                        Rectangle {
                            visible: deckWin.isPrism
                            anchors.fill: parent
                            gradient: Gradient {
                                GradientStop { position: 0.0; color: "#12ffffff" }
                                GradientStop { position: 0.38; color: "#00ffffff" }
                            }
                        }
                        opacity: deckWin.revealStep >= 2 ? 1.0 : 0.0
                        transform: [
                            Scale { origin.x: tileNowPlaying.width / 2; origin.y: tileNowPlaying.height / 2; xScale: tileNowPlaying.pressScale; yScale: tileNowPlaying.pressScale },
                            Rotation { origin.x: tileNowPlaying.width / 2; origin.y: tileNowPlaying.height / 2; axis { x: 0; y: 1; z: 0 } angle: tileNowPlaying.tiltY },
                            Rotation { origin.x: tileNowPlaying.width / 2; origin.y: tileNowPlaying.height / 2; axis { x: 1; y: 0; z: 0 } angle: tileNowPlaying.tiltX },
                            Rotation {
                            origin.x: -tileNowPlaying.x - 36; origin.y: tileNowPlaying.height / 2
                            axis { x: 0; y: 1; z: 0 }
                            angle: Theme.reduceMotion ? 0 : (deckWin.turnOutActive ? Motion.turnOutDeg : (deckWin.revealStep >= 2 ? 0 : Motion.turnInDeg))
                            Behavior on angle { NumberAnimation { duration: Theme.reduceMotion ? 0 : (deckWin.turnOutActive ? Motion.turnOutMs : Motion.turnInMs); easing.type: Easing.BezierSpline; easing.bezierCurve: deckWin.turnOutActive ? Motion.turnOutCurve : Motion.settleCurve } }
                        }
                        ]
                        property real tiltX: 0
                        property real tiltY: 0
                        property real pressScale: 1.0
                        Behavior on tiltX { NumberAnimation { duration: Theme.reduceMotion ? 0 : Motion.tiltMs; easing.type: Easing.BezierSpline; easing.bezierCurve: Motion.settleCurve } }
                        Behavior on tiltY { NumberAnimation { duration: Theme.reduceMotion ? 0 : Motion.tiltMs; easing.type: Easing.BezierSpline; easing.bezierCurve: Motion.settleCurve } }
                        Behavior on pressScale { NumberAnimation { duration: Theme.reduceMotion ? 0 : Motion.tiltMs; easing.type: Easing.BezierSpline; easing.bezierCurve: Motion.settleCurve } }
                        Behavior on opacity { NumberAnimation { duration: deckWin.animMs; easing.type: Easing.OutCubic } }

                        Rectangle { anchors.top: parent.top; anchors.left: parent.left; anchors.right: parent.right; height: 3; color: deckWin.isPrism ? Theme.cMagenta : Theme.accent; opacity: deckWin.activePlayer && deckWin.activePlayer.isPlaying ? 1.0 : (deckWin.isPrism ? 0.55 : 0.45) }

                        ColumnLayout {
                            anchors.fill: parent
                            anchors.margins: 22
                            spacing: 6

                            RowLayout {
                                Layout.fillWidth: true
                                Text {
                                    text: "now playing"
                                    color: deckWin.dimFg
                                    font.family: Theme.fontMono
                                    font.pixelSize: 12
                                }
                                Item { Layout.fillWidth: true }
                                Text {
                                    visible: deckWin.activePlayer !== null
                                    text: deckWin.fmtDur(deckWin.mprisPosSec) +
                                          (deckWin.activePlayer && deckWin.activePlayer.length > 0 ? (" / " + deckWin.fmtDur(deckWin.activePlayer.length)) : "")
                                    color: deckWin.dimFg
                                    font.family: Theme.fontMono
                                    font.pixelSize: 12
                                }
                            }

                            Item { Layout.fillHeight: true }

                            Text {
                                Layout.fillWidth: true
                                text: (deckWin.activePlayer && deckWin.activePlayer.trackTitle) ? deckWin.activePlayer.trackTitle : "nothing playing"
                                color: Theme.fg
                                font.family: Theme.fontDisplay
                                font.pixelSize: 20
                                font.weight: Font.Light
                                elide: Text.ElideRight
                            }

                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 10
                                Text {
                                    Layout.fillWidth: true
                                    text: (deckWin.activePlayer && deckWin.activePlayer.trackArtist) ? deckWin.activePlayer.trackArtist : "start music in pulse or a browser"
                                    color: deckWin.dimFg
                                    font.family: Theme.fontUi
                                    font.pixelSize: 12
                                    elide: Text.ElideRight
                                }
                                Row {
                                    visible: deckWin.activePlayer !== null
                                    spacing: 6
                                    Repeater {
                                        model: [
                                            { label: "prev", act: "prev" },
                                            { label: (deckWin.activePlayer && deckWin.activePlayer.isPlaying) ? "pause" : "play", act: "toggle" },
                                            { label: "next", act: "next" }
                                        ]
                                        delegate: Rectangle {
                                            width: mpLbl.implicitWidth + 18
                                            height: 28
                                            color: mpMa.containsMouse ? "#2c2c2c" : "#222222"
                                            border.width: 1
                                            border.color: "#333333"
                                            Text {
                                                id: mpLbl
                                                anchors.centerIn: parent
                                                text: modelData.label
                                                color: Theme.fg
                                                font.family: Theme.fontMono
                                                font.pixelSize: 12
                                            }
                                            MouseArea {
                                                id: mpMa
                                                anchors.fill: parent
                                                hoverEnabled: true
                                                cursorShape: Qt.PointingHandCursor
                                                onClicked: {
                                                    const pl = deckWin.activePlayer;
                                                    if (!pl) return;
                                                    if (modelData.act === "prev" && pl.canGoPrevious) pl.previous();
                                                    else if (modelData.act === "next" && pl.canGoNext) pl.next();
                                                    else if (modelData.act === "toggle" && pl.canTogglePlaying) pl.togglePlaying();
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }

                        // Thin bottom playback progress bar
                        Rectangle {
                            visible: deckWin.activePlayer !== null && deckWin.activePlayer.length > 0
                            anchors.left: parent.left
                            anchors.bottom: parent.bottom
                            height: 3
                            width: Math.max(0, Math.min(parent.width, parent.width * (deckWin.mprisPosSec / Math.max(1, deckWin.activePlayer ? deckWin.activePlayer.length : 1))))
                            color: deckWin.isPrism ? Theme.cMagenta : Theme.accent
                        }

                        MouseArea {
                            anchors.fill: parent
                            z: -1
                            cursorShape: Qt.PointingHandCursor
                            property real _px: 0; property real _py: 0; property bool _dragged: false
                            onPressed: (ev) => { _dragged = false; _px = ev.x; _py = ev.y; const t = Motion.calcTilt(ev.x, ev.y, tileNowPlaying.width, tileNowPlaying.height); tileNowPlaying.tiltX = t.rx; tileNowPlaying.tiltY = t.ry; tileNowPlaying.pressScale = t.scale; }
                            onPositionChanged: (ev) => { if (pressed && !_dragged && Math.hypot(ev.x - _px, ev.y - _py) > Motion.dragCancelPx) { _dragged = true; tileNowPlaying.tiltX = 0; tileNowPlaying.tiltY = 0; tileNowPlaying.pressScale = 1.0; } }
                            onReleased: { tileNowPlaying.tiltX = 0; tileNowPlaying.tiltY = 0; tileNowPlaying.pressScale = 1.0; }
                            onCanceled: { tileNowPlaying.tiltX = 0; tileNowPlaying.tiltY = 0; tileNowPlaying.pressScale = 1.0; }
                            onClicked: if (!_dragged) deckWin.activateKb(1)
                        }
                    }

                    // ── 2: RECENT FILES (2x1) — clickable real files ──────────
                    Rectangle {
                        id: tileRecent
                        x: (gridHost.colW + deckWin.gap) * 2
                        y: gridHost.rowH + deckWin.gap
                        width: gridHost.colW * 2 + deckWin.gap
                        height: gridHost.rowH
                        color: deckWin.isPrism ? "#6e340e" : deckWin.tileBg
                        gradient: deckWin.isPrism ? prismRecentGrad : null
                        Gradient {
                            id: prismRecentGrad
                            GradientStop { position: 0.0; color: "#6e340e" }
                            GradientStop { position: 1.0; color: "#331808" }
                        }
                        clip: true
                        border.width: deckWin.kbIdx === 2 ? 2 : 1
                        border.color: deckWin.kbIdx === 2 ? "#ffffff" : deckWin.tileBorder
                        Rectangle { visible: deckWin.isPrism; anchors.top: parent.top; anchors.left: parent.left; anchors.right: parent.right; height: 2; color: "#e67e22" }
                        Rectangle {
                            visible: deckWin.isPrism
                            anchors.fill: parent
                            gradient: Gradient {
                                GradientStop { position: 0.0; color: "#10ffffff" }
                                GradientStop { position: 0.38; color: "#00ffffff" }
                            }
                        }
                        opacity: deckWin.revealStep >= 3 ? 1.0 : 0.0
                        transform: Rotation {
                            origin.x: -tileRecent.x - 36; origin.y: tileRecent.height / 2
                            axis { x: 0; y: 1; z: 0 }
                            angle: Theme.reduceMotion ? 0 : (deckWin.turnOutActive ? Motion.turnOutDeg : (deckWin.revealStep >= 3 ? 0 : Motion.turnInDeg))
                            Behavior on angle { NumberAnimation { duration: Theme.reduceMotion ? 0 : (deckWin.turnOutActive ? Motion.turnOutMs : Motion.turnInMs); easing.type: Easing.BezierSpline; easing.bezierCurve: deckWin.turnOutActive ? Motion.turnOutCurve : Motion.settleCurve } }
                        }
                        Behavior on opacity { NumberAnimation { duration: deckWin.animMs; easing.type: Easing.OutCubic } }

                        ColumnLayout {
                            anchors.fill: parent
                            anchors.margins: 22
                            spacing: 8

                            Text {
                                text: "recent files"
                                color: deckWin.dimFg
                                font.family: Theme.fontMono
                                font.pixelSize: 12
                            }

                            Text {
                                visible: deckWin.recentFiles.length === 0
                                text: "no recent files"
                                color: deckWin.dimFg
                                font.family: Theme.fontDisplay
                                font.pixelSize: 20
                                font.weight: Font.Light
                            }

                            Column {
                                Layout.fillWidth: true
                                Layout.fillHeight: true
                                visible: deckWin.recentFiles.length > 0
                                spacing: 4
                                Repeater {
                                    model: deckWin.recentFiles
                                    delegate: Rectangle {
                                        width: parent.width
                                        height: 28
                                        color: rfMa.containsMouse ? "#252525" : "transparent"
                                        RowLayout {
                                            anchors.fill: parent
                                            anchors.leftMargin: 4
                                            anchors.rightMargin: 4
                                            spacing: 10
                                            Text {
                                                Layout.fillWidth: true
                                                text: modelData.name
                                                color: Theme.fg
                                                font.family: Theme.fontUi
                                                font.pixelSize: 14
                                                elide: Text.ElideRight
                                            }
                                            Text {
                                                text: "open"
                                                visible: rfMa.containsMouse
                                                color: deckWin.dimFg
                                                font.family: Theme.fontMono
                                                font.pixelSize: 12
                                            }
                                        }
                                        MouseArea {
                                            id: rfMa
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: deckWin.openRecentFile(modelData.path)
                                        }
                                    }
                                }
                            }
                        }
                    }

                    // ── 3: NEXT ALARM (1x1) ───────────────────────────────────
                    Rectangle {
                        id: tileAlarm
                        x: 0
                        y: (gridHost.rowH + deckWin.gap) * 2
                        width: gridHost.colW
                        height: gridHost.rowH
                        color: deckWin.isPrism ? "#214b7d" : deckWin.tileBg
                        gradient: deckWin.isPrism ? prismAlarmGrad : null
                        Gradient {
                            id: prismAlarmGrad
                            GradientStop { position: 0.0; color: "#214b7d" }
                            GradientStop { position: 1.0; color: "#122a47" }
                        }
                        clip: true
                        border.width: deckWin.kbIdx === 3 ? 2 : 1
                        border.color: deckWin.kbIdx === 3 ? "#ffffff" : deckWin.tileBorder
                        Rectangle {
                            visible: deckWin.isPrism
                            anchors.fill: parent
                            gradient: Gradient {
                                GradientStop { position: 0.0; color: "#10ffffff" }
                                GradientStop { position: 0.38; color: "#00ffffff" }
                            }
                        }
                        opacity: deckWin.revealStep >= 4 ? 1.0 : 0.0
                        transform: [
                            Scale { origin.x: tileAlarm.width / 2; origin.y: tileAlarm.height / 2; xScale: tileAlarm.pressScale; yScale: tileAlarm.pressScale },
                            Rotation { origin.x: tileAlarm.width / 2; origin.y: tileAlarm.height / 2; axis { x: 0; y: 1; z: 0 } angle: tileAlarm.tiltY },
                            Rotation { origin.x: tileAlarm.width / 2; origin.y: tileAlarm.height / 2; axis { x: 1; y: 0; z: 0 } angle: tileAlarm.tiltX },
                            Rotation {
                            origin.x: -tileAlarm.x - 36; origin.y: tileAlarm.height / 2
                            axis { x: 0; y: 1; z: 0 }
                            angle: Theme.reduceMotion ? 0 : (deckWin.turnOutActive ? Motion.turnOutDeg : (deckWin.revealStep >= 4 ? 0 : Motion.turnInDeg))
                            Behavior on angle { NumberAnimation { duration: Theme.reduceMotion ? 0 : (deckWin.turnOutActive ? Motion.turnOutMs : Motion.turnInMs); easing.type: Easing.BezierSpline; easing.bezierCurve: deckWin.turnOutActive ? Motion.turnOutCurve : Motion.settleCurve } }
                        }
                        ]
                        property real tiltX: 0
                        property real tiltY: 0
                        property real pressScale: 1.0
                        Behavior on tiltX { NumberAnimation { duration: Theme.reduceMotion ? 0 : Motion.tiltMs; easing.type: Easing.BezierSpline; easing.bezierCurve: Motion.settleCurve } }
                        Behavior on tiltY { NumberAnimation { duration: Theme.reduceMotion ? 0 : Motion.tiltMs; easing.type: Easing.BezierSpline; easing.bezierCurve: Motion.settleCurve } }
                        Behavior on pressScale { NumberAnimation { duration: Theme.reduceMotion ? 0 : Motion.tiltMs; easing.type: Easing.BezierSpline; easing.bezierCurve: Motion.settleCurve } }
                        Behavior on opacity { NumberAnimation { duration: deckWin.animMs; easing.type: Easing.OutCubic } }

                        Rectangle { anchors.top: parent.top; anchors.left: parent.left; anchors.right: parent.right; height: 3; color: deckWin.isPrism ? (deckWin.nextAlarmText === "no alarms" ? Theme.cTeal : Theme.cAmber) : Theme.accent; opacity: deckWin.nextAlarmText === "no alarms" ? 0.5 : 1.0 }

                        ColumnLayout {
                            anchors.fill: parent
                            anchors.margins: 22
                            spacing: 4
                            transform: Scale {
                                origin.x: 120; origin.y: 60
                                yScale: 1.0
                                SequentialAnimation on yScale {
                                    running: deckWin.flipAlarm && !Theme.reduceMotion
                                    NumberAnimation { to: 0.0; duration: 310; easing.type: Easing.InOutCubic }
                                    NumberAnimation { to: 1.0; duration: 310; easing.type: Easing.InOutCubic }
                                }
                            }
                            Text { text: "next alarm"; color: deckWin.dimFg; font.family: Theme.fontMono; font.pixelSize: 12 }
                            Item { Layout.fillHeight: true }
                            Text {
                                text: deckWin.nextAlarmText
                                color: Theme.fg
                                font.family: Theme.fontDisplay
                                font.pixelSize: 28
                                font.weight: Font.Light
                                elide: Text.ElideRight
                                Layout.fillWidth: true
                            }
                            Text {
                                text: deckWin.nextAlarmSub
                                color: deckWin.dimFg
                                font.family: Theme.fontMono
                                font.pixelSize: 12
                                elide: Text.ElideRight
                                Layout.fillWidth: true
                            }
                        }
                        MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; property real _px: 0; property real _py: 0; property bool _dragged: false
                            onPressed: (ev) => { _dragged = false; _px = ev.x; _py = ev.y; const t = Motion.calcTilt(ev.x, ev.y, tileAlarm.width, tileAlarm.height); tileAlarm.tiltX = t.rx; tileAlarm.tiltY = t.ry; tileAlarm.pressScale = t.scale; }
                            onPositionChanged: (ev) => { if (pressed && !_dragged && Math.hypot(ev.x - _px, ev.y - _py) > Motion.dragCancelPx) { _dragged = true; tileAlarm.tiltX = 0; tileAlarm.tiltY = 0; tileAlarm.pressScale = 1.0; } }
                            onReleased: { tileAlarm.tiltX = 0; tileAlarm.tiltY = 0; tileAlarm.pressScale = 1.0; }
                            onCanceled: { tileAlarm.tiltX = 0; tileAlarm.tiltY = 0; tileAlarm.pressScale = 1.0; } onClicked: if (!_dragged) deckWin.activateKb(3) }
                    }

                    // ── 4: BATTERY (1x1) or STORAGE when no battery ───────────
                    Rectangle {
                        id: tilePowerOrStorage
                        x: gridHost.colW + deckWin.gap
                        y: (gridHost.rowH + deckWin.gap) * 2
                        width: gridHost.colW
                        height: gridHost.rowH
                        color: deckWin.isPrism ? "#1e5c2c" : deckWin.tileBg
                        gradient: deckWin.isPrism ? prismBatGrad : null
                        Gradient {
                            id: prismBatGrad
                            GradientStop { position: 0.0; color: "#1e5c2c" }
                            GradientStop { position: 1.0; color: "#103018" }
                        }
                        clip: true
                        border.width: deckWin.kbIdx === 4 ? 2 : 1
                        border.color: deckWin.kbIdx === 4 ? "#ffffff" : deckWin.tileBorder
                        Rectangle {
                            visible: deckWin.isPrism
                            anchors.fill: parent
                            gradient: Gradient {
                                GradientStop { position: 0.0; color: "#10ffffff" }
                                GradientStop { position: 0.38; color: "#00ffffff" }
                            }
                        }
                        opacity: deckWin.revealStep >= 5 ? 1.0 : 0.0
                        transform: [
                            Scale { origin.x: tilePowerOrStorage.width / 2; origin.y: tilePowerOrStorage.height / 2; xScale: tilePowerOrStorage.pressScale; yScale: tilePowerOrStorage.pressScale },
                            Rotation { origin.x: tilePowerOrStorage.width / 2; origin.y: tilePowerOrStorage.height / 2; axis { x: 0; y: 1; z: 0 } angle: tilePowerOrStorage.tiltY },
                            Rotation { origin.x: tilePowerOrStorage.width / 2; origin.y: tilePowerOrStorage.height / 2; axis { x: 1; y: 0; z: 0 } angle: tilePowerOrStorage.tiltX },
                            Rotation {
                            origin.x: -tilePowerOrStorage.x - 36; origin.y: tilePowerOrStorage.height / 2
                            axis { x: 0; y: 1; z: 0 }
                            angle: Theme.reduceMotion ? 0 : (deckWin.turnOutActive ? Motion.turnOutDeg : (deckWin.revealStep >= 5 ? 0 : Motion.turnInDeg))
                            Behavior on angle { NumberAnimation { duration: Theme.reduceMotion ? 0 : (deckWin.turnOutActive ? Motion.turnOutMs : Motion.turnInMs); easing.type: Easing.BezierSpline; easing.bezierCurve: deckWin.turnOutActive ? Motion.turnOutCurve : Motion.settleCurve } }
                        }
                        ]
                        property real tiltX: 0
                        property real tiltY: 0
                        property real pressScale: 1.0
                        Behavior on tiltX { NumberAnimation { duration: Theme.reduceMotion ? 0 : Motion.tiltMs; easing.type: Easing.BezierSpline; easing.bezierCurve: Motion.settleCurve } }
                        Behavior on tiltY { NumberAnimation { duration: Theme.reduceMotion ? 0 : Motion.tiltMs; easing.type: Easing.BezierSpline; easing.bezierCurve: Motion.settleCurve } }
                        Behavior on pressScale { NumberAnimation { duration: Theme.reduceMotion ? 0 : Motion.tiltMs; easing.type: Easing.BezierSpline; easing.bezierCurve: Motion.settleCurve } }
                        Behavior on opacity { NumberAnimation { duration: deckWin.animMs; easing.type: Easing.OutCubic } }

                        Rectangle {
                            anchors.top: parent.top; anchors.left: parent.left; anchors.right: parent.right; height: 3
                            color: deckWin.isPrism
                                   ? (deckWin.hasBattery
                                      ? (deckWin.batteryPct <= 15 && !deckWin.onAcPower ? Theme.cCrimson : (deckWin.batteryPct <= 30 && !deckWin.onAcPower ? Theme.cAmber : Theme.cEmerald))
                                      : (deckWin.storagePct >= 90 ? Theme.cCrimson : Theme.cEmerald))
                                   : Theme.accent
                        }

                        ColumnLayout {
                            anchors.fill: parent
                            anchors.margins: 22
                            spacing: 4
                            transform: Scale {
                                origin.x: 120; origin.y: 60
                                yScale: 1.0
                                SequentialAnimation on yScale {
                                    running: deckWin.flipPower && !Theme.reduceMotion
                                    NumberAnimation { to: 0.0; duration: 310; easing.type: Easing.InOutCubic }
                                    NumberAnimation { to: 1.0; duration: 310; easing.type: Easing.InOutCubic }
                                }
                            }
                            Text {
                                text: deckWin.hasBattery ? "battery" : "storage"
                                color: deckWin.dimFg
                                font.family: Theme.fontMono
                                font.pixelSize: 12
                            }
                            Item { Layout.fillHeight: true }
                            Text {
                                text: deckWin.hasBattery ? (deckWin.batteryPct + "%") : (deckWin.storageFree + " free")
                                color: Theme.fg
                                font.family: Theme.fontDisplay
                                font.pixelSize: 28
                                font.weight: Font.Light
                                elide: Text.ElideRight
                                Layout.fillWidth: true
                            }
                            Rectangle {
                                Layout.fillWidth: true
                                Layout.preferredHeight: 4
                                color: "#2b2b2b"
                                Rectangle {
                                    height: parent.height
                                    width: Math.round(parent.width * Math.min(1, (deckWin.hasBattery ? deckWin.batteryPct : deckWin.storagePct) / 100))
                                    color: Theme.fg
                                }
                            }
                            Text {
                                text: deckWin.hasBattery
                                      ? (deckWin.onAcPower ? "plugged in" : "on battery")
                                      : (deckWin.storageTotal ? (deckWin.storagePct + "% of " + deckWin.storageTotal) : "root disk")
                                color: deckWin.dimFg
                                font.family: Theme.fontMono
                                font.pixelSize: 12
                            }
                        }
                        MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; property real _px: 0; property real _py: 0; property bool _dragged: false
                            onPressed: (ev) => { _dragged = false; _px = ev.x; _py = ev.y; const t = Motion.calcTilt(ev.x, ev.y, tilePowerOrStorage.width, tilePowerOrStorage.height); tilePowerOrStorage.tiltX = t.rx; tilePowerOrStorage.tiltY = t.ry; tilePowerOrStorage.pressScale = t.scale; }
                            onPositionChanged: (ev) => { if (pressed && !_dragged && Math.hypot(ev.x - _px, ev.y - _py) > Motion.dragCancelPx) { _dragged = true; tilePowerOrStorage.tiltX = 0; tilePowerOrStorage.tiltY = 0; tilePowerOrStorage.pressScale = 1.0; } }
                            onReleased: { tilePowerOrStorage.tiltX = 0; tilePowerOrStorage.tiltY = 0; tilePowerOrStorage.pressScale = 1.0; }
                            onCanceled: { tilePowerOrStorage.tiltX = 0; tilePowerOrStorage.tiltY = 0; tilePowerOrStorage.pressScale = 1.0; } onClicked: if (!_dragged) deckWin.activateKb(4) }
                    }

                    // ── 5: SYSTEM (1x1) — live CPU & RAM ──────────────────────
                    Rectangle {
                        id: tileSystem
                        x: (gridHost.colW + deckWin.gap) * 2
                        y: (gridHost.rowH + deckWin.gap) * 2
                        width: gridHost.colW
                        height: gridHost.rowH
                        color: deckWin.isPrism ? "#17566e" : deckWin.tileBg
                        gradient: deckWin.isPrism ? prismSysGrad : null
                        Gradient {
                            id: prismSysGrad
                            GradientStop { position: 0.0; color: "#17566e" }
                            GradientStop { position: 1.0; color: "#0d2e3b" }
                        }
                        clip: true
                        border.width: deckWin.kbIdx === 5 ? 2 : 1
                        border.color: deckWin.kbIdx === 5 ? "#ffffff" : deckWin.tileBorder
                        Rectangle {
                            visible: deckWin.isPrism
                            anchors.fill: parent
                            gradient: Gradient {
                                GradientStop { position: 0.0; color: "#10ffffff" }
                                GradientStop { position: 0.38; color: "#00ffffff" }
                            }
                        }
                        opacity: deckWin.revealStep >= 6 ? 1.0 : 0.0
                        transform: [
                            Scale { origin.x: tileSystem.width / 2; origin.y: tileSystem.height / 2; xScale: tileSystem.pressScale; yScale: tileSystem.pressScale },
                            Rotation { origin.x: tileSystem.width / 2; origin.y: tileSystem.height / 2; axis { x: 0; y: 1; z: 0 } angle: tileSystem.tiltY },
                            Rotation { origin.x: tileSystem.width / 2; origin.y: tileSystem.height / 2; axis { x: 1; y: 0; z: 0 } angle: tileSystem.tiltX },
                            Rotation {
                            origin.x: -tileSystem.x - 36; origin.y: tileSystem.height / 2
                            axis { x: 0; y: 1; z: 0 }
                            angle: Theme.reduceMotion ? 0 : (deckWin.turnOutActive ? Motion.turnOutDeg : (deckWin.revealStep >= 6 ? 0 : Motion.turnInDeg))
                            Behavior on angle { NumberAnimation { duration: Theme.reduceMotion ? 0 : (deckWin.turnOutActive ? Motion.turnOutMs : Motion.turnInMs); easing.type: Easing.BezierSpline; easing.bezierCurve: deckWin.turnOutActive ? Motion.turnOutCurve : Motion.settleCurve } }
                        }
                        ]
                        property real tiltX: 0
                        property real tiltY: 0
                        property real pressScale: 1.0
                        Behavior on tiltX { NumberAnimation { duration: Theme.reduceMotion ? 0 : Motion.tiltMs; easing.type: Easing.BezierSpline; easing.bezierCurve: Motion.settleCurve } }
                        Behavior on tiltY { NumberAnimation { duration: Theme.reduceMotion ? 0 : Motion.tiltMs; easing.type: Easing.BezierSpline; easing.bezierCurve: Motion.settleCurve } }
                        Behavior on pressScale { NumberAnimation { duration: Theme.reduceMotion ? 0 : Motion.tiltMs; easing.type: Easing.BezierSpline; easing.bezierCurve: Motion.settleCurve } }
                        Behavior on opacity { NumberAnimation { duration: deckWin.animMs; easing.type: Easing.OutCubic } }

                        Rectangle { anchors.top: parent.top; anchors.left: parent.left; anchors.right: parent.right; height: 3; color: deckWin.isPrism ? Theme.cCyan : Theme.accent }

                        ColumnLayout {
                            anchors.fill: parent
                            anchors.margins: 22
                            spacing: 6
                            transform: Scale {
                                origin.x: 120; origin.y: 60
                                yScale: 1.0
                                SequentialAnimation on yScale {
                                    running: deckWin.flipSystem && !Theme.reduceMotion
                                    NumberAnimation { to: 0.0; duration: 310; easing.type: Easing.InOutCubic }
                                    NumberAnimation { to: 1.0; duration: 310; easing.type: Easing.InOutCubic }
                                }
                            }
                            Text { text: "system"; color: deckWin.dimFg; font.family: Theme.fontMono; font.pixelSize: 12 }
                            Item { Layout.fillHeight: true }
                            RowLayout {
                                Layout.fillWidth: true
                                Text { text: "cpu"; color: deckWin.dimFg; font.family: Theme.fontMono; font.pixelSize: 12; Layout.preferredWidth: 38 }
                                Rectangle {
                                    Layout.fillWidth: true; Layout.preferredHeight: 4; color: "#2b2b2b"
                                    Rectangle { height: parent.height; width: Math.round(parent.width * Math.min(1, ((deckWin.sysMon ? deckWin.sysMon.cpuPercent : 0) / 100))); color: deckWin.isPrism ? Theme.cCyan : Theme.accent; Behavior on width { NumberAnimation { duration: 240 } } }
                                }
                                Text { text: (deckWin.sysMon ? deckWin.sysMon.cpuPercent : 0) + "%"; color: Theme.fg; font.family: Theme.fontMono; font.pixelSize: 12; Layout.preferredWidth: 38; horizontalAlignment: Text.AlignRight }
                            }
                            RowLayout {
                                Layout.fillWidth: true
                                Text { text: "ram"; color: deckWin.dimFg; font.family: Theme.fontMono; font.pixelSize: 12; Layout.preferredWidth: 38 }
                                Rectangle {
                                    Layout.fillWidth: true; Layout.preferredHeight: 4; color: "#2b2b2b"
                                    Rectangle { height: parent.height; width: Math.round(parent.width * Math.min(1, ((deckWin.sysMon ? deckWin.sysMon.ramPercent : 0) / 100))); color: deckWin.isPrism ? Theme.cTeal : Theme.accent; Behavior on width { NumberAnimation { duration: 240 } } }
                                }
                                Text { text: (deckWin.sysMon ? deckWin.sysMon.ramPercent : 0) + "%"; color: Theme.fg; font.family: Theme.fontMono; font.pixelSize: 12; Layout.preferredWidth: 38; horizontalAlignment: Text.AlignRight }
                            }
                        }
                        MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; property real _px: 0; property real _py: 0; property bool _dragged: false
                            onPressed: (ev) => { _dragged = false; _px = ev.x; _py = ev.y; const t = Motion.calcTilt(ev.x, ev.y, tileSystem.width, tileSystem.height); tileSystem.tiltX = t.rx; tileSystem.tiltY = t.ry; tileSystem.pressScale = t.scale; }
                            onPositionChanged: (ev) => { if (pressed && !_dragged && Math.hypot(ev.x - _px, ev.y - _py) > Motion.dragCancelPx) { _dragged = true; tileSystem.tiltX = 0; tileSystem.tiltY = 0; tileSystem.pressScale = 1.0; } }
                            onReleased: { tileSystem.tiltX = 0; tileSystem.tiltY = 0; tileSystem.pressScale = 1.0; }
                            onCanceled: { tileSystem.tiltX = 0; tileSystem.tiltY = 0; tileSystem.pressScale = 1.0; } onClicked: if (!_dragged) deckWin.activateKb(5) }
                    }

                    // ── 6: ALL APPS (1x1) ─────────────────────────────────────
                    Rectangle {
                        id: tileAllApps
                        x: (gridHost.colW + deckWin.gap) * 3
                        y: (gridHost.rowH + deckWin.gap) * 2
                        width: gridHost.colW
                        height: gridHost.rowH
                        color: deckWin.isPrism ? "#4c2270" : deckWin.tileBg
                        gradient: deckWin.isPrism ? prismAppsGrad : null
                        Gradient {
                            id: prismAppsGrad
                            GradientStop { position: 0.0; color: "#4c2270" }
                            GradientStop { position: 1.0; color: "#241138" }
                        }
                        clip: true
                        border.width: deckWin.kbIdx === 6 ? 2 : 1
                        border.color: deckWin.kbIdx === 6 ? "#ffffff" : deckWin.tileBorder
                        Rectangle {
                            visible: deckWin.isPrism
                            anchors.fill: parent
                            gradient: Gradient {
                                GradientStop { position: 0.0; color: "#10ffffff" }
                                GradientStop { position: 0.38; color: "#00ffffff" }
                            }
                        }
                        opacity: deckWin.revealStep >= 7 ? 1.0 : 0.0
                        transform: [
                            Scale { origin.x: tileAllApps.width / 2; origin.y: tileAllApps.height / 2; xScale: tileAllApps.pressScale; yScale: tileAllApps.pressScale },
                            Rotation { origin.x: tileAllApps.width / 2; origin.y: tileAllApps.height / 2; axis { x: 0; y: 1; z: 0 } angle: tileAllApps.tiltY },
                            Rotation { origin.x: tileAllApps.width / 2; origin.y: tileAllApps.height / 2; axis { x: 1; y: 0; z: 0 } angle: tileAllApps.tiltX },
                            Rotation {
                            origin.x: -tileAllApps.x - 36; origin.y: tileAllApps.height / 2
                            axis { x: 0; y: 1; z: 0 }
                            angle: Theme.reduceMotion ? 0 : (deckWin.turnOutActive ? Motion.turnOutDeg : (deckWin.revealStep >= 7 ? 0 : Motion.turnInDeg))
                            Behavior on angle { NumberAnimation { duration: Theme.reduceMotion ? 0 : (deckWin.turnOutActive ? Motion.turnOutMs : Motion.turnInMs); easing.type: Easing.BezierSpline; easing.bezierCurve: deckWin.turnOutActive ? Motion.turnOutCurve : Motion.settleCurve } }
                        }
                        ]
                        property real tiltX: 0
                        property real tiltY: 0
                        property real pressScale: 1.0
                        Behavior on tiltX { NumberAnimation { duration: Theme.reduceMotion ? 0 : Motion.tiltMs; easing.type: Easing.BezierSpline; easing.bezierCurve: Motion.settleCurve } }
                        Behavior on tiltY { NumberAnimation { duration: Theme.reduceMotion ? 0 : Motion.tiltMs; easing.type: Easing.BezierSpline; easing.bezierCurve: Motion.settleCurve } }
                        Behavior on pressScale { NumberAnimation { duration: Theme.reduceMotion ? 0 : Motion.tiltMs; easing.type: Easing.BezierSpline; easing.bezierCurve: Motion.settleCurve } }
                        Behavior on opacity { NumberAnimation { duration: deckWin.animMs; easing.type: Easing.OutCubic } }

                        Rectangle { anchors.top: parent.top; anchors.left: parent.left; anchors.right: parent.right; height: 3; color: deckWin.isPrism ? Theme.cCobalt : Theme.accent }

                        ColumnLayout {
                            anchors.fill: parent
                            anchors.margins: 22
                            spacing: 4
                            transform: Scale {
                                origin.x: 120; origin.y: 60
                                yScale: 1.0
                                SequentialAnimation on yScale {
                                    running: deckWin.flipApps && !Theme.reduceMotion
                                    NumberAnimation { to: 0.0; duration: 310; easing.type: Easing.InOutCubic }
                                    NumberAnimation { to: 1.0; duration: 310; easing.type: Easing.InOutCubic }
                                }
                            }
                            Text { text: "all apps"; color: deckWin.dimFg; font.family: Theme.fontMono; font.pixelSize: 12 }
                            Item { Layout.fillHeight: true }
                            Text {
                                text: String(deckWin.appCount)
                                color: Theme.fg
                                font.family: Theme.fontDisplay
                                font.pixelSize: 28
                                font.weight: Font.Light
                            }
                            Text {
                                text: "browse installed →"
                                color: deckWin.dimFg
                                font.family: Theme.fontMono
                                font.pixelSize: 12
                            }
                        }
                        MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; property real _px: 0; property real _py: 0; property bool _dragged: false
                            onPressed: (ev) => { _dragged = false; _px = ev.x; _py = ev.y; const t = Motion.calcTilt(ev.x, ev.y, tileAllApps.width, tileAllApps.height); tileAllApps.tiltX = t.rx; tileAllApps.tiltY = t.ry; tileAllApps.pressScale = t.scale; }
                            onPositionChanged: (ev) => { if (pressed && !_dragged && Math.hypot(ev.x - _px, ev.y - _py) > Motion.dragCancelPx) { _dragged = true; tileAllApps.tiltX = 0; tileAllApps.tiltY = 0; tileAllApps.pressScale = 1.0; } }
                            onReleased: { tileAllApps.tiltX = 0; tileAllApps.tiltY = 0; tileAllApps.pressScale = 1.0; }
                            onCanceled: { tileAllApps.tiltX = 0; tileAllApps.tiltY = 0; tileAllApps.pressScale = 1.0; } onClicked: if (!_dragged) deckWin.activateKb(6) }
                    }

                    // ── 7+: CUSTOMIZABLE APP WIDGETS (place, reorder, resize, color, remove) ──
                    Row {
                        visible: gridHost.hasPins
                        x: 0
                        y: gridHost.mainH + deckWin.gap
                        width: gridHost.width
                        height: gridHost.pinRowH
                        spacing: deckWin.gap

                        Repeater {
                            model: deckWin.pinnedTiles || []
                            delegate: Rectangle {
                                id: pinWidgetTile
                                property real tiltX: 0
                                property real tiltY: 0
                                property real pressScale: 1.0
                                Behavior on tiltX { NumberAnimation { duration: Theme.reduceMotion ? 0 : Motion.tiltMs; easing.type: Easing.BezierSpline; easing.bezierCurve: Motion.settleCurve } }
                                Behavior on tiltY { NumberAnimation { duration: Theme.reduceMotion ? 0 : Motion.tiltMs; easing.type: Easing.BezierSpline; easing.bezierCurve: Motion.settleCurve } }
                                Behavior on pressScale { NumberAnimation { duration: Theme.reduceMotion ? 0 : Motion.tiltMs; easing.type: Easing.BezierSpline; easing.bezierCurve: Motion.settleCurve } }
                                transform: [
                                    Scale { origin.x: pinWidgetTile.width / 2; origin.y: pinWidgetTile.height / 2; xScale: pinWidgetTile.pressScale; yScale: pinWidgetTile.pressScale },
                                    Rotation { origin.x: pinWidgetTile.width / 2; origin.y: pinWidgetTile.height / 2; axis { x: 0; y: 1; z: 0 } angle: pinWidgetTile.tiltY },
                                    Rotation { origin.x: pinWidgetTile.width / 2; origin.y: pinWidgetTile.height / 2; axis { x: 1; y: 0; z: 0 } angle: pinWidgetTile.tiltX }
                                ]
                                readonly property bool isKb: deckWin.kbIdx === (7 + index)
                                readonly property string wSize: modelData.size || "1x1"
                                readonly property var runWin: deckWin._widgetRunningWin(modelData)
                                readonly property string iconSrc: deckWin._widgetIconSrc(modelData)
                                readonly property real spanMult: (wSize === "2x1" || wSize === "wide" || wSize === "2x2" || wSize === "large") ? 2 : 1
                                readonly property real baseW: gridHost.colW
                                width: Math.min(gridHost.width, baseW * spanMult + (spanMult > 1 ? deckWin.gap : 0))
                                height: gridHost.pinRowH
                                color: deckWin.isPrism ? (modelData.color || Theme.accent) : deckWin.tileBg
                                clip: true
                                border.width: (isKb || deckWin.widgetEditMode) ? 2 : 1
                                border.color: isKb ? "#ffffff" : (deckWin.widgetEditMode ? Theme.accent : deckWin.tileBorder)

                                Rectangle {
                                    visible: deckWin.isPrism
                                    anchors.fill: parent
                                    gradient: Gradient {
                                        GradientStop { position: 0.0; color: "#14ffffff" }
                                        GradientStop { position: 0.42; color: "#00000000" }
                                    }
                                }

                                Rectangle {
                                    visible: !deckWin.isPrism
                                    anchors.top: parent.top; anchors.left: parent.left; anchors.right: parent.right
                                    height: 3
                                    color: modelData.color || Theme.accent
                                    opacity: runWin ? 1.0 : 0.65
                                }

                                ColumnLayout {
                                    anchors.fill: parent
                                    anchors.margins: 14
                                    spacing: 4

                                    RowLayout {
                                        Layout.fillWidth: true
                                        spacing: 8
                                        Rectangle {
                                            width: 24; height: 24
                                            color: "#222222"
                                            Image {
                                                id: wIc
                                                anchors.fill: parent; anchors.margins: 2
                                                source: iconSrc
                                                fillMode: Image.PreserveAspectFit
                                                asynchronous: true
                                                visible: status === Image.Ready && iconSrc.length > 0
                                            }
                                            Text {
                                                anchors.centerIn: parent
                                                visible: !wIc.visible
                                                text: (modelData.name || "A").charAt(0).toUpperCase()
                                                color: "#ffffff"
                                                font.family: Theme.fontDisplay
                                                font.pixelSize: 12
                                            }
                                        }
                                        Text {
                                            text: runWin ? "running" : "widget"
                                            color: runWin ? Theme.accentText : deckWin.dimFg
                                            font.family: Theme.fontMono
                                            font.pixelSize: 12
                                        }
                                        Item { Layout.fillWidth: true }
                                        Text {
                                            visible: !deckWin.widgetEditMode
                                            text: (wSize === "wide" ? "2x1" : (wSize === "large" ? "2x2" : (wSize === "medium" ? "1x1" : wSize)))
                                            color: deckWin.dimFg
                                            font.family: Theme.fontMono
                                            font.pixelSize: 12
                                        }
                                    }

                                    Item { Layout.fillHeight: true }

                                    Text {
                                        Layout.fillWidth: true
                                        text: runWin && spanMult > 1 ? (runWin.title || modelData.name || "app") : (modelData.name || "app").toLowerCase()
                                        color: Theme.fg
                                        font.family: Theme.fontDisplay
                                        font.pixelSize: 14
                                        font.weight: Font.Light
                                        elide: Text.ElideRight
                                    }
                                }

                                // Edit controls (move left/right, resize, color, remove)
                                Row {
                                    visible: deckWin.widgetEditMode
                                    anchors.top: parent.top
                                    anchors.right: parent.right
                                    anchors.margins: 6
                                    spacing: 3
                                    z: 10

                                    Rectangle {
                                        width: 22; height: 22; color: "#262626"; border.width: 1; border.color: "#444444"
                                        Text { anchors.centerIn: parent; text: "←"; color: "#ffffff"; font.pixelSize: 12 }
                                        MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: deckWin.movePinned(index, -1) }
                                    }
                                    Rectangle {
                                        width: 22; height: 22; color: "#262626"; border.width: 1; border.color: "#444444"
                                        Text { anchors.centerIn: parent; text: "→"; color: "#ffffff"; font.pixelSize: 12 }
                                        MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: deckWin.movePinned(index, 1) }
                                    }
                                    Rectangle {
                                        width: 34; height: 22; color: "#262626"; border.width: 1; border.color: "#444444"
                                        Text { anchors.centerIn: parent; text: "size"; color: "#ffffff"; font.family: Theme.fontMono; font.pixelSize: 12 }
                                        MouseArea {
                                            anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                                            onClicked: {
                                                const nextSz = (wSize === "2x1" || wSize === "wide") ? "1x1" : "2x1";
                                                deckWin.cyclePinnedSize(index, nextSz);
                                            }
                                        }
                                    }
                                    Rectangle {
                                        width: 22; height: 22; color: modelData.color || Theme.accent; border.width: 1; border.color: "#ffffff"
                                        MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: deckWin.cyclePinnedColor(index) }
                                    }
                                    Rectangle {
                                        width: 22; height: 22; color: Theme.cCrimson
                                        Text { anchors.centerIn: parent; text: "×"; color: "#ffffff"; font.pixelSize: 12 }
                                        MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: deckWin.removePinned(index) }
                                    }
                                }

                                MouseArea {
                                    anchors.fill: parent
                                    acceptedButtons: Qt.LeftButton | Qt.RightButton
                                    cursorShape: Qt.PointingHandCursor
                                    property real _px: 0; property real _py: 0; property bool _dragged: false
                                    onPressed: (ev) => { _dragged = false; _px = ev.x; _py = ev.y; const t = Motion.calcTilt(ev.x, ev.y, pinWidgetTile.width, pinWidgetTile.height); pinWidgetTile.tiltX = t.rx; pinWidgetTile.tiltY = t.ry; pinWidgetTile.pressScale = t.scale; }
                                    onPositionChanged: (ev) => { if (pressed && !_dragged && Math.hypot(ev.x - _px, ev.y - _py) > Motion.dragCancelPx) { _dragged = true; pinWidgetTile.tiltX = 0; pinWidgetTile.tiltY = 0; pinWidgetTile.pressScale = 1.0; } }
                                    onReleased: { pinWidgetTile.tiltX = 0; pinWidgetTile.tiltY = 0; pinWidgetTile.pressScale = 1.0; }
                                    onCanceled: { pinWidgetTile.tiltX = 0; pinWidgetTile.tiltY = 0; pinWidgetTile.pressScale = 1.0; }
                                    onClicked: (ev) => {
                                        if (_dragged) return;
                                        if (ev.button === Qt.RightButton) {
                                            deckWin.widgetEditMode = !deckWin.widgetEditMode;
                                        } else if (!deckWin.widgetEditMode) {
                                            if (runWin) deckWin.resumeWindow(String(runWin.id));
                                            else deckWin.launchPinned(modelData);
                                        }
                                    }
                                }
                            }
                        }
                    }
                    }

                    // ── BELOW THE FOLD: EXTRA SCROLLABLE REAL-DATA WIDGETS ───
                    Item {
                        id: extraWidgetsHost
                        y: gridHost.height + deckWin.gap * 2
                        width: deckScroll.width
                        height: 586
                        readonly property real colW: (width - deckWin.gap * 3) / 4
                        readonly property real rH: 184

                        // Clipboard (2x1)
                        Rectangle {
                            x: 0; y: 0
                            width: extraWidgetsHost.colW * 2 + deckWin.gap
                            height: extraWidgetsHost.rH
                            color: deckWin.isPrism ? "#2c3f54" : deckWin.tileBg
                            gradient: deckWin.isPrism ? prismClipGrad : null
                            Gradient { id: prismClipGrad; GradientStop { position: 0.0; color: "#364d66" } GradientStop { position: 1.0; color: "#1c2836" } }
                            clip: true
                            border.width: 1; border.color: deckWin.tileBorder
                            Rectangle { visible: deckWin.isPrism; anchors.fill: parent; gradient: Gradient { GradientStop { position: 0.0; color: "#10ffffff" } GradientStop { position: 0.4; color: "#00ffffff" } } }
                            Rectangle { visible: !deckWin.isPrism; anchors.left: parent.left; anchors.top: parent.top; anchors.bottom: parent.bottom; width: 3; color: Theme.accent; opacity: deckWin.clipboardEntries.length > 0 ? 1.0 : 0.4 }

                            ColumnLayout {
                                anchors.fill: parent
                                anchors.margins: 22
                                spacing: 6
                                Text { text: "clipboard"; color: deckWin.dimFg; font.family: Theme.fontMono; font.pixelSize: 12 }
                                Text {
                                    visible: deckWin.clipboardEntries.length === 0
                                    text: "clipboard empty"
                                    color: deckWin.dimFg
                                    font.family: Theme.fontDisplay
                                    font.pixelSize: 20
                                    font.weight: Font.Light
                                }
                                Column {
                                    Layout.fillWidth: true; Layout.fillHeight: true
                                    visible: deckWin.clipboardEntries.length > 0
                                    spacing: 4
                                    Repeater {
                                        model: deckWin.clipboardEntries
                                        delegate: Rectangle {
                                            width: parent.width; height: 26
                                            color: cbMa.containsMouse ? "#252525" : "transparent"
                                            Text {
                                                anchors.verticalCenter: parent.verticalCenter
                                                anchors.left: parent.left; anchors.leftMargin: 4
                                                anchors.right: parent.right; anchors.rightMargin: 4
                                                text: String(modelData).replace(/\s+/g, " ").trim()
                                                color: Theme.fg
                                                font.family: Theme.fontMono
                                                font.pixelSize: 12
                                                elide: Text.ElideRight
                                            }
                                            MouseArea {
                                                id: cbMa
                                                anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                                                onClicked: {
                                                    SoundEngine.play("press");
                                                    Quickshell.execDetached(["wl-copy", String(modelData)]);
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }

                        // Notifications (2x1)
                        Rectangle {
                            x: (extraWidgetsHost.colW + deckWin.gap) * 2; y: 0
                            width: extraWidgetsHost.colW * 2 + deckWin.gap
                            height: extraWidgetsHost.rH
                            color: deckWin.isPrism ? "#6b3908" : deckWin.tileBg
                            gradient: deckWin.isPrism ? prismNotifGrad : null
                            Gradient { id: prismNotifGrad; GradientStop { position: 0.0; color: "#6b3908" } GradientStop { position: 1.0; color: "#331c05" } }
                            clip: true
                            border.width: 1; border.color: deckWin.tileBorder
                            Rectangle { visible: deckWin.isPrism; anchors.fill: parent; gradient: Gradient { GradientStop { position: 0.0; color: "#10ffffff" } GradientStop { position: 0.4; color: "#00ffffff" } } }
                            Rectangle { visible: !deckWin.isPrism; anchors.left: parent.left; anchors.top: parent.top; anchors.bottom: parent.bottom; width: 3; color: (deckWin.notifications && deckWin.notifications.length > 0) ? Theme.accent : "#333333" }

                            ColumnLayout {
                                anchors.fill: parent
                                anchors.margins: 22
                                spacing: 6
                                Text { text: "notifications"; color: deckWin.dimFg; font.family: Theme.fontMono; font.pixelSize: 12 }
                                Text {
                                    visible: !deckWin.notifications || deckWin.notifications.length === 0
                                    text: "all caught up"
                                    color: deckWin.dimFg
                                    font.family: Theme.fontDisplay
                                    font.pixelSize: 20
                                    font.weight: Font.Light
                                }
                                Column {
                                    Layout.fillWidth: true; Layout.fillHeight: true
                                    visible: deckWin.notifications && deckWin.notifications.length > 0
                                    spacing: 4
                                    Repeater {
                                        model: (deckWin.notifications || []).slice(0, 3)
                                        delegate: Rectangle {
                                            width: parent.width; height: 32
                                            color: dnMa.containsMouse ? "#252525" : "transparent"
                                            RowLayout {
                                                anchors.fill: parent; anchors.leftMargin: 4; anchors.rightMargin: 4; spacing: 8
                                                Text { text: modelData.title || "notification"; color: Theme.fg; font.family: Theme.fontUi; font.pixelSize: 14; elide: Text.ElideRight; Layout.preferredWidth: 160 }
                                                Text { text: modelData.body || ""; color: deckWin.dimFg; font.family: Theme.fontUi; font.pixelSize: 12; elide: Text.ElideRight; Layout.fillWidth: true }
                                                Text { text: "×"; visible: dnMa.containsMouse; color: deckWin.dimFg; font.pixelSize: 14 }
                                            }
                                            MouseArea {
                                                id: dnMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                                                onClicked: deckWin.dismissNotification(index)
                                            }
                                        }
                                    }
                                }
                            }
                        }

                        // Network (1x1)
                        Rectangle {
                            x: 0; y: extraWidgetsHost.rH + deckWin.gap
                            width: extraWidgetsHost.colW; height: extraWidgetsHost.rH
                            color: deckWin.isPrism ? "#174b6e" : deckWin.tileBg
                            gradient: deckWin.isPrism ? prismNetGrad : null
                            Gradient { id: prismNetGrad; GradientStop { position: 0.0; color: "#174b6e" } GradientStop { position: 1.0; color: "#0b2638" } }
                            clip: true
                            border.width: 1; border.color: deckWin.tileBorder
                            Rectangle { visible: deckWin.isPrism; anchors.fill: parent; gradient: Gradient { GradientStop { position: 0.0; color: "#10ffffff" } GradientStop { position: 0.4; color: "#00ffffff" } } }
                            Rectangle { visible: !deckWin.isPrism; anchors.top: parent.top; anchors.left: parent.left; anchors.right: parent.right; height: 3; color: deckWin.netTitle === "offline" ? "#333333" : Theme.accent }
                            ColumnLayout {
                                anchors.fill: parent; anchors.margins: 22; spacing: 4
                                Text { text: "network"; color: deckWin.dimFg; font.family: Theme.fontMono; font.pixelSize: 12 }
                                Item { Layout.fillHeight: true }
                                Text { text: deckWin.netTitle; color: Theme.fg; font.family: Theme.fontDisplay; font.pixelSize: 20; font.weight: Font.Light; elide: Text.ElideRight; Layout.fillWidth: true }
                                Text { text: deckWin.netSub; color: deckWin.dimFg; font.family: Theme.fontMono; font.pixelSize: 12; elide: Text.ElideRight; Layout.fillWidth: true }
                            }
                            MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: deckWin.launchBuiltin("control") }
                        }

                        // Bluetooth (1x1)
                        Rectangle {
                            x: extraWidgetsHost.colW + deckWin.gap; y: extraWidgetsHost.rH + deckWin.gap
                            width: extraWidgetsHost.colW; height: extraWidgetsHost.rH
                            color: deckWin.isPrism ? "#273370" : deckWin.tileBg
                            gradient: deckWin.isPrism ? prismBtGrad : null
                            Gradient { id: prismBtGrad; GradientStop { position: 0.0; color: "#273370" } GradientStop { position: 1.0; color: "#131938" } }
                            clip: true
                            border.width: 1; border.color: deckWin.tileBorder
                            Rectangle { visible: deckWin.isPrism; anchors.fill: parent; gradient: Gradient { GradientStop { position: 0.0; color: "#10ffffff" } GradientStop { position: 0.4; color: "#00ffffff" } } }
                            Rectangle { visible: !deckWin.isPrism; anchors.top: parent.top; anchors.left: parent.left; anchors.right: parent.right; height: 3; color: deckWin.btTitle === "off" ? "#333333" : Theme.accent }
                            ColumnLayout {
                                anchors.fill: parent; anchors.margins: 22; spacing: 4
                                Text { text: "bluetooth"; color: deckWin.dimFg; font.family: Theme.fontMono; font.pixelSize: 12 }
                                Item { Layout.fillHeight: true }
                                Text { text: deckWin.btTitle; color: Theme.fg; font.family: Theme.fontDisplay; font.pixelSize: 20; font.weight: Font.Light; elide: Text.ElideRight; Layout.fillWidth: true }
                                Text { text: deckWin.btSub; color: deckWin.dimFg; font.family: Theme.fontMono; font.pixelSize: 12; elide: Text.ElideRight; Layout.fillWidth: true }
                            }
                            MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: deckWin.launchBuiltin("control") }
                        }

                        // Storage (1x1)
                        Rectangle {
                            x: (extraWidgetsHost.colW + deckWin.gap) * 2; y: extraWidgetsHost.rH + deckWin.gap
                            width: extraWidgetsHost.colW; height: extraWidgetsHost.rH
                            color: deckWin.isPrism ? "#1e5c2c" : deckWin.tileBg
                            gradient: deckWin.isPrism ? prismStorGrad : null
                            Gradient { id: prismStorGrad; GradientStop { position: 0.0; color: "#1e5c2c" } GradientStop { position: 1.0; color: "#103018" } }
                            clip: true
                            border.width: 1; border.color: deckWin.tileBorder
                            Rectangle { visible: deckWin.isPrism; anchors.fill: parent; gradient: Gradient { GradientStop { position: 0.0; color: "#10ffffff" } GradientStop { position: 0.4; color: "#00ffffff" } } }
                            Rectangle { visible: !deckWin.isPrism; anchors.top: parent.top; anchors.left: parent.left; anchors.right: parent.right; height: 3; color: Theme.accent }
                            ColumnLayout {
                                anchors.fill: parent; anchors.margins: 22; spacing: 4
                                Text { text: "storage"; color: deckWin.dimFg; font.family: Theme.fontMono; font.pixelSize: 12 }
                                Item { Layout.fillHeight: true }
                                Text { text: deckWin.storageFree + " free"; color: Theme.fg; font.family: Theme.fontDisplay; font.pixelSize: 28; font.weight: Font.Light; elide: Text.ElideRight; Layout.fillWidth: true }
                                Rectangle {
                                    Layout.fillWidth: true; Layout.preferredHeight: 4; color: "#2b2b2b"
                                    Rectangle { height: parent.height; width: Math.round(parent.width * Math.min(1, deckWin.storagePct / 100)); color: Theme.fg }
                                }
                                Text { text: deckWin.storageTotal ? (deckWin.storagePct + "% of " + deckWin.storageTotal) : "root disk"; color: deckWin.dimFg; font.family: Theme.fontMono; font.pixelSize: 12 }
                            }
                            MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: deckWin.launchBuiltin("index") }
                        }

                        // Uptime & Kernel (1x1)
                        Rectangle {
                            x: (extraWidgetsHost.colW + deckWin.gap) * 3; y: extraWidgetsHost.rH + deckWin.gap
                            width: extraWidgetsHost.colW; height: extraWidgetsHost.rH
                            color: deckWin.isPrism ? "#14574e" : deckWin.tileBg
                            gradient: deckWin.isPrism ? prismUpGrad : null
                            Gradient { id: prismUpGrad; GradientStop { position: 0.0; color: "#14574e" } GradientStop { position: 1.0; color: "#0a2c28" } }
                            clip: true
                            border.width: 1; border.color: deckWin.tileBorder
                            Rectangle { visible: deckWin.isPrism; anchors.fill: parent; gradient: Gradient { GradientStop { position: 0.0; color: "#10ffffff" } GradientStop { position: 0.4; color: "#00ffffff" } } }
                            Rectangle { visible: !deckWin.isPrism; anchors.top: parent.top; anchors.left: parent.left; anchors.right: parent.right; height: 3; color: Theme.accent }
                            ColumnLayout {
                                anchors.fill: parent; anchors.margins: 22; spacing: 4
                                Text { text: "uptime"; color: deckWin.dimFg; font.family: Theme.fontMono; font.pixelSize: 12 }
                                Item { Layout.fillHeight: true }
                                Text { text: deckWin.uptimeText; color: Theme.fg; font.family: Theme.fontDisplay; font.pixelSize: 28; font.weight: Font.Light; elide: Text.ElideRight; Layout.fillWidth: true }
                                Text { text: deckWin.kernelText; color: deckWin.dimFg; font.family: Theme.fontMono; font.pixelSize: 12; elide: Text.ElideRight; Layout.fillWidth: true }
                            }
                            MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: deckWin.launchBuiltin("control") }
                        }

                        // Latest Screenshot (2x1) — actual thumbnail preview, clickable!
                        Rectangle {
                            x: 0; y: (extraWidgetsHost.rH + deckWin.gap) * 2
                            width: extraWidgetsHost.colW * 2 + deckWin.gap
                            height: extraWidgetsHost.rH
                            color: deckWin.isPrism ? "#242442" : deckWin.tileBg
                            clip: true
                            border.width: 1; border.color: deckWin.tileBorder
                            Rectangle { visible: !deckWin.isPrism; anchors.top: parent.top; anchors.left: parent.left; anchors.right: parent.right; height: 3; color: Theme.accent }
                            Image {
                                anchors.fill: parent
                                source: deckWin.latestShotPath.length > 0 ? ("file://" + deckWin.latestShotPath) : ""
                                fillMode: Image.PreserveAspectCrop
                                asynchronous: true
                                visible: status === Image.Ready && deckWin.latestShotPath.length > 0
                                opacity: 0.55
                            }
                            Rectangle {
                                anchors.fill: parent
                                visible: deckWin.latestShotPath.length > 0
                                gradient: Gradient {
                                    GradientStop { position: 0.0; color: "#22000000" }
                                    GradientStop { position: 1.0; color: "#cc000000" }
                                }
                            }
                            ColumnLayout {
                                anchors.fill: parent; anchors.margins: 22; spacing: 4
                                Text { text: "latest screenshot"; color: deckWin.latestShotPath.length > 0 ? "#e6ffffff" : deckWin.dimFg; font.family: Theme.fontMono; font.pixelSize: 12 }
                                Item { Layout.fillHeight: true }
                                Text {
                                    text: deckWin.latestShotName.length > 0 ? (deckWin.latestShotTime + "  ·  " + deckWin.latestShotName) : "no screenshots yet"
                                    color: deckWin.latestShotPath.length > 0 ? "#ffffff" : deckWin.dimFg
                                    font.family: Theme.fontDisplay; font.pixelSize: 20; font.weight: Font.Light
                                    elide: Text.ElideRight; Layout.fillWidth: true
                                }
                            }
                            MouseArea {
                                anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    if (deckWin.latestShotPath.length > 0) deckWin.openRecentFile(deckWin.latestShotPath);
                                    else deckWin.launchBuiltin("index");
                                }
                            }
                        }

                        // Recent Apps (2x1) — clean ExtraLight typography list inspired by metro-motion.html!
                        Rectangle {
                            x: (extraWidgetsHost.colW + deckWin.gap) * 2; y: (extraWidgetsHost.rH + deckWin.gap) * 2
                            width: extraWidgetsHost.colW * 2 + deckWin.gap
                            height: extraWidgetsHost.rH
                            color: deckWin.isPrism ? "#1c2a44" : deckWin.tileBg
                            clip: true
                            border.width: 1; border.color: deckWin.tileBorder
                            Rectangle { visible: !deckWin.isPrism; anchors.top: parent.top; anchors.left: parent.left; anchors.right: parent.right; height: 3; color: Theme.accent }
                            ColumnLayout {
                                anchors.fill: parent; anchors.margins: 22; spacing: 6
                                Text { text: "recent apps"; color: deckWin.dimFg; font.family: Theme.fontMono; font.pixelSize: 12 }
                                Text {
                                    visible: deckWin.recentAppNames.length === 0
                                    text: "no recent apps"
                                    color: deckWin.dimFg; font.family: Theme.fontDisplay; font.pixelSize: 20; font.weight: Font.Light
                                }
                                Grid {
                                    visible: deckWin.recentAppNames.length > 0
                                    Layout.fillWidth: true; Layout.fillHeight: true
                                    columns: 2; columnSpacing: 24; rowSpacing: 2
                                    Repeater {
                                        model: deckWin.recentAppNames
                                        delegate: Text {
                                            width: (parent.width - 24) / 2
                                            text: String(modelData).toLowerCase()
                                            color: raMa.containsMouse ? Theme.accentText : Theme.fg
                                            font.family: Theme.fontDisplay
                                            font.pixelSize: 20
                                            font.weight: Font.ExtraLight
                                            elide: Text.ElideRight
                                            MouseArea {
                                                id: raMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                                                onClicked: {
                                                    const nm = String(modelData).toLowerCase();
                                                    const builtins = ["tunnel", "index", "manifest", "lens", "pulse", "chronos", "control"];
                                                    if (builtins.indexOf(nm) !== -1) deckWin.launchBuiltin(nm);
                                                    else deckWin.launchPinned({ name: nm, appId: nm });
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }

                // ── SUBTLE FOOTER HINTS ──────────────────────────────────────
                RowLayout {
                    Layout.fillWidth: true
                    spacing: 24
                    Text {
                        text: "← desktop"
                        color: deckWin.dimFg
                        font.family: Theme.fontMono
                        font.pixelSize: 12
                        MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: deckWin.goDesktop() }
                    }
                    Item { Layout.fillWidth: true }
                    Text {
                        text: "scroll for more widgets  ·  ↑ search  ·  esc desktop"
                        color: deckWin.dimFg
                        font.family: Theme.fontMono
                        font.pixelSize: 12
                    }
                    Item { Layout.fillWidth: true }
                    Text {
                        visible: gridHost.hasPins
                        text: deckWin.widgetEditMode ? "done editing widgets" : "edit widgets"
                        color: deckWin.widgetEditMode ? Theme.accentText : deckWin.dimFg
                        font.family: Theme.fontMono
                        font.pixelSize: 12
                        MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: deckWin.widgetEditMode = !deckWin.widgetEditMode }
                    }
                    Text {
                        text: "all apps →"
                        color: deckWin.dimFg
                        font.family: Theme.fontMono
                        font.pixelSize: 12
                        MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: deckWin.goAllApps() }
                    }
                }
            }

            // Right-click Deck context menu
            MouseArea {
                visible: deckWin.deckCtxOpen
                anchors.fill: parent
                z: 90
                onClicked: deckWin.deckCtxOpen = false
            }
            Rectangle {
                visible: deckWin.deckCtxOpen
                x: deckWin.deckCtxX
                y: deckWin.deckCtxY
                width: 204
                height: deckCtxCol.implicitHeight + 12
                z: 100
                color: Theme.bgElev
                border.width: 1
                border.color: Theme.accent
                Column {
                    id: deckCtxCol
                    anchors.fill: parent
                    anchors.margins: 6
                    spacing: 2
                    Repeater {
                        model: [
                            { id: "search",  label: "search" },
                            { id: "apps",    label: "all apps" },
                            { id: "widgets", label: deckWin.widgetEditMode ? "done editing widgets" : "edit widgets" },
                            { id: "control", label: "control settings" },
                            { id: "desktop", label: "show desktop" },
                            { id: "reload",  label: "reload shell" }
                        ]
                        delegate: Rectangle {
                            width: deckCtxCol.width; height: 32
                            color: dcmMa.containsMouse ? Theme.accent : "transparent"
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                anchors.left: parent.left; anchors.leftMargin: 10
                                text: modelData.label
                                color: dcmMa.containsMouse ? "#ffffff" : Theme.fg
                                font.family: Theme.fontMono
                                font.pixelSize: 12
                            }
                            MouseArea {
                                id: dcmMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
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
