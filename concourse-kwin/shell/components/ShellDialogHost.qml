import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import "."

/*
 * ShellDialogHost.qml — Native Wayland layer-shell global dialog host for Concourse DE.
 * Serves BOTH 1st-party Concourse apps and 3rd-party apps (via concourse-file-portal.py)
 * over Quickshell IPC: metro.openDialog(reqId, payloadJson).
 *
 * Modes:
 *   - "prompt" / "confirm" / "save_changes" / "open_with"
 *   - "open" / "save" / "folder" (real Metro file picker, dark #0d0d0d input, zero white box)
 *
 * Writes atomic JSON response to /tmp/concourse-dialog-<reqId>.json:
 *   {"status":"ok","value":"..."} or {"status":"cancel"}
 */
PanelWindow {
    id: win

    property bool active: false
    property string reqId: ""
    property string mode: "prompt"   // prompt | input | create | open | save | folder
    property string title: ""
    property string body: ""
    property var buttons: []         // [{ id, label, primary }]
    property var exts: []            // [".png", ".jpg"] optional filter

    // Optional "always open with" checkbox (for open_with prompts)
    property bool showRemember: false
    property bool rememberChecked: false

    // Input / Create prompt state (rename, new item, wifi password)
    property string inputValue: ""
    property string inputPlaceholder: ""
    property bool inputSecret: false
    property string inputOkLabel: "ok"
    property bool typeDropdownOpen: false
    property bool typeManuallyPicked: false
    property string selectedCreateType: "auto"  // auto | folder | file | note | script
    readonly property var createTypeOptions: [
        { id: "auto",   label: "auto detect" },
        { id: "folder", label: "folder" },
        { id: "file",   label: "file" },
        { id: "note",   label: "markdown (.md)" },
        { id: "script", label: "script (.sh)" }
    ]

    // File picker filter dropdown state
    property int selectedFilterIdx: 0
    property bool fileFilterOpen: false
    readonly property var fileFilterOptions: [
        { label: "all files",       exts: [] },
        { label: "text (.txt)",     exts: [".txt"] },
        { label: "markdown (.md)",  exts: [".md", ".markdown"] },
        { label: "python (.py)",    exts: [".py"] },
        { label: "script (.sh)",    exts: [".sh"] },
        { label: "json (.json)",    exts: [".json"] },
        { label: "images",          exts: [".png", ".jpg", ".jpeg", ".webp", ".gif"] }
    ]

    // File picker state
    property string currentDir: ""
    property string fileNameInput: ""
    property string selectedPath: ""
    property var entries: []         // [{ name, path, isDir }]
    property var places: []          // [{ label, path }]
    property bool loadingDir: false

    readonly property bool isFileMode: mode === "open" || mode === "save" || mode === "folder"
    readonly property bool isInputMode: mode === "input" || mode === "create"
    readonly property bool isCreateMode: mode === "create"
    readonly property bool darkOnAccent: (0.299 * Theme.accent.r + 0.587 * Theme.accent.g + 0.114 * Theme.accent.b) > 0.52
    readonly property string homeDir: Quickshell.env("HOME") || "/home"

    function _inferCreateType(raw) {
        const s = String(raw || "").trim();
        if (!s) return "folder";
        if (s.endsWith("/")) return "folder";
        const base = s.split("/").pop();
        if (base.indexOf(".") > 0 && /\.[a-zA-Z0-9]{1,10}$/.test(base)) {
            if (base.toLowerCase().endsWith(".md")) return "note";
            if (base.toLowerCase().endsWith(".sh")) return "script";
            return "file";
        }
        return "folder";
    }

    function _effectiveCreateType() {
        if (selectedCreateType !== "auto") return selectedCreateType;
        return _inferCreateType(inputValue);
    }

    function _createTypeLabel() {
        const eff = _effectiveCreateType();
        if (selectedCreateType === "auto") return "auto → " + eff;
        const hit = createTypeOptions.find(o => o.id === selectedCreateType);
        return hit ? hit.label : eff;
    }

    function _writeResponse(req, obj) {
        if (!req || req.length === 0) return;
        const safeReq = String(req).replace(/[^a-zA-Z0-9_-]/g, "");
        if (!safeReq) return;
        const outPath = "/tmp/concourse-dialog-" + safeReq + ".json";
        const tmpPath = outPath + ".tmp";
        const payload = JSON.stringify(obj);
        Quickshell.execDetached([
            "python3", "-c",
            "import os,sys; tmp,dst,data=sys.argv[1],sys.argv[2],sys.argv[3]; " +
            "fd=os.open(tmp,os.O_WRONLY|os.O_CREAT|os.O_TRUNC,0o600); " +
            "os.write(fd,data.encode('utf-8')); os.close(fd); os.replace(tmp,dst)",
            tmpPath, outPath, payload
        ]);
    }

    function openRequest(id, payloadJson) {
        // Cleanly cancel any previous waiting caller so nothing hangs
        if (active && reqId.length > 0 && reqId !== id) {
            _writeResponse(reqId, { status: "cancel" });
        }
        let req = {};
        try {
            req = JSON.parse(payloadJson || "{}");
        } catch (e) {
            _writeResponse(id, { status: "error", error: "invalid_json" });
            return;
        }
        reqId = String(id || "");
        mode = String(req.mode || "prompt");
        title = String(req.title || (mode === "save" ? "save as" : (mode === "folder" ? "select folder" : (mode === "open" ? "open file" : (mode === "create" ? "create item" : "")))));
        body = String(req.body || "");
        exts = Array.isArray(req.exts) ? req.exts.map(e => String(e).toLowerCase()) : [];
        showRemember = Boolean(req.show_remember);
        rememberChecked = false;
        typeDropdownOpen = false;
        fileFilterOpen = false;
        selectedFilterIdx = 0;

        if (isFileMode) {
            const startRaw = String(req.start_path || homeDir);
            fileNameInput = String(req.initial_name || "");
            selectedPath = "";
            places = [
                { label: "home", path: homeDir },
                { label: "documents", path: homeDir + "/Documents" },
                { label: "downloads", path: homeDir + "/Downloads" },
                { label: "pictures", path: homeDir + "/Pictures" },
                { label: "desktop", path: homeDir + "/Desktop" },
                { label: "videos", path: homeDir + "/Videos" }
            ];
            active = true;
            _loadDir(startRaw);
            fileNameField.forceActiveFocus();
        } else if (isInputMode) {
            inputValue = String(req.initial_value || "");
            inputPlaceholder = String(req.placeholder || (isCreateMode ? "e.g. hello.txt or projects/" : ""));
            inputSecret = Boolean(req.secret);
            inputOkLabel = String(req.ok_label || (isCreateMode ? "create" : "ok"));
            selectedCreateType = String(req.default_type || "auto");
            typeManuallyPicked = false;
            active = true;
            inputField.forceActiveFocus();
            inputField.selectAll();
        } else {
            const btns = Array.isArray(req.buttons) && req.buttons.length > 0
                ? req.buttons
                : [{ id: "ok", label: "ok", primary: true }, { id: "cancel", label: "cancel", primary: false }];
            buttons = btns;
            active = true;
            kbScope.forceActiveFocus();
        }
    }

    function _finishOk(val, extraType) {
        const id = reqId;
        const rem = rememberChecked;
        const ct = extraType ? String(extraType) : (isCreateMode ? _effectiveCreateType() : "");
        active = false;
        reqId = "";
        typeDropdownOpen = false;
        fileFilterOpen = false;
        _writeResponse(id, { status: "ok", value: String(val), remember: rem, item_type: ct });
    }

    function _finishCancel() {
        const id = reqId;
        active = false;
        reqId = "";
        _writeResponse(id, { status: "cancel" });
    }

    function _loadDir(pathStr) {
        loadingDir = true;
        if (listProc.running) listProc.running = false;
        listProc.targetPath = String(pathStr || homeDir);
        listProc.targetMode = mode;
        listProc.targetExts = JSON.stringify(exts);
        listProc.running = true;
    }

    function _parentOf(p) {
        const clean = String(p || "/").replace(/\/+$/, "");
        if (!clean || clean === "") return "/";
        const idx = clean.lastIndexOf("/");
        if (idx <= 0) return "/";
        return clean.slice(0, idx);
    }

    function _confirmFile() {
        if (mode === "folder") {
            _finishOk(currentDir || homeDir);
            return;
        }
        let raw = String(fileNameInput || "").trim();
        if (!raw) return;
        // On Save, append chosen filter extension if user omitted one
        if (mode === "save" && selectedFilterIdx > 0) {
            const fExts = fileFilterOptions[selectedFilterIdx].exts || [];
            if (fExts.length > 0 && raw.indexOf(".") === -1) {
                raw += fExts[0];
            }
        }
        const target = raw.startsWith("/") ? raw : ((currentDir.replace(/\/+$/, "") || "") + "/" + raw);
        // Check if target matches a known directory entry in current listing
        for (let i = 0; i < entries.length; i++) {
            if (entries[i].isDir && (entries[i].path === target || entries[i].name === raw)) {
                _loadDir(entries[i].path);
                fileNameInput = "";
                return;
            }
        }
        _finishOk(target);
    }

    Process {
        id: listProc
        property string targetPath: ""
        property string targetMode: "open"
        property string targetExts: "[]"
        command: [
            "python3", "-c",
            "import json,os,sys\n" +
            "raw,mode,exts_j=sys.argv[1],sys.argv[2],sys.argv[3]\n" +
            "exts=tuple(json.loads(exts_j))\n" +
            "p=os.path.expanduser(raw) if raw else os.path.expanduser('~')\n" +
            "init_name=''\n" +
            "if os.path.isfile(p):\n" +
            "  init_name=os.path.basename(p); d=os.path.dirname(p)\n" +
            "elif os.path.isdir(p):\n" +
            "  d=p\n" +
            "else:\n" +
            "  par=os.path.dirname(p)\n" +
            "  if os.path.isdir(par):\n" +
            "    d=par; init_name=os.path.basename(p) if mode=='save' else ''\n" +
            "  else:\n" +
            "    d=os.path.expanduser('~')\n" +
            "items=[]\n" +
            "try:\n" +
            "  names=os.listdir(d)\n" +
            "except Exception:\n" +
            "  names=[]\n" +
            "for n in names:\n" +
            "  if n.startswith('.'): continue\n" +
            "  fp=os.path.join(d,n)\n" +
            "  isdir=os.path.isdir(fp)\n" +
            "  if mode=='folder' and not isdir: continue\n" +
            "  if exts and not isdir and not n.lower().endswith(exts): continue\n" +
            "  items.append({'name':n,'path':fp,'isDir':isdir})\n" +
            "items.sort(key=lambda x:(not x['isDir'],x['name'].lower()))\n" +
            "print(json.dumps({'dir':d,'initName':init_name,'items':items}))\n",
            listProc.targetPath,
            listProc.targetMode,
            listProc.targetExts
        ]
        stdout: SplitParser {
            splitMarker: ""
            onRead: (chunk) => {
                win.loadingDir = false;
                try {
                    const o = JSON.parse((chunk || "").trim());
                    win.currentDir = o.dir || win.homeDir;
                    if (o.initName && win.fileNameInput.length === 0) {
                        win.fileNameInput = o.initName;
                    }
                    win.entries = Array.isArray(o.items) ? o.items : [];
                } catch (e) {
                    win.entries = [];
                }
            }
        }
    }

    // Wayland layer-shell Overlay: ALWAYS centered, immune to KWin auto-maximize/tiling!
    visible: active
    anchors { top: true; bottom: true; left: true; right: true }
    color: "transparent"
    WlrLayershell.namespace: "concourse-dialog"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.exclusionMode: ExclusionMode.Ignore
    WlrLayershell.keyboardFocus: active ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

    FocusScope {
        id: kbScope
        anchors.fill: parent
        focus: win.active
        Keys.onEscapePressed: win._finishCancel()
        Keys.onReturnPressed: {
            if (win.isFileMode) {
                win._confirmFile();
            } else if (win.isInputMode) {
                win._finishOk(win.inputValue);
            } else {
                const prim = (win.buttons || []).find(b => b.primary) || (win.buttons || [])[0];
                if (prim) win._finishOk(prim.id);
            }
        }

        // Scrim backdrop
        Rectangle {
            anchors.fill: parent
            color: "#99000000"
            MouseArea { anchors.fill: parent; onClicked: win._finishCancel() }
        }

        // ── 1) Compact Prompt Card (confirm / save changes / open with) ───────
        Rectangle {
            id: promptCard
            visible: !win.isFileMode && !win.isInputMode
            anchors.centerIn: parent
            width: Math.min(parent.width - 64, Math.max(520, promptBtnRow.implicitWidth + 88))
            height: Math.min(parent.height - 64, promptCol.implicitHeight + 56)
            color: Theme.isDark ? "#161616" : Theme.bgElev
            border.width: 1
            border.color: Theme.isDark ? "#333333" : Theme.border

            MouseArea { anchors.fill: parent } // swallow backdrop clicks

            ColumnLayout {
                id: promptCol
                anchors.fill: parent
                anchors.margins: 28
                spacing: 12

                Text {
                    text: win.title
                    color: Theme.fg
                    font.family: Theme.fontDisplay
                    font.pixelSize: 36
                    font.weight: Font.Light
                    Layout.fillWidth: true
                    wrapMode: Text.WordWrap
                    maximumLineCount: 2
                    elide: Text.ElideRight
                }
                Text {
                    visible: win.body.length > 0
                    text: win.body
                    color: Theme.isDark ? "#cccccc" : Theme.fgMuted
                    font.family: Theme.fontUi
                    font.pixelSize: 14
                    font.weight: Font.Normal
                    wrapMode: Text.WordWrap
                    Layout.fillWidth: true
                }
                // Optional "always open with" checkbox
                RowLayout {
                    visible: win.showRemember
                    Layout.fillWidth: true
                    spacing: 10
                    Rectangle {
                        width: 18; height: 18
                        color: win.rememberChecked ? Theme.accent : "#0d0d0d"
                        border.width: 1
                        border.color: win.rememberChecked ? Theme.accent : "#555555"
                        Layout.alignment: Qt.AlignVCenter
                        Text {
                            anchors.centerIn: parent
                            visible: win.rememberChecked
                            text: "✓"
                            color: win.darkOnAccent ? "#000000" : "#ffffff"
                            font.pixelSize: 12
                        }
                        MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: win.rememberChecked = !win.rememberChecked }
                    }
                    Text {
                        Layout.fillWidth: true
                        text: "always open files of this type with this app"
                        color: "#cfcfcf"
                        font.family: Theme.fontUi
                        font.pixelSize: 13
                        font.weight: Font.Normal
                        wrapMode: Text.WordWrap
                        MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: win.rememberChecked = !win.rememberChecked }
                    }
                }
                Item { Layout.preferredHeight: 6 }
                RowLayout {
                    id: promptBtnRow
                    Layout.fillWidth: true
                    spacing: 8
                    Item { Layout.fillWidth: true }
                    Repeater {
                        model: win.buttons
                        delegate: Rectangle {
                            width: Math.max(92, pBtnLbl.implicitWidth + 40)
                            height: 38
                            color: modelData.primary
                                   ? Theme.accent
                                   : (pBtnMa.containsMouse ? "#383838" : "#2a2a2a")
                            border.width: pBtnMa.containsMouse && !modelData.primary ? 1 : 0
                            border.color: Theme.accent
                            Text {
                                id: pBtnLbl
                                anchors.centerIn: parent
                                text: String(modelData.label || modelData.id || "").toLowerCase()
                                color: modelData.primary ? (win.darkOnAccent ? "#000000" : "#ffffff") : "#ffffff"
                                font.family: Theme.fontUi
                                font.pixelSize: 14
                                font.weight: Font.Normal
                            }
                            MouseArea {
                                id: pBtnMa
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: win._finishOk(modelData.id)
                            }
                        }
                    }
                }
            }
        }

        // ── 1b) Compact Input Card (rename / new item / wifi password) ────────
        Rectangle {
            id: inputCard
            visible: win.isInputMode
            anchors.centerIn: parent
            width: Math.min(parent.width - 80, 520)
            height: inputCol.implicitHeight + 56
            color: Theme.isDark ? "#161616" : Theme.bgElev
            border.width: 1
            border.color: Theme.isDark ? "#333333" : Theme.border

            MouseArea { anchors.fill: parent }

            ColumnLayout {
                id: inputCol
                anchors.fill: parent
                anchors.margins: 28
                spacing: 12

                Text {
                    text: win.title
                    color: Theme.fg
                    font.family: Theme.fontDisplay
                    font.pixelSize: 34
                    font.weight: Font.Light
                    Layout.fillWidth: true
                    elide: Text.ElideRight
                }
                Text {
                    visible: win.body.length > 0
                    text: win.body
                    color: Theme.isDark ? "#cccccc" : Theme.fgMuted
                    font.family: Theme.fontUi
                    font.pixelSize: 14
                    font.weight: Font.Normal
                    wrapMode: Text.WordWrap
                    Layout.fillWidth: true
                }
                Rectangle {
                    Layout.fillWidth: true
                    Layout.topMargin: 4
                    height: 40
                    color: "#0d0d0d"
                    border.width: inputField.activeFocus ? 2 : 1
                    border.color: inputField.activeFocus ? Theme.accent : "#3a3a3a"
                    TextInput {
                        id: inputField
                        anchors.fill: parent
                        anchors.leftMargin: 12
                        anchors.rightMargin: 12
                        verticalAlignment: TextInput.AlignVCenter
                        color: "#f2f2f2"
                        selectionColor: Theme.accent
                        selectedTextColor: win.darkOnAccent ? "#000000" : "#ffffff"
                        echoMode: win.inputSecret ? TextInput.Password : TextInput.Normal
                        font.family: Theme.fontUi
                        font.pixelSize: 14
                        font.weight: Font.Normal
                        text: win.inputValue
                        onTextChanged: win.inputValue = text
                        Keys.onEscapePressed: win._finishCancel()
                        Keys.onReturnPressed: win._finishOk(win.inputValue)
                    }
                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        anchors.left: parent.left
                        anchors.leftMargin: 12
                        visible: inputField.text.length === 0 && win.inputPlaceholder.length > 0
                        text: win.inputPlaceholder
                        color: "#777777"
                        font.family: Theme.fontUi
                        font.pixelSize: 14
                    }
                }
                RowLayout {
                    Layout.fillWidth: true
                    Layout.topMargin: 8
                    spacing: 8
                    Rectangle {
                        id: createTypeBtn
                        visible: win.isCreateMode
                        width: 152; height: 38
                        color: ctMa.containsMouse ? "#383838" : "#222222"
                        border.width: win.typeDropdownOpen ? 1 : 0
                        border.color: Theme.accent
                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            anchors.left: parent.left; anchors.leftMargin: 10
                            anchors.right: parent.right; anchors.rightMargin: 22
                            text: win._createTypeLabel()
                            color: "#f2f2f2"
                            font.family: Theme.fontUi
                            font.pixelSize: 12
                            elide: Text.ElideRight
                        }
                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            anchors.right: parent.right; anchors.rightMargin: 8
                            text: "▾"
                            color: "#aaaaaa"
                            font.pixelSize: 12
                        }
                        MouseArea {
                            id: ctMa
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: win.typeDropdownOpen = !win.typeDropdownOpen
                        }
                        Rectangle {
                            visible: win.typeDropdownOpen
                            x: 0; y: -ctPop.implicitHeight - 4
                            width: parent.width
                            height: ctPop.implicitHeight + 8
                            color: "#1c1c1c"
                            border.width: 1
                            border.color: Theme.accent
                            z: 50
                            Column {
                                id: ctPop
                                anchors.fill: parent
                                anchors.margins: 4
                                spacing: 1
                                Repeater {
                                    model: win.createTypeOptions
                                    delegate: Rectangle {
                                        width: ctPop.width; height: 30
                                        color: ctoMa.containsMouse ? Theme.accent : (win.selectedCreateType === modelData.id ? "#2a2a2a" : "transparent")
                                        Text {
                                            anchors.verticalCenter: parent.verticalCenter
                                            anchors.left: parent.left; anchors.leftMargin: 8
                                            text: modelData.label
                                            color: ctoMa.containsMouse ? (win.darkOnAccent ? "#000000" : "#ffffff") : "#e8e8e8"
                                            font.family: Theme.fontUi
                                            font.pixelSize: 12
                                        }
                                        MouseArea {
                                            id: ctoMa
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: {
                                                win.selectedCreateType = modelData.id;
                                                win.typeManuallyPicked = (modelData.id !== "auto");
                                                win.typeDropdownOpen = false;
                                                inputField.forceActiveFocus();
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                    Item { Layout.fillWidth: true }
                    Rectangle {
                        width: 108; height: 38
                        color: Theme.accent
                        Text { anchors.centerIn: parent; text: win.inputOkLabel; color: win.darkOnAccent ? "#000000" : "#ffffff"; font.family: Theme.fontUi; font.pixelSize: 14; font.weight: Font.Normal }
                        MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: win._finishOk(win.inputValue) }
                    }
                    Rectangle {
                        width: 108; height: 38
                        color: inpCxlMa.containsMouse ? "#383838" : "#2a2a2a"
                        Text { anchors.centerIn: parent; text: "cancel"; color: "#ffffff"; font.family: Theme.fontUi; font.pixelSize: 14; font.weight: Font.Normal }
                        MouseArea { id: inpCxlMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: win._finishCancel() }
                    }
                }
            }
        }

        // ── 2) Metro File Picker Card (open / save as / folder) ───────────────
        Rectangle {
            id: fileCard
            visible: win.isFileMode
            anchors.centerIn: parent
            width: Math.min(parent.width - 80, 920)
            height: Math.min(parent.height - 80, 580)
            color: Theme.isDark ? "#161616" : Theme.bgElev
            border.width: 1
            border.color: Theme.isDark ? "#333333" : Theme.border

            MouseArea { anchors.fill: parent } // swallow backdrop clicks

            ColumnLayout {
                anchors.fill: parent
                anchors.margins: 26
                spacing: 12

                Text {
                    text: win.title
                    color: Theme.fg
                    font.family: Theme.fontDisplay
                    font.pixelSize: 34
                    font.weight: Font.Light
                    Layout.fillWidth: true
                    elide: Text.ElideRight
                }
                Text {
                    text: win.currentDir
                    color: "#9a9a9a"
                    font.family: Theme.fontMono
                    font.pixelSize: 12
                    font.weight: Font.Normal
                    Layout.fillWidth: true
                    elide: Text.ElideMiddle
                }

                RowLayout {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    spacing: 18

                    // Places sidebar
                    Column {
                        Layout.preferredWidth: 160
                        Layout.alignment: Qt.AlignTop
                        spacing: 2
                        Repeater {
                            model: win.places
                            delegate: Rectangle {
                                readonly property bool isCur: win.currentDir === modelData.path
                                width: 160; height: 34
                                color: plMa.containsMouse ? "#242424" : "transparent"
                                Text {
                                    anchors.verticalCenter: parent.verticalCenter
                                    anchors.left: parent.left
                                    anchors.leftMargin: 4
                                    text: modelData.label
                                    color: isCur ? Theme.accentText : (plMa.containsMouse ? "#ffffff" : "#9a9a9a")
                                    font.family: Theme.fontDisplay
                                    font.pixelSize: 18
                                    font.weight: Font.Light
                                }
                                MouseArea {
                                    id: plMa
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: win._loadDir(modelData.path)
                                }
                            }
                        }
                    }

                    // Directory listing
                    Rectangle {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        color: "#111111"
                        clip: true

                        ListView {
                            id: fileList
                            anchors.fill: parent
                            anchors.margins: 4
                            model: win.entries
                            clip: true
                            boundsBehavior: Flickable.StopAtBounds
                            delegate: Rectangle {
                                readonly property bool isSel: win.selectedPath === modelData.path
                                width: fileList.width
                                height: 36
                                color: isSel ? Theme.accent : (fMa.containsMouse ? "#222222" : "transparent")
                                RowLayout {
                                    anchors.fill: parent
                                    anchors.leftMargin: 12
                                    anchors.rightMargin: 12
                                    spacing: 8
                                    Text {
                                        text: modelData.isDir ? "▸" : " "
                                        color: isSel ? (win.darkOnAccent ? "#000000" : "#ffffff") : "#888888"
                                        font.family: Theme.fontMono
                                        font.pixelSize: 12
                                    }
                                    Text {
                                        text: modelData.name
                                        color: isSel ? (win.darkOnAccent ? "#000000" : "#ffffff") : "#e8e8e8"
                                        font.family: Theme.fontUi
                                        font.pixelSize: 14
                                        font.weight: Font.Normal
                                        elide: Text.ElideRight
                                        Layout.fillWidth: true
                                    }
                                }
                                MouseArea {
                                    id: fMa
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        win.selectedPath = modelData.path;
                                        if (!modelData.isDir) {
                                            win.fileNameInput = modelData.name;
                                        }
                                    }
                                    onDoubleClicked: {
                                        if (modelData.isDir) {
                                            win.selectedPath = "";
                                            win._loadDir(modelData.path);
                                        } else {
                                            win.fileNameInput = modelData.name;
                                            win._confirmFile();
                                        }
                                    }
                                }
                            }
                        }

                        Text {
                            anchors.centerIn: parent
                            visible: !win.loadingDir && win.entries.length === 0
                            text: "empty folder"
                            color: "#777777"
                            font.family: Theme.fontUi
                            font.pixelSize: 13
                        }
                    }
                }

                // Dark Metro filename input + file type dropdown (no bright white box!)
                RowLayout {
                    visible: win.mode !== "folder"
                    Layout.fillWidth: true
                    spacing: 8
                    Rectangle {
                        Layout.fillWidth: true
                        height: 40
                        color: "#0d0d0d"
                        border.width: fileNameField.activeFocus ? 2 : 1
                        border.color: fileNameField.activeFocus ? Theme.accent : "#3a3a3a"
                        TextInput {
                            id: fileNameField
                            anchors.fill: parent
                            anchors.leftMargin: 12
                            anchors.rightMargin: 12
                            verticalAlignment: TextInput.AlignVCenter
                            color: "#f2f2f2"
                            selectionColor: Theme.accent
                            selectedTextColor: win.darkOnAccent ? "#000000" : "#ffffff"
                            font.family: Theme.fontUi
                            font.pixelSize: 14
                            font.weight: Font.Normal
                            text: win.fileNameInput
                            onTextChanged: win.fileNameInput = text
                            Keys.onEscapePressed: win._finishCancel()
                            Keys.onReturnPressed: win._confirmFile()
                        }
                    }
                    Rectangle {
                        width: 156; height: 40
                        color: ffMa.containsMouse ? "#383838" : "#222222"
                        border.width: win.fileFilterOpen ? 1 : 1
                        border.color: win.fileFilterOpen ? Theme.accent : "#3a3a3a"
                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            anchors.left: parent.left; anchors.leftMargin: 10
                            anchors.right: parent.right; anchors.rightMargin: 22
                            text: (win.fileFilterOptions[win.selectedFilterIdx] || win.fileFilterOptions[0]).label
                            color: "#f2f2f2"
                            font.family: Theme.fontUi
                            font.pixelSize: 12
                            elide: Text.ElideRight
                        }
                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            anchors.right: parent.right; anchors.rightMargin: 8
                            text: "▾"
                            color: "#aaaaaa"
                            font.pixelSize: 12
                        }
                        MouseArea {
                            id: ffMa
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: win.fileFilterOpen = !win.fileFilterOpen
                        }
                        Rectangle {
                            visible: win.fileFilterOpen
                            x: 0; y: -ffPop.implicitHeight - 4
                            width: parent.width
                            height: ffPop.implicitHeight + 8
                            color: "#1c1c1c"
                            border.width: 1
                            border.color: Theme.accent
                            z: 50
                            Column {
                                id: ffPop
                                anchors.fill: parent
                                anchors.margins: 4
                                spacing: 1
                                Repeater {
                                    model: win.fileFilterOptions
                                    delegate: Rectangle {
                                        width: ffPop.width; height: 30
                                        color: ffoMa.containsMouse ? Theme.accent : (win.selectedFilterIdx === index ? "#2a2a2a" : "transparent")
                                        Text {
                                            anchors.verticalCenter: parent.verticalCenter
                                            anchors.left: parent.left; anchors.leftMargin: 8
                                            text: modelData.label
                                            color: ffoMa.containsMouse ? (win.darkOnAccent ? "#000000" : "#ffffff") : "#e8e8e8"
                                            font.family: Theme.fontUi
                                            font.pixelSize: 12
                                        }
                                        MouseArea {
                                            id: ffoMa
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: {
                                                win.selectedFilterIdx = index;
                                                win.fileFilterOpen = false;
                                                win.exts = (modelData.exts || []).slice();
                                                win._loadDir(win.currentDir);
                                                fileNameField.forceActiveFocus();
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }

                // Bottom action row
                RowLayout {
                    Layout.fillWidth: true
                    spacing: 8
                    Rectangle {
                        width: 90; height: 38
                        color: upMa.containsMouse ? "#383838" : "#2a2a2a"
                        Text { anchors.centerIn: parent; text: "↑ up"; color: "#ffffff"; font.family: Theme.fontUi; font.pixelSize: 14; font.weight: Font.Normal }
                        MouseArea { id: upMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: win._loadDir(win._parentOf(win.currentDir)) }
                    }
                    Item { Layout.fillWidth: true }
                    Rectangle {
                        width: 112; height: 38
                        color: Theme.accent
                        Text {
                            anchors.centerIn: parent
                            text: win.mode === "save" ? "save" : (win.mode === "folder" ? "select" : "open")
                            color: win.darkOnAccent ? "#000000" : "#ffffff"
                            font.family: Theme.fontUi
                            font.pixelSize: 14
                            font.weight: Font.Normal
                        }
                        MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: win._confirmFile() }
                    }
                    Rectangle {
                        width: 112; height: 38
                        color: cxlMa.containsMouse ? "#383838" : "#2a2a2a"
                        Text { anchors.centerIn: parent; text: "cancel"; color: "#ffffff"; font.family: Theme.fontUi; font.pixelSize: 14; font.weight: Font.Normal }
                        MouseArea { id: cxlMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: win._finishCancel() }
                    }
                }
            }
        }
    }
}
