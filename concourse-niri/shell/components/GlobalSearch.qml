import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import "."

/*
 * GlobalSearch.qml
 * The exact original Concourse seamless Search UI — upgraded to work globally over ANY app:
 * - Same 64px ExtraLight "search" header at (64, 38)
 * - Same inline ghost autofill (Tab to complete!)
 * - Same borderless "name  ↗" recommendation list
 * - Scroll up anywhere -> smoothly closes back (without minimizing any app!)
 * - Expanded with live safe math calculator + ALL Concourse apps (incl. chronos) + ALL 3rd-party apps + ~/ files
 * - Translucent uniform backdrop shows the live app right behind it — zero boxed card, zero jitter!
 */
PanelWindow {
    id: root

    property bool open: false
    property var compositor: null
    property var allDesktopApps: []
    property var indexedFiles: []
    property int selectedIndex: 0

    signal dismissed()
    signal launchConcourse(string name)
    signal openFile(string path)

    visible: open || fadeWrap.opacity > 0.01
    anchors { top: true; bottom: true; left: true; right: true }
    color: "transparent"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.exclusionMode: ExclusionMode.Ignore
    WlrLayershell.keyboardFocus: open ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

    onOpenChanged: {
        if (open) {
            searchInput.text = "";
            selectedIndex = 0;
            focusTimer.restart();
            if (indexedFiles.length === 0) fileIndexProc.running = true;
        }
    }

    Timer {
        id: focusTimer
        interval: 25
        repeat: false
        onTriggered: searchInput.forceActiveFocus()
    }

    Process {
        id: fileIndexProc
        command: ["sh", "-c", "find \"$HOME\" -maxdepth 3 -not -path '*/.*' -type f 2>/dev/null | head -n 400"]
        stdout: SplitParser {
            splitMarker: ""
            onRead: (chunk) => {
                root.indexedFiles = chunk.split(/\r?\n/).map(s => s.trim()).filter(s => s.length > 0);
            }
        }
    }

    // Safe calculator evaluator
    function evalMath(raw) {
        const expr = raw.trim().replace(/\^/g, "**").replace(/√/g, "Math.sqrt");
        if (expr.length < 2) return null;
        if (!/^[\d+\-*/().%\s,a-zA-Z]+$/.test(expr)) return null;
        if (!/[+\-*/%^]|sqrt|abs|round|floor|ceil|sin|cos|tan|log|pi/i.test(expr)) return null;
        const safe = expr
            .replace(/\bsqrt\b/gi, "Math.sqrt")
            .replace(/\babs\b/gi, "Math.abs")
            .replace(/\bround\b/gi, "Math.round")
            .replace(/\bfloor\b/gi, "Math.floor")
            .replace(/\bceil\b/gi, "Math.ceil")
            .replace(/\bpi\b/gi, "Math.PI")
            .replace(/\bsin\b/gi, "Math.sin")
            .replace(/\bcos\b/gi, "Math.cos")
            .replace(/\btan\b/gi, "Math.tan")
            .replace(/\blog\b/gi, "Math.log10");
        const stripped = safe.replace(/Math\.(sqrt|abs|round|floor|ceil|PI|sin|cos|tan|log10)/g, "");
        if (/[a-zA-Z_$]/.test(stripped)) return null;
        try {
            const val = Function("\"use strict\"; return (" + safe + ");")();
            if (typeof val === "number" && isFinite(val)) {
                return Number.isInteger(val) ? String(val) : String(Math.round(val * 1000000) / 1000000);
            }
        } catch (e) {}
        return null;
    }

    readonly property var results: {
        const q = searchInput.text.trim();
        const ql = q.toLowerCase();
        const out = [];

        const calc = evalMath(q);
        if (calc !== null) {
            out.push({ kind: "calc", name: "= " + calc, sub: "enter to copy  ·  " + q, value: calc });
        }

        const suite = [
            { id: "index",    name: "index",    sub: "files" },
            { id: "tunnel",   name: "tunnel",   sub: "terminal" },
            { id: "manifest", name: "manifest", sub: "notes" },
            { id: "lens",     name: "lens",     sub: "photos" },
            { id: "pulse",    name: "pulse",    sub: "music" },
            { id: "chronos",  name: "chronos",  sub: "alarms & time" },
            { id: "control",  name: "control",  sub: "settings" }
        ];
        for (let i = 0; i < suite.length; i++) {
            const a = suite[i];
            if (ql.length === 0 || a.name.indexOf(ql) === 0 || a.name.indexOf(ql) >= 0 || a.sub.indexOf(ql) >= 0) {
                out.push({ kind: "concourse", id: a.id, name: a.name, sub: a.sub });
            }
        }

        if (ql.length > 0 && allDesktopApps) {
            for (let j = 0; j < allDesktopApps.length; j++) {
                const d = allDesktopApps[j];
                const nm = (d.name || "").toString();
                if (nm.toLowerCase().indexOf(ql) !== -1) {
                    out.push({ kind: "desktop", entry: d, name: nm.toLowerCase(), sub: "app" });
                }
                if (out.length >= 12) break;
            }
        }

        if (ql.length >= 2 && indexedFiles.length > 0) {
            let added = 0;
            for (let k = 0; k < indexedFiles.length && added < 5; k++) {
                const fp = indexedFiles[k];
                const base = fp.split("/").pop();
                if (base.toLowerCase().indexOf(ql) !== -1) {
                    out.push({ kind: "file", path: fp, name: base.toLowerCase(), sub: fp });
                    added++;
                }
            }
        }
        return ql.length === 0 ? out.slice(0, 5) : out.slice(0, 9);
    }

    readonly property string autofillTail: {
        const q = searchInput.text.trim().toLowerCase();
        if (!q || results.length === 0 || results[0].kind === "calc") return "";
        const top = results[0].name;
        return top.indexOf(q) === 0 ? top.slice(q.length) : "";
    }

    function runItem(item) {
        if (!item) return;
        if (item.kind === "calc") {
            SoundEngine.play("snap");
            Quickshell.execDetached(["wl-copy", item.value]);
        } else if (item.kind === "concourse") {
            launchConcourse(item.id);
        } else if (item.kind === "desktop" && compositor) {
            compositor.launchDesktopEntry(item.entry);
        } else if (item.kind === "file") {
            openFile(item.path);
        }
        dismissed();
    }

    Item {
        id: fadeWrap
        anchors.fill: parent
        opacity: root.open ? 1.0 : 0.0
        Behavior on opacity { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }

        // Uniform translucent wash so the live app (or Deck!) shows straight through behind it!
        Rectangle {
            anchors.fill: parent
            color: Theme.isDark ? "#bf030806" : "#ccecf2ef"
            MouseArea { anchors.fill: parent; onClicked: root.dismissed() }
        }

        // Scroll up anywhere smoothly closes Search back (app stays open underneath!)
        MouseArea {
            anchors.fill: parent
            acceptedButtons: Qt.NoButton
            z: 50
            onWheel: (wheel) => {
                if (wheel.angleDelta.y > 0) {
                    SoundEngine.play("toggle");
                    root.dismissed();
                }
                wheel.accepted = true;
            }
        }

        // Exact original seamless Search column — NO boxed card, NO seam band, ZERO jitter!
        Column {
            x: 64
            y: root.open ? 38 : 24
            width: Math.min(640, parent.width - 128)
            spacing: 14
            z: 20
            Behavior on y { NumberAnimation { duration: 200; easing.type: Easing.OutCubic } }

            RowLayout {
                width: parent.width
                Text {
                    text: "search"
                    color: Theme.fg
                    font.family: Theme.fontDisplay
                    font.pixelSize: 64
                    font.weight: Font.ExtraLight
                    font.letterSpacing: -2.4
                }
                Item { Layout.fillWidth: true }
                Text {
                    text: "esc / scroll up ↑"
                    color: Theme.fgMuted
                    font.family: Theme.fontMono
                    font.pixelSize: 10
                }
                Rectangle {
                    width: 34; height: 30; color: "transparent"; border.width: 1; border.color: Theme.borderStrong
                    Text { anchors.centerIn: parent; text: "×"; color: Theme.fg; font.pixelSize: 16 }
                    MouseArea {
                        anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                        onClicked: { SoundEngine.play("toggle"); root.dismissed(); }
                    }
                }
            }

            // Same clean glass input with inline ghost autofill
            Rectangle {
                width: parent.width; height: 48
                color: Theme.isDark ? "#66000000" : "#66ffffff"
                border.width: 1; border.color: Theme.accent

                Item {
                    anchors.fill: parent
                    anchors.leftMargin: 14
                    anchors.rightMargin: 14

                    Text {
                        visible: searchInput.text.length > 0 && root.autofillTail.length > 0
                        anchors.verticalCenter: parent.verticalCenter
                        text: searchInput.text + root.autofillTail
                        color: Theme.isDark ? "#66ffffff" : "#66000000"
                        font.family: Theme.fontDisplay
                        font.pixelSize: 18
                        font.weight: Font.Light
                    }

                    TextInput {
                        id: searchInput
                        anchors.fill: parent
                        verticalAlignment: TextInput.AlignVCenter
                        color: Theme.fg
                        font.family: Theme.fontDisplay
                        font.pixelSize: 18
                        font.weight: Font.Light
                        selectionColor: Theme.accent
                        selectedTextColor: "#ffffff"
                        onTextChanged: root.selectedIndex = 0
                        Keys.onEscapePressed: { SoundEngine.play("toggle"); root.dismissed(); }
                        Keys.onDownPressed: root.selectedIndex = Math.min(Math.max(0, root.results.length - 1), root.selectedIndex + 1)
                        Keys.onUpPressed: root.selectedIndex = Math.max(0, root.selectedIndex - 1)
                        Keys.onTabPressed: (ev) => {
                            if (root.autofillTail.length > 0) {
                                text += root.autofillTail;
                                ev.accepted = true;
                            }
                        }
                        Keys.onReturnPressed: root.runItem(root.results[root.selectedIndex])
                        Keys.onEnterPressed: root.runItem(root.results[root.selectedIndex])
                        Text {
                            visible: parent.text.length === 0
                            text: "type to search apps, files, or calculate (e.g. 24*7)..."
                            color: Theme.fgDim
                            font.family: Theme.fontDisplay
                            font.pixelSize: 15
                            font.weight: Font.ExtraLight
                            anchors.verticalCenter: parent.verticalCenter
                        }
                    }
                }
            }

            // Same clean borderless "name  ↗" recommendation rows!
            Column {
                width: parent.width
                spacing: 8
                Repeater {
                    model: root.results
                    delegate: Row {
                        spacing: 12
                        Text {
                            text: modelData.name + (modelData.kind === "calc" ? "" : "  ↗")
                            color: modelData.kind === "calc" ? Theme.accent : ((index === root.selectedIndex || rMa.containsMouse) ? Theme.accent : Theme.fg)
                            font.family: Theme.fontDisplay
                            font.pixelSize: modelData.kind === "calc" ? 28 : 22
                            font.weight: Font.ExtraLight
                            MouseArea {
                                id: rMa
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onEntered: root.selectedIndex = index
                                onClicked: root.runItem(modelData)
                            }
                        }
                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: modelData.sub
                            color: Theme.fgDim
                            font.family: Theme.fontMono
                            font.pixelSize: 10
                            elide: Text.ElideRight
                        }
                    }
                }
            }
        }
    }
}
