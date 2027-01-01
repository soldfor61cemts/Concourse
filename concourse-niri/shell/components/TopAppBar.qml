import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Wayland
import "."

/*
 * TopAppBar.qml — Zero-Resize Universal App Chrome for Concourse (Niri)
 *
 * KEY FIX: `exclusiveZone` is ALWAYS 0!
 * Toggling exclusiveZone between 0 and 36 forced Niri to resize EVERY window on
 * the workspace whenever Alt+Tabbing between Metro and non-Metro apps.
 *
 * Universal app rule (`appChromeMode`):
 *   - "native"      -> Concourse apps (own 58px AppHeader + push drawer). Top bar completely hidden.
 *   - "self-headed" -> Apps with their own integrated tab bar / CSD / game chrome
 *                      (Firefox, Chrome, Steam, Discord, VS Code, Spotify, games, floating PiP, etc.).
 *                      Full-bleed 1920x1080 with ZERO redundant bar. Moving cursor to the exact
 *                      top edge (2px hot strip) slides down a slim floating overlay if you ever need
 *                      quick deck/tasks/search/–/× — never resizing the window underneath.
 *   - "overlay"     -> Bare / legacy 3rd-party apps without rich own chrome.
 *                      Subtle 2px top accent hairline; hovering the top edge smoothly drops down
 *                      the floating Concourse bar (exclusiveZone still 0 — zero resize!).
 */
