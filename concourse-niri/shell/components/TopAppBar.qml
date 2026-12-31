import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Wayland
import "."

/*
 * TopAppBar.qml
 * Universal Concourse top bar automatically shown for 3rd-party (non-Concourse) apps!
 * - Reserves 36px (exclusiveZone: 36) so Niri tiles every 3rd-party window right below it
 * - Auto-hides on Deck, Desktop, Panorama, Search, All Apps, and Concourse native apps (no double bars!)
 * - Left: clickable/draggable app name (opens Panorama or menu) + deck / tasks / search links
 * - Top-right flush: minimize (–) and close (×) ONLY
 */
PanelWindow {
    id: root

    property var compositor: null
    property bool active: false

    signal openDeck()
    signal openTasks()
    signal openSearch()

    readonly property var focusedWin: {
        if (!compositor || !compositor.openWindows) return null;
        const foc = compositor.openWindows.find(w => w.focused && !w.minimized);
        if (foc) return foc;
        // Keep last active window steady while overlays (Deck/Search/Panorama) hold keyboard focus!
        if (compositor.lastFocusedWinId > 0) {
            const last = compositor.openWindows.find(w => w.id === compositor.lastFocusedWinId && !w.minimized);
            if (last) return last;
        }
        return compositor.openWindows.find(w => !w.minimized) || null;
    }

    readonly property bool isConcourseApp: {
        if (!focusedWin) return false;
        const t = (focusedWin.title || "").toString();
        const a = (focusedWin.appId || "").toString();
        return t.indexOf("— concourse") !== -1 || a.indexOf("concourse-") === 0;
    }

    // Instant show/hide on 3rd-party apps ONLY:
    //  - Completely gone (0px) on Metro apps & empty Desktop
    //  - Stays mapped behind full-screen WlrLayer.Overlay views (Deck/Panorama/Search/All Apps)
    //    so 3rd-party windows NEVER resize when opening/closing overlays!
    property bool barShown: true
    visible: barShown && focusedWin !== null && !isConcourseApp
    anchors { top: true; left: true; right: true }
    implicitHeight: 36
    exclusiveZone: visible ? 36 : 0
    color: Theme.bgElev
    WlrLayershell.layer: WlrLayer.Top

    property int _lastWinId: -1
    property string _lastTitle: "concourse"
    readonly property bool isTunnel: focusedWin !== null && (
        (focusedWin.appId || "").toLowerCase().indexOf("alacritty") !== -1
        || (focusedWin.appId || "").toLowerCase().indexOf("kitty") !== -1
        || (focusedWin.title || "").toLowerCase() === "tunnel"
    )

    onFocusedWinChanged: {
        if (!focusedWin) return;
        const newTitle = (focusedWin.title || focusedWin.appId || "app").toLowerCase();
        if (newTitle !== _lastTitle) _lastTitle = newTitle;
        // ONLY animate when the actual window ID changes — NEVER on 1.2s JSON refresh polls!
        if (focusedWin.id !== _lastWinId) {
            _lastWinId = focusedWin.id;
            _barScaleY = 0.90;
            barExpandAnim.restart();
        }
    }
    NumberAnimation {
        id: barExpandAnim
        target: root
        property: "_barScaleY"
        to: 1.0
        duration: 180
        easing.type: Easing.OutCubic
    }

    property real _barScaleY: 1.0
    Rectangle {
        anchors.fill: parent
        color: Theme.bgElev
        opacity: 1.0
        transform: Scale { origin.y: 0; yScale: root._barScaleY }

        // Smooth glass sheen matching Concourse PyQt6 AppHeader!
        Rectangle {
            visible: Theme.glassMode
            anchors.fill: parent
            gradient: Gradient {
                GradientStop { position: 0.0; color: "#14ffffff" }
                GradientStop { position: 1.0; color: "#00000000" }
            }
        }

        // Bottom crisp hairline divider
        Rectangle {
            anchors.bottom: parent.bottom
            anchors.left: parent.left
            anchors.right: parent.right
            height: 1
            color: Theme.accent
            opacity: 0.75
        }

        RowLayout {
            anchors.fill: parent
            anchors.leftMargin: 20
            anchors.rightMargin: 0
            spacing: 14
            opacity: 1.0
            enabled: root.barShown

            // App name (renders bold Metro "tunnel" header for Alacritty!)
            Text {
                id: nameTxt
                text: root.isTunnel ? "tunnel" : (root.focusedWin ? (root.focusedWin.title || root.focusedWin.appId || "app").toLowerCase() : root._lastTitle)
                color: nameMa.containsMouse ? Theme.accent : Theme.fg
                font.family: Theme.fontDisplay
                font.pixelSize: root.isTunnel ? 22 : 16
                font.weight: Font.ExtraLight
                font.letterSpacing: root.isTunnel ? -0.8 : 0.0
                elide: Text.ElideRight
                Layout.maximumWidth: 420
                Behavior on color { ColorAnimation { duration: 120 } }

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
                            root.openTasks();
                        }
                    }
                    onClicked: root.openTasks()
                }
            }

            // Accent shell/cwd subtitle for standalone Alacritty/Kitty (never duplicate "tunnel"!)
            Text {
                readonly property string rawSub: root.focusedWin ? (root.focusedWin.title || "").toString().trim() : ""
                readonly property bool isDup: rawSub === "" || rawSub.toLowerCase() === "tunnel" || rawSub.toLowerCase() === "alacritty" || rawSub.toLowerCase() === "kitty"
                visible: root.isTunnel && !isDup
                text: rawSub.toLowerCase()
                color: Theme.accent
                font.family: Theme.fontDisplay
                font.pixelSize: 11
                elide: Text.ElideRight
                Layout.maximumWidth: 260
            }

            Rectangle { width: 1; height: 14; color: Theme.borderStrong }

            // Quick universal escape links (always 1 click away from any 3rd-party app!)
            Text {
                text: "deck"
                color: deckMa.containsMouse ? Theme.accent : Theme.fgMuted
                font.family: Theme.fontDisplay
                font.pixelSize: 12
                MouseArea { id: deckMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.openDeck() }
            }
            Text {
                text: "tasks"
                color: tasksMa.containsMouse ? Theme.accent : Theme.fgMuted
                font.family: Theme.fontDisplay
                font.pixelSize: 12
                MouseArea { id: tasksMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.openTasks() }
            }
            Text {
                text: "search"
                color: srchMa.containsMouse ? Theme.accent : Theme.fgMuted
                font.family: Theme.fontDisplay
                font.pixelSize: 12
                MouseArea { id: srchMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.openSearch() }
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
