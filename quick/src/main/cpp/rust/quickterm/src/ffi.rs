//! C ABI bridge layer for the NAPI host (`napi_init.cpp`).
//!
//! Exposes the minimal SSH session surface used by the HarmonyOS frontend:
//! init / set_event_callback / create_session / write / resize / disconnect.
//!
//! Events are delivered as `(event: &str, payload: &str)` pairs through a C
//! callback, which the host wraps in a TSFN to reach ArkTS. Session ids are the
//! UUID strings QuickTerm generates internally; the frontend learns them from the
//! `session-created` event (and the `terminal-output-{id}` event name).

use std::ffi::{CStr, CString, c_char};
use std::path::PathBuf;
use std::sync::atomic::{AtomicI32, Ordering};
use std::sync::{Arc, OnceLock};
use std::time::Duration;

use serde_json::{Value, json};

use crate::bridge::{self, AppHandle, EventEmitter};
use crate::config::TunnelConfig;
use crate::core::causality::{causality_script, parse_causality_output};
use crate::core::monitoring::ascend_npu::{ASCEND_NPU_OVERVIEW_SCRIPT, parse_npu_overview_output};
use crate::core::monitoring::docker::{
    docker_compose_projects_script, docker_compose_services_script, docker_container_details_script,
    docker_images_script, docker_logs_follow_script, docker_networks_script,
    docker_overview_script, docker_volumes_script,
    parse_compose_projects, parse_compose_services_output, parse_docker_container_details_output,
    parse_docker_images_output, parse_docker_networks_output, parse_docker_overview_output,
    parse_docker_volumes_output, split_compose_services_output,
};
use crate::core::monitoring::gpu::{GPU_OVERVIEW_SCRIPT, parse_gpu_overview_output};
use crate::core::monitoring::stats::{RemoteStatsSampler, build_stats_script, parse_stats_output};
use crate::core::rdp::{RdpConnectConfig, RdpInputEvent, RdpSessionManager};
use crate::core::remote_exec::{
    RemoteStreamEnd, exec_ssh_session_command, stop_remote_stream, stream_ssh_session_command,
};
use crate::core::sftp::{
    RemoteBinaryFile, cancel_transfer, create_remote_dir, delete_remote_file,
    download_remote_directory, download_remote_file, get_home_dir, list_remote_dir, pause_transfer,
    read_remote_file_head, read_remote_file_text, rename_remote_file, resume_transfer,
    upload_local_file, write_remote_file_text,
};
use crate::core::ssh::{
    HostKeyVerifyManager, PendingAuthManager, PendingSshAgentAuthManager, PendingSshAuthManager,
    SshAuthResponse, SshConfig, TunnelManager, create_ssh_session,
};
use crate::core::{
    ExistingFileBehavior, InputOrigin, InputSensitivity, RecordingContext, RecordingManager,
    RecordingMode, RecordingProfile, RotationPolicy, SerialSessionConfig, SessionCommand,
    SessionManager, TelnetEnterMode, TelnetSessionConfig, create_external_serial_session,
    create_serial_session, create_telnet_session, feed_external_serial, is_external_transport,
    list_serial_ports,
};

static SESSION_MANAGER: OnceLock<Arc<SessionManager>> = OnceLock::new();
static HOST_KEY_MANAGER: OnceLock<Arc<HostKeyVerifyManager>> = OnceLock::new();
static SSH_AUTH_MANAGER: OnceLock<Arc<PendingSshAuthManager>> = OnceLock::new();
static OTP_AUTH_MANAGER: OnceLock<Arc<PendingAuthManager>> = OnceLock::new();
static TUNNEL_MANAGER: OnceLock<Arc<TunnelManager>> = OnceLock::new();
static RECORDING_MANAGER: OnceLock<Arc<RecordingManager>> = OnceLock::new();
static RDP_MANAGER: OnceLock<Arc<RdpSessionManager>> = OnceLock::new();
static MONITOR_SAMPLER: OnceLock<RemoteStatsSampler> = OnceLock::new();
static REQ_COUNTER: AtomicI32 = AtomicI32::new(1);

fn next_request_id() -> i32 {
    REQ_COUNTER.fetch_add(1, Ordering::Relaxed)
}

/// C callback signature: `cb(event_ptr, event_len, payload_ptr, payload_len)`.
type EmitCallback = unsafe extern "C" fn(*const u8, i32, *const u8, i32);

static EMIT_CB: OnceLock<EmitCallback> = OnceLock::new();

struct CEventEmitter;

impl EventEmitter for CEventEmitter {
    fn emit(&self, event: &str, payload: &str) {
        if let Some(cb) = EMIT_CB.get() {
            unsafe {
                cb(
                    event.as_ptr(),
                    event.len() as i32,
                    payload.as_ptr(),
                    payload.len() as i32,
                );
            }
        }
    }
}

fn manager() -> Arc<SessionManager> {
    SESSION_MANAGER
        .get()
        .cloned()
        .expect("quick_init must be called first")
}

/// 跨调用保持的远端资源采样器：CPU 使用率与网络速率需要相邻两次采样做差分，
/// 因此必须复用同一实例（按会话保存上次计数快照）。
fn monitor_sampler() -> &'static RemoteStatsSampler {
    MONITOR_SAMPLER.get_or_init(RemoteStatsSampler::default)
}

fn cstr<'a>(ptr: *const c_char) -> String {
    if ptr.is_null() {
        String::new()
    } else {
        unsafe { CStr::from_ptr(ptr) }
            .to_string_lossy()
            .into_owned()
    }
}

fn emit_str(event: &str, payload: &str) {
    if let Some(cb) = EMIT_CB.get() {
        unsafe {
            cb(
                event.as_ptr(),
                event.len() as i32,
                payload.as_ptr(),
                payload.len() as i32,
            );
        }
    }
}

/// Initializes paths, global singletons, and the event emitter.
/// Returns 0 on success, non-zero on failure.
#[unsafe(no_mangle)]
pub extern "C" fn quick_init(config_dir: *const c_char, log_dir: *const c_char) -> i32 {
    let config_dir = PathBuf::from(cstr(config_dir));
    let log_dir = PathBuf::from(cstr(log_dir));
    crate::runtime::init(config_dir.clone(), log_dir);

    // 初始化 redb 存储，并把 TOFU 主机密钥策略设为「自动接受」。
    // 默认 "prompt" 会卡住等待前端确认 host-key-verify，真机验证时先自动接受。
    let _ = crate::storage::init(&config_dir);
    let app = AppHandle;
    if let Ok(mut settings) = crate::config::load_app_settings(&app) {
        if settings.security.host_key_policy == "prompt" {
            settings.security.host_key_policy = "accept".to_string();
            let _ = crate::config::save_app_settings(&app, &settings);
        }
    }

    let session_manager = Arc::new(SessionManager::new());
    session_manager.set_app_handle(AppHandle);
    bridge::manage(session_manager.clone());
    let _ = SESSION_MANAGER.set(session_manager);

    // SSH 会话必需的全局单例：TOFU 主机验证、隧道、录制、认证待处理队列。
    // 缺少 HostKeyVerifyManager 时，SSH 的 TOFU "prompt" 模式会因 try_state
    // 失败而直接连接失败（russh::Error::Keys），因此必须注册。
    // 同时保存 Arc 副本，供 ffi 应答函数（respond_auth / respond_otp / ...）使用。
    let host_key = Arc::new(HostKeyVerifyManager::new());
    let tunnel = Arc::new(TunnelManager::new());
    let otp = Arc::new(PendingAuthManager::new());
    let ssh_auth = Arc::new(PendingSshAuthManager::new());
    bridge::manage(host_key.clone());
    bridge::manage(tunnel.clone());
    let recording = Arc::new(RecordingManager::new());
    bridge::manage(recording.clone());
    let _ = RECORDING_MANAGER.set(recording);
    bridge::manage(otp.clone());
    bridge::manage(ssh_auth.clone());
    bridge::manage(Arc::new(PendingSshAgentAuthManager::new()));
    let _ = HOST_KEY_MANAGER.set(host_key);
    let _ = TUNNEL_MANAGER.set(tunnel);
    let _ = OTP_AUTH_MANAGER.set(otp);
    let _ = SSH_AUTH_MANAGER.set(ssh_auth);

    // RDP 会话管理器（IronRDP 引擎）。事件经 CEventEmitter 上行为
    // `rdp-state-{session_id}` / `rdp-frame` / `rdp-pointer-{session_id}` /
    // `rdp-certificate-verify`。
    let rdp = Arc::new(RdpSessionManager::new());
    bridge::manage(rdp.clone());
    let _ = RDP_MANAGER.set(rdp);

    bridge::set_emitter(Arc::new(CEventEmitter));
    0
}

/// Installs the event callback used to deliver `(event, payload)` pairs.
#[unsafe(no_mangle)]
pub extern "C" fn quick_set_event_callback(cb: Option<EmitCallback>) {
    if let Some(cb) = cb {
        let _ = EMIT_CB.set(cb);
    }
}

/// Creates an SSH session from a JSON `SshConfig`. Returns 0 if the request was
/// accepted (creation runs on the runtime). The resulting session id is
/// delivered via the `session-created` event; failures via `session-error`.
#[unsafe(no_mangle)]
pub extern "C" fn quick_create_session(config_json: *const c_char) -> i32 {
    let json = cstr(config_json);
    let config: SshConfig = match serde_json::from_str(&json) {
        Ok(config) => config,
        Err(error) => {
            emit_str("session-error", &error.to_string());
            return -1;
        }
    };

    let name = config.name.clone();
    let host = config.host.clone();
    let connection_id = config.connection_id.clone();
    let manager = manager();
    let app = AppHandle;

    crate::runtime::spawn(async move {
        match create_ssh_session(app, manager, config, None, None, None, None, None).await {
            Ok(session_id) => {
                let payload = json!({
                    "session_id": session_id,
                    "name": name,
                    "host": host,
                    "connection_id": connection_id,
                });
                emit_str("session-created", &payload.to_string());
            }
            Err(error) => {
                let payload = json!({
                    "connection_id": connection_id,
                    "error": error.to_string(),
                });
                emit_str("session-error", &payload.to_string());
            }
        }
    });
    0
}

/// Telnet session JSON config (snake_case, mirroring `TelnetSessionConfig`).
/// Optional fields fall back to the sensible defaults in `TelnetSessionConfig::default`.
#[derive(serde::Deserialize)]
struct QuickTelnetConfig {
    name: String,
    host: String,
    #[serde(default = "default_telnet_port")]
    port: u16,
    #[serde(default)]
    username: String,
    #[serde(default)]
    password: Option<String>,
    #[serde(default)]
    encoding: String,
    #[serde(default)]
    backspace_mode: String,
    #[serde(default)]
    enter_mode: String,
    #[serde(default)]
    connection_id: Option<String>,
}

fn default_telnet_port() -> u16 {
    23
}

