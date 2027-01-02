import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Wayland
import "."

/*
 * TaskSwitcher.qml
 * Spatial Task Strip (Alt+Tab) with our own editorial Metro identity:
 * - Horizontal card strip with hairline 1px borders and Plane index badges (01/02/03)
 * - Tactile tick sound when cycling
 * - Direct focus, snap, and close actions
 */
PanelWindow {
    id: root

    property var compositor: null
    property var runningBuiltinApps: []
    property bool open: false
    property int selectedIndex: 0

    signal dismissed(bool switched)
    signal openBuiltin(string name)
    signal closeBuiltin(string name)
    signal pinToDock(string title, string appId)

    property bool draggingCard: false
    property bool cycledWithTab: false
    property bool quickAltTabMode: false
    property int dragIdx: -1

    // Pure, calm KDE-style Alt+Tab: NO timer countdown, NO surprising jumps!
    // Hold Alt + press Tab to move selection; releasing Alt commits immediately.
    property bool altHeld: false
    property bool revealAllowed: true
    property double _lastQuickTabMs: 0
    Timer {
        id: quickRevealTimer
        interval: 220
        repeat: false
        onTriggered: {
            if (root.open && root.quickAltTabMode && root.altHeld) {
                root.revealAllowed = true;
                if (root.compositor && root.compositor.hasNiri) root.compositor.capturePreviews();
                focusTimer.restart();
            }
        }
    }
    function releaseAltTab() {
        altHeld = false;
        quickRevealTimer.stop();
        if (open && quickAltTabMode) {
            quickAltTabMode = false;
            commitQuick();
        }
    }
    property string dragTitle: ""
    property string dragAppId: ""
    property bool overPinZone: false
    property var customOrder: []

    property var _frozenTasks: []

    function _computeSortedTasks() {
        const raw = [];
        for (let i = 0; i < runningBuiltinApps.length; i++) {
            const name = runningBuiltinApps[i];
            raw.push({ id: "builtin:" + name, isBuiltin: true, builtinName: name, title: name, appId: "concourse", plane: compositor ? compositor.activeWorkspace : 1, focused: false, minimized: false });
        }
        const wins = compositor ? compositor.openWindows : [];
        for (let j = 0; j < wins.length; j++) {
            const w = wins[j];
            const t = String((w && w.title) || "").toLowerCase();
            if (t.includes("picture-in-picture") || t.includes("picture in picture")) continue;
            raw.push(w);
        }

        if (customOrder.length > 0) {
            const ordered = [];
            for (let k = 0; k < customOrder.length; k++) {
                const found = raw.find(it => String(it.id) === String(customOrder[k]));
                if (found) ordered.push(found);
            }
            for (let m = 0; m < raw.length; m++) {
                if (!ordered.some(it => String(it.id) === String(raw[m].id))) ordered.push(raw[m]);
            }
            return ordered;
        }
        const mru = (compositor && compositor.mruWinIds) ? compositor.mruWinIds : [];
        return raw.slice().sort((a, b) => {
            if (a.minimized !== b.minimized) return a.minimized ? 1 : -1;
            const ia = mru.indexOf(a.id);
            const ib = mru.indexOf(b.id);
            if (ia !== -1 && ib !== -1) return ia - ib;
            if (ia !== -1) return -1;
            if (ib !== -1) return 1;
            return 0;
        });
    }

    // Frozen snapshot while Panorama is open — prevents background polls from shaking/reordering cards!
    readonly property var combinedTasks: (open && _frozenTasks.length > 0) ? _frozenTasks : _computeSortedTasks()

    function swapOrder(a, b) {
        const ids = combinedTasks.map(it => String(it.id));
        if (a < 0 || b < 0 || a >= ids.length || b >= ids.length || a === b) return;
        const tmp = ids[a];
        ids[a] = ids[b];
        ids[b] = tmp;
        customOrder = ids;
        SoundEngine.play("tick");
    }

    // Guided split ratio snap (makes 50/50, 33/67, 67/33 effortless to land!)
    function snapRatio(rawRatio) {
        const presets = [0.33, 0.40, 0.50, 0.60, 0.67];
        for (let i = 0; i < presets.length; i++) {
            if (Math.abs(rawRatio - presets[i]) <= 0.055) return presets[i];
        }
        return Math.max(0.22, Math.min(0.78, rawRatio));
    }

    function applyPresetSplit(ratio) {
        const list = combinedTasks;
        const real = list.filter(it => !it.isBuiltin);
        if (compositor && compositor.hasNiri && real.length >= 2) {
            compositor.splitPair(real[0].id, real[1].id, ratio);
            SoundEngine.play("snap");
            dismissed(true);
        }
    }

    visible: (open && revealAllowed) || fadeWrap.opacity > 0.01
    anchors {
        top: true
        bottom: true
        left: true
        right: true
    }
    color: "transparent"
    WlrLayershell.layer: WlrLayer.Top
    WlrLayershell.exclusionMode: ExclusionMode.Ignore
    WlrLayershell.keyboardFocus: (open && revealAllowed) ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

    function maxScrollX() {
        const n = combinedTasks.length;
        if (n <= 1) return 0;
        const cw = Math.max(360, Math.round(cardStrip.width * 0.62));
        const totalW = 36 + n * cw + (n - 1) * 24 + 36;
        return Math.max(0, totalW - cardStrip.width);
    }

    function snapScrollToDetent() {
        const n = combinedTasks.length;
        if (n <= 1) {
            scrollAnim.to = 0;
            scrollAnim.restart();
            return;
        }
        const cw = Math.max(360, Math.round(cardStrip.width * 0.62));
        const stride = cw + 24;
        const maxX = maxScrollX();
        const cur = cardStrip.contentX;
        // Build clean magnetic stops: flush card starts + 50/50 midpoints + flush end
        const stops = [0, maxX];
        for (let i = 0; i < n - 1; i++) {
            const pairStart = 36 + i * stride;
            stops.push(Math.max(0, Math.min(maxX, pairStart)));
            // 50/50 midpoint where card i and card i+1 share the viewport equally
            const mid50 = pairStart + cw + 12 - cardStrip.width / 2;
            stops.push(Math.max(0, Math.min(maxX, mid50)));
            // 33/67 and 67/33 stops
            stops.push(Math.max(0, Math.min(maxX, pairStart + cw + 12 - cardStrip.width * 0.33)));
            stops.push(Math.max(0, Math.min(maxX, pairStart + cw + 12 - cardStrip.width * 0.67)));
        }
        let best = stops[0];
        let bestDist = Math.abs(cur - best);
        for (let j = 1; j < stops.length; j++) {
            const d = Math.abs(cur - stops[j]);
            if (d < bestDist) { bestDist = d; best = stops[j]; }
        }
        scrollAnim.to = best;
        scrollAnim.restart();
    }

    NumberAnimation {
        id: scrollAnim
        target: cardStrip
        property: "contentX"
        duration: 210
        easing.type: Easing.OutCubic
    }

    Timer {
        id: snapTimer
        interval: 150
        repeat: false
        onTriggered: root.snapScrollToDetent()
    }

    onOpenChanged: {
        if (open) {
            if (!quickAltTabMode) {
                revealAllowed = true;
                _frozenTasks = _computeSortedTasks();
                cycledWithTab = false;
                if (compositor && compositor.hasNiri) compositor.capturePreviews();
                selectedIndex = Math.min(selectedIndex, Math.max(0, _frozenTasks.length - 1));
            }
            if (revealAllowed) focusTimer.restart();
        } else {
            quickRevealTimer.stop();
            revealAllowed = true;
            _frozenTasks = [];
            quickAltTabMode = false;
            altHeld = false;
        }
    }

    function triggerQuickAltTab() {
        const now = Date.now();
        // Prevent double-advance when KWin global shortcut & QML Key_Tab both fire on the same press
        if (now - _lastQuickTabMs < 75) return;
        _lastQuickTabMs = now;

        const wasOpen = open && quickAltTabMode;
        if (!wasOpen) {
            _frozenTasks = _computeSortedTasks();
        }
        const list = _frozenTasks;
        if (list.length === 0) return;
        cycledWithTab = true;
        quickAltTabMode = true;
        altHeld = true;
        if (!wasOpen) {
            // Index 0 = current window (MRU); index 1 = last-used window!
            // Wait 220ms before painting Panorama so fast Alt+Tab swaps cleanly with ZERO flash.
            revealAllowed = false;
            selectedIndex = list.length > 1 ? 1 : 0;
            quickRevealTimer.restart();
        } else {
            // Subsequent Tab presses while holding Alt cycle through ALL open windows!
            quickRevealTimer.stop();
            if (!revealAllowed) {
                revealAllowed = true;
                if (compositor && compositor.hasNiri) compositor.capturePreviews();
                focusTimer.restart();
            }
            selectedIndex = (selectedIndex + 1) % list.length;
        }
        SoundEngine.play("tick");
    }

    function commitQuick() {
        const list = combinedTasks;
        if (list.length > 0 && selectedIndex < list.length) {
            const item = list[selectedIndex];
            if (item.isBuiltin) openBuiltin(item.builtinName);
            else if (compositor) compositor.focusWindow(item.id);
        }
        dismissed(true);
    }

    Timer {
        id: focusTimer
        interval: 40
        repeat: false
        onTriggered: keyTrap.forceActiveFocus()
    }

    function splitShareFor(idx) {
        const list = combinedTasks;
        const vis = [];
        let total = 0;
        for (let i = 0; i < list.length; i++) {
            const f = cardVisibleFraction(i);
            if (f > 0.10) {
                vis.push({ idx: i, frac: f });
                total += f;
            }
        }
        if (vis.length >= 2 && total > 0) {
            const found = vis.find(v => v.idx === idx);
            if (!found) return { active: false, pct: 0, isSplit: true };
            // Normalize strictly over the 2 cards that will actually split!
            const a = vis[0], b = vis[1];
            const pairTotal = a.frac + b.frac;
            if (idx === a.idx) return { active: true, pct: Math.round((a.frac / pairTotal) * 100), isSplit: true };
            if (idx === b.idx) return { active: true, pct: Math.round((b.frac / pairTotal) * 100), isSplit: true };
            return { active: false, pct: 0, isSplit: true };
        }
        // Ensure last/sole visible card ALWAYS reports 100% (space is always filled!)
        const isLastOnly = (idx === list.length - 1 && vis.length <= 1);
        return { active: idx === selectedIndex || isLastOnly, pct: 100, isSplit: false };
    }

    function cardVisibleFraction(idx) {
        const cw = Math.max(360, Math.round(cardStrip.width * 0.62));
        const stride = cw + 24;
        const cardX = 36 + idx * stride - cardStrip.contentX;
        const visL = Math.max(0, cardX);
        const visR = Math.min(cardStrip.width, cardX + cw);
        const visW = Math.max(0, visR - visL);
        return cw > 0 ? visW / cw : 0;
    }

    function commitRatioSplit() {
        const list = combinedTasks;
        if (list.length === 0) {
            dismissed(false);
            return;
        }
        // If user cycled with Tab, make the selected app 100% fullscreen no matter what!
        if (cycledWithTab) {
            cycledWithTab = false;
            commit();
            return;
        }
        // Compute visibility of every card in the viewport
        const vis = [];
        for (let i = 0; i < list.length; i++) {
            const frac = cardVisibleFraction(i);
            if (frac > 0.10) vis.push({ idx: i, item: list[i], frac: frac });
        }
        if (compositor && compositor.hasNiri && vis.length >= 2 && !vis[0].item.isBuiltin && !vis[1].item.isBuiltin) {
            const total = vis[0].frac + vis[1].frac;
            const ratio = snapRatio(vis[0].frac / total);
            compositor.splitPair(vis[0].item.id, vis[1].item.id, ratio);
            SoundEngine.play("snap");
            dismissed(true);
            return;
        }
        commit();
    }

    function cycle(dir) {
        const list = combinedTasks;
        if (list.length === 0) return;
        selectedIndex = (selectedIndex + dir + list.length) % list.length;
        // Smoothly bring the selected card into clear view
        const cw = list.length <= 1 ? Math.max(360, cardStrip.width - 72) : Math.max(360, Math.round(cardStrip.width * 0.62));
        const stride = cw + 24;
        const targetX = Math.max(0, Math.min(maxScrollX(), selectedIndex * stride - Math.round((cardStrip.width - cw) / 2)));
        scrollAnim.to = targetX;
        scrollAnim.restart();
        SoundEngine.play("tick");
    }

    function commit() {
        const list = combinedTasks;
        if (list.length > 0 && selectedIndex < list.length) {
            const item = list[selectedIndex];
            if (item.isBuiltin) openBuiltin(item.builtinName);
            else if (compositor && compositor.focusAndMaximize) compositor.focusAndMaximize(item.id);
            else compositor.focusWindow(item.id);
        }
        dismissed(true);
    }

    // Click backdrop to dismiss (cancel — restore previous focus)
    MouseArea {
        anchors.fill: parent
        onClicked: root.dismissed(false)
    }

    // Keyboard handler (always captures Enter / Tab / Arrows / Esc cleanly!)
    Item {
        id: keyTrap
        anchors.fill: parent
        focus: root.open
        Keys.onReturnPressed: (ev) => { root.commitRatioSplit(); ev.accepted = true; }
        Keys.onEnterPressed: (ev) => { root.commitRatioSplit(); ev.accepted = true; }
        Keys.onPressed: (ev) => {
            if (ev.key === Qt.Key_Escape) {
                root.dismissed(false);
                ev.accepted = true;
            } else if (ev.key === Qt.Key_Tab) {
                if (root.quickAltTabMode) {
                    root.triggerQuickAltTab();
                } else {
                    root.cycledWithTab = true;
                    root.cycle(ev.modifiers & Qt.ShiftModifier ? -1 : 1);
                }
                ev.accepted = true;
            } else if (ev.key === Qt.Key_Right || ev.key === Qt.Key_L) {
                root.cycledWithTab = true;
                root.cycle(1);
                ev.accepted = true;
            } else if (ev.key === Qt.Key_Left || ev.key === Qt.Key_H) {
                root.cycledWithTab = true;
                root.cycle(-1);
                ev.accepted = true;
            } else if (ev.key === Qt.Key_Return || ev.key === Qt.Key_Enter || ev.key === Qt.Key_Space) {
                root.commitRatioSplit();
                ev.accepted = true;
            } else if (ev.key === Qt.Key_1) {
                root.applyPresetSplit(0.33);
                ev.accepted = true;
            } else if (ev.key === Qt.Key_2) {
                root.applyPresetSplit(0.50);
                ev.accepted = true;
            } else if (ev.key === Qt.Key_3) {
                root.applyPresetSplit(0.67);
                ev.accepted = true;
            } else if (ev.key === Qt.Key_Delete || ev.key === Qt.Key_Backspace) {
                const list = root.combinedTasks;
                if (list.length > 0 && root.selectedIndex < list.length) {
                    const target = list[root.selectedIndex];
                    if (target.isBuiltin) root.closeBuiltin(target.builtinName);
                    else if (root.compositor) root.compositor.closeWindow(target.id);
                    const next = list.filter(it => String(it.id) !== String(target.id));
                    root._frozenTasks = next;
                    root.selectedIndex = Math.min(root.selectedIndex, Math.max(0, next.length - 1));
                    SoundEngine.play("toggle");
                    if (next.length === 0) root.dismissed(true);
                }
                ev.accepted = true;
            } else if (ev.key === Qt.Key_M) {
                const list = root.combinedTasks;
                if (list.length > 0 && root.selectedIndex < list.length) {
                    const target = list[root.selectedIndex];
                    if (!target.isBuiltin && root.compositor) {
                        root.compositor.minimizeWindow(target.id);
                        SoundEngine.play("toggle");
                    }
                }
                ev.accepted = true;
            }
        }
    }

    // Rock-still Metro Panorama backdrop (no nauseating scale bounce!)
    Rectangle {
        id: fadeWrap
        anchors.fill: parent
        opacity: (root.open && root.revealAllowed) ? 1.0 : 0.0
        Behavior on opacity { NumberAnimation { duration: 120; easing.type: Easing.OutCubic } }
        color: Theme.bg

        Rectangle {
            visible: Theme.isPrism
            anchors.fill: parent
            gradient: Gradient {
                GradientStop { position: 0.0; color: "#2d145c" }
                GradientStop { position: 0.52; color: "#0f1729" }
                GradientStop { position: 1.0; color: "#0b101b" }
            }
            opacity: 0.85
        }
        Row {
            visible: Theme.isPrism
            anchors.fill: parent
            spacing: Math.max(120, Math.round(parent.width / 8))
            Repeater {
                model: 9
                Rectangle { width: 1; height: parent.height; color: "#12ffffff" }
            }
        }
        Rectangle {
            visible: !Theme.isPrism
            anchors.fill: parent
            color: Theme.accent
            opacity: Theme.isDark ? 0.08 : 0.05
        }

        // Crisp WP7 Panorama title + live window count badge (never clipped by cardStrip!)
        Row {
            z: 50
            x: 36
            y: 18
            spacing: 16
            Text {
                id: panoTitle
                text: "panorama"
                color: Theme.isDark ? "#ffffff" : "#111111"
                font.family: Theme.fontDisplay
                font.pixelSize: 64
                font.weight: Font.ExtraLight
                font.letterSpacing: -1.6
            }
            Text {
                anchors.bottom: parent.bottom
                anchors.bottomMargin: 14
                text: root.combinedTasks.length + (root.combinedTasks.length === 1 ? " window" : " windows")
                color: Theme.accentText
                font.family: Theme.fontMono
                font.pixelSize: 12
            }
        }

        // Quick multitasking action + shortcut hint
        Row {
            z: 50
            anchors.top: parent.top
            anchors.right: parent.right
            anchors.topMargin: 42
            anchors.rightMargin: 36
            spacing: 14

            Rectangle {
                visible: root.combinedTasks.length >= 2 && root.compositor && root.compositor.hasNiri
                width: splitBtnLbl.implicitWidth + 20
                height: 28
                color: qsMa.containsMouse ? Theme.accent : (Theme.isPrism ? "#1d2d4a" : "#1a1a1a")
                border.width: 1
                border.color: qsMa.containsMouse ? Theme.accent : Theme.borderStrong
                Text {
                    id: splitBtnLbl
                    anchors.centerIn: parent
                    text: "split 2 windows"
                    color: "#ffffff"
                    font.family: Theme.fontMono
                    font.pixelSize: 12
                }
                MouseArea {
                    id: qsMa
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        SoundEngine.play("snap");
                        root.compositor.snapSplitHorizontal();
                        root.dismissed(true);
                    }
                }
            }

            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: "1/2/3 split  ·  del close  ·  m min  ·  drag ←→  ·  ↓ pin  ·  enter"
                color: Theme.fgDim
                font.family: Theme.fontMono
                font.pixelSize: 12
            }
        }

        // Wheel anywhere on Panorama scrolls smoothly (clamped strictly flush to last card!) and snaps to clean detents
        MouseArea {
            anchors.fill: parent
            acceptedButtons: Qt.NoButton
            z: 40
            onWheel: (wheel) => {
                root.quickAltTabMode = false;
                root.cycledWithTab = false;
                scrollAnim.stop();
                const delta = Math.abs(wheel.angleDelta.y) >= Math.abs(wheel.angleDelta.x) ? wheel.angleDelta.y : wheel.angleDelta.x;
                const maxX = root.maxScrollX();
                cardStrip.contentX = Math.max(0, Math.min(maxX, cardStrip.contentX - delta * 2.0));
                snapTimer.restart();
                wheel.accepted = true;
            }
        }

        // Empty state
        Text {
            visible: root.combinedTasks.length === 0
            anchors.centerIn: parent
            text: "no running windows or apps — open one from the deck."
            color: "#8aa096"
            font.family: Theme.fontUi
            font.pixelSize: 20
            font.weight: Font.Light
        }

        // Clean full-height Panorama strip (62% width, 24px gap, 96px top band — matches preview.py!)
        ListView {
            id: cardStrip
            visible: root.combinedTasks.length > 0
            x: 0; y: 112
            width: parent.width
            height: parent.height - 140
            leftMargin: 36
            rightMargin: 36
            orientation: ListView.Horizontal
            spacing: 24
            clip: true
            interactive: false
            model: root.combinedTasks
            currentIndex: root.selectedIndex
            highlightMoveDuration: 240

            delegate: Rectangle {
                id: panoCard
                readonly property var share: root.splitShareFor(index)
                readonly property bool isSel: index === root.selectedIndex
                readonly property bool isFoc: isSel || share.active
                // Sleek rectangular widescreen window cards (16:10 proportion, vertically centered!)
                readonly property int cardW: root.combinedTasks.length <= 1
                    ? Math.max(420, Math.min(cardStrip.width - 96, Math.round(cardStrip.height * 1.48)))
                    : Math.max(380, Math.round(cardStrip.width * 0.58))
                readonly property int cardH: Math.min(cardStrip.height - 28, Math.round(cardW * 0.62))
                width: cardW
                height: cardH
                anchors.verticalCenter: cardStrip.contentItem.verticalCenter
                color: Theme.isPrism ? "#162138" : Theme.bgElev
                border.width: isSel ? 3 : 1
                border.color: isSel ? Theme.accent : (Theme.isPrism ? "#3d5278" : Theme.border)
                scale: (root.draggingCard && root.dragIdx === index) ? 0.96 : 1.0
                opacity: (root.draggingCard && root.dragIdx === index) ? 0.86 : (isSel ? 1.0 : 0.55)
                Behavior on scale { NumberAnimation { duration: 120; easing.type: Easing.OutCubic } }
                Behavior on opacity { NumberAnimation { duration: 100; easing.type: Easing.OutCubic } }

                // Live temp preview screenshot of the window (captured when Panorama opens!)
                Image {
                    visible: !modelData.isBuiltin && root.compositor && root.compositor.hasNiri && status === Image.Ready
                    anchors.fill: parent
                    anchors.margins: isFoc ? 2 : 1
                    source: (!modelData.isBuiltin && root.compositor && root.compositor.previewRev >= 0)
                            ? ("file://" + root.compositor.previewDir + "/win-" + String(modelData.id).replace(/[{}]/g, "") + ".png?rev=" + root.compositor.previewRev)
                            : ""
                    fillMode: Image.PreserveAspectCrop
                    asynchronous: true
                    cache: false
                    opacity: isFoc ? 0.68 : 0.42
                }

                // Readability scrim over live preview
                Rectangle {
                    anchors.fill: parent
                    anchors.margins: isFoc ? 2 : 1
                    gradient: Gradient {
                        GradientStop { position: 0.0; color: "#c8050a08" }
                        GradientStop { position: 0.35; color: "#33050a08" }
                        GradientStop { position: 1.0; color: "#66050a08" }
                    }
                }

                // Top 80px glass sheen (exact match to preview.py!)
                Rectangle {
                    anchors.top: parent.top
                    anchors.left: parent.left
                    anchors.right: parent.right
                    height: 80
                    gradient: Gradient {
                        GradientStop { position: 0.0; color: panoCard.isFoc ? "#1cffffff" : "#0cffffff" }
                        GradientStop { position: 1.0; color: "#00000000" }
                    }
                }

                // Large WP7 app card title (top-left, right inside the glass sheen!)
                Text {
                    x: 32; y: 38
                    width: parent.width - 110
                    text: modelData.title.toLowerCase()
                    color: panoCard.isFoc ? (Theme.isDark ? "#ffffff" : "#111111") : (Theme.isDark ? "#9ab0a5" : "#556660")
                    font.family: Theme.fontDisplay
                    font.pixelSize: 28
                    font.weight: Font.ExtraLight
                    font.letterSpacing: -1.0
                    elide: Text.ElideRight
                }

                // Mono subtitle showing minimized badge or exact normalized split share (sums to 100%!)
                Text {
                    x: 32; y: 98
                    text: modelData.minimized
                          ? "minimized  ·  click to restore"
                          : (panoCard.share.isSplit
                             ? (panoCard.share.active ? ("split share: " + panoCard.share.pct + "%  ·  " + panoCard.width + "×" + panoCard.height) : "off-screen")
                             : ("visible: " + panoCard.share.pct + "%  ·  " + panoCard.width + "×" + panoCard.height))
                    color: modelData.minimized ? Theme.cAmber : (panoCard.isFoc ? Theme.accent : "#5f7068")
                    font.family: Theme.fontMono
                    font.pixelSize: 12
                }

                // Top-right minimize (–) and close (×) buttons (explicit z: 50 so ALWAYS clickable!)
                Row {
                    anchors.top: parent.top
                    anchors.right: parent.right
                    spacing: 0
                    z: 50
                    Rectangle {
                        visible: !modelData.isBuiltin && !modelData.minimized
                        width: 40; height: 32
                        color: minMa.containsMouse ? "#283831" : "transparent"
                        Text { anchors.centerIn: parent; text: "–"; color: minMa.containsMouse ? "#ffffff" : "#8aa096"; font.pixelSize: 14 }
                        MouseArea {
                            id: minMa
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: (mouse) => {
                                mouse.accepted = true;
                                root.compositor.minimizeWindow(modelData.id);
                            }
                        }
                    }
                    Rectangle {
                        width: 40; height: 32
                        color: closeMa.containsMouse ? Theme.cCrimson : "transparent"
                        Text { anchors.centerIn: parent; text: "×"; color: closeMa.containsMouse ? "#ffffff" : "#8aa096"; font.pixelSize: 14 }
                        MouseArea {
                            id: closeMa
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: (mouse) => {
                                mouse.accepted = true;
                                if (modelData.isBuiltin) root.closeBuiltin(modelData.builtinName);
                                else root.compositor.closeWindow(modelData.id);
                            }
                        }
                    }
                }

                // Subtle bottom-right split action (only when 2+ apps open)
                Text {
                    visible: root.combinedTasks.length >= 2
                    anchors.bottom: parent.bottom
                    anchors.right: parent.right
                    anchors.bottomMargin: 20
                    anchors.rightMargin: 28
                    text: "apply split ↗"
                    color: snapMa.containsMouse ? Theme.accent : "#5f7068"
                    font.family: Theme.fontMono
                    font.pixelSize: 12
                    MouseArea {
                        id: snapMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.commitRatioSplit()
                    }
                }

                MouseArea {
                    id: cardMa
                    anchors.fill: parent
                    z: 10
                    hoverEnabled: true
                    cursorShape: pressed ? Qt.ClosedHandCursor : Qt.PointingHandCursor
                    property real pressX: 0
                    property real pressY: 0
                    property bool moved: false
                    onEntered: {
                        if (!root.draggingCard && root.selectedIndex !== index) {
                            root.selectedIndex = index;
                            SoundEngine.play("tick");
                        }
                    }
                    onPressed: (mouse) => {
                        pressX = mouse.x;
                        pressY = mouse.y;
                        moved = false;
                    }
                    onPositionChanged: (mouse) => {
                        if (!pressed) return;
                        const dx = mouse.x - pressX;
                        const dy = mouse.y - pressY;
                        if (Math.abs(dx) > 10 || Math.abs(dy) > 10) moved = true;
                        if (dy > 28) {
                            root.draggingCard = true;
                            root.dragIdx = index;
                            root.dragTitle = modelData.title || "app";
                            root.dragAppId = modelData.appId || "app";
                            const globalY = mapToItem(root.contentItem, mouse.x, mouse.y).y;
                            root.overPinZone = globalY >= (root.height - 92);
                        } else if (Math.abs(dx) > Math.round(panoCard.width * 0.28)) {
                            const dir = dx > 0 ? 1 : -1;
                            const nextIdx = index + dir;
                            if (nextIdx >= 0 && nextIdx < root.combinedTasks.length) {
                                root.swapOrder(index, nextIdx);
                                pressX = mouse.x;
                            }
                        }
                    }
                    onReleased: {
                        if (root.draggingCard) {
                            if (root.overPinZone) {
                                SoundEngine.play("snap");
                                root.pinToDock(root.dragTitle, root.dragAppId);
                            }
                            root.draggingCard = false;
                            root.dragIdx = -1;
                            root.overPinZone = false;
                            return;
                        }
                        if (!moved) {
                            root.selectedIndex = index;
                            root.commit();
                        }
                    }
                }
            }
        }

        // Crisp bold viewport preview box drawn directly over what will land on screen in Scroll-Split mode!
        Item {
            id: viewportFrame
            visible: !root.quickAltTabMode && !root.draggingCard && root.combinedTasks.length >= 2
            x: 0; y: 96
            width: parent.width
            height: parent.height - 124
            z: 35
            readonly property var pairInfo: {
                const vis = [];
                for (let i = 0; i < root.combinedTasks.length; i++) {
                    const f = root.cardVisibleFraction(i);
                    if (f > 0.10) vis.push(f);
                }
                if (vis.length < 2) return { isSplit: false, leftFrac: 1.0 };
                return { isSplit: true, leftFrac: root.snapRatio(vis[0] / (vis[0] + vis[1])) };
            }
            // Bold outer screen border showing exact split region
            Rectangle {
                visible: viewportFrame.pairInfo.isSplit
                anchors.fill: parent
                anchors.leftMargin: 4
                anchors.rightMargin: 4
                color: "transparent"
                border.width: 3
                border.color: Theme.accent
            }
            // Bold vertical joining edge right at the snapped split ratio!
            Rectangle {
                visible: viewportFrame.pairInfo.isSplit
                x: Math.round(parent.width * viewportFrame.pairInfo.leftFrac) - 2
                y: 0
                width: 4
                height: parent.height
                color: Theme.accent
                Behavior on x { NumberAnimation { duration: 110; easing.type: Easing.OutCubic } }
            }
        }

        // Crisp 2px proportional split-ratio bar at the bottom (visually tracks magnetic detents!)
        Item {
            id: ratioBar
            visible: !root.draggingCard && root.combinedTasks.length >= 2
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            height: 3
            z: 50
            readonly property var pairInfo: {
                const vis = [];
                for (let i = 0; i < root.combinedTasks.length; i++) {
                    const f = root.cardVisibleFraction(i);
                    if (f > 0.10) vis.push(f);
                }
                if (vis.length < 2) return { isSplit: false, leftFrac: 1.0 };
                return { isSplit: true, leftFrac: root.snapRatio(vis[0] / (vis[0] + vis[1])) };
            }
            Rectangle {
                anchors.left: parent.left
                anchors.top: parent.top
                anchors.bottom: parent.bottom
                width: Math.round(parent.width * ratioBar.pairInfo.leftFrac)
                color: Theme.accent
                Behavior on width { NumberAnimation { duration: 120; easing.type: Easing.OutCubic } }
            }
            Rectangle {
                visible: ratioBar.pairInfo.isSplit
                anchors.left: parent.left
                anchors.leftMargin: Math.round(parent.width * ratioBar.pairInfo.leftFrac) + 2
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.bottom: parent.bottom
                color: "#384a42"
            }
        }

        // Bottom "pin to dock" drop zone (appears when dragging a Panorama card downward!)
        Rectangle {
            visible: root.draggingCard
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            height: 84
            color: root.overPinZone ? Theme.accent : "#ee0a1410"
            border.width: root.overPinZone ? 0 : 1
            border.color: Theme.accent
            z: 90

            Text {
                anchors.centerIn: parent
                text: root.overPinZone ? ("release to pin '" + root.dragTitle.toLowerCase() + "' to dock") : "↓  drag here to pin to dock"
                color: "#ffffff"
                font.family: Theme.fontDisplay
                font.pixelSize: 20
                font.weight: Font.Light
                font.letterSpacing: -0.5
            }
        }
    }
}
