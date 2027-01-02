import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Services.SystemTray
import Quickshell.Services.Mpris
import Quickshell.Services.Pipewire
import Quickshell.Services.UPower
import "."

/*
 * Taskbar.qml — Metro bottom taskbar + flyouts + toasts + vertical OSD.
 *
 * Adapted from metro-shell.html reference with user refinements:
 * - Hidden in Deck/Dock (viewMode === "deck"); pullable from bottom edge
 *   hover OR Meta+B whenever inside apps or desktop.
 * - Full app names (no 2-letter abbreviations, no icon boxes) with pin/unpin.
 * - 3 Metro flyouts: apps (left), control quick settings (right), calendar &
 *   notifications (right).
 * - Live hardware bindings: wpctl (output volume/mute), nmcli (wifi/airplane),
 *   bluetoothctl (bluetooth), tuned-adm (battery saver), BAT0 (battery),
 *   nvidia_0 backlight + dim overlay (brightness), warm tint (night light).
 */
Item {
    id: root

    property var compositor: null
    property bool isDeckView: false
    property var notifications: []
    property var allDesktopApps: []
    property bool forceOpen: false

    signal launchConcourse(string name)
    signal launchDesktop(var entry)
    signal openDeck()
    signal showDesktop()
    signal dismissNotification(int idx)
    signal clearNotifications()

    // Live hardware/system state
    property int volumePct: 60
    property bool muted: false
    property int brightnessPct: 90
    property bool airplaneMode: false
    property bool wifiOn: true
    property bool btOn: true
    property bool nightLightOn: false
    property bool dndOn: false
    property bool batterySaverOn: false
    property bool hasBattery: true
    property int batteryPct: 100
    property bool charging: false
    property bool onAcPower: false
    property bool _sysInitDone: false
    property bool _warnedLow: false
    property bool _warnedCrit: false
    property var _preAirplane: ({ wifi: true, bt: true })
    property var appAudioStreams: []

    // Pinned full app names (persisted in ~/.config/concourse/taskbar-pins.json)
    property var pinnedNames: ["tunnel", "index", "control"]
    readonly property string pinsFile: (Quickshell.env("HOME") || "") + "/.config/concourse/taskbar-pins.json"

    // Flyout state: "" | "tasks" | "quick" | "center"
    property string activePanel: ""
    property var ctxItem: null
    property real ctxX: 0
    property bool edgeHovered: false
    property bool barHovered: false
    readonly property bool revealed: !isDeckView && (forceOpen || edgeHovered || barHovered || activePanel !== "")

    // OSD state
    property bool osdVisible: false
    property string osdIcon: ""
    property int osdValue: 0
    property string osdFlag: ""

    // Active toast popups
    property var activeToasts: []

    readonly property var suiteApps: [
        { id: "tunnel",   name: "tunnel",   desc: "terminal",       isBuiltin: true },
        { id: "index",    name: "index",    desc: "file manager",   isBuiltin: true },
        { id: "manifest", name: "manifest", desc: "text editor",    isBuiltin: true },
        { id: "lens",     name: "lens",     desc: "photo viewer",   isBuiltin: true },
        { id: "pulse",    name: "pulse",    desc: "music player",   isBuiltin: true },
        { id: "chronos",  name: "chronos",  desc: "clock & alarms", isBuiltin: true },
        { id: "control",  name: "control",  desc: "settings",       isBuiltin: true }
    ]

    function toggleBar() {
        if (isDeckView) return;
        forceOpen = !forceOpen;
        if (!forceOpen) activePanel = "";
        SoundEngine.play("toggle");
    }

    function togglePanel(id) {
        if (isDeckView) return;
        if (activePanel === id) {
            activePanel = "";
            SoundEngine.play("toggle");
        } else {
            activePanel = id;
            forceOpen = true;
            SoundEngine.play("tick");
            if (id === "quick") { refreshSystemState(); refreshAppStreams(); }
            if (id === "tasks") tasksFocusTimer.restart();
        }
    }

    function closeAll() {
        activePanel = "";
        forceOpen = false;
    }

    function showToast(title, body) {
        if (dndOn) return;
        const id = Date.now() + Math.floor(Math.random() * 999);
        const list = [{ id: id, title: String(title || "concourse"), body: String(body || "") }].concat(activeToasts).slice(0, 4);
        activeToasts = list;
    }

    function removeToast(id) {
        activeToasts = activeToasts.filter(t => t.id !== id);
    }

    function showOsd(icon, val, flagText) {
        osdIcon = icon;
        osdValue = Math.max(0, Math.min(100, val));
        osdFlag = flagText || "";
        osdVisible = true;
        osdHideTimer.restart();
    }

    property int flyoutKbIdx: -1
    property int quickKbIdx: -1
    property int centerKbIdx: -1
    readonly property var flyoutFlatList: flyoutAppList.pinned.concat(flyoutAppList.running).concat(flyoutAppList.other)
    readonly property var quickToggleKeys: ["air", "wifi", "bt", "night", "dnd", "saver"]

    onActivePanelChanged: {
        flyoutKbIdx = -1;
        quickKbIdx = activePanel === "quick" ? 0 : -1;
        centerKbIdx = (activePanel === "center" && notifications.length > 0) ? 0 : -1;
        if (activePanel !== "") {
            flyoutKbScope.forceActiveFocus();
        }
    }

    function activateFlyoutItem(item) {
        if (!item) return;
        if (item.entry) {
            root.activePanel = "";
            root.launchDesktop(item.entry);
        } else {
            root.activateApp(item.name, item.winId, false, true);
        }
    }

    Timer {
        id: osdHideTimer
        interval: 1600
        repeat: false
        onTriggered: root.osdVisible = false
    }

    Timer {
        id: tasksFocusTimer
        interval: 40
        repeat: false
        onTriggered: taskFilterInput.forceActiveFocus()
    }

    Timer {
        id: hideGraceTimer
        interval: 650
        repeat: false
        onTriggered: {
            if (!root.barHovered && !root.edgeHovered && root.activePanel === "") {
                root.forceOpen = false;
            }
        }
    }

    onIsDeckViewChanged: {
        if (isDeckView) {
            activePanel = "";
            forceOpen = false;
            edgeHovered = false;
            barHovered = false;
        }
    }

    // ── Pin persistence ───────────────────────────────────────────────────────
    function savePins() {
        Quickshell.execDetached([
            "python3", "-c",
            "import json,os,sys; p=sys.argv[1]; os.makedirs(os.path.dirname(p),exist_ok=True); open(p,'w').write(sys.argv[2])",
            root.pinsFile,
            JSON.stringify(root.pinnedNames)
        ]);
    }

    function isPinned(name) {
        const key = String(name || "").toLowerCase();
        return pinnedNames.some(p => String(p).toLowerCase() === key);
    }

    function togglePin(name) {
        const key = String(name || "").toLowerCase().trim();
        if (!key) return;
        if (isPinned(key)) {
            pinnedNames = pinnedNames.filter(p => String(p).toLowerCase() !== key);
        } else {
            pinnedNames = pinnedNames.concat([key]);
        }
        savePins();
        SoundEngine.play("snap");
    }

    Process {
        id: loadPinsProc
        command: ["sh", "-c", "cat \"$HOME/.config/concourse/taskbar-pins.json\" 2>/dev/null || true"]
        stdout: SplitParser {
            splitMarker: ""
            onRead: (chunk) => {
                if (!chunk || chunk.trim().length === 0) return;
                try {
                    const arr = JSON.parse(chunk);
                    if (Array.isArray(arr)) root.pinnedNames = arr.map(s => String(s).toLowerCase());
                } catch (e) {}
            }
        }
    }

    // ── System state & hardware actions ───────────────────────────────────────
    function refreshSystemState() {
        if (!sysPollProc.running) sysPollProc.running = true;
    }

    function refreshAppStreams() {
        if (!streamsProc.running) streamsProc.running = true;
    }

    function setStreamVolume(streamId, pct) {
        const v = Math.max(0, Math.min(100, Math.round(pct)));
        appAudioStreams = appAudioStreams.map(s => String(s.id) === String(streamId) ? Object.assign({}, s, { vol: v, muted: false }) : s);
        Quickshell.execDetached(["pactl", "set-sink-input-mute", String(streamId), "0"]);
        Quickshell.execDetached(["pactl", "set-sink-input-volume", String(streamId), v + "%"]);
    }

    function toggleStreamMute(streamId) {
        SoundEngine.play("toggle");
        appAudioStreams = appAudioStreams.map(s => String(s.id) === String(streamId) ? Object.assign({}, s, { muted: !s.muted }) : s);
        Quickshell.execDetached(["pactl", "set-sink-input-mute", String(streamId), "toggle"]);
    }

    Process {
        id: streamsProc
        command: [
            "python3", "-c",
            "import json,re,subprocess\n" +
            "try:\n" +
            "    out=subprocess.check_output(['pactl','list','sink-inputs'],text=True,stderr=subprocess.DEVNULL,timeout=2)\n" +
            "except Exception:\n" +
            "    print('[]'); raise SystemExit\n" +
            "res=[]; cur=None\n" +
            "for ln in out.splitlines():\n" +
            "    m=re.match(r'^Sink Input #(\\d+)',ln)\n" +
            "    if m:\n" +
            "        if cur: res.append(cur)\n" +
            "        cur={'id':m.group(1),'app':'audio','vol':100,'muted':False}\n" +
            "    elif cur is not None:\n" +
            "        s=ln.strip()\n" +
            "        if s.startswith('Mute:'): cur['muted']='yes' in s.lower()\n" +
            "        elif s.startswith('Volume:'):\n" +
            "            vm=re.search(r'(\\d+)%',s)\n" +
            "            if vm: cur['vol']=int(vm.group(1))\n" +
            "        elif 'application.name =' in s:\n" +
            "            cur['app']=s.split('=',1)[1].strip().strip('\"').lower()\n" +
            "if cur: res.append(cur)\n" +
            "print(json.dumps(res))"
        ]
        stdout: SplitParser {
            splitMarker: ""
            onRead: (chunk) => {
                try {
                    const arr = JSON.parse(chunk);
                    if (Array.isArray(arr)) root.appAudioStreams = arr;
                } catch (e) {}
            }
        }
    }

    property int _pendingVol: -1
    property int _pendingBri: -1

    Timer {
        id: volApplyTimer
        interval: 65
        repeat: false
        onTriggered: {
            if (root._pendingVol >= 0) {
                const v = root._pendingVol;
                root._pendingVol = -1;
                Quickshell.execDetached(["wpctl", "set-mute", "@DEFAULT_AUDIO_SINK@", "0"]);
                Quickshell.execDetached(["wpctl", "set-volume", "@DEFAULT_AUDIO_SINK@", (v / 100).toFixed(2)]);
            }
        }
    }

    Timer {
        id: briApplyTimer
        interval: 65
        repeat: false
        onTriggered: {
            if (root._pendingBri >= 0) {
                const b = root._pendingBri;
                root._pendingBri = -1;
                Quickshell.execDetached([
                    "sh", "-c",
                    "if command -v brightnessctl >/dev/null 2>&1; then brightnessctl set " + b + "% >/dev/null 2>&1; " +
                    "elif [ -w /sys/class/backlight/nvidia_0/brightness ]; then " +
                    "  mx=$(cat /sys/class/backlight/nvidia_0/max_brightness); echo $(( mx * " + b + " / 100 )) > /sys/class/backlight/nvidia_0/brightness; " +
                    "fi"
                ]);
            }
        }
    }

    function setVolume(pct, quiet) {
        const v = Math.max(0, Math.min(100, Math.round(pct)));
        volumePct = v;
        muted = false;
        _pendingVol = v;
        if (!quiet) SoundEngine.play("volume-tick");
        if (quiet) {
            if (!volApplyTimer.running) volApplyTimer.start();
        } else {
            volApplyTimer.stop();
            _pendingVol = -1;
            Quickshell.execDetached(["wpctl", "set-mute", "@DEFAULT_AUDIO_SINK@", "0"]);
            Quickshell.execDetached(["wpctl", "set-volume", "@DEFAULT_AUDIO_SINK@", (v / 100).toFixed(2)]);
        }
        showOsd(v === 0 ? "mute" : "vol", Math.min(100, v), "");
    }

    function toggleMute() {
        muted = !muted;
        SoundEngine.play("toggle");
        Quickshell.execDetached(["wpctl", "set-mute", "@DEFAULT_AUDIO_SINK@", muted ? "1" : "0"]);
        showOsd(muted ? "mute" : "vol", muted ? 0 : Math.min(100, volumePct), "");
    }

    function setBrightness(pct, quiet) {
        const b = Math.max(10, Math.min(100, Math.round(pct)));
        brightnessPct = b;
        _pendingBri = b;
        if (!quiet) SoundEngine.play("brightness-tick");
        if (quiet) {
            if (!briApplyTimer.running) briApplyTimer.start();
        } else {
            briApplyTimer.stop();
            _pendingBri = -1;
            Quickshell.execDetached([
                "sh", "-c",
                "if command -v brightnessctl >/dev/null 2>&1; then brightnessctl set " + b + "% >/dev/null 2>&1; " +
                "elif [ -w /sys/class/backlight/nvidia_0/brightness ]; then " +
                "  mx=$(cat /sys/class/backlight/nvidia_0/max_brightness); echo $(( mx * " + b + " / 100 )) > /sys/class/backlight/nvidia_0/brightness; " +
                "fi"
            ]);
        }
        showOsd("sun", b, "");
    }

    property bool _wifiTarget: false
    property bool _btTarget: false
    property string _wifiErr: ""
    property string _btErr: ""

    Process {
        id: wifiToggleProc
        stderr: SplitParser {
            splitMarker: ""
            onRead: (chunk) => { root._wifiErr = (chunk || "").trim(); }
        }
        onExited: (exitCode) => {
            if (exitCode !== 0) {
                root.wifiOn = !root._wifiTarget;
                SoundEngine.play("error");
                root.showToast("wi-fi toggle failed", root._wifiErr || ("exit code " + exitCode));
            } else if (root._wifiTarget) {
                root.airplaneMode = false;
                SoundEngine.play("wifi-connected");
            }
            root._wifiErr = "";
        }
    }

    Process {
        id: btToggleProc
        stderr: SplitParser {
            splitMarker: ""
            onRead: (chunk) => { root._btErr = (chunk || "").trim(); }
        }
        onExited: (exitCode) => {
            if (exitCode !== 0) {
                root.btOn = !root._btTarget;
                SoundEngine.play("error");
                root.showToast("bluetooth toggle failed", root._btErr || ("exit code " + exitCode));
            } else {
                if (root._btTarget) root.airplaneMode = false;
                SoundEngine.play(root._btTarget ? "device-connect" : "device-disconnect");
            }
            root._btErr = "";
        }
    }

    function toggleQuick(key) {
        if (key === "air") {
            airplaneMode = !airplaneMode;
            if (airplaneMode) {
                _preAirplane = { wifi: wifiOn, bt: btOn };
                wifiOn = false;
                btOn = false;
                SoundEngine.play("airplane-on");
                Quickshell.execDetached(["sh", "-c", "nmcli radio all off 2>/dev/null; bluetoothctl power off >/dev/null 2>&1 || true"]);
                showOsd("air", 0, "airplane mode on");
            } else {
                wifiOn = _preAirplane.wifi;
                btOn = _preAirplane.bt;
                SoundEngine.play("airplane-off");
                Quickshell.execDetached([
                    "sh", "-c",
                    (wifiOn ? "nmcli radio wifi on 2>/dev/null; " : "") +
                    (btOn ? "bluetoothctl power on >/dev/null 2>&1 || true" : "")
                ]);
                showOsd("air", 0, "airplane mode off");
            }
        } else if (key === "wifi") {
            if (wifiToggleProc.running) return;
            _wifiTarget = !wifiOn;
            wifiOn = _wifiTarget;
            _wifiErr = "";
            wifiToggleProc.command = ["nmcli", "radio", "wifi", _wifiTarget ? "on" : "off"];
            wifiToggleProc.running = true;
        } else if (key === "bt") {
            if (btToggleProc.running) return;
            _btTarget = !btOn;
            btOn = _btTarget;
            _btErr = "";
            btToggleProc.command = ["bluetoothctl", "power", _btTarget ? "on" : "off"];
            btToggleProc.running = true;
        } else if (key === "night") {
            nightLightOn = !nightLightOn;
        } else if (key === "dnd") {
            dndOn = !dndOn;
        } else if (key === "saver") {
            batterySaverOn = !batterySaverOn;
            Quickshell.execDetached([
                "sh", "-c",
                "if command -v tuned-adm >/dev/null 2>&1; then tuned-adm profile " + (batterySaverOn ? "powersave" : "balanced") + " >/dev/null 2>&1; " +
                "elif command -v powerprofilesctl >/dev/null 2>&1; then powerprofilesctl set " + (batterySaverOn ? "power-saver" : "balanced") + " >/dev/null 2>&1; fi"
            ]);
        }
    }

    property int micPct: 80
    property bool micMuted: false
    property int _pendingMic: -1

    Timer {
        id: micApplyTimer
        interval: 65
        repeat: false
        onTriggered: {
            if (root._pendingMic >= 0) {
                Quickshell.execDetached(["wpctl", "set-volume", "@DEFAULT_AUDIO_SOURCE@", (root._pendingMic / 100).toFixed(2)]);
                root._pendingMic = -1;
            }
        }
    }

    function setMicVolume(pct, quiet) {
        const clamped = Math.max(0, Math.min(100, Math.round(pct)));
        micPct = clamped;
        _pendingMic = clamped;
        if (quiet) {
            if (!micApplyTimer.running) micApplyTimer.start();
        } else {
            micApplyTimer.stop();
            Quickshell.execDetached(["wpctl", "set-volume", "@DEFAULT_AUDIO_SOURCE@", (clamped / 100).toFixed(2)]);
            _pendingMic = -1;
            SoundEngine.play("tick");
        }
    }

    function toggleMicMute() {
        micMuted = !micMuted;
        Quickshell.execDetached(["wpctl", "set-mute", "@DEFAULT_AUDIO_SOURCE@", "toggle"]);
        SoundEngine.play("tick");
    }

    // Native PipeWire master volume, mic & mute tracking (event-driven, zero polling!)
    PwObjectTracker {
        objects: {
            const list = [];
            if (Pipewire.defaultAudioSink) list.push(Pipewire.defaultAudioSink);
            if (Pipewire.defaultAudioSource) list.push(Pipewire.defaultAudioSource);
            return list;
        }
    }
    function _syncPipewire() {
        const sink = Pipewire.defaultAudioSink;
        if (sink && sink.audio) {
            if (!volApplyTimer.running && typeof sink.audio.volume === "number" && !isNaN(sink.audio.volume)) {
                root.volumePct = Math.max(0, Math.min(100, Math.round(sink.audio.volume * 100)));
            }
            if (typeof sink.audio.muted === "boolean") {
                root.muted = sink.audio.muted;
            }
        }
        const src = Pipewire.defaultAudioSource;
        if (src && src.audio) {
            if (!micApplyTimer.running && typeof src.audio.volume === "number" && !isNaN(src.audio.volume)) {
                root.micPct = Math.max(0, Math.min(100, Math.round(src.audio.volume * 100)));
            }
            if (typeof src.audio.muted === "boolean") {
                root.micMuted = src.audio.muted;
            }
        }
    }
    Connections {
        target: Pipewire
        function onDefaultAudioSinkChanged() { root._syncPipewire(); }
        function onDefaultAudioSourceChanged() { root._syncPipewire(); }
    }
    Connections {
        target: (Pipewire.defaultAudioSink && Pipewire.defaultAudioSink.audio) ? Pipewire.defaultAudioSink.audio : null
        function onVolumesChanged() { root._syncPipewire(); }
        function onMutedChanged() { root._syncPipewire(); }
    }
    Connections {
        target: (Pipewire.defaultAudioSource && Pipewire.defaultAudioSource.audio) ? Pipewire.defaultAudioSource.audio : null
        function onVolumesChanged() { root._syncPipewire(); }
        function onMutedChanged() { root._syncPipewire(); }
    }

    // Native UPower battery & AC tracking (event-driven, zero polling!)
    function _syncUPower() {
        const dev = UPower.displayDevice;
        const present = Boolean(dev && dev.isPresent && dev.isLaptopBattery);
        root.hasBattery = present;
        const plugged = !UPower.onBattery;
        const isChg = present && dev.state === UPowerDeviceState.Charging;
        if (root._sysInitDone && present && plugged !== root.onAcPower) {
            SoundEngine.play(plugged ? "charger-in" : "charger-out");
            root.showToast("power", plugged ? "charger connected" : "running on battery");
        }
        root.onAcPower = plugged;
        root.charging = isChg;
        if (present && typeof dev.percentage === "number" && !isNaN(dev.percentage)) {
            const pct = Math.max(0, Math.min(100, Math.round(dev.percentage * 100)));
            root.batteryPct = pct;
            if (root._sysInitDone && !plugged && !isChg) {
                if (pct <= 10 && !root._warnedCrit) {
                    root._warnedCrit = true;
                    SoundEngine.play("battery-critical");
                    root.showToast("battery critical", pct + "% remaining — plug in now");
                } else if (pct <= 20 && !root._warnedLow) {
                    root._warnedLow = true;
                    SoundEngine.play("battery-low");
                    root.showToast("battery low", pct + "% remaining");
                }
            }
            if (pct > 22) { root._warnedLow = false; root._warnedCrit = false; }
        }
        root._sysInitDone = true;
    }
    Connections {
        target: UPower
        function onOnBatteryChanged() { root._syncUPower(); }
    }
    Connections {
        target: UPower.displayDevice
        function onPercentageChanged() { root._syncUPower(); }
        function onStateChanged() { root._syncUPower(); }
        function onIsPresentChanged() { root._syncUPower(); }
    }

    // Slow lightweight poll strictly for radios & power profile (no native Quickshell service)
    Process {
        id: sysPollProc
        command: [
            "sh", "-c",
            "echo WIFI=$(nmcli radio wifi 2>/dev/null); " +
            "echo BT=$(bluetoothctl show 2>/dev/null | grep -m1 'Powered:' | awk '{print $2}'); " +
            "echo PROF=$(if command -v tuned-adm >/dev/null 2>&1; then tuned-adm active 2>/dev/null | sed 's/.*: //'; elif command -v powerprofilesctl >/dev/null 2>&1; then powerprofilesctl get 2>/dev/null; fi)"
        ]
        stdout: SplitParser {
            splitMarker: ""
            onRead: (chunk) => {
                const lines = chunk.split(/\r?\n/);
                for (let i = 0; i < lines.length; i++) {
                    const ln = lines[i].trim();
                    if (ln.indexOf("WIFI=") === 0) {
                        root.wifiOn = ln.slice(5).trim() === "enabled";
                    } else if (ln.indexOf("BT=") === 0) {
                        root.btOn = ln.slice(3).trim() === "yes";
                    } else if (ln.indexOf("PROF=") === 0) {
                        const pv = ln.slice(5).trim().toLowerCase();
                        root.batterySaverOn = (pv.indexOf("powersave") !== -1 || pv.indexOf("power-saver") !== -1);
                    }
                }
            }
        }
    }

    Timer {
        interval: 15000
        running: true
        repeat: true
        triggeredOnStart: true
        onTriggered: root.refreshSystemState()
    }

    Component.onCompleted: {
        loadPinsProc.running = true;
        _syncPipewire();
        _syncUPower();
        refreshSystemState();
        updateClock();
    }

    // ── Live clock & calendar ─────────────────────────────────────────────────
    property string timeStr: "00:00"
    property string dateStr: ""
    property string monthStr: ""
    property int todayDay: 1
    property var calendarCells: []

    function updateClock() {
        const d = new Date();
        const hh = String(d.getHours()).padStart(2, "0");
        const mm = String(d.getMinutes()).padStart(2, "0");
        timeStr = hh + ":" + mm;
        const days = ["sun", "mon", "tue", "wed", "thu", "fri", "sat"];
        const months = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"];
        const fullMonths = ["january", "february", "march", "april", "may", "june", "july", "august", "september", "october", "november", "december"];
        dateStr = days[d.getDay()] + " " + d.getDate() + " " + months[d.getMonth()];
        monthStr = fullMonths[d.getMonth()] + " " + d.getFullYear();
        todayDay = d.getDate();

        const first = (new Date(d.getFullYear(), d.getMonth(), 1).getDay() + 6) % 7;
        const totalDays = new Date(d.getFullYear(), d.getMonth() + 1, 0).getDate();
        const cells = [];
        for (let i = 0; i < first; i++) cells.push({ label: "", isToday: false });
        for (let day = 1; day <= totalDays; day++) cells.push({ label: String(day), isToday: day === todayDay });
        calendarCells = cells;
    }

    Timer {
        interval: 10000
        running: true
        repeat: true
        onTriggered: root.updateClock()
    }

    // ── Clean app display-name helper & live taskbar model ────────────────────
    function cleanWinName(w) {
        const rawId = String(w.appId || "").replace(/^concourse-/i, "").trim();
        const rawLow = rawId.toLowerCase();
        // 1) Look up real human display name from DesktopEntries (e.g. org.mozilla.firefox -> firefox)
        if (allDesktopApps && rawLow && rawLow !== "app") {
            for (let i = 0; i < allDesktopApps.length; i++) {
                const d = allDesktopApps[i];
                const did = String(d.id || "").replace(/\.desktop$/i, "").toLowerCase();
                const dname = String(d.name || "").trim();
                const dtail = did.split(".").pop();
                if (did === rawLow || dtail === rawLow || (rawLow.indexOf(".") !== -1 && dtail === rawLow.split(".").pop())) {
                    if (dname) return dname.toLowerCase();
                }
            }
        }
        // 2) Known reverse-DNS / Concourse cleanup
        if (rawLow && rawLow !== "app") {
            const stripped = rawLow.replace(/\.desktop$/i, "");
            if (stripped.indexOf(".") !== -1) {
                const tail = stripped.split(".").pop();
                if (tail && tail.length > 1) return tail;
            }
            return stripped;
        }
        // 3) Fallback to clean title segment
        return String(w.title || "window").split("—")[0].split("-")[0].trim().toLowerCase();
    }

    readonly property var taskbarItems: {
        const wins = compositor ? compositor.openWindows : [];
        const items = [];
        const seen = {};

        // 1) Pinned apps first (ordered by pinnedNames) — group ALL windows per app!
        for (let i = 0; i < pinnedNames.length; i++) {
            const pName = String(pinnedNames[i]).toLowerCase();
            if (seen[pName]) continue;
            seen[pName] = true;
            const matches = wins.filter(w => cleanWinName(w) === pName);
            const focWin = matches.find(w => w.focused && !w.minimized);
            const primary = focWin || matches[0] || null;
            items.push({
                name: pName,
                pinned: true,
                running: matches.length > 0,
                focused: Boolean(focWin),
                minimized: primary ? Boolean(primary.minimized) : false,
                winId: primary ? String(primary.id) : "",
                winIds: matches.map(w => String(w.id)),
                winCount: matches.length
            });
        }

        // 2) Other running windows not pinned — grouped by app id!
        for (let j = 0; j < wins.length; j++) {
            const w = wins[j];
            const nm = cleanWinName(w);
            if (seen[nm]) continue;
            seen[nm] = true;
            const matches = wins.filter(x => cleanWinName(x) === nm);
            const focWin = matches.find(x => x.focused && !x.minimized);
            const primary = focWin || matches[0];
            items.push({
                name: nm,
                pinned: false,
                running: true,
                focused: Boolean(focWin),
                minimized: Boolean(primary.minimized),
                winId: String(primary.id),
                winIds: matches.map(x => String(x.id)),
                winCount: matches.length
            });
        }
        return items;
    }

    function activateApp(name, winId, focused, minimized, winIds) {
        activePanel = "";
        const ids = Array.isArray(winIds) ? winIds : (winId ? [String(winId)] : []);
        if (ids.length > 1 && compositor) {
            // Multiple windows of same app: cycle cleanly through them!
            const curIdx = ids.indexOf(String(winId));
            const nextId = (focused && curIdx !== -1) ? ids[(curIdx + 1) % ids.length] : ids[0];
            compositor.focusWindow(nextId);
            return;
        }
        if (ids.length === 1 && compositor) {
            if (focused && !minimized) {
                compositor.minimizeWindow(ids[0]);
            } else {
                compositor.focusWindow(ids[0]);
            }
            return;
        }
        const clean = String(name || "").toLowerCase();
        const suiteHit = suiteApps.find(a => a.id === clean || a.name === clean);
        if (suiteHit) {
            launchConcourse(suiteHit.id);
            return;
        }
        if (allDesktopApps) {
            const dHit = allDesktopApps.find(d => String(d.name || "").toLowerCase() === clean || String(d.id || "").toLowerCase().indexOf(clean) !== -1);
            if (dHit) {
                launchDesktop(dHit);
                return;
            }
        }
    }

    readonly property var flyoutAppList: {
        const q = taskFilterInput ? taskFilterInput.text.trim().toLowerCase() : "";
        const wins = compositor ? compositor.openWindows : [];
        const all = [];
        const seen = {};

        for (let i = 0; i < suiteApps.length; i++) {
            const s = suiteApps[i];
            seen[s.name] = true;
            const mw = wins.find(w => cleanWinName(w) === s.name);
            all.push({ name: s.name, desc: s.desc, isBuiltin: true, id: s.id, running: Boolean(mw), winId: mw ? String(mw.id) : "", pinned: isPinned(s.name), entry: null });
        }
        for (let j = 0; j < wins.length; j++) {
            const nm = cleanWinName(wins[j]);
            if (seen[nm]) continue;
            seen[nm] = true;
            all.push({ name: nm, desc: "running window", isBuiltin: false, id: nm, running: true, winId: String(wins[j].id), pinned: isPinned(nm), entry: null });
        }
        if (allDesktopApps && q.length > 0) {
            for (let k = 0; k < allDesktopApps.length; k++) {
                const d = allDesktopApps[k];
                const dn = String(d.name || "").toLowerCase();
                if (!dn || seen[dn]) continue;
                seen[dn] = true;
                all.push({ name: dn, desc: "app", isBuiltin: false, id: String(d.id || dn), running: false, winId: "", pinned: isPinned(dn), entry: d });
            }
        }
        const filtered = q ? all.filter(a => a.name.indexOf(q) !== -1 || a.desc.indexOf(q) !== -1) : all;
        return {
            pinned: filtered.filter(a => a.pinned),
            running: filtered.filter(a => a.running && !a.pinned),
            other: filtered.filter(a => !a.running && !a.pinned).slice(0, 12)
        };
    }

    // ── 1) Invisible 6px bottom-edge pull trigger (only while NOT in Deck!) ──
    PanelWindow {
        visible: !root.isDeckView
        anchors { bottom: true; left: true; right: true }
        implicitHeight: 6
        color: "transparent"
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.exclusionMode: ExclusionMode.Ignore
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

        Item {
            anchors.fill: parent
            HoverHandler {
                id: edgeHover
                onHoveredChanged: {
                    root.edgeHovered = hovered;
                    if (hovered) hideGraceTimer.stop();
                    else hideGraceTimer.restart();
                }
            }
        }
    }

    // ── 2) Software Night-Light / Brightness Dim layer ────────────────────────
    PanelWindow {
        visible: root.nightLightOn || root.brightnessPct < 98
        anchors { top: true; bottom: true; left: true; right: true }
        color: "transparent"
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.exclusionMode: ExclusionMode.Ignore
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

        // Empty input mask so clicks pass straight through!
        mask: Region {}

        Rectangle {
            anchors.fill: parent
            color: Theme.isPrism ? "#0e1626" : "#000000"
            opacity: Math.max(0, (100 - root.brightnessPct) / 160)
        }
        Rectangle {
            anchors.fill: parent
            color: "#ff8c28"
            opacity: root.nightLightOn ? 0.14 : 0.0
            Behavior on opacity { NumberAnimation { duration: 250 } }
        }
    }

    // ── 3) Bottom 44px Metro Taskbar Strip ────────────────────────────────────
    PanelWindow {
        id: stripWin
        visible: root.revealed || stripBody.y < 44
        anchors { bottom: true; left: true; right: true }
        implicitHeight: 44
        color: "transparent"
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.exclusionMode: ExclusionMode.Ignore
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

        Rectangle {
            id: stripBody
            width: parent.width
            height: 44
            y: root.revealed ? 0 : 44
            color: "#ee0d0d0d"
            border.width: 0
            Behavior on y { NumberAnimation { duration: Theme.reduceMotion ? 0 : 240; easing.type: Easing.OutCubic } }

            // Crisp 1px top hairline
            Rectangle {
                anchors.top: parent.top
                anchors.left: parent.left
                anchors.right: parent.right
                height: 1
                color: "#333333"
            }

            // HoverHandler stays hovered across ALL child buttons/MouseAreas!
            HoverHandler {
                id: barHover
                onHoveredChanged: {
                    root.barHovered = hovered;
                    if (hovered) hideGraceTimer.stop();
                    else hideGraceTimer.restart();
                }
            }

            RowLayout {
                anchors.fill: parent
                anchors.topMargin: 1
                spacing: 0

                // Left: "apps" flyout button
                Rectangle {
                    Layout.preferredWidth: 74
                    Layout.fillHeight: true
                    color: root.activePanel === "tasks" ? Theme.accent : (appsBtnMa.containsMouse ? "#2b2b2b" : "transparent")
                    Text {
                        anchors.centerIn: parent
                        text: "apps"
                        color: "#ffffff"
                        font.family: Theme.fontDisplay
                        font.pixelSize: 14
                        font.weight: root.activePanel === "tasks" ? Font.Normal : Font.Light
                    }
                    MouseArea {
                        id: appsBtnMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.togglePanel("tasks")
                    }
                }

                // "deck" button
                Rectangle {
                    Layout.preferredWidth: 68
                    Layout.fillHeight: true
                    color: deckBtnMa.containsMouse ? "#2b2b2b" : "transparent"
                    Text {
                        anchors.centerIn: parent
                        text: "deck"
                        color: deckBtnMa.containsMouse ? "#ffffff" : "#999999"
                        font.family: Theme.fontDisplay
                        font.pixelSize: 14
                        font.weight: Font.Light
                    }
                    MouseArea {
                        id: deckBtnMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            root.closeAll();
                            root.openDeck();
                        }
                    }
                }

                // Subtle divider
                Rectangle { Layout.preferredWidth: 1; Layout.fillHeight: true; Layout.topMargin: 10; Layout.bottomMargin: 10; color: "#2b2b2b" }

                // Center: FULL APP NAMES — NO 2-letter codes, NO icons!
                Flickable {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    contentWidth: dockRow.width
                    clip: true
                    interactive: contentWidth > width
                    Row {
                        id: dockRow
                        height: 43
                        spacing: 0
                        Repeater {
                            model: root.taskbarItems
                            delegate: Rectangle {
                                id: appStripBtn
                                height: 43
                                width: Math.min(180, Math.max(72, nameTxt.implicitWidth + 28))
                                color: modelData.focused ? (Theme.isPrism ? "#223454" : "#1b1b1b") : (appMa.containsMouse ? Theme.bgHover : "transparent")

                                Text {
                                    id: nameTxt
                                    anchors.centerIn: parent
                                    width: Math.min(152, implicitWidth)
                                    text: modelData.name + (modelData.winCount > 1 ? (" · " + modelData.winCount) : "")
                                    color: modelData.focused ? "#ffffff" : (modelData.running ? "#e0e0e0" : "#888888")
                                    font.family: Theme.fontDisplay
                                    font.pixelSize: 14
                                    font.weight: modelData.focused ? Font.Normal : Font.Light
                                    elide: Text.ElideRight
                                    horizontalAlignment: Text.AlignHCenter
                                }

                                // Running / Focused bottom accent bar (inset for running, full-width for focused)
                                Rectangle {
                                    visible: modelData.running
                                    anchors.bottom: parent.bottom
                                    anchors.left: parent.left
                                    anchors.right: parent.right
                                    anchors.leftMargin: modelData.focused ? 0 : 12
                                    anchors.rightMargin: modelData.focused ? 0 : 12
                                    height: 3
                                    color: Theme.accent
                                }

                                // Tiny pin dot when pinned and not running
                                Rectangle {
                                    visible: modelData.pinned && !modelData.running
                                    anchors.bottom: parent.bottom
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    anchors.bottomMargin: 4
                                    width: 14; height: 1
                                    color: "#555555"
                                }

                                MouseArea {
                                    id: appMa
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    acceptedButtons: Qt.LeftButton | Qt.RightButton
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: (ev) => {
                                        if (ev.button === Qt.RightButton) {
                                            const pt = appStripBtn.mapToItem(null, 0, 0);
                                            root.activePanel = "";
                                            root.ctxX = Math.max(8, pt.x);
                                            root.ctxItem = modelData;
                                            root.forceOpen = true;
                                            SoundEngine.play("tick");
                                        } else {
                                            root.ctxItem = null;
                                            root.activateApp(modelData.name, modelData.winId, modelData.focused, modelData.minimized, modelData.winIds);
                                        }
                                    }
                                }
                            }
                        }
                    }
                }

                // Live StatusNotifierItem System Tray icons (Discord, Steam, nm-applet, etc.)
                Row {
                    visible: SystemTray.items.values.length > 0
                    Layout.fillHeight: true
                    spacing: 2
                    Repeater {
                        model: SystemTray.items.values
                        delegate: Rectangle {
                            id: sniBtn
                            width: 30
                            height: 43
                            color: sniMa.containsMouse ? "#2b2b2b" : "transparent"
                            Image {
                                anchors.centerIn: parent
                                width: 16; height: 16
                                source: modelData.icon || ""
                                fillMode: Image.PreserveAspectFit
                                smooth: true
                            }
                            MouseArea {
                                id: sniMa
                                anchors.fill: parent
                                hoverEnabled: true
                                acceptedButtons: Qt.LeftButton | Qt.RightButton
                                cursorShape: Qt.PointingHandCursor
                                onClicked: (ev) => {
                                    if (ev.button === Qt.RightButton && modelData.hasMenu) {
                                        const pt = sniBtn.mapToItem(null, 0, 0);
                                        modelData.display(stripWin, Math.round(pt.x), 0);
                                    } else if (modelData.onlyMenu && modelData.hasMenu) {
                                        const pt = sniBtn.mapToItem(null, 0, 0);
                                        modelData.display(stripWin, Math.round(pt.x), 0);
                                    } else {
                                        modelData.activate();
                                    }
                                }
                            }
                        }
                    }
                }

                // Right tray: status / volume / battery -> opens "control" quick settings flyout
                Rectangle {
                    Layout.preferredWidth: trayRow.implicitWidth + 24
                    Layout.fillHeight: true
                    color: root.activePanel === "quick" ? Theme.accent : (trayMa.containsMouse ? "#2b2b2b" : "transparent")
                    Row {
                        id: trayRow
                        anchors.centerIn: parent
                        spacing: 9
                        Text {
                            text: root.airplaneMode ? "✈" : (root.wifiOn ? "wifi" : "off")
                            color: root.activePanel === "quick" ? "#ffffff" : "#bbbbbb"
                            font.family: Theme.fontMono
                            font.pixelSize: 12
                        }
                        Text {
                            text: (root.muted || root.volumePct === 0) ? "mute" : (root.volumePct + "%")
                            color: root.activePanel === "quick" ? "#ffffff" : "#bbbbbb"
                            font.family: Theme.fontMono
                            font.pixelSize: 12
                        }
                        // Crisp Metro battery bar glyph (hidden cleanly on desktops with no battery)
                        Row {
                            visible: root.hasBattery
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 0
                            Rectangle {
                                width: 22; height: 11
                                color: "transparent"
                                border.width: 1
                                border.color: (root.batteryPct <= 20 && !root.onAcPower) ? Theme.cCrimson : "#ffffff"
                                Rectangle {
                                    x: 2; y: 2
                                    height: 7
                                    width: Math.max(1, Math.round(18 * (root.batteryPct / 100)))
                                    color: (root.batteryPct <= 20 && !root.onAcPower) ? Theme.cCrimson : (root.onAcPower ? Theme.accent : "#ffffff")
                                }
                            }
                            Rectangle { anchors.verticalCenter: parent.verticalCenter; width: 2; height: 5; color: (root.batteryPct <= 20 && !root.onAcPower) ? Theme.cCrimson : "#ffffff" }
                        }
                        Text {
                            visible: root.hasBattery
                            text: (root.onAcPower ? "+" : "") + root.batteryPct + "%"
                            color: root.activePanel === "quick" ? "#ffffff" : "#cccccc"
                            font.family: Theme.fontMono
                            font.pixelSize: 12
                        }
                    }
                    MouseArea {
                        id: trayMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.togglePanel("quick")
                        onWheel: (wheel) => {
                            root.setVolume(root.volumePct + (wheel.angleDelta.y > 0 ? 5 : -5));
                            wheel.accepted = true;
                        }
                    }
                }

                // Clock + Date -> opens calendar + notification center flyout
                Rectangle {
                    Layout.preferredWidth: 96
                    Layout.fillHeight: true
                    color: root.activePanel === "center" ? Theme.accent : (clkMa.containsMouse ? "#2b2b2b" : "transparent")
                    Column {
                        anchors.centerIn: parent
                        spacing: 0
                        Text {
                            anchors.right: parent.right
                            text: root.timeStr
                            color: "#ffffff"
                            font.family: Theme.fontDisplay
                            font.pixelSize: 14
                            font.weight: Font.Normal
                        }
                        Text {
                            anchors.right: parent.right
                            text: root.dateStr
                            color: root.activePanel === "center" ? "#ffffff" : "#888888"
                            font.family: Theme.fontDisplay
                            font.pixelSize: 12
                        }
                    }
                    MouseArea {
                        id: clkMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.togglePanel("center")
                    }
                }

                // Notification count badge
                Rectangle {
                    Layout.preferredWidth: 40
                    Layout.fillHeight: true
                    color: root.activePanel === "center" ? Theme.accent : (ntfMa.containsMouse ? "#2b2b2b" : "transparent")
                    Rectangle {
                        anchors.centerIn: parent
                        width: 22; height: 18
                        color: root.activePanel === "center" ? "#ffffff" : (root.notifications.length > 0 ? Theme.accent : "#2b2b2b")
                        Text {
                            anchors.centerIn: parent
                            text: String(root.notifications.length)
                            color: root.activePanel === "center" ? Theme.accent : "#ffffff"
                            font.family: Theme.fontMono
                            font.pixelSize: 12
                        }
                    }
                    MouseArea {
                        id: ntfMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.togglePanel("center")
                    }
                }
            }
        }
    }

    // ── 4) Flyout Backdrop (stays alive while closing so exit animations play!) ──
    PanelWindow {
        id: flyoutWin
        visible: root.activePanel !== "" || root.ctxItem !== null || tasksFlyout.opacity > 0.01 || quickFlyout.opacity > 0.01 || centerFlyout.opacity > 0.01
        anchors { top: true; bottom: true; left: true; right: true }
        margins.bottom: 44
        color: "transparent"
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.exclusionMode: ExclusionMode.Ignore
        WlrLayershell.keyboardFocus: root.activePanel !== "" ? WlrKeyboardFocus.Exclusive : (root.ctxItem !== null ? WlrKeyboardFocus.OnDemand : WlrKeyboardFocus.None)

        Rectangle {
            anchors.fill: parent
            color: Theme.isPrism ? "#0e1626" : "#000000"
            opacity: root.activePanel !== "" ? 0.22 : 0.0
            Behavior on opacity { NumberAnimation { duration: Theme.reduceMotion ? 0 : 180; easing.type: Easing.OutCubic } }
        }

        MouseArea {
            anchors.fill: parent
            onClicked: { root.activePanel = ""; root.ctxItem = null; }
        }

        // Right-click Taskbar App Context Menu (new window / pin / close)
        Rectangle {
            visible: root.ctxItem !== null
            x: Math.min(parent.width - width - 8, root.ctxX)
            anchors.bottom: parent.bottom
            anchors.bottomMargin: 4
            width: 176
            implicitHeight: ctxCol.implicitHeight + 12
            color: Theme.bgElev
            border.width: 1
            border.color: "#444444"
            z: 60

            Column {
                id: ctxCol
                anchors.fill: parent
                anchors.margins: 6
                spacing: 2

                Rectangle {
                    width: parent.width; height: 32
                    color: cNewMa.containsMouse ? Theme.accent : "transparent"
                    Text { anchors.verticalCenter: parent.verticalCenter; anchors.left: parent.left; anchors.leftMargin: 10; text: "new window"; color: "#ffffff"; font.family: Theme.fontDisplay; font.pixelSize: 12 }
                    MouseArea {
                        id: cNewMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            const it = root.ctxItem;
                            root.ctxItem = null;
                            if (it) root.activateApp(it.name, "", false, false, []);
                        }
                    }
                }

                Rectangle {
                    width: parent.width; height: 32
                    color: cPinMa.containsMouse ? Theme.accent : "transparent"
                    Text { anchors.verticalCenter: parent.verticalCenter; anchors.left: parent.left; anchors.leftMargin: 10; text: (root.ctxItem && root.ctxItem.pinned) ? "unpin from taskbar" : "pin to taskbar"; color: "#ffffff"; font.family: Theme.fontDisplay; font.pixelSize: 12 }
                    MouseArea {
                        id: cPinMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            const it = root.ctxItem;
                            root.ctxItem = null;
                            if (it) {
                                root.togglePin(it.name);
                                root.showToast(root.isPinned(it.name) ? "pinned" : "unpinned", it.name);
                            }
                        }
                    }
                }

                Rectangle {
                    visible: Boolean(root.ctxItem && root.ctxItem.running)
                    width: parent.width; height: 1; color: "#2b2b2b"
                }

                Rectangle {
                    visible: Boolean(root.ctxItem && root.ctxItem.running)
                    width: parent.width; height: 32
                    color: cClsMa.containsMouse ? Theme.cCrimson : "transparent"
                    Text {
                        anchors.verticalCenter: parent.verticalCenter; anchors.left: parent.left; anchors.leftMargin: 10
                        text: (root.ctxItem && root.ctxItem.winCount > 1) ? ("close all (" + root.ctxItem.winCount + ")") : "close"
                        color: "#ffffff"; font.family: Theme.fontDisplay; font.pixelSize: 12
                    }
                    MouseArea {
                        id: cClsMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            const it = root.ctxItem;
                            root.ctxItem = null;
                            if (it && root.compositor) {
                                const ids = Array.isArray(it.winIds) ? it.winIds : (it.winId ? [it.winId] : []);
                                for (let i = 0; i < ids.length; i++) root.compositor.closeWindow(ids[i]);
                            }
                        }
                    }
                }
            }
        }

        // Full keyboard navigation across Apps / Control / Center flyouts (arrows + Enter + Escape)
        Item {
            id: flyoutKbScope
            anchors.fill: parent
            focus: root.activePanel !== ""
            Keys.onEscapePressed: root.activePanel = ""
            Keys.onPressed: (ev) => {
                if (root.activePanel === "tasks") {
                    const list = root.flyoutFlatList;
                    if (ev.key === Qt.Key_Down) {
                        if (list.length > 0) root.flyoutKbIdx = (root.flyoutKbIdx + 1) % list.length;
                        flyoutKbScope.forceActiveFocus();
                        ev.accepted = true;
                    } else if (ev.key === Qt.Key_Up) {
                        if (list.length > 0) root.flyoutKbIdx = root.flyoutKbIdx <= 0 ? list.length - 1 : root.flyoutKbIdx - 1;
                        flyoutKbScope.forceActiveFocus();
                        ev.accepted = true;
                    } else if ((ev.key === Qt.Key_Return || ev.key === Qt.Key_Enter) && root.flyoutKbIdx >= 0 && root.flyoutKbIdx < list.length) {
                        root.activateFlyoutItem(list[root.flyoutKbIdx]);
                        ev.accepted = true;
                    } else if (ev.key === Qt.Key_P && !taskFilterInput.activeFocus && root.flyoutKbIdx >= 0 && root.flyoutKbIdx < list.length) {
                        root.togglePin(list[root.flyoutKbIdx].name);
                        ev.accepted = true;
                    }
                } else if (root.activePanel === "quick") {
                    const n = root.quickToggleKeys.length;
                    if (root.quickKbIdx < 0) root.quickKbIdx = 0;
                    if (ev.key === Qt.Key_Right) { root.quickKbIdx = (root.quickKbIdx + 1) % n; ev.accepted = true; }
                    else if (ev.key === Qt.Key_Left) { root.quickKbIdx = (root.quickKbIdx - 1 + n) % n; ev.accepted = true; }
                    else if (ev.key === Qt.Key_Down) { root.quickKbIdx = (root.quickKbIdx + 3) % n; ev.accepted = true; }
                    else if (ev.key === Qt.Key_Up) { root.quickKbIdx = (root.quickKbIdx - 3 + n) % n; ev.accepted = true; }
                    else if (ev.key === Qt.Key_Return || ev.key === Qt.Key_Enter || ev.key === Qt.Key_Space) {
                        root.toggleQuick(root.quickToggleKeys[root.quickKbIdx]);
                        ev.accepted = true;
                    }
                } else if (root.activePanel === "center") {
                    const len = root.notifications.length;
                    if (len === 0) return;
                    if (ev.key === Qt.Key_Down) { root.centerKbIdx = (root.centerKbIdx + 1) % len; ev.accepted = true; }
                    else if (ev.key === Qt.Key_Up) { root.centerKbIdx = root.centerKbIdx <= 0 ? len - 1 : root.centerKbIdx - 1; ev.accepted = true; }
                    else if ((ev.key === Qt.Key_Delete || ev.key === Qt.Key_Backspace || ev.key === Qt.Key_Return || ev.key === Qt.Key_Enter) && root.centerKbIdx >= 0 && root.centerKbIdx < len) {
                        root.dismissNotification(root.centerKbIdx);
                        if (root.centerKbIdx >= root.notifications.length) root.centerKbIdx = root.notifications.length - 1;
                        ev.accepted = true;
                    }
                }
            }
        }

        // ── Flyout A: APPS (left-anchored, full names, pin/unpin, close) ──────
        Rectangle {
            id: tasksFlyout
            visible: root.activePanel === "tasks" || opacity > 0.01
            anchors.left: parent.left
            anchors.bottom: parent.bottom
            width: Math.min(420, parent.width)
            height: Math.min(540, parent.height - 24)
            color: Theme.bgElev
            border.width: 1
            border.color: "#333333"
            opacity: root.activePanel === "tasks" ? 1.0 : 0.0
            transform: Translate { y: root.activePanel === "tasks" ? 0 : 28; Behavior on y { NumberAnimation { duration: 240; easing.type: Easing.OutCubic } } }
            Behavior on opacity { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }

            MouseArea { anchors.fill: parent; onClicked: {} }

            ColumnLayout {
                anchors.fill: parent
                anchors.margins: 16
                spacing: 10

                Text {
                    text: "apps"
                    color: "#ffffff"
                    font.family: Theme.fontDisplay
                    font.pixelSize: 28
                    font.weight: Font.ExtraLight
                }

                Rectangle {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 36
                    color: "#222222"
                    border.width: taskFilterInput.activeFocus ? 1 : 0
                    border.color: Theme.accent
                    TextInput {
                        id: taskFilterInput
                        anchors.fill: parent
                        anchors.leftMargin: 10
                        anchors.rightMargin: 10
                        verticalAlignment: TextInput.AlignVCenter
                        color: "#ffffff"
                        font.family: Theme.fontDisplay
                        font.pixelSize: 14
                        Keys.onEscapePressed: root.activePanel = ""
                        Keys.onDownPressed: {
                            if (root.flyoutFlatList.length > 0) {
                                root.flyoutKbIdx = 0;
                                flyoutKbScope.forceActiveFocus();
                            }
                        }
                        Keys.onReturnPressed: {
                            if (root.flyoutFlatList.length > 0) {
                                root.activateFlyoutItem(root.flyoutFlatList[Math.max(0, root.flyoutKbIdx)]);
                            }
                        }
                        Text {
                            visible: parent.text.length === 0
                            anchors.verticalCenter: parent.verticalCenter
                            text: "type to filter apps…"
                            color: "#777777"
                            font.family: Theme.fontDisplay
                            font.pixelSize: 14
                        }
                    }
                }

                Flickable {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    contentHeight: flyoutAppsCol.height
                    clip: true

                    Column {
                        id: flyoutAppsCol
                        width: parent.width
                        spacing: 4

                        Repeater {
                            model: [
                                { title: "pinned", list: root.flyoutAppList.pinned, baseIdx: 0 },
                                { title: "running", list: root.flyoutAppList.running, baseIdx: root.flyoutAppList.pinned.length },
                                { title: "all apps", list: root.flyoutAppList.other, baseIdx: root.flyoutAppList.pinned.length + root.flyoutAppList.running.length }
                            ]
                            delegate: Column {
                                property int groupBase: modelData.baseIdx
                                width: flyoutAppsCol.width
                                visible: modelData.list.length > 0
                                spacing: 2

                                Text {
                                    topPadding: 10
                                    bottomPadding: 4
                                    text: modelData.title
                                    color: "#888888"
                                    font.family: Theme.fontMono
                                    font.pixelSize: 12
                                }

                                Repeater {
                                    model: modelData.list
                                    delegate: Rectangle {
                                        readonly property bool isKbFocused: root.activePanel === "tasks" && root.flyoutKbIdx === (groupBase + index)
                                        width: flyoutAppsCol.width
                                        height: 44
                                        color: (rowOpenMa.containsMouse || isKbFocused) ? Theme.bgHover : Theme.tileNeutral
                                        border.width: isKbFocused ? 2 : 0
                                        border.color: "#ffffff"

                                        // Accent left bar when running
                                        Rectangle {
                                            visible: modelData.running
                                            anchors.left: parent.left
                                            anchors.top: parent.top
                                            anchors.bottom: parent.bottom
                                            width: 3
                                            color: Theme.accent
                                        }

                                        RowLayout {
                                            anchors.fill: parent
                                            anchors.leftMargin: modelData.running ? 14 : 12
                                            anchors.rightMargin: 4
                                            spacing: 10

                                            Rectangle {
                                                Layout.preferredWidth: 28
                                                Layout.preferredHeight: 28
                                                color: "#222222"
                                                readonly property string iconSrc: (modelData.entry && modelData.entry.icon && typeof Quickshell.iconPath === "function") ? (Quickshell.iconPath(modelData.entry.icon, true) || "") : ""
                                                Image {
                                                    id: drIcon
                                                    anchors.fill: parent
                                                    anchors.margins: 2
                                                    source: parent.iconSrc
                                                    fillMode: Image.PreserveAspectFit
                                                    asynchronous: true
                                                    visible: status === Image.Ready && parent.iconSrc.length > 0
                                                }
                                                Text {
                                                    anchors.centerIn: parent
                                                    visible: !drIcon.visible
                                                    text: (modelData.name || "?").charAt(0).toUpperCase()
                                                    color: "#ffffff"
                                                    font.family: Theme.fontDisplay
                                                    font.pixelSize: 14
                                                    font.weight: Font.Light
                                                }
                                            }

                                            Column {
                                                Layout.fillWidth: true
                                                Text {
                                                    text: modelData.name + (modelData.winCount > 1 ? (" · " + modelData.winCount) : "")
                                                    color: "#ffffff"
                                                    font.family: Theme.fontDisplay
                                                    font.pixelSize: 14
                                                    font.weight: Font.Light
                                                    elide: Text.ElideRight
                                                }
                                                Text {
                                                    text: modelData.desc + (modelData.running ? " · running" : "")
                                                    color: "#777777"
                                                    font.family: Theme.fontMono
                                                    font.pixelSize: 12
                                                }
                                            }

                                            // Pin / Unpin button
                                            Rectangle {
                                                Layout.preferredWidth: 52
                                                Layout.fillHeight: true
                                                color: pinMa.containsMouse ? Theme.accent : "transparent"
                                                Text {
                                                    anchors.centerIn: parent
                                                    text: modelData.pinned ? "unpin" : "pin"
                                                    color: modelData.pinned || pinMa.containsMouse ? "#ffffff" : "#888888"
                                                    font.family: Theme.fontMono
                                                    font.pixelSize: 12
                                                }
                                                MouseArea {
                                                    id: pinMa
                                                    anchors.fill: parent
                                                    hoverEnabled: true
                                                    cursorShape: Qt.PointingHandCursor
                                                    onClicked: root.togglePin(modelData.name)
                                                }
                                            }

                                            // Close button if running
                                            Rectangle {
                                                visible: modelData.running && modelData.winId.length > 0
                                                Layout.preferredWidth: 34
                                                Layout.fillHeight: true
                                                color: clsMa.containsMouse ? Theme.cCrimson : "transparent"
                                                Text {
                                                    anchors.centerIn: parent
                                                    text: "×"
                                                    color: clsMa.containsMouse ? "#ffffff" : "#888888"
                                                    font.pixelSize: 14
                                                }
                                                MouseArea {
                                                    id: clsMa
                                                    anchors.fill: parent
                                                    hoverEnabled: true
                                                    cursorShape: Qt.PointingHandCursor
                                                    onClicked: {
                                                        if (root.compositor) root.compositor.closeWindow(modelData.winId);
                                                    }
                                                }
                                            }
                                        }

                                        MouseArea {
                                            id: rowOpenMa
                                            anchors.fill: parent
                                            anchors.rightMargin: modelData.running ? 92 : 56
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: {
                                                if (modelData.entry) {
                                                    root.activePanel = "";
                                                    root.launchDesktop(modelData.entry);
                                                } else {
                                                    root.activateApp(modelData.name, modelData.winId, false, true);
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

        // ── Flyout B: CONTROL (quick settings toggles + sliders + power) ──────
        Rectangle {
            id: quickFlyout
            visible: root.activePanel === "quick" || opacity > 0.01
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            width: Math.min(360, parent.width)
            implicitHeight: quickCol.implicitHeight + 32
            color: Theme.bgElev
            border.width: 1
            border.color: "#333333"
            opacity: root.activePanel === "quick" ? 1.0 : 0.0
            transform: Translate { y: root.activePanel === "quick" ? 0 : 28; Behavior on y { NumberAnimation { duration: 240; easing.type: Easing.OutCubic } } }
            Behavior on opacity { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }

            MouseArea { anchors.fill: parent; onClicked: {} }

            ColumnLayout {
                id: quickCol
                anchors.fill: parent
                anchors.margins: 16
                spacing: 14

                Text {
                    text: "control"
                    color: "#ffffff"
                    font.family: Theme.fontDisplay
                    font.pixelSize: 28
                    font.weight: Font.ExtraLight
                }

                // 3×2 Metro Quick Toggle Grid
                GridLayout {
                    Layout.fillWidth: true
                    columns: 3
                    columnSpacing: 4
                    rowSpacing: 4

                    Repeater {
                        model: [
                            { key: "air",   label: "airplane",       on: root.airplaneMode, glyph: "✈" },
                            { key: "wifi",  label: "wi-fi",          on: root.wifiOn,       glyph: "◉" },
                            { key: "bt",    label: "bluetooth",      on: root.btOn,         glyph: "ᛒ" },
                            { key: "night", label: "night light",    on: root.nightLightOn, glyph: "☾" },
                            { key: "dnd",   label: "do not disturb", on: root.dndOn,        glyph: "⊘" },
                            { key: "saver", label: "battery saver",  on: root.batterySaverOn, glyph: "⚡" }
                        ]
                        delegate: Rectangle {
                            readonly property bool isKbFocused: root.activePanel === "quick" && root.quickKbIdx === index
                            Layout.fillWidth: true
                            Layout.preferredHeight: 74
                            color: modelData.on ? Theme.accent : (tMa.containsMouse ? "#333333" : "#222222")
                            border.width: isKbFocused ? 2 : 0
                            border.color: "#ffffff"
                            ColumnLayout {
                                anchors.fill: parent
                                anchors.margins: 10
                                Text { text: modelData.glyph; color: "#ffffff"; font.pixelSize: 14 }
                                Item { Layout.fillHeight: true }
                                Text { text: modelData.label; color: "#ffffff"; font.family: Theme.fontDisplay; font.pixelSize: 12; elide: Text.ElideRight; Layout.fillWidth: true }
                            }
                            MouseArea {
                                id: tMa
                                anchors.fill: parent
                                acceptedButtons: Qt.LeftButton | Qt.RightButton
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: (ev) => {
                                    if (ev.button === Qt.RightButton) {
                                        root.closeAll();
                                        root.launchConcourse("control");
                                    } else {
                                        root.toggleQuick(modelData.key);
                                    }
                                }
                            }
                        }
                    }
                }

                // Volume slider (click label to mute)
                RowLayout {
                    Layout.fillWidth: true
                    spacing: 12
                    Text {
                        Layout.preferredWidth: 38
                        text: root.muted ? "mute" : "vol"
                        color: root.muted ? Theme.cCrimson : "#bbbbbb"
                        font.family: Theme.fontMono
                        font.pixelSize: 12
                        MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.toggleMute() }
                    }
                    Rectangle {
                        id: volTrack
                        Layout.fillWidth: true
                        Layout.preferredHeight: 8
                        color: "#2b2b2b"
                        Rectangle {
                            height: parent.height
                            width: Math.round(parent.width * Math.min(1, root.volumePct / 100))
                            color: Theme.accent
                        }
                        Rectangle {
                            width: 10; height: 22
                            anchors.verticalCenter: parent.verticalCenter
                            x: Math.max(0, Math.min(parent.width - width, Math.round(parent.width * Math.min(1, root.volumePct / 100)) - 5))
                            color: "#ffffff"
                        }
                        MouseArea {
                            anchors.fill: parent
                            anchors.topMargin: -10
                            anchors.bottomMargin: -10
                            cursorShape: Qt.PointingHandCursor
                            onPressed: (ev) => root.setVolume((ev.x / volTrack.width) * 100, true)
                            onPositionChanged: (ev) => { if (pressed) root.setVolume((ev.x / volTrack.width) * 100, true); }
                            onReleased: (ev) => root.setVolume((ev.x / volTrack.width) * 100, false)
                        }
                    }
                    Text {
                        Layout.preferredWidth: 32
                        horizontalAlignment: Text.AlignRight
                        text: String(root.volumePct)
                        color: "#ffffff"
                        font.family: Theme.fontMono
                        font.pixelSize: 12
                    }
                }

                // Mic input volume slider (click label to mute)
                RowLayout {
                    Layout.fillWidth: true
                    spacing: 12
                    Text {
                        Layout.preferredWidth: 38
                        text: root.micMuted ? "off" : "mic"
                        color: root.micMuted ? Theme.cCrimson : "#bbbbbb"
                        font.family: Theme.fontMono
                        font.pixelSize: 12
                        MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.toggleMicMute() }
                    }
                    Rectangle {
                        id: micTrack
                        Layout.fillWidth: true
                        Layout.preferredHeight: 8
                        color: "#2b2b2b"
                        Rectangle {
                            height: parent.height
                            width: Math.round(parent.width * Math.min(1, root.micPct / 100))
                            color: root.micMuted ? "#555555" : Theme.cTeal
                        }
                        Rectangle {
                            width: 10; height: 22
                            anchors.verticalCenter: parent.verticalCenter
                            x: Math.max(0, Math.min(parent.width - width, Math.round(parent.width * Math.min(1, root.micPct / 100)) - 5))
                            color: "#ffffff"
                        }
                        MouseArea {
                            anchors.fill: parent
                            anchors.topMargin: -10
                            anchors.bottomMargin: -10
                            cursorShape: Qt.PointingHandCursor
                            onPressed: (ev) => root.setMicVolume((ev.x / micTrack.width) * 100, true)
                            onPositionChanged: (ev) => { if (pressed) root.setMicVolume((ev.x / micTrack.width) * 100, true); }
                            onReleased: (ev) => root.setMicVolume((ev.x / micTrack.width) * 100, false)
                        }
                    }
                    Text {
                        Layout.preferredWidth: 32
                        horizontalAlignment: Text.AlignRight
                        text: String(root.micPct)
                        color: "#ffffff"
                        font.family: Theme.fontMono
                        font.pixelSize: 12
                    }
                }

                // Brightness slider
                RowLayout {
                    Layout.fillWidth: true
                    spacing: 12
                    Text {
                        Layout.preferredWidth: 38
                        text: "bri"
                        color: "#bbbbbb"
                        font.family: Theme.fontMono
                        font.pixelSize: 12
                    }
                    Rectangle {
                        id: briTrack
                        Layout.fillWidth: true
                        Layout.preferredHeight: 8
                        color: "#2b2b2b"
                        Rectangle {
                            height: parent.height
                            width: Math.round(parent.width * ((root.brightnessPct - 10) / 90))
                            color: Theme.accent
                        }
                        Rectangle {
                            width: 10; height: 22
                            anchors.verticalCenter: parent.verticalCenter
                            x: Math.max(0, Math.min(parent.width - width, Math.round(parent.width * ((root.brightnessPct - 10) / 90)) - 5))
                            color: "#ffffff"
                        }
                        MouseArea {
                            anchors.fill: parent
                            anchors.topMargin: -10
                            anchors.bottomMargin: -10
                            cursorShape: Qt.PointingHandCursor
                            onPressed: (ev) => root.setBrightness(10 + (ev.x / briTrack.width) * 90, true)
                            onPositionChanged: (ev) => { if (pressed) root.setBrightness(10 + (ev.x / briTrack.width) * 90, true); }
                            onReleased: (ev) => root.setBrightness(10 + (ev.x / briTrack.width) * 90, false)
                        }
                    }
                    Text {
                        Layout.preferredWidth: 32
                        horizontalAlignment: Text.AlignRight
                        text: String(root.brightnessPct)
                        color: "#ffffff"
                        font.family: Theme.fontMono
                        font.pixelSize: 12
                    }
                }

                // Live MPRIS Media Controls (Spotify, Firefox, mpv, VLC, etc.)
                ColumnLayout {
                    id: mprisBox
                    readonly property var activePlayer: {
                        const list = Mpris.players.values || [];
                        if (list.length === 0) return null;
                        return list.find(p => p.isPlaying) || list[0];
                    }
                    visible: activePlayer !== null
                    Layout.fillWidth: true
                    spacing: 6
                    Rectangle { Layout.fillWidth: true; Layout.preferredHeight: 1; color: "#2b2b2b" }
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8
                        Column {
                            Layout.fillWidth: true
                            spacing: 1
                            Text {
                                width: parent.width
                                text: (mprisBox.activePlayer && (mprisBox.activePlayer.trackTitle || mprisBox.activePlayer.identity)) || "media"
                                color: "#ffffff"
                                font.family: Theme.fontDisplay
                                font.pixelSize: 12
                                elide: Text.ElideRight
                            }
                            Text {
                                width: parent.width
                                text: (mprisBox.activePlayer && mprisBox.activePlayer.trackArtist) ? mprisBox.activePlayer.trackArtist : ((mprisBox.activePlayer && mprisBox.activePlayer.identity) || "")
                                color: "#888888"
                                font.family: Theme.fontMono
                                font.pixelSize: 12
                                elide: Text.ElideRight
                            }
                        }
                        Rectangle {
                            width: 30; height: 28; color: "#222222"
                            Text { anchors.centerIn: parent; text: "‹"; color: "#ffffff"; font.pixelSize: 14 }
                            MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: { if (mprisBox.activePlayer && mprisBox.activePlayer.canGoPrevious) mprisBox.activePlayer.previous(); } }
                        }
                        Rectangle {
                            width: 34; height: 28; color: Theme.accent
                            Text { anchors.centerIn: parent; text: (mprisBox.activePlayer && mprisBox.activePlayer.isPlaying) ? "❚❚" : "▶"; color: "#ffffff"; font.pixelSize: 12 }
                            MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: { if (mprisBox.activePlayer && mprisBox.activePlayer.canTogglePlaying) mprisBox.activePlayer.togglePlaying(); } }
                        }
                        Rectangle {
                            width: 30; height: 28; color: "#222222"
                            Text { anchors.centerIn: parent; text: "›"; color: "#ffffff"; font.pixelSize: 14 }
                            MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: { if (mprisBox.activePlayer && mprisBox.activePlayer.canGoNext) mprisBox.activePlayer.next(); } }
                        }
                    }
                }

                // Per-App Audio Volume Mixer (PipeWire sink-inputs via pactl)
                ColumnLayout {
                    visible: root.appAudioStreams.length > 0
                    Layout.fillWidth: true
                    spacing: 8
                    Rectangle { Layout.fillWidth: true; Layout.preferredHeight: 1; color: "#2b2b2b" }
                    Text {
                        text: "app mixer"
                        color: "#888888"
                        font.family: Theme.fontMono
                        font.pixelSize: 12
                    }
                    Repeater {
                        model: root.appAudioStreams
                        delegate: RowLayout {
                            Layout.fillWidth: true
                            spacing: 10
                            Text {
                                Layout.preferredWidth: 74
                                text: modelData.muted ? ("✕ " + modelData.app) : modelData.app
                                color: modelData.muted ? Theme.cCrimson : "#dddddd"
                                font.family: Theme.fontDisplay
                                font.pixelSize: 12
                                elide: Text.ElideRight
                                MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.toggleStreamMute(modelData.id) }
                            }
                            Rectangle {
                                id: sTrack
                                Layout.fillWidth: true
                                Layout.preferredHeight: 6
                                color: "#2b2b2b"
                                Rectangle {
                                    height: parent.height
                                    width: Math.round(parent.width * Math.min(1, modelData.vol / 100))
                                    color: modelData.muted ? "#555555" : Theme.accent
                                }
                                Rectangle {
                                    width: 8; height: 16
                                    anchors.verticalCenter: parent.verticalCenter
                                    x: Math.max(0, Math.min(parent.width - width, Math.round(parent.width * Math.min(1, modelData.vol / 100)) - 4))
                                    color: "#ffffff"
                                }
                                MouseArea {
                                    anchors.fill: parent
                                    anchors.topMargin: -8
                                    anchors.bottomMargin: -8
                                    cursorShape: Qt.PointingHandCursor
                                    onPressed: (ev) => root.setStreamVolume(modelData.id, (ev.x / sTrack.width) * 100)
                                    onPositionChanged: (ev) => { if (pressed) root.setStreamVolume(modelData.id, (ev.x / sTrack.width) * 100); }
                                }
                            }
                            Text {
                                Layout.preferredWidth: 32
                                horizontalAlignment: Text.AlignRight
                                text: modelData.vol + "%"
                                color: "#aaaaaa"
                                font.family: Theme.fontMono
                                font.pixelSize: 12
                            }
                        }
                    }
                }

                // Footer: battery + network status
                RowLayout {
                    Layout.fillWidth: true
                    Text {
                        text: root.hasBattery ? ("battery " + root.batteryPct + "% · " + (root.charging ? "charging" : (root.onAcPower ? "plugged in" : "on battery"))) : "ac power"
                        color: "#888888"
                        font.family: Theme.fontMono
                        font.pixelSize: 12
                    }
                    Item { Layout.fillWidth: true }
                    Text {
                        text: root.airplaneMode ? "airplane mode" : (root.wifiOn ? "online" : "offline")
                        color: "#888888"
                        font.family: Theme.fontMono
                        font.pixelSize: 12
                    }
                }
            }
        }

        // ── Flyout C: CALENDAR + NOTIFICATIONS ────────────────────────────────
        Rectangle {
            id: centerFlyout
            visible: root.activePanel === "center" || opacity > 0.01
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            width: Math.min(340, parent.width)
            height: Math.min(540, parent.height - 24)
            color: Theme.bgElev
            border.width: 1
            border.color: "#333333"
            opacity: root.activePanel === "center" ? 1.0 : 0.0
            transform: Translate { y: root.activePanel === "center" ? 0 : 28; Behavior on y { NumberAnimation { duration: 240; easing.type: Easing.OutCubic } } }
            Behavior on opacity { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }

            MouseArea { anchors.fill: parent; onClicked: {} }

            ColumnLayout {
                anchors.fill: parent
                anchors.margins: 16
                spacing: 10

                Text {
                    text: root.monthStr
                    color: "#ffffff"
                    font.family: Theme.fontDisplay
                    font.pixelSize: 28
                    font.weight: Font.ExtraLight
                }

                // 7-col Calendar
                GridLayout {
                    Layout.fillWidth: true
                    columns: 7
                    columnSpacing: 2
                    rowSpacing: 2
                    Repeater {
                        model: ["mo", "tu", "we", "th", "fr", "sa", "su"]
                        delegate: Text {
                            Layout.fillWidth: true
                            horizontalAlignment: Text.AlignHCenter
                            text: modelData
                            color: "#777777"
                            font.family: Theme.fontMono
                            font.pixelSize: 12
                        }
                    }
                    Repeater {
                        model: root.calendarCells
                        delegate: Rectangle {
                            Layout.fillWidth: true
                            Layout.preferredHeight: 28
                            color: modelData.isToday ? Theme.accent : "transparent"
                            Text {
                                anchors.centerIn: parent
                                text: modelData.label
                                color: modelData.isToday ? "#ffffff" : "#dddddd"
                                font.family: Theme.fontDisplay
                                font.pixelSize: 12
                            }
                        }
                    }
                }

                RowLayout {
                    Layout.fillWidth: true
                    Layout.topMargin: 6
                    Text {
                        text: "notifications"
                        color: "#888888"
                        font.family: Theme.fontMono
                        font.pixelSize: 12
                    }
                    Item { Layout.fillWidth: true }
                    Text {
                        visible: root.notifications.length > 0
                        text: "clear all"
                        color: clrMa.containsMouse ? Theme.accentText : "#999999"
                        font.family: Theme.fontMono
                        font.pixelSize: 12
                        MouseArea { id: clrMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.clearNotifications() }
                    }
                }

                Flickable {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    contentHeight: ntfCol.height
                    clip: true
                    Column {
                        id: ntfCol
                        width: parent.width
                        spacing: 4
                        Text {
                            visible: root.notifications.length === 0
                            text: "nothing new"
                            color: "#666666"
                            font.family: Theme.fontDisplay
                            font.pixelSize: 14
                        }
                        Repeater {
                            model: root.notifications
                            delegate: Rectangle {
                                readonly property bool isKbFocused: root.activePanel === "center" && root.centerKbIdx === index
                                width: ntfCol.width
                                height: nContent.implicitHeight + 20
                                color: Theme.tileNeutral
                                border.width: isKbFocused ? 2 : 0
                                border.color: "#ffffff"
                                Rectangle { anchors.left: parent.left; anchors.top: parent.top; anchors.bottom: parent.bottom; width: 3; color: Theme.accent }
                                Column {
                                    id: nContent
                                    x: 12; y: 10
                                    width: parent.width - 40
                                    spacing: 2
                                    Text { text: modelData.title || "notification"; color: "#ffffff"; font.family: Theme.fontDisplay; font.pixelSize: 14; font.weight: Font.Normal; elide: Text.ElideRight; width: parent.width }
                                    Text { text: modelData.body || ""; color: "#aaaaaa"; font.family: Theme.fontDisplay; font.pixelSize: 12; wrapMode: Text.Wrap; width: parent.width }
                                }
                                Text {
                                    anchors.top: parent.top
                                    anchors.right: parent.right
                                    anchors.topMargin: 6
                                    anchors.rightMargin: 10
                                    text: "×"
                                    color: "#888888"
                                    font.pixelSize: 14
                                    MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.dismissNotification(index) }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    // ── 5) Toast Notification Stack (top-right, hover holds toast) ────────────
    PanelWindow {
        id: toastWin
        visible: root.activeToasts.length > 0
        anchors { top: true; right: true }
        margins.top: 16
        margins.right: 0
        implicitWidth: 340
        implicitHeight: Math.max(80, toastCol.implicitHeight + 12)
        color: "transparent"
        WlrLayershell.namespace: "concourse-toast"
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.exclusionMode: ExclusionMode.Ignore
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

        readonly property bool darkOnAccent: (0.299 * Theme.accent.r + 0.587 * Theme.accent.g + 0.114 * Theme.accent.b) > 0.52

        Column {
            id: toastCol
            width: 340
            spacing: 6
            Repeater {
                model: root.activeToasts
                delegate: Rectangle {
                    id: toastCard
                    width: 340
                    height: tc.implicitHeight + 28
                    color: Theme.accent
                    property bool hovered: false
                    property real enterAngle: Theme.reduceMotion ? 0 : -75
                    opacity: Theme.reduceMotion ? 1.0 : 0.0
                    Component.onCompleted: {
                        enterAngle = 0;
                        opacity = 1.0;
                    }
                    Behavior on enterAngle { NumberAnimation { duration: Theme.reduceMotion ? 0 : 430; easing.type: Easing.BezierSpline; easing.bezierCurve: Motion.settleCurve } }
                    Behavior on opacity { NumberAnimation { duration: Theme.reduceMotion ? 0 : 280; easing.type: Easing.OutCubic } }
                    transform: Rotation {
                        origin.x: toastCard.width; origin.y: toastCard.height / 2
                        axis { x: 0; y: 1; z: 0 }
                        angle: toastCard.enterAngle
                    }
                    Timer {
                        interval: 4200
                        running: !toastCard.hovered
                        repeat: false
                        onTriggered: root.removeToast(modelData.id)
                    }
                    Column {
                        id: tc
                        x: 18; y: 14
                        width: 290
                        spacing: 3
                        Text { text: modelData.title; color: toastWin.darkOnAccent ? "#000000" : "#ffffff"; font.family: Theme.fontDisplay; font.pixelSize: 14; font.weight: Font.Normal; width: parent.width; elide: Text.ElideRight }
                        Text { text: modelData.body; color: toastWin.darkOnAccent ? "#d9000000" : "#e6ffffff"; font.family: Theme.fontDisplay; font.pixelSize: 12; width: parent.width; wrapMode: Text.Wrap }
                    }
                    Text {
                        anchors.top: parent.top
                        anchors.right: parent.right
                        anchors.topMargin: 8
                        anchors.rightMargin: 12
                        text: "×"
                        color: toastWin.darkOnAccent ? "#000000" : "#ffffff"
                        font.pixelSize: 14
                        MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.removeToast(modelData.id) }
                    }
                    MouseArea {
                        anchors.fill: parent
                        hoverEnabled: true
                        acceptedButtons: Qt.NoButton
                        onEntered: toastCard.hovered = true
                        onExited: toastCard.hovered = false
                    }
                }
            }
        }
    }

    // ── 6) Vertical Metro OSD (volume / brightness / airplane flag) ───────────
    PanelWindow {
        visible: root.osdVisible || osdCard.x > -195
        anchors { top: true; left: true }
        margins.top: 24
        margins.left: 24
        implicitWidth: root.osdFlag.length > 0 ? 180 : 68
        implicitHeight: root.osdFlag.length > 0 ? 64 : 210
        color: "transparent"
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.exclusionMode: ExclusionMode.Ignore
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
        mask: Region {}

        Rectangle {
            id: osdCard
            width: parent.width
            height: parent.height
            x: root.osdVisible ? 0 : -200
            color: "#ee1b1b1b"
            border.width: 1
            border.color: "#333333"
            Behavior on x { NumberAnimation { duration: Theme.reduceMotion ? 0 : 220; easing.type: Easing.OutCubic } }

            // Flag OSD (airplane mode on/off)
            Text {
                visible: root.osdFlag.length > 0
                anchors.centerIn: parent
                text: (root.osdIcon === "air" ? "✈  " : "") + root.osdFlag
                color: "#ffffff"
                font.family: Theme.fontDisplay
                font.pixelSize: 14
            }

            // Vertical bar OSD (volume / brightness)
            Column {
                visible: root.osdFlag.length === 0
                anchors.centerIn: parent
                spacing: 12
                Text {
                    anchors.horizontalCenter: parent.horizontalCenter
                    text: root.osdIcon === "sun" ? "☀" : (root.osdIcon === "mute" ? "✕" : "♪")
                    color: "#ffffff"
                    font.pixelSize: 20
                }
                Rectangle {
                    anchors.horizontalCenter: parent.horizontalCenter
                    width: 10; height: 118
                    color: "#2b2b2b"
                    Rectangle {
                        anchors.bottom: parent.bottom
                        width: parent.width
                        height: Math.round(parent.height * (root.osdValue / 100))
                        color: Theme.accent
                        Behavior on height { NumberAnimation { duration: 100 } }
                    }
                }
                Text {
                    anchors.horizontalCenter: parent.horizontalCenter
                    text: String(root.osdValue)
                    color: "#ffffff"
                    font.family: Theme.fontDisplay
                    font.pixelSize: 20
                    font.weight: Font.ExtraLight
                }
            }
        }
    }
}
