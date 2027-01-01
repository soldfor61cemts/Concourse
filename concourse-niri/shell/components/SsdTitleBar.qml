import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import "."

/*
 * SsdTitleBar.qml — Pure-QML Metro Title Bar for SSD apps (e.g. KWrite, Kate, Okular, etc.)
 *
 * Strictly ignores:
 *   - Concourse native apps (already have their own 58px AppHeader + 264px push drawer)
 *   - Self-headed apps with integrated tab bars / CSD / games (Firefox, Chrome, Steam, games, PiP, etc.)
 *
 * For apps that rely on the DE for titlebar controls (like org.kde.kwrite):
 *   - Renders the exact Concourse Metro title bar (glass sheen, Open Sans light lowercase name,
 *     live subtitle, subtle "+ new" action, flush top-right – / × ONLY).
 *   - Clicking the app name slides open the matching 264px full-height LEFT side menu populated with:
 *       1) Real app menu actions via KDE DBus (`org.kde.KMainWindow.activateAction`) when available
 *       2) Universal window actions (split 50/50, panorama, workspaces, push/overlay mode toggle)
 *   - Mode toggle inside the side menu lets you switch cleanly between:
 *       - "overlay" (exclusiveZone: 0 — zero resizing when Alt+Tabbing!)
 *       - "push"    (exclusiveZone: 44 — reserves space above SSD app like KDE Breeze decorations!)
 */
