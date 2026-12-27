pub mod agent;
pub mod api;
pub mod attachments;
pub mod db;
pub mod features;
pub mod mcp;
pub mod models;
pub mod providers;
pub mod scheduler;
pub mod seed;
pub mod state;
pub mod tools;
pub mod web;
pub mod workspace;

pub use models::{APP_VERSION, DEFAULT_PORT};
pub use state::AppState;

use anyhow::Result;
use std::net::SocketAddr;
use std::path::PathBuf;

/// Run the HTTP/WebSocket API server. When `static_dir` contains an index.html,
/// the built Flutter web app is served from the same origin at `/`.
pub async fn serve(state: AppState, addr: SocketAddr, static_dir: Option<PathBuf>) -> Result<()> {
    let mut app = api::router(state);
    if let Some(dist) = static_dir {
        if dist.join("index.html").exists() {
            use tower_http::services::{ServeDir, ServeFile};
            let index = dist.join("index.html");
            let serve = ServeDir::new(&dist).not_found_service(ServeFile::new(index));
            app = app.fallback_service(serve);
            tracing::info!("serving frontend from {}", dist.display());
        } else {
            tracing::warn!("static directory {} has no index.html; API only", dist.display());
        }
    }
    let listener = tokio::net::TcpListener::bind(addr).await?;
    tracing::info!("listening on http://{addr}");
    axum::serve(listener, app)
        .with_graceful_shutdown(async {
            let _ = tokio::signal::ctrl_c().await;
            tracing::info!("shutdown signal received");
        })
        .await?;
    Ok(())
}
