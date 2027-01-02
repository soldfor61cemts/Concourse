// Concourse KWin 6 Event Bridge — pushes live window, desktop, and focus state to org.concourse.KWinBridge

var mru = [];

function recordMru(id) {
    if (!id) return;
    var next = [id];
    for (var i = 0; i < mru.length; i++) {
        if (mru[i] !== id) next.push(mru[i]);
    }
    if (next.length > 24) next.length = 24;
    mru = next;
}

function desktopIndex(desk) {
    var list = workspace.desktops || [];
    for (var i = 0; i < list.length; i++) {
        if (list[i] === desk) return i + 1;
    }
    return 1;
}

function isManaged(w) {
    if (!w) return false;
    if (!w.normalWindow) return false;
    if (w.skipTaskbar && !w.minimized) return false;
    var rc = (w.resourceClass || "").toString().toLowerCase();
    if (rc === "quickshell" || rc === "plasmashell" || rc === "kwin_wayland") return false;
    return true;
}

function pushState() {
    var wins = workspace.windowList ? workspace.windowList() : [];
    var active = workspace.activeWindow;
    var activeId = active ? String(active.internalId) : "";
    if (active && isManaged(active)) {
        recordMru(activeId);
    }

    var out = [];
    for (var i = 0; i < wins.length; i++) {
        var w = wins[i];
        if (!isManaged(w)) continue;
        var wid = String(w.internalId);
        var plane = 1;
        if (w.desktops && w.desktops.length > 0) {
            plane = desktopIndex(w.desktops[0]);
        }
        var g = w.frameGeometry || { x: 0, y: 0, width: 0, height: 0 };
        out.push({
            id: wid,
            title: String(w.caption || w.resourceClass || "window"),
            appId: String(w.resourceClass || w.resourceName || "app"),
            pid: Number(w.pid || 0),
            plane: plane,
            focused: (wid === activeId),
            minimized: Boolean(w.minimized),
            maximized: (w.maximizeMode === 3),
            isFloating: Boolean(w.dialog || w.utility || w.splash || w.toolbar),
            x: Math.round(g.x),
            y: Math.round(g.y),
            width: Math.round(g.width),
            height: Math.round(g.height)
        });
    }

    var area = workspace.clientArea(2 /* MaximizeArea */, workspace.activeScreen, workspace.currentDesktop);
    var payload = {
        activeWorkspace: desktopIndex(workspace.currentDesktop),
        desktopCount: (workspace.desktops || []).length || 3,
        activeId: activeId,
        mru: mru,
        area: {
            x: Math.round(area.x),
            y: Math.round(area.y),
            width: Math.round(area.width),
            height: Math.round(area.height)
        },
        windows: out
    };

    try {
        callDBus("org.concourse.KWinBridge", "/Bridge", "org.concourse.KWinBridge", "PushState", JSON.stringify(payload));
    } catch (e) {
        // Bridge daemon might be starting up
    }
}

function enforceConcourseFrameless(w) {
    if (!w) return;
    var rc = (w.resourceClass || "").toString().toLowerCase();
    var cap = (w.caption || "").toString().toLowerCase();
    if (rc.indexOf("concourse-") === 0 || cap.indexOf("— concourse") !== -1) {
        w.noBorder = true;
    }
}

function isPromptOrDialog(w) {
    if (!w) return false;
    if (w.dialog || w.utility || w.splash || w.toolbar || w.transient) return true;
    if (typeof w.resizeable !== "undefined" && !w.resizeable) return true;
    var rc = (w.resourceClass || "").toString().toLowerCase();
    var cap = (w.caption || "").toString().toLowerCase();
    if (rc.indexOf("concourse-dialog") !== -1 || rc.indexOf("dialog.py") !== -1 || rc.indexOf("file-portal") !== -1 || rc.indexOf("xdg-desktop-portal") !== -1 || rc === "quickshell") return true;
    if (cap.indexOf("picture-in-picture") !== -1 || cap.indexOf("picture in picture") !== -1) return true;
    if (cap.indexOf("save as") === 0 || cap.indexOf("save changes") === 0 ||
        cap.indexOf("open file") === 0 || cap.indexOf("open with") === 0 ||
        cap.indexOf("select folder") === 0 || cap.indexOf("opening ") === 0 ||
        cap.indexOf("screen sharing") !== -1) return true;
    return false;
}

