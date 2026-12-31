//! Line-delimited JSON Unix-socket IPC implementing the Concourse CompositorAdapter contract.

use std::io::{BufRead, BufReader, Write};
use std::os::unix::net::{UnixListener, UnixStream};
use std::path::Path;
use std::sync::{Arc, Mutex};

use serde::{Deserialize, Serialize};

use crate::layout::{hit_test_header, HeaderAction, Rect};
use crate::panorama::PanoramaSnapshot;
use crate::state::{ConcourseState, MenuEntry, OutputMode, RenderedWindowFrame, WindowEntry};

#[derive(Debug, Deserialize)]
#[serde(tag = "cmd", rename_all = "snake_case")]
pub enum IpcRequest {
    Status,
    SwitchPlane { index: u32 },
    ListWindows,
    SpawnWindow { title: String, app_id: String },
    FocusWindow { id: u64 },
    CloseWindow { id: u64 },
    ToggleDrawer { id: u64 },
    ToggleMinimize { id: u64 },
    TogglePin { id: u64 },
    WindowMenu { id: u64 },
    HeaderHit { id: u64, x: i32, y: i32 },
    MoveToPlane { id: u64, plane: u32 },
    SplitPane { left_id: u64, right_id: u64, ratio: f32 },
    ExitSplit,
    LayoutRects,
    Tick { dt_ms: f32 },
    FrameState,
    PanoramaEnter,
    PanoramaAltTab,
    PanoramaScroll { delta_px: f32 },
    PanoramaRelease,
    SetOutputMode { width: u32, height: u32, refresh_hz: u32, scale: f32 },
}

#[derive(Debug, Serialize)]
#[serde(tag = "status", rename_all = "snake_case")]
pub enum IpcResponse {
    Ok {
        #[serde(skip_serializing_if = "Option::is_none")]
        message: Option<String>,
        #[serde(skip_serializing_if = "Option::is_none")]
        active_plane: Option<u32>,
        #[serde(skip_serializing_if = "Option::is_none")]
        window_id: Option<u64>,
        #[serde(skip_serializing_if = "Option::is_none")]
        flag: Option<bool>,
        #[serde(skip_serializing_if = "Option::is_none")]
        animating: Option<bool>,
        #[serde(skip_serializing_if = "Option::is_none")]
        header_action: Option<HeaderAction>,
        #[serde(skip_serializing_if = "Option::is_none")]
        menu: Option<Vec<MenuEntry>>,
        #[serde(skip_serializing_if = "Option::is_none")]
        windows: Option<Vec<WindowEntry>>,
        #[serde(skip_serializing_if = "Option::is_none")]
        rects: Option<Vec<(u64, Rect)>>,
        #[serde(skip_serializing_if = "Option::is_none")]
        frames: Option<Vec<RenderedWindowFrame>>,
        #[serde(skip_serializing_if = "Option::is_none")]
        panorama: Option<PanoramaSnapshot>,
        #[serde(skip_serializing_if = "Option::is_none")]
        picked: Option<Vec<u64>>,
        #[serde(skip_serializing_if = "Option::is_none")]
        output: Option<OutputMode>,
    },
    Error {
        error: String,
    },
}

impl IpcResponse {
    fn empty_ok() -> Self {
        Self::Ok {
            message: None,
            active_plane: None,
            window_id: None,
            flag: None,
            animating: None,
            header_action: None,
            menu: None,
            windows: None,
            rects: None,
            frames: None,
            panorama: None,
            picked: None,
            output: None,
        }
    }

    fn ok_msg(msg: impl Into<String>) -> Self {
        let mut r = Self::empty_ok();
        if let Self::Ok { ref mut message, .. } = r {
            *message = Some(msg.into());
        }
        r
    }

    fn err(msg: impl Into<String>) -> Self {
        Self::Error { error: msg.into() }
    }
}

