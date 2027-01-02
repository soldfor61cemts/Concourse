import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import "."

/*
 * AllAppsView.qml — Reworked Metro All Apps screen
 * - Dedupes built-in Concourse apps against .desktop entries by normalized app id.
 * - Real .desktop icons everywhere, neutral #222222 letter square only as fallback.
 * - Top row: 5 large tiles for pinned & most-used apps (accent fill ONLY when running).
 * - Below: compact rows grouped under category headings (engineering, games, create, system, ...).
 * - Persistent custom category overrides & hidden apps in ~/.config/concourse/app-categories.json.
 * - Typing anywhere filters; arrows move; Enter launches; Esc clears filter then returns to Deck.
 * - Right-click menu: pin to deck, pin to taskbar, add widget, move to category, hide/unhide.
 */
PanelWindow {
    id: win

    property bool open: false
    property var compositor: null
    property var allDesktopApps: []
    property var pinnedTiles: []
    property int topMargin: 0

    signal goDeck()
    signal launchBuiltin(string name)
    signal launchDesktop(var entry)
    signal pinToDeck(string name, string appId)
    signal addWidget(string name, string appId, string size)
    signal pinToTaskbar(string name)

    readonly property int animMs: Theme.reduceMotion ? 0 : 240
    readonly property string catFile: (Quickshell.env("HOME") || "") + "/.config/concourse/app-categories.json"
    readonly property string histFile: (Quickshell.env("HOME") || "") + "/.config/concourse/search-history.json"
    readonly property var categoryOrder: [
        "engineering", "games", "create", "system", "internet", "media", "office", "utilities", "other"
    ]

    property string filterText: ""
    property bool showHidden: false
    property var customCats: ({})     // appKey -> category
    property var hiddenApps: []       // [appKey, ...]
    property var usageMap: ({})       // lowerName -> count
    property int _overscroll: 0
    property bool _animatingOut: false
    property int kbIdx: -1
    property var ctxApp: null
    property real ctxX: 0
    property real ctxY: 0
    property bool ctxShowCats: false

    readonly property var builtinDefs: [
        { key: "tunnel",   name: "tunnel",   isBuiltin: true, id: "tunnel",   cat: "engineering", icon: "utilities-terminal" },
        { key: "index",    name: "index",    isBuiltin: true, id: "index",    cat: "system",      icon: "system-file-manager" },
        { key: "manifest", name: "manifest", isBuiltin: true, id: "manifest", cat: "create",      icon: "accessories-text-editor" },
        { key: "lens",     name: "lens",     isBuiltin: true, id: "lens",     cat: "create",      icon: "image-viewer" },
        { key: "pulse",    name: "pulse",    isBuiltin: true, id: "pulse",    cat: "media",       icon: "multimedia-audio-player" },
        { key: "chronos",  name: "chronos",  isBuiltin: true, id: "chronos",  cat: "utilities",   icon: "preferences-system-time" },
        { key: "control",  name: "control",  isBuiltin: true, id: "control",  cat: "system",      icon: "preferences-system" }
    ]

    function normalizeId(raw) {
        return String(raw || "").toLowerCase().replace(/\.desktop$/i, "").replace(/^concourse-/, "").trim();
    }

    function mapCategory(entry) {
        const cats = (entry && entry.categories) ? entry.categories : [];
        const list = Array.isArray(cats) ? cats : String(cats).split(";");
        const joined = list.join(" ").toLowerCase();
        if (/\b(development|ide|building|debugger|engineering|science|math|electronics)\b/.test(joined)) return "engineering";
        if (/\b(game|games|actiongame|adventuregame|arcadegame|rpg|strategygame|simulation)\b/.test(joined)) return "games";
        if (/\b(graphics|photography|3dgraphics|vectorgraphics|rastergraphics|audioVideoEditing|video|audioeditor)\b/.test(joined)) return "create";
        if (/\b(system|settings|hardwareSettings|monitor|filemanager|packagemanager)\b/.test(joined)) return "system";
        if (/\b(network|webbrowser|email|chat|instantmessaging|p2p|remoteaccess)\b/.test(joined)) return "internet";
        if (/\b(audiovideo|audio|music|player|multimedia)\b/.test(joined)) return "media";
        if (/\b(office|spreadsheet|wordprocessor|presentation|viewer|dictionary)\b/.test(joined)) return "office";
        if (/\b(utility|accessibility|archiving|calculator|clock|texteditor)\b/.test(joined)) return "utilities";
        return "other";
    }

    function isRunning(appObj) {
        if (!appObj || !compositor || !compositor.openWindows) return false;
        const key = normalizeId(appObj.key || appObj.name);
        return compositor.openWindows.some(w => {
            const aid = normalizeId(w.appId || "");
            const shortAid = aid.split(".").pop();
            return aid === key || shortAid === key || (w.title || "").toLowerCase().includes(key);
        });
    }

    function resolveIcon(appObj) {
        if (!appObj) return "";
        const iconName = appObj.entry && appObj.entry.icon ? appObj.entry.icon : (appObj.icon || "");
        if (iconName && typeof Quickshell.iconPath === "function") {
            return Quickshell.iconPath(iconName, true) || "";
        }
        return "";
    }

    function isPinnedToDeck(appObj) {
        if (!appObj || !pinnedTiles) return false;
        const k = normalizeId(appObj.key || appObj.name);
        return pinnedTiles.some(p => normalizeId(p.appId || p.name) === k);
    }

    function saveCatConfig() {
        const payload = JSON.stringify({ categories: customCats, hidden: hiddenApps });
        Quickshell.execDetached([
            "python3", "-c",
            "import os,sys; os.makedirs(os.path.dirname(sys.argv[1]), exist_ok=True); open(sys.argv[1],'w').write(sys.argv[2])",
            catFile, payload
        ]);
    }

    function moveToCategory(appKey, catName) {
        const next = Object.assign({}, customCats);
        next[appKey] = catName;
        customCats = next;
        saveCatConfig();
        SoundEngine.play("tick");
        ctxApp = null;
        ctxShowCats = false;
    }

    function toggleHideApp(appKey) {
        const cur = hiddenApps.slice();
        const i = cur.indexOf(appKey);
        if (i === -1) cur.push(appKey);
        else cur.splice(i, 1);
        hiddenApps = cur;
        saveCatConfig();
        SoundEngine.play("tick");
        ctxApp = null;
        ctxShowCats = false;
    }

    function launchApp(appObj) {
        if (!appObj) return;
        ctxApp = null;
        if (appObj.isBuiltin) win.launchBuiltin(appObj.id);
        else if (appObj.entry) win.launchDesktop(appObj.entry);
    }

    // Deduped normalized list of all apps
    readonly property var dedupedApps: {
        const seen = {};
        const out = [];
        for (let i = 0; i < builtinDefs.length; i++) {
            const b = builtinDefs[i];
            seen[b.key] = true;
            const cat = customCats[b.key] || b.cat;
            out.push({
                key: b.key,
                id: b.id,
                name: b.name,
                isBuiltin: true,
                entry: null,
                icon: b.icon,
                category: cat,
                hidden: hiddenApps.indexOf(b.key) !== -1
            });
        }
        const raw = allDesktopApps || [];
        for (let i = 0; i < raw.length; i++) {
            const e = raw[i];
            if (!e || e.noDisplay) continue;
            const k = normalizeId(e.id || e.name);
            if (!k || seen[k]) continue;
            seen[k] = true;
            const cat = customCats[k] || mapCategory(e);
            out.push({
                key: k,
                id: String(e.id || k),
                name: String(e.name || k).toLowerCase(),
                isBuiltin: false,
                entry: e,
                icon: e.icon || "",
                category: cat,
                hidden: hiddenApps.indexOf(k) !== -1
            });
        }
        return out.sort((a, b) => a.name.localeCompare(b.name));
    }

    readonly property var visibleApps: {
        const q = filterText.trim().toLowerCase();
        return dedupedApps.filter(a => (showHidden || !a.hidden) && (!q || a.name.includes(q) || a.category.includes(q)));
    }

    // Top 5 pinned & most-used apps
    readonly property var topFiveApps: {
        const pool = dedupedApps.filter(a => !a.hidden);
        const scored = pool.map(a => {
            const pinBoost = isPinnedToDeck(a) ? 1000 : 0;
            const useCount = Number(usageMap[a.name] || usageMap[a.key] || 0);
            const builtinBoost = a.isBuiltin ? 0.5 : 0;
            return { app: a, score: pinBoost + useCount + builtinBoost };
        });
        scored.sort((x, y) => y.score - x.score);
        return scored.slice(0, 5).map(s => s.app);
    }

    // Grouped by category for the compact list below
    readonly property var groupedSections: {
        const buckets = {};
        for (let i = 0; i < categoryOrder.length; i++) buckets[categoryOrder[i]] = [];
        for (let i = 0; i < visibleApps.length; i++) {
            const a = visibleApps[i];
            const c = buckets[a.category] !== undefined ? a.category : "other";
            buckets[c].push(a);
        }
        const out = [];
        for (let i = 0; i < categoryOrder.length; i++) {
            const c = categoryOrder[i];
            if (buckets[c].length > 0) out.push({ category: c, items: buckets[c] });
        }
        return out;
    }

    // Flat keyboard list: top 5 (when no filter) + visibleApps
    readonly property var flatKbList: {
        const top = filterText.trim().length === 0 ? topFiveApps : [];
        let list = top.slice();
        for (let i = 0; i < groupedSections.length; i++) {
            list = list.concat(groupedSections[i].items);
        }
        return list;
    }

    Process {
        id: catLoadProc
        command: ["sh", "-c", "cat \"$HOME/.config/concourse/app-categories.json\" 2>/dev/null || echo '{}'"]
        stdout: SplitParser {
            splitMarker: ""
            onRead: (chunk) => {
                try {
                    const o = JSON.parse(chunk.trim());
                    if (o && typeof o === "object") {
                        if (o.categories && typeof o.categories === "object") win.customCats = o.categories;
                        if (Array.isArray(o.hidden)) win.hiddenApps = o.hidden.map(String);
                    }
                } catch (e) {}
            }
        }
    }

    Process {
        id: histLoadProc
        command: ["sh", "-c", "cat \"$HOME/.config/concourse/search-history.json\" 2>/dev/null || echo '{}'"]
        stdout: SplitParser {
            splitMarker: ""
            onRead: (chunk) => {
                try {
                    const o = JSON.parse(chunk.trim());
                    if (o && typeof o === "object") win.usageMap = o;
                } catch (e) {}
            }
        }
    }

    onOpenChanged: {
        if (open) {
            exitAnim.stop();
            _animatingOut = false;
            _overscroll = 0;
            ctxApp = null;
            ctxShowCats = false;
            kbIdx = -1;
            scrollArea.contentY = 0;
            if (!catLoadProc.running) catLoadProc.running = true;
            if (!histLoadProc.running) histLoadProc.running = true;
            slideTx.x = Math.round(width * 0.25) || 260;
            bgRect.opacity = 0.0;
            contentCol.opacity = 0.0;
            enterAnim.restart();
            kbScope.forceActiveFocus();
        } else if (!_animatingOut && bgRect.opacity > 0.01) {
            enterAnim.stop();
            _animatingOut = true;
            ctxApp = null;
            exitAnim.restart();
        }
    }

    ParallelAnimation {
        id: enterAnim
        NumberAnimation { target: slideTx; property: "x"; to: 0; duration: win.animMs; easing.type: Easing.OutExpo }
        NumberAnimation { target: bgRect; property: "opacity"; to: 1.0; duration: win.animMs; easing.type: Easing.OutCubic }
        NumberAnimation { target: contentCol; property: "opacity"; to: 1.0; duration: win.animMs; easing.type: Easing.OutCubic }
    }

    ParallelAnimation {
        id: exitAnim
        NumberAnimation { target: slideTx; property: "x"; to: 260; duration: win.animMs; easing.type: Easing.OutCubic }
        NumberAnimation { target: bgRect; property: "opacity"; to: 0.0; duration: win.animMs; easing.type: Easing.OutCubic }
        NumberAnimation { target: contentCol; property: "opacity"; to: 0.0; duration: win.animMs; easing.type: Easing.OutCubic }
        onFinished: win._animatingOut = false
    }

    Timer {
        id: overscrollDecay
        interval: 450
        repeat: false
        onTriggered: win._overscroll = 0
    }

    visible: open || _animatingOut || bgRect.opacity > 0.01
    anchors { top: true; bottom: true; left: true; right: true }
    margins.top: topMargin
    color: "transparent"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.exclusionMode: ExclusionMode.Ignore
    WlrLayershell.keyboardFocus: open ? WlrKeyboardFocus.OnDemand : WlrKeyboardFocus.None

    Rectangle {
        id: bgRect
        anchors.fill: parent
        color: Theme.bg
        opacity: 0.0
    }
    Row {
        visible: Theme.isPrism && bgRect.opacity > 0.05
        anchors.fill: parent
        spacing: Math.max(120, Math.round(parent.width / 8))
        Repeater {
            model: 9
            Rectangle { width: 1; height: parent.height; color: "#12ffffff" }
        }
    }

    FocusScope {
        id: kbScope
        anchors.fill: parent
        focus: win.open
        Keys.onEscapePressed: {
            if (win.ctxApp) { win.ctxApp = null; win.ctxShowCats = false; }
            else if (win.filterText.length > 0) { win.filterText = ""; filterInp.text = ""; win.kbIdx = -1; }
            else { win.goDeck(); }
        }
        Keys.onPressed: (ev) => {
            const total = win.flatKbList.length;
            if (ev.key === Qt.Key_Down) {
                if (total > 0) win.kbIdx = (win.kbIdx + 1) % total;
                ev.accepted = true;
            } else if (ev.key === Qt.Key_Up) {
                if (total > 0) win.kbIdx = win.kbIdx <= 0 ? total - 1 : win.kbIdx - 1;
                ev.accepted = true;
            } else if (ev.key === Qt.Key_Right) {
                if (total > 0) win.kbIdx = Math.min(total - 1, (win.kbIdx < 0 ? 0 : win.kbIdx + 1));
                ev.accepted = true;
            } else if (ev.key === Qt.Key_Left) {
                if (win.kbIdx <= 0) win.goDeck();
                else win.kbIdx -= 1;
                ev.accepted = true;
            } else if ((ev.key === Qt.Key_Return || ev.key === Qt.Key_Enter) && total > 0) {
                win.launchApp(win.flatKbList[Math.max(0, win.kbIdx)]);
                ev.accepted = true;
            } else if (ev.key === Qt.Key_Backspace && !filterInp.activeFocus && win.filterText.length > 0) {
                win.filterText = win.filterText.slice(0, -1);
                filterInp.text = win.filterText;
                win.kbIdx = 0;
                ev.accepted = true;
            } else if (!filterInp.activeFocus && !(ev.modifiers & (Qt.ControlModifier | Qt.MetaModifier | Qt.AltModifier)) && ev.text && ev.text.length === 1 && ev.text.charCodeAt(0) >= 32) {
                win.filterText += ev.text;
                filterInp.text = win.filterText;
                win.kbIdx = 0;
                filterInp.forceActiveFocus();
                ev.accepted = true;
            }
        }

        ColumnLayout {
            id: contentCol
            anchors.fill: parent
            anchors.leftMargin: Math.round(Math.max(28, parent.width * 0.032))
            anchors.rightMargin: Math.round(Math.max(28, parent.width * 0.032))
            anchors.topMargin: Math.round(Math.max(22, parent.height * 0.028))
            anchors.bottomMargin: Math.round(Math.max(18, parent.height * 0.022))
            spacing: 18
            opacity: 0.0
            transform: Translate { id: slideTx; x: 0 }

            // ── HEADER ───────────────────────────────────────────────────────
            RowLayout {
                Layout.fillWidth: true
                spacing: 16

                Rectangle {
                    width: 40; height: 40
                    color: "transparent"
                    border.width: 1; border.color: Theme.borderStrong
                    Text { anchors.centerIn: parent; text: "←"; color: Theme.fg; font.pixelSize: 20 }
                    MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: win.goDeck() }
                }

                Text {
                    text: "all apps"
                    color: Theme.fg
                    font.family: Theme.fontDisplay
                    font.pixelSize: 64
                    font.weight: Font.ExtraLight
                    font.letterSpacing: -2
                }

                Text {
                    Layout.alignment: Qt.AlignBottom
                    Layout.bottomMargin: 12
                    text: win.visibleApps.length + " apps"
                    color: Theme.fgDim
                    font.family: Theme.fontMono
                    font.pixelSize: 12
                }

                Item { Layout.fillWidth: true }

                Rectangle {
                    width: 96; height: 34
                    visible: win.hiddenApps.length > 0
                    color: win.showHidden ? Theme.accent : "transparent"
                    border.width: 1; border.color: win.showHidden ? Theme.accent : Theme.borderStrong
                    Text {
                        anchors.centerIn: parent
                        text: win.showHidden ? "hide hidden" : ("hidden (" + win.hiddenApps.length + ")")
                        color: win.showHidden ? "#ffffff" : Theme.fgMuted
                        font.family: Theme.fontMono
                        font.pixelSize: 12
                    }
                    MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: win.showHidden = !win.showHidden }
                }

                Rectangle {
                    width: 280; height: 40
                    color: Theme.isDark ? "#141414" : Theme.bgElev
                    border.width: 1; border.color: filterInp.activeFocus ? Theme.accent : Theme.borderStrong
                    TextInput {
                        id: filterInp
                        anchors.fill: parent
                        anchors.margins: 10
                        color: Theme.fg
                        font.family: Theme.fontUi
                        font.pixelSize: 14
                        verticalAlignment: TextInput.AlignVCenter
                        onTextChanged: { win.filterText = text; win.kbIdx = text.length > 0 ? 0 : -1; }
                        Keys.onEscapePressed: {
                            if (text.length > 0) { text = ""; win.filterText = ""; }
                            else win.goDeck();
                        }
                        Keys.onDownPressed: {
                            if (win.flatKbList.length > 0) { win.kbIdx = 0; kbScope.forceActiveFocus(); }
                        }
                        Keys.onReturnPressed: {
                            if (win.flatKbList.length > 0) win.launchApp(win.flatKbList[Math.max(0, win.kbIdx)]);
                        }
                        Text {
                            visible: parent.text.length === 0
                            text: "type anywhere to filter…"
                            color: Theme.fgDim
                            font.family: Theme.fontUi
                            font.pixelSize: 14
                            anchors.verticalCenter: parent.verticalCenter
                        }
                    }
                }
            }

            // ── SCROLLABLE BODY: Top 5 row + categorized compact rows ─────────
            Flickable {
                id: scrollArea
                Layout.fillWidth: true
                Layout.fillHeight: true
                contentWidth: width
                contentHeight: bodyCol.implicitHeight + 36
                clip: true
                boundsBehavior: Flickable.StopAtBounds

                // Smart wheel: scrolls vertically; 5 overscroll ticks at top return to Deck
                MouseArea {
                    anchors.fill: parent
                    acceptedButtons: Qt.NoButton
                    z: 20
                    onWheel: (wheel) => {
                        const dy = wheel.angleDelta.y;
                        const dx = wheel.angleDelta.x;
                        const maxY = Math.max(0, scrollArea.contentHeight - scrollArea.height);
                        if (Math.abs(dy) >= Math.abs(dx) && maxY > 4) {
                            if (dy < 0 && scrollArea.contentY < maxY - 2) {
                                scrollArea.contentY = Math.min(maxY, scrollArea.contentY - dy * 1.2);
                                win._overscroll = 0;
                                wheel.accepted = true;
                                return;
                            }
                            if (dy > 0 && scrollArea.contentY > 2) {
                                scrollArea.contentY = Math.max(0, scrollArea.contentY - dy * 1.2);
                                win._overscroll = 0;
                                wheel.accepted = true;
                                return;
                            }
                        }
                        if (dy > 10 || dx > 10) {
                            win._overscroll += 1;
                            overscrollDecay.restart();
                            if (win._overscroll >= 5) {
                                win._overscroll = 0;
                                SoundEngine.play("plane");
                                win.goDeck();
                            }
                        }
                        wheel.accepted = true;
                    }
                }

                Column {
                    id: bodyCol
                    width: scrollArea.width
                    spacing: 24

                    // TOP ROW: 5 large tiles for pinned & most-used apps (accent ONLY when running!)
                    Column {
                        width: parent.width
                        visible: win.filterText.trim().length === 0 && win.topFiveApps.length > 0
                        spacing: 10

                        Text {
                            text: "pinned & most used"
                            color: Theme.fgDim
                            font.family: Theme.fontMono
                            font.pixelSize: 12
                        }

                        Row {
                            width: parent.width
                            spacing: 6
                            Repeater {
                                model: win.topFiveApps
                                delegate: Rectangle {
                                    id: topAppTile
                                    property real tiltX: 0
                                    property real tiltY: 0
                                    property real pressScale: 1.0
                                    Behavior on tiltX { NumberAnimation { duration: Theme.reduceMotion ? 0 : Motion.tiltMs; easing.type: Easing.BezierSpline; easing.bezierCurve: Motion.settleCurve } }
                                    Behavior on tiltY { NumberAnimation { duration: Theme.reduceMotion ? 0 : Motion.tiltMs; easing.type: Easing.BezierSpline; easing.bezierCurve: Motion.settleCurve } }
                                    Behavior on pressScale { NumberAnimation { duration: Theme.reduceMotion ? 0 : Motion.tiltMs; easing.type: Easing.BezierSpline; easing.bezierCurve: Motion.settleCurve } }
                                    transform: [
                                        Scale { origin.x: topAppTile.width / 2; origin.y: topAppTile.height / 2; xScale: topAppTile.pressScale; yScale: topAppTile.pressScale },
                                        Rotation { origin.x: topAppTile.width / 2; origin.y: topAppTile.height / 2; axis { x: 0; y: 1; z: 0 } angle: topAppTile.tiltY },
                                        Rotation { origin.x: topAppTile.width / 2; origin.y: topAppTile.height / 2; axis { x: 1; y: 0; z: 0 } angle: topAppTile.tiltX }
                                    ]
                                    readonly property bool running: win.isRunning(modelData)
                                    readonly property bool isKb: win.kbIdx === index
                                    readonly property string iconSrc: win.resolveIcon(modelData)
                                    width: (parent.width - 24) / 5
                                    height: 118
                                    color: running ? Theme.accent : (Theme.isPrism ? "#223659" : (Theme.isDark ? "#181818" : Theme.bgElev))
                                    border.width: isKb ? 2 : 1
                                    border.color: isKb ? "#ffffff" : (running ? Theme.accent : (Theme.isPrism ? "#42ffffff" : (Theme.isDark ? "#262626" : Theme.border)))
                                    Rectangle {
                                        visible: Theme.isPrism && !running
                                        anchors.fill: parent
                                        gradient: Gradient {
                                            GradientStop { position: 0.0; color: "#14ffffff" }
                                            GradientStop { position: 0.45; color: "#00ffffff" }
                                        }
                                    }

                                    ColumnLayout {
                                        anchors.fill: parent
                                        anchors.margins: 16
                                        spacing: 8
                                        RowLayout {
                                            Layout.fillWidth: true
                                            Rectangle {
                                                width: 40; height: 40
                                                color: running ? "#22000000" : "#222222"
                                                Image {
                                                    id: topIc
                                                    anchors.fill: parent; anchors.margins: 4
                                                    source: iconSrc
                                                    fillMode: Image.PreserveAspectFit
                                                    asynchronous: true
                                                    visible: status === Image.Ready && iconSrc.length > 0
                                                }
                                                Text {
                                                    anchors.centerIn: parent
                                                    visible: !topIc.visible
                                                    text: (modelData.name || "?").charAt(0).toUpperCase()
                                                    color: "#ffffff"
                                                    font.family: Theme.fontDisplay
                                                    font.pixelSize: 20
                                                    font.weight: Font.Light
                                                }
                                            }
                                            Item { Layout.fillWidth: true }
                                            Text {
                                                visible: running
                                                text: "running"
                                                color: "#e6ffffff"
                                                font.family: Theme.fontMono
                                                font.pixelSize: 12
                                            }
                                        }
                                        Item { Layout.fillHeight: true }
                                        Text {
                                            Layout.fillWidth: true
                                            text: modelData.name
                                            color: running ? "#ffffff" : Theme.fg
                                            font.family: Theme.fontDisplay
                                            font.pixelSize: 20
                                            font.weight: Font.Light
                                            elide: Text.ElideRight
                                        }
                                    }

                                    MouseArea {
                                        anchors.fill: parent
                                        acceptedButtons: Qt.LeftButton | Qt.RightButton
                                        cursorShape: Qt.PointingHandCursor
                                        property real _px: 0; property real _py: 0; property bool _dragged: false
                                        onPressed: (ev) => { _dragged = false; _px = ev.x; _py = ev.y; const t = Motion.calcTilt(ev.x, ev.y, topAppTile.width, topAppTile.height); topAppTile.tiltX = t.rx; topAppTile.tiltY = t.ry; topAppTile.pressScale = t.scale; }
                                        onPositionChanged: (ev) => { if (pressed && !_dragged && Math.hypot(ev.x - _px, ev.y - _py) > Motion.dragCancelPx) { _dragged = true; topAppTile.tiltX = 0; topAppTile.tiltY = 0; topAppTile.pressScale = 1.0; } }
                                        onReleased: { topAppTile.tiltX = 0; topAppTile.tiltY = 0; topAppTile.pressScale = 1.0; }
                                        onCanceled: { topAppTile.tiltX = 0; topAppTile.tiltY = 0; topAppTile.pressScale = 1.0; }
                                        onClicked: (ev) => {
                                            if (_dragged) return;
                                            if (ev.button === Qt.RightButton) {
                                                const pt = mapToItem(win.contentItem, ev.x, ev.y);
                                                win.ctxApp = modelData;
                                                win.ctxShowCats = false;
                                                win.ctxX = Math.min(win.width - 230, pt.x);
                                                win.ctxY = Math.min(win.height - 240, pt.y);
                                            } else {
                                                win.launchApp(modelData);
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }

                    // CATEGORIZED COMPACT ROWS
                    Repeater {
                        model: win.groupedSections
                        delegate: Column {
                            width: bodyCol.width
                            spacing: 8
                            readonly property int sectionBase: {
                                let base = win.filterText.trim().length === 0 ? win.topFiveApps.length : 0;
                                for (let i = 0; i < index; i++) base += win.groupedSections[i].items.length;
                                return base;
                            }

                            RowLayout {
                                width: parent.width
                                spacing: 10
                                Text {
                                    text: modelData.category
                                    color: Theme.fgDim
                                    font.family: Theme.fontMono
                                    font.pixelSize: 12
                                }
                                Rectangle { Layout.fillWidth: true; height: 1; color: Theme.isDark ? "#222222" : Theme.border }
                                Text {
                                    text: String(modelData.items.length)
                                    color: Theme.fgDim
                                    font.family: Theme.fontMono
                                    font.pixelSize: 12
                                }
                            }

                            Grid {
                                width: parent.width
                                readonly property int cols: Math.max(2, Math.floor(width / 290))
                                columns: cols
                                spacing: 6

                                Repeater {
                                    model: modelData.items
                                    delegate: Rectangle {
                                        readonly property bool running: win.isRunning(modelData)
                                        readonly property bool isKb: win.kbIdx === (sectionBase + index)
                                        readonly property string iconSrc: win.resolveIcon(modelData)
                                        width: (parent.width - 6 * (parent.cols - 1)) / parent.cols
                                        height: 50
                                        color: (rowMa.containsMouse || isKb) ? Theme.bgHover : (Theme.isPrism ? "#1a2944" : (Theme.isDark ? "#141414" : Theme.bgElev))
                                        border.width: isKb ? 2 : 1
                                        border.color: isKb ? "#ffffff" : (running ? Theme.accent : (Theme.isPrism ? "#385280" : (Theme.isDark ? "#222222" : Theme.border)))

                                        Rectangle {
                                            visible: running
                                            anchors.left: parent.left; anchors.top: parent.top; anchors.bottom: parent.bottom
                                            width: 3; color: Theme.accent
                                        }

                                        RowLayout {
                                            anchors.fill: parent
                                            anchors.leftMargin: 10
                                            anchors.rightMargin: 10
                                            spacing: 12

                                            Rectangle {
                                                width: 30; height: 30
                                                color: "#222222"
                                                Image {
                                                    id: rowIc
                                                    anchors.fill: parent; anchors.margins: 2
                                                    source: iconSrc
                                                    fillMode: Image.PreserveAspectFit
                                                    asynchronous: true
                                                    visible: status === Image.Ready && iconSrc.length > 0
                                                }
                                                Text {
                                                    anchors.centerIn: parent
                                                    visible: !rowIc.visible
                                                    text: (modelData.name || "?").charAt(0).toUpperCase()
                                                    color: "#ffffff"
                                                    font.family: Theme.fontDisplay
                                                    font.pixelSize: 14
                                                    font.weight: Font.Light
                                                }
                                            }

                                            Text {
                                                Layout.fillWidth: true
                                                text: modelData.name + (modelData.hidden ? "  (hidden)" : "")
                                                color: modelData.hidden ? Theme.fgDim : Theme.fg
                                                font.family: Theme.fontUi
                                                font.pixelSize: 14
                                                font.weight: Font.Light
                                                elide: Text.ElideRight
                                            }

                                            Text {
                                                visible: running
                                                text: "●"
                                                color: Theme.accent
                                                font.pixelSize: 12
                                            }
                                        }

                                        MouseArea {
                                            id: rowMa
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            acceptedButtons: Qt.LeftButton | Qt.RightButton
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: (ev) => {
                                                if (ev.button === Qt.RightButton) {
                                                    const pt = mapToItem(win.contentItem, ev.x, ev.y);
                                                    win.ctxApp = modelData;
                                                    win.ctxShowCats = false;
                                                    win.ctxX = Math.min(win.width - 230, pt.x);
                                                    win.ctxY = Math.min(win.height - 260, pt.y);
                                                } else {
                                                    win.launchApp(modelData);
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }

        // Right-click context menu overlay
        MouseArea {
            visible: win.ctxApp !== null
            anchors.fill: parent
            z: 90
            onClicked: { win.ctxApp = null; win.ctxShowCats = false; }
        }

        Rectangle {
            visible: win.ctxApp !== null
            x: win.ctxX
            y: win.ctxY
            width: 216
            height: ctxCol.implicitHeight + 12
            z: 100
            color: "#111111"
            border.width: 1
            border.color: Theme.accent

            Column {
                id: ctxCol
                anchors.fill: parent
                anchors.margins: 6
                spacing: 2

                Repeater {
                    model: win.ctxShowCats ? win.categoryOrder : [
                        { id: "deck",    label: win.isPinnedToDeck(win.ctxApp) ? "already on deck" : "pin to deck" },
                        { id: "widget",  label: "add widget to deck" },
                        { id: "taskbar", label: "pin to taskbar" },
                        { id: "cat",     label: "move to category →" },
                        { id: "hide",    label: (win.ctxApp && win.ctxApp.hidden) ? "unhide app" : "hide app" }
                    ]
                    delegate: Rectangle {
                        width: ctxCol.width
                        height: 34
                        color: cmMa.containsMouse ? Theme.accent : "transparent"
                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            anchors.left: parent.left
                            anchors.leftMargin: 10
                            text: win.ctxShowCats ? modelData : modelData.label
                            color: cmMa.containsMouse ? "#ffffff" : Theme.fg
                            font.family: Theme.fontMono
                            font.pixelSize: 12
                        }
                        MouseArea {
                            id: cmMa
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                if (!win.ctxApp) return;
                                if (win.ctxShowCats) {
                                    win.moveToCategory(win.ctxApp.key, modelData);
                                    return;
                                }
                                if (modelData.id === "deck") {
                                    win.pinToDeck(win.ctxApp.name, win.ctxApp.id);
                                    win.ctxApp = null;
                                } else if (modelData.id === "widget") {
                                    win.addWidget(win.ctxApp.name, win.ctxApp.id, "2x1");
                                    win.ctxApp = null;
                                } else if (modelData.id === "taskbar") {
                                    win.pinToTaskbar(win.ctxApp.name);
                                    win.ctxApp = null;
                                } else if (modelData.id === "cat") {
                                    win.ctxShowCats = true;
                                } else if (modelData.id === "hide") {
                                    win.toggleHideApp(win.ctxApp.key);
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
