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
        "tick":   "brightness-tick",
        "click":  "brightness-tick",
        "hover":  "brightness-tick",
        "scroll": "brightness-tick"
    })

    // Subtle volume profile so frequent micro-interactions stay quiet & pleasant
    readonly property var volumes: ({
        "brightness-tick": "0.18",
        "toggle":          "0.22",
        "startup":         "0.42",
        "lock":            "0.42",
        "unlock":          "0.42",
        "charger-in":      "0.45",
        "charger-out":     "0.45",
        "trash-empty":     "0.40",
        "notification":    "0.62",
        "error":           "0.58",
        "alarm":           "0.72"
    })

    // UI navigation/click/hover sounds removed per surfaces pass; keep system alerts & volume ticks.
    readonly property var mutedUiSounds: ({
        "press": true,
        "plane": true,
        "snap": true,
        "tick": true,
        "toggle": true,
        "click": true,
        "hover": true,
        "scroll": true
    })

    function play(name) {
        if (!Theme.soundsEnabled) return;
        if (mutedUiSounds[name]) return;
        const resolved = aliases[name] || name;
        const vol = volumes[resolved] || "0.30";
        const p1 = resolvedDir + resolved + ".wav";
        Quickshell.execDetached([
            "sh", "-c",
            "f=\"$1\"; v=\"$2\"; [ -f \"$f\" ] || exit 0; " +
            "(command -v pw-play >/dev/null && pw-play --volume=\"$v\" \"$f\") || " +
            "(command -v paplay >/dev/null && paplay \"$f\") || " +
            "(command -v aplay >/dev/null && aplay -q \"$f\") || true",
            "--", p1, vol
        ]);
    }
}
