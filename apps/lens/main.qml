import QtQuick
import QtQuick.Window
import "../../shell/apps" as ShellApps

Window {
    id: win
    width: 1024
    height: 660
    visible: true
    title: "lens — concourse"
    color: "#000000"

    ShellApps.LensApp {
        anchors.fill: parent
        onCloseRequested: Qt.quit()
        onMinimizeRequested: win.showMinimized()
    }
}
