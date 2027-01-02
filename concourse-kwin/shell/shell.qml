import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Services.Notifications
import Quickshell.Services.Polkit
import "./components"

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
    property bool cheatSheetOpen: false
    property bool deckFromSearch: false
    property bool deskMinimizedActive: false
    property bool appMenuOpen: false     // universal search overlay (click "welcome"!)
    property bool powerMenuOpen: false  // bottom-right "shutdown ↗" menu
    property int typedChars: 0          // typewriter animation length on avatar hover

    property string appFilter: ""
    property string searchQuery: ""
    property string localUser: Quickshell.env("USER") || "void"
    property var notifications: []

    property string _prevViewMode: "desktop"
    onViewModeChanged: {
        desktopOverlay._deskOverscroll = 0;
        if (viewMode !== "deck") {
            _prevViewMode = viewMode;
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
    property bool splashIconShown: false
    property bool splashTitleShown: false
    property bool splashHalfRight: false
    property real splashStartX: 0
    property real splashStartY: 0
    property real splashStartW: 160
    property real splashStartH: 160
    property bool splashHasRect: false
    property string splashTitle: ""
    property string splashGlyph: ""
    property string splashIconSource: ""
    property color splashColor: Theme.accent
    property var _preLaunchIds: []
    property bool _splashMinElapsed: false

    Timer {
        id: splashExpandTimer
        interval: Theme.reduceMotion ? 0 : Motion.appGrowDelayMs
        repeat: false
        onTriggered: {
            shellRoot.splashExpanded = true;
            splashIconDelayTimer.restart();
        }
    }

    Timer {
        id: splashIconDelayTimer
        interval: Theme.reduceMotion ? 0 : 120
        repeat: false
        onTriggered: {
            shellRoot.splashIconShown = true;
            splashTitleDelayTimer.restart();
        }
    }

    Timer {
        id: splashTitleDelayTimer
        interval: Theme.reduceMotion ? 0 : Motion.splashSlideStaggerMs
        repeat: false
        onTriggered: shellRoot.splashTitleShown = true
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
        splashIconDelayTimer.stop();
        splashTitleDelayTimer.stop();
        splashMinTimer.stop();
        splashMaxTimer.stop();
        splashActive = false;
        splashExpanded = false;
        splashIconShown = false;
        splashTitleShown = false;
        splashHalfRight = false;
        splashHasRect = false;
        splashIconSource = "";
        _preLaunchIds = [];
    }

    function _beginSplash(title, glyph, col, halfRight, srcRect, iconSource) {
        if (splashDurationMs <= 0 || Theme.reduceMotion) {
            SoundEngine.play("press");
            viewMode = "desktop";
            return;
        }
        splashHalfRight = Boolean(halfRight);
        splashTitle = String(title || "app").toLowerCase();
        splashGlyph = String(glyph || "▌▌");
        splashIconSource = iconSource ? String(iconSource) : "";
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
        splashIconShown = false;
        splashTitleShown = false;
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
        const iconSrc = (entry.icon && typeof Quickshell.iconPath === "function") ? (Quickshell.iconPath(entry.icon, true) || "") : "";
        _beginSplash(nm, glyph, Theme.accent, halfRight, srcRect, iconSrc);
        compositor.launchDesktopEntry(entry);
    }

    readonly property int contentTopMargin: 0
    readonly property bool barVisible: false
    readonly property string greetingText: {
        const h = new Date().getHours();
        const total = compositor.openWindows.length;
        if (total >= 2) return total + " running";
        if (h < 12) return "good morning";
        if (h < 18) return "welcome";
        return "good evening";
    }
    readonly property string activeApp: ""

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

    function openBuiltinApp(name, _targetSide) {
        launchStandalone(name);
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
        if (compositor.hasNiri) {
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
                    if (typeof s.deck_style === "string" && Theme.deckStyle !== s.deck_style) Theme.deckStyle = s.deck_style;
                    if (typeof s.deck_layout === "string" && Theme.deckLayout !== s.deck_layout) Theme.deckLayout = s.deck_layout;
                    if (typeof s.clock_24h === "boolean" && Theme.clock24h !== s.clock_24h) Theme.clock24h = s.clock_24h;
                    if (typeof s.clock_show_seconds === "boolean" && Theme.clockShowSeconds !== s.clock_show_seconds) Theme.clockShowSeconds = s.clock_show_seconds;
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
    // Native Wayland IdleMonitor (ext-idle-notify-v1) — zero polling, respects video inhibitors!
    property string lockTimeoutStr: "15m"
    property string sleepTimeoutStr: "30m"

    function _parseTimeoutSec(s) {
        const t = String(s || "").trim().toLowerCase();
        if (!t || t === "never" || t === "off" || t === "0") return 0;
        const m = t.match(/^(\d+)\s*(m|min|s|h)?$/);
        if (!m) return 0;
        const n = parseInt(m[1], 10);
        const unit = m[2] || "m";
        if (unit === "s") return n;
        if (unit === "h") return n * 3600;
        return n * 60;
    }

    IdleMonitor {
        id: lockIdleMonitor
        timeout: Math.max(10, shellRoot._parseTimeoutSec(shellRoot.lockTimeoutStr))
        enabled: shellRoot._parseTimeoutSec(shellRoot.lockTimeoutStr) > 0
        respectInhibitors: true
        onIsIdleChanged: {
            if (isIdle) shellRoot.lockSession();
        }
    }

    IdleMonitor {
        id: sleepIdleMonitor
        timeout: Math.max(10, shellRoot._parseTimeoutSec(shellRoot.sleepTimeoutStr))
        enabled: shellRoot._parseTimeoutSec(shellRoot.sleepTimeoutStr) > 0
        respectInhibitors: true
        onIsIdleChanged: {
            if (isIdle) {
                Quickshell.execDetached(["sh", "-c", "loginctl lock-session >/dev/null 2>&1 || true; systemctl suspend"]);
            }
        }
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
        SoundEngine.play("tick");
    }
    function movePinnedTile(idx, delta) {
        const j = idx + delta;
        if (idx < 0 || j < 0 || idx >= pinnedTiles.length || j >= pinnedTiles.length) return;
        const next = pinnedTiles.slice();
        const tmp = next[idx];
        next[idx] = next[j];
        next[j] = tmp;
        pinnedTiles = next;
        _savePins();
        SoundEngine.play("tick");
    }
    function cyclePinnedColor(idx) {
        const palette = [Theme.cEmerald, Theme.cCobalt, Theme.cAmber, Theme.cViolet, Theme.cMagenta, Theme.cTeal, Theme.cCyan, Theme.cCrimson];
        const next = pinnedTiles.slice();
        if (!next[idx]) return;
        const cur = String(next[idx].color || "");
        const ci = palette.findIndex(c => String(c).toLowerCase() === cur.toLowerCase());
        next[idx] = Object.assign({}, next[idx], { color: String(palette[(ci + 1) % palette.length]) });
        pinnedTiles = next;
        _savePins();
        SoundEngine.play("tick");
    }
    function addCustomWidget(name, appId, size) {
        const clean = (name || "app").toString().toLowerCase().replace(/\s*—\s*concourse$/i, "");
        if (pinnedTiles.some(p => p.appId === appId && p.name === clean)) {
            pushNotif("already on deck", clean);
            return;
        }
        const palette = [Theme.cEmerald, Theme.cCobalt, Theme.cAmber, Theme.cViolet, Theme.cMagenta, Theme.cTeal, Theme.cCyan];
        const col = String(palette[pinnedTiles.length % palette.length]);
        const next = pinnedTiles.slice();
        next.push({ name: clean, appId: (appId || clean).toString(), size: size || "2x1", color: col });
        pinnedTiles = next;
        _savePins();
        SoundEngine.play("snap");
        pushNotif("widget added to deck", clean);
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
            const fmt = Theme.clock24h
                ? (Theme.clockShowSeconds ? "HH:mm:ss" : "HH:mm")
                : (Theme.clockShowSeconds ? "h:mm:ss ap" : "h:mm ap");
            shellRoot.timeStr = Qt.formatDateTime(now, fmt);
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
                    font.pixelSize: 20
                    font.weight: Font.ExtraLight
                }
                Text {
                    Layout.fillWidth: true
                    wrapMode: Text.Wrap
                    text: polkitAgent.flow ? (polkitAgent.flow.message || polkitAgent.flow.actionId || "") : ""
                    color: Theme.fgMuted
                    font.family: Theme.fontDisplay
                    font.pixelSize: 14
                }
                Text {
                    visible: polkitAgent.flow && polkitAgent.flow.supplementaryMessage && polkitAgent.flow.supplementaryMessage.length > 0
                    Layout.fillWidth: true
                    wrapMode: Text.Wrap
                    text: polkitAgent.flow ? polkitAgent.flow.supplementaryMessage : ""
                    color: (polkitAgent.flow && polkitAgent.flow.supplementaryIsError) ? Theme.cCrimson : Theme.accentText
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
        function openDialog(reqId: string, payloadJson: string): void {
            shellDialogHost.openRequest(reqId, payloadJson);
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
        function toggleCheatSheet(): void {
            SoundEngine.play("toggle");
            shellRoot.cheatSheetOpen = !shellRoot.cheatSheetOpen;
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
                        font.pixelSize: 14
                        font.weight: Font.Normal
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
                    font.pixelSize: 12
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
                        Rectangle { width: 6; height: 12; color: shellRoot.deckOpen ? Theme.accentText : Theme.fgMuted }
                    }

                    Text {
                        text: "concourse"
                        color: shellRoot.deckOpen ? Theme.accentText : Theme.fgMuted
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
                            font.pixelSize: 12
                            font.weight: Font.Normal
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
                    font.pixelSize: 12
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
                        { id: "tasks", label: "tasks (" + (compositor.openWindows.length) + ")" },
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
                    font.weight: Font.Normal
                }
            }
        }
    }

    // =========================================================
    // 2. DECK (live-toggleable: classic 4-col grid <-> panorama 5-row strip)
    // =========================================================
    DeckView {
        id: deckView
        compositor: compositor
        sysMon: sysMon
        pinnedTiles: shellRoot.pinnedTiles
        allDesktopApps: typeof DesktopEntries !== "undefined" && DesktopEntries.applications ? DesktopEntries.applications.values : []
        notifications: shellRoot.notifications
        open: shellRoot.deckOpen && Theme.isPanoramaDeck
        fromSearch: shellRoot.deckFromSearch
        prevView: shellRoot._prevViewMode
        weekdayStr: shellRoot.weekdayStr
        dateStr: shellRoot.dateStr
        timeStr: shellRoot.timeStr
        topMargin: shellRoot.contentTopMargin
        splashExpanded: shellRoot.splashExpanded
        onGoDesktop: shellRoot.showDesktop()
        onGoAllApps: {
            shellRoot.deckFromSearch = false;
            SoundEngine.play("plane");
            shellRoot.viewMode = "apps";
        }
        onOpenSearch: {
            shellRoot.deckFromSearch = true;
            SoundEngine.play("toggle");
            shellRoot.searchOpen = true;
        }
        onDismissNotification: (idx) => {
            const copy = shellRoot.notifications.slice();
            copy.splice(idx, 1);
            shellRoot.notifications = copy;
        }
        onLaunchBuiltin: (name) => shellRoot.launchStandalone(name, false, deckView._lastTileRect)
        onLaunchPinned: (tile) => shellRoot.launchPinnedTile(tile)
        onCyclePinnedSize: (idx, curSize) => shellRoot.cyclePinnedSize(idx, curSize)
        onMovePinned: (idx, delta) => shellRoot.movePinnedTile(idx, delta)
        onCyclePinnedColor: (idx) => shellRoot.cyclePinnedColor(idx)
        onRemovePinned: (idx) => shellRoot.unpinTile(idx)
        onResumeWindow: (winId) => {
            SoundEngine.play("snap");
            shellRoot.viewMode = "desktop";
            compositor.focusAndMaximize(winId);
        }
        onOpenRecentFile: (filePath) => {
            Quickshell.execDetached(["python3", (Quickshell.env("CONCOURSE_SHELL") || Quickshell.shellDir) + "/../bin/concourse-open.py", filePath]);
            shellRoot.viewMode = "desktop";
        }
    }

    DeckClassicView {
        id: deckClassicView
        compositor: compositor
        sysMon: sysMon
        pinnedTiles: shellRoot.pinnedTiles
        allDesktopApps: typeof DesktopEntries !== "undefined" && DesktopEntries.applications ? DesktopEntries.applications.values : []
        notifications: shellRoot.notifications
        open: shellRoot.deckOpen && !Theme.isPanoramaDeck
        fromSearch: shellRoot.deckFromSearch
        prevView: shellRoot._prevViewMode
        weekdayStr: shellRoot.weekdayStr
        dateStr: shellRoot.dateStr
        timeStr: shellRoot.timeStr
        topMargin: shellRoot.contentTopMargin
        splashExpanded: shellRoot.splashExpanded
        onGoDesktop: shellRoot.showDesktop()
        onGoAllApps: {
            shellRoot.deckFromSearch = false;
            SoundEngine.play("plane");
            shellRoot.viewMode = "apps";
        }
        onOpenSearch: {
            shellRoot.deckFromSearch = true;
            SoundEngine.play("toggle");
            shellRoot.searchOpen = true;
        }
        onDismissNotification: (idx) => {
            const copy = shellRoot.notifications.slice();
            copy.splice(idx, 1);
            shellRoot.notifications = copy;
        }
        onLaunchBuiltin: (name) => shellRoot.openBuiltinApp(name)
        onLaunchPinned: (tile) => shellRoot.launchPinnedTile(tile)
        onCyclePinnedSize: (idx, curSize) => shellRoot.cyclePinnedSize(idx, curSize)
        onMovePinned: (idx, delta) => shellRoot.movePinnedTile(idx, delta)
        onCyclePinnedColor: (idx) => shellRoot.cyclePinnedColor(idx)
        onRemovePinned: (idx) => shellRoot.unpinTile(idx)
        onResumeWindow: (winId) => {
            SoundEngine.play("snap");
            shellRoot.viewMode = "desktop";
            compositor.focusAndMaximize(winId);
        }
        onOpenRecentFile: (filePath) => {
            Quickshell.execDetached(["python3", (Quickshell.env("CONCOURSE_SHELL") || Quickshell.shellDir) + "/../bin/concourse-open.py", filePath]);
            shellRoot.viewMode = "desktop";
        }
    }

    // =========================================================
    // 3. SPATIAL TASK SWITCHER (Alt+Tab)
    // =========================================================
    TaskSwitcher {
        id: taskSwitcher
        compositor: compositor
        runningBuiltinApps: []
        open: shellRoot.tasksOpen
        onOpenBuiltin: (name) => shellRoot.openBuiltinApp(name)
        onCloseBuiltin: (_name) => {}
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
    // 4. ALL APPS (deduped, real icons, top 5, categories, right-click menu)
    // =========================================================
    AllAppsView {
        id: allAppsView
        open: shellRoot.appsOpen
        compositor: compositor
        allDesktopApps: typeof DesktopEntries !== "undefined" && DesktopEntries.applications ? DesktopEntries.applications.values : []
        pinnedTiles: shellRoot.pinnedTiles
        topMargin: shellRoot.contentTopMargin
        onGoDeck: {
            shellRoot.deckFromSearch = false;
            SoundEngine.play("plane");
            shellRoot.viewMode = "deck";
        }
        onLaunchBuiltin: (name) => shellRoot.openBuiltinApp(name)
        onLaunchDesktop: (entry) => shellRoot.launchDesktopApp(entry)
        onPinToDeck: (name, appId) => shellRoot.pinAppToDeck(name, appId)
        onAddWidget: (name, appId, size) => shellRoot.addCustomWidget(name, appId, size)
        onPinToTaskbar: (name) => {
            if (typeof taskbar !== "undefined" && taskbar.togglePin) {
                taskbar.togglePin(name);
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
                Text { text: shellRoot.dateStr; color: "#999999"; font.family: Theme.fontMono; font.pixelSize: 12; wrapMode: Text.WordWrap; width: 82 }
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
                        Text { anchors.horizontalCenter: parent.horizontalCenter; text: modelData.label; color: "#e6e6e6"; font.family: Theme.fontMono; font.pixelSize: 12 }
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
                    Text { anchors.centerIn: parent; text: shellRoot.localUser.charAt(0).toUpperCase(); color: "#ffffff"; font.family: Theme.fontDisplay; font.pixelSize: 20; font.weight: Font.Light }
                }
                Column {
                    Layout.fillWidth: true
                    Text { text: shellRoot.localUser; color: Theme.fg; font.family: Theme.fontDisplay; font.pixelSize: 20; font.weight: Font.Light }
                    Text { text: "concourse session"; color: Theme.fgMuted; font.family: Theme.fontMono; font.pixelSize: 12 }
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
                Text { text: "notifications (" + shellRoot.notifications.length + ")"; color: Theme.fgMuted; font.family: Theme.fontMono; font.pixelSize: 12 }
                Item { Layout.fillWidth: true }
                Text {
                    text: "test"
                    color: Theme.accentText; font.family: Theme.fontMono; font.pixelSize: 12
                    MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: shellRoot.pushNotif("test alert", "concourse notification chime") }
                }
                Text {
                    visible: shellRoot.notifications.length > 0
                    text: "clear"
                    color: Theme.fgDim; font.family: Theme.fontMono; font.pixelSize: 12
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
                            Text { text: modelData.title; color: Theme.fg; font.pixelSize: 12; font.weight: Font.Normal; Layout.fillWidth: true; elide: Text.ElideRight }
                            Text { text: modelData.time; color: Theme.fgDim; font.family: Theme.fontMono; font.pixelSize: 12 }
                        }
                        Text { text: modelData.body; color: Theme.fgMuted; font.pixelSize: 12; elide: Text.ElideRight; width: parent.width }
                    }
                }
            }

            Rectangle { Layout.fillWidth: true; height: 1; color: Theme.border }

            // Power Options
            Text { text: "power & session"; color: Theme.fgMuted; font.family: Theme.fontMono; font.pixelSize: 12 }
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
                        Text { anchors.centerIn: parent; text: modelData.label; color: pwMa.containsMouse ? "#ffffff" : Theme.fg; font.family: Theme.fontMono; font.pixelSize: 12 }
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
        visible: true
        anchors {
            top: true
            bottom: true
            left: true
            right: true
        }
        margins.top: shellRoot.contentTopMargin
        color: Theme.isDark ? "#050a08" : "#e8efed"
        WlrLayershell.layer: WlrLayer.Bottom
        WlrLayershell.keyboardFocus: (shellRoot.desktopOpen && compositor.openWindows.filter(w => !w.minimized).length === 0) ? WlrKeyboardFocus.OnDemand : WlrKeyboardFocus.None
        property int kbIdx: -1
        readonly property var deskTileDefs: ["tunnel", "index", "control", "deck"]
        readonly property int deskItemCount: Math.min(12, desktopOverlay.desktopItems.length)
        readonly property int kbTotal: deskItemCount + deskTileDefs.length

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
                    if (desktopOverlay._deskOverscroll >= 5) {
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
                font.pixelSize: 20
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

        // Click empty Desktop canvas to exit hold-to-edit mode & close power menu cleanly
        MouseArea {
            anchors.fill: parent
            z: 2
            onClicked: {
                desktopOverlay.editMode = false;
                shellRoot.powerMenuOpen = false;
            }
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
                    font.pixelSize: 64
                    font.weight: Font.ExtraLight
                    font.letterSpacing: -2.0
                }
                Rectangle {
                    visible: desktopOverlay.editMode
                    width: 82; height: 28
                    color: Theme.accentText
                    Text { anchors.centerIn: parent; text: "done"; color: "#ffffff"; font.family: Theme.fontMono; font.pixelSize: 12 }
                    MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: { SoundEngine.play("toggle"); desktopOverlay.editMode = false; } }
                }
            }
            Text {
                text: "home / desktop  ·  " + desktopOverlay.desktopItems.length + " items" + (desktopOverlay.editMode ? "  ·  drag tiles to move or resize" : "  ·  hold tile to edit")
                color: desktopOverlay.editMode ? Theme.accentText : Theme.fgMuted
                font.family: Theme.fontMono
                font.pixelSize: 12
            }
        }

        FocusScope {
            anchors.fill: parent
            focus: shellRoot.desktopOpen
            Keys.onEscapePressed: {
                if (shellRoot.powerMenuOpen) shellRoot.powerMenuOpen = false;
                else if (desktopOverlay.kbIdx >= 0) desktopOverlay.kbIdx = -1;
                else {
                    shellRoot.deckFromSearch = false;
                    SoundEngine.play("plane");
                    shellRoot.viewMode = "deck";
                }
            }
            Keys.onPressed: (ev) => {
                const total = desktopOverlay.kbTotal;
                if (total <= 0) return;
                if (ev.key === Qt.Key_Right || ev.key === Qt.Key_Down) {
                    desktopOverlay.kbIdx = (desktopOverlay.kbIdx + 1) % total;
                    ev.accepted = true;
                } else if (ev.key === Qt.Key_Left || ev.key === Qt.Key_Up) {
                    desktopOverlay.kbIdx = desktopOverlay.kbIdx <= 0 ? total - 1 : desktopOverlay.kbIdx - 1;
                    ev.accepted = true;
                } else if ((ev.key === Qt.Key_Return || ev.key === Qt.Key_Enter || ev.key === Qt.Key_Space) && desktopOverlay.kbIdx >= 0) {
                    const ic = desktopOverlay.deskItemCount;
                    if (desktopOverlay.kbIdx < ic) {
                        desktopOverlay.openDesktopItem(desktopOverlay.desktopItems[desktopOverlay.kbIdx]);
                    } else {
                        const tid = desktopOverlay.deskTileDefs[desktopOverlay.kbIdx - ic];
                        if (tid === "deck") { shellRoot.deckFromSearch = false; shellRoot.viewMode = "deck"; }
                        else if (tid) shellRoot.openBuiltinApp(tid);
                    }
                    ev.accepted = true;
                }
            }
        }

        // Dismiss power menu when clicking anywhere outside it
        MouseArea {
            visible: shellRoot.powerMenuOpen
            anchors.fill: parent
            z: 25
            onClicked: shellRoot.powerMenuOpen = false
        }

        // Top-right Power & Session button + dropdown menu on Desktop
        Item {
            id: deskPowerWrap
            anchors.top: parent.top
            anchors.right: parent.right
            anchors.topMargin: 44
            anchors.rightMargin: 52
            width: deskPowerBtn.width
            height: deskPowerBtn.height
            z: 30
            readonly property color accentFg: (0.299 * Theme.accent.r + 0.587 * Theme.accent.g + 0.114 * Theme.accent.b) > 0.52 ? "#000000" : "#ffffff"

            Rectangle {
                id: deskPowerBtn
                width: deskPowerRow.implicitWidth + 24
                height: 36
                color: (deskPowerBtnMa.containsMouse || shellRoot.powerMenuOpen) ? Theme.accent : (Theme.isDark ? "#cc141414" : "#cce8e8e8")
                border.width: 1
                border.color: (deskPowerBtnMa.containsMouse || shellRoot.powerMenuOpen) ? Theme.accent : Theme.borderStrong

                Row {
                    id: deskPowerRow
                    anchors.centerIn: parent
                    spacing: 8
                    Text {
                        text: "⏻"
                        color: (deskPowerBtnMa.containsMouse || shellRoot.powerMenuOpen) ? deskPowerWrap.accentFg : Theme.fg
                        font.family: Theme.fontDisplay
                        font.pixelSize: 14
                        font.weight: Font.Normal
                        anchors.verticalCenter: parent.verticalCenter
                    }
                    Text {
                        text: shellRoot.localUser
                        color: (deskPowerBtnMa.containsMouse || shellRoot.powerMenuOpen) ? deskPowerWrap.accentFg : Theme.fg
                        font.family: Theme.fontMono
                        font.pixelSize: 12
                        anchors.verticalCenter: parent.verticalCenter
                    }
                    Text {
                        text: shellRoot.powerMenuOpen ? "▴" : "▾"
                        color: (deskPowerBtnMa.containsMouse || shellRoot.powerMenuOpen) ? deskPowerWrap.accentFg : Theme.fgMuted
                        font.family: Theme.fontMono
                        font.pixelSize: 12
                        anchors.verticalCenter: parent.verticalCenter
                    }
                }

                MouseArea {
                    id: deskPowerBtnMa
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        SoundEngine.play("toggle");
                        shellRoot.powerMenuOpen = !shellRoot.powerMenuOpen;
                    }
                }
            }

            Rectangle {
                id: deskPowerDropdown
                visible: shellRoot.powerMenuOpen
                anchors.top: deskPowerBtn.bottom
                anchors.topMargin: 4
                anchors.right: deskPowerBtn.right
                width: 210
                height: deskPowerCol.implicitHeight + 16
                color: Theme.isDark ? "#f2111111" : "#f2f0f0f0"
                border.width: 1
                border.color: Theme.borderStrong

                Column {
                    id: deskPowerCol
                    anchors.fill: parent
                    anchors.margins: 8
                    spacing: 4

                    Text {
                        text: "power & session"
                        color: Theme.fgMuted
                        font.family: Theme.fontMono
                        font.pixelSize: 12
                        leftPadding: 6
                        bottomPadding: 4
                    }

                    Repeater {
                        model: [
                            { id: "lock",     label: "lock desktop", cmd: "" },
                            { id: "sleep",    label: "sleep",        cmd: "sh -c 'loginctl lock-session >/dev/null 2>&1 || true; systemctl suspend'" },
                            { id: "logout",   label: "log out",      cmd: "qdbus-qt6 org.kde.KWin /Session org.kde.KWin.Session.quit >/dev/null 2>&1 || pkill -TERM -x kwin_wayland" },
                            { id: "restart",  label: "restart",      cmd: "systemctl reboot" },
                            { id: "shutdown", label: "shut down",    cmd: "systemctl poweroff" }
                        ]
                        delegate: Rectangle {
                            width: deskPowerCol.width
                            height: 34
                            color: dpwMa.containsMouse ? (modelData.id === "shutdown" ? Theme.cCrimson : Theme.accent) : Theme.tileNeutral
                            border.width: 1
                            border.color: dpwMa.containsMouse ? (modelData.id === "shutdown" ? Theme.cCrimson : Theme.accent) : Theme.border

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                anchors.left: parent.left
                                anchors.leftMargin: 12
                                text: modelData.label
                                color: dpwMa.containsMouse ? (modelData.id === "shutdown" ? "#ffffff" : deskPowerWrap.accentFg) : Theme.fg
                                font.family: Theme.fontDisplay
                                font.pixelSize: 13
                                font.weight: Font.Normal
                            }

                            MouseArea {
                                id: dpwMa
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    shellRoot.powerMenuOpen = false;
                                    if (modelData.id === "lock") {
                                        shellRoot.lockSession();
                                    } else {
                                        SoundEngine.play("shutdown");
                                        Quickshell.execDetached(["sh", "-c", modelData.cmd]);
                                    }
                                }
                            }
                        }
                    }
                }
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
                    readonly property bool isKbFocused: desktopOverlay.kbIdx === index
                    width: 210; height: 62
                    color: (diMa.containsMouse || isKbFocused) ? Theme.bgHover : (Theme.isDark ? "#cc111111" : "#ccffffff")
                    border.width: isKbFocused ? 2 : 1
                    border.color: isKbFocused ? "#ffffff" : (diMa.containsMouse ? Theme.accent : Theme.border)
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
                        Text { text: modelData.isDir ? "folder" : (modelData.isDesktop ? "app shortcut" : "file"); color: Theme.fgMuted; font.family: Theme.fontMono; font.pixelSize: 12 }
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
                    readonly property bool isKbFocused: desktopOverlay.kbIdx === (desktopOverlay.deskItemCount + index)
                    color: Theme.glassMode ? modelData.color : Theme.bgElev
                    border.width: (desktopOverlay.editMode || isKbFocused) ? 2 : 1
                    border.color: isKbFocused ? "#ffffff" : (desktopOverlay.editMode ? Theme.accent : (dTileMa.containsMouse ? Theme.fg : Theme.borderStrong))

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
                        Text { anchors.horizontalCenter: parent.horizontalCenter; text: modelData.glyph; color: "#ffffff"; font.pixelSize: 20 }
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
                        Text { anchors.centerIn: parent; text: "◢"; color: "#ffffff"; font.pixelSize: 12 }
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

    // Keyboard shortcut cheat sheet overlay (Super+/)
    CheatSheet {
        id: cheatSheet
        open: shellRoot.cheatSheetOpen
        onDismissed: {
            shellRoot.cheatSheetOpen = false;
            if (shellRoot.viewMode !== "deck") compositor.restoreLastFocus();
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

    // Flat Metro cover for noisy third-party splash/updater windows (Discord updater, Steam loading)
    LauncherCover {
        id: launcherCover
        compositor: compositor
    }

    // Native Wayland layer-shell global dialog host (serves 1st-party & 3rd-party apps via IPC)
    ShellDialogHost {
        id: shellDialogHost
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
            Behavior on x { NumberAnimation { duration: Theme.reduceMotion ? 0 : Motion.appGrowMs; easing.type: Easing.BezierSpline; easing.bezierCurve: Motion.appGrowCurve } }
            Behavior on y { NumberAnimation { duration: Theme.reduceMotion ? 0 : Motion.appGrowMs; easing.type: Easing.BezierSpline; easing.bezierCurve: Motion.appGrowCurve } }
            Behavior on width { NumberAnimation { duration: Theme.reduceMotion ? 0 : Motion.appGrowMs; easing.type: Easing.BezierSpline; easing.bezierCurve: Motion.appGrowCurve } }
            Behavior on height { NumberAnimation { duration: Theme.reduceMotion ? 0 : Motion.appGrowMs; easing.type: Easing.BezierSpline; easing.bezierCurve: Motion.appGrowCurve } }
            Behavior on scale { NumberAnimation { duration: Theme.reduceMotion ? 0 : 220; easing.type: Easing.OutCubic } }
            Behavior on opacity { NumberAnimation { duration: Theme.reduceMotion ? 0 : 220; easing.type: Easing.OutCubic } }

            Column {
                anchors.centerIn: parent
                spacing: 16

                Item {
                    anchors.horizontalCenter: parent.horizontalCenter
                    width: 96
                    height: 96
                    opacity: shellRoot.splashIconShown ? 1.0 : 0.0
                    transform: Translate {
                        x: shellRoot.splashIconShown ? 0 : Motion.splashSlideOffsetPx
                        Behavior on x { NumberAnimation { duration: Theme.reduceMotion ? 0 : Motion.splashSlideMs; easing.type: Easing.BezierSpline; easing.bezierCurve: Motion.settleCurve } }
                    }
                    Behavior on opacity { NumberAnimation { duration: Theme.reduceMotion ? 0 : Motion.splashSlideMs; easing.type: Easing.BezierSpline; easing.bezierCurve: Motion.settleCurve } }

                    Image {
                        id: splashIconImg
                        anchors.fill: parent
                        source: shellRoot.splashIconSource
                        fillMode: Image.PreserveAspectFit
                        visible: shellRoot.splashIconSource.length > 0 && status === Image.Ready
                    }
                    Text {
                        anchors.centerIn: parent
                        visible: !splashIconImg.visible
                        text: shellRoot.splashGlyph
                        color: "#ffffff"
                        font.family: Theme.fontDisplay
                        font.pixelSize: 96
                        font.weight: Font.ExtraLight
                    }
                }

                Text {
                    anchors.horizontalCenter: parent.horizontalCenter
                    text: shellRoot.splashTitle
                    color: "#eeffffff"
                    font.family: Theme.fontDisplay
                    font.pixelSize: 28
                    font.weight: Font.ExtraLight
                    font.letterSpacing: -1.5
                    opacity: shellRoot.splashTitleShown ? 1.0 : 0.0
                    transform: Translate {
                        x: shellRoot.splashTitleShown ? 0 : Motion.splashSlideOffsetPx
                        Behavior on x { NumberAnimation { duration: Theme.reduceMotion ? 0 : Motion.splashSlideMs; easing.type: Easing.BezierSpline; easing.bezierCurve: Motion.settleCurve } }
                    }
                    Behavior on opacity { NumberAnimation { duration: Theme.reduceMotion ? 0 : Motion.splashSlideMs; easing.type: Easing.BezierSpline; easing.bezierCurve: Motion.settleCurve } }
                }
            }
        }
    }
}
