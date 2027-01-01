import QtQuick
import Quickshell
import Quickshell.Wayland
import "."

PanelWindow {
    id: sheetWin
    property bool open: false
    signal dismissed()

    visible: open || card.opacity > 0.01
    color: "transparent"
    anchors {
        top: true
        bottom: true
        left: true
        right: true
    }
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.exclusionMode: ExclusionMode.Ignore
    WlrLayershell.keyboardFocus: open ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

    onOpenChanged: {
        if (open) {
            focusScope.forceActiveFocus();
        }
    }

    readonly property var groups: [
        {
            title: "shell & navigation",
            items: [
                { key: "super", desc: "search → tap again for deck" },
                { key: "super + space", desc: "global search" },
                { key: "super + d", desc: "toggle desktop" },
                { key: "super + tab", desc: "panorama tasks" },
                { key: "alt + tab", desc: "quick switch windows" },
                { key: "super + b", desc: "toggle taskbar" },
                { key: "super + a", desc: "quick settings" },
                { key: "super + m", desc: "app menu drawer" },
                { key: "super + v", desc: "clipboard history" },
                { key: "super + /", desc: "shortcut cheat sheet" }
            ]
        },
        {
            title: "apps & windows",
            items: [
                { key: "super + enter", desc: "open tunnel" },
                { key: "ctrl + alt + t", desc: "open tunnel (alt)" },
                { key: "super + e", desc: "open index (files)" },
                { key: "super + i", desc: "open control (settings)" },
                { key: "super + n", desc: "open manifest (notes)" },
                { key: "super + p", desc: "open pulse (music)" },
                { key: "super + g", desc: "open lens (photos)" },
                { key: "super + c", desc: "open chronos (time)" },
                { key: "super + q", desc: "close active window" }
            ]
        },
        {
            title: "planes & capture",
            items: [
                { key: "super + 1", desc: "plane 01" },
                { key: "super + 2", desc: "plane 02" },
                { key: "super + 3", desc: "plane 03" },
                { key: "print", desc: "full screenshot" },
                { key: "super + shift + s", desc: "region screenshot" },
                { key: "vol / brightness", desc: "hardware osd keys" }
            ]
        }
    ]

    FocusScope {
        id: focusScope
        anchors.fill: parent
        focus: true
        Keys.onEscapePressed: sheetWin.dismissed()
        Keys.onPressed: (ev) => {
            if ((ev.modifiers & Qt.MetaModifier) && (ev.key === Qt.Key_Slash || ev.key === Qt.Key_Question)) {
                sheetWin.dismissed();
                ev.accepted = true;
            }
        }

        Rectangle {
            anchors.fill: parent
            color: "#d9000000"
            opacity: sheetWin.open ? 1.0 : 0.0
            Behavior on opacity { NumberAnimation { duration: Theme.reduceMotion ? 0 : 140; easing.type: Easing.OutCubic } }

            MouseArea {
                anchors.fill: parent
                onClicked: sheetWin.dismissed()
            }
        }

        Rectangle {
            id: card
            anchors.centerIn: parent
            width: Math.min(parent.width - 64, 980)
            height: Math.min(parent.height - 64, contentCol.implicitHeight + 64)
            color: Theme.bgElevated
            border.color: Theme.accent
            border.width: 2
            opacity: sheetWin.open ? 1.0 : 0.0
            Behavior on opacity { NumberAnimation { duration: Theme.reduceMotion ? 0 : 150; easing.type: Easing.OutCubic } }

            MouseArea { anchors.fill: parent }

            Column {
                id: contentCol
                anchors.fill: parent
                anchors.margins: 32
                spacing: 24

                Row {
                    width: parent.width
                    Column {
                        width: parent.width - closeBtn.width
                        spacing: 4
                        Text {
                            text: "shortcuts"
                            color: Theme.fg
                            font.family: Theme.fontDisplay
                            font.pixelSize: 28
                            font.weight: Font.Light
                        }
                        Text {
                            text: "press esc or super + / to close"
                            color: Theme.fgMuted
                            font.family: Theme.fontUi
                            font.pixelSize: 12
                        }
                    }

                    Rectangle {
                        id: closeBtn
                        width: 36
                        height: 36
                        color: closeMa.containsMouse ? Theme.accent : "transparent"
                        border.color: Theme.borderStrong
                        border.width: 1
                        Text {
                            anchors.centerIn: parent
                            text: "×"
                            color: closeMa.containsMouse ? "#ffffff" : Theme.fg
                            font.family: Theme.fontDisplay
                            font.pixelSize: 20
                        }
                        MouseArea {
                            id: closeMa
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: sheetWin.dismissed()
                        }
                    }
                }

                Row {
                    width: parent.width
                    spacing: 28

                    Repeater {
                        model: sheetWin.groups
                        delegate: Column {
                            width: (parent.width - 56) / 3
                            spacing: 10

                            Text {
                                text: modelData.title
                                color: Theme.accentText
                                font.family: Theme.fontUi
                                font.pixelSize: 12
                                font.weight: Font.DemiBold
                            }

                            Rectangle {
                                width: parent.width
                                height: 1
                                color: Theme.borderStrong
                            }

                            Repeater {
                                model: modelData.items
                                delegate: Row {
                                    width: parent.width
                                    spacing: 10

                                    Rectangle {
                                        width: 122
                                        height: 24
                                        color: Theme.bg
                                        border.color: Theme.border
                                        border.width: 1
                                        Text {
                                            anchors.verticalCenter: parent.verticalCenter
                                            anchors.left: parent.left
                                            anchors.leftMargin: 8
                                            anchors.right: parent.right
                                            anchors.rightMargin: 6
                                            elide: Text.ElideRight
                                            text: modelData.key
                                            color: Theme.fg
                                            font.family: Theme.fontMono
                                            font.pixelSize: 12
                                        }
                                    }

                                    Text {
                                        width: parent.width - 132
                                        anchors.verticalCenter: parent.verticalCenter
                                        elide: Text.ElideRight
                                        text: modelData.desc
                                        color: Theme.fgMuted
                                        font.family: Theme.fontUi
                                        font.pixelSize: 12
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
