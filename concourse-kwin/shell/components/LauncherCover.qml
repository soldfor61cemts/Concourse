import QtQuick
import Quickshell
import Quickshell.Wayland
import "."

/*
 * LauncherCover.qml — Automatic flat Metro cover over third-party splash/updater/init windows
 * (Discord, Steam, Krita, FreeCAD, KiCad, Blender, GIMP, OBS, games, and generic splash windows).
 * Never covers login, sign-in, guard/2FA, password, or error dialogs.
 * Closes automatically when the main window appears, offers "show original window",
 * and auto-reveals after 30s.
 */
PanelWindow {
    id: cover
    property var compositor: null
    property bool dismissedByUser: false
    property string _activeKey: ""
    property string _activeName: ""
    property color _activeColor: Theme.accent
    property string _stageText: "starting"

    readonly property var _brands: ({
        discord: { name: "discord", color: "#5865f2", stage: "checking for updates" },
        steam:   { name: "steam",   color: "#1b2838", stage: "starting steam" },
        krita:   { name: "krita",   color: "#1f4e79", stage: "loading krita" },
        freecad: { name: "freecad", color: "#2b4d6f", stage: "loading freecad" },
        kicad:   { name: "kicad",   color: "#273f8f", stage: "loading kicad" },
        blender: { name: "blender", color: "#8c4a08", stage: "loading blender" },
        gimp:    { name: "gimp",    color: "#3f3a2e", stage: "loading gimp" },
        obs:     { name: "obs",     color: "#232226", stage: "starting obs" },
        godot:   { name: "godot",   color: "#2e5e85", stage: "starting godot" },
        unity:   { name: "unity",   color: "#1e1e1e", stage: "starting unity" }
    })

    function _isSafeToIgnore(ttl) {
        return ttl.includes("login") ||
               ttl.includes("sign in") ||
               ttl.includes("guard") ||
               ttl.includes("2fa") ||
               ttl.includes("authenticator") ||
               ttl.includes("password") ||
               ttl.includes("error") ||
               ttl.includes("failed") ||
               ttl.includes("crash") ||
               ttl.includes("permission");
    }

    function _isSplashTitle(ttl) {
        return ttl.includes("updater") ||
               ttl.includes("updating") ||
               ttl.includes("checking for updates") ||
               ttl.includes("verifying") ||
               ttl.includes("initializing") ||
               ttl.includes("preparing") ||
               ttl.includes("loading") ||
               ttl.includes("splash") ||
               ttl.includes("connecting steam") ||
               ttl.includes("starting ");
    }

    readonly property var _splashMatch: {
        const wins = (compositor && compositor.openWindows) ? compositor.openWindows : [];
        const byApp = {};

        for (let i = 0; i < wins.length; i++) {
            const w = wins[i];
            if (!w) continue;
            const rawCls = String(w.appId || "").toLowerCase();
            const shortCls = rawCls.split(".").pop().replace(/[^a-z0-9_-]/g, "");
            const ttl = String(w.title || "").toLowerCase().trim();
            if (!shortCls || _isSafeToIgnore(ttl)) continue;

            if (!byApp[shortCls]) {
                byApp[shortCls] = { cls: rawCls, key: shortCls, splash: null, hasMain: false, stage: "" };
            }

            let isSplash = _isSplashTitle(ttl);
            if (!isSplash && shortCls.includes("steam") && (ttl === "steam" && (w.title || "").length <= 6 && !byApp[shortCls].hasMain)) {
                // Keep watching: treat tiny/init Steam window as splash only if no library/store/friends window exists
                // (Actually distinguish via explicit splash words first to avoid covering main Steam window)
                isSplash = false;
            }
            if (!isSplash && (shortCls.includes("krita") || shortCls.includes("gimp") || shortCls.includes("freecad")) && ttl === "splash screen") {
                isSplash = true;
            }

            if (isSplash) {
                byApp[shortCls].splash = w;
                byApp[shortCls].stage = ttl || "starting";
            } else if (ttl.length > 0) {
                byApp[shortCls].hasMain = true;
            }
        }

        const keys = Object.keys(byApp);
        for (let j = 0; j < keys.length; j++) {
            const info = byApp[keys[j]];
            if (!info.splash || info.hasMain) continue;

            let brand = null;
            const bKeys = Object.keys(_brands);
            for (let k = 0; k < bKeys.length; k++) {
                if (info.cls.includes(bKeys[k]) || info.key.includes(bKeys[k])) {
                    brand = _brands[bKeys[k]];
                    break;
                }
            }
            return {
                key: info.key,
                name: brand ? brand.name : info.key,
                color: brand ? brand.color : Theme.accent,
                stage: info.stage.length > 0 && info.stage.length < 48 ? info.stage : (brand ? brand.stage : "starting")
            };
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
            } else if (_splashMatch.stage !== _stageText) {
                _stageText = _splashMatch.stage;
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
        opacity: cover.visible ? 1.0 : 0.0
        Behavior on opacity { NumberAnimation { duration: Theme.reduceMotion ? 0 : 220; easing.type: Easing.OutCubic } }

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