function autoMaximizeWindow(w) {
    if (!w || !w.normalWindow) return;
    if (w.skipTaskbar || w.fullScreen) return;
    if (isPromptOrDialog(w)) return;
    try {
        w.setMaximize(true, true);
        workspace.activeWindow = w;
    } catch (e) {}
}

function attachWindow(w) {
    if (!w) return;
    enforceConcourseFrameless(w);
    autoMaximizeWindow(w);
    w.minimizedChanged.connect(pushState);
    w.captionChanged.connect(function() { enforceConcourseFrameless(w); pushState(); });
    w.desktopsChanged.connect(pushState);
    w.maximizedChanged.connect(pushState);
    pushState();
}

workspace.windowAdded.connect(attachWindow);
workspace.windowRemoved.connect(function(w) {
    if (w) {
        var id = String(w.internalId);
        mru = mru.filter(function(x) { return x !== id; });
    }
    pushState();
});
workspace.windowActivated.connect(function(w) {
    if (w && isManaged(w)) recordMru(String(w.internalId));
    pushState();
});
workspace.currentDesktopChanged.connect(pushState);

// Native KWin 6 global shortcuts routed cleanly to Concourse shell via org.concourse.KWinBridge
function fireAction(name) {
    try {
        callDBus("org.concourse.KWinBridge", "/Bridge", "org.concourse.KWinBridge", "ShellAction", name);
    } catch (e) {}
}

function switchPlane(idx) {
    var list = workspace.desktops || [];
    var target = list[idx - 1];
    if (target) workspace.currentDesktop = target;
}

if (typeof registerShortcut === "function") {
    // Core shell & window navigation
    registerShortcut("ConcourseDeck", "Concourse: Toggle Desktop", "Meta+D", function() { fireAction("toggleDesktop"); });
    registerShortcut("ConcourseTaskbar", "Concourse: Toggle Taskbar", "Meta+B", function() { fireAction("toggleTaskbar"); });
    registerShortcut("ConcourseQuickSettings", "Concourse: Quick Settings", "Meta+A", function() { fireAction("toggleQuickSettings"); });
    registerShortcut("ConcourseAppMenu", "Concourse: App Menu Drawer", "Meta+M", function() { fireAction("toggleAppMenu"); });
    registerShortcut("ConcourseSearch", "Concourse: Global Search", "Meta+Space", function() { fireAction("toggleSearch"); });
    registerShortcut("ConcourseSearchAlt", "Concourse: Global Search (Alt)", "Ctrl+Alt+Space", function() { fireAction("toggleSearch"); });
    registerShortcut("ConcourseCheatSheet", "Concourse: Shortcut Cheat Sheet", "Meta+/", function() { fireAction("toggleCheatSheet"); });
    registerShortcut("ConcourseClipboard", "Concourse: Clipboard History", "Meta+V", function() { fireAction("openClipboard"); });
    registerShortcut("ConcoursePanorama", "Concourse: Panorama Tasks", "Meta+Tab", function() { fireAction("toggleTasks"); });
    registerShortcut("ConcourseQuickAltTab", "Concourse: Quick Alt+Tab", "Alt+Tab", function() { fireAction("quickAltTab"); });
    registerShortcut("ConcourseCloseWindow", "Concourse: Close Active Window", "Meta+Q", function() {
        if (workspace.activeWindow) workspace.activeWindow.closeWindow();
    });

    // Capture
    registerShortcut("ConcourseScreenshot", "Concourse: Screenshot", "Print", function() { fireAction("screenshot"); });
    registerShortcut("ConcourseScreenshotAlt", "Concourse: Region Screenshot", "Meta+Shift+S", function() { fireAction("screenshotRegion"); });
    registerShortcut("ConcoursePipCorner", "Concourse: Toggle PiP Top/Bottom Corner", "Meta+Shift+P", function() { togglePipCorner(); });

    // Hardware Volume & Brightness keys -> Concourse vertical Metro OSD
    registerShortcut("ConcourseVolUp", "Concourse: Volume Up", "Volume Up", function() { fireAction("volumeUp"); });
    registerShortcut("ConcourseVolDown", "Concourse: Volume Down", "Volume Down", function() { fireAction("volumeDown"); });
    registerShortcut("ConcourseVolMute", "Concourse: Volume Mute", "Volume Mute", function() { fireAction("volumeMute"); });
    registerShortcut("ConcourseBriUp", "Concourse: Brightness Up", "Monitor Brightness Up", function() { fireAction("brightnessUp"); });
    registerShortcut("ConcourseBriDown", "Concourse: Brightness Down", "Monitor Brightness Down", function() { fireAction("brightnessDown"); });

    // Concourse Suite Apps (replaces KDE app defaults)
    registerShortcut("ConcourseTunnel", "Concourse: Open Tunnel", "Meta+Return", function() { fireAction("openTunnel"); });
    registerShortcut("ConcourseTunnelAlt", "Concourse: Open Tunnel (Alt)", "Ctrl+Alt+T", function() { fireAction("openTunnel"); });
    registerShortcut("ConcourseIndex", "Concourse: Open Index (Files)", "Meta+E", function() { fireAction("openIndex"); });
    registerShortcut("ConcourseControl", "Concourse: Open Control (Settings)", "Meta+I", function() { fireAction("openControl"); });
    registerShortcut("ConcourseManifest", "Concourse: Open Manifest (Notes)", "Meta+N", function() { fireAction("openManifest"); });
    registerShortcut("ConcoursePulse", "Concourse: Open Pulse (Music)", "Meta+P", function() { fireAction("openPulse"); });
    registerShortcut("ConcourseLens", "Concourse: Open Lens (Photos)", "Meta+G", function() { fireAction("openLens"); });
    registerShortcut("ConcourseChronos", "Concourse: Open Chronos (Time)", "Meta+C", function() { fireAction("openChronos"); });

    // Planes (virtual desktops 1-3)
    registerShortcut("ConcoursePlane1", "Concourse: Plane 01", "Meta+1", function() { switchPlane(1); });
    registerShortcut("ConcoursePlane2", "Concourse: Plane 02", "Meta+2", function() { switchPlane(2); });
    registerShortcut("ConcoursePlane3", "Concourse: Plane 03", "Meta+3", function() { switchPlane(3); });
}

