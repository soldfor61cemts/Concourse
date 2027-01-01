import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import "."

/*
 * SsdTitleBar.qml — Global Metro Title Bar for SSD apps (KWrite, KCalc, Kate, Okular, etc.)
 *
 * Uses TWO separate Wayland layer surfaces so opening the 264px left side menu
 * NEVER changes `exclusiveZone` and NEVER shifts/jumps the app underneath:
 *   1) `headerWin` — single-edge top strip (58px), exclusiveZone: 58 ("push") or 0 ("overlay").
 *      NEVER sets anchors.bottom!
 *   2) `drawerWin` — overlay surface below header (margins.top: 58, exclusiveZone: 0,
 *      ExclusionMode.Ignore) shown only while `menuOpen` is true.
 */
Item {
    id: root

    property var compositor: null
    property bool barActive: true
    property string barMode: "push"
    property bool menuOpen: false
    readonly property int headerH: 58
    readonly property int drawerW: 264

    signal openDeck()
    signal openTasks()
    signal openSearch()

    // Apps that ship their own integrated tab bars / CSD / custom game chrome
    readonly property var selfHeadedApps: [
        "firefox", "librewolf", "zen", "floorp", "waterfox",
        "chromium", "google-chrome", "brave", "vivaldi", "microsoft-edge",
        "steam", "lutris", "heroic", "gamescope",
        "discord", "vesktop", "slack", "telegram", "signal",
        "spotify", "mpv", "obs", "blender", "gimp", "inkscape",
        "code", "vscodium", "zed", "obsidian", "jetbrains",
        "alacritty", "kitty", "foot", "wezterm", "ghostty"
    ]

    readonly property var focusedWin: {
        if (!compositor || !compositor.openWindows) return null;
        const foc = compositor.openWindows.find(w => w.focused && !w.minimized);
        if (foc) return foc;
        // Keep the bar & menu pinned while our own drawerWin holds keyboard focus!
        if (menuOpen && _lastWinId > 0) {
            return compositor.openWindows.find(w => w.id === _lastWinId && !w.minimized) || null;
        }
        return null;
    }

    readonly property bool needsTitleBar: {
        if (!focusedWin) return false;
        const t = (focusedWin.title || "").toString().toLowerCase();
        const a = (focusedWin.appId || "").toString().toLowerCase();
        if (t.indexOf("— concourse") !== -1 || a.indexOf("concourse-") === 0) return false;
        if (a.indexOf("steam_app_") === 0 || focusedWin.isFloating || t === "picture-in-picture") return false;
        for (let i = 0; i < selfHeadedApps.length; i++) {
            if (a.indexOf(selfHeadedApps[i]) !== -1) return false;
        }
        return true;
    }

    property int _lastWinId: -1
    property int _lastPid: -1
    // Source 1: Global DBusMenu (com.canonical.AppMenu.Registrar -> org.concourse.AppMenu)
    property bool hasGlobalMenu: false
    property var globalMenuItems: []
    property var menuBreadcrumb: []
    // Source 2: Fallback KDE KMainWindow DBus actions (works even for pre-existing XWayland apps!)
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
        const idx = t.lastIndexOf("—");
        if (idx > 0) t = t.slice(0, idx).trim();
        const idx2 = t.lastIndexOf(" - ");
        if (idx2 > 0 && t.slice(idx2 + 3).toLowerCase() === shortAppName) {
            t = t.slice(0, idx2).trim();
        }
        if (t.toLowerCase() === shortAppName) return "";
        return t;
    }

    function _refreshMenuSources() {
        if (!focusedWin) return;
        fetchGlobalMenu(focusedWin.pid || 0, shortAppName, 0);
        probeKdeApp(focusedWin.pid || 0, shortAppName);
    }

    onFocusedWinChanged: {
        if (!focusedWin) {
            if (!menuOpen) return;
            menuOpen = false;
            return;
        }
        if (focusedWin.id !== _lastWinId) {
            menuOpen = false;
            _lastWinId = focusedWin.id;
            _lastPid = focusedWin.pid || -1;
            hasGlobalMenu = false;
            globalMenuItems = [];
            menuBreadcrumb = [];
            dbusService = "";
            dbusObjPath = "";
            appMenuItems = [];
            if (needsTitleBar) _refreshMenuSources();
        }
    }

    onMenuOpenChanged: {
        if (menuOpen && focusedWin) {
            menuBreadcrumb = [];
            _refreshMenuSources();
        }
    }

    onNeedsTitleBarChanged: {
        if (!needsTitleBar) menuOpen = false;
        else if (focusedWin) _refreshMenuSources();
    }

    function fetchGlobalMenu(pid, appName, parentId) {
        globalMenuProc.command = [
            "python3", "-c",
            "import sys,dbus; bus=dbus.SessionBus(); obj=bus.get_object('org.concourse.AppMenu','/com/canonical/AppMenu/Registrar'); print(obj.GetMenuForApp(int(sys.argv[1]), sys.argv[2], int(sys.argv[3]), dbus_interface='org.concourse.AppMenu'))",
            String(pid || 0), String(appName || ""), String(parentId || 0)
        ];
        globalMenuProc.running = true;
    }

    function activateGlobalItem(itemId) {
        if (!focusedWin) return;
        SoundEngine.play("press");
        Quickshell.execDetached([
            "python3", "-c",
            "import sys,dbus; bus=dbus.SessionBus(); obj=bus.get_object('org.concourse.AppMenu','/com/canonical/AppMenu/Registrar'); obj.ActivateItemForApp(int(sys.argv[1]), sys.argv[2], int(sys.argv[3]), dbus_interface='org.concourse.AppMenu')",
            String(focusedWin.pid || 0), String(shortAppName || ""), String(itemId)
        ]);
    }

    Process {
        id: globalMenuProc
        stdout: SplitParser {
            splitMarker: ""
            onRead: (chunk) => {
                try {
                    const data = JSON.parse(chunk);
                    if (data && data.found) {
                        root.hasGlobalMenu = true;
                        root.globalMenuItems = data.items || [];
                    } else if (root.menuBreadcrumb.length === 0) {
                        root.hasGlobalMenu = false;
                        root.globalMenuItems = [];
                    }
                } catch (e) {}
            }
        }
    }

    // Matches by real PID first, OR by org.kde.<appName> service prefix (handles xwayland-satellite!)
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

    // ── WINDOW 1: Single-edge 58px Header (anchors.bottom is NEVER set!) ──────
    PanelWindow {
        id: headerWin
        visible: root.barActive && root.needsTitleBar
        anchors {
            top: true
            left: true
            right: true
        }
        implicitHeight: root.headerH
        exclusiveZone: (visible && root.barMode === "push") ? root.headerH : 0
        color: Theme.bgElev
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

        Rectangle {
            anchors.fill: parent
            color: Theme.bgElev

            Rectangle {
                visible: Theme.glassMode
                anchors.fill: parent
                gradient: Gradient {
                    GradientStop { position: 0.0; color: "#14ffffff" }
                    GradientStop { position: 1.0; color: "#00000000" }
                }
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
                anchors.leftMargin: 22
                anchors.rightMargin: 0
                spacing: 14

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
    }

    // ── WINDOW 2: Separate Overlay Drawer (ZERO effect on exclusiveZone!) ─────
    PanelWindow {
        id: drawerWin
        visible: root.barActive && root.needsTitleBar && (root.menuOpen || drawer.width > 1)
        anchors {
            top: true
            bottom: true
            left: true
            right: true
        }
        margins.top: root.headerH
        exclusiveZone: 0
        WlrLayershell.exclusionMode: ExclusionMode.Ignore
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.keyboardFocus: root.menuOpen ? WlrKeyboardFocus.OnDemand : WlrKeyboardFocus.None
        color: "transparent"

        MouseArea {
            anchors.fill: parent
            onClicked: root.menuOpen = false
        }

        Rectangle {
            id: drawer
            anchors.top: parent.top
            anchors.bottom: parent.bottom
            anchors.left: parent.left
            width: root.menuOpen ? root.drawerW : 0
            clip: true
            color: Theme.bgElev
            Behavior on width { NumberAnimation { duration: 190; easing.type: Easing.OutCubic } }

            Rectangle {
                anchors.top: parent.top
                anchors.bottom: parent.bottom
                anchors.right: parent.right
                width: 1
                color: Theme.borderStrong
            }

            ColumnLayout {
                anchors.fill: parent
                anchors.topMargin: 18
                anchors.bottomMargin: 20
                spacing: 0

                Rectangle {
                    visible: root.hasGlobalMenu && root.menuBreadcrumb.length > 0
                    Layout.fillWidth: true
                    Layout.preferredHeight: 42
                    color: backMa.containsMouse ? Theme.accent : "transparent"
                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        anchors.left: parent.left
                        anchors.leftMargin: 24
                        text: "‹  " + (root.menuBreadcrumb.length > 0 ? root.menuBreadcrumb[root.menuBreadcrumb.length - 1].label.toLowerCase() : "back")
                        color: backMa.containsMouse ? "#ffffff" : Theme.accent
                        font.family: Theme.fontDisplay
                        font.pixelSize: 15
                    }
                    MouseArea {
                        id: backMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            SoundEngine.play("tick");
                            const next = root.menuBreadcrumb.slice(0, -1);
                            root.menuBreadcrumb = next;
                            const parentId = next.length > 0 ? next[next.length - 1].id : 0;
                            if (root.focusedWin) root.fetchGlobalMenu(root.focusedWin.pid || 0, root.shortAppName, parentId);
                        }
                    }
                }

                Flickable {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    clip: true
                    contentWidth: width
                    contentHeight: menuCol.implicitHeight

                    Column {
                        id: menuCol
                        width: parent.width
                        spacing: 0

                        // 1A) Live Global AppMenu items (with submenu drill-down!)
                        Repeater {
                            model: root.hasGlobalMenu ? root.globalMenuItems : []
                            delegate: Item {
                                width: menuCol.width
                                height: modelData.type === "separator" ? 17 : 44

                                Rectangle {
                                    visible: modelData.type === "separator"
                                    anchors.centerIn: parent
                                    width: menuCol.width - 40
                                    height: 1
                                    color: Theme.borderStrong
                                }

                                Rectangle {
                                    visible: modelData.type !== "separator"
                                    anchors.fill: parent
                                    color: (gMa.containsMouse && modelData.enabled) ? Theme.accent : "transparent"

                                    Text {
                                        anchors.verticalCenter: parent.verticalCenter
                                        anchors.left: parent.left
                                        anchors.leftMargin: 24
                                        anchors.right: subArrow.left
                                        anchors.rightMargin: 8
                                        elide: Text.ElideRight
                                        text: ((modelData.toggleType ? (modelData.checked ? "✓  " : "○  ") : "") + modelData.label).toLowerCase()
                                        color: !modelData.enabled ? Theme.fgDim : (gMa.containsMouse ? "#ffffff" : Theme.fg)
                                        font.family: Theme.fontDisplay
                                        font.pixelSize: 17
                                        font.weight: Font.Light
                                    }

                                    Text {
                                        id: subArrow
                                        visible: Boolean(modelData.hasSubmenu)
                                        anchors.verticalCenter: parent.verticalCenter
                                        anchors.right: parent.right
                                        anchors.rightMargin: 20
                                        text: "›"
                                        color: gMa.containsMouse ? "#ffffff" : Theme.fgMuted
                                        font.pixelSize: 18
                                    }

                                    MouseArea {
                                        id: gMa
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        enabled: Boolean(modelData.enabled)
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: {
                                            if (modelData.hasSubmenu) {
                                                SoundEngine.play("tick");
                                                const next = root.menuBreadcrumb.slice();
                                                next.push({ id: modelData.id, label: modelData.label });
                                                root.menuBreadcrumb = next;
                                                if (root.focusedWin) root.fetchGlobalMenu(root.focusedWin.pid || 0, root.shortAppName, modelData.id);
                                            } else {
                                                root.menuOpen = false;
                                                root.activateGlobalItem(modelData.id);
                                            }
                                        }
                                    }
                                }
                            }
                        }

                        // 1B) Fallback KDE KMainWindow DBus actions (works even through xwayland-satellite!)
                        Repeater {
                            model: (!root.hasGlobalMenu) ? root.appMenuItems : []
                            delegate: Rectangle {
                                width: menuCol.width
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
                                        root.menuOpen = false;
                                        root.triggerDbusAction(modelData.id);
                                    }
                                }
                            }
                        }

                        Item {
                            visible: (root.hasGlobalMenu && root.globalMenuItems.length > 0) || (!root.hasGlobalMenu && root.appMenuItems.length > 0)
                            width: menuCol.width
                            height: 17
                            Rectangle {
                                anchors.centerIn: parent
                                width: menuCol.width - 40
                                height: 1
                                color: Theme.borderStrong
                            }
                        }

                        // 2) Universal Concourse window controls
                        Repeater {
                            model: root.menuBreadcrumb.length === 0 ? [
                                { label: "panorama / tasks", action: "tasks" },
                                { label: "global search", action: "search" },
                                { label: "split 50/50", action: "split" },
                                { label: root.barMode === "push" ? "✓  push title bar" : "○  push title bar", action: "mode" }
                            ] : []
                            delegate: Rectangle {
                                width: menuCol.width
                                height: 48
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
                    }
                }

                Item {
                    visible: root.dbusService.length > 0 && !root.hasGlobalMenu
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
                    visible: root.dbusService.length > 0 && !root.hasGlobalMenu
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
}
