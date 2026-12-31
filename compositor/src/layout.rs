//! Concourse spatial layout, universal SSD header, and pushing side-drawer geometry.

use serde::{Deserialize, Serialize};

/// Height of the universal Concourse server-side window header (px).
pub const HEADER_HEIGHT: u32 = 44;
/// Width of the universal full-height left side drawer when open (px).
pub const DRAWER_WIDTH: u32 = 264;
/// Crisp sharp divider thickness between split panes (px).
pub const DIVIDER_PX: u32 = 2;

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub struct Rect {
    pub x: i32,
    pub y: i32,
    pub width: u32,
    pub height: u32,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum HeaderAction {
    AppName,
    Minimize,
    Close,
    Drag,
    None,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct FrameGeometry {
    /// Outer window frame rect (including universal header).
    pub outer: Rect,
    /// Universal SSD header rect.
    pub header: Rect,
    /// Left pushing side drawer rect (width 0 when closed, animates to DRAWER_WIDTH).
    pub drawer: Rect,
    /// Client surface rect — shifted RIGHT by `drawer.width`!
    pub client: Rect,
}

/// Computes outer -> header -> drawer -> pushed-client rects for a window frame.
pub fn compute_frame_geometry(outer: Rect, is_ssd: bool, drawer_w: u32) -> FrameGeometry {
    let hdr_h = if is_ssd { HEADER_HEIGHT.min(outer.height) } else { 0 };
    let header = Rect {
        x: outer.x,
        y: outer.y,
        width: outer.width,
        height: hdr_h,
    };
    let body_y = outer.y + hdr_h as i32;
    let body_h = outer.height.saturating_sub(hdr_h);
    let clamped_dw = drawer_w.min(outer.width.saturating_sub(120));
    let drawer = Rect {
        x: outer.x,
        y: body_y,
        width: clamped_dw,
        height: body_h,
    };
    let client = Rect {
        x: outer.x + clamped_dw as i32,
        y: body_y,
        width: outer.width.saturating_sub(clamped_dw),
        height: body_h,
    };
    FrameGeometry {
        outer,
        header,
        drawer,
        client,
    }
}

/// Hit-tests a pointer coordinate `(px, py)` relative to a window's outer rect.
pub fn hit_test_header(outer_w: u32, px: i32, py: i32) -> HeaderAction {
    if py < 0 || py >= HEADER_HEIGHT as i32 || px < 0 || px >= outer_w as i32 {
        return HeaderAction::None;
    }
    let w = outer_w as i32;
    // Top-right close button (×): last 36px
    if px >= w - 40 && px < w - 12 {
        return HeaderAction::Close;
    }
    // Top-right minimize button (–): just left of close
    if px >= w - 72 && px < w - 44 {
        return HeaderAction::Minimize;
    }
    // Top-left clickable app name triggers the universal pushing side drawer
    if px >= 14 && px < 190 {
        return HeaderAction::AppName;
    }
    HeaderAction::Drag
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub enum SplitLayout {
    Single {
        window_id: u64,
    },
    Horizontal {
        left_id: u64,
        right_id: u64,
        /// Fraction allocated to left pane, clamped to [0.2, 0.8].
        ratio: f32,
        divider_px: u32,
    },
    /// 3-app layout: 1+2 Master-Stack on 16:9, or 3 equal columns on ultrawide (aspect >= 2.0).
    Triple {
        primary_id: u64,
        top_right_id: u64,
        bottom_right_id: u64,
        ratio: f32,
        divider_px: u32,
    },
}

impl SplitLayout {
    pub fn clamp_ratio(ratio: f32) -> f32 {
        ratio.clamp(0.2, 0.8)
    }

    pub fn horizontal(left_id: u64, right_id: u64, ratio: f32) -> Self {
        Self::Horizontal {
            left_id,
            right_id,
            ratio: Self::clamp_ratio(ratio),
            divider_px: DIVIDER_PX,
        }
    }

    pub fn compute_rects(&self, viewport_w: u32, viewport_h: u32) -> Vec<(u64, Rect)> {
        match *self {
            Self::Single { window_id } => vec![(
                window_id,
                Rect {
                    x: 0,
                    y: 0,
                    width: viewport_w,
                    height: viewport_h,
                },
            )],
            Self::Horizontal {
                left_id,
                right_id,
                ratio,
                divider_px,
            } => {
                let usable = viewport_w.saturating_sub(divider_px);
                let left_w = ((usable as f32) * Self::clamp_ratio(ratio)).round() as u32;
                let right_w = usable.saturating_sub(left_w);
                vec![
                    (
                        left_id,
                        Rect {
                            x: 0,
                            y: 0,
                            width: left_w,
                            height: viewport_h,
                        },
                    ),
                    (
                        right_id,
                        Rect {
                            x: (left_w + divider_px) as i32,
                            y: 0,
                            width: right_w,
                            height: viewport_h,
                        },
                    ),
                ]
            }
            Self::Triple {
                primary_id,
                top_right_id,
                bottom_right_id,
                ratio,
                divider_px,
            } => {
                let aspect = viewport_w as f32 / viewport_h.max(1) as f32;
                if aspect >= 2.0 {
                    // Ultrawide: 3 equal vertical columns
                    let usable = viewport_w.saturating_sub(divider_px * 2);
                    let w = usable / 3;
                    let w_last = usable.saturating_sub(w * 2);
                    vec![
                        (primary_id, Rect { x: 0, y: 0, width: w, height: viewport_h }),
                        (top_right_id, Rect { x: (w + divider_px) as i32, y: 0, width: w, height: viewport_h }),
                        (bottom_right_id, Rect { x: ((w + divider_px) * 2) as i32, y: 0, width: w_last, height: viewport_h }),
                    ]
                } else {
                    // Standard 16:9: 1+2 Master-Stack (50% left, top/bottom 50% right)
                    let usable_w = viewport_w.saturating_sub(divider_px);
                    let left_w = ((usable_w as f32) * Self::clamp_ratio(ratio)).round() as u32;
                    let right_w = usable_w.saturating_sub(left_w);
                    let usable_h = viewport_h.saturating_sub(divider_px);
                    let top_h = usable_h / 2;
                    let bot_h = usable_h.saturating_sub(top_h);
                    let rx = (left_w + divider_px) as i32;
                    vec![
                        (primary_id, Rect { x: 0, y: 0, width: left_w, height: viewport_h }),
                        (top_right_id, Rect { x: rx, y: 0, width: right_w, height: top_h }),
                        (bottom_right_id, Rect { x: rx, y: (top_h + divider_px) as i32, width: right_w, height: bot_h }),
                    ]
                }
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn single_fills_viewport() {
        let layout = SplitLayout::Single { window_id: 42 };
        let rects = layout.compute_rects(1920, 1080);
        assert_eq!(rects.len(), 1);
        assert_eq!(rects[0].0, 42);
        assert_eq!(
            rects[0].1,
            Rect {
                x: 0,
                y: 0,
                width: 1920,
                height: 1080
            }
        );
    }

    #[test]
    fn horizontal_split_respects_ratio_and_divider() {
        let layout = SplitLayout::horizontal(1, 2, 0.5);
        let rects = layout.compute_rects(1280, 720);
        assert_eq!(rects.len(), 2);
        assert_eq!(rects[0].1.width, 639);
        assert_eq!(rects[1].1.x, 641);
        assert_eq!(rects[1].1.width, 639);
    }

    #[test]
    fn drawer_pushes_client_surface_right() {
        let outer = Rect {
            x: 0,
            y: 0,
            width: 1280,
            height: 720,
        };
        let geom = compute_frame_geometry(outer, true, DRAWER_WIDTH);
        assert_eq!(geom.header.height, HEADER_HEIGHT);
        assert_eq!(geom.drawer.width, DRAWER_WIDTH);
        assert_eq!(geom.client.x, DRAWER_WIDTH as i32);
        assert_eq!(geom.client.width, 1280 - DRAWER_WIDTH);
        assert_eq!(geom.client.height, 720 - HEADER_HEIGHT);
    }

    #[test]
    fn header_hit_test_detects_controls_and_app_name() {
        assert_eq!(hit_test_header(1280, 40, 20), HeaderAction::AppName);
        assert_eq!(hit_test_header(1280, 1260, 20), HeaderAction::Close);
        assert_eq!(hit_test_header(1280, 1220, 20), HeaderAction::Minimize);
        assert_eq!(hit_test_header(1280, 600, 20), HeaderAction::Drag);
        assert_eq!(hit_test_header(1280, 600, 100), HeaderAction::None);
    }

    #[test]
    fn triple_master_stack_and_ultrawide_columns() {
        let layout = SplitLayout::Triple {
            primary_id: 1,
            top_right_id: 2,
            bottom_right_id: 3,
            ratio: 0.5,
            divider_px: DIVIDER_PX,
        };
        // 16:9 -> 1+2 Master-Stack
        let std_rects = layout.compute_rects(1280, 720);
        assert_eq!(std_rects.len(), 3);
        assert_eq!(std_rects[0].1.height, 720);
        assert_eq!(std_rects[1].1.x, std_rects[2].1.x);
        assert!(std_rects[2].1.y > std_rects[1].1.y);
        // Ultrawide -> 3 vertical columns
        let uw_rects = layout.compute_rects(2560, 1080);
        assert_eq!(uw_rects.len(), 3);
        assert_eq!(uw_rects[0].1.height, 1080);
        assert_eq!(uw_rects[1].1.height, 1080);
        assert_eq!(uw_rects[2].1.height, 1080);
    }

    #[test]
    fn ratio_is_clamped_safely() {
        let layout = SplitLayout::horizontal(10, 20, 0.99);
        let rects = layout.compute_rects(1002, 600);
        assert_eq!(rects[0].1.width, 800);
        assert_eq!(rects[1].1.width, 200);
    }
}
