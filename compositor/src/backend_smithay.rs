//! Real Smithay 0.7 nested Wayland backend (`--features smithay-backend`).
//!
//! Creates a live Wayland display socket (`WAYLAND_DISPLAY=wayland-X`), runs a
//! nested Winit + GLES window, spawns the Concourse JSON IPC server sharing
//! `Arc<Mutex<ConcourseState>>`, and renders real Wayland client windows inside
//! our spatial layout, split divider, and universal SSD header geometry.

use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

use smithay::backend::input::{
    AbsolutePositionEvent, Axis, AxisSource, ButtonState, Event, InputEvent, KeyboardKeyEvent,
    PointerAxisEvent, PointerButtonEvent,
};
use smithay::backend::renderer::element::solid::{SolidColorBuffer, SolidColorRenderElement};
use smithay::backend::renderer::element::surface::{
    render_elements_from_surface_tree, WaylandSurfaceRenderElement,
};
use smithay::backend::renderer::element::{AsRenderElements, Kind};
use smithay::backend::renderer::gles::GlesRenderer;
use smithay::backend::renderer::utils::on_commit_buffer_handler;
use smithay::backend::renderer::{Color32F, ImportAll};
use smithay::render_elements;

render_elements! {
    pub ConcourseRenderElement<R> where R: ImportAll;
    Surface=WaylandSurfaceRenderElement<R>,
    Solid=SolidColorRenderElement,
}
use smithay::backend::winit::{self, WinitEvent};
use smithay::delegate_compositor;
use smithay::delegate_layer_shell;
use smithay::delegate_output;
use smithay::delegate_seat;
use smithay::delegate_shm;
use smithay::delegate_xdg_shell;
use smithay::desktop::{layer_map_for_output, space::render_output, LayerSurface, Space, Window};
use smithay::input::keyboard::FilterResult;
use smithay::input::pointer::{AxisFrame, ButtonEvent, MotionEvent};
use smithay::input::{Seat, SeatHandler, SeatState};
use smithay::output::{Mode, Output, PhysicalProperties, Subpixel};
use smithay::reexports::calloop::generic::Generic;
use smithay::reexports::calloop::{EventLoop, Interest, Mode as CalloopMode, PostAction};
use smithay::reexports::wayland_protocols::xdg::shell::server::xdg_toplevel;
use smithay::reexports::wayland_server::backend::{ClientData, ClientId, DisconnectReason};
use smithay::reexports::wayland_server::protocol::wl_buffer::WlBuffer;
use smithay::reexports::wayland_server::protocol::wl_seat::WlSeat;
use smithay::reexports::wayland_server::protocol::wl_surface::WlSurface;
use smithay::reexports::wayland_server::{Display, DisplayHandle};
use smithay::utils::{Logical, Point, Rectangle, Serial, Transform, SERIAL_COUNTER};
use smithay::wayland::buffer::BufferHandler;
use smithay::wayland::compositor::{
    with_states, CompositorClientState, CompositorHandler, CompositorState,
};
use smithay::wayland::output::{OutputHandler, OutputManagerState};
use smithay::wayland::shell::wlr_layer::{
    Layer as WlrLayer, LayerSurface as WlrLayerSurface, WlrLayerShellHandler, WlrLayerShellState,
};
use smithay::wayland::shell::xdg::{
    PopupSurface, PositionerState, ToplevelSurface, XdgShellHandler, XdgShellState,
};
use smithay::wayland::shm::{ShmHandler, ShmState};
use smithay::wayland::socket::ListeningSocketSource;

use crate::ipc;
use crate::layout::HeaderAction;
use crate::state::ConcourseState;

#[derive(Default)]
struct ConcourseClientState {
    compositor_state: CompositorClientState,
}

impl ClientData for ConcourseClientState {
    fn initialized(&self, _client_id: ClientId) {}
    fn disconnected(&self, _client_id: ClientId, _reason: DisconnectReason) {}
}

pub struct SmithayState {
    pub concourse: Arc<Mutex<ConcourseState>>,
    pub space: Space<Window>,
    pub display_handle: DisplayHandle,
    pub compositor_state: CompositorState,
    pub xdg_shell_state: XdgShellState,
    pub layer_shell_state: WlrLayerShellState,
    pub shm_state: ShmState,
    pub _output_manager_state: OutputManagerState,
    pub seat_state: SeatState<Self>,
    pub seat: Seat<Self>,
    pub window_map: Vec<(u64, Window)>,
    pub pointer_pos: Point<f64, Logical>,
    pub start_time: Instant,
    pub running: bool,
}

impl SmithayState {
    fn find_window_by_id(&self, id: u64) -> Option<Window> {
        self.window_map.iter().find(|(wid, _)| *wid == id).map(|(_, w)| w.clone())
    }

