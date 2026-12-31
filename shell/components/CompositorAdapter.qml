import QtQuick
import Quickshell
import Quickshell.Io

/*
 * CompositorAdapter.qml
 * Decouples the Concourse shell from the underlying Wayland compositor.
 * Priority:
 *   1. Niri (NIRI_SOCKET) — Primary long-term backend (Smithay-based native scrolling strip,
 *      exact column ratio splits, live Overview, ext-background-effect blur, xwayland-satellite)
 *   2. Sway (SWAYSOCK)    — Lightweight pixman software-rendering fallback for VMs
 *   3. concourse-compositor (CONCOURSE_SOCK) — Custom Rust/Smithay R&D prototype
 */
Item {
    id: root

    property int activeWorkspace: 1
    property int minimizedWsId: -1
    property var workspaces: [1, 2, 3]
    property string niriSock: Quickshell.env("NIRI_SOCKET") || ""
    property bool hasNiri: niriSock.length > 0
    property string concourseSock: Quickshell.env("CONCOURSE_SOCK") || ""
    property bool hasConcourse: concourseSock.length > 0
    property bool hasSway: Boolean(Quickshell.env("SWAYSOCK"))
    readonly property string backendName: hasNiri ? "niri" : (hasSway ? "sway" : (hasConcourse ? "concourse" : "preview"))
    property var openWindows: []    // [{ id, title, appId, plane, focused }]
    property string activeTitle: ""

    signal launched(string target)

    function _runCmd(args) {
        execProc.command = args;
        execProc.running = true;
    }

    function _sendConcourse(obj) {
        if (!hasConcourse) return;
        _runCmd([
            "python3", "-c",
            "import socket,sys; s=socket.socket(socket.AF_UNIX,socket.SOCK_STREAM); s.connect(sys.argv[1]); s.sendall((sys.argv[2]+'\\n').encode()); s.close()",
            concourseSock, JSON.stringify(obj)
        ]);
    }

    function toggleOverview() {
        SoundEngine.play("plane");
        if (hasNiri) {
            _runCmd(["niri", "msg", "action", "toggle-overview"]);
        } else if (hasConcourse) {
            _sendConcourse({ cmd: "panorama_enter" });
        }
    }

    function switchWorkspace(wsNum) {
        if (activeWorkspace !== wsNum) SoundEngine.play("plane");
        activeWorkspace = wsNum;
        if (hasNiri) {
            _runCmd(["niri", "msg", "action", "focus-workspace", String(wsNum)]);
            refreshTimer.restart();
        } else if (hasConcourse) {
            _sendConcourse({ cmd: "switch_plane", index: wsNum });
        } else if (hasSway) {
            _runCmd(["swaymsg", "workspace", String(wsNum)]);
        }
    }

    function refreshWindows() {
        if (hasNiri) {
            niriWinProc.running = true;
            niriWsProc.running = true;
            return;
        }
        if (hasConcourse) {
            concourseListProc.command = [
                "python3", "-c",
                "import socket,sys; s=socket.socket(socket.AF_UNIX,socket.SOCK_STREAM); s.connect(sys.argv[1]); s.sendall(b'{\"cmd\":\"list_windows\"}\\n'); print(s.recv(65536).decode(), end=''); s.close()",
                concourseSock
            ];
            concourseListProc.running = true;
            return;
        }
        if (!hasSway) {
            // Friendly preview data when running outside a supported compositor
            root.openWindows = [
                { id: 1, title: "tunnel — concourse", appId: "concourse-tunnel", plane: 1, focused: true },
                { id: 2, title: "index — concourse", appId: "concourse-index", plane: 1, focused: false },
                { id: 3, title: "manifest — concourse", appId: "concourse-manifest", plane: 2, focused: false }
            ];
            root.activeTitle = root.openWindows[0].title;
            return;
        }
        treeProc.running = true;
    }

    function enterPanorama() {
        SoundEngine.play("plane");
        if (hasNiri) {
            _runCmd(["niri", "msg", "action", "open-overview"]);
        } else if (hasConcourse) {
            _sendConcourse({ cmd: "panorama_enter" });
        }
    }

    function enterAltTab() {
        SoundEngine.play("tick");
        if (hasNiri) {
            _runCmd(["niri", "msg", "action", "focus-column-right"]);
        } else if (hasConcourse) {
            _sendConcourse({ cmd: "panorama_alt_tab" });
        }
    }

    function panoramaRelease() {
        if (hasNiri) {
            _runCmd(["niri", "msg", "action", "close-overview"]);
        } else if (hasConcourse) {
            _sendConcourse({ cmd: "panorama_release" });
        }
    }

    function splitPair(leftId, rightId, ratio) {
        const r = Math.max(0.22, Math.min(0.78, Number(ratio) || 0.5));
        const leftPct = Math.round(r * 100);
        const rightPct = 100 - leftPct;
        if (hasNiri) {
            _runCmd([
                "sh", "-c",
                "niri msg action close-overview >/dev/null 2>&1 || true; " +
                "niri msg action focus-window --id \"$1\" && niri msg action set-column-width \"${2}%\" && " +
                "niri msg action focus-window --id \"$3\" && niri msg action set-column-width \"${4}%\" && " +
                "niri msg action focus-window --id \"$1\"",
                "--", String(leftId), String(leftPct), String(rightId), String(rightPct)
            ]);
            refreshTimer.restart();
            return;
        }
        if (!hasConcourse) return;
        _sendConcourse({ cmd: "split_pane", left_id: Number(leftId), right_id: Number(rightId), ratio: r });
    }

    function splitLatestTwo() {
        if (hasNiri) {
            // Query Niri directly (never rely on stale QML cache!) so the 2nd app ALWAYS splits 50/50 cleanly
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
            return;
        }
        if (!hasConcourse) return;
        _runCmd([
            "python3", "-c",
            "import json,socket,sys; s=socket.socket(socket.AF_UNIX,socket.SOCK_STREAM); s.connect(sys.argv[1]); s.sendall(b'{\"cmd\":\"list_windows\"}\\n'); ws=json.loads(s.recv(65536).decode()).get('windows',[]); s.close(); " +
            "ws=[w for w in ws if not w.get('minimized')]; " +
            "assert len(ws)>=2; " +
            "s2=socket.socket(socket.AF_UNIX,socket.SOCK_STREAM); s2.connect(sys.argv[1]); s2.sendall((json.dumps({'cmd':'split_pane','left_id':ws[-2]['id'],'right_id':ws[-1]['id'],'ratio':0.5})+'\\n').encode()); s2.close()",
            concourseSock
        ]);
    }

    function focusWindow(winId) {
        SoundEngine.play("press");
        if (hasNiri) {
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
        } else if (hasConcourse) {
            _sendConcourse({ cmd: "focus_window", id: Number(winId) });
        } else if (hasSway) {
            _runCmd(["swaymsg", "[con_id=" + winId + "]", "focus"]);
        }
    }

    function closeWindow(winId) {
        SoundEngine.play("press");
        if (hasNiri) {
            _runCmd(["sh", "-c", "niri msg action focus-window --id \"$1\" && niri msg action close-window", "--", String(winId)]);
            refreshTimer.restart();
        } else if (hasConcourse) {
            _sendConcourse({ cmd: "close_window", id: Number(winId) });
            refreshTimer.restart();
        } else if (hasSway) {
            _runCmd(["swaymsg", "[con_id=" + winId + "]", "kill"]);
            refreshTimer.restart();
        } else {
            root.openWindows = root.openWindows.filter(w => w.id !== winId);
        }
    }

    function moveWindowToPlane(winId, planeNum) {
        SoundEngine.play("plane");
        if (hasNiri) {
            _runCmd([
                "sh", "-c",
                "niri msg action focus-window --id \"$1\" && niri msg action move-window-to-workspace \"$2\"",
                "--", String(winId), String(planeNum)
            ]);
            refreshTimer.restart();
        } else if (hasSway) {
            _runCmd(["swaymsg", "[con_id=" + winId + "]", "move", "container", "to", "workspace", String(planeNum)]);
            refreshTimer.restart();
        }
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
            Quickshell.execDetached(entry.command);
        }
        launched(entry.name || "app");
        refreshTimer.restart();
    }

    function snapSplitHorizontal() {
        SoundEngine.play("snap");
        if (hasNiri) {
            _runCmd(["niri", "msg", "action", "set-column-width", "50%"]);
        } else if (hasSway) {
            _runCmd(["sh", "-c", "swaymsg 'splith; layout splith; resize set width 50 ppt'"]);
        }
    }

    function snapSplitVertical() {
        SoundEngine.play("snap");
        if (hasNiri) {
            _runCmd(["niri", "msg", "action", "consume-or-expel-window-left"]);
        } else if (hasSway) {
            _runCmd(["swaymsg", "splitv"]);
        }
    }

    function closeFocused() {
        SoundEngine.play("press");
        if (hasNiri) {
            _runCmd(["niri", "msg", "action", "close-window"]);
            refreshTimer.restart();
        } else if (hasSway) {
            _runCmd(["swaymsg", "kill"]);
            refreshTimer.restart();
        }
    }

    function _parseTree(node, planeNum, out) {
        if (!node) return;
        if (node.type === "workspace" && /^\d+$/.test(node.name || "")) {
            planeNum = Number(node.name);
        }
        const isLeaf = (!node.nodes || node.nodes.length === 0) && (!node.floating_nodes || node.floating_nodes.length === 0);
        if (isLeaf && (node.app_id || (node.window_properties && node.window_properties.class))) {
            const title = (node.name || node.app_id || "window").toString();
            const appId = (node.app_id || (node.window_properties && node.window_properties.class) || "app").toString();
            out.push({
                id: node.id,
                title: title,
                appId: appId,
                plane: planeNum,
                focused: Boolean(node.focused)
            });
            if (node.focused) root.activeTitle = title;
        }
        if (node.nodes) {
            for (let i = 0; i < node.nodes.length; i++) _parseTree(node.nodes[i], planeNum, out);
        }
        if (node.floating_nodes) {
            for (let i = 0; i < node.floating_nodes.length; i++) _parseTree(node.floating_nodes[i], planeNum, out);
        }
    }

    Process { id: execProc }

    Process {
        id: niriWinProc
        command: ["niri", "msg", "--json", "windows"]
        stdout: SplitParser {
            splitMarker: ""
            onRead: (chunk) => {
                try {
                    const wins = JSON.parse(chunk);
                    if (!Array.isArray(wins)) return;
                    // Keep minimized windows visible (flagged minimized: true) so they can be restored from Panorama!
                    root.openWindows = wins.map(w => ({
                        id: w.id,
                        title: (w.title || w.app_id || "window").toString(),
                        appId: (w.app_id || "app").toString(),
                        plane: w.workspace_id || root.activeWorkspace,
                        focused: Boolean(w.is_focused),
                        minimized: (root.minimizedWsId !== -1 && w.workspace_id === root.minimizedWsId)
                    }));
                    const foc = root.openWindows.find(w => w.focused);
                    root.activeTitle = foc ? foc.title : "";
                } catch (e) {}
            }
        }
    }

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
        id: concourseListProc
        stdout: SplitParser {
            splitMarker: ""
            onRead: (chunk) => {
                try {
                    const resp = JSON.parse(chunk);
                    const wins = resp.windows || [];
                    root.openWindows = wins.map(w => ({
                        id: w.id,
                        title: w.title,
                        appId: w.app_id,
                        plane: w.plane,
                        focused: Boolean(w.focused)
                    }));
                    const foc = root.openWindows.find(w => w.focused);
                    root.activeTitle = foc ? foc.title : "";
                } catch (e) {}
            }
        }
    }

    Process {
        id: treeProc
        command: ["swaymsg", "-t", "get_tree"]
        stdout: SplitParser {
            splitMarker: ""
            onRead: (chunk) => {
                try {
                    const tree = JSON.parse(chunk);
                    const found = [];
                    root.activeTitle = "";
                    root._parseTree(tree, root.activeWorkspace, found);
                    root.openWindows = found;
                } catch (e) {
                    // ignore partial/invalid JSON
                }
            }
        }
    }

    Timer {
        id: refreshTimer
        interval: 250
        repeat: false
        onTriggered: root.refreshWindows()
    }

    Timer {
        interval: 4000
        running: true
        repeat: true
        triggeredOnStart: true
        onTriggered: root.refreshWindows()
    }
}