// Universal PiP helpers: cursor proximity fade (works in every app) + Meta+Shift+P corner toggle
function isPipWindow(w) {
    if (!w) return false;
    var t = (w.caption || "").toLowerCase();
    return t.indexOf("picture-in-picture") !== -1 || t.indexOf("picture in picture") !== -1;
}

function togglePipCorner() {
    var wins = workspace.windowList ? workspace.windowList() : [];
    for (var i = 0; i < wins.length; i++) {
        var w = wins[i];
        if (!isPipWindow(w)) continue;
        var g = w.frameGeometry;
        var area = workspace.clientArea ? workspace.clientArea(KWin.PlacementArea, w.output || workspace.activeScreen, workspace.currentDesktop) : null;
        var sy = area ? area.y : 0;
        var sh = area ? area.height : 1080;
        var inBottom = (g.y + g.height / 2) > (sy + sh / 2);
        var nextY = inBottom ? (sy + 48) : (sy + sh - g.height - 24);
        w.frameGeometry = { x: g.x, y: nextY, width: g.width, height: g.height };
    }
}

if (typeof workspace.cursorPosChanged !== "undefined") {
    workspace.cursorPosChanged.connect(function() {
        var pos = workspace.cursorPos;
        var wins = workspace.windowList ? workspace.windowList() : [];
        for (var i = 0; i < wins.length; i++) {
            var w = wins[i];
            if (!isPipWindow(w)) continue;
            var g = w.frameGeometry;
            var pad = 16;
            var inside = (pos.x >= g.x - pad && pos.x <= g.x + g.width + pad &&
                          pos.y >= g.y - pad && pos.y <= g.y + g.height + pad);
            var target = (inside && !w.move && !w.resize) ? 0.25 : 1.0;
            if (Math.abs((w.opacity || 1.0) - target) > 0.01) {
                w.opacity = target;
            }
        }
    });
}

// Attach already-open windows on script load
var existing = workspace.windowList ? workspace.windowList() : [];
for (var j = 0; j < existing.length; j++) {
    attachWindow(existing[j]);
}
pushState();
