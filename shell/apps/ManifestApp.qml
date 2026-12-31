import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import "../components"

/*
 * ManifestApp.qml — "manifest"
 * Concourse Notes & lightweight file editor.
 * Fixed click-to-focus writing area so typing works immediately anywhere on the canvas.
 */
Rectangle {
    id: root
    color: Theme.bg

    property bool isSplit: false
    property string filePath: (Quickshell.env("HOME") || "/home/void") + "/manifest-notes.md"
    property string statusMsg: "ready"
    property bool dirty: false
    property bool saveAsOpen: false

    function newFile() {
        const home = Quickshell.env("HOME") || "/home/void";
        filePath = home + "/note-" + Date.now().toString().slice(-4) + ".md";
        editor.text = "";
        dirty = false;
        statusMsg = "new";
        SoundEngine.play("tick");
        editor.forceActiveFocus();
    }

    signal closeRequested()
    signal minimizeRequested()
    signal maximizeRequested()
    signal splitLeftRequested()
    signal splitRightRequested()

    function openFile(path) {
        if (!path) return;
        filePath = path;
        statusMsg = "loading...";
        dirty = false;
        readProc.command = ["sh", "-c", "cat \"$1\" 2>/dev/null", "--", path];
        readProc.running = true;
        editor.forceActiveFocus();
    }

    function saveFile() {
        statusMsg = "saving...";
        saveProc.command = [
            "python3", "-c",
            "import sys, os; os.makedirs(os.path.dirname(sys.argv[1]) or '.', exist_ok=True); open(sys.argv[1], 'w').write(sys.argv[2])",
            root.filePath, editor.text
        ];
        saveProc.running = true;
    }

    Component.onCompleted: {
        readProc.command = ["sh", "-c", "cat \"$1\" 2>/dev/null || true", "--", root.filePath];
        readProc.running = true;
    }

    property string _loadBuf: ""
    Process {
        id: readProc
        onRunningChanged: if (running) root._loadBuf = ""
        stdout: SplitParser {
            splitMarker: ""
            onRead: (chunk) => { root._loadBuf += chunk; }
        }
        onExited: {
            editor.text = root._loadBuf;
            root.dirty = false;
            root.statusMsg = "loaded";
        }
    }

    Process {
        id: saveProc
        onExited: (code) => {
            if (code === 0) {
                root.dirty = false;
                root.statusMsg = "saved";
                SoundEngine.play("tick");
            } else {
                root.statusMsg = "save error";
            }
        }
    }

    ColumnLayout {
        anchors.fill: parent
        spacing: 0

        AppHeader {
            appName: "manifest"
            subtitle: root.filePath + (root.dirty ? "  •" : "")
            isSplit: root.isSplit
            onCloseRequested: root.closeRequested()
            onMinimizeRequested: root.minimizeRequested()
            onMaximizeRequested: root.maximizeRequested()
            onSplitLeftRequested: root.splitLeftRequested()
            onSplitRightRequested: root.splitRightRequested()

            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: root.statusMsg
                color: root.dirty ? Theme.cAmber : Theme.fgDim
                font.family: Theme.fontMono
                font.pixelSize: 10
            }

            Rectangle {
                width: 56; height: 28
                color: nwMa.containsMouse ? Theme.bgHover : "transparent"
                border.width: 1; border.color: Theme.borderStrong
                Text { anchors.centerIn: parent; text: "new"; color: Theme.fgMuted; font.family: Theme.fontMono; font.pixelSize: 11 }
                MouseArea { id: nwMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.newFile() }
            }

            Rectangle {
                width: 72; height: 28
                color: saMa.containsMouse ? Theme.bgHover : "transparent"
                border.width: 1; border.color: Theme.borderStrong
                Text { anchors.centerIn: parent; text: "save as"; color: Theme.fgMuted; font.family: Theme.fontMono; font.pixelSize: 10 }
                MouseArea { id: saMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: { SoundEngine.play("tick"); root.saveAsOpen = !root.saveAsOpen; saveAsInp.forceActiveFocus(); } }
            }

            Rectangle {
                width: 68; height: 28
                color: svMa.containsMouse ? Theme.accent : "transparent"
                border.width: 1; border.color: svMa.containsMouse ? Theme.accent : Theme.borderStrong
                Text { anchors.centerIn: parent; text: "save"; color: svMa.containsMouse ? "#ffffff" : Theme.fg; font.family: Theme.fontMono; font.pixelSize: 11 }
                MouseArea {
                    id: svMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                    onClicked: root.saveFile()
                }
            }
        }

        // Inline "Save As" bar
        Rectangle {
            visible: root.saveAsOpen
            Layout.fillWidth: true
            implicitHeight: 42
            color: Theme.bgElev
            Rectangle { anchors.bottom: parent.bottom; anchors.left: parent.left; anchors.right: parent.right; height: 1; color: Theme.accent }
            RowLayout {
                anchors.fill: parent; anchors.leftMargin: 22; anchors.rightMargin: 20; spacing: 10
                Text { text: "save as:"; color: Theme.accent; font.family: Theme.fontMono; font.pixelSize: 11 }
                Rectangle {
                    Layout.fillWidth: true; implicitHeight: 28; color: Theme.bg; border.width: 1; border.color: Theme.borderStrong
                    TextInput {
                        id: saveAsInp
                        anchors.fill: parent; anchors.margins: 6
                        color: Theme.fg; font.family: Theme.fontMono; font.pixelSize: 12
                        text: root.filePath
                        onAccepted: { root.filePath = text.trim(); root.saveAsOpen = false; root.saveFile(); }
                        Keys.onEscapePressed: root.saveAsOpen = false
                    }
                }
                Rectangle {
                    width: 64; height: 28; color: Theme.accent
                    Text { anchors.centerIn: parent; text: "write"; color: "#ffffff"; font.family: Theme.fontMono; font.pixelSize: 10 }
                    MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: { root.filePath = saveAsInp.text.trim(); root.saveAsOpen = false; root.saveFile(); } }
                }
            }
        }

        // Full-bleed clickable editor surface
        Rectangle {
            Layout.fillWidth: true
            Layout.fillHeight: true
            color: Theme.bg

            MouseArea {
                anchors.fill: parent
                cursorShape: Qt.IBeamCursor
                onClicked: editor.forceActiveFocus()
            }

            Flickable {
                id: edFlick
                anchors.fill: parent
                anchors.margins: 28
                contentWidth: width
                contentHeight: Math.max(height, editor.implicitHeight + 80)
                clip: true

                TextEdit {
                    id: editor
                    width: edFlick.width
                    height: Math.max(edFlick.height, implicitHeight + 40)
                    readOnly: false
                    focus: true
                    activeFocusOnPress: true
                    selectByMouse: true
                    cursorVisible: activeFocus
                    wrapMode: Text.Wrap
                    color: Theme.fg
                    selectionColor: Theme.accent
                    selectedTextColor: "#ffffff"
                    font.family: Theme.fontMono
                    font.pixelSize: 14
                    onTextChanged: root.dirty = true
                    Keys.onPressed: (ev) => {
                        if ((ev.modifiers & Qt.ControlModifier) && ev.key === Qt.Key_S) {
                            root.saveFile();
                            ev.accepted = true;
                        }
                    }

                    Text {
                        visible: editor.text.length === 0
                        text: "start typing... (ctrl+s to save)"
                        color: Theme.fgDim
                        font.family: Theme.fontMono
                        font.pixelSize: 14
                    }
                }
            }
        }
    }
}
