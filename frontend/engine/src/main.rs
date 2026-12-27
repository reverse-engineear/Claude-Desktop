use anyhow::Result;
use claude_clone_engine::{AppState, DEFAULT_PORT};
use std::net::SocketAddr;
use std::path::PathBuf;
use tracing_subscriber::EnvFilter;

fn default_static_dir() -> Option<PathBuf> {
    if let Ok(dir) = std::env::var("CLAUDE_CLONE_STATIC_DIR") {
        if !dir.trim().is_empty() {
            return Some(PathBuf::from(dir));
        }
    }
    let candidates = [
        PathBuf::from("frontend/build/web"),
        PathBuf::from("../frontend/build/web"),
        PathBuf::from("build/web"),
    ];
    if let Ok(exe) = std::env::current_exe() {
        if let Some(dir) = exe.parent() {
            let mut p = dir.to_path_buf();
            for _ in 0..4 {
                p = p.join("..");
            }
            candidates.iter().chain(std::iter::once(&p.join("frontend/build/web"))).find(|c| c.join("index.html").exists()).cloned()
        } else {
            candidates.iter().find(|c| c.join("index.html").exists()).cloned()
        }
    } else {
        candidates.iter().find(|c| c.join("index.html").exists()).cloned()
    }
}

#[tokio::main]
async fn main() -> Result<()> {
    tracing_subscriber::fmt()
        .with_env_filter(
            EnvFilter::try_from_default_env()
                .unwrap_or_else(|_| EnvFilter::new("info,claude_clone_engine=debug,tower_http=warn")),
        )
        .with_target(false)
        .init();

    let mut host = std::env::var("CLAUDE_CLONE_HOST").unwrap_or_else(|_| "127.0.0.1".into());
    let mut port: u16 = std::env::var("CLAUDE_CLONE_PORT").ok().and_then(|p| p.parse().ok()).unwrap_or(DEFAULT_PORT);
    let mut data_dir = AppState::default_data_dir();
    let mut static_dir = default_static_dir();

    let mut args = std::env::args().skip(1);
    while let Some(arg) = args.next() {
        match arg.as_str() {
            "--host" => {
                if let Some(v) = args.next() {
                    host = v;
                }
            }
            "--port" | "-p" => {
                if let Some(v) = args.next() {
                    port = v.parse().map_err(|_| anyhow::anyhow!("Invalid port: {v}"))?;
                }
            }
            "--data-dir" => {
                if let Some(v) = args.next() {
                    data_dir = PathBuf::from(v);
                }
            }
            "--static-dir" => {
                if let Some(v) = args.next() {
                    static_dir = Some(PathBuf::from(v));
                }
            }
            "--no-static" => static_dir = None,
            "--version" | "-V" => {
                println!("claude-desktop-clone {}", env!("CARGO_PKG_VERSION"));
                return Ok(());
            }
            "--help" | "-h" => {
                println!(
                    "claude-desktop-clone {}\n\nUSAGE:\n  claude-desktop-clone [OPTIONS]\n\nOPTIONS:\n  --host <HOST>         Bind host (default 127.0.0.1, env CLAUDE_CLONE_HOST)\n  --port <PORT>         Bind port (default {}, env CLAUDE_CLONE_PORT)\n  --data-dir <PATH>     SQLite + MCP data directory (env CLAUDE_CLONE_DATA_DIR)\n  --static-dir <PATH>   Built frontend directory (env CLAUDE_CLONE_STATIC_DIR)\n  --no-static           Do not serve a frontend build\n  -V, --version         Print version\n  -h, --help            Print help\n",
                    env!("CARGO_PKG_VERSION"),
                    DEFAULT_PORT
                );
                return Ok(());
            }
            other => {
                eprintln!("Unknown argument: {other} (use --help)");
                std::process::exit(2);
            }
        }
    }

    let state = AppState::new(data_dir.clone())?;
    let addr: SocketAddr = format!("{host}:{port}").parse().map_err(|e| anyhow::anyhow!("Invalid listen address {host}:{port}: {e}"))?;

    println!("Claude Desktop Clone engine {}", env!("CARGO_PKG_VERSION"));
    println!("  API:      http://{addr}/api/health");
    println!("  Data dir: {}", data_dir.display());
    match &static_dir {
        Some(d) if d.join("index.html").exists() => println!("  Frontend: http://{addr}/  (from {})", d.display()),
        _ => println!("  Frontend: not served (launch the Flutter desktop app, or pass --static-dir)"),
    }

    // Connect enabled MCP servers in the background so startup is never blocked by a slow server.
    let mcp_state = state.clone();
    tokio::spawn(async move {
        mcp_state.mcp.connect_enabled_on_startup().await;
    });

    // Background scheduler for scheduled tasks.
    let sched_state = state.clone();
    tokio::spawn(async move {
        claude_clone_engine::scheduler::run_scheduler(sched_state).await;
    });

    let result = claude_clone_engine::serve(state.clone(), addr, static_dir).await;
    state.mcp.shutdown().await;
    result
}
