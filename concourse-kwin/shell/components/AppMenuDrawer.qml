import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import "."

/*
 * AppMenuDrawer.qml — Exact 264px full-height LEFT Metro slide drawer for KWin SSD apps.
 *
 * Triggered by clicking the app title inside KWin's real 58px KDecoration3 header (no burger icon!)
 * or pressing Meta+M. Slides cleanly below the 58px header (margins.top: 58, exclusiveZone: 0,
 * ExclusionMode.Ignore) — zero overlap with the title bar, zero window shifting!
 *
 * Populated with:
 *   1) Real KDE DBus actions (org.kde.KMainWindow.actions) when available (e.g. KWrite, Kate, Okular)
 *   2) Universal Concourse window controls (panorama, search, split 50/50, minimize, maximize, close)
 *   3) Pinned "about" row at the bottom
 */
PanelWindow {
    id: root

    property var compositor: null
    property bool open: false

    signal dismissed()
    signal openDeck()
    signal openTasks()
    signal openSearch()

    readonly property int headerH: 58
    readonly property int drawerW: 264

    property var _pinnedWin: null
    property string dbusService: ""
    property string dbusObjPath: ""
    property var appMenuItems: []

    readonly property var targetWin: {
        if (open && _pinnedWin) return _pinnedWin;
        if (!compositor || !compositor.openWindows) return null;
        return compositor.openWindows.find(w => w.focused && !w.minimized) || null;
    }

    readonly property string shortAppName: {
        if (!targetWin) return "app";
        const aid = (targetWin.appId || "app").toString();
        const parts = aid.split(".");
        return (parts[parts.length - 1] || aid).toLowerCase();
    }

    onOpenChanged: {
        if (open) {
            const cur = compositor && compositor.openWindows
                ? compositor.openWindows.find(w => w.focused && !w.minimized)
                : null;
            _pinnedWin = cur || (compositor && compositor.lastFocusedWinId
                ? compositor.openWindows.find(w => String(w.id) === String(compositor.lastFocusedWinId))
                : null);
            dbusService = "";
            dbusObjPath = "";
            appMenuItems = [];
            if (_pinnedWin) {
                probeKdeApp(_pinnedWin.pid || 0, shortAppName);
            }
            SoundEngine.play("toggle");
            focusTimer.restart();
        } else {
            _pinnedWin = null;
        }
    }

    Timer {
        id: focusTimer
        interval: 40
        repeat: false
        onTriggered: keyTrap.forceActiveFocus()
    }

    function probeKdeApp(pid, appName) {
        dbusProbeProc.command = [
            "sh", "-c",
            "svc=$(busctl --user list --no-legend 2>/dev/null | awk -v p=\"$1\" -v a=\"$2\" " +
            "'($2==p && $1 ~ /^org\\.kde\\./) || ($1 ~ \"^org\\\\.kde\\\\.\" a \"(-|$)\") {print $1; exit}'); " +
            "[ -n \"$svc\" ] || exit 0; " +
            "obj=\"/$2/MainWindow_1\"; " +
            "acts=$(busctl --user call \"$svc\" \"$obj\" org.kde.KMainWindow actions 2>/dev/null); " +
            "if [ -z \"$acts\" ]; then obj=\"/kate/MainWindow_1\"; acts=$(busctl --user call \"$svc\" \"$obj\" org.kde.KMainWindow actions 2>/dev/null); fi; " +
            "if [ -n \"$acts\" ]; then printf '%s\\n%s\\n%s\\n' \"$svc\" \"$obj\" \"$acts\"; fi",
            "--", String(pid || 0), String(appName || "")
        ];
        dbusProbeProc.running = true;
    }

    function triggerDbusAction(actionName) {
        if (!dbusService || !dbusObjPath || !actionName) return;
        SoundEngine.play("press");
        Quickshell.execDetached([
            "busctl", "--user", "call",
            dbusService, dbusObjPath,
            "org.kde.KMainWindow", "activateAction", "s", String(actionName)
        ]);
    }

    Process {
        id: dbusProbeProc
        stdout: SplitParser {
            splitMarker: ""
            onRead: (chunk) => {
                const lines = chunk.trim().split("\n");
                if (lines.length < 3) return;
                root.dbusService = lines[0].trim();
                root.dbusObjPath = lines[1].trim();
                const raw = lines.slice(2).join(" ");
                const wanted = [
                    { id: "file_new", label: "new file" },
                    { id: "file_open", label: "open file" },
                    { id: "file_save_all", label: "save all" },
                    { id: "file_save", label: "save" },
                    { id: "view_split_vert", label: "split view vertical" },
                    { id: "view_split_horiz", label: "split view horizontal" },
                    { id: "options_show_menubar", label: "toggle menu bar" },
                    { id: "settings_show_tab_bar", label: "toggle tab bar" },
                    { id: "options_show_statusbar", label: "toggle status bar" },
                    { id: "colorscheme_menu", label: "color scheme" },
                    { id: "options_configure", label: "settings" }
                ];
                const found = [];
                for (let i = 0; i < wanted.length; i++) {
                    if (raw.indexOf("\"" + wanted[i].id + "\"") !== -1) {
                        found.push(wanted[i]);
                    }
                }
                root.appMenuItems = found;
            }
        }
    }

    visible: open || drawer.x > -root.drawerW + 1
    anchors {
        top: true
        bottom: true
        left: true
        right: true
    }
    margins.top: headerH
    exclusiveZone: 0
    WlrLayershell.exclusionMode: ExclusionMode.Ignore
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: open ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
    color: "transparent"

    Item {
        id: keyTrap
        anchors.fill: parent
        focus: root.open
        Keys.onEscapePressed: (ev) => { root.dismissed(); ev.accepted = true; }
    }

    // Subtle click-to-dismiss backdrop (calm, no jarring dark flash)
    Rectangle {
        anchors.fill: parent
        color: "#000000"
        opacity: root.open ? 0.18 : 0.0
        Behavior on opacity { NumberAnimation { duration: 190; easing.type: Easing.OutCubic } }
        MouseArea {
            anchors.fill: parent
            onClicked: root.dismissed()
        }
    }

    // 264px Fixed-Width Left Metro Slide Drawer — slides cleanly via `x` (ZERO reflow/squish!)
    Rectangle {
        id: drawer
        anchors.top: parent.top
        anchors.bottom: parent.bottom
        width: root.drawerW
        x: root.open ? 0 : -root.drawerW
        color: Theme.bgElev
        Behavior on x { NumberAnimation { duration: 190; easing.type: Easing.OutCubic } }

        Rectangle {
            anchors.top: parent.top
            anchors.bottom: parent.bottom
            anchors.right: parent.right
            width: 1
            color: Theme.borderStrong
        }

        ColumnLayout {
            anchors.fill: parent
            anchors.topMargin: 22
            anchors.bottomMargin: 20
            spacing: 0

            // Scrollable actions
            Flickable {
                Layout.fillWidth: true
                Layout.fillHeight: true
                clip: true
                contentWidth: width
                contentHeight: col.implicitHeight

                Column {
                    id: col
                    width: parent.width
                    spacing: 0

                    // 1) Live KDE DBus actions when available
                    Repeater {
                        model: root.appMenuItems
                        delegate: Rectangle {
                            width: col.width
                            height: 48
                            color: rowMa.containsMouse ? Theme.accent : "transparent"
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                anchors.left: parent.left
                                anchors.leftMargin: 24
                                text: modelData.label
                                color: rowMa.containsMouse ? "#ffffff" : Theme.fg
                                font.family: Theme.fontDisplay
                                font.pixelSize: 18
                                font.weight: Font.Light
                            }
                            MouseArea {
                                id: rowMa
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    root.dismissed();
                                    root.triggerDbusAction(modelData.id);
                                }
                            }
                        }
                    }

                    // Separator
                    Item {
                        visible: root.appMenuItems.length > 0
                        width: col.width
                        height: 17
                        Rectangle {
                            anchors.centerIn: parent
                            width: col.width - 40
                            height: 1
                            color: Theme.borderStrong
                        }
                    }

                    // 2) Universal Concourse window controls
                    Repeater {
                        model: [
                            { label: "deck", action: "deck" },
                            { label: "panorama / tasks", action: "tasks" },
                            { label: "global search", action: "search" },
                            { label: "split 50/50", action: "split" },
                            { label: "maximize / restore", action: "maximize" },
                            { label: "minimize", action: "minimize" },
                            { label: "close", action: "close" }
                        ]
                        delegate: Rectangle {
                            width: col.width
                            height: 48
                            color: wMa.containsMouse ? (modelData.action === "close" ? Theme.cCrimson : Theme.accent) : "transparent"
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                anchors.left: parent.left
                                anchors.leftMargin: 24
                                text: modelData.label
                                color: wMa.containsMouse ? "#ffffff" : Theme.fg
                                font.family: Theme.fontDisplay
                                font.pixelSize: 18
                                font.weight: Font.Light
                            }
                            MouseArea {
                                id: wMa
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    SoundEngine.play("press");
                                    const win = root.targetWin;
                                    root.dismissed();
                                    if (modelData.action === "deck") root.openDeck();
                                    else if (modelData.action === "tasks") root.openTasks();
                                    else if (modelData.action === "search") root.openSearch();
                                    else if (modelData.action === "split" && root.compositor) root.compositor.snapSplitHorizontal();
                                    else if (modelData.action === "maximize" && win && root.compositor) root.compositor.focusAndMaximize(win.id);
                                    else if (modelData.action === "minimize" && win && root.compositor) root.compositor.minimizeWindow(win.id);
                                    else if (modelData.action === "close" && win && root.compositor) root.compositor.closeWindow(win.id);
                                }
                            }
                        }
                    }
                }
            }

            // Bottom separator + pinned "about" row (exact Index / Tunnel parity!)
            Item {
                visible: root.dbusService.length > 0
                Layout.fillWidth: true
                Layout.preferredHeight: 17
                Rectangle {
                    anchors.centerIn: parent
                    width: root.drawerW - 40
                    height: 1
                    color: Theme.borderStrong
                }
            }

            Rectangle {
                visible: root.dbusService.length > 0
                Layout.fillWidth: true
                Layout.preferredHeight: 48
                color: aboutMa.containsMouse ? Theme.accent : "transparent"
                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.left: parent.left
                    anchors.leftMargin: 24
                    text: "about"
                    color: aboutMa.containsMouse ? "#ffffff" : Theme.fg
                    font.family: Theme.fontDisplay
                    font.pixelSize: 18
                    font.weight: Font.Light
                }
                MouseArea {
                    id: aboutMa
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        root.dismissed();
                        root.triggerDbusAction("help_about_app");
                    }
                }
            }
        }
    }
}
