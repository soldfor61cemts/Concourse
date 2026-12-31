//! Concourse Panorama Multitasking Engine (Windows Phone Panorama × Niri strip).
//!
//! Two modes share one unified horizontal strip:
//! - `PanoramaMode::Strip`: hold modifier + scroll to pan freely across all apps;
//!   releasing auto-scales the visible apps to fill the exact viewport split.
//! - `PanoramaMode::AltTab`: one primary app per screen (~84% width) with the next
//!   app peeking from the right edge (~16%), snapping the focused app fullscreen on release.

use serde::{Deserialize, Serialize};

use crate::anim::{Easing, Tween};
use crate::layout::Rect;

/// Subtle gap between app cards inside the Panorama strip (px).
pub const STRIP_GAP: u32 = 24;
/// Vertical header band reserved for the giant parallax Panorama title (px).
pub const PANORAMA_TITLE_BAND: u32 = 96;

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum PanoramaMode {
    Off,
    Strip,
    AltTab,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct PanoramaCard {
    pub window_id: u64,
    pub rect: Rect,
    pub peek_fraction: f32,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct PanoramaSnapshot {
    pub mode: PanoramaMode,
    pub scroll_x: f32,
    /// Parallax background title offset (moves at 0.28x strip speed for authentic WP7 depth).
    pub title_offset_x: f32,
    pub focused_index: usize,
    pub cards: Vec<PanoramaCard>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct PanoramaEngine {
    pub mode: PanoramaMode,
    pub scroll_x: Tween,
    pub focused_index: usize,
    pub card_width_ratio: f32,
}

impl Default for PanoramaEngine {
    fn default() -> Self {
        Self {
            mode: PanoramaMode::Off,
            scroll_x: Tween::fixed(0.0),
            focused_index: 0,
            card_width_ratio: 0.84,
        }
    }
}

impl PanoramaEngine {
    pub fn enter_strip(&mut self, current_idx: usize, viewport_w: u32, count: usize) {
        self.mode = PanoramaMode::Strip;
        self.card_width_ratio = 0.62;
        self.focused_index = current_idx.min(count.saturating_sub(1));
        let target = self.card_origin_x(self.focused_index, viewport_w);
        self.scroll_x.animate_to(target, 0.26, Easing::Turnstile);
    }

    pub fn enter_alt_tab(&mut self, next_idx: usize, viewport_w: u32, count: usize) {
        self.mode = PanoramaMode::AltTab;
        self.card_width_ratio = 0.84;
        self.focused_index = next_idx.min(count.saturating_sub(1));
        let target = self.card_origin_x(self.focused_index, viewport_w);
        self.scroll_x.animate_to(target, 0.24, Easing::Turnstile);
    }

    pub fn scroll_by(&mut self, delta_px: f32, viewport_w: u32, count: usize) {
        if self.mode == PanoramaMode::Off || count == 0 {
            return;
        }
        let max_scroll = self.card_origin_x(count.saturating_sub(1), viewport_w);
        let next = (self.scroll_x.target + delta_px).clamp(0.0, max_scroll);
        self.scroll_x.animate_to(next, 0.22, Easing::EaseOutCubic);
        let stride = self.card_stride(viewport_w).max(1.0);
        self.focused_index = ((next / stride).round() as usize).min(count.saturating_sub(1));
    }

    pub fn cycle_alt_tab(&mut self, dir: i32, viewport_w: u32, count: usize) {
        if count == 0 {
            return;
        }
        let n = count as i32;
        let idx = ((self.focused_index as i32 + dir).rem_euclid(n)) as usize;
        self.enter_alt_tab(idx, viewport_w, count);
    }

    /// Exit Panorama and return the window id(s) that should auto-scale into place.
    /// - `AltTab`: returns `[focused_id]` (one app, fullscreen).
    /// - `Strip`: returns up to 2 visible apps so they auto-scale to the exact split!
    pub fn release(&mut self, window_ids: &[u64]) -> Vec<u64> {
        let mode = self.mode;
        self.mode = PanoramaMode::Off;
        if window_ids.is_empty() {
            return Vec::new();
        }
        let idx = self.focused_index.min(window_ids.len() - 1);
        match mode {
            PanoramaMode::Off => vec![window_ids[idx]],
            PanoramaMode::AltTab => vec![window_ids[idx]],
            PanoramaMode::Strip => {
                if window_ids.len() >= 2 {
                    if idx + 1 < window_ids.len() {
                        vec![window_ids[idx], window_ids[idx + 1]]
                    } else {
                        vec![window_ids[idx - 1], window_ids[idx]]
                    }
                } else {
                    vec![window_ids[idx]]
                }
            }
        }
    }

    pub fn tick(&mut self, dt_secs: f32) {
        self.scroll_x.tick(dt_secs);
    }

    pub fn card_width(&self, viewport_w: u32) -> f32 {
        (viewport_w as f32) * self.card_width_ratio
    }

    pub fn card_stride(&self, viewport_w: u32) -> f32 {
        self.card_width(viewport_w) + (STRIP_GAP as f32)
    }

    pub fn card_origin_x(&self, idx: usize, viewport_w: u32) -> f32 {
        (idx as f32) * self.card_stride(viewport_w)
    }

    pub fn snapshot(&self, window_ids: &[u64], viewport_w: u32, viewport_h: u32) -> PanoramaSnapshot {
        let cw = self.card_width(viewport_w).round() as u32;
        let stride = self.card_stride(viewport_w);
        let top_y = PANORAMA_TITLE_BAND as i32;
        let card_h = viewport_h.saturating_sub(PANORAMA_TITLE_BAND + 28);
        let margin_left = 36.0_f32;
        let scroll = self.scroll_x.current;

        let cards = window_ids
            .iter()
            .enumerate()
            .map(|(i, &wid)| {
                let x = (margin_left + (i as f32) * stride - scroll).round() as i32;
                let right = x + cw as i32;
                let vis_left = x.max(0);
                let vis_right = right.min(viewport_w as i32);
                let vis_w = (vis_right - vis_left).max(0) as f32;
                let peek_fraction = if cw > 0 { vis_w / cw as f32 } else { 0.0 };
                PanoramaCard {
                    window_id: wid,
                    rect: Rect {
                        x,
                        y: top_y,
                        width: cw,
                        height: card_h,
                    },
                    peek_fraction,
                }
            })
            .collect();

        PanoramaSnapshot {
            mode: self.mode,
            scroll_x: scroll,
            title_offset_x: -scroll * 0.28,
            focused_index: self.focused_index,
            cards,
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn alt_tab_shows_primary_and_peek() {
        let mut pan = PanoramaEngine::default();
        let ids = [1, 2, 3];
        pan.enter_alt_tab(0, 1280, ids.len());
        pan.tick(0.5);
        let snap = pan.snapshot(&ids, 1280, 720);
        assert_eq!(snap.cards.len(), 3);
        assert!(snap.cards[0].peek_fraction > 0.95);
        assert!(snap.cards[1].peek_fraction > 0.05 && snap.cards[1].peek_fraction < 0.35);
    }

    #[test]
    fn strip_release_returns_two_visible_windows_for_split() {
        let mut pan = PanoramaEngine::default();
        let ids = [10, 20, 30];
        pan.enter_strip(0, 1280, ids.len());
        let picked = pan.release(&ids);
        assert_eq!(picked, vec![10, 20]);
    }

    #[test]
    fn alt_tab_release_returns_single_focused_window() {
        let mut pan = PanoramaEngine::default();
        let ids = [10, 20, 30];
        pan.enter_alt_tab(0, 1280, ids.len());
        pan.cycle_alt_tab(1, 1280, ids.len());
        let picked = pan.release(&ids);
        assert_eq!(picked, vec![20]);
    }

    #[test]
    fn parallax_title_moves_slower_than_cards() {
        let mut pan = PanoramaEngine::default();
        let ids = [1, 2, 3];
        pan.enter_strip(0, 1280, ids.len());
        pan.scroll_by(400.0, 1280, ids.len());
        pan.tick(0.5);
        let snap = pan.snapshot(&ids, 1280, 720);
        assert!((snap.title_offset_x - (-snap.scroll_x * 0.28)).abs() < 0.01);
    }
}