/// Creates a Telnet session from a JSON config. Mirrors `quick_create_session`:
/// the session id is delivered via `session-created`, failures via `session-error`.
#[unsafe(no_mangle)]
pub extern "C" fn quick_create_telnet_session(config_json: *const c_char) -> i32 {
    let json = cstr(config_json);
    let config: QuickTelnetConfig = match serde_json::from_str(&json) {
        Ok(config) => config,
        Err(error) => {
            emit_str("session-error", &error.to_string());
            return -1;
        }
    };

    let name = config.name.clone();
    let host = config.host.clone();
    let connection_id = config.connection_id.clone();

    let mut session_config = TelnetSessionConfig::default();
    session_config.name = config.name;
    session_config.host = config.host;
    session_config.port = config.port;
    session_config.username = config.username;
    session_config.password = config.password;
    if !config.encoding.is_empty() {
        session_config.encoding = config.encoding;
    }
    if !config.backspace_mode.is_empty() {
        session_config.backspace_mode = config.backspace_mode;
    }
    if !config.enter_mode.is_empty() {
        session_config.enter_mode = TelnetEnterMode::from_config_value(&config.enter_mode);
    }

    let manager = manager();
    let app = AppHandle;
    crate::runtime::spawn(async move {
        match create_telnet_session(
            app,
            manager,
            session_config,
            connection_id.clone(),
            None,
            None,
            None,
        )
        .await
        {
            Ok(session_id) => {
                let payload = json!({
                    "session_id": session_id,
                    "name": name,
                    "host": host,
                    "connection_id": connection_id,
                });
                emit_str("session-created", &payload.to_string());
            }
            Err(error) => {
                let payload = json!({
                    "connection_id": connection_id,
                    "error": error.to_string(),
                });
                emit_str("session-error", &payload.to_string());
            }
        }
    });
    0
}

/// Serial session JSON config (snake_case, mirroring `SerialSessionConfig`).
#[derive(serde::Deserialize)]
struct QuickSerialConfig {
    name: String,
    #[serde(alias = "port_path", alias = "device", alias = "portPath")]
    port_path: String,
    #[serde(default = "default_serial_baud", alias = "baudRate")]
    baud_rate: u32,
    #[serde(default = "default_serial_data_bits", alias = "dataBits")]
    data_bits: u8,
    #[serde(default = "default_serial_stop_bits", alias = "stopBits")]
    stop_bits: u8,
    #[serde(default)]
    parity: String,
    #[serde(default, alias = "flowControl")]
    flow_control: String,
    #[serde(default)]
    encoding: String,
    /// `""` / `"posix"` = local device node, `"external"` = ArkTS-pumped link.
    #[serde(default)]
    transport: String,
    #[serde(default)]
    connection_id: Option<String>,
}

fn default_serial_baud() -> u32 {
    115200
}

fn default_serial_data_bits() -> u8 {
    8
}

fn default_serial_stop_bits() -> u8 {
    1
}

/// Creates a Serial session from a JSON config. Mirrors `quick_create_telnet_session`.
#[unsafe(no_mangle)]
pub extern "C" fn quick_create_serial_session(config_json: *const c_char) -> i32 {
    let json = cstr(config_json);
    let config: QuickSerialConfig = match serde_json::from_str(&json) {
        Ok(config) => config,
        Err(error) => {
            emit_str("session-error", &error.to_string());
            return -1;
        }
    };

    let name = config.name.clone();
    let port_path = config.port_path.clone();
    let connection_id = config.connection_id.clone();

    let mut session_config = SerialSessionConfig::default();
    session_config.name = config.name;
    session_config.port_path = config.port_path;
    session_config.baud_rate = config.baud_rate;
    session_config.data_bits = config.data_bits;
    session_config.stop_bits = config.stop_bits;
    if !config.parity.is_empty() {
        session_config.parity = config.parity;
    }
    if !config.flow_control.is_empty() {
        session_config.flow_control = config.flow_control;
    }
    if !config.encoding.is_empty() {
        session_config.encoding = config.encoding;
    }
    session_config.transport = config.transport;

    // "external" means the ArkTS layer owns the physical link (USB serial or
    // Bluetooth SPP) and pumps bytes in via `quickSerialFeed`; anything else
    // keeps the legacy POSIX device-node behaviour.
    let external = is_external_transport(&session_config);

    let manager = manager();
    let app = AppHandle;
    crate::runtime::spawn(async move {
        let created = if external {
            create_external_serial_session(app, manager, session_config, connection_id.clone(), None, None).await
        } else {
            create_serial_session(app, manager, session_config, connection_id.clone(), None, None).await
        };
        match created {
            Ok(session_id) => {
                let payload = json!({
                    "session_id": session_id,
                    "name": name,
                    "port_path": port_path,
                    "connection_id": connection_id,
                });
                emit_str("session-created", &payload.to_string());
            }
            Err(error) => {
                let payload = json!({
                    "connection_id": connection_id,
                    "error": error.to_string(),
                });
                emit_str("session-error", &payload.to_string());
            }
        }
    });
    0
}

/// Feeds bytes received from the physical link (USB serial / Bluetooth SPP)
/// into a running external-transport serial session.
///
/// Returns 0 on success, -1 when the session id is unknown — the caller should
/// then stop pumping and close the link.
#[unsafe(no_mangle)]
pub extern "C" fn quick_serial_feed(session_id: *const c_char, data: *const u8, len: i32) -> i32 {
    let session_id = cstr(session_id);
    if session_id.is_empty() || data.is_null() || len <= 0 {
        return -1;
    }
    let data = unsafe { std::slice::from_raw_parts(data, len as usize) }.to_vec();
    if feed_external_serial(&session_id, data) {
        0
    } else {
        -1
    }
}

/// Enumerates local serial device nodes. Returns a JSON string array
/// (e.g. `["/dev/ttyS0","/dev/ttyUSB0"]`) allocated with `CString`; the caller
/// must release it via `quick_free_string`.
#[unsafe(no_mangle)]
pub extern "C" fn quick_list_serial_ports() -> *mut c_char {
    let ports = list_serial_ports();
    let json = serde_json::to_string(&ports).unwrap_or_else(|_| "[]".to_string());
    match CString::new(json) {
        Ok(s) => s.into_raw(),
        Err(_) => std::ptr::null_mut(),
    }
}

/// Releases a string previously returned by `quick_list_serial_ports`.
#[unsafe(no_mangle)]
pub extern "C" fn quick_free_string(s: *mut c_char) {
    if !s.is_null() {
        unsafe {
            drop(CString::from_raw(s));
        }
    }
}

/// 解析第三方终端工具的会话导出，供导入面板预览与合并。
///
/// `dir` 是 ArkTS 铺好的临时目录真实路径（picker 给的是 URI，Rust 读不到），`kind` 决定
/// 分派到哪个解析器（xshell / mobaxterm / securecrt / windterm / finalshell / electerm），
/// `master_password` 仅 WindTerm 用得上，其它来源传空串。
///
/// **只解析、不落库**：返回 `{"sessions":[…],"warnings":[…],"skipped":n,"error":"…"}`，
/// 由 ArkTS 合并进 SessionStore。失败也返回 JSON（`error` 字段）而不是 null，
/// 前台要能显示「WindTerm 主密码不正确」这类具体原因。
/// 同步执行：纯本地读文件，没有网络与等待。返回串由调用方用 `quick_free_string` 释放。
#[unsafe(no_mangle)]
pub extern "C" fn quick_import_scan(
    dir: *const c_char,
    kind: *const c_char,
    master_password: *const c_char,
) -> *mut c_char {
    let dir = cstr(dir);
    let kind = cstr(kind);
    let master_password = cstr(master_password);
    let password = if master_password.is_empty() {
        None
    } else {
        Some(master_password.as_str())
    };

    let scan = crate::core::importer::scan(&dir, &kind, password);
    let json = serde_json::to_string(&scan).unwrap_or_else(|error| {
        format!("{{\"sessions\":[],\"warnings\":[],\"skipped\":0,\"error\":\"{error}\"}}")
    });
    match CString::new(json) {
        Ok(s) => s.into_raw(),
        Err(_) => std::ptr::null_mut(),
    }
}

/// Writes raw bytes to a session's terminal input.
#[unsafe(no_mangle)]
pub extern "C" fn quick_write(session_id: *const c_char, data: *const u8, len: i32) -> i32 {
    let session_id = cstr(session_id);
    if session_id.is_empty() || data.is_null() || len <= 0 {
        return -1;
    }
    let data = unsafe { std::slice::from_raw_parts(data, len as usize) }.to_vec();
    let manager = manager();
    crate::runtime::spawn(async move {
        let command = SessionCommand::Write {
            data,
            automated: false,
            origin: InputOrigin::Keyboard,
            sensitivity: InputSensitivity::Normal,
        };
        let _ = manager.send_command(&session_id, command).await;
    });
    0
}

/// Resizes the session's PTY.
#[unsafe(no_mangle)]
pub extern "C" fn quick_resize(session_id: *const c_char, cols: i32, rows: i32) -> i32 {
    let session_id = cstr(session_id);
    if session_id.is_empty() {
        return -1;
    }
    let manager = manager();
    crate::runtime::spawn(async move {
        let command = SessionCommand::Resize {
            cols: cols.max(1) as u32,
            rows: rows.max(1) as u32,
        };
        let _ = manager.send_command(&session_id, command).await;
    });
    0
}

/// Acknowledges that the frontend has rendered `bytes` bytes of terminal output.
///
/// QuickTerm 前端在消费 `terminal-output-{sid}` 事件后回调此函数，驱动输出
/// 合并器的流控水位（`unacked_bytes`）回落，避免长时间运行后触发
/// `PauseOutput`（1MB）乃至 `Close`（64MB）。
#[unsafe(no_mangle)]
pub extern "C" fn quick_ack_output(session_id: *const c_char, bytes: i32) -> i32 {
    let session_id = cstr(session_id);
    if session_id.is_empty() || bytes <= 0 {
        return -1;
    }
    let manager = manager();
    crate::runtime::spawn(async move {
        let command = SessionCommand::AckOutput {
            bytes: bytes as usize,
        };
        let _ = manager.send_command(&session_id, command).await;
    });
    0
}

/// Disconnects and removes a session.
#[unsafe(no_mangle)]
pub extern "C" fn quick_disconnect(session_id: *const c_char) -> i32 {
    let session_id = cstr(session_id);
    if session_id.is_empty() {
        return -1;
    }
    let manager = manager();
    crate::runtime::spawn(async move {
        let _ = manager
            .send_command(&session_id, SessionCommand::Close)
            .await;
        manager.remove_session(&session_id).await;
        // 清掉监控采样快照，避免会话 id 复用时沿用旧计数
        monitor_sampler().clear_session(&session_id).await;
    });
    0
}

// ── 认证交互应答 ───────────────────────────────────────────────────────────

