import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import "../components"

/*
 * LensApp.qml — "lens"
 * Concourse Photo Viewer.
 * Scans ~/Pictures (or opens a file passed from Index) with fit/fill toggle and prev/next navigation.
 */
Rectangle {
    id: root
    color: Theme.bg

    property bool isSplit: false
    property string folderPath: (Quickshell.env("HOME") || "/home/void") + "/Pictures"
    property var images: []
    property int currentIndex: 0
    property bool fillMode: false

    readonly property string currentFile: (images.length > 0 && currentIndex < images.length) ? images[currentIndex] : ""

    signal closeRequested()
    signal minimizeRequested()
    signal maximizeRequested()
    signal splitLeftRequested()
    signal splitRightRequested()

    function openImage(path) {
        if (!path) return;
        const dir = path.slice(0, path.lastIndexOf("/")) || "/";
        folderPath = dir;
        images = [path];
        currentIndex = 0;
        scanDir(dir, path);
    }

    function scanDir(dir, selectPath) {
        folderPath = dir;
        scanProc.command = [
            "sh", "-c",
            "find \"$1\" -maxdepth 1 -type f \\( -iname '*.png' -o -iname '*.jpg' -o -iname '*.jpeg' -o -iname '*.webp' \\) 2>/dev/null | sort | head -n 100",
            "--", dir
        ];
        _pendingSelect = selectPath || "";
        _scanBuf = [];
        scanProc.running = true;
    }

    property string _pendingSelect: ""
    property var _scanBuf: []

    Component.onCompleted: scanDir(folderPath, "")

    Process {
        id: scanProc
        stdout: SplitParser {
            onRead: (line) => {
                const p = line.trim();
                if (p) root._scanBuf.push(p);
            }
        }
        onExited: {
            if (root._scanBuf.length > 0) {
                root.images = root._scanBuf.slice();
                if (root._pendingSelect) {
                    const idx = root.images.indexOf(root._pendingSelect);
                    root.currentIndex = idx >= 0 ? idx : 0;
                } else {
                    root.currentIndex = 0;
                }
            }
        }
    }

    ColumnLayout {
        anchors.fill: parent
        spacing: 0

        AppHeader {
            appName: "lens"
            subtitle: root.currentFile ? root.currentFile.split("/").pop() : root.folderPath
            isSplit: root.isSplit
            onCloseRequested: root.closeRequested()
            onMinimizeRequested: root.minimizeRequested()
            onMaximizeRequested: root.maximizeRequested()
            onSplitLeftRequested: root.splitLeftRequested()
            onSplitRightRequested: root.splitRightRequested()

            Rectangle {
                width: 58; height: 28
                color: fmMa.containsMouse ? Theme.bgHover : "transparent"
                border.width: 1; border.color: Theme.borderStrong
                Text { anchors.centerIn: parent; text: root.fillMode ? "fit" : "fill"; color: Theme.fgMuted; font.family: Theme.fontMono; font.pixelSize: 10 }
                MouseArea { id: fmMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: { SoundEngine.play("tick"); root.fillMode = !root.fillMode; } }
            }
        }

        // Main Image Canvas
        Rectangle {
            Layout.fillWidth: true
            Layout.fillHeight: true
            color: Theme.isDark ? "#050505" : "#e5e5e5"

            Text {
                visible: root.images.length === 0
                anchors.centerIn: parent
                text: "no photos in " + root.folderPath + "\ndrop images there or double-click one in index"
                horizontalAlignment: Text.AlignHCenter
                color: Theme.fgDim
                font.family: Theme.fontMono
                font.pixelSize: 12
                lineHeight: 1.6
            }

            Image {
                visible: root.currentFile.length > 0
                anchors.fill: parent
                anchors.margins: root.fillMode ? 0 : 24
                source: root.currentFile ? ("file://" + root.currentFile) : ""
                fillMode: root.fillMode ? Image.PreserveAspectCrop : Image.PreserveAspectFit
                asynchronous: true
            }
        }

        // Bottom Navigation Strip
        Rectangle {
            Layout.fillWidth: true
            implicitHeight: 46
            color: Theme.bgElev
            Rectangle { anchors.top: parent.top; anchors.left: parent.left; anchors.right: parent.right; height: 1; color: Theme.border }

            RowLayout {
                anchors.fill: parent
                anchors.leftMargin: 24
                anchors.rightMargin: 24

                Rectangle {
                    width: 68; height: 28; color: "transparent"; border.width: 1; border.color: Theme.borderStrong
                    Text { anchors.centerIn: parent; text: "← prev"; color: Theme.fgMuted; font.family: Theme.fontMono; font.pixelSize: 10 }
                    MouseArea {
                        anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            if (root.images.length === 0) return;
                            SoundEngine.play("tick");
                            root.currentIndex = (root.currentIndex - 1 + root.images.length) % root.images.length;
                        }
                    }
                }

                Item { Layout.fillWidth: true }
                Text {
                    text: root.images.length > 0 ? ((root.currentIndex + 1) + " / " + root.images.length) : "0 / 0"
                    color: Theme.fgMuted; font.family: Theme.fontMono; font.pixelSize: 11
                }
                Item { Layout.fillWidth: true }

                Rectangle {
                    width: 68; height: 28; color: "transparent"; border.width: 1; border.color: Theme.borderStrong
                    Text { anchors.centerIn: parent; text: "next →"; color: Theme.fgMuted; font.family: Theme.fontMono; font.pixelSize: 10 }
                    MouseArea {
                        anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            if (root.images.length === 0) return;
                            SoundEngine.play("tick");
                            root.currentIndex = (root.currentIndex + 1) % root.images.length;
                        }
                    }
                }
            }
        }
    }
}
