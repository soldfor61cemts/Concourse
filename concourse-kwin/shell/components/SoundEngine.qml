pragma Singleton
import QtQuick
import Quickshell

/*
 * SoundEngine.qml
 * Plays crisp Concourse UI micro-sounds asynchronously via PipeWire/Pulse/ALSA.
 * Checks both resolved QML path and /mnt/metro/shell/sounds/ fallback.
 */
QtObject {
    id: root

    readonly property string resolvedDir: Qt.resolvedUrl("../sounds/").toString().replace(/^file:\/\//, "")
    readonly property var aliases: ({
        "notify": "notification",
        "press":  "toggle",
        "plane":  "toggle",
        "snap":   "toggle",
        "tick":   "brightness-tick"
    })

    function play(name) {
        if (!Theme.soundsEnabled) return;
        const resolved = aliases[name] || name;
        const p1 = resolvedDir + resolved + ".wav";
        const p2 = "/mnt/metro/shell/sounds/" + resolved + ".wav";
        Quickshell.execDetached([
            "sh", "-c",
            "f=\"$1\"; [ -f \"$f\" ] || f=\"$2\"; [ -f \"$f\" ] || exit 0; " +
            "(command -v pw-play >/dev/null && pw-play \"$f\") || " +
            "(command -v paplay >/dev/null && paplay \"$f\") || " +
            "(command -v aplay >/dev/null && aplay -q \"$f\") || true",
            "--", p1, p2
        ]);
    }
}