/// Accept / reject a host key (TOFU `host-key-verify` request).
#[unsafe(no_mangle)]
pub extern "C" fn quick_respond_host_key(request_id: *const c_char, accepted: i32) -> i32 {
    let request_id = cstr(request_id);
    if request_id.is_empty() {
        return -1;
    }
    let Some(mgr) = HOST_KEY_MANAGER.get() else {
        return -1;
    };
    let mgr = mgr.clone();
    crate::runtime::spawn(async move {
        let _ = mgr.respond(&request_id, accepted != 0).await;
    });
    0
}

/// 导出 known_hosts 全文（主机密钥管理页展示 / 导出）。
///
/// 同步返回即可：只读一次本地存储，没有网络与异步等待，因此不需要走事件通道。
/// 返回的字符串由调用方用 `quick_free_string` 释放；失败返回 null。
#[unsafe(no_mangle)]
pub extern "C" fn quick_known_hosts_export() -> *mut c_char {
    match crate::storage::render_known_hosts_export() {
        Ok(text) => match CString::new(text) {
            Ok(s) => s.into_raw(),
            Err(_) => std::ptr::null_mut(),
        },
        Err(_) => std::ptr::null_mut(),
    }
}

/// 用给定文本整体覆盖 known_hosts（删除单条 / 清空 / 导入都走它）。
///
/// 为什么是「整体替换」而不是「按行删除」：known_hosts 的分组、去重与排序规则归存储层管，
/// 逐条删就得在这里再实现一套解析；而管理页本来就把全文交给用户改，删一条 = 改文本 + 写回，
/// 语义最直白，顺带白拿了「导入别人的 known_hosts」能力。
/// 返回 0 = 成功，-1 = 失败。
#[unsafe(no_mangle)]
pub extern "C" fn quick_known_hosts_replace(content: *const c_char) -> i32 {
    let text = cstr(content);
    match crate::storage::replace_known_hosts_export(&text) {
        Ok(_) => 0,
        Err(_) => -1,
    }
}

/// ZMODEM：接受一次下载（远端 `sz`），把它保存到 `save_dir`。
///
/// 命令是**异步投递**的（会话的 I/O 循环在另一个任务里消费它），所以返回 0 只表示「已投递」；
/// 真正的进度与结果由 `zmodem-event-{session_id}` 事件回报
/// （detected / progress / complete / failed）。会话不存在时在后台记一条 warn ——
/// 与 quick_write 同一套错误口径（同步返回值只用来表达参数错误）。
///
/// 语义前提（来自 ZmodemTransfer）：只有在传输仍处于「等待用户决定」状态时接受才生效，
/// 中途重连或取消后再调用是静默空操作。
#[unsafe(no_mangle)]
pub extern "C" fn quick_zmodem_accept_download(
    session_id: *const c_char,
    save_dir: *const c_char,
) -> i32 {
    let session_id = cstr(session_id);
    let save_dir = cstr(save_dir);
    if session_id.is_empty() || save_dir.is_empty() {
        return -1;
    }
    let manager = manager();
    crate::runtime::spawn(async move {
        let cmd = SessionCommand::ZmodemAcceptDownload {
            save_dir: PathBuf::from(save_dir),
        };
        if let Err(error) = manager.send_command(&session_id, cmd).await {
            tracing::warn!(session_id = %session_id, error = %error, "zmodem accept download failed");
        }
    });
    0
}

/// ZMODEM：接受一次上传（远端 `rz`）——把 `files_json`（JSON 字符串数组，本地沙箱路径）发过去。
///
/// `conflict_mode`：`"overwrite"`（默认）或 `"skip"`，转成原生枚举由 `from_wire` 兜底；
/// `preserve_timestamps != 0` 时把本地 mtime 通过 ZFILE 带上，远端保存后时间不变。
#[unsafe(no_mangle)]
pub extern "C" fn quick_zmodem_accept_upload(
    session_id: *const c_char,
    files_json: *const c_char,
    conflict_mode: *const c_char,
    preserve_timestamps: i32,
) -> i32 {
    let session_id = cstr(session_id);
    let files_json = cstr(files_json);
    let mode = cstr(conflict_mode);
    if session_id.is_empty() || files_json.is_empty() {
        return -1;
    }
    let files: Vec<PathBuf> = match serde_json::from_str::<Vec<String>>(&files_json) {
        Ok(list) => list.into_iter().map(PathBuf::from).collect(),
        Err(_) => return -1,
    };
    if files.is_empty() {
        return -1;
    }
    let conflict = crate::core::zmodem::ZmodemUploadConflictMode::from_wire(Some(mode.as_str()));
    let manager = manager();
    crate::runtime::spawn(async move {
        let cmd = SessionCommand::ZmodemAcceptUpload {
            files,
            conflict_mode: conflict,
            preserve_timestamps: preserve_timestamps != 0,
        };
        if let Err(error) = manager.send_command(&session_id, cmd).await {
            tracing::warn!(session_id = %session_id, error = %error, "zmodem accept upload failed");
        }
    });
    0
}

/// ZMODEM：取消当前传输（原生侧同时清掉「预置上传」并给远端发取消序列）。
#[unsafe(no_mangle)]
pub extern "C" fn quick_zmodem_cancel(session_id: *const c_char) -> i32 {
    let session_id = cstr(session_id);
    if session_id.is_empty() {
        return -1;
    }
    let manager = manager();
    crate::runtime::spawn(async move {
        if let Err(error) = manager
            .send_command(&session_id, SessionCommand::ZmodemCancel)
            .await
        {
            tracing::warn!(session_id = %session_id, error = %error, "zmodem cancel failed");
        }
    });
    0
}

/// Respond to an `ssh-auth-request` (password / passphrase / key). `response_json`
/// is a JSON `SshAuthResponse`, or `"null"`/empty to cancel.
#[unsafe(no_mangle)]
pub extern "C" fn quick_respond_ssh_auth(
    request_id: *const c_char,
    response_json: *const c_char,
) -> i32 {
    let request_id = cstr(request_id);
    let response_json = cstr(response_json);
    if request_id.is_empty() {
        return -1;
    }
    let Some(mgr) = SSH_AUTH_MANAGER.get() else {
        return -1;
    };
    let mgr = mgr.clone();
    let trimmed = response_json.trim();
    let response: Option<SshAuthResponse> = if trimmed.is_empty() || trimmed == "null" {
        None
    } else {
        serde_json::from_str(trimmed).ok()
    };
    crate::runtime::spawn(async move {
        let _ = mgr.respond(&request_id, response).await;
    });
    0
}

/// Respond to an `otp-request` (keyboard-interactive prompts). `responses_json`
/// is a JSON array of strings (length must match prompts), or `"null"` to cancel.
#[unsafe(no_mangle)]
pub extern "C" fn quick_respond_otp(
    request_id: *const c_char,
    responses_json: *const c_char,
) -> i32 {
    let request_id = cstr(request_id);
    let responses_json = cstr(responses_json);
    if request_id.is_empty() {
        return -1;
    }
    let Some(mgr) = OTP_AUTH_MANAGER.get() else {
        return -1;
    };
    let mgr = mgr.clone();
    let trimmed = responses_json.trim();
    let responses: Option<Vec<String>> = if trimmed.is_empty() || trimmed == "null" {
        None
    } else {
        serde_json::from_str(trimmed).ok()
    };
    crate::runtime::spawn(async move {
        let _ = mgr.respond(&request_id, responses).await;
    });
    0
}

// ── SFTP（结果通过 `quick-sftp-*` 事件返回，requestId 用于匹配）────────────────

fn emit_sftp(
    event: &str,
    req_id: i32,
    session_id: &str,
    result: Result<Value, String>,
    extra: Value,
) {
    match result {
        Ok(value) => {
            let mut payload = json!({ "requestId": req_id, "ok": true, "session_id": session_id });
            if !value.is_null() {
                payload["data"] = value;
            }
            if !extra.is_null() {
                payload["extra"] = extra;
            }
            emit_str(event, &payload.to_string());
        }
        Err(error) => {
            let payload = json!({ "requestId": req_id, "ok": false, "session_id": session_id, "error": error });
            emit_str(event, &payload.to_string());
        }
    }
}

/// 把后端 `AppResult<T>` 归一化为 `Result<Value, String>` 供事件负载使用。
fn to_value_result<T: serde::Serialize>(r: crate::error::AppResult<T>) -> Result<Value, String> {
    match r {
        Ok(v) => serde_json::to_value(v).map_err(|e| e.to_string()),
        Err(e) => Err(e.to_string()),
    }
}

#[unsafe(no_mangle)]
pub extern "C" fn quick_sftp_home(session_id: *const c_char) -> i32 {
    let session_id = cstr(session_id);
    if session_id.is_empty() {
        return -1;
    }
    let manager = manager();
    let req_id = next_request_id();
    crate::runtime::spawn(async move {
        let result = to_value_result(get_home_dir(manager, &session_id).await);
        emit_sftp("quick-sftp-home", req_id, &session_id, result, Value::Null);
    });
    req_id
}

#[unsafe(no_mangle)]
pub extern "C" fn quick_sftp_list(session_id: *const c_char, path: *const c_char) -> i32 {
    let session_id = cstr(session_id);
    let path = cstr(path);
    if session_id.is_empty() {
        return -1;
    }
    let manager = manager();
    let req_id = next_request_id();
    crate::runtime::spawn(async move {
        let result = to_value_result(list_remote_dir(manager, &session_id, &path, None).await);
        emit_sftp("quick-sftp-list", req_id, &session_id, result, Value::Null);
    });
    req_id
}

#[unsafe(no_mangle)]
pub extern "C" fn quick_sftp_read_text(session_id: *const c_char, path: *const c_char) -> i32 {
    let session_id = cstr(session_id);
    let path = cstr(path);
    if session_id.is_empty() {
        return -1;
    }
    let manager = manager();
    let req_id = next_request_id();
    crate::runtime::spawn(async move {
        let result = to_value_result(
            read_remote_file_text(manager, &session_id, &path, 10 * 1024 * 1024).await,
        );
        emit_sftp("quick-sftp-text", req_id, &session_id, result, Value::Null);
    });
    req_id
}

/// 读取远端文件头部若干字节（`quick-sftp-head` 事件，负载含 `headHex`）。
///
/// 用于前端按魔数识别文件真实类型：扩展名缺失或不可信时，先嗅探头部字节再决定
/// 用内置编辑器还是图片查看器打开。与大文件保护无关，因此**不因文件过大而拒绝**；
/// `max_bytes` 只取头部，上限 64 KiB 兜底，防止前端传入异常值导致整文件拉取。
#[unsafe(no_mangle)]
pub extern "C" fn quick_sftp_read_head(
    session_id: *const c_char,
    path: *const c_char,
    max_bytes: i32,
) -> i32 {
    let session_id = cstr(session_id);
    let path = cstr(path);
    if session_id.is_empty() {
        return -1;
    }
    let max_bytes = if max_bytes > 0 {
        (max_bytes as u64).min(64 * 1024)
    } else {
        512
    };
    let manager = manager();
    let req_id = next_request_id();
    crate::runtime::spawn(async move {
        let result = match read_remote_file_head(manager, &session_id, &path, max_bytes).await {
            Ok(file) => {
                let RemoteBinaryFile {
                    path,
                    size,
                    mtime,
                    content_bytes,
                    ..
                } = file;
                let head_len = content_bytes.len();
                Ok(json!({
                    "path": path,
                    "size": size,
                    "mtime": mtime,
                    "headLen": head_len,
                    // 十六进制而非字节数组，避免 Vec<u8> 序列化成庞大的 JSON 数字数组
                    "headHex": hex::encode(&content_bytes),
                }))
            }
            Err(error) => Err(error.to_string()),
        };
        emit_sftp("quick-sftp-head", req_id, &session_id, result, Value::Null);
    });
    req_id
}

