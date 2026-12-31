import QtQuick
import QtQuick.Window
import "../../shell/apps" as ShellApps

Window {
    id: win
    width: 920
    height: 640
    visible: true
    title: "manifest — concourse"
    color: "#000000"

    ShellApps.ManifestApp {
        anchors.fill: parent
        onCloseRequested: Qt.quit()
        onMinimizeRequested: win.showMinimized()
    }
}
