/*
 * Concourse Metro KWin 6 Window Decoration (Aurorae v2 / KDecoration3 QML)
 *
 * True compositor-owned Server-Side Decoration matching Concourse AppHeader:
 *   - 58px height, #101714 elevated surface with subtle glass sheen
 *   - 0px sharp corners, 1px hairline border (emerald accent when active)
 *   - Lowercase Open Sans Light 28px window title (native KWin caption)
 *   - Native Wayland ApplicationMenu button (org_kde_kwin_appmenu) right beside title
 *   - Flush top-right 44x34 minimize (–) and close (×) ONLY (double-click header maximizes)
 */
import QtQuick
import org.kde.kwin.decoration

Decoration {
    id: root
    alpha: false

    readonly property int headerH: 58
    readonly property color accentColor: "#008a00"
    readonly property color bgElev: "#101714"
    readonly property color bgHover: "#1c2622"
    readonly property color fgActive: "#ffffff"
    readonly property color fgInactive: "#7f8f88"
    readonly property color borderActive: "#23302b"
    readonly property color borderInactive: "#1a231f"
    readonly property bool isActive: decoration.client.active
    readonly property bool isMax: decoration.client.maximized

    // Full-frame surface
    Rectangle {
        anchors.fill: parent
        color: root.bgElev
        border.width: root.isMax ? 0 : 1
        border.color: root.isActive ? root.accentColor : root.borderInactive

        // 58px Metro Header
        Rectangle {
            id: topBar
            anchors.top: parent.top
            anchors.left: parent.left
            anchors.right: parent.right
            height: root.headerH
            color: root.bgElev

            // Glass sheen matching Concourse PyQt6/GTK AppHeader
            Rectangle {
                anchors.fill: parent
                gradient: Gradient {
                    GradientStop { position: 0.0; color: root.isActive ? "#16ffffff" : "#08ffffff" }
                    GradientStop { position: 1.0; color: "#00000000" }
                }
            }

            // Crisp bottom hairline divider
            Rectangle {
                anchors.bottom: parent.bottom
                anchors.left: parent.left
                anchors.right: parent.right
                height: 1
                color: root.isActive ? root.borderActive : root.borderInactive
            }

            // Draggable / double-click-to-maximize title row installed with KWin
            Item {
                id: titleRow
                anchors.fill: parent

                // Native Wayland ApplicationMenu button (pops real org_kde_kwin_appmenu!)
                // Positioned cleanly on the left beside the app title — only visible when the app exports menus.
                DecorationButton {
                    id: appMenuBtn
                    visible: decoration.client.hasApplicationMenu
                    buttonType: DecorationOptions.DecorationButtonApplicationMenu
                    width: visible ? 32 : 0
                    height: 32
                    anchors.left: parent.left
                    anchors.leftMargin: visible ? 14 : 0
                    anchors.verticalCenter: parent.verticalCenter

                    Rectangle {
                        anchors.fill: parent
                        color: appMenuBtn.hovered ? root.accentColor : "transparent"
                        Column {
                            anchors.centerIn: parent
                            spacing: 4
                            Rectangle { width: 14; height: 1; color: appMenuBtn.hovered ? "#ffffff" : (root.isActive ? root.accentColor : root.fgInactive) }
                            Rectangle { width: 14; height: 1; color: appMenuBtn.hovered ? "#ffffff" : (root.isActive ? root.accentColor : root.fgInactive) }
                            Rectangle { width: 14; height: 1; color: appMenuBtn.hovered ? "#ffffff" : (root.isActive ? root.accentColor : root.fgInactive) }
                        }
                    }
                }

                // Signature Concourse Metro lowercase Open Sans Light 28px window title
                Text {
                    id: caption
                    textFormat: Text.PlainText
                    anchors.left: appMenuBtn.right
                    anchors.leftMargin: decoration.client.hasApplicationMenu ? 10 : 22
                    anchors.right: ctrlRow.left
                    anchors.rightMargin: 14
                    anchors.verticalCenter: parent.verticalCenter
                    text: (decoration.client.caption || "").toLowerCase()
                    color: root.isActive ? root.fgActive : root.fgInactive
                    font.family: "Open Sans"
                    font.pixelSize: 26
                    font.weight: Font.ExtraLight
                    font.letterSpacing: -0.9
                    elide: Text.ElideMiddle
                    renderType: Text.NativeRendering
                    Behavior on color { ColorAnimation { duration: 120 } }
                }

                // Flush top-right 44x34 minimize (–) and close (×) ONLY
                Row {
                    id: ctrlRow
                    anchors.top: parent.top
                    anchors.right: parent.right
                    spacing: 0

                    // Single-click = minimize; Double-click = toggle maximize/restore!
                    Item {
                        id: minBtn
                        width: 44
                        height: 34
                        visible: decoration.client.minimizable

                        Timer {
                            id: minClickTimer
                            interval: 230
                            repeat: false
                            onTriggered: decoration.requestMinimize()
                        }

                        Rectangle {
                            anchors.fill: parent
                            color: minMa.containsMouse ? root.bgHover : "transparent"
                            Text {
                                anchors.centerIn: parent
                                text: "–"
                                color: minMa.containsMouse ? "#ffffff" : (root.isActive ? "#a0aba6" : root.fgInactive)
                                font.family: "Open Sans"
                                font.pixelSize: 15
                            }
                        }

                        MouseArea {
                            id: minMa
                            anchors.fill: parent
                            hoverEnabled: true
                            onClicked: {
                                if (minClickTimer.running) {
                                    minClickTimer.stop();
                                    decoration.requestToggleMaximization(Qt.LeftButton);
                                } else {
                                    minClickTimer.start();
                                }
                            }
                            onDoubleClicked: {
                                minClickTimer.stop();
                                decoration.requestToggleMaximization(Qt.LeftButton);
                            }
                        }
                    }

                    DecorationButton {
                        id: closeBtn
                        buttonType: DecorationOptions.DecorationButtonClose
                        width: 44
                        height: 34
                        visible: decoration.client.closeable

                        Rectangle {
                            anchors.fill: parent
                            color: closeBtn.hovered ? "#e51400" : "transparent"
                            Text {
                                anchors.centerIn: parent
                                text: "×"
                                color: closeBtn.hovered ? "#ffffff" : (root.isActive ? "#a0aba6" : root.fgInactive)
                                font.family: "Open Sans"
                                font.pixelSize: 16
                            }
                        }
                    }
                }

                Component.onCompleted: {
                    decoration.installTitleItem(titleRow);
                }
            }
        }
    }

    Component.onCompleted: {
        borders.setBorders(1);
        borders.setTitle(root.headerH);
        extendedBorders.setAllBorders(0);
        maximizedBorders.setBorders(0);
        maximizedBorders.setTitle(root.headerH);
    }
}
