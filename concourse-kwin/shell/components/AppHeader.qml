import QtQuick
import QtQuick.Layouts
import "."

/*
 * AppHeader.qml
 * Fixed hold-to-split gesture (320ms smooth hold OR double-click backup).
 * Top-right controls: minimize (–) and close (×) only.
 */
Rectangle {
    id: root

    property string appName: "app"
    property string subtitle: ""
    property bool isSplit: false
    property real holdProgress: 0.0

    default property alias centerContent: centerSlot.data

    signal closeRequested()
    signal minimizeRequested()
    signal maximizeRequested()
    signal splitLeftRequested()
    signal splitRightRequested()

    Layout.fillWidth: true
    implicitHeight: 58
    color: Theme.bgElev
    z: 40

    Rectangle {
        anchors.bottom: parent.bottom
        anchors.left: parent.left
        anchors.right: parent.right
        height: 1
        color: Theme.border
    }

    Timer {
        id: holdTimer
        interval: 16
        repeat: true
        onTriggered: {
            root.holdProgress = Math.min(1.0, root.holdProgress + 0.055);
            if (root.holdProgress >= 1.0) {
                holdTimer.stop();
                root.holdProgress = 0.0;
                SoundEngine.play("snap");
                root.splitLeftRequested();
            }
        }
    }

    RowLayout {
        anchors.fill: parent
        anchors.leftMargin: 22
        anchors.rightMargin: 16
        spacing: 14

        // App title — HOLD (or double-click) to enter 1/2 split multitasking!
        Rectangle {
            implicitWidth: titleRow.implicitWidth + 16
            implicitHeight: 40
            color: (titleMa.containsMouse || titleMa.pressed) ? Theme.bgHover : "transparent"

            // Crisp progress underline while holding
            Rectangle {
                anchors.bottom: parent.bottom
                anchors.left: parent.left
                height: 2
                width: parent.width * root.holdProgress
                color: Theme.accent
            }

            Row {
                id: titleRow
                anchors.centerIn: parent
                spacing: 8
                Text {
                    text: root.appName
                    color: (titleMa.pressed || root.isSplit) ? Theme.accentText : Theme.fg
                    font.family: Theme.fontDisplay
                    font.pixelSize: 28
                    font.weight: Font.ExtraLight
                    font.letterSpacing: -1
                }
                Text {
                    visible: titleMa.containsMouse
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.verticalCenterOffset: 3
                    text: root.isSplit ? "hold → full" : "hold → split"
                    color: Theme.fgDim
                    font.family: Theme.fontMono
                    font.pixelSize: 12
                }
            }

            MouseArea {
                id: titleMa
                anchors.fill: parent
                hoverEnabled: true
                preventStealing: true
                cursorShape: Qt.PointingHandCursor
                onPressed: {
                    root.holdProgress = 0.0;
                    holdTimer.start();
                }
                onReleased: {
                    holdTimer.stop();
                    root.holdProgress = 0.0;
                }
                onCanceled: {
                    holdTimer.stop();
                    root.holdProgress = 0.0;
                }
                onDoubleClicked: {
                    holdTimer.stop();
                    root.holdProgress = 0.0;
                    SoundEngine.play("snap");
                    root.splitLeftRequested();
                }
            }
        }

        // Center slot
        RowLayout {
            id: centerSlot
            Layout.fillWidth: true
            spacing: 10
            Text {
                visible: root.subtitle.length > 0 && centerSlot.children.length === 1
                text: root.subtitle
                color: Theme.accent
                font.family: Theme.fontMono
                font.pixelSize: 12
                elide: Text.ElideMiddle
                Layout.fillWidth: true
            }
        }

        // Top-right controls: minimize (–) and close (×) only
        Row {
            spacing: 4

            Rectangle {
                width: 28; height: 26
                color: mMa.containsMouse ? Theme.bgHover : "transparent"
                border.width: 1; border.color: Theme.borderStrong
                Text { anchors.centerIn: parent; text: "–"; color: Theme.fgMuted; font.pixelSize: 14 }
                MouseArea {
                    id: mMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                    onClicked: { SoundEngine.play("toggle"); root.minimizeRequested(); }
                }
            }
            Rectangle {
                width: 28; height: 26
                color: cMa.containsMouse ? Theme.cCrimson : "transparent"
                border.width: 1; border.color: cMa.containsMouse ? Theme.cCrimson : Theme.borderStrong
                Text { anchors.centerIn: parent; text: "×"; color: cMa.containsMouse ? "#ffffff" : Theme.fgMuted; font.pixelSize: 14 }
                MouseArea {
                    id: cMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                    onClicked: { SoundEngine.play("toggle"); root.closeRequested(); }
                }
            }
        }
    }
}
