import QtQuick
import "."

/*
 * LiveTile.qml
 * Refined Metro / Concourse Live Tile:
 * - Zero border-radius, flat or smooth continuous glass depth
 * - Size spans: "small" (1x1), "medium" (2x2), "wide" (4x2), "large" (4x4)
 * - WP 3D edge-tilt press feedback
 * - Optional custom live content via default property
 */
Item {
    id: root

    property string size: "medium"      // small | medium | wide | large
    property string label: ""
    property string glyph: ""
    property string badge: ""
    property color tileColor: Theme.accent
    property color textColor: "#ffffff"
    property bool useBorder: false
    property bool enableFlip: false
    property string flipText: ""
    property string flipSub: ""
    property bool resizable: true
    property bool kbFocused: false
    property bool _flipped: false
    property real _flipAngle: 0

    default property alias liveContent: contentLayer.data

    signal clicked()
    signal resizeRequested()

    function cycleSize() {
        if (!resizable) return;
        const order = ["small", "medium", "wide"];
        const idx = order.indexOf(size);
        size = order[(idx + 1) % order.length];
        SoundEngine.play("tick");
        pressScale = 0.94;
        restoreScaleTimer.restart();
        resizeRequested();
    }

    Timer {
        id: holdResizeTimer
        interval: 420
        repeat: false
        onTriggered: {
            mouse._holdTriggered = true;
            root.cycleSize();
        }
    }

    Timer {
        id: restoreScaleTimer
        interval: 120
        repeat: false
        onTriggered: root.pressScale = 1.0
    }

    Timer {
        interval: 4800 + (Math.abs(root.label.length * 733) % 3400)
        repeat: true
        running: root.enableFlip && root.flipText.length > 0 && !Theme.reduceMotion
        onTriggered: flipSeq.restart()
    }

    SequentialAnimation {
        id: flipSeq
        NumberAnimation { target: root; property: "_flipAngle"; to: 90; duration: 210; easing.type: Easing.InCubic }
        ScriptAction { script: root._flipped = !root._flipped }
        NumberAnimation { target: root; property: "_flipAngle"; from: -90; to: 0; duration: 240; easing.type: Easing.OutCubic }
    }

    readonly property int colSpan: (size === "wide" || size === "large") ? 4 : (size === "medium" ? 2 : 1)
    readonly property int rowSpan: (size === "large") ? 4 : (size === "small" ? 1 : 2)

    width: colSpan * Theme.tileUnit + (colSpan - 1) * Theme.tileGap
    height: rowSpan * Theme.tileUnit + (rowSpan - 1) * Theme.tileGap

    // Tilt physics
    property real tiltX: 0
    property real tiltY: 0
    property real pressScale: 1.0

    Rectangle {
        id: face
        anchors.fill: parent
        color: root.tileColor
        border.width: root.kbFocused ? 3 : (mouse.containsMouse ? 2 : (root.useBorder ? 1 : 0))
        border.color: root.kbFocused ? "#ffffff" : (mouse.containsMouse ? Theme.tileOutline : Theme.border)
        clip: true
        radius: 0

        transform: [
            Scale {
                origin.x: face.width / 2
                origin.y: face.height / 2
                xScale: root.pressScale
                yScale: root.pressScale
            },
            Rotation {
                origin.x: face.width / 2
                origin.y: face.height / 2
                axis { x: 0; y: 1; z: 0 }
                angle: root.tiltY
            },
            Rotation {
                origin.x: face.width / 2
                origin.y: face.height / 2
                axis { x: 1; y: 0; z: 0 }
                angle: root.tiltX + root._flipAngle
            }
        ]

        Behavior on color { ColorAnimation { duration: Theme.speedFast } }
        Behavior on border.color { ColorAnimation { duration: Theme.speedFast } }

        // Smooth continuous glass sheen (skipped under reduceMotion to save software-render fill rate)
        Rectangle {
            visible: Theme.glassMode && !Theme.reduceMotion
            anchors.fill: parent
            gradient: Gradient {
                GradientStop { position: 0.0;  color: "#29ffffff" }
                GradientStop { position: 0.35; color: "#0cffffff" }
                GradientStop { position: 0.65; color: "#00000000" }
                GradientStop { position: 1.0;  color: "#26000000" }
            }
        }

        // Hairline 1px top specular bevel
        Rectangle {
            visible: Theme.glassMode
            anchors.top: parent.top
            anchors.left: parent.left
            anchors.right: parent.right
            height: 1
            color: "#3dffffff"
        }

        // Hairline 1px bottom inner shade for crisp edge definition
        Rectangle {
            visible: Theme.glassMode
            anchors.bottom: parent.bottom
            anchors.left: parent.left
            anchors.right: parent.right
            height: 1
            color: "#33000000"
        }

        // Subtle hover luminance lift
        Rectangle {
            anchors.fill: parent
            color: "#ffffff"
            opacity: mouse.containsMouse ? 0.09 : 0.0
            Behavior on opacity { NumberAnimation { duration: Theme.speedFast } }
        }

        // Default center glyph when no custom liveContent is provided (front face)
        Text {
            visible: contentLayer.children.length === 0 && !root._flipped && root.glyph.length > 0
            anchors.centerIn: parent
            anchors.verticalCenterOffset: root.size === "small" ? 0 : -8
            text: root.glyph
            color: root.textColor
            font.family: Theme.fontDisplay
            font.pixelSize: root.size === "small" ? 26 : 40
            font.weight: Font.ExtraLight
        }

        // Back face for live flipping tiles!
        Column {
            visible: root._flipped && root.flipText.length > 0
            anchors.centerIn: parent
            width: parent.width - 24
            spacing: 4
            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                text: root.flipText
                color: root.textColor
                font.family: Theme.fontDisplay
                font.pixelSize: 20
                font.weight: Font.ExtraLight
                elide: Text.ElideRight
                width: parent.width
                horizontalAlignment: Text.AlignHCenter
            }
            Text {
                visible: root.flipSub.length > 0
                anchors.horizontalCenter: parent.horizontalCenter
                text: root.flipSub
                color: "#ccffffff"
                font.family: Theme.fontMono
                font.pixelSize: 12
                elide: Text.ElideRight
            }
        }

        // Custom live content slot
        Item {
            id: contentLayer
            anchors.fill: parent
            anchors.margins: root.size === "small" ? 6 : 12
        }

        // Bottom-left tile label
        Text {
            visible: root.size !== "small" && root.label.length > 0
            anchors.left: parent.left
            anchors.bottom: parent.bottom
            anchors.leftMargin: 12
            anchors.bottomMargin: 9
            text: root.label
            color: root.textColor
            opacity: 0.94
            font.family: Theme.fontUi
            font.pixelSize: 12
            font.weight: Font.Normal
        }

        // Bottom-right count badge
        Text {
            visible: root.size !== "small" && root.badge.length > 0
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            anchors.rightMargin: 12
            anchors.bottomMargin: 8
            text: root.badge
            color: root.textColor
            font.family: Theme.fontDisplay
            font.pixelSize: 20
            font.weight: Font.Light
        }

        MouseArea {
            id: mouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            acceptedButtons: Qt.LeftButton | Qt.RightButton
            property bool _holdTriggered: false
            property real _pressX: 0
            property real _pressY: 0
            property bool _dragCancelled: false

            onPressed: (ev) => {
                _holdTriggered = false;
                _dragCancelled = false;
                _pressX = ev.x;
                _pressY = ev.y;
                const t = Motion.calcTilt(ev.x, ev.y, width, height);
                root.tiltY = t.ry;
                root.tiltX = t.rx;
                root.pressScale = t.scale;
                if (ev.button === Qt.LeftButton && root.resizable) {
                    holdResizeTimer.restart();
                }
            }

            onPositionChanged: (ev) => {
                if (pressed && !_dragCancelled) {
                    if (Math.hypot(ev.x - _pressX, ev.y - _pressY) > Motion.dragCancelPx) {
                        _dragCancelled = true;
                        root.tiltX = 0;
                        root.tiltY = 0;
                        root.pressScale = 1.0;
                        holdResizeTimer.stop();
                    }
                }
            }
            onReleased: {
                holdResizeTimer.stop();
                root.tiltX = 0;
                root.tiltY = 0;
                root.pressScale = 1.0;
            }
            onCanceled: {
                holdResizeTimer.stop();
                root.tiltX = 0;
                root.tiltY = 0;
                root.pressScale = 1.0;
            }
            onClicked: (ev) => {
                holdResizeTimer.stop();
                if (_holdTriggered) {
                    _holdTriggered = false;
                    return;
                }
                if (ev.button === Qt.RightButton) {
                    root.cycleSize();
                    return;
                }
                root.clicked();
            }
        }
    }

    Behavior on tiltX { NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }
    Behavior on tiltY { NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }
    Behavior on pressScale { NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }
}
