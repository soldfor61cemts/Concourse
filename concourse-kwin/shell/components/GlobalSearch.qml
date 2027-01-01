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
    property bool exitUpToDeck: false
    property string initialQuery: ""
    property var compositor: null
    property var allDesktopApps: []
    property var indexedFiles: []
    property var usageHistory: ({})
    property var clipboardItems: []
    property int selectedIndex: 0
    readonly property string historyFile: (Quickshell.env("HOME") || "") + "/.config/concourse/search-history.json"

    signal dismissed()
    signal launchConcourse(string name)
    signal launchDesktop(var entry)
    signal openDeck()
    signal openFile(string path)

    property int _emptyScrollCount: 0
    property double _lastEmptyScrollMs: 0

    visible: open || fadeWrap.opacity > 0.01
    anchors { top: true; bottom: true; left: true; right: true }
    color: "transparent"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.exclusionMode: ExclusionMode.Ignore
    WlrLayershell.keyboardFocus: open ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

    onOpenChanged: {
        if (open) {
            exitUpToDeck = false;
            searchExitAnim.stop();
            searchTx.y = -48;
            fadeWrap.opacity = 0.0;
            searchEnterAnim.restart();
            searchInput.text = initialQuery || "";
            initialQuery = "";
            selectedIndex = 0;
            _emptyScrollCount = 0;
            focusTimer.restart();
            if (indexedFiles.length === 0) fileIndexProc.running = true;
            if (!historyLoadProc.running) historyLoadProc.running = true;
            if (!clipLoadProc.running) clipLoadProc.running = true;
        } else {
            searchEnterAnim.stop();
            searchExitYAnim.to = exitUpToDeck ? -220 : -24;
            searchExitAnim.restart();
        }
    }

    ParallelAnimation {
        id: searchEnterAnim
        NumberAnimation { target: searchTx; property: "y"; to: 0; duration: 240; easing.type: Easing.OutExpo }
        NumberAnimation { target: fadeWrap; property: "opacity"; to: 1.0; duration: 200; easing.type: Easing.OutCubic }
    }

    ParallelAnimation {
        id: searchExitAnim
        NumberAnimation { id: searchExitYAnim; target: searchTx; property: "y"; to: -24; duration: 230; easing.type: Easing.OutCubic }
        NumberAnimation { target: fadeWrap; property: "opacity"; to: 0.0; duration: 210; easing.type: Easing.OutCubic }
    }

    Process {
        id: clipLoadProc
        command: ["sh", "-c", "cat \"$HOME/.config/concourse/clipboard-history.json\" 2>/dev/null || echo '[]'"]
        stdout: SplitParser {
            splitMarker: ""
            onRead: (chunk) => {
                try {
                    const arr = JSON.parse(chunk);
                    if (Array.isArray(arr)) root.clipboardItems = arr.map(String);
                } catch (e) {}
            }
        }
    }

    Process {
        id: historyLoadProc
        command: ["sh", "-c", "cat \"$HOME/.config/concourse/search-history.json\" 2>/dev/null || echo '{}'"]
        stdout: SplitParser {
            splitMarker: ""
            onRead: (chunk) => {
                if (!chunk || chunk.trim().length === 0) return;
                try {
                    const parsed = JSON.parse(chunk);
                    if (parsed && typeof parsed === "object") root.usageHistory = parsed;
                } catch (e) {}
            }
        }
    }

    function recordAppUsage(kind, keyId, label) {
        const key = kind + ":" + String(keyId).toLowerCase();
        const next = Object.assign({}, root.usageHistory);
        const prev = next[key] || { kind: kind, id: String(keyId), name: String(label).toLowerCase(), count: 0, lastUsed: 0 };
        next[key] = {
            kind: kind,
            id: String(keyId),
            name: String(label).toLowerCase(),
            count: Number(prev.count || 0) + 1,
            lastUsed: Date.now()
        };
        root.usageHistory = next;
        Quickshell.execDetached([
            "python3", "-c",
            "import json,os,sys; p=sys.argv[1]; os.makedirs(os.path.dirname(p),exist_ok=True); open(p,'w').write(sys.argv[2])",
            root.historyFile,
            JSON.stringify(next)
        ]);
    }

    function usageScore(kind, keyId) {
        const entry = root.usageHistory[kind + ":" + String(keyId).toLowerCase()];
        if (!entry) return 0;
        const count = Number(entry.count || 0);
        const ageHours = Math.max(0, (Date.now() - Number(entry.lastUsed || 0)) / 3600000);
        const recency = Math.max(0, 24 - ageHours) * 1.5;
        return count * 10 + recency;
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

    // Safe unit conversion evaluator (e.g. "100 km to mi", "72 f to c", "512 mb to gb")
    function evalUnitConvert(raw) {
        const m = raw.trim().match(/^(-?\d+(?:\.\d+)?)\s*([a-zA-Z]+)\s+(?:to|in)\s+([a-zA-Z]+)$/i);
        if (!m) return null;
        const val = parseFloat(m[1]);
        const from = m[2].toLowerCase();
        const to = m[3].toLowerCase();
        const linear = {
            // Length -> meters
            mm: ["len", 0.001], cm: ["len", 0.01], m: ["len", 1], km: ["len", 1000],
            in: ["len", 0.0254], ft: ["len", 0.3048], yd: ["len", 0.9144], mi: ["len", 1609.344],
            // Mass -> grams
            mg: ["mass", 0.001], g: ["mass", 1], kg: ["mass", 1000], oz: ["mass", 28.349523125], lb: ["mass", 453.59237], lbs: ["mass", 453.59237],
            // Data -> bytes (base 1024)
            b: ["data", 1], kb: ["data", 1024], mb: ["data", 1048576], gb: ["data", 1073741824], tb: ["data", 1099511627776],
            // Time -> seconds
            s: ["time", 1], sec: ["time", 1], min: ["time", 60], h: ["time", 3600], hr: ["time", 3600], d: ["time", 86400], day: ["time", 86400]
        };
        let outVal = null;
        if ((from === "c" || from === "celsius") && (to === "f" || to === "fahrenheit")) outVal = val * 9 / 5 + 32;
        else if ((from === "f" || from === "fahrenheit") && (to === "c" || to === "celsius")) outVal = (val - 32) * 5 / 9;
        else if ((from === "c" || from === "celsius") && (to === "k" || to === "kelvin")) outVal = val + 273.15;
        else if ((from === "k" || from === "kelvin") && (to === "c" || to === "celsius")) outVal = val - 273.15;
        else if (linear[from] && linear[to] && linear[from][0] === linear[to][0]) {
            outVal = (val * linear[from][1]) / linear[to][1];
        }
        if (outVal === null || !isFinite(outVal)) return null;
        const formatted = Math.abs(outVal) >= 100 ? outVal.toFixed(2).replace(/\.00$/, "") : String(Math.round(outVal * 10000) / 10000);
        return formatted + " " + to;
    }

    // Quick shell commands (triggered via "> ..." or matching keyword)
    readonly property var quickCommands: [
        { id: "clip",       name: "> clip",       sub: "clipboard history",         action: "clip" },
        { id: "deck",       name: "> deck",       sub: "open start deck",           action: "deck" },
        { id: "panorama",   name: "> panorama",   sub: "multitasking & splits",     action: "panorama" },
        { id: "screenshot", name: "> screenshot", sub: "capture full screen",       action: "screenshot" },
        { id: "reload",     name: "> reload",     sub: "reload concourse shell",    action: "reload" },
        { id: "dark",       name: "> dark mode",  sub: "switch surface to dark",    action: "dark" },
        { id: "light",      name: "> light mode", sub: "switch surface to light",   action: "light" },
        { id: "glass",      name: "> glass",      sub: "toggle glass sheen",        action: "glass" },
        { id: "settings",   name: "> settings",   sub: "open control",              action: "control" }
    ]

    readonly property var results: {
        const q = searchInput.text.trim();
        const ql = q.toLowerCase();
        const out = [];

        const unit = evalUnitConvert(q);
        if (unit !== null) {
            out.push({ kind: "calc", name: "= " + unit, sub: "enter to copy  ·  unit convert", value: unit });
        }

        const calc = evalMath(q);
        if (calc !== null) {
            out.push({ kind: "calc", name: "= " + calc, sub: "enter to copy  ·  " + q, value: calc });
        }

        if (ql.indexOf(">") === 0) {
            const cq = ql.slice(1).trim();
            if (cq.indexOf("clip") === 0) {
                const filter = cq.slice(4).trim();
                for (let ci = 0; ci < clipboardItems.length && out.length < 10; ci++) {
                    const txt = clipboardItems[ci];
                    if (!filter || txt.toLowerCase().indexOf(filter) !== -1) {
                        const preview = txt.replace(/\s+/g, " ").slice(0, 56);
                        out.push({ kind: "clip", name: preview, sub: "enter to copy", value: txt });
                    }
                }
                if (out.length === 0) {
                    out.push({ kind: "calc", name: "clipboard history empty", sub: "copy text to record", value: "" });
                }
                return out;
            }
            for (let c = 0; c < quickCommands.length; c++) {
                const cmd = quickCommands[c];
                if (!cq || cmd.name.indexOf(cq) !== -1 || cmd.sub.indexOf(cq) !== -1) {
                    out.push({ kind: "cmd", name: cmd.name, sub: cmd.sub, action: cmd.action });
                }
            }
            return out.slice(0, 9);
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

        // When query is empty: surface recent / regularly used apps first (both Concourse & 3rd-party!)
        if (ql.length === 0) {
            const ranked = [];
            const seenKeys = {};
            const keys = Object.keys(root.usageHistory || {});
            for (let h = 0; h < keys.length; h++) {
                const rec = root.usageHistory[keys[h]];
                if (!rec || !rec.name) continue;
                const sc = root.usageScore(rec.kind, rec.id);
                if (rec.kind === "concourse") {
                    const hit = suite.find(s => s.id === rec.id);
                    if (hit) {
                        ranked.push({ score: sc, item: { kind: "concourse", id: hit.id, name: hit.name, sub: "recent · " + rec.count + "×" } });
                        seenKeys["concourse:" + hit.id] = true;
                    }
                } else if (rec.kind === "desktop" && allDesktopApps) {
                    const d = allDesktopApps.find(a => (a.name || "").toString().toLowerCase() === rec.id.toLowerCase());
                    if (d) {
                        ranked.push({ score: sc, item: { kind: "desktop", entry: d, name: d.name.toLowerCase(), sub: "recent · " + rec.count + "×" } });
                        seenKeys["desktop:" + rec.id.toLowerCase()] = true;
                    }
                }
            }
            ranked.sort((a, b) => b.score - a.score);
            for (let r = 0; r < ranked.length && out.length < 6; r++) out.push(ranked[r].item);
            for (let i = 0; i < suite.length && out.length < 6; i++) {
                const a = suite[i];
                if (!seenKeys["concourse:" + a.id]) {
                    out.push({ kind: "concourse", id: a.id, name: a.name, sub: a.sub });
                }
            }
            return out.slice(0, 6);
        }

        const appMatches = [];
        for (let i = 0; i < suite.length; i++) {
            const a = suite[i];
            if (a.name.indexOf(ql) === 0 || a.name.indexOf(ql) >= 0 || a.sub.indexOf(ql) >= 0) {
                const prefixBonus = a.name.indexOf(ql) === 0 ? 100 : 40;
                appMatches.push({ score: prefixBonus + root.usageScore("concourse", a.id), item: { kind: "concourse", id: a.id, name: a.name, sub: a.sub } });
            }
        }

        if (allDesktopApps) {
            for (let j = 0; j < allDesktopApps.length; j++) {
                const d = allDesktopApps[j];
                const nm = (d.name || "").toString();
                const nl = nm.toLowerCase();
                if (nl.indexOf(ql) !== -1) {
                    const prefixBonus = nl.indexOf(ql) === 0 ? 90 : 30;
                    appMatches.push({ score: prefixBonus + root.usageScore("desktop", nm), item: { kind: "desktop", entry: d, name: nl, sub: "app" } });
                }
            }
        }
        appMatches.sort((a, b) => b.score - a.score);
        for (let m = 0; m < appMatches.length && out.length < 10; m++) out.push(appMatches[m].item);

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

        // Also match quick commands gently when typing words like "screenshot", "reload", "dark"
        if (ql.length >= 3) {
            for (let c = 0; c < quickCommands.length; c++) {
                const cmd = quickCommands[c];
                if (cmd.id.indexOf(ql) === 0 || cmd.sub.indexOf(ql) !== -1) {
                    out.push({ kind: "cmd", name: cmd.name, sub: cmd.sub, action: cmd.action });
                }
            }
        }

        // Web search fallback when user typed a real query
        if (ql.length >= 2 && calc === null && unit === null) {
            out.push({ kind: "web", name: "search web: " + q, sub: "duckduckgo", query: q });
        }

        return ql.length === 0 ? out.slice(0, 6) : out.slice(0, 9);
    }

    readonly property string autofillTail: {
        const q = searchInput.text.trim().toLowerCase();
        if (!q || results.length === 0 || results[0].kind === "calc" || results[0].kind === "cmd" || results[0].kind === "web") return "";
        const top = results[0].name;
        return top.indexOf(q) === 0 ? top.slice(q.length) : "";
    }

    function runItem(item) {
        if (!item) return;
        if (item.kind === "calc" || item.kind === "clip") {
            if (item.value) {
                SoundEngine.play("snap");
                Quickshell.execDetached(["wl-copy", item.value]);
            }
        } else if (item.kind === "cmd") {
            SoundEngine.play("press");
            if (item.action === "clip") {
                searchInput.text = "> clip ";
                selectedIndex = 0;
                return;
            }
            const shellDir = Quickshell.env("CONCOURSE_SHELL") || "";
            if (item.action === "deck") Quickshell.execDetached(["quickshell", "-p", shellDir, "ipc", "call", "metro", "toggleDeck"]);
            else if (item.action === "panorama") Quickshell.execDetached(["quickshell", "-p", shellDir, "ipc", "call", "metro", "toggleTasks"]);
            else if (item.action === "screenshot") Quickshell.execDetached(["bash", shellDir + "/../bin/screenshot.sh"]);
            else if (item.action === "reload") Quickshell.execDetached(["pkill", "-x", "quickshell"]);
            else if (item.action === "dark" || item.action === "light" || item.action === "glass") {
                if (item.action === "dark") Theme.themeMode = "dark";
                else if (item.action === "light") Theme.themeMode = "light";
                else Theme.glassMode = !Theme.glassMode;
                Quickshell.execDetached([
                    "python3", "-c",
                    "import json,os,sys; p=os.path.expanduser('~/.config/concourse/settings.json'); os.makedirs(os.path.dirname(p),exist_ok=True); d=json.loads(open(p).read()) if os.path.exists(p) else {}; d[sys.argv[1]]=json.loads(sys.argv[2]); open(p,'w').write(json.dumps(d,indent=2))",
                    item.action === "glass" ? "glass_mode" : "theme_mode",
                    item.action === "glass" ? JSON.stringify(Theme.glassMode) : JSON.stringify(Theme.themeMode)
                ]);
            }
            else if (item.action === "control") launchConcourse("control");
        } else if (item.kind === "web") {
            SoundEngine.play("press");
            Quickshell.execDetached(["xdg-open", "https://duckduckgo.com/?q=" + encodeURIComponent(item.query)]);
        } else if (item.kind === "concourse") {
            launchConcourse(item.id);
        } else if (item.kind === "desktop" && compositor) {
            launchDesktop(item.entry);
        } else if (item.kind === "file") {
            openFile(item.path);
        }
        dismissed();
    }

    Item {
        id: fadeWrap
        anchors.fill: parent
        opacity: 0.0
        transform: Translate {
            id: searchTx
            y: 0
        }

        // Graduated frosted backdrop: strongest directly behind Search column,
        // progressively softer toward outer edges (true Wayland variable blur isn't exposed in QS 0.2.1)
        Rectangle {
            anchors.fill: parent
            gradient: Gradient {
                orientation: Gradient.Horizontal
                GradientStop { position: 0.0; color: Theme.isDark ? (Theme.isPrism ? "#f50b101b" : "#f5000000") : "#f5f4f4f4" }
                GradientStop { position: 0.45; color: Theme.isDark ? (Theme.isPrism ? "#e00b101b" : "#e0000000") : "#e0f4f4f4" }
                GradientStop { position: 1.0; color: Theme.isDark ? (Theme.isPrism ? "#a20b101b" : "#9e000000") : "#9ef4f4f4" }
            }
            MouseArea { anchors.fill: parent; onClicked: root.dismissed() }
        }
        Rectangle {
            anchors.fill: parent
            gradient: Gradient {
                orientation: Gradient.Vertical
                GradientStop { position: 0.0; color: Theme.isDark ? "#70000000" : "#70ffffff" }
                GradientStop { position: 0.55; color: Theme.isDark ? "#20000000" : "#20ffffff" }
                GradientStop { position: 1.0; color: Theme.isDark ? "#00000000" : "#00ffffff" }
            }
        }

        // Double scroll with empty search input -> bring up Deck!
        // Single scroll up closes back to app underneath.
        MouseArea {
            anchors.fill: parent
            acceptedButtons: Qt.NoButton
            z: 50
            onWheel: (wheel) => {
                const now = Date.now();
                if (searchInput.text.trim().length === 0) {
                    if (now - root._lastEmptyScrollMs < 700) {
                        root._emptyScrollCount += 1;
                    } else {
                        root._emptyScrollCount = 1;
                    }
                    root._lastEmptyScrollMs = now;
                    if (root._emptyScrollCount >= 2) {
                        root._emptyScrollCount = 0;
                        root.exitUpToDeck = true;
                        SoundEngine.play("plane");
                        root.openDeck();
                        wheel.accepted = true;
                        return;
                    }
                } else {
                    root._emptyScrollCount = 0;
                    if (wheel.angleDelta.y > 0) {
                        SoundEngine.play("toggle");
                        root.dismissed();
                    }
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
                    font.pixelSize: 12
                }
                Rectangle {
                    width: 34; height: 30; color: "transparent"; border.width: 1; border.color: Theme.borderStrong
                    Text { anchors.centerIn: parent; text: "×"; color: Theme.fg; font.pixelSize: 14 }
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
                        font.pixelSize: 20
                        font.weight: Font.Light
                    }

                    TextInput {
                        id: searchInput
                        anchors.fill: parent
                        verticalAlignment: TextInput.AlignVCenter
                        color: Theme.fg
                        font.family: Theme.fontDisplay
                        font.pixelSize: 20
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
                            text: "apps, files, 24*7, 100 km to mi, or > commands..."
                            color: Theme.fgDim
                            font.family: Theme.fontDisplay
                            font.pixelSize: 14
                            font.weight: Font.ExtraLight
                            anchors.verticalCenter: parent.verticalCenter
                        }
                    }
                }
            }

            // Clean result rows with left accent bar + white text on selection
            Column {
                width: parent.width
                spacing: 4
                Repeater {
                    model: root.results
                    delegate: Rectangle {
                        readonly property bool isSel: index === root.selectedIndex || rMa.containsMouse
                        width: parent.width
                        height: 44
                        color: isSel ? (Theme.isPrism ? "#1e2e4d" : (Theme.isDark ? "#1e1e1e" : "#e2e2e2")) : "transparent"
                        border.width: (isSel && Theme.isPrism) ? 1 : 0
                        border.color: "#38ffffff"

                        Rectangle {
                            visible: isSel
                            anchors.left: parent.left
                            anchors.top: parent.top
                            anchors.bottom: parent.bottom
                            width: 3
                            color: Theme.accent
                        }

                        Row {
                            anchors.verticalCenter: parent.verticalCenter
                            anchors.left: parent.left
                            anchors.leftMargin: 14
                            anchors.right: parent.right
                            anchors.rightMargin: 12
                            spacing: 12
                            Text {
                                text: modelData.name + (modelData.kind === "calc" ? "" : "  ↗")
                                color: isSel ? "#ffffff" : Theme.fg
                                font.family: Theme.fontDisplay
                                font.pixelSize: modelData.kind === "calc" ? 28 : 20
                                font.weight: isSel ? Font.Normal : Font.Light
                            }
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: modelData.sub
                                color: isSel ? "#cccccc" : Theme.fgDim
                                font.family: Theme.fontMono
                                font.pixelSize: 12
                                elide: Text.ElideRight
                            }
                        }

                        MouseArea {
                            id: rMa
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onEntered: root.selectedIndex = index
                            onClicked: root.runItem(modelData)
                        }
                    }
                }
            }
        }
    }
}