pub fn handle_request(state: &mut ConcourseState, req: IpcRequest) -> IpcResponse {
    match req {
        IpcRequest::Status => IpcResponse::Ok {
            message: Some("concourse-compositor ready".to_string()),
            active_plane: Some(state.active_plane),
            window_id: None,
            flag: None,
            animating: Some(!state.plane_offset_x.is_done()),
            header_action: None,
            menu: None,
            windows: Some(state.windows.clone()),
            rects: Some(state.active_layout_rects()),
            frames: Some(state.rendered_frames()),
            panorama: None,
            picked: None,
            output: Some(state.output.clone()),
        },
        IpcRequest::SwitchPlane { index } => {
            state.switch_plane(index);
            let mut r = IpcResponse::ok_msg(format!("switched to plane {}", state.active_plane));
            if let IpcResponse::Ok { ref mut active_plane, ref mut frames, .. } = r {
                *active_plane = Some(state.active_plane);
                *frames = Some(state.rendered_frames());
            }
            r
        }
        IpcRequest::ListWindows => {
            let mut r = IpcResponse::empty_ok();
            if let IpcResponse::Ok { ref mut active_plane, ref mut windows, .. } = r {
                *active_plane = Some(state.active_plane);
                *windows = Some(state.windows.clone());
            }
            r
        }
        IpcRequest::SpawnWindow { title, app_id } => {
            let id = state.spawn_window(title, app_id);
            let mut r = IpcResponse::ok_msg("window spawned");
            if let IpcResponse::Ok {
                ref mut active_plane,
                ref mut window_id,
                ref mut rects,
                ref mut frames,
                ..
            } = r
            {
                *active_plane = Some(state.active_plane);
                *window_id = Some(id);
                *rects = Some(state.active_layout_rects());
                *frames = Some(state.rendered_frames());
            }
            r
        }
        IpcRequest::FocusWindow { id } => {
            if state.focus_window(id) {
                IpcResponse::ok_msg(format!("focused window {id}"))
            } else {
                IpcResponse::err(format!("window {id} not found"))
            }
        }
        IpcRequest::CloseWindow { id } => {
            if state.close_window(id) {
                IpcResponse::ok_msg(format!("closed window {id}"))
            } else {
                IpcResponse::err(format!("window {id} not found"))
            }
        }
        IpcRequest::ToggleDrawer { id } => match state.toggle_drawer(id) {
            Some(open) => {
                let mut r = IpcResponse::ok_msg(if open { "drawer opened" } else { "drawer closed" });
                if let IpcResponse::Ok { ref mut flag, ref mut frames, .. } = r {
                    *flag = Some(open);
                    *frames = Some(state.rendered_frames());
                }
                r
            }
            None => IpcResponse::err(format!("window {id} not found")),
        },
        IpcRequest::ToggleMinimize { id } => match state.toggle_minimize(id) {
            Some(minimized) => {
                let mut r = IpcResponse::ok_msg(if minimized { "minimized" } else { "restored" });
                if let IpcResponse::Ok { ref mut flag, .. } = r {
                    *flag = Some(minimized);
                }
                r
            }
            None => IpcResponse::err(format!("window {id} not found")),
        },
        IpcRequest::TogglePin { id } => match state.toggle_pin(id) {
            Some(pinned) => {
                let mut r = IpcResponse::ok_msg(if pinned { "pinned on top" } else { "unpinned" });
                if let IpcResponse::Ok { ref mut flag, .. } = r {
                    *flag = Some(pinned);
                }
                r
            }
            None => IpcResponse::err(format!("window {id} not found")),
        },
        IpcRequest::WindowMenu { id } => match state.window_menu(id) {
            Some(entries) => {
                let mut r = IpcResponse::empty_ok();
                if let IpcResponse::Ok { ref mut menu, .. } = r {
                    *menu = Some(entries);
                }
                r
            }
            None => IpcResponse::err(format!("window {id} not found")),
        },
        IpcRequest::HeaderHit { id, x, y } => {
            let rects = state.active_layout_rects();
            if let Some((_, rect)) = rects.iter().find(|(wid, _)| *wid == id) {
                let action = hit_test_header(rect.width, x, y);
                let mut r = IpcResponse::empty_ok();
                if let IpcResponse::Ok { ref mut header_action, .. } = r {
                    *header_action = Some(action);
                }
                r
            } else {
                IpcResponse::err(format!("window {id} not on active plane"))
            }
        }
        IpcRequest::MoveToPlane { id, plane } => {
            if state.move_to_plane(id, plane) {
                IpcResponse::ok_msg(format!("moved window {id} to plane {plane}"))
            } else {
                IpcResponse::err(format!("window {id} not found"))
            }
        }
        IpcRequest::SplitPane { left_id, right_id, ratio } => {
            if state.set_split(left_id, right_id, ratio) {
                let mut r = IpcResponse::ok_msg("split active");
                if let IpcResponse::Ok { ref mut rects, ref mut frames, .. } = r {
                    *rects = Some(state.active_layout_rects());
                    *frames = Some(state.rendered_frames());
                }
                r
            } else {
                IpcResponse::err("invalid split window ids")
            }
        }
        IpcRequest::ExitSplit => {
            state.exit_split();
            IpcResponse::ok_msg("exited split")
        }
        IpcRequest::LayoutRects => {
            let mut r = IpcResponse::empty_ok();
            if let IpcResponse::Ok { ref mut active_plane, ref mut rects, .. } = r {
                *active_plane = Some(state.active_plane);
                *rects = Some(state.active_layout_rects());
            }
            r
        }
        IpcRequest::Tick { dt_ms } => {
            let still_anim = state.tick((dt_ms / 1000.0).clamp(0.0, 0.25));
            let mut r = IpcResponse::empty_ok();
            if let IpcResponse::Ok { ref mut active_plane, ref mut animating, ref mut frames, .. } = r {
                *active_plane = Some(state.active_plane);
                *animating = Some(still_anim);
                *frames = Some(state.rendered_frames());
            }
            r
        }
        IpcRequest::FrameState => {
            let mut r = IpcResponse::empty_ok();
            if let IpcResponse::Ok { ref mut active_plane, ref mut frames, ref mut output, .. } = r {
                *active_plane = Some(state.active_plane);
                *frames = Some(state.rendered_frames());
                *output = Some(state.output.clone());
            }
            r
        }
        IpcRequest::PanoramaEnter => {
            let snap = state.enter_panorama_strip();
            let mut r = IpcResponse::ok_msg("panorama strip active");
            if let IpcResponse::Ok { ref mut panorama, .. } = r {
                *panorama = Some(snap);
            }
            r
        }
        IpcRequest::PanoramaAltTab => {
            let snap = state.enter_alt_tab_panorama();
            let mut r = IpcResponse::ok_msg("panorama alt-tab active");
            if let IpcResponse::Ok { ref mut panorama, .. } = r {
                *panorama = Some(snap);
            }
            r
        }
        IpcRequest::PanoramaScroll { delta_px } => {
            let snap = state.panorama_scroll(delta_px);
            let mut r = IpcResponse::empty_ok();
            if let IpcResponse::Ok { ref mut panorama, .. } = r {
                *panorama = Some(snap);
            }
            r
        }
        IpcRequest::PanoramaRelease => {
            let picked = state.release_panorama();
            let mut r = IpcResponse::ok_msg("panorama released");
            if let IpcResponse::Ok { picked: ref mut p, ref mut rects, ref mut frames, .. } = r {
                *p = Some(picked);
                *rects = Some(state.active_layout_rects());
                *frames = Some(state.rendered_frames());
            }
            r
        }
        IpcRequest::SetOutputMode { width, height, refresh_hz, scale } => {
            state.set_output_mode(width, height, refresh_hz, scale);
            let mut r = IpcResponse::ok_msg("output mode updated");
            if let IpcResponse::Ok { ref mut output, ref mut rects, .. } = r {
                *output = Some(state.output.clone());
                *rects = Some(state.active_layout_rects());
            }
            r
        }
    }
}

