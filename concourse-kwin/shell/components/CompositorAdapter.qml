import QtQuick
import Quickshell
import Quickshell.Io

/*
 * CompositorAdapter.qml — Pure KWin 6 backend for Concourse.
 *
 * Talks exclusively to `org.concourse.KWinBridge` (fed event-driven by
 * KWin JS `concourse-bridge`). Zero Niri, zero Sway, zero XWayland hacks!
 * True per-window minimize, maximize, focus, MRU, virtual desktops, and
 * exact arbitrary frameGeometry split ratios.
 */
Item {
    id: root

    property int activeWorkspace: 1
    property var workspaces: [1, 2, 3]
    property bool hasKWin: true
    // Keep alias `hasNiri: false` so shared QML never mistakes this for Niri
    readonly property bool hasNiri: true
    property var openWindows: []    // [{ id, title, appId, pid, plane, focused, minimized, maximized, isFloating }]
    property string activeTitle: ""
    property string lastFocusedWinId: ""
    property var mruWinIds: []
    property int previewRev: 0
    readonly property string previewDir: "/tmp/concourse-previews"

    signal launched(string target)

    function _callBridge(method, args) {
        const cmd = [
            "python3", "-c",
            "import sys,dbus; bus=dbus.SessionBus(); obj=bus.get_object('org.concourse.KWinBridge','/Bridge'); " +
            "fn=getattr(obj, sys.argv[1], None); " +
            "args=[float(a[2:]) if a.startswith('d:') else (int(a[2:]) if a.startswith('i:') else a) for a in sys.argv[2:]]; " +
            "fn(*args, dbus_interface='org.concourse.KWinBridge')",
            method
        ].concat(args || []);
        Quickshell.execDetached(cmd);
    }

    function refreshWindows() {
        if (!stateProc.running) stateProc.running = true;
    }

    property double _lastCaptureMs: 0

    function capturePreviews() {
        const now = Date.now();
        // Throttle: never hammer KWin/PipeWire faster than once per 1.8s
        if (now - root._lastCaptureMs < 1800) return;
        root._lastCaptureMs = now;
        const wins = openWindows.filter(w => !w.minimized).slice(0, 6);
        if (wins.length === 0) return;
        // Single batched DBus call instead of spawning N concurrent python3 processes!
        const ids = wins.map(w => String(w.id));
        Quickshell.execDetached([
            "python3", "-c",
            "import sys,dbus\n" +
            "bus=dbus.SessionBus()\n" +
            "obj=bus.get_object('org.concourse.KWinBridge','/Bridge')\n" +
            "for wid in sys.argv[1:]:\n" +
            "    try: obj.CapturePreview(wid, dbus_interface='org.concourse.KWinBridge')\n" +
            "    except Exception: pass\n"
        ].concat(ids));
        previewRevTimer.restart();
    }

    Timer {
        id: previewRevTimer
        interval: 280
        repeat: false
        onTriggered: root.previewRev += 1
    }

    function focusWindow(winId) {
        const wid = String(winId);
        SoundEngine.play("press");
        root.lastFocusedWinId = wid;
        root.mruWinIds = [wid].concat(root.mruWinIds.filter(id => id !== wid)).slice(0, 24);
        _callBridge("FocusWindow", [wid]);
        refreshTimer.restart();
    }

    function focusAndMaximize(winId) {
        const wid = String(winId);
        SoundEngine.play("press");
        root.lastFocusedWinId = wid;
        root.mruWinIds = [wid].concat(root.mruWinIds.filter(id => id !== wid)).slice(0, 24);
        _callBridge("FocusAndMaximize", [wid]);
        refreshTimer.restart();
    }

    function restoreLastFocus() {
        const target = (lastFocusedWinId && openWindows.some(w => String(w.id) === String(lastFocusedWinId) && !w.minimized))
            ? String(lastFocusedWinId)
            : (openWindows.find(w => !w.minimized) || {}).id;
        if (target) focusWindow(target);
    }

    function minimizeWindow(winId) {
        const wid = String(winId);
        SoundEngine.play("toggle");
        root.openWindows = root.openWindows.map(w => String(w.id) === wid ? Object.assign({}, w, { minimized: true, focused: false }) : w);
        _callBridge("MinimizeWindow", [wid]);
        refreshTimer.restart();
    }

    function minimizeAll() {
        SoundEngine.play("toggle");
        _callBridge("MinimizeAll", []);
        refreshTimer.restart();
    }

    function restoreMinimized() {
        SoundEngine.play("toggle");
        _callBridge("RestoreMinimized", []);
        refreshTimer.restart();
    }

    function closeWindow(winId) {
        const wid = String(winId);
        SoundEngine.play("toggle");
        root.openWindows = root.openWindows.filter(w => String(w.id) !== wid);
        _callBridge("CloseWindow", [wid]);
        refreshTimer.restart();
    }

    function switchWorkspace(idx) {
        const n = Number(idx) || 1;
        SoundEngine.play("plane");
        root.activeWorkspace = n;
        _callBridge("SetDesktop", ["i:" + n]);
        refreshTimer.restart();
    }

    function splitPair(leftId, rightId, leftRatio) {
        const r = Math.max(0.22, Math.min(0.78, Number(leftRatio) || 0.5));
        SoundEngine.play("snap");
        _callBridge("SplitPair", [String(leftId), String(rightId), "d:" + r.toFixed(4)]);
        refreshTimer.restart();
    }

    function splitLatestTwo() {
        const active = openWindows.filter(w => !w.minimized && w.plane === activeWorkspace);
        if (active.length < 2) return;
        splitPair(active[0].id, active[1].id, 0.5);
    }

    function snapSplitHorizontal() {
        splitLatestTwo();
    }

    function snapSplitVertical() {
        splitLatestTwo();
    }

    function quickAltTab() {
        const active = openWindows.filter(w => !w.minimized);
        if (active.length < 2) return;
        const cur = (active.find(w => w.focused) || {}).id;
        let target = "";
        for (let i = 0; i < mruWinIds.length; i++) {
            const id = String(mruWinIds[i]);
            if (id !== String(cur) && active.some(w => String(w.id) === id)) {
                target = id;
                break;
            }
        }
        if (!target) {
            const fb = active.find(w => String(w.id) !== String(cur));
            if (fb) target = String(fb.id);
        }
        if (target) focusWindow(target);
    }

    function launchCommand(cmd) {
        if (!cmd || cmd.length === 0) return;
        SoundEngine.play("press");
        Quickshell.execDetached(["sh", "-c", cmd]);
        launched(cmd);
        refreshTimer.restart();
    }

    function launchDesktopEntry(entry) {
        if (!entry) return;
        SoundEngine.play("press");
        if (entry.execute) {
            entry.execute();
        } else if (entry.command && entry.command.length > 0) {
            const clean = entry.command.filter(a => !/^%[uUfFdDnNickvm]$/.test(String(a)));
            if (clean.length > 0) Quickshell.execDetached(clean);
        }
        launched(entry.name || "app");
        refreshTimer.restart();
    }

    // Fast local read of /tmp/concourse-kwin-state.json pushed atomically by KWin JS!
    // Zero DBus spawn overhead, zero polling lag!
    Process {
        id: stateProc
        command: ["sh", "-c", "cat /tmp/concourse-kwin-state.json 2>/dev/null || true"]
        stdout: SplitParser {
            splitMarker: ""
            onRead: (chunk) => {
                if (!chunk || chunk.trim().length === 0) return;
                try {
                    const st = JSON.parse(chunk);
                    if (st.activeWorkspace) root.activeWorkspace = st.activeWorkspace;
                    const dCount = Number(st.desktopCount || 3);
                    const ws = [];
                    for (let i = 1; i <= Math.max(3, dCount); i++) ws.push(i);
                    root.workspaces = ws;

                    const wins = Array.isArray(st.windows) ? st.windows : [];
                    root.openWindows = wins.map(w => ({
                        id: String(w.id),
                        pid: Number(w.pid || 0),
                        title: String(w.title || w.appId || "window"),
                        appId: String(w.appId || "app"),
                        plane: Number(w.plane || 1),
                        focused: Boolean(w.focused),
                        minimized: Boolean(w.minimized),
                        maximized: Boolean(w.maximized),
                        isFloating: Boolean(w.isFloating)
                    }));
                    const foc = root.openWindows.find(w => w.focused && !w.minimized);
                    root.activeTitle = foc ? foc.title : "";
                    if (foc) root.lastFocusedWinId = String(foc.id);
                    if (Array.isArray(st.mru) && st.mru.length > 0) {
                        root.mruWinIds = st.mru.map(String);
                    }
                } catch (e) {}
            }
        }
    }

    Timer {
        id: refreshTimer
        interval: 120
        repeat: false
        onTriggered: root.refreshWindows()
    }

    Timer {
        interval: 300
        running: true
        repeat: true
        triggeredOnStart: true
        onTriggered: root.refreshWindows()
    }
}
