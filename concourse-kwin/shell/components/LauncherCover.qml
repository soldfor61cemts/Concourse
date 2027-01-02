import QtQuick
import Quickshell
import Quickshell.Wayland
import "."

/*
 * LauncherCover.qml — Flat Metro cover over noisy third-party splash/updater windows
 * (Discord updater, Steam loading). Never covers logins or error dialogs.
 * Always offers "show original window" and auto-reveals after 30s.
 */
PanelWindow {
    id: cover
    property var compositor: null
    property bool dismissedByUser: false
    property string _activeKey: ""
    property string _activeName: ""
    property color _activeColor: Theme.accent
    property string _stageText: "starting"

    readonly property var _splashMatch: {
        const wins = (compositor && compositor.openWindows) ? compositor.openWindows : [];
        let discordSplash = null;
        let discordMain = false;
        let steamSplash = null;
        let steamMain = false;

        for (let i = 0; i < wins.length; i++) {
            const w = wins[i];
            if (!w) continue;
            const cls = String(w.appId || "").toLowerCase();
            const ttl = String(w.title || "").toLowerCase();
            // Never cover login, auth, or error dialogs
            if (ttl.includes("login") || ttl.includes("sign in") || ttl.includes("error") || ttl.includes("password")) {
                continue;
            }
            if (cls.includes("discord")) {
                if (ttl.includes("updater") || ttl === "discord updater" || ttl.includes("checking for updates")) {
                    discordSplash = w;
                } else if (ttl.length > 0 && ttl !== "discord updater") {
                    discordMain = true;
                }
            }
            if (cls.includes("steam")) {
                if (ttl.includes("updating steam") || ttl.includes("loading") || ttl.includes("verifying installation")) {
                    steamSplash = w;
                } else if (ttl === "steam" || ttl.includes("library") || ttl.includes("store")) {
                    steamMain = true;
                }
            }
        }
        if (discordSplash && !discordMain) {
            return { key: "discord", name: "discord", color: "#5865f2", stage: "checking for updates" };
        }
        if (steamSplash && !steamMain) {
            return { key: "steam", name: "steam", color: "#1b2838", stage: "starting steam" };
        }
        return null;
    }

    on_SplashMatchChanged: {
        if (_splashMatch) {
            if (_splashMatch.key !== _activeKey) {
                _activeKey = _splashMatch.key;
                _activeName = _splashMatch.name;
                _activeColor = _splashMatch.color;
                _stageText = _splashMatch.stage;
                dismissedByUser = false;
                autoRevealTimer.restart();
            }
        } else {
            _activeKey = "";
            dismissedByUser = false;
            autoRevealTimer.stop();
        }
    }

    Timer {
        id: autoRevealTimer
        interval: 30000
        repeat: false
        onTriggered: cover.dismissedByUser = true
    }

    visible: _splashMatch !== null && !dismissedByUser
    anchors { top: true; bottom: true; left: true; right: true }
    color: "transparent"
    WlrLayershell.namespace: "concourse-launcher-cover"
    WlrLayershell.layer: WlrLayer.Top
    WlrLayershell.exclusionMode: ExclusionMode.Ignore
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

    Rectangle {
        anchors.fill: parent
        color: cover._activeColor

        Column {
            anchors.centerIn: parent
            spacing: 20

            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                text: cover._activeName
                color: "#ffffff"
                font.family: Theme.fontDisplay
                font.pixelSize: 64
                font.weight: Font.ExtraLight
            }

            // 4-dot Metro running progress indicator
            Item {
                anchors.horizontalCenter: parent.horizontalCenter
                width: 380
                height: 12
                clip: true
                Repeater {
                    model: 4
                    Rectangle {
                        width: 8; height: 8
                        y: 2
                        color: "#ffffff"
                        property real prog: 0
                        x: -20 + prog * 400
                        opacity: prog < 0.25 ? (prog / 0.25) : (prog > 0.75 ? ((1 - prog) / 0.25) : 1.0)
                        SequentialAnimation on prog {
                            running: cover.visible && !Theme.reduceMotion
                            loops: Animation.Infinite
                            PauseAnimation { duration: index * 120 }
                            NumberAnimation { from: 0; to: 1; duration: 1800; easing.type: Easing.InOutCubic }
                        }
                    }
                }
            }

            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                text: cover._stageText
                color: "#e6ffffff"
                font.family: Theme.fontUi
                font.pixelSize: 13
            }
        }

        Rectangle {
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            anchors.margins: 28
            width: showLbl.implicitWidth + 44
            height: 40
            color: showMa.containsMouse ? "#66000000" : "#44000000"
            Text {
                id: showLbl
                anchors.centerIn: parent
                text: "show original window"
                color: "#ffffff"
                font.family: Theme.fontUi
                font.pixelSize: 14
            }
            MouseArea {
                id: showMa
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: cover.dismissedByUser = true
            }
        }
    }
}
