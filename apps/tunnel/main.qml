import QtQuick
import QtQuick.Window
import "../../shell/apps" as ShellApps

Window {
    id: win
    width: 960
    height: 620
    visible: true
    title: "tunnel — concourse"
    color: "#000000"

    ShellApps.TunnelApp {
        anchors.fill: parent
        onCloseRequested: Qt.quit()
        onMinimizeRequested: win.showMinimized()
    }
}