fn handle_client(stream: UnixStream, state: Arc<Mutex<ConcourseState>>) {
    let Ok(cloned) = stream.try_clone() else {
        return;
    };
    let reader = BufReader::new(cloned);
    let mut writer = stream;

    for line in reader.lines().map_while(Result::ok) {
        let trimmed = line.trim();
        if trimmed.is_empty() {
            continue;
        }
        let resp = match serde_json::from_str::<IpcRequest>(trimmed) {
            Ok(req) => {
                let mut guard = state.lock().expect("state mutex poisoned");
                handle_request(&mut guard, req)
            }
            Err(e) => IpcResponse::err(format!("invalid json request: {e}")),
        };
        if let Ok(json) = serde_json::to_string(&resp) {
            let _ = writeln!(writer, "{json}");
            let _ = writer.flush();
        }
    }
}

pub fn serve_unix(socket_path: &str, state: Arc<Mutex<ConcourseState>>) -> std::io::Result<()> {
    let path = Path::new(socket_path);
    if path.exists() {
        std::fs::remove_file(path)?;
    }
    let listener = UnixListener::bind(path)?;
    eprintln!("concourse-compositor listening on {socket_path}");

    for incoming in listener.incoming() {
        if let Ok(stream) = incoming {
            let st = Arc::clone(&state);
            std::thread::spawn(move || handle_client(stream, st));
        }
    }
    Ok(())
}
