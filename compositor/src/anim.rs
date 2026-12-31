//! Custom Concourse animation engine (Metro / Zune / WP easing curves & tweens).

use serde::{Deserialize, Serialize};

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Easing {
    Linear,
    /// Snappy Zune/WP deceleration for tile-to-window expansion.
    EaseOutExpo,
    /// Silky deceleration for push side drawer & split divider morphs.
    EaseOutCubic,
    /// Subtle turnstile settle curve for horizontal Plane switches.
    Turnstile,
}

impl Easing {
    pub fn sample(self, t: f32) -> f32 {
        let u = t.clamp(0.0, 1.0);
        match self {
            Self::Linear => u,
            Self::EaseOutExpo => {
                if u >= 1.0 {
                    1.0
                } else {
                    1.0 - 2.0_f32.powf(-10.0 * u)
                }
            }
            Self::EaseOutCubic => {
                let inv = 1.0 - u;
                1.0 - inv * inv * inv
            }
            Self::Turnstile => {
                // Fast initial swing with smooth expo tail
                let inv = 1.0 - u;
                1.0 - inv.powf(4.2)
            }
        }
    }
}

#[derive(Debug, Clone, Copy, Serialize, Deserialize)]
pub struct Tween {
    pub start: f32,
    pub target: f32,
    pub current: f32,
    pub elapsed: f32,
    pub duration: f32,
    pub easing: Easing,
}

impl Default for Tween {
    fn default() -> Self {
        Self::fixed(0.0)
    }
}

impl Tween {
    pub fn fixed(value: f32) -> Self {
        Self {
            start: value,
            target: value,
            current: value,
            elapsed: 1.0,
            duration: 0.0,
            easing: Easing::Linear,
        }
    }

    pub fn animate_to(&mut self, target: f32, duration_secs: f32, easing: Easing) {
        if (self.target - target).abs() < 0.001 && self.is_done() {
            return;
        }
        if duration_secs <= 0.0 {
            *self = Self::fixed(target);
            return;
        }
        self.start = self.current;
        self.target = target;
        self.elapsed = 0.0;
        self.duration = duration_secs;
        self.easing = easing;
    }

    pub fn tick(&mut self, dt_secs: f32) {
        if self.is_done() {
            self.current = self.target;
            return;
        }
        self.elapsed = (self.elapsed + dt_secs.max(0.0)).min(self.duration);
        let t = if self.duration <= 0.0 {
            1.0
        } else {
            self.elapsed / self.duration
        };
        let eased = self.easing.sample(t);
        self.current = self.start + (self.target - self.start) * eased;
    }

    pub fn is_done(&self) -> bool {
        self.duration <= 0.0 || self.elapsed >= self.duration
    }
}

/// Per-window animated visual transform used by renderers and IPC `frame_state`.
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct WindowAnim {
    pub x: Tween,
    pub y: Tween,
    pub width: Tween,
    pub height: Tween,
    pub opacity: Tween,
    pub scale: Tween,
    /// Full-height left side drawer width in px (smoothly pushes client surface right).
    pub drawer_width: Tween,
}

impl WindowAnim {
    pub fn new_entering(x: f32, y: f32, w: f32, h: f32) -> Self {
        let mut opacity = Tween::fixed(0.0);
        opacity.animate_to(1.0, 0.28, Easing::EaseOutExpo);
        let mut scale = Tween::fixed(0.90);
        scale.animate_to(1.0, 0.32, Easing::EaseOutExpo);
        Self {
            x: Tween::fixed(x),
            y: Tween::fixed(y),
            width: Tween::fixed(w),
            height: Tween::fixed(h),
            opacity,
            scale,
            drawer_width: Tween::fixed(0.0),
        }
    }

    pub fn animate_rect(&mut self, x: f32, y: f32, w: f32, h: f32, duration_secs: f32) {
        self.x.animate_to(x, duration_secs, Easing::EaseOutCubic);
        self.y.animate_to(y, duration_secs, Easing::EaseOutCubic);
        self.width.animate_to(w, duration_secs, Easing::EaseOutCubic);
        self.height.animate_to(h, duration_secs, Easing::EaseOutCubic);
    }

    pub fn animate_drawer(&mut self, open: bool, drawer_max_w: f32) {
        self.drawer_width.animate_to(
            if open { drawer_max_w } else { 0.0 },
            0.24,
            Easing::EaseOutCubic,
        );
    }

    pub fn tick(&mut self, dt_secs: f32) {
        self.x.tick(dt_secs);
        self.y.tick(dt_secs);
        self.width.tick(dt_secs);
        self.height.tick(dt_secs);
        self.opacity.tick(dt_secs);
        self.scale.tick(dt_secs);
        self.drawer_width.tick(dt_secs);
    }

    pub fn is_animating(&self) -> bool {
        !self.x.is_done()
            || !self.y.is_done()
            || !self.width.is_done()
            || !self.height.is_done()
            || !self.opacity.is_done()
            || !self.scale.is_done()
            || !self.drawer_width.is_done()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn easings_respect_endpoints() {
        for e in [
            Easing::Linear,
            Easing::EaseOutExpo,
            Easing::EaseOutCubic,
            Easing::Turnstile,
        ] {
            assert!((e.sample(0.0) - 0.0).abs() < 1e-4);
            assert!((e.sample(1.0) - 1.0).abs() < 1e-4);
            assert!(e.sample(0.5) >= 0.5);
        }
    }

    #[test]
    fn tween_converges_cleanly() {
        let mut tw = Tween::fixed(0.0);
        tw.animate_to(264.0, 0.24, Easing::EaseOutCubic);
        tw.tick(0.12);
        assert!(tw.current > 150.0 && tw.current < 264.0);
        tw.tick(0.20);
        assert!((tw.current - 264.0).abs() < 0.001);
        assert!(tw.is_done());
    }

    #[test]
    fn window_enter_animation_expands_from_cube() {
        let mut wa = WindowAnim::new_entering(0.0, 0.0, 1280.0, 720.0);
        assert!(wa.scale.current < 0.95);
        assert!(wa.opacity.current < 0.1);
        wa.tick(0.4);
        assert!((wa.scale.current - 1.0).abs() < 0.001);
        assert!((wa.opacity.current - 1.0).abs() < 0.001);
    }
}