PanelWindow {
    id: root

    property var compositor: null
    property bool active: false

    signal openDeck()
    signal openTasks()
    signal openSearch()

    // Universal rule lists (lowercase substring match on appId)
    readonly property var selfHeadedApps: [
        "firefox", "librewolf", "zen", "floorp", "waterfox",
        "chromium", "google-chrome", "brave", "vivaldi", "microsoft-edge",
        "steam", "lutris", "heroic", "gamescope",
        "discord", "vesktop", "slack", "telegram", "signal",
        "spotify", "vlc", "mpv", "obs", "blender", "gimp", "inkscape",
        "code", "vscodium", "zed", "obsidian", "jetbrains",
        "konsole", "kitty", "alacritty", "foot", "wezterm", "ghostty",
        "libreoffice", "nautilus", "dolphin", "thunar"
    ]

    readonly property var focusedWin: {
        if (!compositor || !compositor.openWindows) return null;
        const foc = compositor.openWindows.find(w => w.focused && !w.minimized);
        if (foc) return foc;
        if (compositor.lastFocusedWinId > 0) {
            const last = compositor.openWindows.find(w => w.id === compositor.lastFocusedWinId && !w.minimized);
            if (last) return last;
        }
        return compositor.openWindows.find(w => !w.minimized) || null;
    }

    readonly property string chromeMode: {
        if (!focusedWin) return "native";
        const t = (focusedWin.title || "").toString().toLowerCase();
        const a = (focusedWin.appId || "").toString().toLowerCase();
        // 1) Native Concourse apps always own their full 58px header
        if (t.indexOf("— concourse") !== -1 || a.indexOf("concourse-") === 0) return "native";
        // 2) Games & floating PiP/dialogs stay completely unobstructed
        if (a.indexOf("steam_app_") === 0 || focusedWin.isFloating || t === "picture-in-picture") return "self-headed";
        // 3) Apps with integrated tab bars / CSD / custom window controls
        for (let i = 0; i < selfHeadedApps.length; i++) {
            if (a.indexOf(selfHeadedApps[i]) !== -1) return "self-headed";
        }
        // 4) Everything else gets the floating top-edge overlay bar (zero resize!)
        return "overlay";
    }

    property bool barShown: true
    property bool edgeHovered: false
    property bool barHovered: false

    Timer {
        id: hideDelayTimer
        interval: 260
        repeat: false
        onTriggered: {
            if (!root.edgeHovered && !root.barHovered) {
                root.revealed = false;
            }
        }
    }

    property bool revealed: false
    onEdgeHoveredChanged: {
        if (edgeHovered) { hideDelayTimer.stop(); revealed = true; }
        else hideDelayTimer.restart();
    }
    onBarHoveredChanged: {
        if (barHovered) { hideDelayTimer.stop(); revealed = true; }
        else hideDelayTimer.restart();
    }
    onFocusedWinChanged: {
        if (chromeMode === "native") {
            revealed = false;
            edgeHovered = false;
            barHovered = false;
        }
    }

    readonly property bool isNonNative: barShown && focusedWin !== null && chromeMode !== "native"
    // Window stays mapped ONLY as a razor-thin 4px hot strip when collapsed,
    // expanding to 36px floating overlay on top-edge hover — ALWAYS exclusiveZone: 0!
    visible: isNonNative
    anchors { top: true; left: true; right: true }
    implicitHeight: revealed ? 36 : 4
    exclusiveZone: 0
    color: "transparent"
    WlrLayershell.layer: WlrLayer.Top
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

    // Subtle 2px top accent hairline ONLY for bare/legacy ("overlay") apps so you know
    // the edge-peek Concourse bar is available without cluttering Firefox/Steam/games.
    Rectangle {
        visible: root.chromeMode === "overlay" && !root.revealed
        anchors.top: parent.top
        anchors.horizontalCenter: parent.horizontalCenter
        width: 120
        height: 2
        color: Theme.accent
        opacity: 0.65
    }

    // Invisible 4px top-edge hover zone across the full width
    MouseArea {
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        height: 4
        hoverEnabled: true
        onEntered: root.edgeHovered = true
        onExited: root.edgeHovered = false
    }

    // Floating overlay bar (slides cleanly over the top 36px with ZERO window resize!)
    Rectangle {
        id: barSurface
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        height: 36
        color: Theme.bgElev
        opacity: root.revealed ? 0.98 : 0.0
        y: root.revealed ? 0 : -36
        Behavior on y { NumberAnimation { duration: 150; easing.type: Easing.OutCubic } }
        Behavior on opacity { NumberAnimation { duration: 120; easing.type: Easing.OutCubic } }
        enabled: root.revealed

        MouseArea {
            anchors.fill: parent
            hoverEnabled: true
            acceptedButtons: Qt.NoButton
            onEntered: root.barHovered = true
            onExited: root.barHovered = false
        }

        // Subtle glass sheen matching Concourse AppHeader
        Rectangle {
            visible: Theme.glassMode
            anchors.fill: parent
            gradient: Gradient {
                GradientStop { position: 0.0; color: "#14ffffff" }
                GradientStop { position: 1.0; color: "#00000000" }
            }
        }

        // Crisp accent hairline divider
        Rectangle {
            anchors.bottom: parent.bottom
            anchors.left: parent.left
            anchors.right: parent.right
            height: 1
            color: Theme.accent
            opacity: 0.8
        }

        RowLayout {
            anchors.fill: parent
            anchors.leftMargin: 20
            anchors.rightMargin: 0
            spacing: 14

            Text {
                text: root.focusedWin ? (root.focusedWin.title || root.focusedWin.appId || "app").toLowerCase() : "concourse"
                color: nameMa.containsMouse ? Theme.accent : Theme.fg
                font.family: Theme.fontDisplay
                font.pixelSize: 15
                font.weight: Font.ExtraLight
                elide: Text.ElideRight
                Layout.maximumWidth: 460
                Behavior on color { ColorAnimation { duration: 110 } }

                MouseArea {
                    id: nameMa
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    property real px: 0
                    property real py: 0
                    onPressed: (m) => { px = m.x; py = m.y; }
                    onPositionChanged: (m) => {
                        if (pressed && Math.hypot(m.x - px, m.y - py) > 10) {
                            root.revealed = false;
                            root.openTasks();
                        }
                    }
                    onClicked: {
                        root.revealed = false;
                        root.openTasks();
                    }
                }
            }

            Rectangle { width: 1; height: 14; color: Theme.borderStrong }

            Text {
                text: "deck"
                color: deckMa.containsMouse ? Theme.accent : Theme.fgMuted
                font.family: Theme.fontDisplay
                font.pixelSize: 12
                MouseArea {
                    id: deckMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                    onClicked: { root.revealed = false; root.openDeck(); }
                }
            }
            Text {
                text: "tasks"
                color: tasksMa.containsMouse ? Theme.accent : Theme.fgMuted
                font.family: Theme.fontDisplay
                font.pixelSize: 12
                MouseArea {
                    id: tasksMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                    onClicked: { root.revealed = false; root.openTasks(); }
                }
            }
            Text {
                text: "search"
                color: srchMa.containsMouse ? Theme.accent : Theme.fgMuted
                font.family: Theme.fontDisplay
                font.pixelSize: 12
                MouseArea {
                    id: srchMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                    onClicked: { root.revealed = false; root.openSearch(); }
                }
            }

            Item { Layout.fillWidth: true }

            // Flush top-right minimize (–) and close (×) ONLY (exact match to Concourse AppHeader!)
            Row {
                spacing: 0
                Layout.fillHeight: true

                Rectangle {
                    width: 44; height: 35
                    color: minMa.containsMouse ? Theme.bgHover : "transparent"
                    Text { anchors.centerIn: parent; text: "–"; color: Theme.fg; font.pixelSize: 15 }
                    MouseArea {
                        id: minMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            root.revealed = false;
                            if (root.focusedWin && root.compositor) {
                                root.compositor.minimizeWindow(root.focusedWin.id);
                            }
                        }
                    }
                }

                Rectangle {
                    width: 44; height: 35
                    color: clsMa.containsMouse ? Theme.cCrimson : "transparent"
                    Text { anchors.centerIn: parent; text: "×"; color: clsMa.containsMouse ? "#ffffff" : Theme.fg; font.pixelSize: 16 }
                    MouseArea {
                        id: clsMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            root.revealed = false;
                            if (root.focusedWin && root.compositor) {
                                root.compositor.closeWindow(root.focusedWin.id);
                            }
                        }
                    }
                }
            }
        }
    }
}
