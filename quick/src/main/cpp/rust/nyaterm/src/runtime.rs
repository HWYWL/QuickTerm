//! Runtime paths and the global tokio runtime injected by the bridge layer.
//!
//! Replaces NyaTerm's `runtime.rs` (paths from `app.path()`/`dirs`) and
//! `tauri::async_runtime` (spawn / block_on). On HarmonyOS the ArkTS side passes
//! the app's `filesDir` through the NAPI bridge.

use std::future::Future;
use std::path::PathBuf;
use std::sync::OnceLock;

use crate::bridge::AppHandle;
use crate::error::{AppError, AppResult};
use tokio::task::JoinHandle;

static CONFIG_DIR: OnceLock<PathBuf> = OnceLock::new();
static LOG_DIR: OnceLock<PathBuf> = OnceLock::new();
static RUNTIME: OnceLock<tokio::runtime::Runtime> = OnceLock::new();
static USERNAME: OnceLock<String> = OnceLock::new();

pub fn init(config_dir: PathBuf, log_dir: PathBuf) {
    let _ = CONFIG_DIR.set(config_dir);
    let _ = LOG_DIR.set(log_dir);
}

pub fn set_username(name: String) {
    let _ = USERNAME.set(name);
}

/// Current user name, injected by the bridge layer (defaults to "root").
pub fn username() -> String {
    USERNAME.get().cloned().unwrap_or_else(|| "root".to_string())
}

/// Home directory stand-in. On HarmonyOS there is no per-user home; the app's
/// config dir (filesDir) is used as the path-expansion base.
pub fn home_dir() -> Option<PathBuf> {
    CONFIG_DIR.get().cloned()
}

pub fn config_dir() -> AppResult<PathBuf> {
    CONFIG_DIR
        .get()
        .cloned()
        .ok_or_else(|| AppError::Config("config dir not initialized".to_string()))
}

/// Aligns with NyaTerm's `runtime::log_dir(&AppHandle)` signature; the handle is
/// ignored because paths are injected at startup on HarmonyOS.
pub fn log_dir(_app: &AppHandle) -> AppResult<PathBuf> {
    LOG_DIR
        .get()
        .cloned()
        .ok_or_else(|| AppError::Config("log dir not initialized".to_string()))
}

fn tokio_runtime() -> &'static tokio::runtime::Runtime {
    RUNTIME.get_or_init(|| {
        tokio::runtime::Builder::new_multi_thread()
            .worker_threads(2)
            .enable_all()
            .build()
            .expect("failed to build tokio runtime")
    })
}

/// Spawns a future on the global tokio runtime (replaces `tauri::async_runtime::spawn`).
pub fn spawn<F>(future: F) -> JoinHandle<F::Output>
where
    F: Future + Send + 'static,
    F::Output: Send + 'static,
{
    tokio_runtime().spawn(future)
}

/// Blocks on a future using the global tokio runtime (replaces `tauri::async_runtime::block_on`).
pub fn block_on<F: Future>(future: F) -> F::Output {
    tokio_runtime().block_on(future)
}
