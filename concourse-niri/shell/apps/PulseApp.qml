import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import "../components"

/*
 * PulseApp.qml — "pulse"
 * Zune-inspired Concourse Music Player.
 * Scans ~/Music for audio files (falls back to Concourse's sound pack so it's always testable!)
 * and plays via pw-play/paplay/aplay.
 */
Rectangle {
    id: root
    color: Theme.bg

    property bool isSplit: false
    property var tracks: []
    property int currentIndex: 0
    property bool playing: false

    readonly property var currentTrack: (tracks.length > 0 && currentIndex < tracks.length) ? tracks[currentIndex] : null

    signal closeRequested()
    signal minimizeRequested()
    signal maximizeRequested()
    signal splitLeftRequested()
    signal splitRightRequested()

    function playTrack(idx) {
        if (tracks.length === 0) return;
        currentIndex = (idx + tracks.length) % tracks.length;
        playing = true;
        playProc.running = false;
        const p = tracks[currentIndex].path;
        playProc.command = [
            "sh", "-c",
            "(command -v pw-play >/dev/null && pw-play \"$1\") || (command -v paplay >/dev/null && paplay \"$1\") || (command -v aplay >/dev/null && aplay -q \"$1\") || true",
            "--", p
        ];
        playProc.running = true;
    }

    function stopPlayback() {
        playing = false;
        playProc.running = false;
    }

    property var _buf: []
    Component.onCompleted: {
        scanProc.command = [
            "sh", "-c",
            "find \"$HOME/Music\" /mnt/metro/shell/sounds -maxdepth 2 -type f \\( -iname '*.mp3' -o -iname '*.wav' -o -iname '*.flac' -o -iname '*.ogg' \\) 2>/dev/null | sort | head -n 40"
        ];
        _buf = [];
        scanProc.running = true;
    }

    Process {
        id: scanProc
        stdout: SplitParser {
            onRead: (line) => {
                const p = line.trim();
                if (!p) return;
                const name = p.split("/").pop().replace(/\.[^.]+$/, "");
                root._buf.push({ title: name.toLowerCase(), path: p });
            }
        }
        onExited: {
            root.tracks = root._buf.slice();
        }
    }

    Process {
        id: playProc
        onExited: { root.playing = false; }
    }

    ColumnLayout {
        anchors.fill: parent
        spacing: 0

        AppHeader {
            appName: "pulse"
            subtitle: root.playing ? "playing" : (root.tracks.length + " tracks")
            isSplit: root.isSplit
            onCloseRequested: { root.stopPlayback(); root.closeRequested(); }
            onMinimizeRequested: root.minimizeRequested()
            onMaximizeRequested: root.maximizeRequested()
            onSplitLeftRequested: root.splitLeftRequested()
            onSplitRightRequested: root.splitRightRequested()
        }

        // Zune-style Hero
        Rectangle {
            Layout.fillWidth: true
            implicitHeight: 200
            color: Theme.bgElev
            Rectangle { anchors.bottom: parent.bottom; anchors.left: parent.left; anchors.right: parent.right; height: 1; color: Theme.border }

            RowLayout {
                anchors.fill: parent
                anchors.margins: 28
                spacing: 26

                Rectangle {
                    width: 140; height: 140
                    color: Theme.accent
                    border.width: 1; border.color: "#33ffffff"

                    Row {
                        anchors.centerIn: parent
                        spacing: 6
                        height: 44
                        Repeater {
                            model: 5
                            Rectangle {
                                width: 6
                                anchors.bottom: parent.bottom
                                color: "#ffffff"
                                height: root.playing ? (12 + ((index * 13) % 32)) : 6
                                Behavior on height { NumberAnimation { duration: 220 } }
                            }
                        }
                    }
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 10
                    Text {
                        text: root.currentTrack ? root.currentTrack.title : "no tracks"
                        color: Theme.fg
                        font.family: Theme.fontDisplay
                        font.pixelSize: 34
                        font.weight: Font.ExtraLight
                        elide: Text.ElideRight
                        Layout.fillWidth: true
                    }
                    Text {
                        text: root.currentTrack ? root.currentTrack.path : "drop audio files in ~/Music"
                        color: Theme.fgMuted
                        font.family: Theme.fontMono
                        font.pixelSize: 10
                        elide: Text.ElideMiddle
                        Layout.fillWidth: true
                    }
                    Row {
                        spacing: 8
                        Rectangle {
                            width: 72; height: 34; color: "transparent"; border.width: 1; border.color: Theme.borderStrong
                            Text { anchors.centerIn: parent; text: "← prev"; color: Theme.fg; font.family: Theme.fontMono; font.pixelSize: 11 }
                            MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.playTrack(root.currentIndex - 1) }
                        }
                        Rectangle {
                            width: 88; height: 34; color: Theme.accent
                            Text { anchors.centerIn: parent; text: root.playing ? "stop" : "play"; color: "#ffffff"; font.family: Theme.fontMono; font.pixelSize: 11 }
                            MouseArea {
                                anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                                onClicked: { if (root.playing) root.stopPlayback(); else root.playTrack(root.currentIndex); }
                            }
                        }
                        Rectangle {
                            width: 72; height: 34; color: "transparent"; border.width: 1; border.color: Theme.borderStrong
                            Text { anchors.centerIn: parent; text: "next →"; color: Theme.fg; font.family: Theme.fontMono; font.pixelSize: 11 }
                            MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.playTrack(root.currentIndex + 1) }
                        }
                    }
                }
            }
        }

        // Track list
        ListView {
            Layout.fillWidth: true
            Layout.fillHeight: true
            clip: true
            model: root.tracks
            topMargin: 8

            delegate: Rectangle {
                width: ListView.view.width; height: 42
                color: index === root.currentIndex ? Theme.bgHover : (trMa.containsMouse ? Theme.tileNeutral : "transparent")
                Rectangle { anchors.left: parent.left; anchors.leftMargin: 28; anchors.right: parent.right; anchors.rightMargin: 28; anchors.bottom: parent.bottom; height: 1; color: Theme.border }
                RowLayout {
                    anchors.fill: parent; anchors.leftMargin: 28; anchors.rightMargin: 28
                    Text { text: (index + 1 < 10 ? "0" : "") + (index + 1); color: Theme.fgDim; font.family: Theme.fontMono; font.pixelSize: 10 }
                    Text { text: modelData.title; color: index === root.currentIndex ? Theme.accent : Theme.fg; font.family: Theme.fontUi; font.pixelSize: 14; Layout.fillWidth: true; elide: Text.ElideRight }
                }
                MouseArea { id: trMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.playTrack(index) }
            }
        }
    }
}
