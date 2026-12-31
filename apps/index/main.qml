import QtQuick
import QtQuick.Window
import "../../shell/apps" as ShellApps

Window {
    id: win
    width: 1080
    height: 680
    visible: true
    title: "index — concourse"
    color: "#000000"

    ShellApps.IndexApp {
        anchors.fill: parent
        onCloseRequested: Qt.quit()
        onMinimizeRequested: win.showMinimized()
    }
}