#[unsafe(no_mangle)]
pub extern "C" fn quick_sftp_write_text(
    session_id: *const c_char,
    path: *const c_char,
    content: *const c_char,
) -> i32 {
    let session_id = cstr(session_id);
    let path = cstr(path);
    let content = cstr(content);
    if session_id.is_empty() {
        return -1;
    }
    let manager = manager();
    let req_id = next_request_id();
    crate::runtime::spawn(async move {
        let result = to_value_result(
            write_remote_file_text(
                manager,
                &session_id,
                &path,
                &content,
                None,
                None,
                None,
                true,
            )
            .await,
        );
        emit_sftp("quick-sftp-done", req_id, &session_id, result, Value::Null);
    });
    req_id
}

/// 带冲突检测的文本写入。`expected_mtime` / `expected_size` 传负数表示不校验，
/// `expected_hash` 传空串表示不校验；`force` 为 0 时若远端文件与预期不符，
/// 后端返回 `{"status":"conflict"}` 而不覆盖，交由前端决定是否强制写入。
#[unsafe(no_mangle)]
pub extern "C" fn quick_sftp_write_text_checked(
    session_id: *const c_char,
    path: *const c_char,
    content: *const c_char,
    expected_mtime: i64,
    expected_size: i64,
    expected_hash: *const c_char,
    force: i32,
) -> i32 {
    let session_id = cstr(session_id);
    let path = cstr(path);
    let content = cstr(content);
    let expected_hash = cstr(expected_hash);
    if session_id.is_empty() {
        return -1;
    }
    let expected_mtime = (expected_mtime >= 0).then_some(expected_mtime as u64);
    let expected_size = (expected_size >= 0).then_some(expected_size as u64);
    let expected_hash = (!expected_hash.is_empty()).then_some(expected_hash);
    let manager = manager();
    let req_id = next_request_id();
    crate::runtime::spawn(async move {
        let result = to_value_result(
            write_remote_file_text(
                manager,
                &session_id,
                &path,
                &content,
                expected_mtime,
                expected_size,
                expected_hash.as_deref(),
                force != 0,
            )
            .await,
        );
        emit_sftp("quick-sftp-done", req_id, &session_id, result, Value::Null);
    });
    req_id
}

#[unsafe(no_mangle)]
pub extern "C" fn quick_sftp_mkdir(session_id: *const c_char, path: *const c_char) -> i32 {
    let session_id = cstr(session_id);
    let path = cstr(path);
    if session_id.is_empty() {
        return -1;
    }
    let manager = manager();
    let req_id = next_request_id();
    crate::runtime::spawn(async move {
        let result = to_value_result(create_remote_dir(manager, &session_id, &path, None).await);
        emit_sftp("quick-sftp-done", req_id, &session_id, result, Value::Null);
    });
    req_id
}

#[unsafe(no_mangle)]
pub extern "C" fn quick_sftp_rm(session_id: *const c_char, path: *const c_char) -> i32 {
    let session_id = cstr(session_id);
    let path = cstr(path);
    if session_id.is_empty() {
        return -1;
    }
    let manager = manager();
    let req_id = next_request_id();
    crate::runtime::spawn(async move {
        let result = to_value_result(delete_remote_file(manager, &session_id, &path, None).await);
        emit_sftp("quick-sftp-done", req_id, &session_id, result, Value::Null);
    });
    req_id
}

#[unsafe(no_mangle)]
pub extern "C" fn quick_sftp_rename(
    session_id: *const c_char,
    from: *const c_char,
    to: *const c_char,
) -> i32 {
    let session_id = cstr(session_id);
    let from = cstr(from);
    let to = cstr(to);
    if session_id.is_empty() {
        return -1;
    }
    let manager = manager();
    let req_id = next_request_id();
    crate::runtime::spawn(async move {
        let result =
            to_value_result(rename_remote_file(manager, &session_id, &from, &to, None, None).await);
        emit_sftp("quick-sftp-done", req_id, &session_id, result, Value::Null);
    });
    req_id
}

// ── 文件传输（download / upload）────────────────────────────────────────────
//
// 与读取文本/写文本不同，这里是整文件传输：后端把文件写入本地沙箱路径
// （下载）或从本地沙箱路径读文件上传（上传）。进度通过后端的
// `transfer-event` 事件持续回传（payload 为 TransferEvent），最终结果
// 通过 `quick-sftp-done` 事件回报（requestId 用于匹配）。

#[unsafe(no_mangle)]
pub extern "C" fn quick_sftp_download(
    session_id: *const c_char,
    remote_path: *const c_char,
    local_path: *const c_char,
) -> i32 {
    let session_id = cstr(session_id);
    let remote_path = cstr(remote_path);
    let local_path = cstr(local_path);
    if session_id.is_empty() || remote_path.is_empty() || local_path.is_empty() {
        return -1;
    }
    let manager = manager();
    let app = AppHandle;
    let req_id = next_request_id();
    let transfer_id = format!("t{}", req_id);
    crate::runtime::spawn(async move {
        let result = to_value_result(
            download_remote_file(
                app,
                manager,
                &session_id,
                &remote_path,
                &local_path,
                Some(transfer_id),
            )
            .await,
        );
        emit_sftp("quick-sftp-done", req_id, &session_id, result, Value::Null);
    });
    req_id
}

#[unsafe(no_mangle)]
pub extern "C" fn quick_sftp_upload(
    session_id: *const c_char,
    local_path: *const c_char,
    remote_path: *const c_char,
) -> i32 {
    let session_id = cstr(session_id);
    let local_path = cstr(local_path);
    let remote_path = cstr(remote_path);
    if session_id.is_empty() || local_path.is_empty() || remote_path.is_empty() {
        return -1;
    }
    let manager = manager();
    let app = AppHandle;
    let req_id = next_request_id();
    let transfer_id = format!("t{}", req_id);
    crate::runtime::spawn(async move {
        let result = to_value_result(
            upload_local_file(
                app,
                manager,
                &session_id,
                &local_path,
                &remote_path,
                Some(transfer_id),
                None,
            )
            .await,
        );
        emit_sftp("quick-sftp-done", req_id, &session_id, result, Value::Null);
    });
    req_id
}

// ── 目录传输（递归下载远端目录）────────────────────────────────────────────
//
// 与单文件传输共用 `transfer-event` 进度契约：目录本身先上报一条
// `kind = "directory"` 的 started 事件，随后每个子文件以 `parent_id` 关联到
// 该目录并各自上报进度，目录的 `item_count_completed / item_count_total`
// 由后端汇总。最终结果同样经 `quick-sftp-done` 回报。
//
// 注：未提供"上传目录"接口 —— 前端尚未打通「选本地文件夹 → 递归读取」这条路：
// 系统**有**文件夹选择器（`DocumentSelectOptions.selectMode = DocumentSelectMode.FOLDER`，
// API 11 起），但选择器授权的是那个文件夹本身，把它的 uri 当作路径去递归遍历并没有验证过可行
// （同类的「按路径写入选中的位置」在真机上会被系统拒绝），因此后端先不导出该入口，
// 避免出现「能选却传不了」的空壳功能。

#[unsafe(no_mangle)]
pub extern "C" fn quick_sftp_download_dir(
    session_id: *const c_char,
    remote_path: *const c_char,
    local_path: *const c_char,
) -> i32 {
    let session_id = cstr(session_id);
    let remote_path = cstr(remote_path);
    let local_path = cstr(local_path);
    if session_id.is_empty() || remote_path.is_empty() || local_path.is_empty() {
        return -1;
    }
    let manager = manager();
    let app = AppHandle;
    let req_id = next_request_id();
    let transfer_id = format!("t{}", req_id);
    crate::runtime::spawn(async move {
        let result = to_value_result(
            download_remote_directory(
                app,
                manager,
                &session_id,
                &remote_path,
                &local_path,
                Some(transfer_id),
            )
            .await,
        );
        emit_sftp("quick-sftp-done", req_id, &session_id, result, Value::Null);
    });
    req_id
}

// ── 传输控制（暂停 / 恢复 / 取消）──────────────────────────────────────────
//
// `transfer_id` 取自 `transfer-event` 负载的 `id` 字段。后端通过
// `TransferController` 的 `notify` 唤醒在途传输；取消时下载侧会清理半成品。
// 目标已结束或不存在时后端静默忽略，不视为错误。

#[unsafe(no_mangle)]
pub extern "C" fn quick_sftp_pause(transfer_id: *const c_char) -> i32 {
    let transfer_id = cstr(transfer_id);
    if transfer_id.is_empty() {
        return -1;
    }
    let app = AppHandle;
    crate::runtime::spawn(async move {
        if let Err(error) = pause_transfer(app, &transfer_id).await {
            emit_str("quick-sftp-transfer-error", &error.to_string());
        }
    });
    0
}

#[unsafe(no_mangle)]
pub extern "C" fn quick_sftp_resume(transfer_id: *const c_char) -> i32 {
    let transfer_id = cstr(transfer_id);
    if transfer_id.is_empty() {
        return -1;
    }
    let app = AppHandle;
    crate::runtime::spawn(async move {
        if let Err(error) = resume_transfer(app, &transfer_id).await {
            emit_str("quick-sftp-transfer-error", &error.to_string());
        }
    });
    0
}

#[unsafe(no_mangle)]
pub extern "C" fn quick_sftp_cancel(transfer_id: *const c_char) -> i32 {
    let transfer_id = cstr(transfer_id);
    if transfer_id.is_empty() {
        return -1;
    }
    let app = AppHandle;
    crate::runtime::spawn(async move {
        if let Err(error) = cancel_transfer(app, &transfer_id).await {
            emit_str("quick-sftp-transfer-error", &error.to_string());
        }
    });
    0
}

// ── 会话录制 ───────────────────────────────────────────────────────────────
//
// 会话输出由各协议的读取循环实时写入（telnet / serial / ssh 收流处均已调用
// `RecordingManager::write_output`），因此这里只需负责启停。事件契约：
//   quick-rec-state —— 启停结果 { session_id, recording, file_path }
//   quick-rec-error —— 操作失败原因（纯文本）
//
// 录制文件路径由前端按沙箱目录指定：不同会话名与时间戳避免互相覆盖。

fn recording_manager() -> Arc<RecordingManager> {
    RECORDING_MANAGER
        .get()
        .cloned()
        .expect("quick_init must be called first")
}

