import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import "../components"

/*
 * IndexApp.qml — "index"
 * Upgraded per user design feedback:
 * - Search + integrated directory bar right beside "index ▾"
 * - Folder open/closed toggle button left of search switches between folder-only vs recursive search
 * - Single clean "+ new" button opens a rich modal to pick name, type (folder/file/note/script),
 *   and custom tile icon glyph!
 */
Rectangle {
    id: root
    color: Theme.bg

    property bool isSplit: false
    property string currentPath: Quickshell.env("HOME") || "/home/void"
    property var entries: []
    property var selectedEntry: null
    property string viewPref: "auto"     // "auto" | "tiles" | "list"
    property string searchQuery: ""
    property bool folderScoped: true     // true = this folder only; false = recursive find
    property bool newModalOpen: false
    property string newType: "folder"    // folder | file | note | script
    property string newIcon: "▤"
    property var customIcons: ({})       // { fullPath: glyph }

    readonly property var filteredEntries: {
        const q = searchQuery.trim().toLowerCase();
        if (!q || !folderScoped) return entries;
        return entries.filter(e => e.name.toLowerCase().includes(q));
    }
    readonly property bool useTiles: viewPref === "tiles" || (viewPref === "auto" && filteredEntries.length <= 12)

    property string metaSize: "—"
    property string metaType: "—"
    property string metaPerms: "—"
    property string metaMod: "—"

    signal closeRequested()
    signal minimizeRequested()
    signal maximizeRequested()
    signal splitLeftRequested()
    signal splitRightRequested()
    signal openInTunnel(string path)
    signal openFileInManifest(string path)

    function formatBytes(b) {
        if (b < 1024) return b + " B";
        if (b < 1024 * 1024) return (b / 1024).toFixed(1) + " KB";
        if (b < 1024 * 1024 * 1024) return (b / (1024 * 1024)).toFixed(1) + " MB";
        return (b / (1024 * 1024 * 1024)).toFixed(2) + " GB";
    }

    function fileExt(name, isDir) {
        if (isDir) return "folder";
        const idx = name.lastIndexOf(".");
        if (idx <= 0 || idx === name.length - 1) return "file";
        return name.slice(idx + 1).toLowerCase() + " file";
    }

    function fileGlyph(entry) {
        const fp = fullPathOf(entry);
        if (customIcons[fp]) return customIcons[fp];
        if (entry.isDir) return "▤";
        const ext = (entry.name.includes(".") ? entry.name.split(".").pop() : "").toLowerCase();
        if (["png", "jpg", "jpeg", "webp", "svg"].includes(ext)) return "◫";
        if (["mp3", "wav", "flac", "ogg"].includes(ext)) return "♪";
        if (["qml", "js", "ts", "py", "rs", "c", "cpp", "sh", "json"].includes(ext)) return ">_";
        if (["md", "txt", "log", "conf"].includes(ext)) return "✎";
        return "▭";
    }

    function fullPathOf(entry) {
        if (!entry) return currentPath;
        if (entry.absPath) return entry.absPath;
        const base = currentPath === "/" ? "" : currentPath.replace(/\/+$/, "");
        return base + "/" + entry.name;
    }

    function openEntry(entry) {
        if (!entry) return;
        SoundEngine.play("press");
        if (entry.isDir) loadDir(fullPathOf(entry));
        else openFileInManifest(fullPathOf(entry));
    }

    function selectEntry(entry) {
        selectedEntry = entry;
        metaType = fileExt(entry.name, entry.isDir);
        metaSize = "…"; metaPerms = "…"; metaMod = "…";
        statProc.command = ["sh", "-c", "stat -c '%s|%A|%y' \"$1\" 2>/dev/null", "--", fullPathOf(entry)];
        statProc.running = true;
    }

    function loadDir(path) {
        if (!path || path.length === 0) return;
        currentPath = path;
        entries = [];
        selectedEntry = null;
        metaSize = "—"; metaType = "—"; metaPerms = "—"; metaMod = "—";
        lsProc.command = ["sh", "-c", "ls -1Ap --group-directories-first \"$1\" 2>/dev/null | head -n 160", "--", path];
        lsProc.running = true;
    }

    function runSearch() {
        const q = searchQuery.trim();
        if (!q || folderScoped) {
            if (!folderScoped && !q) loadDir(currentPath);
            return;
        }
        entries = [];
        findProc.command = ["sh", "-c", "find \"$1\" -maxdepth 3 -iname \"*$2*\" 2>/dev/null | head -n 80", "--", currentPath, q];
        findProc.running = true;
    }

    function createFromModal(rawName) {
        let name = rawName.trim();
        if (!name) return;
        if (newType === "note" && !name.includes(".")) name += ".md";
        if (newType === "script" && !name.includes(".")) name += ".sh";
        const base = currentPath === "/" ? "" : currentPath.replace(/\/+$/, "");
        const target = base + "/" + name;

        const map = Object.assign({}, customIcons);
        map[target] = newIcon;
        customIcons = map;

        if (newType === "folder") mkProc.command = ["mkdir", "-p", target];
        else if (newType === "script") mkProc.command = ["sh", "-c", "printf '#!/usr/bin/env bash\\n' > \"$1\" && chmod +x \"$1\"", "--", target];
        else mkProc.command = ["touch", target];
        newModalOpen = false;
        mkProc.running = true;
    }

    function goUp() {
        const parts = currentPath.replace(/\/+$/, "").split("/");
        if (parts.length <= 2) { loadDir("/"); return; }
        parts.pop();
        loadDir(parts.join("/") || "/");
    }

    Component.onCompleted: loadDir(currentPath)

    Process {
        id: lsProc
        stdout: SplitParser {
            onRead: (line) => {
                const name = line.trim();
                if (!name) return;
                const isDir = name.endsWith("/");
                const clean = isDir ? name.slice(0, -1) : name;
                const arr = root.entries.slice();
                arr.push({ name: clean, isDir: isDir });
                root.entries = arr;
            }
        }
    }

    Process {
        id: findProc
        stdout: SplitParser {
            onRead: (line) => {
                const fp = line.trim();
                if (!fp) return;
                const name = fp.split("/").pop() || fp;
                const arr = root.entries.slice();
                arr.push({ name: name, isDir: false, absPath: fp });
                root.entries = arr;
            }
        }
    }

    Process {
        id: statProc
        stdout: SplitParser {
            onRead: (line) => {
                const parts = line.trim().split("|");
                if (parts.length >= 3) {
                    const bytes = Number(parts[0]);
                    root.metaSize = isNaN(bytes) ? parts[0] : root.formatBytes(bytes);
                    root.metaPerms = parts[1];
                    root.metaMod = parts[2].slice(0, 16);
                }
            }
        }
    }

    Process {
        id: mkProc
        onExited: {
            SoundEngine.play("tick");
            root.loadDir(root.currentPath);
        }
    }

    ColumnLayout {
        anchors.fill: parent
        spacing: 0

        // Universal AppHeader with INTEGRATED SEARCH + FOLDER-SCOPE TOGGLE + DIRECTORY beside title!
        AppHeader {
            appName: "index"
            isSplit: root.isSplit
            onCloseRequested: root.closeRequested()
            onMinimizeRequested: root.minimizeRequested()
            onMaximizeRequested: root.maximizeRequested()
            onSplitLeftRequested: root.splitLeftRequested()
            onSplitRightRequested: root.splitRightRequested()

            // Unified Search & Directory Ribbon
            Rectangle {
                Layout.fillWidth: true
                Layout.maximumWidth: 520
                implicitHeight: 34
                color: Theme.bg
                border.width: 1
                border.color: searchInp.activeFocus ? Theme.accent : Theme.borderStrong

                RowLayout {
                    anchors.fill: parent
                    spacing: 0

                    // Folder open/closed toggle button (scope: current folder vs recursive)
                    Rectangle {
                        width: 38
                        Layout.fillHeight: true
                        color: root.folderScoped ? Theme.accent : Theme.tileNeutral
                        Text {
                            anchors.centerIn: parent
                            text: root.folderScoped ? "▤" : "◎"
                            color: root.folderScoped ? "#ffffff" : Theme.fgMuted
                            font.pixelSize: 13
                        }
                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                SoundEngine.play("tick");
                                root.folderScoped = !root.folderScoped;
                                if (root.folderScoped) root.loadDir(root.currentPath);
                                else root.runSearch();
                            }
                        }
                    }

                    TextInput {
                        id: searchInp
                        Layout.fillWidth: true
                        Layout.leftMargin: 10
                        Layout.rightMargin: 10
                        color: Theme.fg
                        font.family: Theme.fontMono
                        font.pixelSize: 12
                        verticalAlignment: TextInput.AlignVCenter
                        onTextChanged: {
                            root.searchQuery = text;
                            if (!root.folderScoped) root.runSearch();
                        }
                        Text {
                            visible: parent.text.length === 0
                            text: (root.folderScoped ? "in " : "global ") + root.currentPath
                            color: Theme.fgDim
                            font.family: Theme.fontMono
                            font.pixelSize: 11
                            elide: Text.ElideMiddle
                            width: parent.width
                            anchors.verticalCenter: parent.verticalCenter
                        }
                    }

                    Text {
                        visible: root.searchQuery.length > 0
                        Layout.rightMargin: 10
                        text: "×"
                        color: Theme.fgMuted
                        font.pixelSize: 14
                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: { searchInp.text = ""; root.loadDir(root.currentPath); }
                        }
                    }
                }
            }
        }

        // Sub-bar: Bookmarks on left · Single clean "+ new" button + tiles/list toggle on right
        Rectangle {
            Layout.fillWidth: true
            implicitHeight: 44
            color: Theme.bg
            Rectangle { anchors.bottom: parent.bottom; anchors.left: parent.left; anchors.right: parent.right; height: 1; color: Theme.border }

            RowLayout {
                anchors.fill: parent
                anchors.leftMargin: 28
                anchors.rightMargin: 20
                spacing: 20

                Repeater {
                    model: [
                        { label: "home", path: Quickshell.env("HOME") || "/home/void" },
                        { label: "metro", path: "/mnt/metro" },
                        { label: "tmp", path: "/tmp" },
                        { label: "root", path: "/" }
                    ]
                    delegate: Text {
                        text: modelData.label
                        color: root.currentPath === modelData.path ? Theme.accent : Theme.fgDim
                        font.family: Theme.fontDisplay; font.pixelSize: 16; font.weight: Font.Light
                        MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: { SoundEngine.play("tick"); root.loadDir(modelData.path); } }
                    }
                }

                Text {
                    text: "↑ up"
                    color: upMa.containsMouse ? Theme.fg : Theme.fgMuted
                    font.family: Theme.fontMono; font.pixelSize: 11
                    MouseArea { id: upMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: { SoundEngine.play("tick"); root.goUp(); } }
                }

                Item { Layout.fillWidth: true }

                // Simple "+ new" button (opens modal with name, type, and custom tile icon)
                Rectangle {
                    width: 78; height: 28
                    color: Theme.accent
                    Text { anchors.centerIn: parent; text: "+ new"; color: "#ffffff"; font.family: Theme.fontMono; font.pixelSize: 11 }
                    MouseArea {
                        anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                        onClicked: { SoundEngine.play("tick"); root.newModalOpen = true; newNameInp.forceActiveFocus(); }
                    }
                }

                Row {
                    spacing: 2
                    Repeater {
                        model: ["tiles", "list"]
                        delegate: Rectangle {
                            width: 48; height: 28
                            color: (root.useTiles && modelData === "tiles") || (!root.useTiles && modelData === "list") ? Theme.tileNeutral : "transparent"
                            border.width: 1
                            border.color: (root.useTiles && modelData === "tiles") || (!root.useTiles && modelData === "list") ? Theme.accent : Theme.borderStrong
                            Text {
                                anchors.centerIn: parent; text: modelData
                                color: (root.useTiles && modelData === "tiles") || (!root.useTiles && modelData === "list") ? Theme.accent : Theme.fgMuted
                                font.family: Theme.fontMono; font.pixelSize: 10
                            }
                            MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: { SoundEngine.play("tick"); root.viewPref = modelData; } }
                        }
                    }
                }
            }
        }

        // Main Split: Content + Right Inspector
        RowLayout {
            Layout.fillWidth: true
            Layout.fillHeight: true
            spacing: 0

            Item {
                Layout.fillWidth: true
                Layout.fillHeight: true

                Text {
                    visible: root.filteredEntries.length === 0
                    anchors.centerIn: parent
                    text: root.searchQuery.length > 0 ? "no matches" : "empty directory"
                    color: Theme.fgDim; font.family: Theme.fontDisplay; font.pixelSize: 24; font.weight: Font.ExtraLight
                }

                // TILES MODE
                GridView {
                    visible: root.useTiles && root.filteredEntries.length > 0
                    anchors.fill: parent; anchors.margins: 24
                    cellWidth: 158; cellHeight: 126; clip: true
                    model: root.filteredEntries

                    delegate: Rectangle {
                        readonly property bool isSelected: root.selectedEntry && root.selectedEntry.name === modelData.name
                        width: 146; height: 114
                        color: modelData.isDir ? (Theme.glassMode ? Theme.accent : Theme.tileNeutral) : Theme.tileNeutral
                        border.width: isSelected ? 2 : 1
                        border.color: isSelected ? Theme.fg : Theme.border

                        Rectangle {
                            visible: Theme.glassMode; anchors.fill: parent
                            gradient: Gradient {
                                GradientStop { position: 0.0; color: "#22ffffff" }
                                GradientStop { position: 0.5; color: "#00000000" }
                                GradientStop { position: 1.0; color: "#22000000" }
                            }
                        }

                        ColumnLayout {
                            anchors.fill: parent; anchors.margins: 12; spacing: 6
                            Text {
                                text: root.fileGlyph(modelData)
                                color: modelData.isDir && Theme.glassMode ? "#ffffff" : Theme.accent
                                font.family: Theme.fontDisplay; font.pixelSize: 28; font.weight: Font.ExtraLight
                            }
                            Item { Layout.fillHeight: true }
                            Text {
                                text: modelData.name
                                color: modelData.isDir && Theme.glassMode ? "#ffffff" : Theme.fg
                                font.family: Theme.fontUi; font.pixelSize: 13; elide: Text.ElideRight; Layout.fillWidth: true
                            }
                            Text {
                                text: root.fileExt(modelData.name, modelData.isDir)
                                color: modelData.isDir && Theme.glassMode ? "#ccffffff" : Theme.fgMuted
                                font.family: Theme.fontMono; font.pixelSize: 9
                            }
                        }

                        MouseArea {
                            anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                            onClicked: { SoundEngine.play("tick"); root.selectEntry(modelData); }
                            onDoubleClicked: root.openEntry(modelData)
                        }
                    }
                }

                // LIST MODE
                ListView {
                    visible: !root.useTiles && root.filteredEntries.length > 0
                    anchors.fill: parent; clip: true
                    model: root.filteredEntries
                    topMargin: 8; bottomMargin: 20

                    delegate: Rectangle {
                        readonly property bool isSelected: root.selectedEntry && root.selectedEntry.name === modelData.name
                        width: ListView.view.width; height: 38
                        color: isSelected ? Theme.bgHover : (rowMa.containsMouse ? Theme.tileNeutral : "transparent")
                        Rectangle { anchors.left: parent.left; anchors.leftMargin: 28; anchors.right: parent.right; anchors.rightMargin: 24; anchors.bottom: parent.bottom; height: 1; color: Theme.border }

                        RowLayout {
                            anchors.fill: parent; anchors.leftMargin: 28; anchors.rightMargin: 24; spacing: 14
                            Text { text: root.fileGlyph(modelData); color: modelData.isDir ? Theme.accent : Theme.fgDim; font.pixelSize: 13 }
                            Text { text: modelData.name; color: modelData.isDir ? Theme.fg : Theme.fgMuted; font.family: Theme.fontMono; font.pixelSize: 13; elide: Text.ElideRight; Layout.fillWidth: true }
                            Text { text: root.fileExt(modelData.name, modelData.isDir); color: modelData.isDir ? Theme.accent : Theme.fgDim; font.family: Theme.fontMono; font.pixelSize: 10 }
                        }

                        MouseArea {
                            id: rowMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                            onClicked: { SoundEngine.play("tick"); root.selectEntry(modelData); }
                            onDoubleClicked: root.openEntry(modelData)
                        }
                    }
                }
            }

            // RIGHT INSPECTOR PANE
            Rectangle {
                visible: root.width > 560
                Layout.preferredWidth: 248
                Layout.fillHeight: true
                color: Theme.bgElev
                Rectangle { anchors.left: parent.left; anchors.top: parent.top; anchors.bottom: parent.bottom; width: 1; color: Theme.border }

                ColumnLayout {
                    anchors.fill: parent; anchors.margins: 20; spacing: 12

                    Text { text: "details"; color: Theme.fgMuted; font.family: Theme.fontMono; font.pixelSize: 11 }
                    Rectangle {
                        Layout.fillWidth: true; implicitHeight: 84
                        color: root.selectedEntry && root.selectedEntry.isDir ? Theme.accent : Theme.tileNeutral
                        border.width: 1; border.color: Theme.border
                        Text {
                            anchors.centerIn: parent
                            text: root.selectedEntry ? root.fileGlyph(root.selectedEntry) : "◎"
                            color: root.selectedEntry && root.selectedEntry.isDir ? "#ffffff" : Theme.fgMuted
                            font.family: Theme.fontDisplay; font.pixelSize: 36; font.weight: Font.ExtraLight
                        }
                    }
                    Text {
                        Layout.fillWidth: true
                        text: root.selectedEntry ? root.selectedEntry.name : "select an item"
                        color: Theme.fg; font.family: Theme.fontDisplay; font.pixelSize: 18; font.weight: Font.Light
                        elide: Text.ElideMiddle; wrapMode: Text.WordWrap; maximumLineCount: 2
                    }
                    Rectangle { Layout.fillWidth: true; height: 1; color: Theme.border }

                    Column {
                        Layout.fillWidth: true; spacing: 8
                        Repeater {
                            model: [
                                { k: "type", v: root.metaType },
                                { k: "size", v: root.metaSize },
                                { k: "mode", v: root.metaPerms },
                                { k: "modified", v: root.metaMod }
                            ]
                            delegate: Column {
                                width: parent.width; spacing: 2
                                Text { text: modelData.k; color: Theme.fgDim; font.family: Theme.fontMono; font.pixelSize: 10 }
                                Text { text: modelData.v; color: Theme.fg; font.family: Theme.fontMono; font.pixelSize: 12; elide: Text.ElideRight; width: parent.width }
                            }
                        }
                    }

                    Item { Layout.fillHeight: true }

                    Rectangle {
                        visible: Boolean(root.selectedEntry)
                        Layout.fillWidth: true; implicitHeight: 34; color: Theme.accent
                        Text {
                            anchors.centerIn: parent
                            text: root.selectedEntry && root.selectedEntry.isDir ? "open folder" : "open in manifest"
                            color: "#ffffff"; font.family: Theme.fontMono; font.pixelSize: 11
                        }
                        MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.openEntry(root.selectedEntry) }
                    }
                    Rectangle {
                        Layout.fillWidth: true; implicitHeight: 34; color: "transparent"; border.width: 1; border.color: Theme.borderStrong
                        Text { anchors.centerIn: parent; text: "open in tunnel"; color: Theme.fgMuted; font.family: Theme.fontMono; font.pixelSize: 11 }
                        MouseArea {
                            anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                SoundEngine.play("press");
                                root.openInTunnel(root.selectedEntry && root.selectedEntry.isDir ? root.fullPathOf(root.selectedEntry) : root.currentPath);
                            }
                        }
                    }
                }
            }
        }
    }

    // "+ NEW" MODAL (name, type, custom tile icon)
    Rectangle {
        visible: root.newModalOpen
        anchors.fill: parent
        color: "#aa000000"
        z: 90

        MouseArea { anchors.fill: parent; onClicked: root.newModalOpen = false }

        Rectangle {
            anchors.centerIn: parent
            width: 390
            height: modalCol.implicitHeight + 48
            color: Theme.bgElev
            border.width: 2; border.color: Theme.accent

            MouseArea { anchors.fill: parent }

            Column {
                id: modalCol
                anchors.fill: parent
                anchors.margins: 24
                spacing: 14

                Text { text: "new item"; color: Theme.fg; font.family: Theme.fontDisplay; font.pixelSize: 28; font.weight: Font.ExtraLight }

                Text { text: "name"; color: Theme.fgMuted; font.family: Theme.fontMono; font.pixelSize: 10 }
                Rectangle {
                    width: parent.width; height: 36; color: Theme.bg; border.width: 1; border.color: Theme.accent
                    TextInput {
                        id: newNameInp
                        anchors.fill: parent; anchors.margins: 8
                        color: Theme.fg; font.family: Theme.fontMono; font.pixelSize: 13
                        onAccepted: { root.createFromModal(text); text = ""; }
                        Keys.onEscapePressed: { root.newModalOpen = false; text = ""; }
                    }
                }

                Text { text: "type"; color: Theme.fgMuted; font.family: Theme.fontMono; font.pixelSize: 10 }
                Row {
                    spacing: 6
                    Repeater {
                        model: ["folder", "file", "note", "script"]
                        delegate: Rectangle {
                            width: 80; height: 32
                            color: root.newType === modelData ? Theme.accent : "transparent"
                            border.width: 1; border.color: root.newType === modelData ? Theme.accent : Theme.borderStrong
                            Text { anchors.centerIn: parent; text: modelData; color: root.newType === modelData ? "#ffffff" : Theme.fgMuted; font.family: Theme.fontMono; font.pixelSize: 11 }
                            MouseArea {
                                anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    SoundEngine.play("tick");
                                    root.newType = modelData;
                                    if (modelData === "folder") root.newIcon = "▤";
                                    else if (modelData === "note") root.newIcon = "✎";
                                    else if (modelData === "script") root.newIcon = ">_";
                                    else root.newIcon = "▭";
                                }
                            }
                        }
                    }
                }

                Text { text: "tile icon"; color: Theme.fgMuted; font.family: Theme.fontMono; font.pixelSize: 10 }
                Row {
                    spacing: 6
                    Repeater {
                        model: ["▤", "▭", "✎", ">_", "♪", "◫", "★", "◈"]
                        delegate: Rectangle {
                            width: 36; height: 36
                            color: root.newIcon === modelData ? Theme.accent : Theme.tileNeutral
                            border.width: 1; border.color: root.newIcon === modelData ? Theme.fg : Theme.border
                            Text { anchors.centerIn: parent; text: modelData; color: "#ffffff"; font.pixelSize: 15 }
                            MouseArea {
                                anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                                onClicked: { SoundEngine.play("tick"); root.newIcon = modelData; }
                            }
                        }
                    }
                }

                Row {
                    anchors.right: parent.right
                    spacing: 8
                    Rectangle {
                        width: 72; height: 34; color: "transparent"; border.width: 1; border.color: Theme.borderStrong
                        Text { anchors.centerIn: parent; text: "cancel"; color: Theme.fgMuted; font.family: Theme.fontMono; font.pixelSize: 11 }
                        MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: { root.newModalOpen = false; newNameInp.text = ""; } }
                    }
                    Rectangle {
                        width: 82; height: 34; color: Theme.accent
                        Text { anchors.centerIn: parent; text: "create"; color: "#ffffff"; font.family: Theme.fontMono; font.pixelSize: 11 }
                        MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: { root.createFromModal(newNameInp.text); newNameInp.text = ""; } }
                    }
                }
            }
        }
    }
}
