import QtQuick
import Quickshell.Io

/*
 * SystemMonitor.qml
 * Real Linux /proc/stat + /proc/meminfo polling for Live Monitor tile.
 */
Item {
    id: root

    property int cpuPercent: 0
    property int ramPercent: 0
    property var cpuHistory: [12, 16, 14, 22, 18, 25, 20, 28, 24, 19, 22, 26]

    property real _lastTotal: 0
    property real _lastIdle: 0

    FileView {
        id: statFile
        path: "/proc/stat"
        onLoaded: {
            const line = text().split("\n")[0];
            if (!line || !line.startsWith("cpu ")) return;
            const parts = line.trim().split(/\s+/).slice(1).map(Number);
            const idle = parts[3] + (parts[4] || 0);
            const total = parts.reduce((a, b) => a + b, 0);
            if (root._lastTotal > 0 && total > root._lastTotal) {
                const dt = total - root._lastTotal;
                const di = idle - root._lastIdle;
                const pct = Math.max(0, Math.min(100, Math.round((1 - di / dt) * 100)));
                root.cpuPercent = pct;
                let h = root.cpuHistory.slice(1);
                h.push(pct);
                root.cpuHistory = h;
            }
            root._lastTotal = total;
            root._lastIdle = idle;
        }
    }

    FileView {
        id: memFile
        path: "/proc/meminfo"
        onLoaded: {
            const t = text();
            const mTotal = t.match(/MemTotal:\s+(\d+)/);
            const mAvail = t.match(/MemAvailable:\s+(\d+)/);
            if (mTotal && mAvail) {
                const total = Number(mTotal[1]);
                const avail = Number(mAvail[1]);
                if (total > 0) {
                    root.ramPercent = Math.round(((total - avail) / total) * 100);
                }
            }
        }
    }

    Timer {
        interval: 3000
        running: true
        repeat: true
        triggeredOnStart: true
        onTriggered: {
            statFile.reload();
            memFile.reload();
        }
    }
}
