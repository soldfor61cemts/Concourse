pragma Singleton
import QtQuick
import Quickshell

/*
 * SoundEngine.qml
 * Plays crisp Concourse UI micro-sounds asynchronously via PipeWire/Pulse/ALSA.
 * Resolves paths directly relative to this shell's own directory.
 */
QtObject {
    id: root

    readonly property string resolvedDir: ((Quickshell.env("CONCOURSE_SHELL") || String(Quickshell.shellDir || "")).replace(/^file:\/\//, "").replace(/\/$/, "")) + "/sounds/"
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
        Quickshell.execDetached([
            "sh", "-c",
            "f=\"$1\"; [ -f \"$f\" ] || exit 0; " +
            "(command -v pw-play >/dev/null && pw-play \"$f\") || " +
            "(command -v paplay >/dev/null && paplay \"$f\") || " +
            "(command -v aplay >/dev/null && aplay -q \"$f\") || true",
            "--", p1
        ]);
    }
}
