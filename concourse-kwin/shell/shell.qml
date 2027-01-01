import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Services.Notifications
import Quickshell.Services.Polkit
import "./components"
import "./apps"

ShellRoot {
    id: shellRoot

    // Resolved dynamically relative to this shell's own directory (never qrc:/qs-blackhole!)
    readonly property string shellDir: (Quickshell.env("CONCOURSE_SHELL") || String(Quickshell.shellDir || "")).replace(/^file:\/\//, "").replace(/\/$/, "")
    readonly property string repoRoot: shellDir.replace(/\/concourse-kwin\/shell\/?$/, "")
    readonly property string appLauncher: repoRoot + "/apps/bin/launch-app.sh"

    // Shell overlay state — built-in apps stay alive in runningApps until explicitly closed!
    property string viewMode: "deck"    // "deck" | "desktop" | "app" | "apps" | "tasks"
    property bool desktopOpen: viewMode === "desktop"
    property bool deckOpen: viewMode === "deck"
    property bool appsOpen: viewMode === "apps"
    property bool tasksOpen: viewMode === "tasks"
    property bool railOpen: false
    property bool splitMode: false      // true 2-pane split: leftApp + (rightApp | compact deck picker)
    property bool barHover: false       // true while cursor is at top edge / over bar
    property bool userMenuOpen: false   // top-right user + notifications popover
    property bool userHover: false
    property bool searchOpen: false
    property bool deckFromSearch: false
    property bool deskMinimizedActive: false
    property bool appMenuOpen: false     // universal search overlay (click "welcome"!)
    property bool powerMenuOpen: false  // bottom-right "shutdown ↗" menu
    property int typedChars: 0          // typewriter animation length on avatar hover
    property bool useStandaloneApps: true   // Launch real standalone PyQt6 apps instead of embedded QML!
    property string leftApp: ""         // primary/left built-in app fallback
    property string rightApp: ""        // secondary/right built-in app fallback
    property var runningApps: []        // built-in apps kept alive in background
    property string appFilter: ""
    property string searchQuery: ""
    property string localUser: Quickshell.env("USER") || "void"
    property var notifications: []

    onViewModeChanged: {
        // Global anti-stuck reset: leaving Deck clears transient overlays & overscroll counters
        deckFlick._overscrollRight = 0;
        deckFlick._overscrollLeft = 0;
        appsOverlay._appsOverscroll = 0;
        desktopOverlay._deskOverscroll = 0;
        if (viewMode !== "deck") {
            userMenuOpen = false;
            powerMenuOpen = false;
            searchOpen = false;
        }
    }

    // Real Tile-to-App Box-Morph Splash Animation state (0ms = off)
    // Launches the app IMMEDIATELY at t=0ms and literally expands from the
    // clicked tile's (x, y, width, height) box to fullscreen while waiting
    // for the real window to appear, then cross-fades cleanly into the app!
    property int splashDurationMs: 460
    property bool splashActive: false
    property bool splashExpanded: false
    property bool splashHalfRight: false
    property real splashStartX: 0
    property real splashStartY: 0
    property real splashStartW: 160
    property real splashStartH: 160
    property bool splashHasRect: false
    property string splashTitle: ""
    property string splashGlyph: ""
    property color splashColor: Theme.accent
    property var _preLaunchIds: []
    property bool _splashMinElapsed: false

    Timer {
        id: splashExpandTimer
        interval: 16
        repeat: false
        onTriggered: shellRoot.splashExpanded = true
    }

    Timer {
        id: splashMinTimer
        interval: 320
        repeat: false
        onTriggered: {
            shellRoot._splashMinElapsed = true;
            shellRoot._maybeFinishSplash();
        }
    }

    Timer {
        id: splashMaxTimer
        interval: 2200
        repeat: false
        onTriggered: shellRoot._finishSplash()
    }

    Timer {
        id: splashWatchTimer
        interval: 80
        repeat: true
        running: shellRoot.splashActive
        onTriggered: shellRoot._maybeFinishSplash()
    }

    function _maybeFinishSplash() {
        if (!splashActive || !_splashMinElapsed) return;
        const wins = compositor ? compositor.openWindows : [];
        const known = _preLaunchIds || [];
        for (let i = 0; i < wins.length; i++) {
            if (known.indexOf(String(wins[i].id)) === -1) {
                _finishSplash();
                return;
            }
        }
    }

    function _finishSplash() {
        splashExpandTimer.stop();
        splashMinTimer.stop();
        splashMaxTimer.stop();
        splashActive = false;
        splashExpanded = false;
        splashHalfRight = false;
        splashHasRect = false;
        _preLaunchIds = [];
    }

    function _beginSplash(title, glyph, col, halfRight, srcRect) {
        if (splashDurationMs <= 0 || Theme.reduceMotion) {
            SoundEngine.play("press");
            viewMode = "desktop";
            return;
        }
        splashHalfRight = Boolean(halfRight);
        splashTitle = String(title || "app").toLowerCase();
        splashGlyph = String(glyph || "▌▌");
        splashColor = col || Theme.accent;
        if (srcRect && srcRect.w > 8 && srcRect.h > 8) {
            splashHasRect = true;
            splashStartX = srcRect.x;
            splashStartY = srcRect.y;
            splashStartW = srcRect.w;
            splashStartH = srcRect.h;
        } else {
            splashHasRect = false;
        }
        _preLaunchIds = (compositor ? compositor.openWindows : []).map(w => String(w.id));
        _splashMinElapsed = false;
        splashExpanded = false;
        splashActive = true;
        SoundEngine.play("snap");
        splashExpandTimer.restart();
        splashMinTimer.interval = Math.max(280, Math.min(800, splashDurationMs));
        splashMinTimer.restart();
        splashMaxTimer.restart();
        viewMode = "desktop";
    }

    function launchFromTile(name, tileItem, halfRight) {
        let rect = null;
        if (tileItem && tileItem.mapToItem) {
            const pt = tileItem.mapToItem(null, 0, 0);
            rect = { x: pt.x, y: pt.y, w: tileItem.width, h: tileItem.height };
        }
        launchStandalone(name, halfRight, rect);
    }

    function openTasks() {
        compositor.refreshWindows();
        SoundEngine.play("plane");
        railOpen = false;
        userMenuOpen = false;
        powerMenuOpen = false;
        searchOpen = false;
        viewMode = "tasks";
    }

    function launchStandalone(name, halfRight, srcRect) {
        if (typeof globalSearch !== "undefined" && globalSearch.recordAppUsage) {
            globalSearch.recordAppUsage("concourse", name, name);
        }
        const meta = {
            tunnel:   { g: ">_", c: "#18221e" },
            index:    { g: "▤",  c: "#b87300" },
            manifest: { g: "✎",  c: "#6a00ff" },
            lens:     { g: "◫",  c: "#008a00" },
            pulse:    { g: "♪",  c: "#d80073" },
            chronos:  { g: "◷",  c: "#00aba9" },
            control:  { g: "⚙",  c: "#0089c7" }
        };
        const m = meta[name] || { g: "▌▌", c: Theme.accent };
        railOpen = false;
        userMenuOpen = false;
        searchOpen = false;
        splitMode = false;
        _beginSplash(name, m.g, m.c, halfRight, srcRect);
        // Spawn app IMMEDIATELY in parallel with the splash!
        Quickshell.execDetached([
            "sh", "-c",
            "exec \"$1\" \"$2\" >>/tmp/concourse-app.log 2>&1",
            "--", shellRoot.appLauncher, name
        ]);
    }

    function launchDesktopApp(entry, halfRight, srcRect) {
        if (!entry) return;
        const nm = (entry.name || entry.id || "app").toString();
        if (typeof globalSearch !== "undefined" && globalSearch.recordAppUsage) {
            globalSearch.recordAppUsage("desktop", nm, nm);
        }
        railOpen = false;
        userMenuOpen = false;
        searchOpen = false;
        splitMode = false;
        const glyph = nm.trim().charAt(0).toUpperCase() || "◆";
        _beginSplash(nm, glyph, Theme.accent, halfRight, srcRect);
        compositor.launchDesktopEntry(entry);
    }

    readonly property int contentTopMargin: 0
    readonly property bool barVisible: false
    readonly property string greetingText: {
        const h = new Date().getHours();
        const total = compositor.openWindows.length + runningApps.length;
        if (total >= 2) return total + " running";
        if (h < 12) return "good morning";
        if (h < 18) return "welcome";
        return "good evening";
    }
    readonly property string activeApp: leftApp

    // Typewriter timer with smooth grace reset (never gets stuck at 2-3 letters!)
    Timer {
        id: typeTimer
        interval: 75
        repeat: true
        running: shellRoot.userHover && shellRoot.notifications.length === 0 && shellRoot.typedChars < shellRoot.localUser.length
        onTriggered: shellRoot.typedChars += 1
    }
    Timer {
        id: resetTypeTimer
        interval: 220
        repeat: false
        onTriggered: {
            if (!shellRoot.userHover) shellRoot.typedChars = 0;
        }
    }
    onUserHoverChanged: {
        if (userHover) {
            resetTypeTimer.stop();
            if (notifications.length === 0 && typedChars === 0) typedChars = 1;
        } else {
            resetTypeTimer.restart();
        }
    }

    function pushNotif(title, body) {
        const dnd = (typeof taskbar !== "undefined" && taskbar.dndOn);
        if (!dnd) {
            SoundEngine.play("notify");
        }
        const arr = notifications.slice();
        arr.unshift({ id: Date.now(), title: title, body: body, time: timeStr });
        notifications = arr;
        if (!dnd && typeof taskbar !== "undefined" && taskbar.showToast) {
            taskbar.showToast(title, body);
        }
    }

    function _ensureRunning(name) {
        if (!name) return;
        if (runningApps.indexOf(name) === -1) {
            const copy = runningApps.slice();
            copy.push(name);
            runningApps = copy;
        }
    }

    function openBuiltinApp(name, targetSide) {
        if (useStandaloneApps && targetSide !== "left" && targetSide !== "right") {
            launchStandalone(name);
            return;
        }
        SoundEngine.play("toggle");
        _ensureRunning(name);
        if (targetSide === "right") {
            rightApp = name;
            splitMode = true;
            if (!leftApp) leftApp = name === "tunnel" ? "index" : "tunnel";
        } else if (splitMode && leftApp && leftApp !== name && targetSide !== "left") {
            rightApp = name;
        } else {
            leftApp = name;
            if (rightApp === name) rightApp = "";
        }
        railOpen = false;
        userMenuOpen = false;
        viewMode = "app";
    }

    function closeBuiltinApp(name) {
        SoundEngine.play("toggle");
        runningApps = runningApps.filter(a => a !== name);
        if (rightApp === name) { rightApp = ""; }
        if (leftApp === name) {
            if (rightApp.length > 0) { leftApp = rightApp; rightApp = ""; splitMode = false; }
            else { leftApp = runningApps.length > 0 ? runningApps[runningApps.length - 1] : ""; splitMode = false; }
        }
        viewMode = leftApp.length > 0 ? "app" : "desktop";
    }

    function splitSide(name, side) {
        SoundEngine.play("snap");
        _ensureRunning(name);
        if (side === "left") {
            if (rightApp === name) rightApp = "";
            leftApp = name;
        } else {
            if (leftApp === name) leftApp = "";
            rightApp = name;
        }
        splitMode = true;
        viewMode = "app";
    }

    function maximizeApp(name) {
        SoundEngine.play("snap");
        _ensureRunning(name);
        leftApp = name;
        rightApp = "";
        splitMode = false;
        viewMode = "app";
    }

    // Live clock
    property string timeStr: "14:53"
    function showDeck() {
        SoundEngine.play("toggle");
        railOpen = false;
        userMenuOpen = false;
        splitMode = false;
        if (viewMode === "deck") {
            viewMode = "desktop";
            compositor.restoreLastFocus();
        } else {
            viewMode = "deck";
        }
    }

    function lockSession() {
        SoundEngine.play("lock");
        Quickshell.execDetached([
            "sh", "-c",
            "loginctl lock-session >/dev/null 2>&1 || qdbus-qt6 org.freedesktop.ScreenSaver /ScreenSaver Lock >/dev/null 2>&1"
        ]);
    }

    function showDesktop() {
        SoundEngine.play("toggle");
        railOpen = false;
        userMenuOpen = false;
        splitMode = false;
        viewMode = "desktop";
    }

    function enterHalfSplit() {
        SoundEngine.play("snap");
        if (leftApp.length > 0) {
            viewMode = "app";
            splitMode = !splitMode;
            if (!splitMode) rightApp = "";
        } else if (compositor.hasNiri) {
            splitMode = !splitMode;
            compositor.snapSplitHorizontal();
        } else {
            viewMode = "deck";
        }
    }

    // Persistent pinned tiles (supports BOTH Concourse and 3rd-party apps!)
    property var pinnedTiles: []   // [{ name, appId, kind, size, color }]
    property string _pinFile: (Quickshell.env("HOME") || "") + "/.config/concourse/pinned-tiles.json"

    function _loadPins() {
        pinLoadProc.running = true;
    }

    // Live sync from ~/.config/concourse/settings.json (wallpaper, theme, accent, glass, motion, sounds)
    Process {
        id: settingsLoadProc
        command: ["sh", "-c", "cat \"$HOME/.config/concourse/settings.json\" 2>/dev/null || true"]
        stdout: SplitParser {
            splitMarker: ""
            onRead: (chunk) => {
                if (!chunk || chunk.trim().length === 0) return;
                try {
                    const s = JSON.parse(chunk);
                    if (s.theme_mode && Theme.themeMode !== s.theme_mode) Theme.themeMode = s.theme_mode;
                    if (s.accent_name && Theme.accentName !== s.accent_name) Theme.accentName = s.accent_name;
                    if (typeof s.glass_mode === "boolean" && Theme.glassMode !== s.glass_mode) Theme.glassMode = s.glass_mode;
                    if (typeof s.dense === "boolean" && Theme.dense !== s.dense) Theme.dense = s.dense;
                    if (typeof s.reduce_motion === "boolean" && Theme.reduceMotion !== s.reduce_motion) Theme.reduceMotion = s.reduce_motion;
                    if (typeof s.sounds_enabled === "boolean" && Theme.soundsEnabled !== s.sounds_enabled) Theme.soundsEnabled = s.sounds_enabled;
                    if (typeof s.wallpaper_path === "string" && Theme.wallpaperPath !== s.wallpaper_path) Theme.wallpaperPath = s.wallpaper_path;
                    if (typeof s.splash_duration_ms === "number" && shellRoot.splashDurationMs !== s.splash_duration_ms) shellRoot.splashDurationMs = s.splash_duration_ms;
                    if (typeof s.lock_timeout === "string") shellRoot.lockTimeoutStr = s.lock_timeout;
                    if (typeof s.sleep_timeout === "string") shellRoot.sleepTimeoutStr = s.sleep_timeout;
                } catch (e) {}
            }
        }
    }
    Timer {
        interval: 1500
        running: true
        repeat: true
        triggeredOnStart: true
        onTriggered: { if (!settingsLoadProc.running) settingsLoadProc.running = true; }
    }

    // Background Chronos alarm watcher (lives in ShellRoot so alarms ring even when Chronos is closed!)
    property var _firedAlarmKeys: ({})
    readonly property string _alarmsFile: (Quickshell.env("HOME") || "") + "/.config/concourse/alarms.json"
    Process {
        id: alarmCheckProc
        command: ["sh", "-c", "cat \"$HOME/.config/concourse/alarms.json\" 2>/dev/null || echo '[]'"]
        stdout: SplitParser {
            splitMarker: ""
            onRead: (chunk) => {
                if (!chunk || chunk.trim().length === 0) return;
                try {
                    const arr = JSON.parse(chunk);
                    if (!Array.isArray(arr) || arr.length === 0) return;
                    const now = new Date();
                    const hh = String(now.getHours()).padStart(2, "0");
                    const mm = String(now.getMinutes()).padStart(2, "0");
                    const hhmm = hh + ":" + mm;
                    const dayKey = now.getFullYear() + "-" + String(now.getMonth() + 1).padStart(2, "0") + "-" + String(now.getDate()).padStart(2, "0") + " " + hhmm;
                    let changed = false;
                    for (let i = 0; i < arr.length; i++) {
                        const a = arr[i];
                        if (!a || !a.enabled || a.time !== hhmm) continue;
                        const memKey = i + ":" + dayKey;
                        if (a.fired_key === dayKey || shellRoot._firedAlarmKeys[memKey]) continue;
                        a.fired_key = dayKey;
                        shellRoot._firedAlarmKeys[memKey] = true;
                        changed = true;
                        SoundEngine.play("theme");
                        shellRoot.pushNotif("alarm · " + a.time, a.label || "ring!");
                    }
                    if (changed) {
                        Quickshell.execDetached([
                            "python3", "-c",
                            "import os,sys; p=sys.argv[1]; tmp=p+'.tmp'; os.makedirs(os.path.dirname(p),exist_ok=True); open(tmp,'w').write(sys.argv[2]); os.replace(tmp,p)",
                            shellRoot._alarmsFile,
                            JSON.stringify(arr, null, 2)
                        ]);
                    }
                } catch (e) {}
            }
        }
    }
    // Idle screen-lock & auto-suspend timers driven by KWin ScreenSaver.GetSessionIdleTime()
    property string lockTimeoutStr: "15m"
    property string sleepTimeoutStr: "30m"
    property bool _idleLocked: false
    property bool _idleSuspended: false

    function _parseTimeoutMs(s) {
        const t = String(s || "").trim().toLowerCase();
        if (!t || t === "never" || t === "off" || t === "0") return 0;
        const m = t.match(/^(\d+)\s*(m|min|s|h)?$/);
        if (!m) return 0;
        const n = parseInt(m[1], 10);
        const unit = m[2] || "m";
        if (unit === "s") return n * 1000;
        if (unit === "h") return n * 3600000;
        return n * 60000;
    }

    Process {
        id: idlePollProc
        command: ["qdbus-qt6", "org.freedesktop.ScreenSaver", "/ScreenSaver", "org.freedesktop.ScreenSaver.GetSessionIdleTime"]
        stdout: SplitParser {
            splitMarker: ""
            onRead: (chunk) => {
                const idleMs = parseInt(String(chunk || "").trim(), 10);
                if (isNaN(idleMs)) return;
                const lockMs = shellRoot._parseTimeoutMs(shellRoot.lockTimeoutStr);
                const sleepMs = shellRoot._parseTimeoutMs(shellRoot.sleepTimeoutStr);
                if (idleMs < 10000) {
                    shellRoot._idleLocked = false;
                    shellRoot._idleSuspended = false;
                    return;
                }
                if (lockMs > 0 && idleMs >= lockMs && !shellRoot._idleLocked) {
                    shellRoot._idleLocked = true;
                    shellRoot.lockSession();
                }
                if (sleepMs > 0 && idleMs >= sleepMs && !shellRoot._idleSuspended) {
                    shellRoot._idleSuspended = true;
                    Quickshell.execDetached(["sh", "-c", "loginctl lock-session >/dev/null 2>&1 || true; systemctl suspend"]);
                }
            }
        }
    }

    Timer {
        interval: 30000
        running: true
        repeat: true
        onTriggered: { if (!idlePollProc.running) idlePollProc.running = true; }
    }

    Timer {
        interval: 15000
        running: true
        repeat: true
        triggeredOnStart: true
        onTriggered: { if (!alarmCheckProc.running) alarmCheckProc.running = true; }
    }
    function _savePins() {
        Quickshell.execDetached([
            "python3", "-c",
            "import os,sys; os.makedirs(os.path.dirname(sys.argv[1]), exist_ok=True); open(sys.argv[1],'w').write(sys.argv[2])",
            _pinFile, JSON.stringify(pinnedTiles)
        ]);
    }
    function pinAppToDeck(name, appId) {
        const clean = (name || "app").toString().toLowerCase().replace(/\s*—\s*concourse$/i, "");
        if (pinnedTiles.some(p => p.appId === appId && p.name === clean)) {
            pushNotif("already pinned", clean);
            return;
        }
        const palette = [Theme.cEmerald, Theme.cCobalt, Theme.cAmber, Theme.cViolet, Theme.cMagenta, Theme.cTeal, Theme.cCyan];
        const col = String(palette[pinnedTiles.length % palette.length]);
        const next = pinnedTiles.slice();
        next.push({ name: clean, appId: (appId || clean).toString(), size: "medium", color: col });
        pinnedTiles = next;
        _savePins();
        SoundEngine.play("snap");
        pushNotif("pinned to deck", clean);
    }
    function unpinTile(idx) {
        const next = pinnedTiles.slice();
        next.splice(idx, 1);
        pinnedTiles = next;
        _savePins();
        SoundEngine.play("tick");
    }
    function cyclePinnedSize(idx, newSize) {
        const next = pinnedTiles.slice();
        if (!next[idx]) return;
        next[idx] = Object.assign({}, next[idx], { size: newSize });
        pinnedTiles = next;
        _savePins();
    }
    function launchPinnedTile(item) {
        const known = ["tunnel", "index", "manifest", "lens", "pulse", "control", "chronos"];
        if (known.indexOf(item.name) !== -1) {
            openBuiltinApp(item.name);
            return;
        }
        // Try matching a real .desktop entry first (3rd-party apps!)
        const apps = (typeof DesktopEntries !== "undefined" && DesktopEntries.applications) ? DesktopEntries.applications.values : [];
        const match = apps.find(d => (d.id || "").toLowerCase() === item.appId.toLowerCase() || (d.name || "").toLowerCase() === item.name.toLowerCase());
        if (match) {
            launchDesktopApp(match);
            return;
        }
        _beginSplash(item.name || item.appId, String(item.name || "A").charAt(0).toUpperCase(), Theme.accent, false);
        compositor.launchCommand(item.appId || item.name);
    }

    Process {
        id: pinLoadProc
        command: ["sh", "-c", "cat \"$HOME/.config/concourse/pinned-tiles.json\" 2>/dev/null || echo '[]'"]
        stdout: SplitParser {
            splitMarker: ""
            onRead: (chunk) => {
                try {
                    const arr = JSON.parse(chunk);
                    if (Array.isArray(arr)) shellRoot.pinnedTiles = arr;
                } catch (e) {}
            }
        }
    }
    Component.onCompleted: {
        _loadPins();
        SoundEngine.play("startup");
    }

    // Check active desktop window helper
    function _leaveOverlayToApp() {
        viewMode = "desktop";
        compositor.restoreLastFocus();
    }
    property string dateStr: "thursday, december 31"
    property string dayNum: "31"
    property string weekdayStr: "thursday"

    Timer {
        interval: 1000
        running: true
        repeat: true
        triggeredOnStart: true
        onTriggered: {
            const now = new Date();
            shellRoot.timeStr = Qt.formatDateTime(now, "HH:mm");
            shellRoot.dateStr = Qt.formatDateTime(now, "dddd, MMMM d").toLowerCase();
            shellRoot.dayNum = Qt.formatDateTime(now, "d");
            shellRoot.weekdayStr = Qt.formatDateTime(now, "dddd").toLowerCase();
        }
    }

    CompositorAdapter {
        id: compositor
        onLaunched: {
            shellRoot.railOpen = false;
            shellRoot.splitMode = false;
            shellRoot.viewMode = "desktop";
        }
    }

    SystemMonitor {
        id: sysMon
    }

    // Native org.freedesktop.Notifications server (external apps flow into Concourse toasts & centre!)
    NotificationServer {
        id: notifServer
        keepOnReload: true
        bodySupported: true
        bodyMarkupSupported: false
        actionsSupported: false
        onNotification: (n) => {
            n.tracked = true;
            const title = (n.summary && n.summary.length > 0) ? n.summary : (n.appName || "notification");
            const body = n.body || "";
            shellRoot.pushNotif(title, body);
        }
    }

    // Native Polkit authentication agent with flat Metro password modal!
    PolkitAgent {
        id: polkitAgent
        path: "/org/concourse/PolicyKit1/AuthenticationAgent"
    }

    PanelWindow {
        id: polkitOverlay
        visible: polkitAgent.isActive && polkitAgent.flow !== null
        anchors { top: true; bottom: true; left: true; right: true }
        color: "transparent"
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.exclusionMode: ExclusionMode.Ignore
        WlrLayershell.keyboardFocus: visible ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

        Rectangle {
            anchors.fill: parent
            color: "#aa000000"
        }

        Rectangle {
            anchors.centerIn: parent
            width: 440
            implicitHeight: pkCol.implicitHeight + 48
            color: Theme.bgElev
            border.width: 2
            border.color: Theme.accent

            ColumnLayout {
                id: pkCol
                anchors.fill: parent
                anchors.margins: 24
                spacing: 14

                Text {
                    text: "authentication required"
                    color: Theme.fg
                    font.family: Theme.fontDisplay
                    font.pixelSize: 24
                    font.weight: Font.ExtraLight
                }
                Text {
                    Layout.fillWidth: true
                    wrapMode: Text.Wrap
                    text: polkitAgent.flow ? (polkitAgent.flow.message || polkitAgent.flow.actionId || "") : ""
                    color: Theme.fgMuted
                    font.family: Theme.fontDisplay
                    font.pixelSize: 13
                }
                Text {
                    visible: polkitAgent.flow && polkitAgent.flow.supplementaryMessage && polkitAgent.flow.supplementaryMessage.length > 0
                    Layout.fillWidth: true
                    wrapMode: Text.Wrap
                    text: polkitAgent.flow ? polkitAgent.flow.supplementaryMessage : ""
                    color: (polkitAgent.flow && polkitAgent.flow.supplementaryIsError) ? Theme.cCrimson : Theme.accent
                    font.family: Theme.fontDisplay
                    font.pixelSize: 12
                }
                Rectangle {
                    visible: polkitAgent.flow && polkitAgent.flow.isResponseRequired
                    Layout.fillWidth: true
                    Layout.preferredHeight: 40
                    color: Theme.bg
                    border.width: 1
                    border.color: Theme.accent
                    TextInput {
                        id: pkPassInp
                        anchors.fill: parent
                        anchors.leftMargin: 12
                        anchors.rightMargin: 12
                        verticalAlignment: TextInput.AlignVCenter
                        color: Theme.fg
                        font.family: Theme.fontDisplay
                        font.pixelSize: 14
                        echoMode: (polkitAgent.flow && polkitAgent.flow.responseVisible) ? TextInput.Normal : TextInput.Password
                        focus: polkitOverlay.visible
                        Keys.onReturnPressed: {
                            if (polkitAgent.flow) {
                                polkitAgent.flow.submit(text);
                                text = "";
                            }
                        }
                        Keys.onEscapePressed: {
                            if (polkitAgent.flow) polkitAgent.flow.cancelAuthenticationRequest();
                            text = "";
                        }
                    }
                }
                RowLayout {
                    Layout.fillWidth: true
                    Item { Layout.fillWidth: true }
                    Rectangle {
                        width: 88; height: 34
                        color: "transparent"; border.width: 1; border.color: Theme.borderStrong
                        Text { anchors.centerIn: parent; text: "cancel"; color: Theme.fg; font.family: Theme.fontMono; font.pixelSize: 12 }
                        MouseArea {
                            anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                if (polkitAgent.flow) polkitAgent.flow.cancelAuthenticationRequest();
                                pkPassInp.text = "";
                            }
                        }
                    }
                    Rectangle {
                        width: 112; height: 34
                        color: Theme.accent
                        Text { anchors.centerIn: parent; text: "authenticate"; color: "#ffffff"; font.family: Theme.fontMono; font.pixelSize: 12 }
                        MouseArea {
                            anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                if (polkitAgent.flow) {
                                    polkitAgent.flow.submit(pkPassInp.text);
                                    pkPassInp.text = "";
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    // IPC handler so Sway keybindings drive Concourse natively
    IpcHandler {
        target: "metro"
        function toggleDesktop(): void {
            if (shellRoot.viewMode === "desktop" && shellRoot.deskMinimizedActive) {
                shellRoot.deskMinimizedActive = false;
                compositor.restoreMinimized();
            } else {
                shellRoot.deskMinimizedActive = true;
                shellRoot.railOpen = false;
                shellRoot.userMenuOpen = false;
                shellRoot.searchOpen = false;
                shellRoot.splitMode = false;
                shellRoot.viewMode = "desktop";
                compositor.minimizeAll();
            }
        }
        function toggleDeck(): void {
            shellRoot.deckFromSearch = false;
            shellRoot.showDeck();
        }
        function openClipboard(): void {
            SoundEngine.play("toggle");
            shellRoot.railOpen = false;
            shellRoot.userMenuOpen = false;
            shellRoot.powerMenuOpen = false;
            globalSearch.initialQuery = "> clip ";
            shellRoot.searchOpen = true;
        }
        function superTap(): void {
            // Single-tap Super flow:
            //   Search closed -> open Search
            //   Search open   -> vertical infinite-scroll DOWN straight into Deck!
            //   Deck open     -> close Deck back to app/desktop
            if (shellRoot.searchOpen) {
                shellRoot.deckFromSearch = true;
                globalSearch.exitUpToDeck = true;
                shellRoot.searchOpen = false;
                SoundEngine.play("plane");
                shellRoot.viewMode = "deck";
            } else if (shellRoot.deckOpen) {
                shellRoot.deckFromSearch = false;
                shellRoot.showDeck();
            } else {
                SoundEngine.play("toggle");
                shellRoot.railOpen = false;
                shellRoot.userMenuOpen = false;
                shellRoot.powerMenuOpen = false;
                shellRoot.searchOpen = true;
            }
        }
        function toggleTasks(): void {
            compositor.refreshWindows();
            if (!shellRoot.tasksOpen) {
                taskSwitcher.selectedIndex = 0;
                shellRoot.railOpen = false;
                shellRoot.splitMode = false;
                shellRoot.viewMode = "tasks";
                SoundEngine.play("tick");
            } else {
                taskSwitcher.cycle(1);
            }
        }
        function quickAltTab(): void {
            if (!shellRoot.tasksOpen) {
                shellRoot.railOpen = false;
                shellRoot.splitMode = false;
                taskSwitcher.triggerQuickAltTab();
                shellRoot.viewMode = "tasks";
            } else {
                taskSwitcher.triggerQuickAltTab();
            }
        }
        function releaseAltTab(): void {
            taskSwitcher.releaseAltTab();
        }
        function pushNotification(title: string, body: string): void {
            shellRoot.pushNotif(title, body);
        }
        function toggleRail(): void {
            SoundEngine.play("toggle");
            shellRoot.railOpen = !shellRoot.railOpen;
        }
        function openTunnel(): void {
            shellRoot.openBuiltinApp("tunnel");
        }
        function openControl(): void {
            shellRoot.openBuiltinApp("control");
        }
        function openIndex(): void {
            shellRoot.openBuiltinApp("index");
        }
        function openManifest(): void {
            shellRoot.openBuiltinApp("manifest");
        }
        function openLens(): void {
            shellRoot.openBuiltinApp("lens");
        }
        function openPulse(): void {
            shellRoot.openBuiltinApp("pulse");
        }
        function openChronos(): void {
            shellRoot.openBuiltinApp("chronos");
        }
        function toggleSearch(): void {
            SoundEngine.play("toggle");
            shellRoot.searchOpen = !shellRoot.searchOpen;
        }
        function toggleAppMenu(): void {
            shellRoot.appMenuOpen = !shellRoot.appMenuOpen;
        }
        function toggleTaskbar(): void {
            taskbar.toggleBar();
        }
        function toggleQuickSettings(): void {
            taskbar.togglePanel("quick");
        }
        function toggleActionCenter(): void {
            taskbar.togglePanel("center");
        }
        function volumeUp(): void {
            taskbar.setVolume(taskbar.volumePct + 5);
        }
        function volumeDown(): void {
            taskbar.setVolume(taskbar.volumePct - 5);
        }
        function volumeMute(): void {
            taskbar.toggleMute();
        }
        function brightnessUp(): void {
            taskbar.setBrightness(taskbar.brightnessPct + 10);
        }
        function brightnessDown(): void {
            taskbar.setBrightness(taskbar.brightnessPct - 10);
        }
        function toggleAirplane(): void {
            taskbar.toggleQuick("air");
        }
        function snapSplit(): void {
            shellRoot.enterHalfSplit();
        }
        function openCompactDeck(): void {
            SoundEngine.play("snap");
            shellRoot.railOpen = false;
            shellRoot.userMenuOpen = false;
            shellRoot.powerMenuOpen = false;
            shellRoot.searchOpen = false;
            shellRoot.rightApp = "";
            shellRoot.splitMode = true;
            shellRoot.viewMode = "desktop";
            if (compositor.hasNiri) compositor.refreshWindows();
        }
    }

    // =========================================================
    // 1. MINIMAL SWISS STATUS / UNIVERSAL SWITCHER BAR
    // =========================================================
    AppMenuDrawer {
        id: appMenuDrawer
        compositor: compositor
        open: shellRoot.appMenuOpen
        onDismissed: {
            shellRoot.appMenuOpen = false;
            compositor.restoreLastFocus();
        }
        onOpenDeck: {
            shellRoot.deckFromSearch = false;
            SoundEngine.play("toggle");
            shellRoot.viewMode = "deck";
        }
        onOpenTasks: shellRoot.openTasks()
        onOpenSearch: { SoundEngine.play("toggle"); shellRoot.searchOpen = true; }
    }
    PanelWindow {
        id: statusBar
        visible: shellRoot.barVisible
        anchors {
            top: true
            left: true
            right: true
        }
        implicitHeight: 36
        color: Theme.glassMode ? (Theme.isDark ? "#cc080e0c" : "#ccf4f4f4") : Theme.barBg
        WlrLayershell.layer: WlrLayer.Overlay
        exclusiveZone: Theme.barMode === "push" ? 36 : 0

        MouseArea {
            anchors.fill: parent
            hoverEnabled: true
            propagateComposedEvents: true
            onEntered: shellRoot.barHover = true
            onExited: shellRoot.barHover = false
        }

        Rectangle {
            anchors.bottom: parent.bottom
            anchors.left: parent.left
            anchors.right: parent.right
            height: 1
            color: Theme.border
        }

        RowLayout {
            anchors.fill: parent
            anchors.leftMargin: 16
            anchors.rightMargin: 16
            spacing: 10

            // TOP-LEFT USER AVATAR + NOTIFICATION BELL CUBE
            Row {
                spacing: 4

                Rectangle {
                    id: avatarBox
                    width: 26; height: 26
                    color: Theme.accent
                    border.width: (shellRoot.userHover || shellRoot.userMenuOpen) ? 1 : 0
                    border.color: "#ffffff"
                    Text {
                        anchors.centerIn: parent
                        text: shellRoot.localUser.charAt(0).toUpperCase()
                        color: "#ffffff"
                        font.family: Theme.fontDisplay
                        font.pixelSize: 13
                        font.weight: Font.Medium
                    }
                    MouseArea {
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onEntered: shellRoot.userHover = true
                        onExited: shellRoot.userHover = false
                        onClicked: { SoundEngine.play("toggle"); shellRoot.userMenuOpen = !shellRoot.userMenuOpen; }
                    }
                }

                // Bell cube slides in beside avatar when notifications exist
                Rectangle {
                    visible: shellRoot.notifications.length > 0
                    width: 26; height: 26
                    color: Theme.cAmber
                    Text { anchors.centerIn: parent; text: "♪"; color: "#ffffff"; font.pixelSize: 12 }
                    MouseArea {
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onEntered: shellRoot.userHover = true
                        onExited: shellRoot.userHover = false
                        onClicked: { SoundEngine.play("toggle"); shellRoot.userMenuOpen = !shellRoot.userMenuOpen; }
                    }
                }

                // Hover tooltip: shows notification count/preview OR local account name
                Text {
                    visible: shellRoot.userHover && !shellRoot.userMenuOpen
                    anchors.verticalCenter: parent.verticalCenter
                    leftPadding: 4
                    text: shellRoot.notifications.length > 0
                          ? (shellRoot.notifications.length + " notif: " + shellRoot.notifications[0].title)
                          : shellRoot.localUser
                    color: shellRoot.notifications.length > 0 ? Theme.cAmber : Theme.fg
                    font.family: Theme.fontMono
                    font.pixelSize: 10
                }
            }

            Rectangle { width: 1; height: 14; color: Theme.border }

            // Deck button (original geometric mark — no Windows flag)
            Rectangle {
                implicitWidth: deckRow.implicitWidth + 16
                implicitHeight: 26
                color: deckMouse.containsMouse ? Theme.bgHover : "transparent"

                Row {
                    id: deckRow
                    anchors.centerIn: parent
                    spacing: 8

                    Row {
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 2
                        Rectangle { width: 3; height: 12; color: Theme.accent }
                        Rectangle { width: 6; height: 12; color: shellRoot.deckOpen ? Theme.accent : Theme.fgMuted }
                    }

                    Text {
                        text: "concourse"
                        color: shellRoot.deckOpen ? Theme.accent : Theme.fgMuted
                        font.family: Theme.fontUi
                        font.pixelSize: 12
                        font.letterSpacing: 0.4
                    }
                }

                MouseArea {
                    id: deckMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: shellRoot.showDeck()
                }
            }

            Rectangle { width: 1; height: 14; color: Theme.border }

            // Planes (01 / 02 / 03 spatial workspaces)
            Row {
                spacing: 4
                Repeater {
                    model: compositor.workspaces
                    delegate: Rectangle {
                        width: 28
                        height: 22
                        color: compositor.activeWorkspace === modelData ? Theme.accent : (wsMa.containsMouse ? Theme.bgHover : "transparent")
                        border.width: compositor.activeWorkspace === modelData ? 0 : 1
                        border.color: wsMa.containsMouse ? Theme.borderStrong : "transparent"
                        Text {
                            anchors.centerIn: parent
                            text: "0" + modelData
                            color: compositor.activeWorkspace === modelData ? "#ffffff" : Theme.fgDim
                            font.family: Theme.fontMono
                            font.pixelSize: 10
                            font.weight: compositor.activeWorkspace === modelData ? Font.DemiBold : Font.Normal
                        }
                        MouseArea {
                            id: wsMa
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: compositor.switchWorkspace(modelData)
                        }
                    }
                }
            }

            Rectangle { width: 1; height: 14; color: Theme.border }

            // Active app breadcrumb — FIXED: never leaks background window titles over Deck/Desktop!
            // Click the app name to snap it 1/2 screen + compact Deck picker on the other half.
            Rectangle {
                Layout.fillWidth: true
                implicitHeight: 26
                color: (crumbMa.containsMouse && !shellRoot.deckOpen && !shellRoot.desktopOpen && (shellRoot.activeApp.length > 0 || compositor.activeTitle.length > 0))
                       ? Theme.bgHover : "transparent"

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    width: parent.width
                    text: {
                        if (shellRoot.deckOpen) return "plane 0" + compositor.activeWorkspace + " · deck";
                        if (shellRoot.desktopOpen) return "plane 0" + compositor.activeWorkspace + " · desktop";
                        if (shellRoot.appsOpen) return "all apps";
                        if (shellRoot.tasksOpen) return "tasks";
                        if (shellRoot.splitMode) return (shellRoot.activeApp || compositor.activeTitle || "app") + "  ·  1/2 split  (click to exit)";
                        if (shellRoot.activeApp.length > 0) return shellRoot.activeApp + "  ·  click to split 1/2";
                        if (compositor.activeTitle.length > 0) return compositor.activeTitle.toLowerCase() + "  ·  click to split 1/2";
                        return "plane 0" + compositor.activeWorkspace + " · ready";
                    }
                    color: shellRoot.splitMode ? Theme.accent : Theme.fgDim
                    font.family: Theme.fontMono
                    font.pixelSize: 11
                    elide: Text.ElideRight
                }

                MouseArea {
                    id: crumbMa
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: (!shellRoot.deckOpen && !shellRoot.desktopOpen) ? Qt.PointingHandCursor : Qt.ArrowCursor
                    onClicked: {
                        if (!shellRoot.deckOpen && !shellRoot.desktopOpen && !shellRoot.appsOpen && !shellRoot.tasksOpen) {
                            shellRoot.enterHalfSplit();
                        }
                    }
                }
            }

            // Right-side triggers
            Row {
                spacing: 4

                Repeater {
                    model: [
                        { id: "desktop", label: "desktop" },
                        { id: "tasks", label: "tasks (" + (compositor.openWindows.length + shellRoot.runningApps.length) + ")" },
                        { id: "apps", label: "apps" },
                        { id: "rail", label: "rail" },
                        { id: "control", label: "control" }
                    ]
                    delegate: Rectangle {
                        implicitWidth: lbl.implicitWidth + 14
                        implicitHeight: 26
                        color: btnMa.containsMouse ? Theme.bgHover : "transparent"
                        Text {
                            id: lbl
                            anchors.centerIn: parent
                            text: modelData.label
                            color: (modelData.id === "desktop" && shellRoot.desktopOpen) ||
                                   (modelData.id === "apps" && shellRoot.appsOpen) ||
                                   (modelData.id === "tasks" && shellRoot.tasksOpen) ||
                                   (modelData.id === "rail" && shellRoot.railOpen) ||
                                   (modelData.id === "control" && shellRoot.activeApp === "control")
                                   ? Theme.accent : Theme.fgMuted
                            font.family: Theme.fontUi
                            font.pixelSize: 12
                        }
                        MouseArea {
                            id: btnMa
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                SoundEngine.play("toggle");
                                if (modelData.id === "desktop") {
                                    shellRoot.showDesktop();
                                } else if (modelData.id === "tasks") {
                                    compositor.refreshWindows();
                                    shellRoot.splitMode = false;
                                    shellRoot.viewMode = shellRoot.tasksOpen ? (shellRoot.activeApp.length > 0 ? "app" : "desktop") : "tasks";
                                } else if (modelData.id === "apps") {
                                    shellRoot.splitMode = false;
                                    shellRoot.viewMode = shellRoot.appsOpen ? (shellRoot.activeApp.length > 0 ? "app" : "deck") : "apps";
                                } else if (modelData.id === "rail") {
                                    shellRoot.railOpen = !shellRoot.railOpen;
                                } else if (modelData.id === "control") {
                                    if (shellRoot.viewMode === "app" && shellRoot.activeApp === "control") shellRoot.viewMode = "deck";
                                    else shellRoot.openBuiltinApp("control");
                                }
                            }
                        }
                    }
                }

                Rectangle { width: 1; height: 14; color: Theme.border; anchors.verticalCenter: parent.verticalCenter }

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: shellRoot.timeStr
                    color: Theme.fg
                    font.family: Theme.fontMono
                    font.pixelSize: 12
                    font.weight: Font.Medium
                }
            }
        }
    }

    // =========================================================
    // 2. DECK PANORAMA (Custom Metro Open AND Close Animations!)
    // =========================================================
    PanelWindow {
        id: deckOverlay
        WlrLayershell.exclusionMode: ExclusionMode.Ignore
        property bool _deckAnimatingOut: false
        visible: shellRoot.deckOpen || _deckAnimatingOut || deckAnimWrap.opacity > 0.01
        property int revealStep: 0
        property string _prevViewBeforeDeck: "desktop"

        function _startEnter() {
            deckExitAnim.stop();
            _deckAnimatingOut = false;
            deckFlick._overscrollRight = 0;
            deckFlick._overscrollLeft = 0;
            revealStep = 0;
            // Snap EXACT start offset BEFORE starting animation (eliminates stale axis jumps!)
            if (shellRoot.deckFromSearch) {
                deckAnimTx.x = 0;
                deckAnimTx.y = Math.round(deckOverlay.height * 0.28) || 240;
            } else if (_prevViewBeforeDeck === "apps") {
                deckAnimTx.x = -140;
                deckAnimTx.y = 0;
            } else {
                deckAnimTx.x = 140;
                deckAnimTx.y = 0;
            }
            deckAnimWrap.opacity = 0.0;
            deckEnterAnim.restart();
            staggerDelayTimer.restart();
        }

        function _startExit() {
            deckEnterAnim.stop();
            staggerDelayTimer.stop();
            staggerTimer.stop();
            revealStep = 0;
            if (shellRoot.splashExpanded) {
                deckAnimWrap.opacity = 0.0;
                _deckAnimatingOut = false;
                return;
            }
            _deckAnimatingOut = true;
            if (shellRoot.searchOpen) {
                deckExitXAnim.to = 0;
                deckExitYAnim.to = Math.round(deckOverlay.height * 0.28) || 240;
            } else if (shellRoot.viewMode === "apps") {
                deckExitXAnim.to = -140;
                deckExitYAnim.to = 0;
            } else {
                deckExitXAnim.to = 140;
                deckExitYAnim.to = 0;
            }
            deckExitAnim.restart();
        }

        Connections {
            target: shellRoot
            function onViewModeChanged() {
                if (shellRoot.viewMode === "deck") {
                    deckOverlay._startEnter();
                } else if (deckOverlay._deckAnimatingOut === false && deckAnimWrap.opacity > 0.01) {
                    deckOverlay._startExit();
                }
                if (shellRoot.viewMode !== "deck") {
                    deckOverlay._prevViewBeforeDeck = shellRoot.viewMode;
                }
            }
            function onSplashExpandedChanged() {
                if (shellRoot.splashExpanded && deckAnimWrap.opacity > 0.01) {
                    deckExitXAnim.to = 0;
                    deckExitYAnim.to = 0;
                    deckExitAnim.restart();
                }
            }
        }

        ParallelAnimation {
            id: deckEnterAnim
            NumberAnimation { target: deckAnimTx; property: "x"; to: 0; duration: Theme.reduceMotion ? 0 : 280; easing.type: Easing.OutExpo }
            NumberAnimation { target: deckAnimTx; property: "y"; to: 0; duration: Theme.reduceMotion ? 0 : 320; easing.type: Easing.OutExpo }
            NumberAnimation { target: deckAnimWrap; property: "opacity"; to: 1.0; duration: Theme.reduceMotion ? 0 : 220; easing.type: Easing.OutCubic }
        }

        ParallelAnimation {
            id: deckExitAnim
            NumberAnimation { id: deckExitXAnim; target: deckAnimTx; property: "x"; to: 140; duration: Theme.reduceMotion ? 0 : 220; easing.type: Easing.OutCubic }
            NumberAnimation { id: deckExitYAnim; target: deckAnimTx; property: "y"; to: 0; duration: Theme.reduceMotion ? 0 : 220; easing.type: Easing.OutCubic }
            NumberAnimation { target: deckAnimWrap; property: "opacity"; to: 0.0; duration: Theme.reduceMotion ? 0 : 200; easing.type: Easing.OutCubic }
            onFinished: deckOverlay._deckAnimatingOut = false
        }

        Timer {
            id: staggerDelayTimer
            interval: 75
            repeat: false
            onTriggered: staggerTimer.restart()
        }
        Timer {
            id: staggerTimer
            interval: 38
            repeat: true
            onTriggered: {
                deckOverlay.revealStep += 1;
                if (deckOverlay.revealStep >= 7) staggerTimer.stop();
            }
        }
        anchors {
            top: true
            bottom: true
            left: true
            right: true
        }
        margins.top: shellRoot.contentTopMargin
        color: "transparent"
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.keyboardFocus: shellRoot.deckOpen ? WlrKeyboardFocus.OnDemand : WlrKeyboardFocus.None

        Rectangle {
            id: deckAnimWrap
            anchors.fill: parent
            color: Theme.bg
            opacity: 1.0
            transform: Translate {
                id: deckAnimTx
                x: 0
                y: 0
            }

        // Atmospheric glass backdrop (accent-tinted vertical light ribbons, fast even on pixman)
        Rectangle {
            visible: Theme.glassMode
            anchors.fill: parent
            color: Theme.isDark ? "#050b09" : "#eaf1ef"

            Rectangle {
                anchors.fill: parent
                color: Theme.accent
                opacity: Theme.isDark ? 0.24 : 0.14
            }

            Rectangle {
                anchors.fill: parent
                gradient: Gradient {
                    GradientStop { position: 0.0; color: Theme.isDark ? "#55000000" : "#22ffffff" }
                    GradientStop { position: 0.48; color: Theme.isDark ? "#1a000000" : "#00ffffff" }
                    GradientStop { position: 1.0; color: Theme.isDark ? "#99000000" : "#28000000" }
                }
            }

            // Soft diagonal/vertical glass light bands inspired by translucent Zune/Aero depth
            Rectangle {
                x: parent.width * 0.12 - (deckFlick.contentX * 0.10)
                y: 0
                width: 140
                height: parent.height
                gradient: Gradient {
                    GradientStop { position: 0.0; color: "#1cffffff" }
                    GradientStop { position: 0.55; color: "#06ffffff" }
                    GradientStop { position: 1.0; color: "#00000000" }
                }
            }
            Rectangle {
                x: parent.width * 0.46 - (deckFlick.contentX * 0.15)
                y: 0
                width: 240
                height: parent.height
                gradient: Gradient {
                    GradientStop { position: 0.0; color: "#14ffffff" }
                    GradientStop { position: 0.65; color: "#05ffffff" }
                    GradientStop { position: 1.0; color: "#00000000" }
                }
            }
            Rectangle {
                x: parent.width * 0.78 - (deckFlick.contentX * 0.08)
                y: 0
                width: 180
                height: parent.height
                gradient: Gradient {
                    GradientStop { position: 0.0; color: "#18ffffff" }
                    GradientStop { position: 0.5; color: "#05ffffff" }
                    GradientStop { position: 1.0; color: "#00000000" }
                }
            }
        }

        // Subtle typographic index watermark
        Text {
            id: watermark
            text: "0" + compositor.activeWorkspace
            color: Theme.watermark
            font.family: Theme.fontDisplay
            font.pixelSize: 360
            font.weight: Font.ExtraLight
            font.letterSpacing: -18
            y: -10
            x: 16 - (deckFlick.contentX * 0.2)
        }

        // Scrollable horizontal Deck
        Flickable {
            id: deckFlick
            anchors.fill: parent
            contentWidth: panoramaCol.implicitWidth + 140
            contentHeight: height
            flickableDirection: Flickable.HorizontalFlick
            clip: true

            // Smooth entrance fade + drift for Deck tiles when Deck opens!
            opacity: deckOverlay.visible ? 1.0 : 0.0
            y: deckOverlay.visible ? 0 : 22
            Behavior on opacity { NumberAnimation { duration: Theme.reduceMotion ? 0 : 220; easing.type: Easing.OutCubic } }
            Behavior on y { NumberAnimation { duration: Theme.reduceMotion ? 0 : 240; easing.type: Easing.OutCubic } }

            // Subtle decay timer so accidental wheel nudges don't flip views
            Timer {
                id: overscrollDecay
                interval: 550
                repeat: false
                onTriggered: {
                    deckFlick._overscrollRight = 0;
                    deckFlick._overscrollLeft = 0;
                }
            }

            // Natural scroll overlay (handles wheel anywhere on Deck, even over tiles!)
            property int _overscrollRight: 0
            property int _overscrollLeft: 0

            MouseArea {
                anchors.fill: parent
                acceptedButtons: Qt.NoButton
                z: 50
                onWheel: (wheel) => {
                    const dy = wheel.angleDelta.y;
                    const dx = wheel.angleDelta.x;
                    const delta = Math.abs(dy) >= Math.abs(dx) ? dy : dx;
                    if (shellRoot.searchOpen) {
                        if (dy > 0) {
                            SoundEngine.play("toggle");
                            shellRoot.searchOpen = false;
                            inlineSearchInp.text = "";
                        }
                        wheel.accepted = true;
                        return;
                    }
                    const maxScroll = Math.max(0, deckFlick.contentWidth - deckFlick.width);
                    const nextX = deckFlick.contentX - delta;
                    if (delta < 0 && deckFlick.contentX >= maxScroll - 4) {
                        deckFlick._overscrollRight += 1;
                        deckFlick._overscrollLeft = 0;
                        overscrollDecay.restart();
                        if (deckFlick._overscrollRight >= 3) {
                            deckFlick._overscrollRight = 0;
                            SoundEngine.play("plane");
                            shellRoot.viewMode = "apps";
                        }
                    } else if (delta > 0 && deckFlick.contentX <= 4) {
                        deckFlick._overscrollLeft += 1;
                        deckFlick._overscrollRight = 0;
                        overscrollDecay.restart();
                        if (deckFlick._overscrollLeft >= 3) {
                            deckFlick._overscrollLeft = 0;
                            shellRoot.showDesktop();
                        }
                    } else {
                        deckFlick._overscrollRight = 0;
                        deckFlick._overscrollLeft = 0;
                    }
                    deckFlick.contentX = Math.max(0, Math.min(maxScroll, nextX));
                    wheel.accepted = true;
                }
            }

            // Single uniform dimming wash over the ENTIRE Deck when search is open (no horizontal seam!)
            Rectangle {
                anchors.fill: parent
                color: Theme.isDark ? "#000000" : "#ffffff"
                opacity: shellRoot.searchOpen ? 0.42 : 0.0
                z: 5
                Behavior on opacity { NumberAnimation { duration: Theme.speedMed; easing.type: Easing.OutExpo } }
            }

            Column {
                id: panoramaCol
                x: 64
                y: 38
                spacing: 30
                z: 10

                // Deck header: rock-solid greeting fades cleanly in place (zero vertical jitter!)
                Row {
                    spacing: 28
                    opacity: shellRoot.searchOpen ? 0.0 : 1.0
                    Behavior on opacity { NumberAnimation { duration: 150; easing.type: Easing.OutCubic } }
                    Text {
                        text: shellRoot.greetingText
                        color: greetMa.containsMouse ? Theme.accent : Theme.fg
                        font.family: Theme.fontDisplay
                        font.pixelSize: 64
                        font.weight: Font.ExtraLight
                        font.letterSpacing: -2.4
                        Behavior on color { ColorAnimation { duration: 180 } }

                        MouseArea {
                            id: greetMa
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                SoundEngine.play("toggle");
                                shellRoot.searchOpen = true;
                                inlineSearchInp.forceActiveFocus();
                            }
                        }
                    }
                    Text {
                        anchors.bottom: parent.bottom
                        anchors.bottomMargin: 12
                        text: "search ↗"
                        color: greetMa.containsMouse ? Theme.accent : Theme.fgDim
                        font.family: Theme.fontMono
                        font.pixelSize: 11
                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                SoundEngine.play("toggle");
                                shellRoot.searchOpen = true;
                                inlineSearchInp.forceActiveFocus();
                            }
                        }
                    }
                }

                // Hairline editorial rule
                Rectangle {
                    width: 820
                    height: 1
                    color: Theme.border
                }

                // Tile groups row (disciplined monochrome + targeted accent)
                Row {
                    spacing: 56

                    // 01 · WORKSPACE
                    Column {
                        spacing: 12
                        opacity: deckOverlay.revealStep >= 1 ? 1.0 : 0.0
                        transform: [
                            Rotation {
                                origin.x: 80; origin.y: 120
                                axis { x: shellRoot.deckFromSearch ? 1 : 0; y: shellRoot.deckFromSearch ? 0 : 1; z: 0 }
                                angle: deckOverlay.revealStep >= 1 ? 0 : (shellRoot.deckFromSearch ? 28 : 48)
                                Behavior on angle { NumberAnimation { duration: Theme.reduceMotion ? 0 : 320; easing.type: Easing.OutExpo } }
                            },
                            Translate {
                                x: (deckOverlay.revealStep >= 1 || shellRoot.deckFromSearch) ? 0 : -32
                                y: (deckOverlay.revealStep >= 1 || !shellRoot.deckFromSearch) ? 0 : 56
                                Behavior on x { NumberAnimation { duration: Theme.reduceMotion ? 0 : 260; easing.type: Easing.OutCubic } }
                                Behavior on y { NumberAnimation { duration: Theme.reduceMotion ? 0 : 300; easing.type: Easing.OutExpo } }
                            }
                        ]
                        Behavior on opacity { NumberAnimation { duration: Theme.reduceMotion ? 0 : 210; easing.type: Easing.OutCubic } }
                        Text { text: "01 · workspace"; color: Theme.fgMuted; font.family: Theme.fontMono; font.pixelSize: 12 }

                        Column {
                            spacing: Theme.tileGap
                            LiveTile {
                                id: tileTunnel
                                size: "wide"
                                label: "tunnel"
                                tileColor: Theme.tileNeutral
                                textColor: Theme.fg
                                useBorder: true
                                onClicked: shellRoot.launchFromTile("tunnel", tileTunnel)

                                Column {
                                    anchors.top: parent.top
                                    spacing: 4
                                    Text {
                                        text: "void@concourse:~$"
                                        color: Theme.accent
                                        font.family: Theme.fontMono
                                        font.pixelSize: 12
                                    }
                                    Text {
                                        text: "built-in terminal · zero flicker"
                                        color: Theme.fgMuted
                                        font.family: Theme.fontMono
                                        font.pixelSize: 11
                                    }
                                }
                            }
                            Row {
                                spacing: Theme.tileGap
                                LiveTile {
                                    size: "medium"
                                    tileColor: Theme.tileNeutral
                                    textColor: Theme.fg
                                    useBorder: true
                                    onClicked: {
                                        shellRoot.openTasks();
                                    }
                                    Column {
                                        spacing: 2
                                        Text { text: "open tasks"; color: Theme.fgMuted; font.family: Theme.fontMono; font.pixelSize: 10 }
                                        Text { text: String(compositor.openWindows.length + shellRoot.runningApps.length); color: Theme.accent; font.family: Theme.fontDisplay; font.pixelSize: 48; font.weight: Font.ExtraLight }
                                    }
                                }
                                LiveTile {
                                    id: tileIndex
                                    size: "medium"
                                    label: "index"
                                    glyph: "▤"
                                    tileColor: Theme.glassMode ? Theme.cAmber : Theme.tileNeutral
                                    textColor: Theme.glassMode ? "#ffffff" : Theme.fg
                                    useBorder: !Theme.glassMode
                                    onClicked: shellRoot.launchFromTile("index", tileIndex)
                                }
                            }
                        }
                    }

                    // 02 · TELEMETRY
                    Column {
                        spacing: 12
                        opacity: deckOverlay.revealStep >= 2 ? 1.0 : 0.0
                        transform: [
                            Rotation {
                                origin.x: 80; origin.y: 120
                                axis { x: shellRoot.deckFromSearch ? 1 : 0; y: shellRoot.deckFromSearch ? 0 : 1; z: 0 }
                                angle: deckOverlay.revealStep >= 2 ? 0 : (shellRoot.deckFromSearch ? 28 : 48)
                                Behavior on angle { NumberAnimation { duration: Theme.reduceMotion ? 0 : 320; easing.type: Easing.OutExpo } }
                            },
                            Translate {
                                x: (deckOverlay.revealStep >= 2 || shellRoot.deckFromSearch) ? 0 : -32
                                y: (deckOverlay.revealStep >= 2 || !shellRoot.deckFromSearch) ? 0 : 56
                                Behavior on x { NumberAnimation { duration: Theme.reduceMotion ? 0 : 260; easing.type: Easing.OutCubic } }
                                Behavior on y { NumberAnimation { duration: Theme.reduceMotion ? 0 : 300; easing.type: Easing.OutExpo } }
                            }
                        ]
                        Behavior on opacity { NumberAnimation { duration: Theme.reduceMotion ? 0 : 210; easing.type: Easing.OutCubic } }
                        Text { text: "02 · telemetry"; color: Theme.fgMuted; font.family: Theme.fontMono; font.pixelSize: 12 }

                        Column {
                            spacing: Theme.tileGap
                            LiveTile {
                                size: "wide"
                                label: "monitor"
                                tileColor: Theme.accent
                                onClicked: compositor.launchCommand("plasma-systemmonitor || foot -e top || htop")

                                Column {
                                    anchors.fill: parent
                                    spacing: 6
                                    RowLayout {
                                        width: parent.width
                                        Text {
                                            text: "cpu · ram " + sysMon.ramPercent + "%"
                                            color: "#ddffffff"
                                            font.family: Theme.fontMono
                                            font.pixelSize: 11
                                        }
                                        Item { Layout.fillWidth: true }
                                        Text {
                                            text: sysMon.cpuPercent + "%"
                                            color: "#ffffff"
                                            font.family: Theme.fontDisplay
                                            font.pixelSize: 32
                                            font.weight: Font.ExtraLight
                                        }
                                    }
                                    Row {
                                        spacing: 4
                                        height: 44
                                        Repeater {
                                            model: sysMon.cpuHistory
                                            Rectangle {
                                                width: 18
                                                height: Math.max(4, (modelData / 100) * 44)
                                                anchors.bottom: parent.bottom
                                                color: "#ccffffff"
                                            }
                                        }
                                    }
                                }
                            }

                            Row {
                                spacing: Theme.tileGap
                                LiveTile {
                                    id: tileManifest
                                    size: "medium"
                                    label: "manifest"
                                    glyph: "✎"
                                    tileColor: Theme.glassMode ? Theme.cViolet : Theme.tileNeutral
                                    textColor: Theme.glassMode ? "#ffffff" : Theme.fg
                                    useBorder: !Theme.glassMode
                                    onClicked: shellRoot.launchFromTile("manifest", tileManifest)
                                }
                                LiveTile {
                                    size: "medium"
                                    label: "browser"
                                    glyph: "◎"
                                    tileColor: Theme.glassMode ? Theme.cCobalt : Theme.tileNeutral
                                    textColor: Theme.glassMode ? "#ffffff" : Theme.fg
                                    useBorder: !Theme.glassMode
                                    onClicked: compositor.launchCommand("PROF=\"$HOME/.config/concourse/firefox-profile\"; mkdir -p \"$PROF\"; exec firefox --new-instance --no-remote -profile \"$PROF\"")
                                }
                            }
                        }
                    }

                    // 03 · INDEX & TIME
                    Column {
                        spacing: 12
                        opacity: deckOverlay.revealStep >= 3 ? 1.0 : 0.0
                        transform: [
                            Rotation {
                                origin.x: 80; origin.y: 120
                                axis { x: shellRoot.deckFromSearch ? 1 : 0; y: shellRoot.deckFromSearch ? 0 : 1; z: 0 }
                                angle: deckOverlay.revealStep >= 3 ? 0 : (shellRoot.deckFromSearch ? 28 : 48)
                                Behavior on angle { NumberAnimation { duration: Theme.reduceMotion ? 0 : 320; easing.type: Easing.OutExpo } }
                            },
                            Translate {
                                x: (deckOverlay.revealStep >= 3 || shellRoot.deckFromSearch) ? 0 : -32
                                y: (deckOverlay.revealStep >= 3 || !shellRoot.deckFromSearch) ? 0 : 56
                                Behavior on x { NumberAnimation { duration: Theme.reduceMotion ? 0 : 260; easing.type: Easing.OutCubic } }
                                Behavior on y { NumberAnimation { duration: Theme.reduceMotion ? 0 : 300; easing.type: Easing.OutExpo } }
                            }
                        ]
                        Behavior on opacity { NumberAnimation { duration: Theme.reduceMotion ? 0 : 210; easing.type: Easing.OutCubic } }
                        Text { text: "03 · time & apps"; color: Theme.fgMuted; font.family: Theme.fontMono; font.pixelSize: 12 }

                        Column {
                            spacing: Theme.tileGap
                            LiveTile {
                                size: "wide"
                                tileColor: Theme.tileNeutral
                                textColor: Theme.fg
                                useBorder: true
                                Column {
                                    spacing: 2
                                    Text { text: shellRoot.dateStr; color: Theme.accent; font.family: Theme.fontMono; font.pixelSize: 11 }
                                    Text { text: shellRoot.timeStr; color: Theme.fg; font.family: Theme.fontDisplay; font.pixelSize: 56; font.weight: Font.ExtraLight }
                                }
                            }
                            Row {
                                spacing: Theme.tileGap
                                LiveTile {
                                    id: tilePulse
                                    size: "medium"
                                    label: "pulse"
                                    glyph: "♪"
                                    enableFlip: true
                                    flipText: "audio"
                                    flipSub: "pipewire ready"
                                    tileColor: Theme.glassMode ? Theme.cMagenta : Theme.tileNeutral
                                    textColor: Theme.glassMode ? "#ffffff" : Theme.fg
                                    useBorder: !Theme.glassMode
                                    onClicked: shellRoot.launchFromTile("pulse", tilePulse)
                                }
                                LiveTile {
                                    id: tileLens
                                    size: "medium"
                                    label: "lens"
                                    glyph: "◫"
                                    enableFlip: true
                                    flipText: "photos"
                                    flipSub: "crop · rotate"
                                    tileColor: Theme.glassMode ? Theme.cEmerald : Theme.tileNeutral
                                    textColor: Theme.glassMode ? "#ffffff" : Theme.fg
                                    useBorder: !Theme.glassMode
                                    onClicked: shellRoot.launchFromTile("lens", tileLens)
                                }
                            }
                        }
                    }

                    // 04 · UTILITIES (extra scrollable live tiles!)
                    Column {
                        spacing: 12
                        opacity: deckOverlay.revealStep >= 4 ? 1.0 : 0.0
                        transform: [
                            Rotation {
                                origin.x: 80; origin.y: 120
                                axis { x: shellRoot.deckFromSearch ? 1 : 0; y: shellRoot.deckFromSearch ? 0 : 1; z: 0 }
                                angle: deckOverlay.revealStep >= 4 ? 0 : (shellRoot.deckFromSearch ? 28 : 48)
                                Behavior on angle { NumberAnimation { duration: Theme.reduceMotion ? 0 : 320; easing.type: Easing.OutExpo } }
                            },
                            Translate {
                                x: (deckOverlay.revealStep >= 4 || shellRoot.deckFromSearch) ? 0 : -32
                                y: (deckOverlay.revealStep >= 4 || !shellRoot.deckFromSearch) ? 0 : 56
                                Behavior on x { NumberAnimation { duration: Theme.reduceMotion ? 0 : 260; easing.type: Easing.OutCubic } }
                                Behavior on y { NumberAnimation { duration: Theme.reduceMotion ? 0 : 300; easing.type: Easing.OutExpo } }
                            }
                        ]
                        Behavior on opacity { NumberAnimation { duration: Theme.reduceMotion ? 0 : 210; easing.type: Easing.OutCubic } }
                        Text { text: "04 · utilities"; color: Theme.fgMuted; font.family: Theme.fontMono; font.pixelSize: 12 }

                        Column {
                            spacing: Theme.tileGap
                            Row {
                                spacing: Theme.tileGap
                                LiveTile {
                                    id: tileChronos
                                    size: "medium"
                                    label: "chronos"
                                    glyph: "◷"
                                    enableFlip: true
                                    flipText: shellRoot.timeStr
                                    flipSub: "alarms · timer"
                                    tileColor: Theme.glassMode ? Theme.cTeal : Theme.tileNeutral
                                    textColor: Theme.glassMode ? "#ffffff" : Theme.fg
                                    useBorder: !Theme.glassMode
                                    onClicked: shellRoot.launchFromTile("chronos", tileChronos)
                                }
                                LiveTile {
                                    size: "medium"
                                    label: "calculator"
                                    glyph: "∑"
                                    tileColor: Theme.glassMode ? Theme.cSteel : Theme.tileNeutral
                                    textColor: "#ffffff"
                                    onClicked: { shellRoot.searchOpen = true; }
                                }
                            }
                            Row {
                                spacing: Theme.tileGap
                                LiveTile {
                                    id: tileControl
                                    size: "medium"
                                    label: "control"
                                    glyph: "⚙"
                                    enableFlip: true
                                    flipText: "settings"
                                    flipSub: "developer tab"
                                    tileColor: Theme.glassMode ? Theme.cCyan : Theme.tileNeutral
                                    textColor: "#ffffff"
                                    onClicked: shellRoot.launchFromTile("control", tileControl)
                                }
                                LiveTile {
                                    size: "medium"
                                    label: "network"
                                    glyph: "◈"
                                    enableFlip: true
                                    flipText: "online"
                                    flipSub: "wifi · eth"
                                    tileColor: Theme.tileNeutral
                                    textColor: Theme.fg
                                    useBorder: true
                                    onClicked: shellRoot.openBuiltinApp("control")
                                }
                            }
                        }
                    }

                    // 05 · QUICK ACTIONS (extra scroll canvas)
                    Column {
                        spacing: 12
                        opacity: deckOverlay.revealStep >= 5 ? 1.0 : 0.0
                        transform: [
                            Rotation {
                                origin.x: 80; origin.y: 120
                                axis { x: shellRoot.deckFromSearch ? 1 : 0; y: shellRoot.deckFromSearch ? 0 : 1; z: 0 }
                                angle: deckOverlay.revealStep >= 5 ? 0 : (shellRoot.deckFromSearch ? 28 : 48)
                                Behavior on angle { NumberAnimation { duration: Theme.reduceMotion ? 0 : 320; easing.type: Easing.OutExpo } }
                            },
                            Translate {
                                x: (deckOverlay.revealStep >= 5 || shellRoot.deckFromSearch) ? 0 : -32
                                y: (deckOverlay.revealStep >= 5 || !shellRoot.deckFromSearch) ? 0 : 56
                                Behavior on x { NumberAnimation { duration: Theme.reduceMotion ? 0 : 260; easing.type: Easing.OutCubic } }
                                Behavior on y { NumberAnimation { duration: Theme.reduceMotion ? 0 : 300; easing.type: Easing.OutExpo } }
                            }
                        ]
                        Behavior on opacity { NumberAnimation { duration: Theme.reduceMotion ? 0 : 210; easing.type: Easing.OutCubic } }
                        Text { text: "05 · quick"; color: Theme.fgMuted; font.family: Theme.fontMono; font.pixelSize: 12 }

                        Column {
                            spacing: Theme.tileGap
                            LiveTile {
                                size: "wide"
                                tileColor: Theme.tileNeutral
                                textColor: Theme.fg
                                useBorder: true
                                enableFlip: true
                                flipText: "search anything"
                                flipSub: "ctrl+alt+space"
                                onClicked: shellRoot.searchOpen = true
                                Column {
                                    spacing: 4
                                    Text { text: "universal search"; color: Theme.accent; font.family: Theme.fontMono; font.pixelSize: 11 }
                                    Text { text: "apps · files · math"; color: Theme.fg; font.family: Theme.fontDisplay; font.pixelSize: 28; font.weight: Font.ExtraLight }
                                }
                            }
                            Row {
                                spacing: Theme.tileGap
                                LiveTile {
                                    size: "medium"
                                    label: "weather"
                                    glyph: "☀"
                                    enableFlip: true
                                    flipText: "clear"
                                    flipSub: "concourse live"
                                    tileColor: Theme.glassMode ? "#1f3a5f" : Theme.tileNeutral
                                    textColor: "#ffffff"
                                    onClicked: shellRoot.pushNotif("weather", "clear skies · add location in control")
                                }
                                LiveTile {
                                    size: "medium"
                                    label: "storage"
                                    glyph: "◪"
                                    enableFlip: true
                                    flipText: "ram " + sysMon.ramPercent + "%"
                                    flipSub: "cpu " + sysMon.cpuPercent + "%"
                                    tileColor: Theme.tileNeutral
                                    textColor: Theme.fg
                                    useBorder: true
                                    onClicked: shellRoot.openBuiltinApp("control")
                                }
                            }
                        }
                    }

                    // 06 · PINNED (real persistent pins with 3rd-party app icons!)
                    Column {
                        visible: shellRoot.pinnedTiles.length > 0
                        spacing: 12
                        opacity: deckOverlay.revealStep >= 6 ? 1.0 : 0.0
                        transform: [
                            Rotation {
                                origin.x: 80; origin.y: 120
                                axis { x: shellRoot.deckFromSearch ? 1 : 0; y: shellRoot.deckFromSearch ? 0 : 1; z: 0 }
                                angle: deckOverlay.revealStep >= 6 ? 0 : (shellRoot.deckFromSearch ? 28 : 48)
                                Behavior on angle { NumberAnimation { duration: Theme.reduceMotion ? 0 : 320; easing.type: Easing.OutExpo } }
                            },
                            Translate {
                                x: (deckOverlay.revealStep >= 6 || shellRoot.deckFromSearch) ? 0 : -32
                                y: (deckOverlay.revealStep >= 6 || !shellRoot.deckFromSearch) ? 0 : 56
                                Behavior on x { NumberAnimation { duration: Theme.reduceMotion ? 0 : 260; easing.type: Easing.OutCubic } }
                                Behavior on y { NumberAnimation { duration: Theme.reduceMotion ? 0 : 300; easing.type: Easing.OutExpo } }
                            }
                        ]
                        Behavior on opacity { NumberAnimation { duration: Theme.reduceMotion ? 0 : 210; easing.type: Easing.OutCubic } }
                        Text { text: "06 · pinned"; color: Theme.fgMuted; font.family: Theme.fontMono; font.pixelSize: 12 }

                        Grid {
                            columns: 2
                            spacing: Theme.tileGap
                            Repeater {
                                model: shellRoot.pinnedTiles
                                delegate: LiveTile {
                                    id: pinTile
                                    size: modelData.size || "medium"
                                    label: modelData.name
                                    readonly property string iconSource: {
                                        const apps = (typeof DesktopEntries !== "undefined" && DesktopEntries.applications) ? DesktopEntries.applications.values : [];
                                        const aid = String(modelData.appId || "").toLowerCase().replace(/\.desktop$/i, "");
                                        const nm = String(modelData.name || "").toLowerCase();
                                        const hit = apps.find(d => {
                                            const did = String(d.id || "").toLowerCase().replace(/\.desktop$/i, "");
                                            const dname = String(d.name || "").toLowerCase();
                                            return did === aid || did.split(".").pop() === aid || dname === nm;
                                        });
                                        if (hit && hit.icon) {
                                            const resolved = Quickshell.iconPath(hit.icon, true);
                                            return resolved ? resolved : "";
                                        }
                                        return "";
                                    }
                                    glyph: iconSource.length > 0 ? "" : (modelData.name || "A").charAt(0).toUpperCase()
                                    tileColor: modelData.color || Theme.accent
                                    textColor: "#ffffff"
                                    onClicked: shellRoot.launchPinnedTile(modelData)
                                    onResizeRequested: shellRoot.cyclePinnedSize(index, size)

                                    Image {
                                        visible: pinTile.iconSource.length > 0
                                        anchors.centerIn: parent
                                        anchors.verticalCenterOffset: -6
                                        width: 44; height: 44
                                        source: pinTile.iconSource
                                        fillMode: Image.PreserveAspectFit
                                        smooth: true
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }

        // Single Seamless Search Layer (NO dark seam band, explicit id: searchLayer!)
        Item {
            id: searchLayer
            anchors.top: parent.top
            anchors.left: parent.left
            anchors.right: parent.right
            height: 330
            z: 30
            visible: false
            opacity: shellRoot.searchOpen ? 1.0 : 0.0
            y: shellRoot.searchOpen ? 0 : -24
            Behavior on opacity { NumberAnimation { duration: Theme.speedMed; easing.type: Easing.OutExpo } }
            Behavior on y { NumberAnimation { duration: Theme.speedMed; easing.type: Easing.OutExpo } }

            readonly property var allCatalog: [
                { id: "index",    name: "index",    desc: "files" },
                { id: "tunnel",   name: "tunnel",   desc: "terminal" },
                { id: "manifest", name: "manifest", desc: "notes" },
                { id: "lens",     name: "lens",     desc: "photos" },
                { id: "pulse",    name: "pulse",    desc: "music" },
                { id: "control",  name: "control",  desc: "settings" }
            ]
            readonly property var matches: {
                const q = shellRoot.searchQuery.trim();
                if (!q) return allCatalog.slice(0, 4);
                return allCatalog.filter(a => a.name.indexOf(q) === 0 || a.desc.indexOf(q) >= 0);
            }
            readonly property string autofillTail: {
                const q = shellRoot.searchQuery.trim();
                if (!q || matches.length === 0) return "";
                const top = matches[0].name;
                return top.indexOf(q) === 0 ? top.slice(q.length) : "";
            }

            // Scroll up anywhere over search smoothly closes back to Deck
            MouseArea {
                anchors.fill: parent
                acceptedButtons: Qt.NoButton
                z: 50
                onWheel: (wheel) => {
                    if (wheel.angleDelta.y > 0) {
                        SoundEngine.play("toggle");
                        shellRoot.searchOpen = false;
                        inlineSearchInp.text = "";
                    }
                    wheel.accepted = true;
                }
            }

            Column {
                x: 64
                y: 38
                width: Math.min(620, parent.width - 128)
                spacing: 14

                RowLayout {
                    width: parent.width
                    Text {
                        text: "search"
                        color: Theme.fg
                        font.family: Theme.fontDisplay
                        font.pixelSize: 64
                        font.weight: Font.ExtraLight
                        font.letterSpacing: -2.4
                    }
                    Item { Layout.fillWidth: true }
                    Text {
                        text: "esc / scroll up ↑"
                        color: Theme.fgMuted
                        font.family: Theme.fontMono
                        font.pixelSize: 10
                    }
                    Rectangle {
                        width: 34; height: 30; color: "transparent"; border.width: 1; border.color: Theme.borderStrong
                        Text { anchors.centerIn: parent; text: "×"; color: Theme.fg; font.pixelSize: 16 }
                        MouseArea {
                            anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                            onClicked: { SoundEngine.play("toggle"); shellRoot.searchOpen = false; inlineSearchInp.text = ""; }
                        }
                    }
                }

                // Clean glass input with INLINE GHOST AUTOFILL (fixed via searchLayer.autofillTail!)
                Rectangle {
                    width: parent.width; height: 46
                    color: Theme.isDark ? "#66000000" : "#66ffffff"
                    border.width: 1; border.color: Theme.accent

                    Item {
                        anchors.fill: parent
                        anchors.leftMargin: 14
                        anchors.rightMargin: 14

                        Text {
                            visible: inlineSearchInp.text.length > 0 && searchLayer.autofillTail.length > 0
                            anchors.verticalCenter: parent.verticalCenter
                            text: inlineSearchInp.text + searchLayer.autofillTail
                            color: Theme.isDark ? "#66ffffff" : "#66000000"
                            font.family: Theme.fontMono
                            font.pixelSize: 17
                        }

                        TextInput {
                            id: inlineSearchInp
                            anchors.fill: parent
                            verticalAlignment: TextInput.AlignVCenter
                            color: Theme.fg
                            font.family: Theme.fontMono
                            font.pixelSize: 17
                            focus: shellRoot.searchOpen
                            onTextChanged: shellRoot.searchQuery = text.toLowerCase()
                            Keys.onEscapePressed: {
                                SoundEngine.play("toggle");
                                shellRoot.searchOpen = false;
                                text = "";
                            }
                            Keys.onTabPressed: (ev) => {
                                if (searchLayer.autofillTail.length > 0) {
                                    text += searchLayer.autofillTail;
                                    ev.accepted = true;
                                }
                            }
                            onAccepted: {
                                if (searchLayer.matches.length > 0) {
                                    const id = searchLayer.matches[0].id;
                                    shellRoot.searchOpen = false;
                                    text = "";
                                    shellRoot.openBuiltinApp(id);
                                }
                            }
                            Text {
                                visible: parent.text.length === 0
                                text: "type to search & autofill..."
                                color: Theme.fgDim; font.family: Theme.fontMono; font.pixelSize: 14
                                anchors.verticalCenter: parent.verticalCenter
                            }
                        }
                    }
                }

                // Recommended & matching suggestions (fixed via searchLayer.matches!)
                Column {
                    width: parent.width
                    spacing: 6
                    Repeater {
                        model: searchLayer.matches
                        delegate: Text {
                            readonly property string q: shellRoot.searchQuery.trim()
                            text: modelData.name + "  ↗"
                            color: sugMa.containsMouse ? Theme.accent : (index === 0 && q.length > 0 ? Theme.fg : Theme.fgMuted)
                            font.family: Theme.fontDisplay
                            font.pixelSize: 24
                            font.weight: (index === 0 && q.length > 0) ? Font.Normal : Font.ExtraLight
                            MouseArea {
                                id: sugMa
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    shellRoot.searchOpen = false;
                                    inlineSearchInp.text = "";
                                    shellRoot.openBuiltinApp(modelData.id);
                                }
                            }
                        }
                    }
                }
            }
        }

        // Fixed-position Avatar anchor (z: 60 so it is ALWAYS above deckFlick's scroll overlay!)
        Item {
            id: profileAnchor
            anchors.top: parent.top
            anchors.right: parent.right
            anchors.topMargin: 44
            anchors.rightMargin: 210
            width: 40
            height: 40
            z: 60

            Rectangle {
                anchors.fill: parent
                color: Theme.accent
                border.width: shellRoot.userHover ? 1 : 0
                border.color: "#ffffff"
                Text {
                    anchors.centerIn: parent
                    text: shellRoot.localUser.charAt(0).toUpperCase()
                    color: "#ffffff"
                    font.family: Theme.fontDisplay
                    font.pixelSize: 18
                    font.weight: Font.Light
                }
                MouseArea {
                    anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                    onEntered: shellRoot.userHover = true
                    onExited: shellRoot.userHover = false
                    onClicked: { SoundEngine.play("toggle"); shellRoot.userMenuOpen = !shellRoot.userMenuOpen; }
                }
            }

            // Bell cube flips out to the RIGHT of the fixed avatar when notifications exist
            Rectangle {
                visible: shellRoot.notifications.length > 0
                anchors.left: parent.right
                anchors.leftMargin: 8
                anchors.verticalCenter: parent.verticalCenter
                width: 40; height: 40
                color: Theme.cAmber
                Text { anchors.centerIn: parent; text: "!"; color: "#ffffff"; font.family: Theme.fontDisplay; font.pixelSize: 20; font.weight: Font.Medium }
                MouseArea {
                    anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                    onEntered: shellRoot.userHover = true
                    onExited: shellRoot.userHover = false
                    onClicked: { SoundEngine.play("toggle"); shellRoot.userMenuOpen = !shellRoot.userMenuOpen; }
                }
            }

            // Typewritten username anchored strictly to the RIGHT (never pushes avatar!)
            Text {
                visible: shellRoot.userHover && !shellRoot.userMenuOpen
                anchors.left: parent.right
                anchors.leftMargin: shellRoot.notifications.length > 0 ? 58 : 14
                anchors.verticalCenter: parent.verticalCenter
                text: shellRoot.notifications.length > 0
                      ? (shellRoot.notifications.length + " notif: " + shellRoot.notifications[0].title)
                      : (shellRoot.localUser.slice(0, shellRoot.typedChars) + (shellRoot.typedChars < shellRoot.localUser.length ? "|" : ""))
                color: shellRoot.notifications.length > 0 ? Theme.cAmber : Theme.fg
                font.family: Theme.fontMono
                font.pixelSize: 14
            }
        }

        // Bottom-left subtle navigation strip (z: 60 so clicks ALWAYS work above deckFlick!)
        Row {
            anchors.bottom: parent.bottom
            anchors.left: parent.left
            anchors.bottomMargin: 24
            anchors.leftMargin: 64
            spacing: 22
            z: 60

            Repeater {
                model: [
                    { id: "desktop", label: "desktop" },
                    { id: "tasks",   label: "tasks (" + (compositor.openWindows.length + shellRoot.runningApps.length) + ")" },
                    { id: "apps",    label: "all apps" },
                    { id: "control", label: "control" }
                ]
                delegate: Text {
                    text: modelData.label
                    color: blMa.containsMouse ? Theme.accent : Theme.fgMuted
                    font.family: Theme.fontMono
                    font.pixelSize: 11
                    MouseArea {
                        id: blMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            SoundEngine.play("toggle");
                            if (modelData.id === "desktop") shellRoot.showDesktop();
                            else if (modelData.id === "tasks") shellRoot.openTasks();
                            else if (modelData.id === "apps") shellRoot.viewMode = "apps";
                            else if (modelData.id === "control") shellRoot.openBuiltinApp("control");
                        }
                    }
                }
            }
        }

        // Bottom-right "shutdown ↗" trigger + upward power options menu (per sketch!)
        Item {
            anchors.bottom: parent.bottom
            anchors.right: parent.right
            anchors.bottomMargin: 22
            anchors.rightMargin: 56
            width: pwLbl.implicitWidth + 16
            height: 28
            z: 65

            Text {
                id: pwLbl
                anchors.centerIn: parent
                text: "shutdown ↗"
                color: (pwTrigMa.containsMouse || shellRoot.powerMenuOpen) ? Theme.accent : Theme.fgMuted
                font.family: Theme.fontMono
                font.pixelSize: 12
            }

            MouseArea {
                id: pwTrigMa
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: { SoundEngine.play("tick"); shellRoot.powerMenuOpen = !shellRoot.powerMenuOpen; }
            }

            Rectangle {
                visible: shellRoot.powerMenuOpen
                anchors.right: parent.right
                anchors.bottom: parent.top
                anchors.bottomMargin: 8
                width: 170
                height: pmCol.implicitHeight + 12
                color: Theme.bgElev
                border.width: 2; border.color: Theme.accent

                Column {
                    id: pmCol
                    anchors.fill: parent
                    anchors.margins: 6
                    spacing: 2
                    Repeater {
                        model: [
                            { id: "reload",   label: "reload shell", cmd: "" },
                            { id: "lock",     label: "lock desktop", cmd: "" },
                            { id: "sleep",    label: "sleep",        cmd: "sh -c 'loginctl lock-session >/dev/null 2>&1 || true; systemctl suspend'" },
                            { id: "logout",   label: "log out",      cmd: "qdbus-qt6 org.kde.KWin /Session org.kde.KWin.Session.quit >/dev/null 2>&1 || pkill -TERM -x kwin_wayland" },
                            { id: "restart",  label: "restart",      cmd: "systemctl reboot" },
                            { id: "shutdown", label: "shut down",    cmd: "systemctl poweroff" }
                        ]
                        delegate: Rectangle {
                            width: pmCol.width; height: 32
                            color: pmiMa.containsMouse ? (modelData.id === "shutdown" ? Theme.cCrimson : Theme.accent) : "transparent"
                            Text {
                                anchors.verticalCenter: parent.verticalCenter; anchors.left: parent.left; anchors.leftMargin: 10
                                text: modelData.label; color: pmiMa.containsMouse ? "#ffffff" : Theme.fg
                                font.family: Theme.fontMono; font.pixelSize: 11
                            }
                            MouseArea {
                                id: pmiMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    shellRoot.powerMenuOpen = false;
                                    if (modelData.id === "lock") shellRoot.lockSession();
                                    else if (modelData.id === "reload") {
                                        SoundEngine.play("toggle");
                                        Quickshell.execDetached(["pkill", "-x", "quickshell"]);
                                    }
                                    else { SoundEngine.play("toggle"); Quickshell.execDetached(["sh", "-c", modelData.cmd]); }
                                }
                            }
                        }
                    }
                }
            }
        }

        // Sleek bottom scroll pill indicator
        Rectangle {
            visible: deckFlick.contentWidth > deckFlick.width
            anchors.bottom: parent.bottom
            anchors.bottomMargin: 18
            anchors.horizontalCenter: parent.horizontalCenter
            width: Math.min(340, parent.width * 0.35)
            height: 4
            color: Theme.isDark ? "#33ffffff" : "#22000000"

            Rectangle {
                height: parent.height
                width: Math.max(48, parent.width * (deckFlick.width / Math.max(1, deckFlick.contentWidth)))
                x: (parent.width - width) * (deckFlick.contentX / Math.max(1, deckFlick.contentWidth - deckFlick.width))
                color: Theme.glassMode ? "#ccffffff" : Theme.accent
            }
        }
        }
    }

    // =========================================================
    // 3. SPATIAL TASK SWITCHER (Alt+Tab)
    // =========================================================
    TaskSwitcher {
        id: taskSwitcher
        compositor: compositor
        runningBuiltinApps: shellRoot.runningApps
        open: shellRoot.tasksOpen
        onOpenBuiltin: (name) => shellRoot.openBuiltinApp(name)
        onCloseBuiltin: (name) => shellRoot.closeBuiltinApp(name)
        onDismissed: (switched) => {
            shellRoot.viewMode = shellRoot.activeApp.length > 0 ? "app" : "desktop";
            // ONLY restore previous focus on cancel (Esc/backdrop) — NEVER overwrite a real window switch!
            if (!switched) compositor.restoreLastFocus();
        }
        onPinToDock: (title, appId) => {
            shellRoot.pinAppToDeck(title, appId);
            shellRoot.viewMode = "deck";
        }
    }

    // =========================================================
    // 4. ALL APPS JUMP LIST (Custom Metro Open & Close Animations!)
    // =========================================================
    PanelWindow {
        id: appsOverlay
        WlrLayershell.exclusionMode: ExclusionMode.Ignore
        visible: shellRoot.appsOpen || appsAnimBg.opacity > 0.01
        anchors {
            top: true
            bottom: true
            left: true
            right: true
        }
        margins.top: shellRoot.contentTopMargin
        color: "transparent"
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.keyboardFocus: shellRoot.appsOpen ? WlrKeyboardFocus.OnDemand : WlrKeyboardFocus.None

        Rectangle {
            id: appsAnimBg
            anchors.fill: parent
            color: Theme.bg
            opacity: 0.0
        }

        // Scroll up/left at top of All Apps -> smoothly back to Deck!
        property int _appsOverscroll: 0
        onVisibleChanged: if (visible) _appsOverscroll = 0
        MouseArea {
            anchors.fill: parent
            acceptedButtons: Qt.NoButton
            z: 50
            onWheel: (wheel) => {
                const delta = Math.abs(wheel.angleDelta.y) >= Math.abs(wheel.angleDelta.x) ? wheel.angleDelta.y : wheel.angleDelta.x;
                if (delta > 0 && appsGrid.atYBeginning) {
                    appsOverlay._appsOverscroll += 1;
                    if (appsOverlay._appsOverscroll >= 1) {
                        appsOverlay._appsOverscroll = 0;
                        shellRoot.deckFromSearch = false;
                        SoundEngine.play("plane");
                        shellRoot.viewMode = "deck";
                        wheel.accepted = true;
                        return;
                    }
                } else {
                    appsOverlay._appsOverscroll = 0;
                }
                wheel.accepted = false;
            }
        }

        // Explicit horizontal slide enter/exit (Deck <-> All Apps)
        property bool _appsAnimatingOut: false
        Connections {
            target: shellRoot
            function onViewModeChanged() {
                if (shellRoot.viewMode === "apps") {
                    appsExitAnim.stop();
                    appsOverlay._appsAnimatingOut = false;
                    appsTx.x = 140;
                    appsAnimBg.opacity = 0.0;
                    appsBounceWrap.opacity = 0.0;
                    appsEnterAnim.restart();
                } else if (appsAnimBg.opacity > 0.01 && !appsOverlay._appsAnimatingOut) {
                    appsEnterAnim.stop();
                    appsOverlay._appsAnimatingOut = true;
                    appsExitAnim.restart();
                }
            }
        }
        ParallelAnimation {
            id: appsEnterAnim
            NumberAnimation { target: appsTx; property: "x"; to: 0; duration: Theme.reduceMotion ? 0 : 280; easing.type: Easing.OutExpo }
            NumberAnimation { target: appsAnimBg; property: "opacity"; to: 1.0; duration: Theme.reduceMotion ? 0 : 210; easing.type: Easing.OutCubic }
            NumberAnimation { target: appsBounceWrap; property: "opacity"; to: 1.0; duration: Theme.reduceMotion ? 0 : 210; easing.type: Easing.OutCubic }
        }
        ParallelAnimation {
            id: appsExitAnim
            NumberAnimation { target: appsTx; property: "x"; to: 140; duration: Theme.reduceMotion ? 0 : 220; easing.type: Easing.OutCubic }
            NumberAnimation { target: appsAnimBg; property: "opacity"; to: 0.0; duration: Theme.reduceMotion ? 0 : 200; easing.type: Easing.OutCubic }
            NumberAnimation { target: appsBounceWrap; property: "opacity"; to: 0.0; duration: Theme.reduceMotion ? 0 : 200; easing.type: Easing.OutCubic }
            onFinished: appsOverlay._appsAnimatingOut = false
        }

        ColumnLayout {
            id: appsBounceWrap
            anchors.fill: parent
            anchors.margins: 48
            spacing: 22
            opacity: 0.0
            transform: Translate { id: appsTx; x: 140 }

            RowLayout {
                Layout.fillWidth: true
                spacing: 20

                Rectangle {
                    width: 44; height: 44
                    color: "transparent"
                    border.width: 2; border.color: Theme.fg
                    Text { anchors.centerIn: parent; text: "←"; color: Theme.fg; font.pixelSize: 22 }
                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            SoundEngine.play("toggle");
                            shellRoot.appsOpen = false;
                            shellRoot.deckOpen = true;
                        }
                    }
                }

                Text {
                    text: "apps"
                    color: Theme.fg
                    font.family: Theme.fontDisplay
                    font.pixelSize: 56
                    font.weight: Font.ExtraLight
                }

                Item { Layout.fillWidth: true }

                Rectangle {
                    width: 260; height: 40
                    color: Theme.bgElev
                    border.width: 2; border.color: Theme.borderStrong
                    TextInput {
                        anchors.fill: parent
                        anchors.margins: 10
                        color: Theme.fg
                        font.pixelSize: 14
                        verticalAlignment: TextInput.AlignVCenter
                        onTextChanged: shellRoot.appFilter = text.toLowerCase()
                        Text {
                            visible: parent.text.length === 0
                            text: "filter installed apps..."
                            color: Theme.fgDim
                            font.pixelSize: 14
                            anchors.verticalCenter: parent.verticalCenter
                        }
                    }
                }
            }

            GridView {
                id: appsGrid
                Layout.fillWidth: true
                Layout.fillHeight: true
                cellWidth: 260
                cellHeight: 60
                clip: true
                model: {
                    const builtins = [
                        { name: "tunnel",   isBuiltin: true, id: "tunnel" },
                        { name: "index",    isBuiltin: true, id: "index" },
                        { name: "manifest", isBuiltin: true, id: "manifest" },
                        { name: "lens",     isBuiltin: true, id: "lens" },
                        { name: "pulse",    isBuiltin: true, id: "pulse" },
                        { name: "chronos",  isBuiltin: true, id: "chronos" },
                        { name: "control",  isBuiltin: true, id: "control" }
                    ];
                    const all = DesktopEntries.applications.values || [];
                    const q = shellRoot.appFilter.trim();
                    const bHits = builtins.filter(b => !q || b.name.includes(q));
                    const dHits = all
                        .filter(e => !e.noDisplay && (!q || (e.name || "").toLowerCase().includes(q)))
                        .sort((a, b) => (a.name || "").localeCompare(b.name || ""));
                    return bHits.concat(dHits);
                }

                delegate: Rectangle {
                    width: 248
                    height: 50
                    color: appRowMa.containsMouse ? Theme.bgHover : "transparent"

                    Row {
                        anchors.fill: parent
                        anchors.margins: 6
                        spacing: 12

                        Rectangle {
                            width: 38; height: 38
                            color: Theme.accent
                            Text {
                                anchors.centerIn: parent
                                text: (modelData.name || "?").charAt(0).toUpperCase()
                                color: "#ffffff"
                                font.family: Theme.fontDisplay
                                font.pixelSize: 18
                                font.weight: Font.Light
                            }
                        }

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: (modelData.name || "").toLowerCase()
                            color: Theme.fg
                            font.family: Theme.fontUi
                            font.pixelSize: 15
                            font.weight: Font.Light
                            elide: Text.ElideRight
                            width: 180
                        }
                    }

                    MouseArea {
                        id: appRowMa
                        anchors.fill: parent
                        hoverEnabled: true
                        acceptedButtons: Qt.LeftButton | Qt.RightButton
                        cursorShape: Qt.PointingHandCursor
                        onClicked: (ev) => {
                            if (ev.button === Qt.RightButton) {
                                shellRoot.pinAppToDeck(modelData.name, modelData.id || modelData.name);
                                return;
                            }
                            if (modelData.isBuiltin) shellRoot.openBuiltinApp(modelData.id);
                            else {
                                shellRoot.launchDesktopApp(modelData);
                            }
                        }
                    }
                }
            }
        }
    }

    // =========================================================
    // 5. RAIL (RIGHT QUICK ACTION EDGE)
    // =========================================================
    PanelWindow {
        visible: shellRoot.railOpen
        anchors {
            top: true
            bottom: true
            right: true
        }
        implicitWidth: 108
        color: "#0e0e0e"
        WlrLayershell.layer: WlrLayer.Overlay

        Rectangle {
            anchors.left: parent.left
            anchors.top: parent.top
            anchors.bottom: parent.bottom
            width: 1
            color: Theme.border
        }

        ColumnLayout {
            anchors.fill: parent
            anchors.topMargin: 24
            anchors.bottomMargin: 28

            Column {
                Layout.fillWidth: true
                Layout.leftMargin: 12
                spacing: 4
                Text { text: shellRoot.timeStr; color: "#ffffff"; font.family: Theme.fontDisplay; font.pixelSize: 28; font.weight: Font.ExtraLight }
                Text { text: shellRoot.dateStr; color: "#999999"; font.family: Theme.fontMono; font.pixelSize: 9; wrapMode: Text.WordWrap; width: 82 }
            }

            Item { Layout.fillHeight: true }

            Repeater {
                model: [
                    { id: "tasks", glyph: "⇄", label: "tasks" },
                    { id: "apps", glyph: "▤", label: "apps" },
                    { id: "deck", glyph: "▌", label: "deck" },
                    { id: "snap", glyph: "◫", label: "snap" },
                    { id: "control", glyph: "⚙", label: "control" },
                    { id: "close", glyph: "→", label: "hide" }
                ]
                delegate: Rectangle {
                    Layout.fillWidth: true
                    implicitHeight: 62
                    color: cMa.containsMouse ? Theme.accent : "transparent"
                    Column {
                        anchors.centerIn: parent
                        spacing: 4
                        Text { anchors.horizontalCenter: parent.horizontalCenter; text: modelData.glyph; color: "#ffffff"; font.pixelSize: 20 }
                        Text { anchors.horizontalCenter: parent.horizontalCenter; text: modelData.label; color: "#e6e6e6"; font.family: Theme.fontMono; font.pixelSize: 10 }
                    }
                    MouseArea {
                        id: cMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            if (modelData.id === "deck") {
                                shellRoot.showDeck();
                            } else if (modelData.id === "apps") {
                                SoundEngine.play("toggle");
                                shellRoot.viewMode = "apps";
                            } else if (modelData.id === "tasks") {
                                compositor.refreshWindows();
                                SoundEngine.play("tick");
                                shellRoot.viewMode = "tasks";
                            } else if (modelData.id === "snap") {
                                shellRoot.enterHalfSplit();
                            } else if (modelData.id === "control") {
                                shellRoot.openBuiltinApp("control");
                            }
                            shellRoot.railOpen = false;
                        }
                    }
                }
            }
        }
    }

    // =========================================================
    // 6. BUILT-IN CONCOURSE APPS (TRUE 2-PANE SIDE-BY-SIDE SPLIT!)
    //    Left pane renders leftApp; Right pane renders rightApp (or picker)
    // =========================================================
    PanelWindow {
        id: leftPaneWin
        visible: shellRoot.viewMode === "app" && shellRoot.leftApp.length > 0
        anchors {
            top: true
            bottom: true
            left: true
            right: !shellRoot.splitMode
        }
        implicitWidth: shellRoot.splitMode ? (leftPaneWin.screen ? Math.round(leftPaneWin.screen.width / 2) : 640) : 0
        margins.top: shellRoot.contentTopMargin
        color: Theme.bg
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.OnDemand
        exclusiveZone: 0

        // Cube-expand launch animation wrapper
        Item {
            id: leftAnimWrap
            anchors.fill: parent
            property real enterVal: (leftPaneWin.visible ? 1.0 : 0.0)
            opacity: enterVal
            scale: 0.92 + 0.08 * enterVal
            Behavior on enterVal { NumberAnimation { duration: Theme.speedMed; easing.type: Easing.OutExpo } }

        TunnelApp {
            id: leftTunnel
            anchors.fill: parent
            visible: shellRoot.leftApp === "tunnel"
            isSplit: shellRoot.splitMode
            onCloseRequested: shellRoot.closeBuiltinApp("tunnel")
            onMinimizeRequested: shellRoot.viewMode = "deck"
            onMaximizeRequested: shellRoot.maximizeApp("tunnel")
            onSplitLeftRequested: shellRoot.splitMode ? shellRoot.maximizeApp("tunnel") : shellRoot.splitSide("tunnel", "left")
            onSplitRightRequested: shellRoot.splitSide("tunnel", "right")
        }
        ControlApp {
            anchors.fill: parent
            visible: shellRoot.leftApp === "control"
            isSplit: shellRoot.splitMode
            sysMon: sysMon
            compositor: compositor
            onCloseRequested: shellRoot.closeBuiltinApp("control")
            onMinimizeRequested: shellRoot.viewMode = "deck"
            onMaximizeRequested: shellRoot.maximizeApp("control")
            onSplitLeftRequested: shellRoot.splitMode ? shellRoot.maximizeApp("control") : shellRoot.splitSide("control", "left")
            onSplitRightRequested: shellRoot.splitSide("control", "right")
        }
        IndexApp {
            anchors.fill: parent
            visible: shellRoot.leftApp === "index"
            isSplit: shellRoot.splitMode
            onCloseRequested: shellRoot.closeBuiltinApp("index")
            onMinimizeRequested: shellRoot.viewMode = "deck"
            onMaximizeRequested: shellRoot.maximizeApp("index")
            onSplitLeftRequested: shellRoot.splitMode ? shellRoot.maximizeApp("index") : shellRoot.splitSide("index", "left")
            onSplitRightRequested: shellRoot.splitSide("index", "right")
            onOpenInTunnel: (path) => {
                shellRoot.openBuiltinApp("tunnel", shellRoot.splitMode ? "right" : "left");
                if (shellRoot.splitMode) rightTunnel.openAtPath(path);
                else leftTunnel.openAtPath(path);
            }
            onOpenFileInManifest: (path) => {
                shellRoot.openBuiltinApp("manifest", shellRoot.splitMode ? "right" : "left");
                if (shellRoot.splitMode) rightManifest.openFile(path);
                else leftManifest.openFile(path);
            }
        }
        ManifestApp {
            id: leftManifest
            anchors.fill: parent
            visible: shellRoot.leftApp === "manifest"
            isSplit: shellRoot.splitMode
            onCloseRequested: shellRoot.closeBuiltinApp("manifest")
            onMinimizeRequested: shellRoot.viewMode = "deck"
            onMaximizeRequested: shellRoot.maximizeApp("manifest")
            onSplitLeftRequested: shellRoot.splitMode ? shellRoot.maximizeApp("manifest") : shellRoot.splitSide("manifest", "left")
            onSplitRightRequested: shellRoot.splitSide("manifest", "right")
        }
        LensApp {
            id: leftLens
            anchors.fill: parent
            visible: shellRoot.leftApp === "lens"
            isSplit: shellRoot.splitMode
            onCloseRequested: shellRoot.closeBuiltinApp("lens")
            onMinimizeRequested: shellRoot.viewMode = "deck"
            onMaximizeRequested: shellRoot.maximizeApp("lens")
            onSplitLeftRequested: shellRoot.splitMode ? shellRoot.maximizeApp("lens") : shellRoot.splitSide("lens", "left")
            onSplitRightRequested: shellRoot.splitSide("lens", "right")
        }
        PulseApp {
            id: leftPulse
            anchors.fill: parent
            visible: shellRoot.leftApp === "pulse"
            isSplit: shellRoot.splitMode
            onCloseRequested: shellRoot.closeBuiltinApp("pulse")
            onMinimizeRequested: shellRoot.viewMode = "deck"
            onMaximizeRequested: shellRoot.maximizeApp("pulse")
            onSplitLeftRequested: shellRoot.splitMode ? shellRoot.maximizeApp("pulse") : shellRoot.splitSide("pulse", "left")
            onSplitRightRequested: shellRoot.splitSide("pulse", "right")
        }
        }
    }

    // RIGHT PANE (shows rightApp when assigned, OR compact Deck picker!)
    PanelWindow {
        id: rightPaneWin
        visible: shellRoot.viewMode === "app" && shellRoot.splitMode && shellRoot.rightApp.length > 0
        anchors {
            top: true
            bottom: true
            right: true
        }
        implicitWidth: rightPaneWin.screen ? Math.round(rightPaneWin.screen.width / 2) : 640
        margins.top: shellRoot.contentTopMargin
        color: Theme.bg
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.OnDemand
        exclusiveZone: 0

        Rectangle {
            anchors.left: parent.left; anchors.top: parent.top; anchors.bottom: parent.bottom
            width: 2; color: Theme.accent; z: 50
        }

        TunnelApp {
            id: rightTunnel
            anchors.fill: parent
            visible: shellRoot.rightApp === "tunnel"
            isSplit: true
            onCloseRequested: shellRoot.closeBuiltinApp("tunnel")
            onMinimizeRequested: { shellRoot.rightApp = ""; }
            onMaximizeRequested: shellRoot.maximizeApp("tunnel")
            onSplitLeftRequested: shellRoot.splitMode ? shellRoot.maximizeApp("tunnel") : shellRoot.splitSide("tunnel", "left")
            onSplitRightRequested: shellRoot.splitSide("tunnel", "right")
        }
        ControlApp {
            anchors.fill: parent
            visible: shellRoot.rightApp === "control"
            isSplit: true
            sysMon: sysMon
            compositor: compositor
            onCloseRequested: shellRoot.closeBuiltinApp("control")
            onMinimizeRequested: { shellRoot.rightApp = ""; }
            onMaximizeRequested: shellRoot.maximizeApp("control")
            onSplitLeftRequested: shellRoot.splitMode ? shellRoot.maximizeApp("control") : shellRoot.splitSide("control", "left")
            onSplitRightRequested: shellRoot.splitSide("control", "right")
        }
        IndexApp {
            anchors.fill: parent
            visible: shellRoot.rightApp === "index"
            isSplit: true
            onCloseRequested: shellRoot.closeBuiltinApp("index")
            onMinimizeRequested: { shellRoot.rightApp = ""; }
            onMaximizeRequested: shellRoot.maximizeApp("index")
            onSplitLeftRequested: shellRoot.splitMode ? shellRoot.maximizeApp("index") : shellRoot.splitSide("index", "left")
            onSplitRightRequested: shellRoot.splitSide("index", "right")
            onOpenInTunnel: (path) => {
                shellRoot.splitSide("tunnel", "left");
                leftTunnel.openAtPath(path);
            }
            onOpenFileInManifest: (path) => {
                shellRoot.splitSide("manifest", "left");
                leftManifest.openFile(path);
            }
        }
        ManifestApp {
            id: rightManifest
            anchors.fill: parent
            visible: shellRoot.rightApp === "manifest"
            isSplit: true
            onCloseRequested: shellRoot.closeBuiltinApp("manifest")
            onMinimizeRequested: { shellRoot.rightApp = ""; }
            onMaximizeRequested: shellRoot.maximizeApp("manifest")
            onSplitLeftRequested: shellRoot.splitMode ? shellRoot.maximizeApp("manifest") : shellRoot.splitSide("manifest", "left")
            onSplitRightRequested: shellRoot.splitSide("manifest", "right")
        }
        LensApp {
            anchors.fill: parent
            visible: shellRoot.rightApp === "lens"
            isSplit: true
            onCloseRequested: shellRoot.closeBuiltinApp("lens")
            onMinimizeRequested: { shellRoot.rightApp = ""; }
            onMaximizeRequested: shellRoot.maximizeApp("lens")
            onSplitLeftRequested: shellRoot.splitMode ? shellRoot.maximizeApp("lens") : shellRoot.splitSide("lens", "left")
            onSplitRightRequested: shellRoot.splitSide("lens", "right")
        }
        PulseApp {
            anchors.fill: parent
            visible: shellRoot.rightApp === "pulse"
            isSplit: true
            onCloseRequested: shellRoot.closeBuiltinApp("pulse")
            onMinimizeRequested: { shellRoot.rightApp = ""; }
            onMaximizeRequested: shellRoot.maximizeApp("pulse")
            onSplitLeftRequested: shellRoot.splitMode ? shellRoot.maximizeApp("pulse") : shellRoot.splitSide("pulse", "left")
            onSplitRightRequested: shellRoot.splitSide("pulse", "right")
        }
    }

    // =========================================================
    // 7. COMPACT 1/2 DECK PICKER (right half when splitMode & rightApp empty)
    // =========================================================
    PanelWindow {
        visible: shellRoot.splitMode && shellRoot.rightApp.length === 0
        anchors {
            top: true
            bottom: true
            right: true
        }
        implicitWidth: rightPaneWin.screen ? Math.round(rightPaneWin.screen.width / 2) : 640
        margins.top: shellRoot.contentTopMargin
        color: Theme.bgElev
        WlrLayershell.layer: WlrLayer.Overlay
        exclusiveZone: 0

        Rectangle {
            anchors.left: parent.left; anchors.top: parent.top; anchors.bottom: parent.bottom
            width: 2; color: Theme.accent
        }

        ColumnLayout {
            anchors.fill: parent
            anchors.margins: 28
            spacing: 18

            RowLayout {
                Layout.fillWidth: true
                Column {
                    spacing: 2
                    Text { text: "deck · compact"; color: Theme.fg; font.family: Theme.fontDisplay; font.pixelSize: 28; font.weight: Font.ExtraLight }
                    Text { text: "pick a second app to run side by side"; color: Theme.fgMuted; font.family: Theme.fontMono; font.pixelSize: 10 }
                }
                Item { Layout.fillWidth: true }
                Rectangle {
                    width: 82; height: 28
                    color: "transparent"
                    border.width: 1; border.color: Theme.borderStrong
                    Text { anchors.centerIn: parent; text: "exit split"; color: Theme.fgMuted; font.family: Theme.fontMono; font.pixelSize: 10 }
                    MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: { SoundEngine.play("toggle"); shellRoot.splitMode = false; } }
                }
            }

            Grid {
                columns: 2
                spacing: 10
                Layout.fillWidth: true

                Repeater {
                    // Prioritize currently running apps first!
                    model: {
                        const catalog = [
                            { id: "tunnel",   name: "tunnel",   glyph: ">_", color: Theme.tileNeutral },
                            { id: "index",    name: "index",    glyph: "▤",  color: Theme.cAmber },
                            { id: "manifest", name: "manifest", glyph: "✎",  color: Theme.cViolet },
                            { id: "lens",     name: "lens",     glyph: "◫",  color: Theme.cEmerald },
                            { id: "pulse",    name: "pulse",    glyph: "♪",  color: Theme.cMagenta },
                            { id: "control",  name: "control",  glyph: "⚙",  color: "#0089c7" }
                        ];
                        const running = [];
                        const idle = [];
                        for (let i = 0; i < catalog.length; i++) {
                            const item = catalog[i];
                            const isRun = shellRoot.runningApps.indexOf(item.id) !== -1;
                            const entry = Object.assign({}, item, { isRunning: isRun });
                            if (isRun) running.push(entry);
                            else idle.push(entry);
                        }
                        return running.concat(idle);
                    }
                    delegate: Rectangle {
                        width: 180; height: 96
                        color: Theme.glassMode ? modelData.color : Theme.tileNeutral
                        border.width: modelData.isRunning ? 2 : 1
                        border.color: modelData.isRunning ? Theme.accent : Theme.border

                        Rectangle {
                            visible: Theme.glassMode
                            anchors.fill: parent
                            gradient: Gradient {
                                GradientStop { position: 0.0; color: "#26ffffff" }
                                GradientStop { position: 0.6; color: "#00000000" }
                                GradientStop { position: 1.0; color: "#22000000" }
                            }
                        }

                        Text {
                            visible: modelData.isRunning
                            anchors.top: parent.top; anchors.right: parent.right; anchors.margins: 8
                            text: "running"
                            color: "#ffffff"
                            font.family: Theme.fontMono
                            font.pixelSize: 9
                        }

                        Column {
                            anchors.bottom: parent.bottom; anchors.left: parent.left; anchors.margins: 12
                            spacing: 4
                            Text { text: modelData.glyph; color: "#ffffff"; font.pixelSize: 22 }
                            Text { text: modelData.name; color: "#ffffff"; font.pixelSize: 13 }
                        }

                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                const wasSplit = shellRoot.splitMode;
                                if (shellRoot.useStandaloneApps) {
                                    shellRoot.launchStandalone(modelData.id, wasSplit);
                                    if (wasSplit && compositor.hasNiri) {
                                        // Ask Niri to auto-split the 2 latest windows 50/50 side by side!
                                        autoSplitTimer.restart();
                                    }
                                } else {
                                    shellRoot.openBuiltinApp(modelData.id, "right");
                                }
                            }
                        }
                    }
                }
            }

            Item { Layout.fillHeight: true }
        }
    }

    // =========================================================
    // 7B. (Search is now inline inside Deck so tiles stay visible & clickable!)
    // =========================================================

    // Track active-plane open count so:
    //  - Closing the LAST app smoothly transitions back into the Deck
    //  - Closing/minimizing one half of a split on this plane auto-fullscreens the remaining app!
    property int _prevOpenCount: 0
    property int _prevPlaneCount: 0
    Connections {
        target: compositor
        function onOpenWindowsChanged() {
            const activeAll = compositor.openWindows.filter(w => !w.minimized);
            const activePlane = activeAll.filter(w => w.plane === compositor.activeWorkspace);
            const cur = activeAll.length;
            const curPlane = activePlane.length;
            if (cur === 0) {
                shellRoot.splitMode = false;
                shellRoot.rightApp = "";
                // Stay cleanly on Desktop (never unexpectedly pop up Deck on Win+D or closing the last window!)
                if (shellRoot.viewMode === "app") {
                    shellRoot.viewMode = "desktop";
                }
            } else if (curPlane === 1 && shellRoot._prevPlaneCount >= 2) {
                compositor.focusAndMaximize(activePlane[0].id);
            }
            shellRoot._prevOpenCount = cur;
            shellRoot._prevPlaneCount = curPlane;
        }
    }

    // Auto-splits the 2 newest windows 50/50 side-by-side when launched from the compact mini dock!
    Timer {
        id: autoSplitTimer
        interval: 1500
        repeat: false
        onTriggered: {
            compositor.refreshWindows();
            if (compositor.hasNiri) {
                autoSplitApplyTimer.restart();
            }
        }
    }
    Timer {
        id: autoSplitApplyTimer
        interval: 220
        repeat: false
        onTriggered: {
            if (compositor.hasNiri) {
                compositor.splitLatestTwo();
            }
        }
    }

    // =========================================================
    // 7C. USER ACCOUNT · NOTIFICATIONS · POWER POPOVER (TOP-RIGHT)
    // =========================================================
    PanelWindow {
        visible: shellRoot.userMenuOpen
        anchors {
            top: true
            right: true
        }
        margins.top: 90
        margins.right: 56
        implicitWidth: 320
        implicitHeight: 420
        color: Theme.bgElev
        WlrLayershell.layer: WlrLayer.Overlay
        exclusiveZone: 0

        Rectangle { anchors.fill: parent; color: "transparent"; border.width: 2; border.color: Theme.accent }

        ColumnLayout {
            anchors.fill: parent
            anchors.margins: 20
            spacing: 14

            // User header
            RowLayout {
                Layout.fillWidth: true
                spacing: 12
                Rectangle {
                    width: 44; height: 44; color: Theme.accent
                    Text { anchors.centerIn: parent; text: shellRoot.localUser.charAt(0).toUpperCase(); color: "#ffffff"; font.family: Theme.fontDisplay; font.pixelSize: 22; font.weight: Font.Light }
                }
                Column {
                    Layout.fillWidth: true
                    Text { text: shellRoot.localUser; color: Theme.fg; font.family: Theme.fontDisplay; font.pixelSize: 20; font.weight: Font.Light }
                    Text { text: "concourse session"; color: Theme.fgMuted; font.family: Theme.fontMono; font.pixelSize: 10 }
                }
                Rectangle {
                    width: 28; height: 28; color: "transparent"; border.width: 1; border.color: Theme.borderStrong
                    Text { anchors.centerIn: parent; text: "×"; color: Theme.fgMuted; font.pixelSize: 14 }
                    MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: shellRoot.userMenuOpen = false }
                }
            }

            Rectangle { Layout.fillWidth: true; height: 1; color: Theme.border }

            // Notifications section
            RowLayout {
                Layout.fillWidth: true
                Text { text: "notifications (" + shellRoot.notifications.length + ")"; color: Theme.fgMuted; font.family: Theme.fontMono; font.pixelSize: 10 }
                Item { Layout.fillWidth: true }
                Text {
                    text: "test"
                    color: Theme.accent; font.family: Theme.fontMono; font.pixelSize: 10
                    MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: shellRoot.pushNotif("test alert", "concourse notification chime") }
                }
                Text {
                    visible: shellRoot.notifications.length > 0
                    text: "clear"
                    color: Theme.fgDim; font.family: Theme.fontMono; font.pixelSize: 10
                    MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: { SoundEngine.play("tick"); shellRoot.notifications = []; } }
                }
            }

            ListView {
                Layout.fillWidth: true
                Layout.fillHeight: true
                clip: true
                spacing: 6
                model: shellRoot.notifications
                delegate: Rectangle {
                    width: ListView.view.width
                    height: 50
                    color: Theme.tileNeutral
                    border.width: 1; border.color: Theme.border
                    Column {
                        anchors.fill: parent; anchors.margins: 8; spacing: 2
                        RowLayout {
                            width: parent.width
                            Text { text: modelData.title; color: Theme.fg; font.pixelSize: 12; font.weight: Font.Medium; Layout.fillWidth: true; elide: Text.ElideRight }
                            Text { text: modelData.time; color: Theme.fgDim; font.family: Theme.fontMono; font.pixelSize: 9 }
                        }
                        Text { text: modelData.body; color: Theme.fgMuted; font.pixelSize: 11; elide: Text.ElideRight; width: parent.width }
                    }
                }
            }

            Rectangle { Layout.fillWidth: true; height: 1; color: Theme.border }

            // Power Options
            Text { text: "power & session"; color: Theme.fgMuted; font.family: Theme.fontMono; font.pixelSize: 10 }
            Grid {
                columns: 2
                spacing: 6
                Layout.fillWidth: true
                Repeater {
                    model: [
                        { id: "lock",     label: "lock desktop", cmd: "" },
                        { id: "sleep",    label: "sleep",        cmd: "sh -c 'loginctl lock-session >/dev/null 2>&1 || true; systemctl suspend'" },
                        { id: "logout",   label: "log out",      cmd: "qdbus-qt6 org.kde.KWin /Session org.kde.KWin.Session.quit >/dev/null 2>&1 || pkill -TERM -x kwin_wayland" },
                        { id: "restart",  label: "restart",      cmd: "systemctl reboot" },
                        { id: "shutdown", label: "shut down",    cmd: "systemctl poweroff" }
                    ]
                    delegate: Rectangle {
                        width: 136; height: 34
                        color: pwMa.containsMouse ? (modelData.id === "shutdown" ? Theme.cCrimson : Theme.accent) : Theme.tileNeutral
                        border.width: 1; border.color: Theme.border
                        Text { anchors.centerIn: parent; text: modelData.label; color: pwMa.containsMouse ? "#ffffff" : Theme.fg; font.family: Theme.fontMono; font.pixelSize: 10 }
                        MouseArea {
                            id: pwMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                shellRoot.userMenuOpen = false;
                                if (modelData.id === "lock") { shellRoot.lockSession(); }
                                else { SoundEngine.play("shutdown"); Quickshell.execDetached(["sh", "-c", modelData.cmd]); }
                            }
                        }
                    }
                }
            }
        }
    }

    // =========================================================
    // 8. GENERAL DESKTOP SCREEN (WALLPAPER + CLOCK + PINNED TILES)
    // =========================================================
    PanelWindow {
        id: desktopOverlay
        visible: shellRoot.desktopOpen
        anchors {
            top: true
            bottom: true
            left: true
            right: true
        }
        margins.top: shellRoot.contentTopMargin
        color: Theme.isDark ? "#050a08" : "#e8efed"
        WlrLayershell.layer: WlrLayer.Bottom
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

        // Smooth bidirectional fade + drift for Deck <-> Desktop
        Rectangle {
            anchors.fill: parent
            color: "transparent"
            opacity: shellRoot.deckOpen ? 1.0 : 0.0
            y: shellRoot.deckOpen ? 0 : 22
            Behavior on opacity { NumberAnimation { duration: Theme.reduceMotion ? 0 : 240; easing.type: Easing.OutCubic } }
            Behavior on y { NumberAnimation { duration: Theme.reduceMotion ? 0 : 260; easing.type: Easing.OutCubic } }
        }

        // Live ~/Desktop items + draggable/resizable pinned tiles!
        property var desktopItems: []
        property var tileLayout: ({})
        readonly property string layoutFile: (Quickshell.env("HOME") || "") + "/.config/concourse/desktop-layout.json"

        function saveDesktopLayout() {
            Quickshell.execDetached([
                "python3", "-c",
                "import json,os,sys; p=sys.argv[1]; os.makedirs(os.path.dirname(p),exist_ok=True); open(p,'w').write(sys.argv[2])",
                desktopOverlay.layoutFile,
                JSON.stringify(desktopOverlay.tileLayout)
            ]);
        }

        function layoutFor(key, defX, defY, defW, defH) {
            const e = desktopOverlay.tileLayout[key];
            if (e) return e;
            return { x: defX, y: defY, w: defW, h: defH };
        }

        function openDesktopItem(item) {
            if (!item) return;
            SoundEngine.play("press");
            if (item.isDir) {
                Quickshell.execDetached([
                    "sh", "-c",
                    "exec \"$1\" index \"$2\"",
                    "--", shellRoot.appLauncher, item.path
                ]);
            } else if (item.isDesktop && item.exec) {
                const clean = item.exec.replace(/%[uUfFdDnNickvm]/g, "").trim();
                Quickshell.execDetached(["sh", "-c", clean]);
            } else {
                Quickshell.execDetached(["xdg-open", item.path]);
            }
        }

        Process {
            id: deskScanProc
            command: [
                "python3", "-c",
                "import configparser,json,os\n" +
                "d=os.path.expanduser('~/Desktop')\n" +
                "out=[]\n" +
                "for n in (sorted(os.listdir(d)) if os.path.isdir(d) else []):\n" +
                "    if n.startswith('.'): continue\n" +
                "    p=os.path.join(d,n); is_dir=os.path.isdir(p); is_dt=n.lower().endswith('.desktop'); lbl=n; ex=''\n" +
                "    if is_dt:\n" +
                "        try:\n" +
                "            cp=configparser.ConfigParser(interpolation=None,strict=False); cp.read(p,encoding='utf-8'); s=cp['Desktop Entry']; lbl=s.get('Name',n).strip(); ex=s.get('Exec','').strip()\n" +
                "        except Exception: pass\n" +
                "    out.append({'name':lbl.lower(),'rawName':n,'path':p,'isDir':is_dir,'isDesktop':is_dt,'exec':ex})\n" +
                "print(json.dumps(out))"
            ]
            stdout: SplitParser {
                splitMarker: ""
                onRead: (chunk) => {
                    try {
                        const arr = JSON.parse(chunk);
                        if (Array.isArray(arr)) desktopOverlay.desktopItems = arr;
                    } catch (e) {}
                }
            }
        }

        Process {
            id: deskLayoutLoadProc
            command: ["sh", "-c", "cat \"$HOME/.config/concourse/desktop-layout.json\" 2>/dev/null || echo '{}'"]
            stdout: SplitParser {
                splitMarker: ""
                onRead: (chunk) => {
                    try {
                        const obj = JSON.parse(chunk);
                        if (obj && typeof obj === "object") desktopOverlay.tileLayout = obj;
                    } catch (e) {}
                }
            }
        }

        Component.onCompleted: {
            deskScanProc.running = true;
            deskLayoutLoadProc.running = true;
        }

        // Scroll down/right on Desktop -> smoothly back to Deck!
        property int _deskOverscroll: 0
        onVisibleChanged: {
            if (visible) {
                _deskOverscroll = 0;
                if (!deskScanProc.running) deskScanProc.running = true;
            }
        }
        MouseArea {
            anchors.fill: parent
            acceptedButtons: Qt.NoButton
            z: 50
            onWheel: (wheel) => {
                const delta = Math.abs(wheel.angleDelta.y) >= Math.abs(wheel.angleDelta.x) ? wheel.angleDelta.y : wheel.angleDelta.x;
                if (delta < 0) {
                    desktopOverlay._deskOverscroll += 1;
                    if (desktopOverlay._deskOverscroll >= 1) {
                        desktopOverlay._deskOverscroll = 0;
                        shellRoot.deckFromSearch = false;
                        SoundEngine.play("plane");
                        shellRoot.viewMode = "deck";
                    }
                } else {
                    desktopOverlay._deskOverscroll = 0;
                }
                wheel.accepted = true;
            }
        }

        // Optional user wallpaper image
        Image {
            visible: Theme.wallpaperPath.length > 0
            anchors.fill: parent
            source: Theme.wallpaperPath.length === 0 ? "" : (Theme.wallpaperPath.startsWith("file://") ? Theme.wallpaperPath : ("file://" + Theme.wallpaperPath))
            fillMode: Image.PreserveAspectCrop
            asynchronous: true
        }

        // Atmospheric glass wash (when no wallpaper or as subtle readability scrim)
        Rectangle {
            anchors.fill: parent
            gradient: Gradient {
                GradientStop { position: 0.0; color: Theme.wallpaperPath.length > 0 ? "#22000000" : (Theme.isDark ? "#330b2419" : "#22ffffff") }
                GradientStop { position: 0.55; color: Theme.wallpaperPath.length > 0 ? "#18000000" : "#11040d09" }
                GradientStop { position: 1.0; color: Theme.wallpaperPath.length > 0 ? "#bb000000" : "#99020604" }
            }
        }

        // Bottom-left: Large calm lockscreen-style clock & date
        Column {
            anchors.left: parent.left
            anchors.bottom: parent.bottom
            anchors.leftMargin: 52
            anchors.bottomMargin: 44
            spacing: 4

            Text {
                text: shellRoot.timeStr
                color: "#ffffff"
                font.family: Theme.fontDisplay
                font.pixelSize: 96
                font.weight: Font.ExtraLight
                font.letterSpacing: -4
            }
            Text {
                text: shellRoot.dateStr
                color: "#d8ffffff"
                font.family: Theme.fontDisplay
                font.pixelSize: 22
                font.weight: Font.Light
            }
        }

        // Authentic Metro atmospheric backdrop (matches Deck editorial depth when no wallpaper!)
        Rectangle {
            visible: Theme.wallpaperPath.length === 0
            anchors.fill: parent
            color: Theme.isDark ? "#050b09" : "#eaf1ef"
            Rectangle {
                anchors.fill: parent
                color: Theme.accent
                opacity: Theme.isDark ? 0.16 : 0.10
            }
            Rectangle {
                x: parent.width * 0.18; y: 0; width: 180; height: parent.height
                gradient: Gradient {
                    GradientStop { position: 0.0; color: "#14ffffff" }
                    GradientStop { position: 1.0; color: "#00000000" }
                }
            }
            Rectangle {
                x: parent.width * 0.62; y: 0; width: 220; height: parent.height
                gradient: Gradient {
                    GradientStop { position: 0.0; color: "#10ffffff" }
                    GradientStop { position: 1.0; color: "#00000000" }
                }
            }
        }

        // Click empty Desktop canvas to exit hold-to-edit mode cleanly
        MouseArea {
            anchors.fill: parent
            z: 2
            onClicked: desktopOverlay.editMode = false
        }

        // Desktop edit mode (activated ONLY by press-and-hold 380ms on a tile!)
        property bool editMode: false

        // Editorial Metro header (top-left)
        Column {
            x: 52; y: 36
            spacing: 4
            z: 10
            RowLayout {
                spacing: 18
                Text {
                    text: "desktop"
                    color: Theme.fg
                    font.family: Theme.fontDisplay
                    font.pixelSize: 56
                    font.weight: Font.ExtraLight
                    font.letterSpacing: -2.0
                }
                Rectangle {
                    visible: desktopOverlay.editMode
                    width: 82; height: 28
                    color: Theme.accent
                    Text { anchors.centerIn: parent; text: "done"; color: "#ffffff"; font.family: Theme.fontMono; font.pixelSize: 10 }
                    MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: { SoundEngine.play("toggle"); desktopOverlay.editMode = false; } }
                }
            }
            Text {
                text: "home / desktop  ·  " + desktopOverlay.desktopItems.length + " items" + (desktopOverlay.editMode ? "  ·  drag tiles to move or resize" : "  ·  hold tile to edit")
                color: desktopOverlay.editMode ? Theme.accent : Theme.fgMuted
                font.family: Theme.fontMono
                font.pixelSize: 10
            }
        }

        // Clean Metro ~/Desktop folder items grid
        Grid {
            x: 52; y: 142
            columns: 3
            columnSpacing: 10
            rowSpacing: 10
            z: 10
            Repeater {
                model: desktopOverlay.desktopItems.slice(0, 12)
                delegate: Rectangle {
                    width: 210; height: 62
                    color: diMa.containsMouse ? Theme.bgHover : (Theme.isDark ? "#cc111111" : "#ccffffff")
                    border.width: 1
                    border.color: diMa.containsMouse ? Theme.accent : Theme.border
                    Rectangle {
                        anchors.left: parent.left; anchors.top: parent.top; anchors.bottom: parent.bottom
                        width: 3
                        color: modelData.isDir ? Theme.cAmber : (modelData.isDesktop ? Theme.accent : Theme.cSteel)
                    }
                    Column {
                        anchors.verticalCenter: parent.verticalCenter
                        anchors.left: parent.left; anchors.leftMargin: 16
                        anchors.right: parent.right; anchors.rightMargin: 12
                        spacing: 3
                        Text { text: modelData.name; color: Theme.fg; font.family: Theme.fontDisplay; font.pixelSize: 14; font.weight: Font.Light; elide: Text.ElideRight; width: parent.width }
                        Text { text: modelData.isDir ? "folder" : (modelData.isDesktop ? "app shortcut" : "file"); color: Theme.fgMuted; font.family: Theme.fontMono; font.pixelSize: 9 }
                    }
                    MouseArea {
                        id: diMa
                        anchors.fill: parent
                        hoverEnabled: true
                        acceptedButtons: Qt.LeftButton | Qt.RightButton
                        cursorShape: Qt.PointingHandCursor
                        onClicked: (ev) => {
                            if (ev.button === Qt.RightButton) {
                                shellRoot.pinAppToDeck(modelData.name, modelData.rawName);
                            } else {
                                desktopOverlay.openDesktopItem(modelData);
                            }
                        }
                    }
                }
            }
        }

        // Hold-to-Edit Desktop Tiles (press-and-hold 380ms to move/resize; quick click launches!)
        Item {
            anchors.fill: parent
            z: 15
            Repeater {
                model: [
                    { id: "tunnel",  label: "tunnel",  glyph: ">_", color: Theme.tileNeutral },
                    { id: "index",   label: "index",   glyph: "▤",  color: Theme.cAmber },
                    { id: "control", label: "control", glyph: "⚙",  color: "#0089c7" },
                    { id: "deck",    label: "deck",    glyph: "▌▌", color: Theme.accent }
                ]
                delegate: Rectangle {
                    id: deskTile
                    readonly property var pos: desktopOverlay.layoutFor(
                        modelData.id,
                        Math.max(40, desktopOverlay.width - 52 - (4 - index) * 116),
                        Math.max(40, desktopOverlay.height - 156),
                        106, 106
                    )
                    x: pos.x
                    y: pos.y
                    width: pos.w
                    height: pos.h
                    color: Theme.glassMode ? modelData.color : Theme.bgElev
                    border.width: desktopOverlay.editMode ? 2 : 1
                    border.color: desktopOverlay.editMode ? Theme.accent : (dTileMa.containsMouse ? Theme.fg : Theme.borderStrong)

                    Rectangle {
                        visible: Theme.glassMode
                        anchors.fill: parent
                        gradient: Gradient {
                            GradientStop { position: 0.0; color: "#22ffffff" }
                            GradientStop { position: 0.6; color: "#00000000" }
                            GradientStop { position: 1.0; color: "#22000000" }
                        }
                    }

                    Column {
                        anchors.centerIn: parent
                        spacing: 6
                        Text { anchors.horizontalCenter: parent.horizontalCenter; text: modelData.glyph; color: "#ffffff"; font.pixelSize: 24 }
                        Text { anchors.horizontalCenter: parent.horizontalCenter; text: modelData.label; color: "#eeffffff"; font.family: Theme.fontDisplay; font.pixelSize: 12; font.weight: Font.Light }
                    }

                    Timer {
                        id: holdEditTimer
                        interval: 380
                        repeat: false
                        onTriggered: {
                            SoundEngine.play("snap");
                            desktopOverlay.editMode = true;
                        }
                    }

                    // Normal click launches; hold 380ms unlocks drag & resize!
                    MouseArea {
                        id: dTileMa
                        anchors.fill: parent
                        anchors.rightMargin: desktopOverlay.editMode ? 18 : 0
                        anchors.bottomMargin: desktopOverlay.editMode ? 18 : 0
                        hoverEnabled: true
                        cursorShape: desktopOverlay.editMode ? (pressed ? Qt.ClosedHandCursor : Qt.OpenHandCursor) : Qt.PointingHandCursor
                        property real startMouseX: 0
                        property real startMouseY: 0
                        property real origX: 0
                        property real origY: 0
                        property bool dragged: false
                        onPressed: (ev) => {
                            startMouseX = ev.x + deskTile.x;
                            startMouseY = ev.y + deskTile.y;
                            origX = deskTile.x;
                            origY = deskTile.y;
                            dragged = false;
                            if (!desktopOverlay.editMode) holdEditTimer.restart();
                        }
                        onPositionChanged: (ev) => {
                            if (!pressed) return;
                            const gx = ev.x + deskTile.x;
                            const gy = ev.y + deskTile.y;
                            const dx = gx - startMouseX;
                            const dy = gy - startMouseY;
                            if (!desktopOverlay.editMode) {
                                if (Math.abs(dx) > 10 || Math.abs(dy) > 10) holdEditTimer.stop();
                                return;
                            }
                            if (Math.abs(dx) > 4 || Math.abs(dy) > 4) dragged = true;
                            if (dragged) {
                                deskTile.x = Math.max(12, Math.min(desktopOverlay.width - deskTile.width - 12, origX + dx));
                                deskTile.y = Math.max(12, Math.min(desktopOverlay.height - deskTile.height - 12, origY + dy));
                            }
                        }
                        onReleased: {
                            holdEditTimer.stop();
                            if (desktopOverlay.editMode && dragged) {
                                const next = Object.assign({}, desktopOverlay.tileLayout);
                                next[modelData.id] = { x: Math.round(deskTile.x), y: Math.round(deskTile.y), w: Math.round(deskTile.width), h: Math.round(deskTile.height) };
                                desktopOverlay.tileLayout = next;
                                desktopOverlay.saveDesktopLayout();
                            } else if (!desktopOverlay.editMode) {
                                if (modelData.id === "deck") {
                                    SoundEngine.play("toggle");
                                    shellRoot.deskMinimizedActive = false;
                                    shellRoot.viewMode = "deck";
                                } else {
                                    shellRoot.deskMinimizedActive = false;
                                    shellRoot.launchFromTile(modelData.id, deskTile);
                                }
                            }
                        }
                    }

                    // Bottom-right corner resize grip (ONLY visible in hold-activated edit mode!)
                    Rectangle {
                        visible: desktopOverlay.editMode
                        anchors.right: parent.right
                        anchors.bottom: parent.bottom
                        width: 18; height: 18
                        color: rszMa.containsMouse ? Theme.accent : "#cc000000"
                        Text { anchors.centerIn: parent; text: "◢"; color: "#ffffff"; font.pixelSize: 10 }
                        MouseArea {
                            id: rszMa
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.SizeFDiagCursor
                            property real rx0: 0
                            property real ry0: 0
                            property real rw0: 0
                            property real rh0: 0
                            onPressed: (ev) => {
                                rx0 = ev.x + deskTile.x + deskTile.width - 18;
                                ry0 = ev.y + deskTile.y + deskTile.height - 18;
                                rw0 = deskTile.width;
                                rh0 = deskTile.height;
                            }
                            onPositionChanged: (ev) => {
                                if (!pressed) return;
                                const gx = ev.x + deskTile.x + deskTile.width - 18;
                                const gy = ev.y + deskTile.y + deskTile.height - 18;
                                deskTile.width = Math.max(82, Math.min(340, rw0 + (gx - rx0)));
                                deskTile.height = Math.max(82, Math.min(240, rh0 + (gy - ry0)));
                            }
                            onReleased: {
                                const next = Object.assign({}, desktopOverlay.tileLayout);
                                next[modelData.id] = { x: Math.round(deskTile.x), y: Math.round(deskTile.y), w: Math.round(deskTile.width), h: Math.round(deskTile.height) };
                                desktopOverlay.tileLayout = next;
                                desktopOverlay.saveDesktopLayout();
                            }
                        }
                    }
                }
            }
        }
    }

    // =========================================================
    // 9. UNIVERSAL KRUNNER-STYLE SEARCH OVERLAY (works over ANY app!)
    // =========================================================
    GlobalSearch {
        id: globalSearch
        open: shellRoot.searchOpen
        compositor: compositor
        allDesktopApps: typeof DesktopEntries !== "undefined" && DesktopEntries.applications ? DesktopEntries.applications.values : []
        onDismissed: {
            shellRoot.searchOpen = false;
            if (shellRoot.viewMode !== "deck") compositor.restoreLastFocus();
        }
        onLaunchConcourse: (name) => shellRoot.openBuiltinApp(name)
        onLaunchDesktop: (entry) => shellRoot.launchDesktopApp(entry)
        onOpenDeck: {
            shellRoot.deckFromSearch = true;
            shellRoot.searchOpen = false;
            shellRoot.viewMode = "deck";
        }
        onOpenFile: (path) => {
            Quickshell.execDetached([
                "sh", "-c",
                "exec \"$1\" index \"$(dirname \"$2\")\"",
                "--", shellRoot.appLauncher, path
            ]);
            shellRoot.viewMode = "desktop";
        }
    }

    // =========================================================
    // 10. METRO BOTTOM TASKBAR + FLYOUTS + TOASTS + OSD
    // (Hidden in Deck; pull from bottom edge or press Meta+B!)
    // =========================================================
    Taskbar {
        id: taskbar
        compositor: compositor
        isDeckView: shellRoot.viewMode === "deck"
        notifications: shellRoot.notifications
        allDesktopApps: typeof DesktopEntries !== "undefined" && DesktopEntries.applications ? DesktopEntries.applications.values : []
        onLaunchConcourse: (name) => shellRoot.openBuiltinApp(name)
        onLaunchDesktop: (entry) => shellRoot.launchDesktopApp(entry)
        onOpenDeck: shellRoot.viewMode = "deck"
        onShowDesktop: shellRoot.showDesktop()
        onDismissNotification: (idx) => {
            const copy = shellRoot.notifications.slice();
            copy.splice(idx, 1);
            shellRoot.notifications = copy;
        }
        onClearNotifications: shellRoot.notifications = []
    }

    // =========================================================
    // 11. REAL TILE-TO-APP LAUNCH SPLASH (parallel launch + smooth fade!)
    // =========================================================
    // =========================================================
    // 11. REAL TILE-TO-APP BOX-MORPH LAUNCH SPLASH
    // Expands literally from the clicked tile's (x, y, w, h) rect
    // to fullscreen while the real app launches in parallel!
    // =========================================================
    PanelWindow {
        id: splashOverlay
        visible: shellRoot.splashActive || splashCard.opacity > 0.01
        anchors {
            top: true
            bottom: true
            left: true
            right: true
        }
        color: "transparent"
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.exclusionMode: ExclusionMode.Ignore
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

        readonly property real targetX: shellRoot.splashHalfRight ? Math.round(width / 2) : 0
        readonly property real targetW: shellRoot.splashHalfRight ? Math.round(width / 2) : width
        readonly property real startX: shellRoot.splashHasRect ? shellRoot.splashStartX : Math.round((width - 220) / 2)
        readonly property real startY: shellRoot.splashHasRect ? shellRoot.splashStartY : Math.round((height - 220) / 2)
        readonly property real startW: shellRoot.splashHasRect ? shellRoot.splashStartW : 220
        readonly property real startH: shellRoot.splashHasRect ? shellRoot.splashStartH : 220

        Rectangle {
            id: splashCard
            x: shellRoot.splashExpanded ? splashOverlay.targetX : splashOverlay.startX
            y: shellRoot.splashExpanded ? 0 : splashOverlay.startY
            width: shellRoot.splashExpanded ? splashOverlay.targetW : splashOverlay.startW
            height: shellRoot.splashExpanded ? splashOverlay.height : splashOverlay.startH
            color: shellRoot.splashColor
            opacity: shellRoot.splashActive ? 1.0 : 0.0
            scale: shellRoot.splashActive ? 1.0 : 1.04
            Behavior on x { NumberAnimation { duration: Theme.reduceMotion ? 0 : 280; easing.type: Easing.OutExpo } }
            Behavior on y { NumberAnimation { duration: Theme.reduceMotion ? 0 : 280; easing.type: Easing.OutExpo } }
            Behavior on width { NumberAnimation { duration: Theme.reduceMotion ? 0 : 280; easing.type: Easing.OutExpo } }
            Behavior on height { NumberAnimation { duration: Theme.reduceMotion ? 0 : 280; easing.type: Easing.OutExpo } }
            Behavior on scale { NumberAnimation { duration: Theme.reduceMotion ? 0 : 220; easing.type: Easing.OutCubic } }
            Behavior on opacity { NumberAnimation { duration: Theme.reduceMotion ? 0 : 220; easing.type: Easing.OutCubic } }

            Column {
                anchors.centerIn: parent
                spacing: 16
                opacity: shellRoot.splashExpanded ? 1.0 : 0.55
                scale: shellRoot.splashExpanded ? 1.0 : 0.65
                Behavior on opacity { NumberAnimation { duration: Theme.reduceMotion ? 0 : 220; easing.type: Easing.OutCubic } }
                Behavior on scale { NumberAnimation { duration: Theme.reduceMotion ? 0 : 260; easing.type: Easing.OutExpo } }
                Text {
                    anchors.horizontalCenter: parent.horizontalCenter
                    text: shellRoot.splashGlyph
                    color: "#ffffff"
                    font.family: Theme.fontDisplay
                    font.pixelSize: 96
                    font.weight: Font.ExtraLight
                }
                Text {
                    anchors.horizontalCenter: parent.horizontalCenter
                    text: shellRoot.splashTitle
                    color: "#eeffffff"
                    font.family: Theme.fontDisplay
                    font.pixelSize: 42
                    font.weight: Font.ExtraLight
                    font.letterSpacing: -1.5
                }
            }
        }
    }
}