    fn surface_under_pointer(&self, pos: Point<f64, Logical>) -> Option<(WlSurface, Point<f64, Logical>)> {
        // 1. Check Overlay + Top layer-shell surfaces first (newest/topmost FIRST!)
        if let Some(output) = self.space.outputs().next() {
            let lm = layer_map_for_output(output);
            for layer in [WlrLayer::Overlay, WlrLayer::Top] {
                let candidates: Vec<_> = lm.layers_on(layer).cloned().collect();
                for ls in candidates.into_iter().rev() {
                    let geo = lm.layer_geometry(&ls).unwrap_or_default();
                    if geo.contains(pos.to_i32_round()) {
                        let rel = pos - geo.loc.to_f64();
                        if let Some((surf, surf_loc)) = ls.surface_under(rel, smithay::desktop::WindowSurfaceType::ALL) {
                            return Some((surf, surf_loc.to_f64() + geo.loc.to_f64()));
                        }
                        return Some((ls.wl_surface().clone(), geo.loc.to_f64()));
                    }
                }
            }
        }
        // 2. Check regular Wayland app windows BEFORE Bottom/Background (Desktop)!
        if let Some((win, loc)) = self.space.element_under(pos) {
            if let Some((surf, surf_loc)) = win.surface_under(pos - loc.to_f64(), smithay::desktop::WindowSurfaceType::ALL) {
                return Some((surf, surf_loc.to_f64() + loc.to_f64()));
            }
        }
        // 3. Finally check Bottom + Background layers (Desktop wallpaper & clock)
        if let Some(output) = self.space.outputs().next() {
            let lm = layer_map_for_output(output);
            for layer in [WlrLayer::Bottom, WlrLayer::Background] {
                if let Some(ls) = lm.layer_under(layer, pos) {
                    let geo = lm.layer_geometry(ls).unwrap_or_default();
                    let rel = pos - geo.loc.to_f64();
                    if let Some((surf, surf_loc)) = ls.surface_under(rel, smithay::desktop::WindowSurfaceType::ALL) {
                        return Some((surf, surf_loc.to_f64() + geo.loc.to_f64()));
                    }
                    return Some((ls.wl_surface().clone(), geo.loc.to_f64()));
                }
            }
        }
        None
    }

    fn sync_space_from_concourse(&mut self) {
        let (panorama_snap, frames) = {
            let guard = self.concourse.lock().expect("concourse lock");
            let snap = if guard.panorama.mode != crate::panorama::PanoramaMode::Off {
                let ids = guard.open_window_ids();
                Some(guard.panorama.snapshot(&ids, guard.output.width, guard.output.height))
            } else {
                None
            };
            (snap, guard.rendered_frames())
        };
        if let Some(snap) = panorama_snap {
            for card in snap.cards {
                if let Some(win) = self.find_window_by_id(card.window_id) {
                    let r = card.rect;
                    self.space.map_element(win.clone(), (r.x, r.y), false);
                    if let Some(tl) = win.toplevel() {
                        let target = Some((r.width as i32, r.height as i32).into());
                        let needs_cfg = tl.with_pending_state(|s| {
                            if s.size != target {
                                s.size = target;
                                true
                            } else {
                                false
                            }
                        });
                        if needs_cfg {
                            tl.send_pending_configure();
                        }
                    }
                }
            }
            return;
        }
        let active_ids: std::collections::HashSet<u64> = frames.iter().map(|f| f.id).collect();
        for (wid, win) in &self.window_map {
            if !active_ids.contains(wid) {
                self.space.unmap_elem(win);
            }
        }
        for f in frames {
            if let Some(win) = self.find_window_by_id(f.id) {
                let c = f.geometry.client;
                self.space.map_element(win.clone(), (c.x, c.y), false);
                if let Some(tl) = win.toplevel() {
                    let target = Some((c.width as i32, c.height as i32).into());
                    let needs_cfg = tl.with_pending_state(|s| {
                        if s.size != target {
                            s.size = target;
                            true
                        } else {
                            false
                        }
                    });
                    if needs_cfg {
                        tl.send_pending_configure();
                    }
                }
            }
        }
    }
}

impl BufferHandler for SmithayState {
    fn buffer_destroyed(&mut self, _buffer: &WlBuffer) {}
}

impl CompositorHandler for SmithayState {
    fn compositor_state(&mut self) -> &mut CompositorState {
        &mut self.compositor_state
    }

    fn client_compositor_state<'a>(&self, client: &'a smithay::reexports::wayland_server::Client) -> &'a CompositorClientState {
        &client.get_data::<ConcourseClientState>().unwrap().compositor_state
    }

    fn commit(&mut self, surface: &WlSurface) {
        on_commit_buffer_handler::<Self>(surface);
        if let Some((wid, win)) = self
            .window_map
            .iter()
            .find(|(_, w)| w.toplevel().map(|t| t.wl_surface() == surface).unwrap_or(false))
            .map(|(id, w)| (*id, w.clone()))
        {
            win.on_commit();
            // Sync real title & app_id from xdg_toplevel so Concourse apps never get double titlebars!
            let meta = with_states(surface, |states| {
                states
                    .data_map
                    .get::<smithay::wayland::shell::xdg::XdgToplevelSurfaceData>()
                    .map(|d| {
                        let guard = d.lock().unwrap();
                        (guard.title.clone(), guard.app_id.clone())
                    })
            });
            if let Some((title_opt, app_id_opt)) = meta {
                let mut cg = self.concourse.lock().expect("concourse lock");
                if let Some(entry) = cg.windows.iter_mut().find(|w| w.id == wid) {
                    if let Some(t) = title_opt {
                        entry.title = t;
                    }
                    if let Some(a) = app_id_opt {
                        entry.app_id = a;
                    }
                    let is_concourse = entry.app_id.starts_with("concourse-")
                        || entry.title.ends_with("— concourse");
                    entry.is_ssd = !is_concourse;
                }
            }
        }
        if let Some(output) = self.space.outputs().next().cloned() {
            layer_map_for_output(&output).arrange();
        }
    }
}