PanelWindow {
    id: root

    property var compositor: null
    signal openDeck()
    signal openTasks()
    signal openSearch()

    // Apps that already draw their own integrated tab bars / CSD / custom game chrome
    readonly property var selfHeadedApps: [
        "firefox", "librewolf", "zen", "floorp", "waterfox",
        "chromium", "google-chrome", "brave", "vivaldi", "microsoft-edge",
        "steam", "lutris", "heroic", "gamescope",
        "discord", "vesktop", "slack", "telegram", "signal",
        "spotify", "vlc", "mpv", "obs", "blender", "gimp", "inkscape",
        "code", "vscodium", "zed", "obsidian", "jetbrains",
        "alacritty", "kitty", "foot", "wezterm", "ghostty"
    ]

    readonly property var focusedWin: {
        if (!compositor || !compositor.openWindows) return null;
        return compositor.openWindows.find(w => w.focused && !w.minimized) || null;
    }

    readonly property bool needsTitleBar: {
        if (!focusedWin) return false;
        const t = (focusedWin.title || "").toString().toLowerCase();
        const a = (focusedWin.appId || "").toString().toLowerCase();
        // Native Concourse apps always own their header
        if (t.indexOf("— concourse") !== -1 || a.indexOf("concourse-") === 0) return false;
        // Games & floating PiP/dialogs stay unobstructed
        if (a.indexOf("steam_app_") === 0 || focusedWin.isFloating || t === "picture-in-picture") return false;
        // Skip self-headed apps with integrated tab bars / CSD
        for (let i = 0; i < selfHeadedApps.length; i++) {
            if (a.indexOf(selfHeadedApps[i]) !== -1) return false;
        }
        return true;
    }

    // User-switchable directly from the side menu: "overlay" (zero resize) or "push" (like KDE Breeze)
    property string barMode: "push"
    property bool menuOpen: false
    property bool barActive: true
    readonly property int headerH: 58
    readonly property int drawerW: 264

    // Live KDE DBus service & actions for the focused SSD window
    property int _lastPid: -1
    property string dbusService: ""
    property string dbusObjPath: ""
    property var appMenuItems: []

    readonly property string shortAppName: {
        if (!focusedWin) return "";
        const aid = (focusedWin.appId || "app").toString();
        const parts = aid.split(".");
        return (parts[parts.length - 1] || aid).toLowerCase();
    }

    readonly property string cleanSubtitle: {
        if (!focusedWin) return "";
        let t = (focusedWin.title || "").toString().trim();
        // Strip trailing " — KWrite" style duplicate app suffix
        const idx = t.lastIndexOf("—");
        if (idx > 0) t = t.slice(0, idx).trim();
        const idx2 = t.lastIndexOf(" - ");
        if (idx2 > 0 && t.slice(idx2 + 3).toLowerCase() === shortAppName) {
            t = t.slice(0, idx2).trim();
        }
        if (t.toLowerCase() === shortAppName) return "";
        return t;
    }

    onFocusedWinChanged: {
        if (!focusedWin) {
            menuOpen = false;
            return;
        }
        if (focusedWin.pid !== _lastPid) {
            menuOpen = false;
            _lastPid = focusedWin.pid || -1;
            dbusService = "";
            dbusObjPath = "";
            appMenuItems = [];
            if (needsTitleBar && _lastPid > 0) {
                probeKdeApp(_lastPid, shortAppName);
            }
        }
    }

    onNeedsTitleBarChanged: {
        if (!needsTitleBar) menuOpen = false;
        else if (focusedWin && focusedWin.pid > 0 && dbusService === "") {
            probeKdeApp(focusedWin.pid, shortAppName);
        }
    }

    function probeKdeApp(pid, appName) {
        dbusProbeProc.command = [
            "sh", "-c",
            "svc=$(busctl --user list --no-legend 2>/dev/null | awk -v p=\"$1\" '$2==p && $1 ~ /^org\\.kde\\./ {print $1; exit}'); " +
            "[ -n \"$svc\" ] || exit 0; " +
            "obj=\"/$2/MainWindow_1\"; " +
            "acts=$(busctl --user call \"$svc\" \"$obj\" org.kde.KMainWindow actions 2>/dev/null); " +
            "if [ -z \"$acts\" ]; then obj=\"/kate/MainWindow_1\"; acts=$(busctl --user call \"$svc\" \"$obj\" org.kde.KMainWindow actions 2>/dev/null); fi; " +
            "if [ -n \"$acts\" ]; then printf '%s\\n%s\\n%s\\n' \"$svc\" \"$obj\" \"$acts\"; fi",
            "--", String(pid), String(appName)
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

    // Window spans full height when the 264px left side menu is open,
    // otherwise just the crisp 48px Metro header bar!
    visible: barActive && needsTitleBar
    anchors {
        top: true
        left: true
        right: true
        bottom: menuOpen
    }
    implicitHeight: headerH
    exclusiveZone: (visible && barMode === "push") ? headerH : 0
    color: "transparent"
    WlrLayershell.layer: WlrLayer.Top
    WlrLayershell.keyboardFocus: menuOpen ? WlrKeyboardFocus.OnDemand : WlrKeyboardFocus.None

    // Dismiss backdrop when the left side menu is open
    MouseArea {
        visible: root.menuOpen
        anchors.fill: parent
        anchors.topMargin: root.headerH
        onClicked: root.menuOpen = false
    }

    // ── Exact Metro AppHeader ─────────────────────────────────────────────────
    Rectangle {
        id: hdr
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        height: root.headerH
        color: Theme.bgElev

        // Glass sheen matching Concourse PyQt6/GTK AppHeader
        Rectangle {
            visible: Theme.glassMode
            anchors.fill: parent
            gradient: Gradient {
                GradientStop { position: 0.0; color: "#14ffffff" }
                GradientStop { position: 1.0; color: "#00000000" }
            }
        }

        // Bottom hairline divider
        Rectangle {
            anchors.bottom: parent.bottom
            anchors.left: parent.left
            anchors.right: parent.right
            height: 1
            color: Theme.border
        }

        RowLayout {
            anchors.fill: parent
            anchors.leftMargin: 22
            anchors.rightMargin: 0
            spacing: 14

            // Click app name -> opens 264px Metro side menu! Drag -> opens Panorama!
            Text {
                id: nameTxt
                text: root.shortAppName
                color: (nameMa.containsMouse || root.menuOpen) ? Theme.accent : Theme.fg
                font.family: Theme.fontDisplay
                font.pixelSize: 28
                font.weight: Font.ExtraLight
                font.letterSpacing: -1.0
                Behavior on color { ColorAnimation { duration: 110 } }

                MouseArea {
                    id: nameMa
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    property real px: 0
                    property real py: 0
                    property bool dragged: false
                    onPressed: (m) => { px = m.x; py = m.y; dragged = false; }
                    onPositionChanged: (m) => {
                        if (pressed && !dragged && Math.hypot(m.x - px, m.y - py) > 10) {
                            dragged = true;
                            root.menuOpen = false;
                            root.openTasks();
                        }
                    }
                    onClicked: {
                        if (!dragged) {
                            SoundEngine.play("toggle");
                            root.menuOpen = !root.menuOpen;
                        }
                    }
                }
            }

            Text {
                visible: root.cleanSubtitle.length > 0
                text: root.cleanSubtitle
                color: Theme.fgMuted
                font.family: Theme.fontUi
                font.pixelSize: 12
                elide: Text.ElideMiddle
                Layout.maximumWidth: 420
                Layout.alignment: Qt.AlignVCenter
            }

            Item { Layout.fillWidth: true }

            // Subtle Metro action buttons (exact 30px height matching index "+ new" / tunnel "+ tab")
            Rectangle {
                visible: root.appMenuItems.some(it => it.id === "file_new")
                height: 30
                width: newLbl.implicitWidth + 28
                color: Theme.accent
                border.color: newMa.containsMouse ? Theme.fg : Theme.accent
                border.width: 1
                Layout.alignment: Qt.AlignVCenter
                Text {
                    id: newLbl
                    anchors.centerIn: parent
                    text: "+ new"
                    color: "#ffffff"
                    font.family: Theme.fontUi
                    font.pixelSize: 12
                }
                MouseArea {
                    id: newMa
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.triggerDbusAction("file_new")
                }
            }

            Rectangle {
                height: 30
                width: deckLbl.implicitWidth + 28
                color: deckMa.containsMouse ? Theme.bgHover : "transparent"
                border.color: deckMa.containsMouse ? Theme.accent : Theme.borderStrong
                border.width: 1
                Layout.alignment: Qt.AlignVCenter
                Text {
                    id: deckLbl
                    anchors.centerIn: parent
                    text: "deck"
                    color: deckMa.containsMouse ? Theme.fg : Theme.fgMuted
                    font.family: Theme.fontUi
                    font.pixelSize: 12
                }
                MouseArea {
                    id: deckMa
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: { root.menuOpen = false; root.openDeck(); }
                }
            }

            // Flush top-right minimize (–) and close (×) ONLY (exact AppHeader parity!)
            Row {
                spacing: 0
                Layout.fillHeight: true
                Layout.leftMargin: 8

                Rectangle {
                    width: 44
                    height: 34
                    anchors.top: parent.top
                    color: minMa.containsMouse ? Theme.bgHover : "transparent"
                    Text { anchors.centerIn: parent; text: "–"; color: Theme.fgMuted; font.pixelSize: 15 }
                    MouseArea {
                        id: minMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            root.menuOpen = false;
                            if (root.focusedWin && root.compositor) root.compositor.minimizeWindow(root.focusedWin.id);
                        }
                    }
                }

                Rectangle {
                    width: 44
                    height: 34
                    anchors.top: parent.top
                    color: clsMa.containsMouse ? Theme.cCrimson : "transparent"
                    Text { anchors.centerIn: parent; text: "×"; color: clsMa.containsMouse ? "#ffffff" : Theme.fgMuted; font.pixelSize: 16 }
                    MouseArea {
                        id: clsMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            root.menuOpen = false;
                            if (root.focusedWin && root.compositor) root.compositor.closeWindow(root.focusedWin.id);
                        }
                    }
                }
            }
        }
    }

    // ── 264px Full-Height Left Metro Side Menu (matching Index / Tunnel!) ─────
    Rectangle {
        id: drawer
        anchors.top: hdr.bottom
        anchors.bottom: parent.bottom
        anchors.left: parent.left
        width: root.menuOpen ? root.drawerW : 0
        clip: true
        color: Theme.bgElev
        visible: width > 1
        Behavior on width { NumberAnimation { duration: 190; easing.type: Easing.OutCubic } }

        // Crisp right border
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

            // 1) Real app menu items (from KDE DBus when available!)
            Repeater {
                model: root.appMenuItems
                delegate: Rectangle {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 48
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
                            root.menuOpen = false;
                            root.triggerDbusAction(modelData.id);
                        }
                    }
                }
            }

            // Separator between app actions and window actions
            Item {
                visible: root.appMenuItems.length > 0
                Layout.fillWidth: true
                Layout.preferredHeight: 17
                Rectangle {
                    anchors.centerIn: parent
                    width: root.drawerW - 40
                    height: 1
                    color: Theme.borderStrong
                }
            }

            // 2) Universal Concourse window controls
            Repeater {
                model: [
                    { label: "panorama / tasks", action: "tasks" },
                    { label: "global search", action: "search" },
                    { label: "split 50/50", action: "split" },
                    { label: root.barMode === "push" ? "✓  push title bar" : "○  push title bar", action: "mode" }
                ]
                delegate: Rectangle {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 48
                    color: winMa.containsMouse ? Theme.accent : "transparent"
                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        anchors.left: parent.left
                        anchors.leftMargin: 24
                        text: modelData.label
                        color: winMa.containsMouse ? "#ffffff" : Theme.fg
                        font.family: Theme.fontDisplay
                        font.pixelSize: 18
                        font.weight: Font.Light
                    }
                    MouseArea {
                        id: winMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            SoundEngine.play("press");
                            if (modelData.action === "mode") {
                                root.barMode = (root.barMode === "push") ? "overlay" : "push";
                                return;
                            }
                            root.menuOpen = false;
                            if (modelData.action === "tasks") root.openTasks();
                            else if (modelData.action === "search") root.openSearch();
                            else if (modelData.action === "split" && root.compositor) root.compositor.snapSplitHorizontal();
                        }
                    }
                }
            }

            Item { Layout.fillHeight: true }

            // Bottom separator + pinned "about" row (exact parity with Index & Tunnel!)
            Item {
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
                        root.menuOpen = false;
                        root.triggerDbusAction("help_about_app");
                    }
                }
            }
        }
    }
}
