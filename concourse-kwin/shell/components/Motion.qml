pragma Singleton
import QtQuick

/*
 * Motion.qml — Shared Metro motion tokens matching metro-motion.html
 * - settle bezier: cubic-bezier(0.1, 0.9, 0.2, 1.0)
 * - turnOut bezier: cubic-bezier(0.6, 0.0, 1.0, 0.6)
 */
QtObject {
    id: root

    readonly property var settleCurve: [0.1, 0.9, 0.2, 1.0, 1.0, 1.0]
    readonly property var turnOutCurve: [0.6, 0.0, 1.0, 0.6, 1.0, 1.0]
    readonly property var appGrowCurve: [0.2, 0.8, 0.2, 1.0, 1.0, 1.0]

    // Press tilt parameters
    readonly property int tiltMs: 160
    readonly property real tiltScale: 0.96
    readonly property real dragCancelPx: 8.0

    // Turnstile parameters (for next step)
    readonly property int turnOutMs: 240
    readonly property int turnInMs: 430
    readonly property real turnOutDeg: 82.0
    readonly property real turnInDeg: -72.0
    readonly property real turnStaggerPerPx: 0.09

    // App open grow
    readonly property int appGrowMs: 380
    readonly property int appGrowDelayMs: 90
    readonly property int splashSlideMs: 420
    readonly property int splashSlideStaggerMs: 45
    readonly property real splashSlideOffsetPx: 90.0

    // Live tile flip
    readonly property int liveFlipIntervalMs: 2600
    readonly property int liveFlipDurationMs: 620

    // Magnetic hover push (concourse-surfaces.html)
    readonly property int hoverPushMs: 180
    readonly property real hoverGrowPx: 12.0
    readonly property real hoverPushRadius: 320.0
    readonly property real hoverPushMaxPx: 9.0
    readonly property real hoverShrinkMax: 0.04

    function calcHoverPush(cx, cy, w, h, hcx, hcy, hw, hh, isSelf) {
        if (Theme.reduceMotion || hcx < -900) {
            return { tx: 0, ty: 0, scale: 1.0, z: 0 };
        }
        if (isSelf) {
            return {
                tx: 0,
                ty: 0,
                scale: 1.0 + hoverGrowPx / Math.max(1, Math.max(w, h)),
                z: 4
            };
        }
        const dx = cx - hcx;
        const dy = cy - hcy;
        const d = Math.hypot(dx, dy);
        if (d <= 0.1 || d >= hoverPushRadius) {
            return { tx: 0, ty: 0, scale: 1.0, z: 0 };
        }
        const k = Math.max(0, 1.0 - d / hoverPushRadius);
        return {
            tx: (dx / d) * hoverPushMaxPx * k,
            ty: (dy / d) * hoverPushMaxPx * k,
            scale: 1.0 - hoverShrinkMax * k,
            z: 0
        };
    }

    function tiltMaxDeg(width) {
        return width > 200 ? 11.0 : 17.0;
    }

    function calcTilt(localX, localY, width, height) {
        if (Theme.reduceMotion || width <= 0 || height <= 0) {
            return { rx: 0, ry: 0, scale: 1.0 };
        }
        const px = Math.max(-0.5, Math.min(0.5, (localX / width) - 0.5));
        const py = Math.max(-0.5, Math.min(0.5, (localY / height) - 0.5));
        const k = tiltMaxDeg(width);
        return {
            rx: -py * k * 2.0,
            ry:  px * k * 2.0,
            scale: tiltScale
        };
    }
}