impl ShmHandler for SmithayState {
    fn shm_state(&self) -> &ShmState {
        &self.shm_state
    }
}

impl OutputHandler for SmithayState {}

impl SeatHandler for SmithayState {
    type KeyboardFocus = WlSurface;
    type PointerFocus = WlSurface;
    type TouchFocus = WlSurface;

    fn seat_state(&mut self) -> &mut SeatState<Self> {
        &mut self.seat_state
    }

    fn cursor_image(&mut self, _seat: &Seat<Self>, _image: smithay::input::pointer::CursorImageStatus) {}
    fn focus_changed(&mut self, _seat: &Seat<Self>, _focused: Option<&WlSurface>) {}
}

impl XdgShellHandler for SmithayState {
    fn xdg_shell_state(&mut self) -> &mut XdgShellState {
        &mut self.xdg_shell_state
    }

    fn new_toplevel(&mut self, surface: ToplevelSurface) {
        let win = Window::new_wayland_window(surface.clone());
        let (id, init_size) = {
            let mut guard = self.concourse.lock().expect("concourse lock");
            let id = guard.spawn_window("wayland app", "external");
            let sz = (guard.output.width as i32, guard.output.height as i32);
            (id, sz)
        };
        self.window_map.push((id, win.clone()));
        self.space.map_element(win, (0, 0), true);
        surface.with_pending_state(|s| {
            s.states.set(xdg_toplevel::State::Activated);
            s.size = Some(init_size.into());
        });
        surface.send_configure();
        if let Some(kbd) = self.seat.get_keyboard() {
            kbd.set_focus(self, Some(surface.wl_surface().clone()), SERIAL_COUNTER.next_serial());
        }
        eprintln!("concourse: mapped new Wayland toplevel id={id} ({}x{})", init_size.0, init_size.1);
    }

    fn new_popup(&mut self, _surface: PopupSurface, _positioner: PositionerState) {}

    fn reposition_request(&mut self, _surface: PopupSurface, _positioner: PositionerState, _token: u32) {}

    fn grab(&mut self, _surface: PopupSurface, _seat: WlSeat, _serial: Serial) {}

    fn minimize_request(&mut self, surface: ToplevelSurface) {
        if let Some((wid, win)) = self
            .window_map
            .iter()
            .find(|(_, w)| w.toplevel().map(|t| t.wl_surface() == surface.wl_surface()).unwrap_or(false))
            .map(|(id, w)| (*id, w.clone()))
        {
            self.space.unmap_elem(&win);
            let mut guard = self.concourse.lock().expect("concourse lock");
            guard.toggle_minimize(wid);
            eprintln!("concourse: minimized Wayland toplevel id={wid}");
        }
    }

    fn toplevel_destroyed(&mut self, surface: ToplevelSurface) {
        let mut removed_id = None;
        self.window_map.retain(|(id, w)| {
            let matches = w
                .toplevel()
                .map(|t| t.wl_surface() == surface.wl_surface())
                .unwrap_or(false);
            if matches {
                removed_id = Some(*id);
                self.space.unmap_elem(w);
                false
            } else {
                true
            }
        });
        if let Some(id) = removed_id {
            let mut guard = self.concourse.lock().expect("concourse lock");
            guard.close_window(id);
            eprintln!("concourse: destroyed Wayland toplevel id={id}");
        }
        if self.window_map.is_empty() {
            if let Some(kbd) = self.seat.get_keyboard() {
                kbd.set_focus(self, None, SERIAL_COUNTER.next_serial());
            }
        }
    }
}

impl WlrLayerShellHandler for SmithayState {
    fn shell_state(&mut self) -> &mut WlrLayerShellState {
        &mut self.layer_shell_state
    }

