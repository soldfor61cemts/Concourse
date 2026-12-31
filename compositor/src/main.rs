mod anim;
#[cfg(feature = "smithay-backend")]
mod backend_smithay;
mod ipc;
mod layout;
mod panorama;
mod state;

use std::env;
use std::sync::{Arc, Mutex};

use state::ConcourseState;

const DEFAULT_SOCKET: &str = "/tmp/concourse-compositor.sock";

fn main() {
    let args: Vec<String> = env::args().collect();
    let socket = args
        .windows(2)
        .find(|w| w[0] == "--socket")
        .map(|w| w[1].as_str())
        .unwrap_or(DEFAULT_SOCKET);

    let state = Arc::new(Mutex::new(ConcourseState::default()));

    if args.iter().any(|a| a == "--info") {
        let guard = state.lock().expect("state lock");
        println!(
            "concourse-compositor v{}\n  socket: {socket}\n  output: {}x{} @{}Hz ({}x)\n  features: planes, split-pane (2px), universal-ssd-header, push-side-drawer (264px), custom-easings\n  smithay-backend feature: {}",
            env!("CARGO_PKG_VERSION"),
            guard.output.width,
            guard.output.height,
            guard.output.refresh_hz,
            guard.output.scale,
            cfg!(feature = "smithay-backend")
        );
        return;
    }

    if args.iter().any(|a| a == "--nested") {
        #[cfg(feature = "smithay-backend")]
        {
            if let Err(err) = backend_smithay::run_nested_winit(Arc::clone(&state), socket) {
                eprintln!("smithay backend error: {err}");
                std::process::exit(1);
            }
            return;
        }
        #[cfg(not(feature = "smithay-backend"))]
        {
            eprintln!("rebuild with: cargo build --features smithay-backend");
            std::process::exit(1);
        }
    }

    if let Err(err) = ipc::serve_unix(socket, state) {
        eprintln!("fatal: failed to bind IPC socket {socket}: {err}");
        std::process::exit(1);
    }
}
