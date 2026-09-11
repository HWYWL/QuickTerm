//! nyaterm —— NyaTerm 后端核心向 HarmonyOS 的移植层。
//!
//! 剥离 Tauri 依赖：
//! - 事件推送：`tauri::AppHandle` → 自定义 `EventEmitter` 抽象（由桥接层经 TSFN 实现）。
//! - 路径获取：`app.path()` → 启动时由 ArkTS 注入的 `AppPaths`。
//! - 异步调度：`tauri::async_runtime::spawn` → `tokio::spawn`。
//! - 平台能力（剪贴板/文件对话框/字体/钥匙串/本地 PTY/串口/RDP/VNC）→ 下沉到 ArkTS。

pub mod bridge;
pub mod config;
pub mod core;
pub mod error;
pub mod ffi;
pub mod observability;
pub mod runtime;
pub mod storage;
pub mod tray;
pub mod utils;