/// 录制启动请求（snake_case，字段均可省略，省略时沿用默认值）。
#[derive(serde::Deserialize, Default)]
#[serde(rename_all = "snake_case")]
struct QuickRecContextReq {
    #[serde(default)]
    session_name: Option<String>,
    #[serde(default)]
    connection_id: Option<String>,
    #[serde(default)]
    connection_name: Option<String>,
    #[serde(default)]
    group_path: Option<String>,
    #[serde(default)]
    protocol: Option<String>,
    #[serde(default)]
    host: Option<String>,
    #[serde(default)]
    port: Option<u16>,
    #[serde(default)]
    username: Option<String>,
}

#[derive(serde::Deserialize, Default)]
#[serde(rename_all = "snake_case")]
struct QuickRecStartReq {
    #[serde(default)]
    base_path: Option<String>,
    #[serde(default)]
    path_template: Option<String>,
    #[serde(default)]
    mode: Option<RecordingMode>,
    #[serde(default)]
    include_timestamps: Option<bool>,
    #[serde(default)]
    include_io_labels: Option<bool>,
    #[serde(default)]
    include_session_metadata: Option<bool>,
    #[serde(default)]
    include_binary_transfer_payloads: Option<bool>,
    #[serde(default)]
    rotation: Option<RotationPolicy>,
    #[serde(default)]
    existing_file_behavior: Option<ExistingFileBehavior>,
    #[serde(default)]
    context: Option<QuickRecContextReq>,
}

/// 按前端下发的完整配置开始录制（`quickRecStartProfile`）。
///
/// 前端不指定最终文件路径，只给出沙箱根目录，由 Rust 依据 `path_template`
/// 生成路径 —— 只有这样 `rotation`（按天 / 按大小）与
/// `existing_file_behavior` 才会真正生效。
#[unsafe(no_mangle)]
pub extern "C" fn quick_rec_start_profile(
    session_id: *const c_char,
    request_json: *const c_char,
) -> i32 {
    let session_id = cstr(session_id);
    let request_json = cstr(request_json);
    if session_id.is_empty() {
        return -1;
    }
    let request: QuickRecStartReq = if request_json.is_empty() {
        QuickRecStartReq::default()
    } else {
        match serde_json::from_str(&request_json) {
            Ok(value) => value,
            Err(error) => {
                emit_str("quick-rec-error", &format!("录制配置解析失败：{error}"));
                return -1;
            }
        }
    };
    let base_path = request.base_path.unwrap_or_default();
    if base_path.trim().is_empty() {
        emit_str("quick-rec-error", "录制目录为空，无法开始录制");
        return -1;
    }
    let raw_context = request.context.unwrap_or_default();
    let context = RecordingContext {
        session_id: session_id.clone(),
        session_name: raw_context
            .session_name
            .filter(|name| !name.trim().is_empty())
            .unwrap_or_else(|| session_id.clone()),
        connection_id: raw_context.connection_id,
        connection_name: raw_context.connection_name,
        group_path: raw_context.group_path,
        protocol: raw_context.protocol.unwrap_or_default(),
        host: raw_context.host,
        port: raw_context.port,
        username: raw_context.username,
        started_at: time::OffsetDateTime::now_utc(),
    };
    let profile = RecordingProfile {
        mode: request.mode.unwrap_or_default(),
        base_path: PathBuf::from(base_path),
        path_template: request.path_template.unwrap_or_default(),
        include_timestamps: request.include_timestamps.unwrap_or(true),
        include_io_labels: request.include_io_labels.unwrap_or(true),
        include_session_metadata: request.include_session_metadata.unwrap_or(false),
        rotation: request.rotation.unwrap_or_default(),
        existing_file_behavior: request.existing_file_behavior.unwrap_or_default(),
        include_binary_transfer_payloads: request.include_binary_transfer_payloads.unwrap_or(false),
    };
    let recordings = recording_manager();
    match recordings.start_with_profile(&session_id, context, profile, None) {
        Ok(path) => {
            emit_str(
                "quick-rec-state",
                &json!({
                    "session_id": session_id,
                    "recording": true,
                    "file_path": path,
                })
                .to_string(),
            );
            0
        }
        Err(error) => {
            emit_str("quick-rec-error", &error.to_string());
            -1
        }
    }
}

/// 停止录制并收尾落盘。结果同样经 `quick-rec-state` 回传。
#[unsafe(no_mangle)]
pub extern "C" fn quick_rec_stop(session_id: *const c_char) -> i32 {
    let session_id = cstr(session_id);
    if session_id.is_empty() {
        return -1;
    }
    let recordings = recording_manager();
    match recordings.stop(&session_id) {
        Ok(path) => {
            emit_str(
                "quick-rec-state",
                &json!({
                    "session_id": session_id,
                    "recording": false,
                    "file_path": path,
                })
                .to_string(),
            );
            0
        }
        Err(error) => {
            emit_str("quick-rec-error", &error.to_string());
            -1
        }
    }
}

/// 查询单会话的录制状态（JSON `RecordingStatus`），未在录制返回 null。
///
/// 为什么前端需要它：录制条要显示**实时大小**，而「文件大小」不是真话 ——
/// 内核为省写盘开销把待写数据先排进内存缓冲（`queued_bytes`），只有 `written_bytes`
/// 已经落到文件里。会话安静时缓冲可以长时间不落盘，于是 stat 文件会一直读到 0
/// （真机上表现为「实时大小一直是 0B」）。这里把内核的计数原样给出：
/// 已录字节 = written_bytes + queued_bytes。
///
/// 同步返回即可：纯内存读快照，没有 IO 与等待。返回的字符串由调用方用
/// `quick_free_string` 释放。
#[unsafe(no_mangle)]
pub extern "C" fn quick_rec_status(session_id: *const c_char) -> *mut c_char {
    let session_id = cstr(session_id);
    if session_id.is_empty() {
        return std::ptr::null_mut();
    }
    let recordings = recording_manager();
    let Some(status) = recordings.get_recording_status(&session_id) else {
        return std::ptr::null_mut();
    };
    let json = serde_json::to_string(&status).unwrap_or_default();
    if json.is_empty() {
        return std::ptr::null_mut();
    }
    match CString::new(json) {
        Ok(s) => s.into_raw(),
        Err(_) => std::ptr::null_mut(),
    }
}

// ── 隧道（端口转发）────────────────────────────────────────────────────────
//
// `quick_tunnel_start` 接收 JSON 序列化的 `{ ssh: SshConfig, tunnel: TunnelConfig }`，
// 异步调用 `TunnelManager::open_with_ssh`；`quick_tunnel_stop` 关闭指定 tunnelId。
// 隧道运行时状态通过后端自带的 `tunnel-runtime` 事件回传，无需在此重复封装。

/// 组合请求：隧道配置 + 会话凭据。移动端不持久化连接，隧道直接复用
/// 建立会话时的 `SshConfig`，避免依赖 storage 里已保存的连接。
#[derive(serde::Deserialize)]
struct TunnelStartRequest {
    ssh: SshConfig,
    tunnel: TunnelConfig,
}

#[unsafe(no_mangle)]
pub extern "C" fn quick_tunnel_start(tunnel_json: *const c_char) -> i32 {
    let json = cstr(tunnel_json);
    let req: TunnelStartRequest = match serde_json::from_str(&json) {
        Ok(t) => t,
        Err(error) => {
            emit_str("tunnel-error", &error.to_string());
            return -1;
        }
    };
    let Some(mgr) = TUNNEL_MANAGER.get() else {
        return -1;
    };
    let mgr = mgr.clone();
    let app = AppHandle;
    crate::runtime::spawn(async move {
        if let Err(error) = mgr.open_with_ssh(&req.tunnel, &req.ssh, &app).await {
            emit_str("tunnel-error", &error.to_string());
        }
    });
    0
}

#[unsafe(no_mangle)]
pub extern "C" fn quick_tunnel_stop(tunnel_id: *const c_char) -> i32 {
    let tunnel_id = cstr(tunnel_id);
    if tunnel_id.is_empty() {
        return -1;
    }
    let Some(mgr) = TUNNEL_MANAGER.get() else {
        return -1;
    };
    let mgr = mgr.clone();
    let app = AppHandle;
    crate::runtime::spawn(async move {
        mgr.close(&app, &tunnel_id).await;
    });
    0
}

// ── 系统监控 / 系统信息 / 进程采样（一次性 exec，结果经事件返回）────────────
//
// 与既有实现一致：不用 while 循环（exec 无 PTY 时远端 stdout 为块缓冲，
// 循环输出会被缓冲卡住），改为一次性命令执行完退出时缓冲区自动 flush。
// ArkTS 侧定时轮询（监控 2s / 进程 3s），系统信息为手动触发的一次性采集。
// 结果经 `quick-monitor` / `quick-sysinfo` / `quick-proc` 事件回传，payload 为
// {"session_id": "...", "ok": bool, "data": "<stdout>"}。

// 监控采集已升级为 core::monitoring::stats 的结构化脚本 + 跨调用采样器：
// 输出 UPTIME/LOAD/CPUTICKS/MEMORY/NETDEV/DISK 分节，由 parse_stats_output 解析后
// 经 RemoteStatsSampler 差分得到 CPU 使用率与网络速率，最终以 RemoteStats JSON 回传。

/// 一次性系统信息命令：__SYS__ 之前为轻量样本节（cpu/meminfo/net/dev/df），
/// 之后为 KEY=VALUE 详情行（lspci/hostname 较慢，故仅手动触发）。
const SYS_CMD: &[u8] = b"PATH=/usr/bin:/bin:/usr/sbin:/sbin; export PATH; \
    awk '/^cpu /{print}' /proc/stat; \
    awk '/^(MemTotal|MemAvailable|SwapTotal|SwapFree|Buffers|Cached):/{print}' /proc/meminfo; \
    cat /proc/net/dev; \
    echo __DF__; \
    df -kP 2>/dev/null; \
    echo __SYS__; \
    { . /etc/os-release 2>/dev/null; echo OS=${PRETTY_NAME:-$(uname -o 2>/dev/null)}; }; \
    echo KERNEL=$(uname -s 2>/dev/null); \
    echo KERNEL_RELEASE=$(uname -r 2>/dev/null); \
    echo ARCH=$(uname -m 2>/dev/null); \
    echo HOSTNAME=$(hostname 2>/dev/null); \
    echo IPS=$(hostname -I 2>/dev/null); \
    echo UPTIME=$(uptime -p 2>/dev/null); \
    echo LOAD=$(cut -d' ' -f1-3 /proc/loadavg 2>/dev/null); \
    awk -F: '/model name|Hardware/{gsub(/^[ \\t]+/,\"\",$2); print \"CPU_MODEL=\"$2; exit}' /proc/cpuinfo 2>/dev/null; \
    echo CPU_CORES=$(grep -c '^processor' /proc/cpuinfo 2>/dev/null); \
    awk -F: '/cache size/{gsub(/^[ \\t]+/,\"\",$2); print \"CPU_CACHE=\"$2; exit}' /proc/cpuinfo 2>/dev/null; \
    awk -F: '/bogomips/{gsub(/^[ \\t]+/,\"\",$2); print \"CPU_BOGO=\"$2; exit}' /proc/cpuinfo 2>/dev/null; \
    lspci 2>/dev/null | awk -F': ' '/VGA|3D|Display/{print \"GPU=\" $2; exit}'\n";

