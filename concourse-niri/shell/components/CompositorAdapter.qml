import QtQuick
import Quickshell
import Quickshell.Io

/*
 * CompositorAdapter.qml — Pure Niri-only backend for Concourse.
 * Zero Sway / zero custom-socket / zero legacy fallback glue.
 * Drives Niri cleanly via `niri msg --json` and `niri msg action`.
 */
Item {
    id: root

    property int activeWorkspace: 1
    property int minimizedWsId: -1
    property var workspaces: [1, 2, 3]
    property string niriSock: Quickshell.env("NIRI_SOCKET") || ""
    property bool hasNiri: niriSock.length > 0
    property var openWindows: []    // [{ id, title, appId, plane, focused, minimized }]
    property string activeTitle: ""
    property int lastFocusedWinId: -1
    property var mruWinIds: []      // Most-recently-used window IDs for instant Alt+Tab!
    property int previewRev: 0
    readonly property string previewDir: "/tmp/concourse-previews"

    signal launched(string target)

    function quickAltTab() {
        if (!hasNiri) return;
        const active = openWindows.filter(w => !w.minimized);
        if (active.length < 2) return;
        const curId = (active.find(w => w.focused) || {}).id;
        // Pick the most recent non-focused window in MRU order
        let targetId = null;
        for (let i = 0; i < mruWinIds.length; i++) {
            const id = mruWinIds[i];
            if (id !== curId && active.some(w => w.id === id)) {
                targetId = id;
                break;
            }
        }
        if (targetId === null) {
            const fallback = active.find(w => w.id !== curId);
            if (fallback) targetId = fallback.id;
        }
        if (targetId !== null) {
            _runCmd(["niri", "msg", "action", "focus-window", "--id", String(targetId)]);
            refreshTimer.restart();
        }
    }

    function restoreLastFocus() {
        if (!hasNiri) return;
        const target = (lastFocusedWinId > 0 && openWindows.some(w => w.id === lastFocusedWinId && !w.minimized))
            ? lastFocusedWinId
            : (openWindows.find(w => !w.minimized) || {}).id;
        if (target !== undefined && target > 0) {
            _runCmd(["niri", "msg", "action", "focus-window", "--id", String(target)]);
        }
    }

    function capturePreviews() {
        if (!hasNiri) return;
        const wins = openWindows.filter(w => !w.minimized).slice(0, 6);
        if (wins.length === 0) return;
        const cmds = ["mkdir -p " + previewDir];
        for (let i = 0; i < wins.length; i++) {
            const id = Number(wins[i].id);
            if (!isNaN(id)) {
                cmds.push("niri msg action screenshot-window --id " + id + " --show-pointer false --path " + previewDir + "/win-" + id + ".png >/dev/null 2>&1 || true");
            }
        }
        Quickshell.execDetached(["sh", "-c", cmds.join(" ; ")]);
        previewRefreshTimer.restart();
    }

    Timer {
        id: previewRefreshTimer
        interval: 260
        repeat: false
        onTriggered: root.previewRev += 1
    }

    function _runCmd(args) {
        // Use execDetached so rapid close/minimize/split actions NEVER drop each other!
        Quickshell.execDetached(args);
    }

    function maximizeWindow(winId) {
        if (!hasNiri) return;
        _runCmd(["sh", "-c", "niri msg action focus-window --id \"$1\" && niri msg action set-column-width 100%", "--", String(winId)]);
        refreshTimer.restart();
    }

    function refreshWindows() {
        if (!hasNiri) return;
        niriWsProc.running = true;
        niriWinProc.running = true;
    }

    function switchWorkspace(wsNum) {
        if (!hasNiri) return;
        if (activeWorkspace !== wsNum) SoundEngine.play("plane");
        activeWorkspace = wsNum;
        _runCmd(["niri", "msg", "action", "focus-workspace", String(wsNum)]);
        refreshTimer.restart();
    }

    function toggleOverview() {
        if (!hasNiri) return;
        SoundEngine.play("plane");
        _runCmd(["niri", "msg", "action", "toggle-overview"]);
    }

    function closeOverview() {
        if (!hasNiri) return;
        _runCmd(["niri", "msg", "action", "close-overview"]);
    }

    function focusAndMaximize(winId) {
        if (!hasNiri) return;
        SoundEngine.play("press");
        const target = openWindows.find(w => w.id === winId);
        if (target && target.minimized) {
            _runCmd([
                "sh", "-c",
                "niri msg action focus-window --id \"$1\" && niri msg action move-window-to-workspace \"$2\" && niri msg action set-column-width 100%",
                "--", String(winId), String(activeWorkspace || 1)
            ]);
        } else {
            _runCmd([
                "sh", "-c",
                "niri msg action focus-window --id \"$1\" && niri msg action set-column-width 100%",
                "--", String(winId)
            ]);
        }
        refreshTimer.restart();
    }

    function focusWindow(winId) {
        if (!hasNiri) return;
        SoundEngine.play("press");
        // Optimistically update lastFocusedWinId & MRU immediately so nothing can race focus back!
        root.lastFocusedWinId = winId;
        root.mruWinIds = [winId].concat(root.mruWinIds.filter(id => id !== winId)).slice(0, 16);
        const target = openWindows.find(w => w.id === winId);
        if (target && target.minimized) {
            _runCmd([
                "sh", "-c",
                "niri msg action focus-window --id \"$1\" && niri msg action move-window-to-workspace \"$2\"",
                "--", String(winId), String(activeWorkspace || 1)
            ]);
        } else {
            _runCmd(["niri", "msg", "action", "focus-window", "--id", String(winId)]);
        }
        refreshTimer.restart();
    }

    function minimizeWindow(winId) {
        if (!hasNiri) return;
        SoundEngine.play("toggle");
        // Optimistic update so UI responds instantaneously
        root.openWindows = root.openWindows.map(w => w.id === winId ? Object.assign({}, w, { minimized: true, focused: false }) : w);
        _runCmd(["niri", "msg", "action", "move-window-to-workspace", "minimized", "--window-id", String(winId), "--focus", "false"]);
        refreshTimer.restart();
    }

    function closeWindow(winId) {
        if (!hasNiri) return;
        SoundEngine.play("press");
        // Optimistic update so Panorama reflects close instantaneously
        root.openWindows = root.openWindows.filter(w => w.id !== winId);
        _runCmd(["niri", "msg", "action", "close-window", "--id", String(winId)]);
        refreshTimer.restart();
    }

    function closeFocused() {
        if (!hasNiri) return;
        SoundEngine.play("press");
        _runCmd(["niri", "msg", "action", "close-window"]);
        refreshTimer.restart();
    }

    function moveWindowToPlane(winId, planeNum) {
        if (!hasNiri) return;
        SoundEngine.play("plane");
        _runCmd([
            "sh", "-c",
            "niri msg action focus-window --id \"$1\" && niri msg action move-window-to-workspace \"$2\"",
            "--", String(winId), String(planeNum)
        ]);
        refreshTimer.restart();
    }

    // Exact proportional split: guarantees leftId is col 0 (x=0) and rightId is col 1 adjacent,
    // so both apps fill 100% of the screen immediately with ZERO 3rd-app gap!
    function splitPair(leftId, rightId, ratio) {
        if (!hasNiri) return;
        const r = Math.max(0.22, Math.min(0.78, Number(ratio) || 0.5));
        const leftPct = Math.round(r * 100);
        const rightPct = 100 - leftPct;
        SoundEngine.play("snap");
        _runCmd([
            "sh", "-c",
            "niri msg action focus-window --id \"$3\" && " +
            "niri msg action move-column-to-first && " +
            "niri msg action set-column-width \"${4}%\" && " +
            "niri msg action focus-window --id \"$1\" && " +
            "niri msg action move-column-to-first && " +
            "niri msg action set-column-width \"${2}%\"",
            "--", String(leftId), String(leftPct), String(rightId), String(rightPct)
        ]);
        refreshTimer.restart();
    }

    // Fresh-IPC 50/50 split of the 2 latest active windows (zero stale cache!)
    function splitLatestTwo() {
        if (!hasNiri) return;
        SoundEngine.play("snap");
        _runCmd([
            "sh", "-c",
            "python3 -c \"import json,subprocess; " +
            "wss=json.loads(subprocess.check_output(['niri','msg','--json','workspaces'])); " +
            "min_id=next((w['id'] for w in wss if w.get('name')=='minimized'),-1); " +
            "act=next((w['id'] for w in wss if w.get('is_focused') or w.get('is_active')),None); " +
            "ws=[w for w in json.loads(subprocess.check_output(['niri','msg','--json','windows'])) if w.get('workspace_id')!=min_id and (act is None or w.get('workspace_id')==act)]; " +
            "assert len(ws)>=2; a,b=ws[-2]['id'],ws[-1]['id']; " +
            "subprocess.call(['niri','msg','action','focus-window','--id',str(a)]); " +
            "subprocess.call(['niri','msg','action','set-column-width','50%']); " +
            "subprocess.call(['niri','msg','action','focus-window','--id',str(b)]); " +
            "subprocess.call(['niri','msg','action','set-column-width','50%']);\""
        ]);
        refreshTimer.restart();
    }

    function snapSplitHorizontal() {
        if (!hasNiri) return;
        SoundEngine.play("snap");
        _runCmd(["niri", "msg", "action", "set-column-width", "50%"]);
    }

    function snapSplitVertical() {
        if (!hasNiri) return;
        SoundEngine.play("snap");
        _runCmd(["niri", "msg", "action", "consume-or-expel-window-left"]);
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
        // Always spawn inside Niri's own Wayland/X11 session so 3rd-party apps NEVER escape to the host!
        if (hasNiri && entry.command && entry.command.length > 0) {
            const clean = entry.command.filter(a => !/^%[uUfFdDnNickvm]$/.test(String(a)));
            if (clean.length > 0) {
                // Force XWayland (xcb) + KDE platform theme for 3rd-party Qt/KDE apps so they
                // automatically surrender their menu bar to com.canonical.AppMenu.Registrar!
                const idLow = String(entry.id || clean[0] || "").toLowerCase();
                const isQtApp = idLow.indexOf("org.kde.") === 0
                    || /^(kcalc|kwrite|kate|okular|gwenview|dolphin|konsole|ark|spectacle|vlc|qbittorrent|keepassxc)$/.test(idLow.replace(/\.desktop$/, ""));
                const prefix = isQtApp
                    ? ["niri", "msg", "action", "spawn", "--", "env", "QT_QPA_PLATFORM=xcb", "QT_QPA_PLATFORMTHEME=kde"]
                    : ["niri", "msg", "action", "spawn", "--"];
                Quickshell.execDetached(prefix.concat(clean));
                launched(entry.name || "app");
                refreshTimer.restart();
                return;
            }
        }
        if (entry.execute) {
            entry.execute();
        } else if (entry.command && entry.command.length > 0) {
            Quickshell.execDetached(entry.command);
        }
        launched(entry.name || "app");
        refreshTimer.restart();
    }

    Process { id: execProc }

    Process {
        id: niriWsProc
        command: ["niri", "msg", "--json", "workspaces"]
        stdout: SplitParser {
            splitMarker: ""
            onRead: (chunk) => {
                try {
                    const wss = JSON.parse(chunk);
                    if (!Array.isArray(wss)) return;
                    const minWs = wss.find(w => w.name === "minimized");
                    if (minWs && minWs.id !== undefined) root.minimizedWsId = minWs.id;
                    const active = wss.find(w => w.is_focused || w.is_active);
                    if (active && active.idx) root.activeWorkspace = active.idx;
                } catch (e) {}
            }
        }
    }

    Process {
        id: niriWinProc
        command: ["niri", "msg", "--json", "windows"]
        stdout: SplitParser {
            splitMarker: ""
            onRead: (chunk) => {
                try {
                    const wins = JSON.parse(chunk);
                    if (!Array.isArray(wins)) return;
                    root.openWindows = wins.map(w => ({
                        id: w.id,
                        pid: w.pid || 0,
                        title: (w.title || w.app_id || "window").toString(),
                        appId: (w.app_id || "app").toString(),
                        plane: w.workspace_id || root.activeWorkspace,
                        focused: Boolean(w.is_focused),
                        isFloating: Boolean(w.is_floating),
                        minimized: (root.minimizedWsId !== -1 && w.workspace_id === root.minimizedWsId)
                    }));
                    const foc = root.openWindows.find(w => w.focused && !w.minimized);
                    root.activeTitle = foc ? foc.title : "";
                    if (foc && foc.id !== undefined) {
                        root.lastFocusedWinId = foc.id;
                        if (root.mruWinIds.length === 0 || root.mruWinIds[0] !== foc.id) {
                            root.mruWinIds = [foc.id].concat(root.mruWinIds.filter(id => id !== foc.id)).slice(0, 16);
                        }
                    }
                } catch (e) {}
            }
        }
    }

    Timer {
        id: refreshTimer
        interval: 220
        repeat: false
        onTriggered: root.refreshWindows()
    }

    Timer {
        interval: 1200
        running: true
        repeat: true
        triggeredOnStart: true
        onTriggered: root.refreshWindows()
    }
}
