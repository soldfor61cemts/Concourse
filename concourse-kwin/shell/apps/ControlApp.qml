import QtQuick
import QtQuick.Layouts
import "../components"

/*
 * ControlApp.qml — "control"
 * Competent DE Settings layout with left category rail:
 * - appearance -> sub-tabs: desktop | dock
 * - sound
 * - network (ready for NetworkManager hookup)
 * - display (ready for wlr-randr hookup)
 * - system
 */
Rectangle {
    id: root
    color: Theme.bg

    property var sysMon: null
    property var compositor: null
    property bool isSplit: false
    property string activeSection: "appearance"   // appearance | sound | network | display | system | account
    property string appearanceTab: "desktop"      // desktop | dock
    property string lockTimeout: "15m"
    property string sleepTimeout: "30m"
    property string displayRes: "1280x720"
    property string displayScale: "1.0"
    property string displayRate: "60"
    property string displayStatus: ""

    signal closeRequested()
    signal minimizeRequested()
    signal maximizeRequested()
    signal splitLeftRequested()
    signal splitRightRequested()

    RowLayout {
        anchors.fill: parent
        spacing: 0

        // LEFT SIDEBAR (Category Rail)
        Rectangle {
            Layout.preferredWidth: 220
            Layout.fillHeight: true
            color: Theme.bgElev
            Rectangle { anchors.right: parent.right; anchors.top: parent.top; anchors.bottom: parent.bottom; width: 1; color: Theme.border }

            ColumnLayout {
                anchors.fill: parent
                anchors.topMargin: 28
                anchors.bottomMargin: 24
                spacing: 4

                // Hold (or double-click) "control" to enter 1/2 split multitasking (universal!)
                Rectangle {
                    Layout.leftMargin: 18
                    Layout.bottomMargin: 14
                    implicitWidth: ctrlTitleRow.implicitWidth + 14
                    implicitHeight: 44
                    color: ctrlTitleMa.containsMouse ? Theme.bgHover : "transparent"

                    property real holdProg: 0.0
                    Timer {
                        id: ctrlHoldTimer
                        interval: 16; repeat: true
                        onTriggered: {
                            parent.holdProg = Math.min(1.0, parent.holdProg + 0.055);
                            if (parent.holdProg >= 1.0) {
                                ctrlHoldTimer.stop(); parent.holdProg = 0.0;
                                SoundEngine.play("snap");
                                root.splitLeftRequested();
                            }
                        }
                    }

                    Rectangle { anchors.bottom: parent.bottom; anchors.left: parent.left; height: 2; width: parent.width * parent.holdProg; color: Theme.accent }

                    Row {
                        id: ctrlTitleRow
                        anchors.centerIn: parent
                        spacing: 6
                        Text {
                            text: "control"
                            color: (ctrlTitleMa.pressed || root.isSplit) ? Theme.accent : Theme.fg
                            font.family: Theme.fontDisplay
                            font.pixelSize: 32
                            font.weight: Font.ExtraLight
                            font.letterSpacing: -1.2
                        }
                        Text {
                            visible: ctrlTitleMa.containsMouse
                            anchors.verticalCenter: parent.verticalCenter
                            text: root.isSplit ? "full" : "hold"
                            color: Theme.fgDim
                            font.family: Theme.fontMono
                            font.pixelSize: 9
                        }
                    }

                    MouseArea {
                        id: ctrlTitleMa
                        anchors.fill: parent; hoverEnabled: true; preventStealing: true; cursorShape: Qt.PointingHandCursor
                        onPressed: { parent.holdProg = 0.0; ctrlHoldTimer.start(); }
                        onReleased: { ctrlHoldTimer.stop(); parent.holdProg = 0.0; }
                        onCanceled: { ctrlHoldTimer.stop(); parent.holdProg = 0.0; }
                        onDoubleClicked: { ctrlHoldTimer.stop(); parent.holdProg = 0.0; SoundEngine.play("snap"); root.splitLeftRequested(); }
                    }
                }

                Repeater {
                    model: [
                        { id: "appearance", label: "appearance", idx: "01" },
                        { id: "sound",      label: "sound",      idx: "02" },
                        { id: "network",    label: "network",    idx: "03" },
                        { id: "display",    label: "display",    idx: "04" },
                        { id: "system",     label: "system",     idx: "05" },
                        { id: "account",    label: "account",    idx: "06" }
                    ]
                    delegate: Rectangle {
                        Layout.fillWidth: true
                        implicitHeight: 44
                        color: root.activeSection === modelData.id ? Theme.bgHover : (navMa.containsMouse ? Theme.tileNeutral : "transparent")

                        Rectangle {
                            visible: root.activeSection === modelData.id
                            anchors.left: parent.left; anchors.top: parent.top; anchors.bottom: parent.bottom
                            width: 3; color: Theme.accent
                        }

                        Row {
                            anchors.verticalCenter: parent.verticalCenter
                            anchors.left: parent.left
                            anchors.leftMargin: 24
                            spacing: 12
                            Text {
                                text: modelData.idx
                                color: root.activeSection === modelData.id ? Theme.accent : Theme.fgDim
                                font.family: Theme.fontMono
                                font.pixelSize: 10
                                anchors.verticalCenter: parent.verticalCenter
                            }
                            Text {
                                text: modelData.label
                                color: root.activeSection === modelData.id ? Theme.fg : Theme.fgMuted
                                font.family: Theme.fontUi
                                font.pixelSize: 14
                            }
                        }

                        MouseArea {
                            id: navMa
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: { SoundEngine.play("tick"); root.activeSection = modelData.id; }
                        }
                    }
                }

                Item { Layout.fillHeight: true }

                // Controls moved to top-right header; keep sidebar bottom clean with version
                Text {
                    Layout.leftMargin: 24
                    text: "concourse v0.1"
                    color: Theme.fgDim
                    font.family: Theme.fontMono
                    font.pixelSize: 10
                }
            }
        }

        // RIGHT CONTENT AREA
        ColumnLayout {
            Layout.fillWidth: true
            Layout.fillHeight: true
            spacing: 0

            // Section Header with TOP-RIGHT universal window controls (– □ ×)
            Rectangle {
                Layout.fillWidth: true
                implicitHeight: root.activeSection === "appearance" ? 96 : 70
                color: Theme.bg
                Rectangle { anchors.bottom: parent.bottom; anchors.left: parent.left; anchors.right: parent.right; height: 1; color: Theme.border }

                ColumnLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 40
                    anchors.rightMargin: 20
                    anchors.topMargin: 18
                    spacing: 10

                    RowLayout {
                        Layout.fillWidth: true
                        Text {
                            text: root.activeSection
                            color: Theme.fg
                            font.family: Theme.fontDisplay
                            font.pixelSize: 30
                            font.weight: Font.ExtraLight
                        }
                        Item { Layout.fillWidth: true }
                        Row {
                            spacing: 4
                            Rectangle {
                                width: 28; height: 26; color: minMa2.containsMouse ? Theme.bgHover : "transparent"; border.width: 1; border.color: Theme.borderStrong
                                Text { anchors.centerIn: parent; text: "–"; color: Theme.fgMuted; font.pixelSize: 13 }
                                MouseArea { id: minMa2; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: { SoundEngine.play("toggle"); root.minimizeRequested(); } }
                            }
                            Rectangle {
                                width: 28; height: 26; color: clsMa2.containsMouse ? Theme.cCrimson : "transparent"; border.width: 1; border.color: clsMa2.containsMouse ? Theme.cCrimson : Theme.borderStrong
                                Text { anchors.centerIn: parent; text: "×"; color: clsMa2.containsMouse ? "#ffffff" : Theme.fgMuted; font.pixelSize: 13 }
                                MouseArea { id: clsMa2; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: { SoundEngine.play("toggle"); root.closeRequested(); } }
                            }
                        }
                    }

                    Row {
                        visible: root.activeSection === "appearance"
                        spacing: 24
                        Repeater {
                            model: ["desktop", "dock"]
                            delegate: Text {
                                text: modelData
                                color: root.appearanceTab === modelData ? Theme.accent : Theme.fgDim
                                font.family: Theme.fontDisplay
                                font.pixelSize: 18
                                font.weight: Font.Light
                                MouseArea {
                                    anchors.fill: parent
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: { SoundEngine.play("tick"); root.appearanceTab = modelData; }
                                }
                            }
                        }
                    }
                }
            }

            // Scrollable Section Body
            Flickable {
                Layout.fillWidth: true
                Layout.fillHeight: true
                contentHeight: sectionBody.implicitHeight + 80
                clip: true

                Column {
                    id: sectionBody
                    x: 40
                    y: 28
                    width: Math.min(parent.width - 80, 600)
                    spacing: 20

                    // =====================================================
                    // APPEARANCE -> DESKTOP
                    // =====================================================
                    Column {
                        visible: root.activeSection === "appearance" && root.appearanceTab === "desktop"
                        width: parent.width
                        spacing: 18

                        Text { text: "surface theme"; color: Theme.fgMuted; font.family: Theme.fontMono; font.pixelSize: 11 }
                        Row {
                            spacing: 10
                            Repeater {
                                model: ["dark", "light"]
                                delegate: Rectangle {
                                    width: 130; height: 38
                                    color: Theme.themeMode === modelData ? Theme.accent : "transparent"
                                    border.width: 2
                                    border.color: Theme.themeMode === modelData ? Theme.accent : Theme.borderStrong
                                    Text {
                                        anchors.centerIn: parent
                                        text: modelData
                                        color: Theme.themeMode === modelData ? "#ffffff" : Theme.fg
                                        font.pixelSize: 13
                                    }
                                    MouseArea {
                                        anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                                        onClicked: { SoundEngine.play("tick"); Theme.themeMode = modelData; }
                                    }
                                }
                            }
                        }

                        Text { text: "accent color"; color: Theme.fgMuted; font.family: Theme.fontMono; font.pixelSize: 11 }
                        Grid {
                            columns: 5
                            spacing: 8
                            Repeater {
                                model: Theme.accents
                                delegate: Rectangle {
                                    width: 68; height: 46
                                    color: modelData.hex
                                    border.width: Theme.accentName === modelData.id ? 2 : 0
                                    border.color: Theme.fg
                                    Text {
                                        anchors.left: parent.left; anchors.bottom: parent.bottom; anchors.margins: 4
                                        text: modelData.id; color: "#ddffffff"
                                        font.family: Theme.fontMono; font.pixelSize: 9
                                    }
                                    MouseArea {
                                        anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                                        onClicked: { SoundEngine.play("tick"); Theme.accentName = modelData.id; }
                                    }
                                }
                            }
                        }

                        Rectangle { width: parent.width; height: 1; color: Theme.border }

                        // Glass sheen
                        RowLayout {
                            width: parent.width
                            Column {
                                Text { text: "glass sheen & depth"; color: Theme.fg; font.pixelSize: 14 }
                                Text { text: "smooth glossy bevel on tiles and desktop canvas"; color: Theme.fgMuted; font.pixelSize: 11 }
                            }
                            Item { Layout.fillWidth: true }
                            Rectangle {
                                width: 48; height: 22; border.width: 2
                                border.color: Theme.glassMode ? Theme.accent : Theme.fg
                                color: Theme.glassMode ? Theme.accent : "transparent"
                                Rectangle { width: 14; height: 14; y: 4; x: Theme.glassMode ? 30 : 4; color: Theme.glassMode ? "#ffffff" : Theme.fg; Behavior on x { NumberAnimation { duration: 140 } } }
                                MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: { SoundEngine.play("tick"); Theme.glassMode = !Theme.glassMode; } }
                            }
                        }

                        // Compact tiles
                        RowLayout {
                            width: parent.width
                            Column {
                                Text { text: "compact tile density"; color: Theme.fg; font.pixelSize: 14 }
                                Text { text: "smaller tile grid unit on the deck"; color: Theme.fgMuted; font.pixelSize: 11 }
                            }
                            Item { Layout.fillWidth: true }
                            Rectangle {
                                width: 48; height: 22; border.width: 2
                                border.color: Theme.dense ? Theme.accent : Theme.fg
                                color: Theme.dense ? Theme.accent : "transparent"
                                Rectangle { width: 14; height: 14; y: 4; x: Theme.dense ? 30 : 4; color: Theme.dense ? "#ffffff" : Theme.fg; Behavior on x { NumberAnimation { duration: 140 } } }
                                MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: { SoundEngine.play("tick"); Theme.dense = !Theme.dense; } }
                            }
                        }

                        // Reduce motion
                        RowLayout {
                            width: parent.width
                            Text { text: "reduce motion"; color: Theme.fg; font.pixelSize: 14 }
                            Item { Layout.fillWidth: true }
                            Rectangle {
                                width: 48; height: 22; border.width: 2
                                border.color: Theme.reduceMotion ? Theme.accent : Theme.fg
                                color: Theme.reduceMotion ? Theme.accent : "transparent"
                                Rectangle { width: 14; height: 14; y: 4; x: Theme.reduceMotion ? 30 : 4; color: Theme.reduceMotion ? "#ffffff" : Theme.fg; Behavior on x { NumberAnimation { duration: 140 } } }
                                MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: { SoundEngine.play("tick"); Theme.reduceMotion = !Theme.reduceMotion; } }
                            }
                        }

                        Rectangle { width: parent.width; height: 1; color: Theme.border }
                        Text { text: "desktop wallpaper path (optional)"; color: Theme.fgMuted; font.family: Theme.fontMono; font.pixelSize: 11 }
                        Rectangle {
                            width: parent.width; height: 38
                            color: Theme.bgElev
                            border.width: 1; border.color: Theme.borderStrong
                            TextInput {
                                anchors.fill: parent; anchors.margins: 10
                                color: Theme.fg; font.family: Theme.fontMono; font.pixelSize: 12
                                text: Theme.wallpaperPath
                                onTextChanged: Theme.wallpaperPath = text.trim()
                                Text {
                                    visible: parent.text.length === 0
                                    text: "/home/void/Pictures/wallpaper.jpg"
                                    color: Theme.fgDim; font.family: Theme.fontMono; font.pixelSize: 12
                                }
                            }
                        }
                    }

                    // =====================================================
                    // APPEARANCE -> DOCK (TOP BAR BEHAVIOR)
                    // =====================================================
                    Column {
                        visible: root.activeSection === "appearance" && root.appearanceTab === "dock"
                        width: parent.width
                        spacing: 18

                        Text { text: "layout behavior"; color: Theme.fgMuted; font.family: Theme.fontMono; font.pixelSize: 11 }
                        Text {
                            text: "overlay lets apps and deck use 100% of the screen while the bar floats on top.\npush reserves 36px at the top edge at all times."
                            color: Theme.fgDim
                            font.pixelSize: 12
                            lineHeight: 1.5
                            width: parent.width
                            wrapMode: Text.WordWrap
                        }
                        Row {
                            spacing: 10
                            Repeater {
                                model: ["overlay", "push"]
                                delegate: Rectangle {
                                    width: 140; height: 40
                                    color: Theme.barMode === modelData ? Theme.accent : "transparent"
                                    border.width: 2
                                    border.color: Theme.barMode === modelData ? Theme.accent : Theme.borderStrong
                                    Text {
                                        anchors.centerIn: parent
                                        text: modelData
                                        color: Theme.barMode === modelData ? "#ffffff" : Theme.fg
                                        font.pixelSize: 13
                                    }
                                    MouseArea {
                                        anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                                        onClicked: { SoundEngine.play("tick"); Theme.barMode = modelData; }
                                    }
                                }
                            }
                        }

                        Rectangle { width: parent.width; height: 1; color: Theme.border }

                        Text { text: "visibility"; color: Theme.fgMuted; font.family: Theme.fontMono; font.pixelSize: 11 }
                        Text {
                            text: "deck shows the top bar on deck/desktop and reveals it when hovering the top edge of any app."
                            color: Theme.fgDim
                            font.pixelSize: 12
                            lineHeight: 1.5
                            width: parent.width
                            wrapMode: Text.WordWrap
                        }
                        Row {
                            spacing: 10
                            Repeater {
                                model: [
                                    { id: "deck", label: "deck + hover" },
                                    { id: "always", label: "always visible" }
                                ]
                                delegate: Rectangle {
                                    width: 160; height: 40
                                    color: Theme.barVisibility === modelData.id ? Theme.accent : "transparent"
                                    border.width: 2
                                    border.color: Theme.barVisibility === modelData.id ? Theme.accent : Theme.borderStrong
                                    Text {
                                        anchors.centerIn: parent
                                        text: modelData.label
                                        color: Theme.barVisibility === modelData.id ? "#ffffff" : Theme.fg
                                        font.pixelSize: 13
                                    }
                                    MouseArea {
                                        anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                                        onClicked: { SoundEngine.play("tick"); Theme.barVisibility = modelData.id; }
                                    }
                                }
                            }
                        }
                    }

                    // =====================================================
                    // SOUND
                    // =====================================================
                    Column {
                        visible: root.activeSection === "sound"
                        width: parent.width
                        spacing: 16

                        RowLayout {
                            width: parent.width
                            Text { text: "ui sound effects"; color: Theme.fg; font.pixelSize: 15 }
                            Item { Layout.fillWidth: true }
                            Rectangle {
                                width: 48; height: 22; border.width: 2
                                border.color: Theme.soundsEnabled ? Theme.accent : Theme.fg
                                color: Theme.soundsEnabled ? Theme.accent : "transparent"
                                Rectangle { width: 14; height: 14; y: 4; x: Theme.soundsEnabled ? 30 : 4; color: Theme.soundsEnabled ? "#ffffff" : Theme.fg; Behavior on x { NumberAnimation { duration: 140 } } }
                                MouseArea {
                                    anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                                    onClicked: { Theme.soundsEnabled = !Theme.soundsEnabled; if (Theme.soundsEnabled) SoundEngine.play("notify"); }
                                }
                            }
                        }

                        Text {
                            text: "note: in a minimal fedora vm, ensure pipewire/alsa utils are installed:\nsudo dnf install -y pipewire-utils alsa-utils"
                            color: Theme.fgDim
                            font.family: Theme.fontMono
                            font.pixelSize: 11
                            lineHeight: 1.5
                        }

                        Rectangle { width: parent.width; height: 1; color: Theme.border }
                        Text { text: "preview cues"; color: Theme.fgMuted; font.family: Theme.fontMono; font.pixelSize: 11 }
                        Grid {
                            columns: 3
                            spacing: 10
                            Repeater {
                                model: ["press", "tick", "toggle", "plane", "snap", "notify"]
                                delegate: Rectangle {
                                    width: 150; height: 42
                                    color: sMa.containsMouse ? Theme.bgHover : Theme.tileNeutral
                                    border.width: 1; border.color: sMa.containsMouse ? Theme.accent : Theme.border
                                    Text {
                                        anchors.centerIn: parent
                                        text: "▶  " + modelData
                                        color: sMa.containsMouse ? Theme.accent : Theme.fg
                                        font.family: Theme.fontMono; font.pixelSize: 12
                                    }
                                    MouseArea {
                                        id: sMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                                        onClicked: SoundEngine.play(modelData)
                                    }
                                }
                            }
                        }
                    }

                    // =====================================================
                    // NETWORK (stub ready for NetworkManager)
                    // =====================================================
                    Column {
                        visible: root.activeSection === "network"
                        width: parent.width
                        spacing: 14
                        Text { text: "network manager integration coming next"; color: Theme.fgMuted; font.family: Theme.fontDisplay; font.pixelSize: 22; font.weight: Font.ExtraLight }
                        Text { text: "will hook into nmcli for wi-fi scanning, ethernet status, and vpn toggles."; color: Theme.fgDim; font.family: Theme.fontMono; font.pixelSize: 12; wrapMode: Text.WordWrap; width: parent.width }
                    }

                    // =====================================================
                    // DISPLAY (resolution, scaling, refresh via kscreen-doctor)
                    // =====================================================
                    Column {
                        visible: root.activeSection === "display"
                        width: parent.width
                        spacing: 18

                        Text { text: "resolution"; color: Theme.fgMuted; font.family: Theme.fontMono; font.pixelSize: 11 }
                        Row {
                            spacing: 8
                            Repeater {
                                model: ["1920x1080", "1600x900", "1280x720", "1024x768"]
                                delegate: Rectangle {
                                    width: 102; height: 34
                                    color: root.displayRes === modelData ? Theme.accent : "transparent"
                                    border.width: 1; border.color: root.displayRes === modelData ? Theme.accent : Theme.borderStrong
                                    Text { anchors.centerIn: parent; text: modelData; color: root.displayRes === modelData ? "#ffffff" : Theme.fgMuted; font.family: Theme.fontMono; font.pixelSize: 10 }
                                    MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: { SoundEngine.play("tick"); root.displayRes = modelData; } }
                                }
                            }
                        }

                        Text { text: "scale"; color: Theme.fgMuted; font.family: Theme.fontMono; font.pixelSize: 11 }
                        Row {
                            spacing: 8
                            Repeater {
                                model: ["1.0", "1.25", "1.5", "2.0"]
                                delegate: Rectangle {
                                    width: 72; height: 34
                                    color: root.displayScale === modelData ? Theme.accent : "transparent"
                                    border.width: 1; border.color: root.displayScale === modelData ? Theme.accent : Theme.borderStrong
                                    Text { anchors.centerIn: parent; text: modelData + "×"; color: root.displayScale === modelData ? "#ffffff" : Theme.fgMuted; font.family: Theme.fontMono; font.pixelSize: 11 }
                                    MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: { SoundEngine.play("tick"); root.displayScale = modelData; } }
                                }
                            }
                        }

                        Text { text: "refresh rate"; color: Theme.fgMuted; font.family: Theme.fontMono; font.pixelSize: 11 }
                        Row {
                            spacing: 8
                            Repeater {
                                model: ["60", "90", "120"]
                                delegate: Rectangle {
                                    width: 72; height: 34
                                    color: root.displayRate === modelData ? Theme.accent : "transparent"
                                    border.width: 1; border.color: root.displayRate === modelData ? Theme.accent : Theme.borderStrong
                                    Text { anchors.centerIn: parent; text: modelData + " hz"; color: root.displayRate === modelData ? "#ffffff" : Theme.fgMuted; font.family: Theme.fontMono; font.pixelSize: 11 }
                                    MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: { SoundEngine.play("tick"); root.displayRate = modelData; } }
                                }
                            }
                        }

                        Row {
                            spacing: 12
                            Rectangle {
                                width: 120; height: 36; color: Theme.accent
                                Text { anchors.centerIn: parent; text: "apply"; color: "#ffffff"; font.family: Theme.fontMono; font.pixelSize: 11 }
                                MouseArea {
                                    anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        SoundEngine.play("snap");
                                        if (root.compositor && root.compositor.hasKWin) {
                                            root.compositor.launchCommand("kscreen-doctor output.1.mode." + root.displayRes + "@" + root.displayRate + " output.1.scale." + root.displayScale);
                                            root.displayStatus = "applied " + root.displayRes + " @" + root.displayRate + "Hz (" + root.displayScale + "×)";
                                        } else {
                                            root.displayStatus = "preview mode (applies on kwin)";
                                        }
                                    }
                                }
                            }
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: root.displayStatus
                                color: Theme.accent
                                font.family: Theme.fontMono
                                font.pixelSize: 11
                            }
                        }
                    }

                    // =====================================================
                    // SYSTEM
                    // =====================================================
                    Column {
                        visible: root.activeSection === "system"
                        width: parent.width
                        spacing: 16

                        Row {
                            spacing: 14
                            Rectangle {
                                width: 190; height: 92; color: Theme.tileNeutral; border.width: 1; border.color: Theme.border
                                Column {
                                    anchors.centerIn: parent
                                    Text { text: "cpu"; color: Theme.fgMuted; font.family: Theme.fontMono; font.pixelSize: 11 }
                                    Text { text: (root.sysMon ? root.sysMon.cpuPercent : 0) + "%"; color: Theme.accent; font.family: Theme.fontDisplay; font.pixelSize: 38; font.weight: Font.ExtraLight }
                                }
                            }
                            Rectangle {
                                width: 190; height: 92; color: Theme.tileNeutral; border.width: 1; border.color: Theme.border
                                Column {
                                    anchors.centerIn: parent
                                    Text { text: "memory"; color: Theme.fgMuted; font.family: Theme.fontMono; font.pixelSize: 11 }
                                    Text { text: (root.sysMon ? root.sysMon.ramPercent : 0) + "%"; color: Theme.fg; font.family: Theme.fontDisplay; font.pixelSize: 38; font.weight: Font.ExtraLight }
                                }
                            }
                        }

                        Rectangle { width: parent.width; height: 1; color: Theme.border }
                        Text {
                            text: "environment: concourse shell (kwin 6)\nbackend: " + (root.compositor && root.compositor.hasKWin ? "kwin dbus bridge + kdecoration3" : "detached") + "\n\nshortcuts:\n  meta / meta+d   deck\n  meta+space      global search (double-tap meta)\n  alt+tab         quick switch / panorama\n  meta+tab        panorama multitasking\n  meta+return     tunnel\n  meta+q          close active window\n  print           screenshot"
                            color: Theme.fgMuted
                            font.family: Theme.fontMono
                            font.pixelSize: 12
                            lineHeight: 1.6
                        }
                    }

                    // =====================================================
                    // ACCOUNT (local user + lock & sleep timeouts)
                    // =====================================================
                    Column {
                        visible: root.activeSection === "account"
                        width: parent.width
                        spacing: 18

                        RowLayout {
                            spacing: 16
                            Rectangle {
                                width: 64; height: 64; color: Theme.accent
                                Text { anchors.centerIn: parent; text: "V"; color: "#ffffff"; font.family: Theme.fontDisplay; font.pixelSize: 30; font.weight: Font.Light }
                            }
                            Column {
                                spacing: 4
                                Text { text: "void"; color: Theme.fg; font.family: Theme.fontDisplay; font.pixelSize: 28; font.weight: Font.ExtraLight }
                                Text { text: "local account · concourse session"; color: Theme.fgMuted; font.family: Theme.fontMono; font.pixelSize: 11 }
                            }
                        }

                        Rectangle { width: parent.width; height: 1; color: Theme.border }

                        Text { text: "lock screen after"; color: Theme.fgMuted; font.family: Theme.fontMono; font.pixelSize: 11 }
                        Row {
                            spacing: 8
                            Repeater {
                                model: ["never", "5m", "15m", "30m"]
                                delegate: Rectangle {
                                    width: 82; height: 34
                                    color: root.lockTimeout === modelData ? Theme.accent : "transparent"
                                    border.width: 1; border.color: root.lockTimeout === modelData ? Theme.accent : Theme.borderStrong
                                    Text { anchors.centerIn: parent; text: modelData; color: root.lockTimeout === modelData ? "#ffffff" : Theme.fgMuted; font.family: Theme.fontMono; font.pixelSize: 11 }
                                    MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: { SoundEngine.play("tick"); root.lockTimeout = modelData; } }
                                }
                            }
                        }

                        Text { text: "sleep after"; color: Theme.fgMuted; font.family: Theme.fontMono; font.pixelSize: 11 }
                        Row {
                            spacing: 8
                            Repeater {
                                model: ["never", "15m", "30m", "1h"]
                                delegate: Rectangle {
                                    width: 82; height: 34
                                    color: root.sleepTimeout === modelData ? Theme.accent : "transparent"
                                    border.width: 1; border.color: root.sleepTimeout === modelData ? Theme.accent : Theme.borderStrong
                                    Text { anchors.centerIn: parent; text: modelData; color: root.sleepTimeout === modelData ? "#ffffff" : Theme.fgMuted; font.family: Theme.fontMono; font.pixelSize: 11 }
                                    MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: { SoundEngine.play("tick"); root.sleepTimeout = modelData; } }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
