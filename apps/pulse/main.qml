import QtQuick
import QtQuick.Window
import "../../shell/apps" as ShellApps

Window {
    id: win
    width: 860
    height: 600
    visible: true
    title: "pulse — concourse"
    color: "#000000"

    ShellApps.PulseApp {
        anchors.fill: parent
        onCloseRequested: Qt.quit()
        onMinimizeRequested: win.showMinimized()
    }
}
