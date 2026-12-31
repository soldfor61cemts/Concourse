import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Wayland
import "."

/*
 * TaskSwitcher.qml
 * Spatial Task Strip (Alt+Tab) with our own editorial Metro identity:
 * - Horizontal card strip with hairline 1px borders and Plane index badges (01/02/03)
 * - Tactile tick sound when cycling
 * - Direct focus, snap, and close actions
 */
PanelWindow {
    id: root

    property var compositor: null
    property var runningBuiltinApps: []
    property bool open: false
    property int selectedIndex: 0

    readonly property var combinedTasks: {
        const out = [];
        for (let i = 0; i < runningBuiltinApps.length; i++) {
            const name = runningBuiltinApps[i];
            out.push({ id: "builtin:" + name, isBuiltin: true, builtinName: name, title: name, appId: "concourse", plane: compositor ? compositor.activeWorkspace : 1, focused: false });
        }
        const wins = compositor ? compositor.openWindows : [];
        for (let j = 0; j < wins.length; j++) out.push(wins[j]);
        return out;
    }

    signal dismissed()
    signal openBuiltin(string name)
    signal closeBuiltin(string name)
    signal pinToDock(string title, string appId)

    property bool draggingCard: false
    property string dragTitle: ""
    property string dragAppId: ""
    property bool overPinZone: false

    visible: open
    anchors {
        top: true
        bottom: true
        left: true
        right: true
    }
    color: Theme.isDark ? "#f2050a08" : "#f2e8efed"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive

    onOpenChanged: {
        if (open) {
            focusTimer.restart();
            selectedIndex = Math.min(selectedIndex, Math.max(0, combinedTasks.length - 1));
        }
    }

    Timer {
        id: focusTimer
        interval: 40
        repeat: false
        onTriggered: keyTrap.forceActiveFocus()
    }

    function splitShareFor(idx) {
        const list = combinedTasks;
        const vis = [];
        let total = 0;
        for (let i = 0; i < list.length; i++) {
            const f = cardVisibleFraction(i);
            if (f > 0.10) {
                vis.push({ idx: i, frac: f });
                total += f;
            }
        }
        if (vis.length >= 2 && total > 0) {
            const found = vis.find(v => v.idx === idx);
            if (!found) return { active: false, pct: 0, isSplit: true };
            // Normalize strictly over the 2 cards that will actually split!
            const a = vis[0], b = vis[1];
            const pairTotal = a.frac + b.frac;
            if (idx === a.idx) return { active: true, pct: Math.round((a.frac / pairTotal) * 100), isSplit: true };
            if (idx === b.idx) return { active: true, pct: Math.round((b.frac / pairTotal) * 100), isSplit: true };
            return { active: false, pct: 0, isSplit: true };
        }
        const f = cardVisibleFraction(idx);
        return { active: idx === selectedIndex, pct: Math.round(f * 100), isSplit: false };
    }

    function cardVisibleFraction(idx) {
        const cw = Math.max(360, Math.round(cardStrip.width * 0.62));
        const stride = cw + 24;
        const cardX = 36 + idx * stride - cardStrip.contentX;
        const visL = Math.max(0, cardX);
        const visR = Math.min(cardStrip.width, cardX + cw);
        const visW = Math.max(0, visR - visL);
        return cw > 0 ? visW / cw : 0;
    }

    function commitRatioSplit() {
        const list = combinedTasks;
        if (list.length === 0) {
            if (compositor && compositor.hasConcourse) compositor.panoramaRelease();
            dismissed();
            return;
        }
        // Compute visibility of every card in the viewport
        const vis = [];
        for (let i = 0; i < list.length; i++) {
            const frac = cardVisibleFraction(i);
            if (frac > 0.10) vis.push({ idx: i, item: list[i], frac: frac });
        }
        if (compositor && (compositor.hasNiri || compositor.hasConcourse) && vis.length >= 2 && !vis[0].item.isBuiltin && !vis[1].item.isBuiltin) {
            const total = vis[0].frac + vis[1].frac;
            const ratio = Math.max(0.22, Math.min(0.78, vis[0].frac / total));
            compositor.panoramaRelease();
            compositor.splitPair(vis[0].item.id, vis[1].item.id, ratio);
            SoundEngine.play("snap");
            dismissed();
            return;
        }
        commit();
    }

    function cycle(dir) {
        const list = combinedTasks;
        if (list.length === 0) return;
        selectedIndex = (selectedIndex + dir + list.length) % list.length;
        SoundEngine.play("tick");
    }

    function commit() {
        const list = combinedTasks;
        if (list.length > 0 && selectedIndex < list.length) {
            const item = list[selectedIndex];
            if (item.isBuiltin) openBuiltin(item.builtinName);
            else compositor.focusWindow(item.id);
        }
        if (compositor && compositor.hasConcourse) compositor.panoramaRelease();
        dismissed();
    }

    // Click backdrop to dismiss
    MouseArea {
        anchors.fill: parent
        onClicked: {
            if (root.compositor && root.compositor.hasConcourse) root.compositor.panoramaRelease();
            root.dismissed();
        }
    }

    // Keyboard handler (always captures Enter / Tab / Arrows / Esc cleanly!)
    Item {
        id: keyTrap
        anchors.fill: parent
        focus: root.open
        Keys.onReturnPressed: (ev) => { root.commitRatioSplit(); ev.accepted = true; }
        Keys.onEnterPressed: (ev) => { root.commitRatioSplit(); ev.accepted = true; }
        Keys.onPressed: (ev) => {
            if (ev.key === Qt.Key_Escape) {
                if (root.compositor && root.compositor.hasConcourse) root.compositor.panoramaRelease();
                root.dismissed();
                ev.accepted = true;
            } else if (ev.key === Qt.Key_Tab || ev.key === Qt.Key_Right || ev.key === Qt.Key_L) {
                root.cycle(ev.modifiers & Qt.ShiftModifier ? -1 : 1);
                ev.accepted = true;
            } else if (ev.key === Qt.Key_Left || ev.key === Qt.Key_H) {
                root.cycle(-1);
                ev.accepted = true;
            } else if (ev.key === Qt.Key_Return || ev.key === Qt.Key_Enter || ev.key === Qt.Key_Space) {
                root.commitRatioSplit();
                ev.accepted = true;
            }
        }
    }

    // Exact pixel match of preview.py's clean WP7 Panorama view!
    Rectangle {
        anchors.fill: parent
        gradient: Gradient {
            GradientStop { position: 0.0; color: Theme.isDark ? "#061a0e" : "#eef4f1" }
            GradientStop { position: 0.25; color: Theme.isDark ? "#040f08" : "#e6eeea" }
            GradientStop { position: 1.0; color: Theme.isDark ? "#020604" : "#dde7e2" }
        }

        // Crisp white WP7 Panorama title with instant parallax offset (-0.22x strip speed, zero lag!)
        Text {
            id: panoTitle
            x: Math.max(-60, 36 - cardStrip.contentX * 0.22)
            y: 16
            text: "panorama"
            color: Theme.isDark ? "#ffffff" : "#111111"
            font.family: Theme.fontDisplay
            font.pixelSize: 56
            font.weight: Font.ExtraLight
            font.letterSpacing: -1.6
        }

        // Top-right subtle mono hint + native Niri live Overview toggle
        Row {
            anchors.top: parent.top
            anchors.right: parent.right
            anchors.topMargin: 44
            anchors.rightMargin: 36
            spacing: 18
            Text {
                visible: root.compositor && root.compositor.hasNiri
                text: "live overview ↗"
                color: ovMa.containsMouse ? Theme.accent : "#8aa096"
                font.family: Theme.fontMono
                font.pixelSize: 10
                MouseArea {
                    id: ovMa
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        root.dismissed();
                        root.compositor.toggleOverview();
                    }
                }
            }
            Text {
                text: "scroll / tab cycle  ·  click focus  ·  enter split by visible ratio  ·  esc cancel"
                color: "#8aa096"
                font.family: Theme.fontMono
                font.pixelSize: 10
            }
        }

        // Wheel anywhere on Panorama scrolls smoothly (no fight with highlightMoveDuration!)
        MouseArea {
            anchors.fill: parent
            acceptedButtons: Qt.NoButton
            z: 40
            onWheel: (wheel) => {
                const delta = Math.abs(wheel.angleDelta.y) >= Math.abs(wheel.angleDelta.x) ? wheel.angleDelta.y : wheel.angleDelta.x;
                const maxX = Math.max(0, cardStrip.contentWidth - cardStrip.width);
                cardStrip.contentX = Math.max(0, Math.min(maxX, cardStrip.contentX - delta * 2.0));
                wheel.accepted = true;
            }
        }

        // Empty state
        Text {
            visible: root.combinedTasks.length === 0
            anchors.centerIn: parent
            text: "no running windows or apps — open one from the deck."
            color: "#8aa096"
            font.family: Theme.fontUi
            font.pixelSize: 18
            font.weight: Font.Light
        }

        // Clean full-height Panorama strip (62% width, 24px gap, 96px top band — matches preview.py!)
        ListView {
            id: cardStrip
            visible: root.combinedTasks.length > 0
            x: 0; y: 96
            width: parent.width
            height: parent.height - 124
            leftMargin: 36
            rightMargin: 36
            orientation: ListView.Horizontal
            spacing: 24
            clip: true
            model: root.combinedTasks
            currentIndex: root.selectedIndex
            highlightMoveDuration: 240

            delegate: Rectangle {
                id: panoCard
                readonly property var share: root.splitShareFor(index)
                readonly property bool isFoc: share.active
                readonly property int cardW: Math.max(360, Math.round(cardStrip.width * 0.62))
                width: cardW
                height: cardStrip.height
                color: Theme.isDark ? "#0d1512" : "#f6f8f7"
                border.width: isFoc ? 2 : 1
                border.color: isFoc ? Theme.accent : (Theme.isDark ? "#283831" : "#c8d2ce")

                // Top 80px glass sheen (exact match to preview.py!)
                Rectangle {
                    anchors.top: parent.top
                    anchors.left: parent.left
                    anchors.right: parent.right
                    height: 80
                    gradient: Gradient {
                        GradientStop { position: 0.0; color: panoCard.isFoc ? "#1cffffff" : "#0cffffff" }
                        GradientStop { position: 1.0; color: "#00000000" }
                    }
                }

                // Large WP7 app card title (top-left, right inside the glass sheen!)
                Text {
                    x: 32; y: 38
                    width: parent.width - 110
                    text: modelData.title.toLowerCase()
                    color: panoCard.isFoc ? (Theme.isDark ? "#ffffff" : "#111111") : (Theme.isDark ? "#9ab0a5" : "#556660")
                    font.family: Theme.fontDisplay
                    font.pixelSize: 38
                    font.weight: Font.ExtraLight
                    font.letterSpacing: -1.0
                    elide: Text.ElideRight
                }

                // Mono subtitle showing minimized badge or exact normalized split share (sums to 100%!)
                Text {
                    x: 32; y: 98
                    text: modelData.minimized
                          ? "minimized  ·  click to restore"
                          : (panoCard.share.isSplit
                             ? (panoCard.share.active ? ("split share: " + panoCard.share.pct + "%  ·  " + panoCard.width + "×" + panoCard.height) : "off-screen")
                             : ("visible: " + panoCard.share.pct + "%  ·  " + panoCard.width + "×" + panoCard.height))
                    color: modelData.minimized ? Theme.cAmber : (panoCard.isFoc ? Theme.accent : "#5f7068")
                    font.family: Theme.fontMono
                    font.pixelSize: 10
                }

                // Subtle top-right close ×
                Rectangle {
                    anchors.top: parent.top
                    anchors.right: parent.right
                    anchors.topMargin: 16
                    anchors.rightMargin: 16
                    width: 30; height: 26
                    color: closeMa.containsMouse ? Theme.cCrimson : "transparent"
                    Text {
                        anchors.centerIn: parent
                        text: "×"
                        color: closeMa.containsMouse ? "#ffffff" : "#5f7068"
                        font.pixelSize: 15
                    }
                    MouseArea {
                        id: closeMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            if (modelData.isBuiltin) root.closeBuiltin(modelData.builtinName);
                            else compositor.closeWindow(modelData.id);
                        }
                    }
                }

                // Subtle bottom-right split action (only when 2+ apps open)
                Text {
                    visible: root.combinedTasks.length >= 2
                    anchors.bottom: parent.bottom
                    anchors.right: parent.right
                    anchors.bottomMargin: 20
                    anchors.rightMargin: 28
                    text: "apply split ↗"
                    color: snapMa.containsMouse ? Theme.accent : "#5f7068"
                    font.family: Theme.fontMono
                    font.pixelSize: 10
                    MouseArea {
                        id: snapMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.commitRatioSplit()
                    }
                }

                MouseArea {
                    id: cardMa
                    anchors.fill: parent
                    z: -1
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    property real pressY: 0
                    onEntered: {
                        if (root.selectedIndex !== index) {
                            root.selectedIndex = index;
                            SoundEngine.play("tick");
                        }
                    }
                    onPressed: (mouse) => {
                        pressY = mouse.y;
                    }
                    onPositionChanged: (mouse) => {
                        if (pressed && (mouse.y - pressY) > 28) {
                            root.draggingCard = true;
                            root.dragTitle = modelData.title || "app";
                            root.dragAppId = modelData.appId || "app";
                            const globalY = mapToItem(root.contentItem, mouse.x, mouse.y).y;
                            root.overPinZone = globalY >= (root.height - 92);
                        }
                    }
                    onReleased: {
                        if (root.draggingCard) {
                            if (root.overPinZone) {
                                SoundEngine.play("snap");
                                root.pinToDock(root.dragTitle, root.dragAppId);
                            }
                            root.draggingCard = false;
                            root.overPinZone = false;
                            return;
                        }
                        root.selectedIndex = index;
                        root.commit();
                    }
                }
            }
        }

        // Bottom "pin to dock" drop zone (appears when dragging a Panorama card downward!)
        Rectangle {
            visible: root.draggingCard
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            height: 84
            color: root.overPinZone ? Theme.accent : "#ee0a1410"
            border.width: root.overPinZone ? 0 : 1
            border.color: Theme.accent
            z: 90

            Text {
                anchors.centerIn: parent
                text: root.overPinZone ? ("release to pin '" + root.dragTitle.toLowerCase() + "' to dock") : "↓  drag here to pin to dock"
                color: "#ffffff"
                font.family: Theme.fontDisplay
                font.pixelSize: 22
                font.weight: Font.Light
                font.letterSpacing: -0.5
            }
        }
    }
}
