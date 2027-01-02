import QtQuick
import QtQuick.Layouts
import "."

/*
 * MetroDialog.qml — Reusable flat Metro prompt dialog matching concourse-surfaces.html.
 * Supports confirm, save changes, open with, and logout prompts.
 */
Item {
    id: dlg
    property bool open: false
    property string title: ""
    property string body: ""
    // Array of { id, label, primary }
    property var buttons: [
        { id: "ok", label: "ok", primary: true },
        { id: "cancel", label: "cancel", primary: false }
    ]

    signal action(string buttonId)
    signal dismissed()

    anchors.fill: parent
    visible: open
    z: 400

    readonly property bool darkOnAccent: (0.299 * Theme.accent.r + 0.587 * Theme.accent.g + 0.114 * Theme.accent.b) > 0.52

    Rectangle {
        anchors.fill: parent
        color: "#aa000000"
        MouseArea { anchors.fill: parent; onClicked: dlg.dismissed() }
    }

    Rectangle {
        anchors.centerIn: parent
        width: Math.min(parent.width - 64, Math.max(540, btnRow.implicitWidth + 56))
        height: col.implicitHeight + 52
        color: "#161616"
        border.width: 0

        ColumnLayout {
            id: col
            anchors.fill: parent
            anchors.margins: 28
            spacing: 14

            Text {
                text: dlg.title
                color: "#ffffff"
                font.family: Theme.fontDisplay
                font.pixelSize: 40
                font.weight: Font.Light
                Layout.fillWidth: true
                wrapMode: Text.WordWrap
                maximumLineCount: 2
                elide: Text.ElideRight
            }

            Text {
                visible: dlg.body.length > 0
                text: dlg.body
                color: "#cccccc"
                font.family: Theme.fontUi
                font.pixelSize: 15
                wrapMode: Text.WordWrap
                Layout.fillWidth: true
            }

            RowLayout {
                id: btnRow
                Layout.fillWidth: true
                Layout.topMargin: 10
                spacing: 8
                Item { Layout.fillWidth: true }
                Repeater {
                    model: dlg.buttons
                    delegate: Rectangle {
                        width: Math.max(110, btnTxt.implicitWidth + 44)
                        height: 40
                        color: modelData.primary
                               ? Theme.accent
                               : (btnMa.containsMouse ? "#383838" : "#2a2a2a")
                        border.width: btnMa.containsMouse && !modelData.primary ? 1 : 0
                        border.color: "#555555"

                        Text {
                            id: btnTxt
                            anchors.centerIn: parent
                            text: String(modelData.label || modelData.id || "").toLowerCase()
                            color: modelData.primary ? (dlg.darkOnAccent ? "#000000" : "#ffffff") : "#ffffff"
                            font.family: Theme.fontUi
                            font.pixelSize: 14
                        }
                        MouseArea {
                            id: btnMa
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: dlg.action(String(modelData.id))
                        }
                    }
                }
            }
        }
    }

    Keys.onEscapePressed: dlg.dismissed()
}