/// 进程采样命令：__ME__ 后为用户名，__PS__ 后为 "PID USER CPU% MEM% COMMAND" 行。
///
/// 不能只写 procps 那套参数：OpenWrt / iStoreOS 的 ps 是 busybox，只认 `ps` / `ps w`，
/// `-e`、`-o`、`--sort` 全部报 "unrecognized option"，而这里的 stderr 被丢弃——于是
/// __PS__ 之后恒为空，进程面板一片空白。故先探测 procps 是否可用，不可用则退回
/// busybox `top -bn1`：CPU% 直接取它的 %CPU 列；内存不能取 %VSZ（那是虚拟内存占比，
/// 动辄几百 %），改由 /proc/<pid>/statm 的 RSS 相对 MemTotal 现场换算，语义与
/// procps 的 %MEM 一致。取 top-12 + 表头 = head 13，行截 200 字符防超长命令行。
/// busybox 分支的 awk 只吐数据行、没有表头，同样用 13 —— 多出的一行由解析侧
/// （ArkTS `parseProcsText` 的 12 行上限）兜底截掉，两条分支的数字保持同值便于一起调。
const PROC_CMD: &[u8] = b"PATH=/usr/bin:/bin:/usr/sbin:/sbin; export PATH; \
echo __ME__; id -un 2>/dev/null; \
echo __PS__; \
if ps -eo pid,user:32,pcpu,pmem,args --sort=-pcpu >/dev/null 2>&1; then \
  ps -eo pid,user:32,pcpu,pmem,args --sort=-pcpu 2>/dev/null | head -n 13 | cut -c -200; \
else \
  top -bn1 2>/dev/null | awk -v total=\"$(awk '/^MemTotal:/{print $2;exit}' /proc/meminfo)\" '
