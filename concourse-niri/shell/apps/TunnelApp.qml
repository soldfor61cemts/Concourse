import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import "../components"

/*
 * TunnelApp.qml — "tunnel"
 * Built-in Concourse terminal app.
 * Executes real shell commands via sh -c with live output, cd tracking,
 * command history (Up/Down), and clear.
 */
Rectangle {
    id: root
    color: Theme.bg

    property bool isSplit: false

    signal closeRequested()
    signal minimizeRequested()
    signal maximizeRequested()
    signal splitLeftRequested()
    signal splitRightRequested()

    property string cwd: Quickshell.env("HOME") || "/home/void"
    property var history: []
    property int historyIdx: -1
    property string outputText: "concourse · tunnel v0.1\ntype 'help' for built-in commands or run any linux command.\n"

    function appendLine(line) {
        outputText += line + "\n";
    }

    function runCommand(raw) {
        const cmd = raw.trim();
        if (!cmd) return;
        history.push(cmd);
        historyIdx = history.length;
        SoundEngine.play("tick");
        appendLine("❯ " + root.cwd.replace(Quickshell.env("HOME") || "", "~") + "  " + cmd);

        if (cmd === "clear") {
            outputText = "";
            return;
        }
        if (cmd === "help") {
            appendLine("built-in: clear, help, cd <dir>, exit");
            appendLine("everything else executes directly in sh.");
            return;
        }
        if (cmd === "exit") {
            root.closeRequested();
            return;
        }
        // Interactive commands (sudo / dnf / vim / htop) need a real PTY -> hand off cleanly to foot!
        if (/^(sudo|su|dnf|vim|nvim|nano|htop|top|ssh)\b/.test(cmd)) {
            appendLine("→ interactive command detected; launching real pty (foot)...");
            Quickshell.execDetached(["foot", "-e", "sh", "-c", "cd \"$1\" && " + cmd + "; echo; echo '[press enter to close]'; read _", "--", root.cwd]);
            return;
        }
        if (cmd === "cd" || cmd.startsWith("cd ")) {
            const target = cmd === "cd" ? (Quickshell.env("HOME") || "/") : cmd.slice(3).trim();
            cdProc.command = ["sh", "-c", "cd \"$1\" 2>/dev/null && cd \"$2\" 2>/dev/null && pwd", "--", root.cwd, target];
            cdProc.running = true;
            return;
        }

        cmdProc.command = ["sh", "-c", "cd \"$1\" && " + cmd, "--", root.cwd];
        cmdProc.running = true;
    }

    function openAtPath(path) {
        root.cwd = path;
        appendLine("── switched to " + path + " ──");
        cmdInput.forceActiveFocus();
    }

    Process {
        id: cdProc
        stdout: SplitParser {
            onRead: (line) => {
                const p = line.trim();
                if (p.length > 0) root.cwd = p;
            }
        }
    }

    Process {
        id: cmdProc
        stdout: SplitParser {
            onRead: (line) => root.appendLine(line)
        }
        stderr: SplitParser {
            onRead: (line) => root.appendLine("[err] " + line)
        }
    }

    ColumnLayout {
        anchors.fill: parent
        spacing: 0

        AppHeader {
            appName: "tunnel"
            subtitle: root.cwd
            isSplit: root.isSplit
            onCloseRequested: root.closeRequested()
            onMinimizeRequested: root.minimizeRequested()
            onMaximizeRequested: root.maximizeRequested()
            onSplitLeftRequested: root.splitLeftRequested()
            onSplitRightRequested: root.splitRightRequested()

            Rectangle {
                width: 68; height: 28
                color: ptyMa.containsMouse ? Theme.bgHover : "transparent"
                border.width: 1; border.color: Theme.borderStrong
                Text { anchors.centerIn: parent; text: "pty ↗"; color: Theme.fgMuted; font.family: Theme.fontMono; font.pixelSize: 10 }
                MouseArea {
                    id: ptyMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                    onClicked: { SoundEngine.play("press"); Quickshell.execDetached(["foot", "-D", root.cwd]); }
                }
            }

            Rectangle {
                width: 68; height: 28
                color: clrMa.containsMouse ? Theme.bgHover : "transparent"
                border.width: 1; border.color: Theme.borderStrong
                Text { anchors.centerIn: parent; text: "clear"; color: Theme.fgMuted; font.family: Theme.fontMono; font.pixelSize: 11 }
                MouseArea {
                    id: clrMa
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: { SoundEngine.play("tick"); root.outputText = ""; cmdInput.forceActiveFocus(); }
                }
            }
        }

        // Scrollable Output
        Flickable {
            id: outFlick
            Layout.fillWidth: true
            Layout.fillHeight: true
            contentWidth: width
            contentHeight: outText.implicitHeight + 36
            clip: true
            onContentHeightChanged: {
                if (contentHeight > height) contentY = contentHeight - height;
            }

            TextEdit {
                id: outText
                width: outFlick.width - 48
                x: 24
                y: 16
                readOnly: true
                selectByMouse: true
                wrapMode: Text.WrapAnywhere
                text: root.outputText
                color: Theme.fg
                font.family: Theme.fontMono
                font.pixelSize: 13
            }

            MouseArea {
                anchors.fill: parent
                acceptedButtons: Qt.LeftButton
                propagateComposedEvents: true
                onClicked: cmdInput.forceActiveFocus()
            }
        }

        // Prompt Bar
        Rectangle {
            Layout.fillWidth: true
            implicitHeight: 48
            color: Theme.bgElev
            Rectangle { anchors.top: parent.top; anchors.left: parent.left; anchors.right: parent.right; height: 1; color: Theme.borderStrong }

            RowLayout {
                anchors.fill: parent
                anchors.leftMargin: 24
                anchors.rightMargin: 24
                spacing: 10

                Text {
                    text: "❯"
                    color: Theme.accent
                    font.family: Theme.fontMono
                    font.pixelSize: 14
                    font.weight: Font.Bold
                }

                TextInput {
                    id: cmdInput
                    Layout.fillWidth: true
                    color: Theme.fg
                    font.family: Theme.fontMono
                    font.pixelSize: 13
                    focus: true
                    selectionColor: Theme.accent
                    onAccepted: {
                        root.runCommand(text);
                        text = "";
                    }
                    Keys.onUpPressed: {
                        if (root.history.length === 0) return;
                        root.historyIdx = Math.max(0, root.historyIdx - 1);
                        text = root.history[root.historyIdx];
                    }
                    Keys.onDownPressed: {
                        if (root.history.length === 0) return;
                        root.historyIdx = Math.min(root.history.length, root.historyIdx + 1);
                        text = root.historyIdx < root.history.length ? root.history[root.historyIdx] : "";
                    }
                    Keys.onEscapePressed: root.closeRequested()

                    Text {
                        visible: parent.text.length === 0
                        text: "enter command..."
                        color: Theme.fgDim
                        font.family: Theme.fontMono
                        font.pixelSize: 13
                    }
                }
            }
        }
    }
}