    fn new_layer_surface(
        &mut self,
        surface: WlrLayerSurface,
        _output: Option<smithay::reexports::wayland_server::protocol::wl_output::WlOutput>,
        _layer: WlrLayer,
        namespace: String,
    ) {
        let (out_w, out_h) = {
            let guard = self.concourse.lock().expect("concourse lock");
            (guard.output.width as i32, guard.output.height as i32)
        };
        let (req_w, req_h) = surface.with_pending_state(|s| {
            let w = s.size.map(|sz| sz.w).unwrap_or(0);
            let h = s.size.map(|sz| sz.h).unwrap_or(0);
            (w, h)
        });
        let cfg_w = if req_w > 0 { req_w } else { out_w };
        let cfg_h = if req_h > 0 { req_h } else { out_h };
        if let Some(output) = self.space.outputs().next().cloned() {
            let mut map = layer_map_for_output(&output);
            let ls = LayerSurface::new(surface.clone(), namespace.clone());
            let _ = map.map_layer(&ls);
            map.arrange();
            // Prefer the arranged layer-shell geometry (respects right-half compact deck & popover sizes!)
            let geo_size = map.layer_geometry(&ls).map(|g| g.size);
            drop(map);
            surface.with_pending_state(|s| {
                s.size = geo_size.filter(|sz| sz.w > 0 && sz.h > 0).or(Some((cfg_w, cfg_h).into()));
            });
            surface.send_configure();
        } else {
            surface.with_pending_state(|s| {
                s.size = Some((cfg_w, cfg_h).into());
            });
            surface.send_configure();
        }
        eprintln!("concourse: mapped & configured layer surface '{namespace}' (req={req_w}x{req_h}, out={out_w}x{out_h})");
    }

    fn layer_destroyed(&mut self, surface: WlrLayerSurface) {
        if let Some(output) = self.space.outputs().next().cloned() {
            let mut map = layer_map_for_output(&output);
            let found = map
                .layers()
                .find(|l| l.wl_surface() == surface.wl_surface())
                .cloned();
            if let Some(ls) = found {
                map.unmap_layer(&ls);
                map.arrange();
                eprintln!("concourse: unmapped layer surface");
            }
        }
    }
}

delegate_compositor!(SmithayState);
delegate_shm!(SmithayState);
delegate_xdg_shell!(SmithayState);
delegate_layer_shell!(SmithayState);
delegate_seat!(SmithayState);
delegate_output!(SmithayState);

