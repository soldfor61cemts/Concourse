//! Concourse compositor state: Planes, windows, universal SSD headers, push drawers, and animations.

use serde::{Deserialize, Serialize};

use crate::anim::{Easing, Tween, WindowAnim};
use crate::layout::{compute_frame_geometry, FrameGeometry, Rect, SplitLayout, DRAWER_WIDTH};
use crate::panorama::{PanoramaEngine, PanoramaMode, PanoramaSnapshot};

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct WindowEntry {
    pub id: u64,
    pub title: String,
    pub app_id: String,
    pub plane: u32,
    pub focused: bool,
    pub minimized: bool,
    pub pinned_top: bool,
    /// Server-side Concourse header drawn by the compositor (true for all non-CSD apps).
    pub is_ssd: bool,
    /// Universal left pushing side drawer open state.
    pub drawer_open: bool,
    #[serde(skip)]
    pub anim: Option<WindowAnim>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct RenderedWindowFrame {
    pub id: u64,
    pub title: String,
    pub app_id: String,
    pub plane: u32,
    pub focused: bool,
    pub pinned_top: bool,
    pub drawer_open: bool,
    pub opacity: f32,
    pub scale: f32,
    pub geometry: FrameGeometry,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct MenuEntry {
    pub id: String,
    pub label: String,
    pub checked: Option<bool>,
    pub separator_before: bool,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct OutputMode {
    pub width: u32,
    pub height: u32,
    pub refresh_hz: u32,
    pub scale: f32,
}

impl Default for OutputMode {
    fn default() -> Self {
        Self {
            width: 1280,
            height: 720,
            refresh_hz: 60,
            scale: 1.0,
        }
    }
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct ConcourseState {
    pub active_plane: u32,
    pub next_window_id: u64,
    pub windows: Vec<WindowEntry>,
    pub split: Option<SplitLayout>,
    pub output: OutputMode,
    #[serde(skip)]
    pub plane_offset_x: Tween,
    #[serde(skip)]
    pub panorama: PanoramaEngine,
}

impl Default for ConcourseState {
    fn default() -> Self {
        Self {
            active_plane: 1,
            next_window_id: 1,
            windows: Vec::new(),
            split: None,
            output: OutputMode::default(),
            plane_offset_x: Tween::fixed(0.0),
            panorama: PanoramaEngine::default(),
        }
    }
}

impl ConcourseState {
    pub fn spawn_window(&mut self, title: impl Into<String>, app_id: impl Into<String>) -> u64 {
        let id = self.next_window_id;
        self.next_window_id += 1;
        for w in &mut self.windows {
            w.focused = false;
        }
        let app_id_str = app_id.into();
        // Concourse apps draw their own integrated AppHeader + push drawer;
        // non-Concourse apps automatically receive the compositor's universal SSD titlebar!
        let is_ssd = !app_id_str.starts_with("concourse-");
        let anim = WindowAnim::new_entering(
            0.0,
            0.0,
            self.output.width as f32,
            self.output.height as f32,
        );
        self.windows.push(WindowEntry {
            id,
            title: title.into(),
            app_id: app_id_str,
            plane: self.active_plane,
            focused: true,
            minimized: false,
            pinned_top: false,
            is_ssd,
            drawer_open: false,
            anim: Some(anim),
        });
        self.sync_animation_targets();
        id
    }

    pub fn switch_plane(&mut self, plane: u32) {
        let next = plane.clamp(1, 9);
        if next != self.active_plane {
            let dir = if next > self.active_plane { 1.0 } else { -1.0 };
            self.plane_offset_x = Tween::fixed(dir * (self.output.width as f32) * 0.35);
            self.plane_offset_x
                .animate_to(0.0, 0.30, Easing::Turnstile);
            self.active_plane = next;
            self.split = None;
            self.sync_animation_targets();
        }
    }

    pub fn focus_window(&mut self, id: u64) -> bool {
        let mut found = false;
        let mut target_plane = self.active_plane;
        for w in &mut self.windows {
            if w.id == id {
                w.focused = true;
                w.minimized = false;
                target_plane = w.plane;
                found = true;
            } else {
                w.focused = false;
            }
        }
        if found && target_plane != self.active_plane {
            self.switch_plane(target_plane);
        }
        self.sync_animation_targets();
        found
    }

    pub fn close_window(&mut self, id: u64) -> bool {
        let before = self.windows.len();
        self.windows.retain(|w| w.id != id);
        match self.split {
            Some(SplitLayout::Horizontal { left_id, right_id, .. }) => {
                if left_id == id || right_id == id {
                    self.split = None;
                }
            }
            Some(SplitLayout::Triple { primary_id, top_right_id, bottom_right_id, .. }) => {
                if primary_id == id {
                    self.split = Some(SplitLayout::horizontal(top_right_id, bottom_right_id, 0.5));
                } else if top_right_id == id {
                    self.split = Some(SplitLayout::horizontal(primary_id, bottom_right_id, 0.5));
                } else if bottom_right_id == id {
                    self.split = Some(SplitLayout::horizontal(primary_id, top_right_id, 0.5));
                }
            }
            _ => {}
        }
        self.sync_animation_targets();
        before != self.windows.len()
    }

    pub fn toggle_drawer(&mut self, id: u64) -> Option<bool> {
        let w = self.windows.iter_mut().find(|w| w.id == id)?;
        w.drawer_open = !w.drawer_open;
        let anim = w.anim.get_or_insert_with(|| {
            WindowAnim::new_entering(0.0, 0.0, self.output.width as f32, self.output.height as f32)
        });
        anim.animate_drawer(w.drawer_open, DRAWER_WIDTH as f32);
        Some(w.drawer_open)
    }

    pub fn toggle_minimize(&mut self, id: u64) -> Option<bool> {
        let w = self.windows.iter_mut().find(|w| w.id == id)?;
        w.minimized = !w.minimized;
        if w.minimized {
            w.focused = false;
        }
        let state = w.minimized;
        self.sync_animation_targets();
        Some(state)
    }

    pub fn toggle_pin(&mut self, id: u64) -> Option<bool> {
        let w = self.windows.iter_mut().find(|w| w.id == id)?;
        w.pinned_top = !w.pinned_top;
        Some(w.pinned_top)
    }

    pub fn move_to_plane(&mut self, id: u64, plane: u32) -> bool {
        if let Some(w) = self.windows.iter_mut().find(|w| w.id == id) {
            w.plane = plane.clamp(1, 9);
            self.sync_animation_targets();
            true
        } else {
            false
        }
    }

    pub fn set_split(&mut self, left_id: u64, right_id: u64, ratio: f32) -> bool {
        let has_left = self.windows.iter().any(|w| w.id == left_id);
        let has_right = self.windows.iter().any(|w| w.id == right_id);
        if !has_left || !has_right || left_id == right_id {
            return false;
        }
        for w in &mut self.windows {
            if w.id == left_id || w.id == right_id {
                w.plane = self.active_plane;
                w.minimized = false;
            }
        }
        self.split = Some(SplitLayout::horizontal(left_id, right_id, ratio));
        self.sync_animation_targets();
        true
    }

    pub fn exit_split(&mut self) {
        self.split = None;
        self.sync_animation_targets();
    }

    pub fn set_output_mode(&mut self, width: u32, height: u32, refresh_hz: u32, scale: f32) {
        self.output = OutputMode {
            width: width.max(640),
            height: height.max(480),
            refresh_hz: refresh_hz.max(30),
            scale: scale.clamp(0.5, 4.0),
        };
        self.sync_animation_targets();
    }

    pub fn active_layout_rects(&self) -> Vec<(u64, Rect)> {
        if let Some(ref split) = self.split {
            return split.compute_rects(self.output.width, self.output.height);
        }
        if let Some(focused) = self
            .windows
            .iter()
            .find(|w| !w.minimized && w.focused && w.plane == self.active_plane)
            .or_else(|| {
                self.windows
                    .iter()
                    .find(|w| !w.minimized && w.plane == self.active_plane)
            })
        {
            return SplitLayout::Single {
                window_id: focused.id,
            }
            .compute_rects(self.output.width, self.output.height);
        }
        Vec::new()
    }

    pub fn sync_animation_targets(&mut self) {
        let targets = self.active_layout_rects();
        for (wid, rect) in targets {
            if let Some(w) = self.windows.iter_mut().find(|w| w.id == wid) {
                let anim = w.anim.get_or_insert_with(|| {
                    WindowAnim::new_entering(
                        rect.x as f32,
                        rect.y as f32,
                        rect.width as f32,
                        rect.height as f32,
                    )
                });
                anim.animate_rect(
                    rect.x as f32,
                    rect.y as f32,
                    rect.width as f32,
                    rect.height as f32,
                    0.24,
                );
            }
        }
    }

    pub fn tick(&mut self, dt_secs: f32) -> bool {
        self.plane_offset_x.tick(dt_secs);
        self.panorama.tick(dt_secs);
        let mut animating = !self.plane_offset_x.is_done() || !self.panorama.scroll_x.is_done();
        for w in &mut self.windows {
            if let Some(ref mut a) = w.anim {
                a.tick(dt_secs);
                if a.is_animating() {
                    animating = true;
                }
            }
        }
        animating
    }

    pub fn open_window_ids(&self) -> Vec<u64> {
        self.windows.iter().filter(|w| !w.minimized).map(|w| w.id).collect()
    }

    pub fn enter_panorama_strip(&mut self) -> PanoramaSnapshot {
        let ids = self.open_window_ids();
        let cur = self.windows.iter().position(|w| w.focused).unwrap_or(0);
        self.panorama.enter_strip(cur, self.output.width, ids.len());
        self.panorama.snapshot(&ids, self.output.width, self.output.height)
    }

    pub fn enter_alt_tab_panorama(&mut self) -> PanoramaSnapshot {
        let ids = self.open_window_ids();
        if self.panorama.mode == PanoramaMode::AltTab {
            self.panorama.cycle_alt_tab(1, self.output.width, ids.len());
        } else {
            let next = if ids.len() > 1 { 1 } else { 0 };
            self.panorama.enter_alt_tab(next, self.output.width, ids.len());
        }
        self.panorama.snapshot(&ids, self.output.width, self.output.height)
    }

    pub fn panorama_scroll(&mut self, delta_px: f32) -> PanoramaSnapshot {
        let ids = self.open_window_ids();
        self.panorama.scroll_by(delta_px, self.output.width, ids.len());
        self.panorama.snapshot(&ids, self.output.width, self.output.height)
    }

    /// Release Panorama mode and auto-scale the visible window(s) into the exact split or fullscreen!
    pub fn release_panorama(&mut self) -> Vec<u64> {
        let ids = self.open_window_ids();
        let picked = self.panorama.release(&ids);
        if picked.len() >= 2 {
            self.set_split(picked[0], picked[1], 0.5);
        } else if let Some(&single_id) = picked.first() {
            self.split = None;
            self.focus_window(single_id);
        }
        picked
    }

    /// Universal Concourse side-drawer menu for ANY window (native or non-Concourse).
    pub fn window_menu(&self, id: u64) -> Option<Vec<MenuEntry>> {
        let w = self.windows.iter().find(|w| w.id == id)?;
        Some(vec![
            MenuEntry {
                id: "split_left".into(),
                label: "split left (1/2)".into(),
                checked: None,
                separator_before: false,
            },
            MenuEntry {
                id: "split_right".into(),
                label: "split right (1/2)".into(),
                checked: None,
                separator_before: false,
            },
            MenuEntry {
                id: "move_plane_1".into(),
                label: "move to plane 01".into(),
                checked: Some(w.plane == 1),
                separator_before: true,
            },
            MenuEntry {
                id: "move_plane_2".into(),
                label: "move to plane 02".into(),
                checked: Some(w.plane == 2),
                separator_before: false,
            },
            MenuEntry {
                id: "move_plane_3".into(),
                label: "move to plane 03".into(),
                checked: Some(w.plane == 3),
                separator_before: false,
            },
            MenuEntry {
                id: "pin".into(),
                label: "always on top".into(),
                checked: Some(w.pinned_top),
                separator_before: true,
            },
            MenuEntry {
                id: "minimize".into(),
                label: "minimize".into(),
                checked: None,
                separator_before: false,
            },
            MenuEntry {
                id: "close".into(),
                label: format!("close {}", w.title),
                checked: None,
                separator_before: false,
            },
            MenuEntry {
                id: "about".into(),
                label: "about".into(),
                checked: None,
                separator_before: true,
            },
        ])
    }

    pub fn rendered_frames(&self) -> Vec<RenderedWindowFrame> {
        let rects = self.active_layout_rects();
        let ox = self.plane_offset_x.current.round() as i32;
        let mut out = Vec::new();
        for (wid, target) in rects {
            if let Some(w) = self.windows.iter().find(|w| w.id == wid) {
                let (x, y, rw, rh, op, sc, dw) = if let Some(ref a) = w.anim {
                    (
                        a.x.current.round() as i32 + ox,
                        a.y.current.round() as i32,
                        a.width.current.max(120.0).round() as u32,
                        a.height.current.max(120.0).round() as u32,
                        a.opacity.current,
                        a.scale.current,
                        a.drawer_width.current.max(0.0).round() as u32,
                    )
                } else {
                    (
                        target.x + ox,
                        target.y,
                        target.width,
                        target.height,
                        1.0,
                        1.0,
                        if w.drawer_open { DRAWER_WIDTH } else { 0 },
                    )
                };
                let outer = Rect {
                    x,
                    y,
                    width: rw,
                    height: rh,
                };
                out.push(RenderedWindowFrame {
                    id: w.id,
                    title: w.title.clone(),
                    app_id: w.app_id.clone(),
                    plane: w.plane,
                    focused: w.focused,
                    pinned_top: w.pinned_top,
                    drawer_open: w.drawer_open,
                    opacity: op,
                    scale: sc,
                    geometry: compute_frame_geometry(outer, w.is_ssd, dw),
                });
            }
        }
        out
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn split_and_close_cleans_up_state() {
        let mut s = ConcourseState::default();
        let a = s.spawn_window("tunnel", "concourse-tunnel");
        let b = s.spawn_window("index", "concourse-index");
        assert!(s.set_split(a, b, 0.5));
        assert_eq!(s.active_layout_rects().len(), 2);
        assert!(s.close_window(b));
        assert!(s.split.is_none());
        assert_eq!(s.active_layout_rects().len(), 1);
    }

    #[test]
    fn drawer_animates_and_pushes_client() {
        let mut s = ConcourseState::default();
        let id = s.spawn_window("firefox", "firefox");
        assert_eq!(s.toggle_drawer(id), Some(true));
        s.tick(0.5);
        let frames = s.rendered_frames();
        assert_eq!(frames.len(), 1);
        assert_eq!(frames[0].geometry.drawer.width, DRAWER_WIDTH);
        assert_eq!(frames[0].geometry.client.x, DRAWER_WIDTH as i32);
    }

    #[test]
    fn window_menu_always_ends_with_about() {
        let mut s = ConcourseState::default();
        let id = s.spawn_window("vlc", "vlc");
        let menu = s.window_menu(id).unwrap();
        assert_eq!(menu.last().unwrap().id, "about");
    }

    #[test]
    fn plane_switch_starts_turnstile_animation() {
        let mut s = ConcourseState::default();
        s.spawn_window("manifest", "concourse-manifest");
        s.switch_plane(2);
        assert!(!s.plane_offset_x.is_done());
        s.tick(0.5);
        assert!(s.plane_offset_x.is_done());
    }

    #[test]
    fn ssd_header_only_applies_to_non_concourse_apps() {
        let mut s = ConcourseState::default();
        let a = s.spawn_window("tunnel", "concourse-tunnel");
        let b = s.spawn_window("firefox", "firefox");
        assert!(!s.windows.iter().find(|w| w.id == a).unwrap().is_ssd);
        assert!(s.windows.iter().find(|w| w.id == b).unwrap().is_ssd);
    }
}
