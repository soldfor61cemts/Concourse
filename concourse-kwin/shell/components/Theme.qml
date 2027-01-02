pragma Singleton
import QtQuick

QtObject {
    id: root

    // Live user-adjustable preferences
    property string themeMode: "dark"      // "dark" | "light"
    property string accentName: "emerald"  // cyan, cobalt, teal, emerald, lime, amber, crimson, magenta, violet, steel
    property bool dense: false
    property bool reduceMotion: false
    property bool soundsEnabled: true
    property bool glassMode: true          // Refined glossy/aero-meets-metro sheen
    property string deckStyle: "minimal"   // "minimal" | "prism" (jewel-toned glossy secondary theme)
    property string deckLayout: "panorama"  // "panorama" (default 5-row horizontal strip) | "classic" (4-col grid)
    property bool clock24h: true
    property bool clockShowSeconds: false
    readonly property bool isPrism: deckStyle === "prism"
    readonly property bool isPanoramaDeck: deckLayout === "panorama"
    property string wallpaperPath: ""      // Optional user wallpaper path for General Desktop
    // Top bar / dock behavior ("overlay" = full-bleed screen, floats on top; "push" = reserves 36px)
    property string barMode: "overlay"
    // "deck" = visible on Deck/Desktop + top-edge hover; "always" = always visible
    property string barVisibility: "deck"

    // Tile geometry
    readonly property int tileUnit: dense ? 68 : 82
    readonly property int tileGap: dense ? 6 : 8

    // Typography (unified installed Metro-style Open Sans family)
    readonly property string fontDisplay: "Open Sans"
    readonly property string fontUi: "Open Sans"
    readonly property string fontMono: "Noto Sans Mono"

    // Consistent type scale (nothing under 12px)
    readonly property int typeSm: 12
    readonly property int typeMd: 14
    readonly property int typeLg: 20
    readonly property int typeXl: 28
    readonly property int typeDisplay: 64

    // Metro accent map
    readonly property var accents: [
        { id: "cyan",    hex: "#1ba1e2" },
        { id: "cobalt",  hex: "#0050ef" },
        { id: "teal",    hex: "#00aba9" },
        { id: "emerald", hex: "#008a00" },
        { id: "lime",    hex: "#8cbf26" },
        { id: "amber",   hex: "#f0a30a" },
        { id: "crimson", hex: "#e51400" },
        { id: "magenta", hex: "#d80073" },
        { id: "violet",  hex: "#6a00ff" },
        { id: "steel",   hex: "#647687" }
    ]

    readonly property color accent: {
        for (let i = 0; i < accents.length; i++) {
            if (accents[i].id === accentName) return accents[i].hex;
        }
        return "#1ba1e2";
    }
    // High-contrast shade for accent-colored TEXT on dark/light backgrounds (keeps raw accent for fills!)
    readonly property color accentText: {
        if (accentName === "violet") return isDark ? "#b380ff" : "#5600d6";
        return accent;
    }

    // Surface palette (authentic WP/Zune pure black, midnight-navy Prism, or crisp light)
    readonly property bool isDark: themeMode === "dark"
    readonly property color bg: isDark ? (isPrism ? "#0b101b" : "#000000") : (isPrism ? "#eef2f8" : "#f4f4f4")
    readonly property color bgElev: isDark ? (isPrism ? "#131b2b" : "#111111") : "#ffffff"
    readonly property color bgHover: isDark ? (isPrism ? "#1d2940" : "#222222") : (isPrism ? "#d8e1f0" : "#dcdcdc")
    readonly property color barBg: isDark ? (isPrism ? "#e60b101b" : "#e6000000") : "#e6f4f4f4"
    readonly property color fg: isDark ? "#ffffff" : "#111111"
    readonly property color fgMuted: isDark ? (isPrism ? "#b4c2d8" : "#9a9a9a") : "#555555"
    readonly property color fgDim: isDark ? (isPrism ? "#8e9eb8" : "#888888") : "#666666"
    readonly property color border: isDark ? (isPrism ? "#26344d" : "#2a2a2a") : (isPrism ? "#c3cfe3" : "#d0d0d0")
    readonly property color borderStrong: isDark ? (isPrism ? "#3d5278" : "#444444") : (isPrism ? "#8fa3c4" : "#a8a8a8")
    readonly property color watermark: isDark ? "#0dffffff" : "#0b000000"
    readonly property color tileNeutral: isDark ? (isPrism ? "#172133" : "#1b1b1b") : (isPrism ? "#e1e8f2" : "#e2e2e2")
    readonly property color tileOutline: isDark ? (isPrism ? "#55ffffff" : "#33ffffff") : "#26000000"

    // Fixed semantic tile colors
    readonly property color cCyan: "#0089c7"
    readonly property color cCobalt: "#0050ef"
    readonly property color cTeal: "#00aba9"
    readonly property color cEmerald: "#008a00"
    readonly property color cAmber: "#b87300"
    readonly property color cCrimson: "#e51400"
    readonly property color cMagenta: "#d80073"
    readonly property color cViolet: "#6a00ff"
    readonly property color cSteel: "#647687"
    readonly property color cLime: "#5a7d00"

    // Animation durations (Zune/WP feel)
    readonly property int speedFast: reduceMotion ? 0 : 150
    readonly property int speedMed: reduceMotion ? 0 : 300
    readonly property int speedSlow: reduceMotion ? 0 : 480
}
