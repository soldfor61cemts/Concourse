import QtQuick
import QtQuick.Window
import "../../shell/apps" as ShellApps

Window {
    id: win
    width: 980
    height: 640
    visible: true
    title: "control — concourse"
    color: "#000000"

    ShellApps.ControlApp {
        anchors.fill: parent
        onCloseRequested: Qt.quit()
        onMinimizeRequested: win.showMinimized()
    }
}