pub fn run_nested_winit(concourse: Arc<Mutex<ConcourseState>>, ipc_socket: &str) -> Result<(), String> {
    // Spawn JSON IPC server on a background thread so external tools/shell share state live
    let ipc_state = Arc::clone(&concourse);
    let sock_str = ipc_socket.to_string();
    std::thread::spawn(move || {
        let _ = ipc::serve_unix(&sock_str, ipc_state);
    });

    let mut event_loop: EventLoop<SmithayState> =
        EventLoop::try_new().map_err(|e| format!("failed to create calloop: {e}"))?;
    let display: Display<SmithayState> =
        Display::new().map_err(|e| format!("failed to create wayland display: {e}"))?;
    let dh = display.handle();

    let socket_source =
        ListeningSocketSource::new_auto().map_err(|e| format!("failed to bind wayland socket: {e}"))?;
    let socket_name = socket_source.socket_name().to_string_lossy().into_owned();
    eprintln!("concourse-compositor Wayland socket ready: WAYLAND_DISPLAY={socket_name}");

    eprintln!("concourse: initializing winit + GLES backend...");
    let (mut backend, mut winit) =
        winit::init::<GlesRenderer>().map_err(|e| format!("winit init failed: {e}"))?;
    eprintln!("concourse: winit initialized! window={:?}", backend.window_size());
    backend.window().set_title("concourse-compositor");

    let mode = Mode {
        size: backend.window_size(),
        refresh: 60_000,
    };
    let output = Output::new(
        "concourse-winit".to_string(),
        PhysicalProperties {
            size: (0, 0).into(),
            subpixel: Subpixel::Unknown,
            make: "Concourse".to_string(),
            model: "Nested".to_string(),
        },
    );
    let _global = output.create_global::<SmithayState>(&dh);
    output.change_current_state(Some(mode), Some(Transform::Flipped180), None, Some((0, 0).into()));
    output.set_preferred(mode);

    let mut space = Space::default();
    space.map_output(&output, (0, 0));

    {
        let mut guard = concourse.lock().expect("concourse lock");
        guard.set_output_mode(mode.size.w.max(1) as u32, mode.size.h.max(1) as u32, 60, 1.0);
    }

    let compositor_state = CompositorState::new::<SmithayState>(&dh);
    let xdg_shell_state = XdgShellState::new::<SmithayState>(&dh);
    let layer_shell_state = WlrLayerShellState::new::<SmithayState>(&dh);
    let shm_state = ShmState::new::<SmithayState>(&dh, vec![]);
    let output_manager_state = OutputManagerState::new_with_xdg_output::<SmithayState>(&dh);
    let mut seat_state = SeatState::new();
    let mut seat = seat_state.new_wl_seat(&dh, "concourse-seat");
    seat.add_keyboard(Default::default(), 200, 25)
        .map_err(|e| format!("keyboard init failed: {e}"))?;
    seat.add_pointer();

    let mut app_state = SmithayState {
        concourse,
        space,
        display_handle: dh.clone(),
        compositor_state,
        xdg_shell_state,
        layer_shell_state,
        shm_state,
        _output_manager_state: output_manager_state,
        seat_state,
        seat,
        window_map: Vec::new(),
        pointer_pos: (0.0, 0.0).into(),
        start_time: Instant::now(),
        running: true,
    };

    event_loop
        .handle()
        .insert_source(socket_source, |client_stream, _, state| {
            eprintln!("concourse: accepted Wayland client");
            if let Err(err) = state
                .display_handle
                .insert_client(client_stream, Arc::new(ConcourseClientState::default()))
            {
                eprintln!("concourse: insert_client error: {err:?}");
            }
        })
        .map_err(|e| format!("socket source insert failed: {e}"))?;

    let mut display_source = display;
    event_loop
        .handle()
        .insert_source(
            Generic::new(
                display_source.backend().poll_fd().try_clone_to_owned().map_err(|e| format!("poll_fd: {e}"))?,
                Interest::READ,
                CalloopMode::Level,
            ),
            |_, _, _| Ok(PostAction::Continue),
        )
        .map_err(|e| format!("display fd source insert failed: {e}"))?;

    let mut last_tick = Instant::now();
    let mut frame_count: u64 = 0;
    let mut damage_tracker =
        smithay::backend::renderer::damage::OutputDamageTracker::from_output(&output);

    while app_state.running {
        // 1. Dispatch Winit events non-blocking (never starves Wayland clients!)
        let _ = winit.dispatch_new_events(|event| match event {
            WinitEvent::Resized { size, .. } => {
                output.change_current_state(
                    Some(Mode { size, refresh: 60_000 }),
                    None,
                    None,
                    None,
                );
                let mut guard = app_state.concourse.lock().expect("concourse lock");
                guard.set_output_mode(size.w.max(1) as u32, size.h.max(1) as u32, 60, 1.0);
            }
            WinitEvent::Input(input_ev) => match input_ev {
                InputEvent::PointerMotionAbsolute { event } => {
                    let size = backend.window_size().to_logical(1);
                    let pos = event.position_transformed(size);
                    app_state.pointer_pos = pos;
                    let under = app_state.surface_under_pointer(pos);
                    if let Some(ptr) = app_state.seat.get_pointer() {
                        let serial = SERIAL_COUNTER.next_serial();
                        ptr.motion(
                            &mut app_state,
                            under,
                            &MotionEvent {
                                location: pos,
                                serial,
                                time: event.time_msec(),
                            },
                        );
                        ptr.frame(&mut app_state);
                    }
                }
                InputEvent::PointerButton { event } => {
                    let serial = SERIAL_COUNTER.next_serial();
                    let pos = app_state.pointer_pos;
                    if event.state() == ButtonState::Pressed {
                        let px = pos.x as i32;
                        let py = pos.y as i32;
                        // If Panorama is open, clicking a card focuses & releases it (or clicking band releases)
                        let pano_pick = {
                            let guard = app_state.concourse.lock().expect("concourse lock");
                            if guard.panorama.mode != crate::panorama::PanoramaMode::Off {
                                let ids = guard.open_window_ids();
                                let snap = guard.panorama.snapshot(&ids, guard.output.width, guard.output.height);
                                let hit = snap.cards.iter().enumerate().find(|(_, c)| {
                                    px >= c.rect.x
                                        && px < c.rect.x + c.rect.width as i32
                                        && py >= c.rect.y
                                        && py < c.rect.y + c.rect.height as i32
                                }).map(|(idx, _)| idx);
                                Some(hit)
                            } else {
                                None
                            }
                        };
                        if let Some(hit_idx) = pano_pick {
                            let mut guard = app_state.concourse.lock().expect("concourse lock");
                            if let Some(idx) = hit_idx {
                                guard.panorama.focused_index = idx;
                            }
                            let picked = guard.release_panorama();
                            drop(guard);
                            if let Some(&wid) = picked.first() {
                                if let Some(win) = app_state.find_window_by_id(wid) {
                                    if let Some(tl) = win.toplevel() {
                                        if let Some(kbd) = app_state.seat.get_keyboard() {
                                            kbd.set_focus(&mut app_state, Some(tl.wl_surface().clone()), serial);
                                        }
                                    }
                                }
                            }
                            eprintln!("concourse: panorama card selected -> released ({picked:?})");
                            return;
                        }
                        let mut toggle_id = None;
                        let mut min_id = None;
                        let mut close_id = None;
                        {
                            let guard = app_state.concourse.lock().expect("concourse lock");
                            for f in guard.rendered_frames() {
                                let o = f.geometry.outer;
                                if f.geometry.header.height > 0
                                    && px >= o.x
                                    && px < o.x + o.width as i32
                                    && py >= o.y
                                    && py < o.y + o.height as i32
                                {
                                    match crate::layout::hit_test_header(o.width, px - o.x, py - o.y) {
                                        HeaderAction::AppName => toggle_id = Some(f.id),
                                        HeaderAction::Minimize => min_id = Some(f.id),
                                        HeaderAction::Close => close_id = Some(f.id),
                                        _ => {}
                                    }
                                    break;
                                }
                            }
                        }
                        if let Some(id) = toggle_id {
                            app_state.concourse.lock().expect("concourse lock").toggle_drawer(id);
                        }
                        if let Some(id) = min_id {
                            if let Some(win) = app_state.find_window_by_id(id) {
                                app_state.space.unmap_elem(&win);
                            }
                            app_state.concourse.lock().expect("concourse lock").toggle_minimize(id);
                        }
                        if let Some(id) = close_id {
                            if let Some(win) = app_state.find_window_by_id(id) {
                                if let Some(tl) = win.toplevel() {
                                    tl.send_close();
                                    eprintln!("concourse: sent xdg_toplevel.close to id={id}");
                                }
                            } else {
                                app_state.concourse.lock().expect("concourse lock").close_window(id);
                            }
                        }
                        // Also focus keyboard on whichever surface was clicked
                        if let Some((surf, _)) = app_state.surface_under_pointer(pos) {
                            if let Some(kbd) = app_state.seat.get_keyboard() {
                                kbd.set_focus(&mut app_state, Some(surf), serial);
                            }
                        }
                    }
                    if let Some(ptr) = app_state.seat.get_pointer() {
                        ptr.button(
                            &mut app_state,
                            &ButtonEvent {
                                button: event.button_code(),
                                state: event.state(),
                                serial,
                                time: event.time_msec(),
                            },
                        );
                        ptr.frame(&mut app_state);
                    }
                }
                InputEvent::PointerAxis { event } => {
                    let v_amt = event.amount(Axis::Vertical).unwrap_or(0.0);
                    let v_120 = event.amount_v120(Axis::Vertical).unwrap_or(0.0);
                    let h_amt = event.amount(Axis::Horizontal).unwrap_or(0.0);
                    let h_120 = event.amount_v120(Axis::Horizontal).unwrap_or(0.0);
                    let in_panorama = {
                        let guard = app_state.concourse.lock().expect("concourse lock");
                        guard.panorama.mode != crate::panorama::PanoramaMode::Off
                    };
                    if in_panorama {
                        let raw_delta = if h_amt.abs() > 0.001 {
                            h_amt * 12.0
                        } else if v_amt.abs() > 0.001 {
                            v_amt * 12.0
                        } else if h_120.abs() > 0.001 {
                            h_120 * 2.0
                        } else {
                            v_120 * 2.0
                        };
                        if raw_delta.abs() > 0.1 {
                            app_state.concourse.lock().expect("concourse lock").panorama_scroll(raw_delta as f32);
                        }
                        return;
                    }
                    if let Some(ptr) = app_state.seat.get_pointer() {
                        let source = event.source();
                        let mut frame = AxisFrame::new(event.time_msec()).source(source);
                        if v_amt.abs() > 0.001 {
                            frame = frame.value(Axis::Vertical, v_amt);
                        } else if v_120.abs() > 0.001 {
                            frame = frame.v120(Axis::Vertical, v_120 as i32);
                            frame = frame.value(Axis::Vertical, v_120 / 8.0);
                        }
                        if h_amt.abs() > 0.001 {
                            frame = frame.value(Axis::Horizontal, h_amt);
                        } else if h_120.abs() > 0.001 {
                            frame = frame.v120(Axis::Horizontal, h_120 as i32);
                            frame = frame.value(Axis::Horizontal, h_120 / 8.0);
                        }
                        if source == AxisSource::Finger {
                            if event.amount(Axis::Vertical) == Some(0.0) {
                                frame = frame.stop(Axis::Vertical);
                            }
                            if event.amount(Axis::Horizontal) == Some(0.0) {
                                frame = frame.stop(Axis::Horizontal);
                            }
                        }
                        ptr.axis(&mut app_state, frame);
                        ptr.frame(&mut app_state);
                    }
                }
                InputEvent::Keyboard { event } => {
                    let serial = SERIAL_COUNTER.next_serial();
                    let time = event.time_msec();
                    let key_state = event.state();
                    let key_code = event.key_code();
                    let pressed = key_state == smithay::backend::input::KeyState::Pressed;
                    if let Some(kbd) = app_state.seat.get_keyboard() {
                        let mods = kbd.modifier_state();
                        // Intercept compositor-level Panorama / Alt+Tab shortcuts
                        let raw = key_code.raw();
                        let in_pano = app_state.concourse.lock().expect("concourse lock").panorama.mode != crate::panorama::PanoramaMode::Off;
                        let intercept = pressed && (
                            (raw == 23 && (mods.alt || mods.logo) && !mods.ctrl) // Alt+Tab / Super+Tab -> Panorama
                            || (raw == 33 && mods.logo)             // Super+P -> Panorama Strip
                            || ((raw == 9 || raw == 36) && in_pano) // Esc or Enter closes Panorama
                        );
                        if intercept {
                            let mut guard = app_state.concourse.lock().expect("concourse lock");
                            if raw == 9 || raw == 36 {
                                guard.release_panorama();
                                eprintln!("concourse: panorama released");
                            } else if raw == 33 {
                                guard.enter_panorama_strip();
                                eprintln!("concourse: panorama strip entered");
                            } else {
                                guard.enter_alt_tab_panorama();
                                eprintln!("concourse: panorama alt-tab cycled");
                            }
                        } else {
                            kbd.input::<(), _>(
                                &mut app_state,
                                key_code,
                                key_state,
                                serial,
                                time,
                                |_, _, _| FilterResult::Forward,
                            );
                        }
                    }
                }
                _ => {}
            },
            WinitEvent::CloseRequested => {
                app_state.running = false;
            }
            _ => {}
        });

        // 2. Accept new Wayland clients & dispatch pending client protocol requests
        let _ = event_loop.dispatch(Some(Duration::from_millis(4)), &mut app_state);
        if let Err(err) = display_source.dispatch_clients(&mut app_state) {
            eprintln!("dispatch_clients error: {err:?}");
        }

        // 3. Advance Concourse animations & sync window geometries
        let dt = last_tick.elapsed().as_secs_f32().clamp(0.0, 0.1);
        last_tick = Instant::now();
        app_state.concourse.lock().expect("concourse lock").tick(dt);
        app_state.sync_space_from_concourse();

        // 4. Render frame: Wayland surfaces + layer-shell + native GPU Concourse chrome
        let size = backend.window_size();
        let damage = Rectangle::from_size(size);
        let (panorama_snap, frames_snapshot) = {
            let guard = app_state.concourse.lock().expect("concourse lock");
            let snap = if guard.panorama.mode != crate::panorama::PanoramaMode::Off {
                let ids = guard.open_window_ids();
                Some(guard.panorama.snapshot(&ids, guard.output.width, guard.output.height))
            } else {
                None
            };
            (snap, guard.rendered_frames())
        };
        let mut chrome_elems: Vec<ConcourseRenderElement<GlesRenderer>> = Vec::new();
        let hdr_col = Color32F::new(0.063, 0.090, 0.078, 1.0);
        let accent_col = Color32F::new(0.0, 0.541, 0.0, 1.0);
        let border_col = Color32F::new(0.22, 0.29, 0.26, 1.0);
        let btn_col = Color32F::new(0.14, 0.19, 0.17, 1.0);
        let close_col = Color32F::new(0.55, 0.12, 0.08, 1.0);

        if let Some(ref snap) = panorama_snap {
            // Panorama header band & crisp emerald frame around focused card
            let band = SolidColorBuffer::new((size.w, crate::panorama::PANORAMA_TITLE_BAND as i32), Color32F::new(0.02, 0.04, 0.03, 0.92));
            chrome_elems.push(ConcourseRenderElement::Solid(
                SolidColorRenderElement::from_buffer(&band, (0, 0), 1.0, 1.0, Kind::Unspecified),
            ));
            let line = SolidColorBuffer::new((size.w, 2), accent_col);
            chrome_elems.push(ConcourseRenderElement::Solid(
                SolidColorRenderElement::from_buffer(&line, (0, crate::panorama::PANORAMA_TITLE_BAND as i32 - 2), 1.0, 1.0, Kind::Unspecified),
            ));
            for (idx, card) in snap.cards.iter().enumerate() {
                let c = card.rect;
                let col = if idx == snap.focused_index { accent_col } else { border_col };
                let top_b = SolidColorBuffer::new((c.width as i32, 3), col);
                chrome_elems.push(ConcourseRenderElement::Solid(
                    SolidColorRenderElement::from_buffer(&top_b, (c.x, c.y - 3), 1.0, 1.0, Kind::Unspecified),
                ));
                let bot_b = SolidColorBuffer::new((c.width as i32, 2), col);
                chrome_elems.push(ConcourseRenderElement::Solid(
                    SolidColorRenderElement::from_buffer(&bot_b, (c.x, c.y + c.height as i32), 1.0, 1.0, Kind::Unspecified),
                ));
            }
        } else {
        for f in &frames_snapshot {
            let g = &f.geometry;
            if g.header.height > 0 {
                let buf = SolidColorBuffer::new((g.header.width as i32, g.header.height as i32), hdr_col);
                chrome_elems.push(ConcourseRenderElement::Solid(
                    SolidColorRenderElement::from_buffer(&buf, (g.header.x, g.header.y), 1.0, 1.0, Kind::Unspecified),
                ));
                let bar = SolidColorBuffer::new((g.header.width as i32, 2), if f.focused { accent_col } else { border_col });
                chrome_elems.push(ConcourseRenderElement::Solid(
                    SolidColorRenderElement::from_buffer(&bar, (g.header.x, g.header.y + g.header.height as i32 - 2), 1.0, 1.0, Kind::Unspecified),
                ));
                let min_b = SolidColorBuffer::new((42, g.header.height as i32 - 2), btn_col);
                chrome_elems.push(ConcourseRenderElement::Solid(
                    SolidColorRenderElement::from_buffer(&min_b, (g.header.x + g.header.width as i32 - 84, g.header.y), 1.0, 1.0, Kind::Unspecified),
                ));
                let cls_b = SolidColorBuffer::new((42, g.header.height as i32 - 2), close_col);
                chrome_elems.push(ConcourseRenderElement::Solid(
                    SolidColorRenderElement::from_buffer(&cls_b, (g.header.x + g.header.width as i32 - 42, g.header.y), 1.0, 1.0, Kind::Unspecified),
                ));
            }
            if g.drawer.width > 2 {
                let dbuf = SolidColorBuffer::new((g.drawer.width as i32, g.drawer.height as i32), hdr_col);
                chrome_elems.push(ConcourseRenderElement::Solid(
                    SolidColorRenderElement::from_buffer(&dbuf, (g.drawer.x, g.drawer.y), 1.0, 1.0, Kind::Unspecified),
                ));
                let dline = SolidColorBuffer::new((2, g.drawer.height as i32), accent_col);
                chrome_elems.push(ConcourseRenderElement::Solid(
                    SolidColorRenderElement::from_buffer(&dline, (g.drawer.x + g.drawer.width as i32 - 2, g.drawer.y), 1.0, 1.0, Kind::Unspecified),
                ));
            }
        }
        if frames_snapshot.len() >= 2 {
            let left_o = frames_snapshot[0].geometry.outer;
            let div_buf = SolidColorBuffer::new((2, size.h), accent_col);
            chrome_elems.push(ConcourseRenderElement::Solid(
                SolidColorRenderElement::from_buffer(&div_buf, (left_o.x + left_o.width as i32, 0), 1.0, 1.0, Kind::Unspecified),
            ));
        }
        }

        // 4. Collect layer-shell surfaces separated by layer z-order and DROP lock before render_output!
        //    Reverse front_layers so the NEWEST overlay (e.g. appsOverlay, profile popover, compactDeck, splash)
        //    ALWAYS renders ON TOP of older overlays (like deckOverlay)!
        let mut front_layers = Vec::new();   // Overlay + Top (in front of regular apps)
        let mut back_layers = Vec::new();    // Bottom + Background (behind regular apps!)
        {
            let lm = layer_map_for_output(&output);
            for l in lm.layers() {
                let geo = lm.layer_geometry(l).unwrap_or_default();
                match l.layer() {
                    WlrLayer::Overlay | WlrLayer::Top => front_layers.push((l.clone(), geo.loc)),
                    WlrLayer::Bottom | WlrLayer::Background => back_layers.push((l.clone(), geo.loc)),
                }
            }
        }
        front_layers.reverse();

        match backend.bind() {
            Ok((renderer, mut framebuffer)) => {
                let clear = Color32F::new(0.02, 0.04, 0.03, 1.0);
                // Smithay render_output draws custom_elements FIRST (on top), then space, so:
                // order inside custom_elements: [front_layers (Overlay/Top), chrome_elems]
                // order inside space_elements:  [real app windows] -> [back_layers (Desktop/Background)]
                let mut all_elems: Vec<ConcourseRenderElement<GlesRenderer>> = Vec::new();
                for (layer, loc_logical) in &front_layers {
                    let loc = loc_logical.to_physical_precise_round(1.0);
                    let surf_elems: Vec<WaylandSurfaceRenderElement<GlesRenderer>> =
                        render_elements_from_surface_tree(
                            renderer,
                            layer.wl_surface(),
                            loc,
                            1.0,
                            1.0,
                            Kind::Unspecified,
                        );
                    for se in surf_elems {
                        all_elems.push(ConcourseRenderElement::Surface(se));
                    }
                }
                all_elems.extend(chrome_elems);
                for win in app_state.space.elements() {
                    let loc = app_state
                        .space
                        .element_location(win)
                        .unwrap_or_default()
                        .to_physical_precise_round(1.0);
                    let surf_elems: Vec<WaylandSurfaceRenderElement<GlesRenderer>> =
                        win.render_elements(renderer, loc, 1.0.into(), 1.0);
                    for se in surf_elems {
                        all_elems.push(ConcourseRenderElement::Surface(se));
                    }
                }
                for (layer, loc_logical) in &back_layers {
                    let loc = loc_logical.to_physical_precise_round(1.0);
                    let surf_elems: Vec<WaylandSurfaceRenderElement<GlesRenderer>> =
                        render_elements_from_surface_tree(
                            renderer,
                            layer.wl_surface(),
                            loc,
                            1.0,
                            1.0,
                            Kind::Unspecified,
                        );
                    for se in surf_elems {
                        all_elems.push(ConcourseRenderElement::Surface(se));
                    }
                }

                let empty_space: [&Space<Window>; 0] = [];
                if let Err(err) = render_output::<_, ConcourseRenderElement<GlesRenderer>, _, _>(
                    &output,
                    renderer,
                    &mut framebuffer,
                    1.0,
                    0,
                    empty_space,
                    &all_elems,
                    &mut damage_tracker,
                    clear,
                ) {
                    eprintln!("render_output error: {err:?}");
                }
                let now = app_state.start_time.elapsed();
                for win in app_state.space.elements() {
                    win.send_frame(&output, now, Some(Duration::ZERO), |_, _| Some(output.clone()));
                }
                for (layer, _) in front_layers.iter().chain(back_layers.iter()) {
                    layer.send_frame(&output, now, Some(Duration::ZERO), |_, _| Some(output.clone()));
                }
            }
            Err(err) => {
                eprintln!("backend.bind error: {err:?}");
            }
        }
        if let Err(err) = backend.submit(Some(&[damage])) {
            eprintln!("backend.submit error: {err:?}");
        }
        app_state.space.refresh();
        let _ = display_source.flush_clients();
        frame_count += 1;
        if frame_count == 1 {
            eprintln!("concourse: rendered frame #1 ({}x{})", size.w, size.h);
        }
        std::thread::sleep(Duration::from_millis(12));
    }

    Ok(())
}