function rss(pid, l, a, r) {
r = 0
if ((getline l < (\"/proc/\" pid \"/statm\")) > 0) { split(l, a, \" \"); r = a[2] * 4 }
close(\"/proc/\" pid \"/statm\")
return r
}
NR > 4 && $1 ~ /^[0-9]+$/ {
m = (total > 0) ? (rss($1) * 100) / total : 0
cmd = $8
for (i = 9; i <= NF; i++) cmd = cmd \" \" $i
printf \"%s %s %.1f %.1f %s\\n\", $1, $3, $7, m, substr(cmd, 1, 200)
}' | head -n 13; \
fi\n";

fn emit_query(event: &str, session_id: &str, result: Result<String, String>) {
    match result {
        Ok(data) => {
            let payload = json!({ "session_id": session_id, "ok": true, "data": data });
            emit_str(event, &payload.to_string());
        }
        Err(error) => {
            let payload = json!({ "session_id": session_id, "ok": false, "error": error });
            emit_str(event, &payload.to_string());
        }
    }
}

#[unsafe(no_mangle)]
pub extern "C" fn quick_monitor_query(session_id: *const c_char) -> i32 {
    let session_id = cstr(session_id);
    if session_id.is_empty() {
        return -1;
    }
    let manager = manager();
    crate::runtime::spawn(async move {
        let sampler = monitor_sampler();
        // 采样租约：同一会话的采集串行化，避免并发请求打乱差分快照
        let lease = sampler.lock_session(&session_id).await;
        let plan = sampler.probe_plan(&session_id).await;
        let script = build_stats_script(plan);
        let result = match exec_ssh_session_command(
            &manager,
            &session_id,
            script.as_bytes(),
            Duration::from_secs(8),
        )
        .await
        {
            Ok(output) => match parse_stats_output(&output.stdout) {
                Ok(parsed) => {
                    let stats = sampler
                        .complete_snapshot_with_lease(&session_id, &lease, parsed)
                        .await;
                    serde_json::to_string(&stats).map_err(|e| e.to_string())
                }
                Err(error) => Err(error.to_string()),
            },
            Err(error) => Err(error.to_string()),
        };
        emit_query("quick-monitor", &session_id, result);
    });
    0
}

/// 在指定会话上执行一条一次性命令（监控面板的进程操作：kill / renice / 端口查询）。
///
/// 与采集类探测的区别：这里把 stdout / stderr / 退出码一并回传，前端据此提示成败；
/// 命令由前端用已解析出的数字 PID 现场拼装（不接受任意用户输入直传）；
/// 独立于 monitor 采样器，不占用采样租约，故不会打乱 CPU/网络的差分快照。
#[unsafe(no_mangle)]
pub extern "C" fn quick_exec_command(session_id: *const c_char, command: *const c_char) -> i32 {
    let session_id = cstr(session_id);
    let command = cstr(command);
    if session_id.is_empty() || command.is_empty() {
        return -1;
    }
    let manager = manager();
    crate::runtime::spawn(async move {
        let result =
            exec_ssh_session_command(&manager, &session_id, command.as_bytes(), Duration::from_secs(10))
                .await;
        let payload = match result {
            Ok(output) => json!({
                "session_id": session_id,
                "ok": output.exit_status.unwrap_or(255) == 0,
                "exit_status": output.exit_status,
                "stdout": output.stdout,
                "stderr": output.stderr,
            }),
            Err(error) => json!({
                "session_id": session_id,
                "ok": false,
                "exit_status": null,
                "stdout": "",
                "stderr": error.to_string(),
            }),
        };
        emit_str("quick-exec", &payload.to_string());
    });
    0
}

#[unsafe(no_mangle)]
pub extern "C" fn quick_sysinfo_query(session_id: *const c_char) -> i32 {
    let session_id = cstr(session_id);
    if session_id.is_empty() {
        return -1;
    }
    let manager = manager();
    crate::runtime::spawn(async move {
        let result =
            exec_ssh_session_command(&manager, &session_id, SYS_CMD, Duration::from_secs(20))
                .await
                .map(|o| o.stdout)
                .map_err(|e| e.to_string());
        emit_query("quick-sysinfo", &session_id, result);
    });
    0
}

#[unsafe(no_mangle)]
pub extern "C" fn quick_proc_query(session_id: *const c_char) -> i32 {
    let session_id = cstr(session_id);
    if session_id.is_empty() {
        return -1;
    }
    let manager = manager();
    crate::runtime::spawn(async move {
        let result =
            exec_ssh_session_command(&manager, &session_id, PROC_CMD, Duration::from_secs(8))
                .await
                .map(|o| o.stdout)
                .map_err(|e| e.to_string());
        emit_query("quick-proc", &session_id, result);
    });
    0
}

/// 进程因果链（溯源）：从目标 PID 沿父进程向上走到 init，连同风险提示一并回传。
///
/// 由用户在进程弹窗里显式触发的一次性查询（不随监控轮询下发），
/// 结果经 quick-causality 事件回传，不占用 monitor 采样租约。
/// 复杂链上每层要 fork 数次 awk/sed，弱机可能偏慢，故超时给到 12s。
#[unsafe(no_mangle)]
pub extern "C" fn quick_causality_query(session_id: *const c_char, pid: u32) -> i32 {
    let session_id = cstr(session_id);
    if session_id.is_empty() || pid == 0 {
        return -1;
    }
    let manager = manager();
    crate::runtime::spawn(async move {
        let script = causality_script(pid);
        let result = match exec_script_stdout(
            &manager,
            &session_id,
            &script,
            Duration::from_secs(12),
        )
        .await
        {
            Ok(stdout) => serde_json::to_string(&parse_causality_output(pid, &stdout))
                .map_err(|error| error.to_string()),
            Err(error) => Err(error),
        };
        emit_query("quick-causality", &session_id, result);
    });
    0
}

// ── 加速卡 / 容器采集（GPU / NPU / Docker）─────────────────────────────────
//
// 三者共用同一套模式：core::monitoring 下的脚本常量走远端 exec，stdout 交给
// 纯函数 parse_* 转为结构化 JSON 回传。脚本在缺少硬件或工具时会打印
// AVAILABLE\t0 并正常退出，因此「没有 GPU / 没装 docker」表现为
// available=false，只有 SSH 通道本身失败才会走 ok=false 分支。
//
// 容器列表的 `docker ps -a` 带 Size 列，比镜像/卷/网络查询慢一个量级，故拆分：
// 容器列表随监控面板轮询，镜像/卷/网络/Compose 只在 Docker 面板切页时按需拉取。

/// 远端 docker 可执行名（由脚本内的 PATH 解析，不支持自定义路径）。
const DOCKER_BIN: &str = "docker";

/// 执行一段采集脚本并只取 stdout，错误统一转字符串以便回传前端。
async fn exec_script_stdout(
    manager: &Arc<SessionManager>,
    session_id: &str,
    script: &str,
    timeout: Duration,
) -> Result<String, String> {
    exec_ssh_session_command(manager, session_id, script.as_bytes(), timeout)
        .await
        .map(|output| output.stdout)
        .map_err(|error| error.to_string())
}

/// 容器列表 + docker/compose 版本（监控栏轮询与 Docker 面板共用）。
///
/// `with_size == 0` 走轻量采集（不带 `--size`）供监控栏轮询：弱机上 `--size`
/// 要为每个容器统计可写层，往往是整轮里最慢的一步。监控栏只用计数与版本号，
/// 故超时一并收紧到 8s，避免慢机上一轮占用过久。
#[unsafe(no_mangle)]
pub extern "C" fn quick_docker_query(session_id: *const c_char, with_size: i32) -> i32 {
    let session_id = cstr(session_id);
    if session_id.is_empty() {
        return -1;
    }
    let manager = manager();
    let light = with_size == 0;
    crate::runtime::spawn(async move {
        let script = docker_overview_script(DOCKER_BIN, !light);
        let budget = if light {
            Duration::from_secs(8)
        } else {
            Duration::from_secs(15)
        };
        let result = match exec_script_stdout(&manager, &session_id, &script, budget).await {
            Ok(stdout) => serde_json::to_string(&parse_docker_overview_output(&stdout))
                .map_err(|error| error.to_string()),
            Err(error) => Err(error),
        };
        emit_query("quick-docker", &session_id, result);
    });
    0
}

/// 合并采集的分段标记，由外层 shell 在每段脚本之间打印。
const ACCEL_MARK_GPU: &str = "__QT_ACCEL_GPU__";
const ACCEL_MARK_NPU: &str = "__QT_ACCEL_NPU__";
const ACCEL_MARK_DOCKER: &str = "__QT_ACCEL_DOCKER__";

/// 合并采集的分段位掩码：调用方（前端）按「用户打开了哪些监控」决定采哪几段。
/// 用掩码而不是若干个布尔参数，是为了以后再加分段时不必改 FFI 的入参个数。
pub const ACCEL_SECTION_GPU: i32 = 1;
pub const ACCEL_SECTION_NPU: i32 = 2;
pub const ACCEL_SECTION_DOCKER: i32 = 4;
/// 加速卡 = GPU + NPU，对应前端「加速卡监控」一个开关。
pub const ACCEL_SECTION_ACCEL: i32 = ACCEL_SECTION_GPU | ACCEL_SECTION_NPU;
/// 三段全采。
pub const ACCEL_SECTION_ALL: i32 = ACCEL_SECTION_ACCEL | ACCEL_SECTION_DOCKER;

/// 按标记行把合并输出切成 GPU / NPU / Docker 三段。
///
/// 缺段时返回空串，对应的 `parse_*` 会把该段解析为「不可用」，不会误报为可用。
fn split_accel_sections(text: &str) -> (String, String, String) {
    let mut sections = (String::new(), String::new(), String::new());
    let mut current: Option<usize> = None;
    for line in text.lines() {
        let trimmed = line.trim();
        if trimmed == ACCEL_MARK_GPU {
            current = Some(0);
            continue;
        }
        if trimmed == ACCEL_MARK_NPU {
            current = Some(1);
            continue;
        }
        if trimmed == ACCEL_MARK_DOCKER {
            current = Some(2);
            continue;
        }
        if let Some(index) = current {
            let target = match index {
                0 => &mut sections.0,
                1 => &mut sections.1,
                _ => &mut sections.2,
            };
            target.push_str(line);
            target.push('\n');
        }
    }
    sections
}

/// 加速卡 / 容器三重采集，合并为**一条** SSH 通道（GPU + NPU + Docker 一次往返）。
///
/// 三者原先各自开一条通道，10s 一轮的轮询会在很短时间里连续完成三次
/// 「关通道 → 开通道」交替；而 dropbear ≤ 2024.85 恰好会在「一个通道打开的同时
/// 另一个通道关闭」时命中 `common-channel.c` 的断言 `!channel->sent_close` 并 abort
/// （2024.86 才修复，上游 #321），OpenWrt 路由器自带的 dropbear 长期停在这个区间：
/// 服务端进程一死，套接字被内核关闭，客户端只读到裸 FIN 并自动重连——外在表现就是
/// 「每隔十来秒断联重试一次」。合并成一条通道可直接消除这三次交替。
///
/// 三个脚本各自都是独立的 shell 进程（`sh -s <<'…'` 与 `sh -c '…'`），脚本内部的
/// `exit` 只会终止它自己，故拼接安全；但三者都会打印 `AVAILABLE` 行，直接混在一起
/// 会让彼此的解析器互相污染，因此用标记行切成三段后分别解析。
///
/// `sections` 是 [`ACCEL_SECTION_GPU`] / [`ACCEL_SECTION_NPU`] / [`ACCEL_SECTION_DOCKER`]
/// 的位掩码：只有被选中的分段才会拼进脚本、才会回传事件，未选中的分段既不占用
/// 远端执行时间也不产生任何事件。`sections <= 0` 视为全采，兼容旧的「三合一」语义。
///
/// 容器分段是否带 `--size` 仍由 `with_size` 决定（Docker 面板打开时为 1）。
#[unsafe(no_mangle)]
pub extern "C" fn quick_accel_query(session_id: *const c_char, with_size: i32, sections: i32) -> i32 {
    let session_id = cstr(session_id);
    if session_id.is_empty() {
        return -1;
    }
    let want = if sections <= 0 {
        ACCEL_SECTION_ALL
    } else {
        sections
    };
    let want_gpu = want & ACCEL_SECTION_GPU != 0;
    let want_npu = want & ACCEL_SECTION_NPU != 0;
    let want_docker = want & ACCEL_SECTION_DOCKER != 0;
    if !want_gpu && !want_npu && !want_docker {
        // 一个分段都没选：调用方本就不该发这一轮。这里当作「成功的空采集」返回，
        // 不去开通道，也不产生任何事件（前端不会为它记在途计数）。
        return 0;
    }
    let manager = manager();
    let docker_script = docker_overview_script(DOCKER_BIN, with_size != 0);
    crate::runtime::spawn(async move {
        let mut script = String::new();
        if want_gpu {
            script.push_str(&format!("echo {}\n{}\n", ACCEL_MARK_GPU, GPU_OVERVIEW_SCRIPT));
        }
        if want_npu {
            script.push_str(&format!(
                "echo {}\n{}\n",
                ACCEL_MARK_NPU, ASCEND_NPU_OVERVIEW_SCRIPT
            ));
        }
        if want_docker {
            script.push_str(&format!("echo {}\n{}\n", ACCEL_MARK_DOCKER, docker_script));
        }
        // 只采容器时对齐 quick_docker_query 的预算（轻量 8s / 带 --size 15s）；
        // 含加速卡时一律给足 15s —— nvidia-smi / npu-smi 冷启动或驱动卡住时很慢。
        let budget = if want_gpu || want_npu || with_size != 0 {
            Duration::from_secs(15)
        } else {
            Duration::from_secs(8)
        };
        match exec_script_stdout(&manager, &session_id, &script, budget).await {
            Ok(stdout) => {
                let (gpu, npu, docker) = split_accel_sections(&stdout);
                if want_gpu {
                    emit_query(
                        "quick-gpu",
                        &session_id,
                        serde_json::to_string(&parse_gpu_overview_output(&gpu))
                            .map_err(|error| error.to_string()),
                    );
                }
                if want_npu {
                    emit_query(
                        "quick-npu",
                        &session_id,
                        serde_json::to_string(&parse_npu_overview_output(&npu))
                            .map_err(|error| error.to_string()),
                    );
                }
                if want_docker {
                    emit_query(
                        "quick-docker",
                        &session_id,
                        serde_json::to_string(&parse_docker_overview_output(&docker))
                            .map_err(|error| error.to_string()),
                    );
                }
            }
            // 通道本身失败时被选中的分段一起失败：前端按「发起时约定的分段数」收尾，
            // accelPending 计数与事件数始终对齐。
            Err(error) => {
                if want_gpu {
                    emit_query("quick-gpu", &session_id, Err(error.clone()));
                }
                if want_npu {
                    emit_query("quick-npu", &session_id, Err(error.clone()));
                }
                if want_docker {
                    emit_query("quick-docker", &session_id, Err(error));
                }
            }
        }
    });
    0
}

/// 镜像 / 卷 / 网络 / Compose 项目（Docker 面板切页时按需拉取）。
///
/// 前三者输出带 `IMAGE` / `VOLUME` / `NETWORK` 前缀的制表符行，拼进一次 exec 不会
/// 互相干扰；Compose 输出的是裸 JSON，混入会破坏整体 serde 解析，故单独一次 exec。
/// Compose 拉取失败不算整体失败，降级为空列表。
#[unsafe(no_mangle)]
pub extern "C" fn quick_docker_resources_query(session_id: *const c_char) -> i32 {
    let session_id = cstr(session_id);
    if session_id.is_empty() {
        return -1;
    }
    let manager = manager();
    crate::runtime::spawn(async move {
        let tabbed_script = format!(
            "{}\n{}\n{}\n",
            docker_images_script(DOCKER_BIN),
            docker_volumes_script(DOCKER_BIN),
            docker_networks_script(DOCKER_BIN),
        );
        let result = async {
            let tabbed = exec_script_stdout(
                &manager,
                &session_id,
                &tabbed_script,
                Duration::from_secs(15),
            )
            .await?;
            let compose_script = docker_compose_projects_script(DOCKER_BIN);
            let compose = exec_script_stdout(
                &manager,
                &session_id,
                &compose_script,
                Duration::from_secs(10),
            )
            .await
            .unwrap_or_default();
            let payload = json!({
                "images": parse_docker_images_output(&tabbed),
                "volumes": parse_docker_volumes_output(&tabbed),
                "networks": parse_docker_networks_output(&tabbed),
                "compose_projects": parse_compose_projects(&compose),
            });
            Ok::<String, String>(payload.to_string())
        }
        .await;
        emit_query("quick-docker-res", &session_id, result);
    });
    0
}

/// 单个 Compose 项目下的服务及其容器（Docker 面板展开项目时按需拉取）。
///
/// `config_files` 取自 `compose ls` 回带的 ConfigFiles（逗号分隔的绝对路径）：
/// 服务清单必须由同一份配置文件推导，否则 `-p` 指定的项目名与文件里的服务对不上。
///
/// 回带 project：展开的项目可能在响应到达前被切走，前端据此丢弃过期结果
/// （与 quick-docker-inspect 回带 container_id 是同一个理由）。
#[unsafe(no_mangle)]
pub extern "C" fn quick_docker_compose_services_query(
    session_id: *const c_char,
    project: *const c_char,
    config_files: *const c_char,
) -> i32 {
    let session_id = cstr(session_id);
    let project = cstr(project);
    let config_files = cstr(config_files);
    if session_id.is_empty() || project.is_empty() {
        return -1;
    }
    let manager = manager();
    crate::runtime::spawn(async move {
        let script = docker_compose_services_script(DOCKER_BIN, &project, &config_files);
        let result = match exec_script_stdout(
            &manager,
            &session_id,
            &script,
            Duration::from_secs(15),
        )
        .await
        {
            Ok(stdout) => {
                let (services_raw, ps_raw) = split_compose_services_output(&stdout);
                let payload = json!({
                    "project": project,
                    "services": parse_compose_services_output(&services_raw, &ps_raw),
                });
                serde_json::to_string(&payload).map_err(|error| error.to_string())
            }
            Err(error) => Err(error),
        };
        emit_query("quick-docker-compose", &session_id, result);
    });
    0
}

/// 单个容器详情（inspect + 一次 stats 快照）。
///
/// 额外回带 container_id：详情弹窗可能在前一个容器的响应到达前被切走，
/// 前端据此丢弃过期结果。
#[unsafe(no_mangle)]
pub extern "C" fn quick_docker_inspect_query(
    session_id: *const c_char,
    container_id: *const c_char,
) -> i32 {
    let session_id = cstr(session_id);
    let container_id = cstr(container_id);
    if session_id.is_empty() || container_id.is_empty() {
        return -1;
    }
    let manager = manager();
    crate::runtime::spawn(async move {
        let script = docker_container_details_script(DOCKER_BIN, &container_id);
        let result =
            match exec_script_stdout(&manager, &session_id, &script, Duration::from_secs(15)).await
            {
                Ok(stdout) => {
                    serde_json::to_string(&parse_docker_container_details_output(&stdout))
                        .map_err(|error| error.to_string())
                }
                Err(error) => Err(error),
            };
        let payload = match result {
            Ok(data) => json!({
                "session_id": session_id,
                "container_id": container_id,
                "ok": true,
                "data": data,
            }),
            Err(error) => json!({
                "session_id": session_id,
                "container_id": container_id,
                "ok": false,
                "error": error,
            }),
        };
        emit_str("quick-docker-inspect", &payload.to_string());
    });
    0
}

/// 容器日志跟随的流 key：按会话粒度即可 —— 一个会话同时只可能开一个日志弹窗，
/// 用会话 id 当 key，省得前端再维护一个流 id。
fn docker_logs_stream_key(session_id: &str) -> String {
    format!("docker-logs:{session_id}")
}

/// 开始跟随容器日志：`docker logs -f` 走常驻通道，输出分片经 `quick-docker-logs` 事件上行，
/// 结束（远端自己断开或用户停止）时补一条 `quick-docker-logs-end`。
///
/// 与其它采集接口不同，本函数返回后通道仍然开着，因此必须成对调用
/// `quick_docker_logs_follow_stop`；同会话重复 start 会自动把上一条流停掉，
/// 不会留下没人管的幽灵通道。
#[unsafe(no_mangle)]
pub extern "C" fn quick_docker_logs_follow_start(
    session_id: *const c_char,
    container_id: *const c_char,
    tail: i32,
    timestamps: i32,
) -> i32 {
    let session_id = cstr(session_id);
    let container_id = cstr(container_id);
    if session_id.is_empty() || container_id.is_empty() {
        return -1;
    }
    // tail 兜底：0 或负数会让 `--tail` 变成非法参数，命令直接失败
    let tail = if tail > 0 { tail as usize } else { 200 };
    let timestamps = timestamps != 0;
    let manager = manager();
    let key = docker_logs_stream_key(&session_id);

    crate::runtime::spawn(async move {
        let script = docker_logs_follow_script(DOCKER_BIN, &container_id, tail, timestamps);
        let chunk_session = session_id.clone();
        let chunk_container = container_id.clone();
        let result = stream_ssh_session_command(
            &manager,
            &session_id,
            &key,
            script.as_bytes(),
            move |chunk: &str| {
                let payload = json!({
                    "session_id": chunk_session,
                    "container_id": chunk_container,
                    "chunk": chunk,
                });
                emit_str("quick-docker-logs", &payload.to_string());
            },
        )
        .await;

        // 结束事件让前端能区分「远端流自己断了」和「用户点了停止」：
        // 前者要把「跟随中」熄掉，否则界面会一直停在跟随状态。
        // `cancelled` 就是给这个判断用的 —— 主动取消与远端结束都是成功返回，
        // 只看 ok / error 前端没法区分；重开同一条流时旧流的结束事件也必须靠它忽略。
        let payload = match result {
            Ok(end) => json!({
                "session_id": session_id,
                "container_id": container_id,
                "ok": true,
                "cancelled": end == RemoteStreamEnd::Cancelled,
            }),
            Err(error) => json!({
                "session_id": session_id,
                "container_id": container_id,
                "ok": false,
                "cancelled": false,
                "error": error.to_string(),
            }),
        };
        emit_str("quick-docker-logs-end", &payload.to_string());
    });

    0
}

/// 停止容器日志跟随。返回 0 表示确实停掉了一条在跑的流，-1 表示本来就没在跟。
#[unsafe(no_mangle)]
pub extern "C" fn quick_docker_logs_follow_stop(session_id: *const c_char) -> i32 {
    let session_id = cstr(session_id);
    if session_id.is_empty() {
        return -1;
    }
    if stop_remote_stream(&docker_logs_stream_key(&session_id)) {
        0
    } else {
        -1
    }
}

// ── RDP（IronRDP 远程桌面）────────────────────────────────────────────────
//
// 移动端不持久化 RDP 连接，`quick_rdp_connect` 直接接收 JSON 序列化的连接配置
// （camelCase），由本层生成 session_id（UUID）并返回给 ArkTS，ArkTS 据此监听
// `rdp-state-{session_id}` / `rdp-pointer-{session_id}` 事件、路由 `rdp-frame`
// 帧与 `rdp-certificate-verify` 证书请求。

fn rdp_manager() -> Arc<RdpSessionManager> {
    RDP_MANAGER
        .get()
        .cloned()
        .expect("quick_init must be called first")
}

/// RDP 连接配置（camelCase，字段与 `RdpConnectConfig` 一一对应，缺失时回退默认值）。
#[derive(serde::Deserialize)]
#[serde(rename_all = "camelCase")]
struct QuickRdpConfig {
    #[serde(default)]
    connection_id: String,
    #[serde(default)]
    name: String,
    host: String,
    #[serde(default = "default_rdp_port")]
    port: u16,
    #[serde(default)]
    username: String,
    #[serde(default)]
    domain: String,
    #[serde(default)]
    password: Option<String>,
    #[serde(default = "default_rdp_width")]
    width: u32,
    #[serde(default = "default_rdp_height")]
    height: u32,
    #[serde(default = "default_rdp_display_mode")]
    display_mode: String,
    #[serde(default = "default_true")]
    use_nla: bool,
    #[serde(default = "default_rdp_cert_policy")]
    certificate_policy: String,
    #[serde(default = "default_rdp_clipboard_mode")]
    clipboard_mode: String,
    #[serde(default = "default_true")]
    reconnect_enabled: bool,
    #[serde(default = "default_rdp_reconnect_attempts")]
    reconnect_max_attempts: u32,
    #[serde(default = "default_rdp_color_depth")]
    color_depth: u8,
}

fn default_rdp_port() -> u16 {
    3389
}

fn default_rdp_width() -> u32 {
    1280
}

fn default_rdp_height() -> u32 {
    800
}

fn default_rdp_display_mode() -> String {
    "fit-window".to_string()
}

fn default_rdp_cert_policy() -> String {
    "prompt".to_string()
}

fn default_rdp_clipboard_mode() -> String {
    "text-only".to_string()
}

fn default_rdp_reconnect_attempts() -> u32 {
    3
}

fn default_rdp_color_depth() -> u8 {
    32
}

fn default_true() -> bool {
    true
}

/// Creates an RDP session from a JSON `QuickRdpConfig`. Returns the session id
/// (UUID) as a `CString` (caller must release via `quick_free_string`), or null on
/// a parse error. Session state flows back via `rdp-state-{session_id}`.
#[unsafe(no_mangle)]
pub extern "C" fn quick_rdp_connect(config_json: *const c_char) -> *mut c_char {
    let json = cstr(config_json);
    let cfg: QuickRdpConfig = match serde_json::from_str(&json) {
        Ok(cfg) => cfg,
        Err(error) => {
            emit_str("rdp-connect-error", &error.to_string());
            return std::ptr::null_mut();
        }
    };

    let session_id = uuid::Uuid::new_v4().to_string();
    let config = RdpConnectConfig {
        session_id: session_id.clone(),
        connection_id: cfg.connection_id,
        name: cfg.name,
        host: cfg.host,
        port: cfg.port,
        username: cfg.username,
        domain: cfg.domain,
        password: cfg.password,
        width: cfg.width,
        height: cfg.height,
        display_mode: cfg.display_mode,
        use_nla: cfg.use_nla,
        certificate_policy: cfg.certificate_policy,
        clipboard_mode: cfg.clipboard_mode,
        reconnect_enabled: cfg.reconnect_enabled,
        reconnect_max_attempts: cfg.reconnect_max_attempts,
        color_depth: cfg.color_depth,
        network: None,
    };

    let mgr = rdp_manager();
    let app = AppHandle;
    crate::runtime::spawn(async move {
        let _ = mgr.create_session(app, config).await;
    });

    match CString::new(session_id) {
        Ok(s) => s.into_raw(),
        Err(_) => std::ptr::null_mut(),
    }
}

/// Sends input events (keyboard / mouse / unicode). `events_json` is a JSON
/// array of `RdpInputEvent` (tagged by `type`).
#[unsafe(no_mangle)]
pub extern "C" fn quick_rdp_send_input(
    session_id: *const c_char,
    events_json: *const c_char,
) -> i32 {
    let session_id = cstr(session_id);
    let events_json = cstr(events_json);
    if session_id.is_empty() {
        return -1;
    }
    let events: Vec<RdpInputEvent> = match serde_json::from_str(&events_json) {
        Ok(events) => events,
        Err(_) => return -2,
    };
    let mgr = rdp_manager();
    crate::runtime::spawn(async move {
        let _ = mgr.send_input(&session_id, events).await;
    });
    0
}

/// Resizes the RDP desktop.
#[unsafe(no_mangle)]
pub extern "C" fn quick_rdp_resize(session_id: *const c_char, width: i32, height: i32) -> i32 {
    let session_id = cstr(session_id);
    if session_id.is_empty() {
        return -1;
    }
    let mgr = rdp_manager();
    crate::runtime::spawn(async move {
        let _ = mgr
            .resize(&session_id, width.max(1) as u32, height.max(1) as u32)
            .await;
    });
    0
}

/// Updates the cached local clipboard text (pushed by the ArkTS layer when the
/// system clipboard changes).
#[unsafe(no_mangle)]
pub extern "C" fn quick_clipboard_update(text: *const c_char) -> i32 {
    let text = cstr(text);
    if text.is_empty() {
        return -1;
    }
    crate::utils::clipboard::update_local_text(text);
    0
}

/// Pushes local clipboard text into the remote RDP clipboard.
#[unsafe(no_mangle)]
pub extern "C" fn quick_rdp_set_clipboard_text(
    session_id: *const c_char,
    text: *const c_char,
) -> i32 {
    let session_id = cstr(session_id);
    let text = cstr(text);
    if session_id.is_empty() {
        return -1;
    }
    let mgr = rdp_manager();
    crate::runtime::spawn(async move {
        let _ = mgr.set_clipboard_text(&session_id, text).await;
    });
    0
}

/// Reconnects an RDP session.
#[unsafe(no_mangle)]
pub extern "C" fn quick_rdp_reconnect(session_id: *const c_char) -> i32 {
    let session_id = cstr(session_id);
    if session_id.is_empty() {
        return -1;
    }
    let mgr = rdp_manager();
    let app = AppHandle;
    crate::runtime::spawn(async move {
        let _ = mgr.reconnect(app, &session_id).await;
    });
    0
}

/// Closes an RDP session.
#[unsafe(no_mangle)]
pub extern "C" fn quick_rdp_close(session_id: *const c_char) -> i32 {
    let session_id = cstr(session_id);
    if session_id.is_empty() {
        return -1;
    }
    let mgr = rdp_manager();
    let app = AppHandle;
    crate::runtime::spawn(async move {
        let _ = mgr.close(&app, &session_id).await;
    });
    0
}

/// Responds to an `rdp-certificate-verify` request.
#[unsafe(no_mangle)]
pub extern "C" fn quick_rdp_respond_certificate(
    request_id: *const c_char,
    accepted: i32,
    remember: i32,
) -> i32 {
    let request_id = cstr(request_id);
    if request_id.is_empty() {
        return -1;
    }
    let mgr = rdp_manager();
    crate::runtime::spawn(async move {
        let _ = mgr
            .respond_certificate(&request_id, accepted != 0, remember != 0)
            .await;
    });
    0
}
