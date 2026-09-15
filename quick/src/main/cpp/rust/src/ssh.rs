//! quickcore 事件通道与主机在线探测。
//!
//! SSH 会话主体（终端 / SFTP / 隧道 / 监控采集）已由 quickterm 后端承载，
//! 本模块只保留仍被 C++ / ArkTS 调用的部分：
//!   * 事件回调注册与上行（`qcore_set_event_callback` / `qcore_free_event`）
//!   * 主机在线探测（`qcore_ssh_probe_hosts`）
//!   * keyboard-interactive MFA 应答通道（`qcore_ssh_mfa_response` / `_cancel`）

use std::collections::HashMap;
use std::ffi::{c_char, c_void, CStr};
use std::sync::{LazyLock, Mutex, OnceLock};

// ---------------------------------------------------------------------------
// hilog 桥接（OpenHarmony NDK）：诊断用，替代 eprintln!（其不进入 hilog）。
// LOG_APP=0，LOG_INFO=4，DOMAIN 与 ArkTS 侧一致（0x0000）。
// ---------------------------------------------------------------------------
extern "C" {
    fn OH_LOG_PrintMsg(
        typ: i32,
        level: i32,
        domain: u32,
        tag: *const c_char,
        message: *const c_char,
    ) -> i32;
}

const HILOG_DOMAIN: u32 = 0x0000;

fn qcore_log(level: i32, msg: &str) {
    if let (Ok(cmsg), Ok(ctag)) = (
        std::ffi::CString::new(msg),
        std::ffi::CString::new("quickcore"),
    ) {
        unsafe {
            OH_LOG_PrintMsg(0, level, HILOG_DOMAIN, ctag.as_ptr(), cmsg.as_ptr());
        }
    }
}

fn qcore_info(msg: &str) {
    qcore_log(4, msg);
}

// ---------------------------------------------------------------------------
// C ABI 事件类型
// ---------------------------------------------------------------------------
pub const EVT_ERROR: i32 = 3; // data = UTF-8 错误信息
pub const EVT_PROBE: i32 = 18; // data = UTF-8 JSON {"host":"..","port":n,"ok":bool}（TCP 在线探测结果，逐条上报）

/// 跨 FFI 的事件负载：Rust 分配，C++ 侧解析后必须调用 qcore_free_event 释放。
#[repr(C)]
pub struct CEventData {
    pub session_id: u64,
    pub event_type: i32,
    pub data: *mut u8,
    pub data_len: usize,
}

pub type EventCallback = extern "C" fn(ev: *const CEventData, user_data: *mut c_void);

/// user_data 是 TSFN 指针（C++ 保证线程安全），因此跨线程传递是安全的。
struct CallbackSlot(EventCallback, *mut c_void);
unsafe impl Send for CallbackSlot {}
unsafe impl Sync for CallbackSlot {}

static CALLBACK: LazyLock<Mutex<Option<CallbackSlot>>> =
    LazyLock::new(|| Mutex::new(None));

/// C++ 侧在创建 TSFN 后调用一次，注册事件上行通道。
#[no_mangle]
pub extern "C" fn qcore_set_event_callback(cb: EventCallback, user_data: *mut c_void) {
    *CALLBACK.lock().unwrap() = Some(CallbackSlot(cb, user_data));
    // panic 信息上行（EVT_ERROR, sid=0）：定位模拟器上的任务崩溃
    static HOOK: std::sync::Once = std::sync::Once::new();
    HOOK.call_once(|| {
        std::panic::set_hook(Box::new(|info| {
            let msg = format!(
                "PANIC {}: {}",
                info.location().map(|l| l.to_string()).unwrap_or_default(),
                info.payload()
                    .downcast_ref::<&str>()
                    .map(|s| s.to_string())
                    .or_else(|| info.payload().downcast_ref::<String>().cloned())
                    .unwrap_or_default(),
            );
            eprintln!("[quickcore] {msg}");
            dispatch(0, EVT_ERROR, msg.into_bytes());
        }));
    });
}

/// 释放 Rust 侧分配的事件负载（C++ 的 TSFN callback 拷贝后调用）。
#[no_mangle]
pub extern "C" fn qcore_free_event(ptr: *mut CEventData) {
    if ptr.is_null() {
        return;
    }
    unsafe {
        let ev = Box::from_raw(ptr);
        if !ev.data.is_null() {
            drop(Vec::from_raw_parts(ev.data, ev.data_len, ev.data_len));
        }
    }
}

pub fn dispatch(session_id: u64, event_type: i32, data: Vec<u8>) {
    let cb = CALLBACK.lock().unwrap().as_ref().map(|c| (c.0, c.1));
    let Some((cb, user_data)) = cb else { return };
    let len = data.len();
    let payload = Box::into_raw(Box::new(CEventData {
        session_id,
        event_type,
        data: if len == 0 {
            std::ptr::null_mut()
        } else {
            let mut v = data;
            let ptr = v.as_mut_ptr();
            std::mem::forget(v);
            ptr
        },
        data_len: len,
    }));
    cb(payload, user_data);
}

// ---------------------------------------------------------------------------
// MFA 应答通道
// ---------------------------------------------------------------------------

/// keyboard-interactive 认证期间挂起的 MFA 应答通道：session_id → oneshot。
/// ArkTS 弹窗让用户输入后，经 `qcore_ssh_mfa_response` / `qcore_ssh_mfa_cancel` 送回。
static MFA_WAITERS: LazyLock<Mutex<HashMap<u64, tokio::sync::oneshot::Sender<Option<String>>>>> =
    LazyLock::new(|| Mutex::new(HashMap::new()));

/// 用户应答 keyboard-interactive 的 MFA 提示（ArkTS 弹窗「确定」）。
#[no_mangle]
pub extern "C" fn qcore_ssh_mfa_response(session_id: u64, response: *const c_char) -> i32 {
    let response = unsafe { CStr::from_ptr(response) }.to_string_lossy().into_owned();
    match MFA_WAITERS.lock().unwrap().remove(&session_id) {
        Some(tx) => {
            let _ = tx.send(Some(response));
            0
        }
        None => -1,
    }
}

/// 用户取消 MFA 提示（ArkTS 弹窗「取消」）。
#[no_mangle]
pub extern "C" fn qcore_ssh_mfa_cancel(session_id: u64) -> i32 {
    match MFA_WAITERS.lock().unwrap().remove(&session_id) {
        Some(tx) => {
            let _ = tx.send(None);
            0
        }
        None => -1,
    }
}

// ---------------------------------------------------------------------------
// 异步运行时
// ---------------------------------------------------------------------------

static RUNTIME: OnceLock<tokio::runtime::Runtime> = OnceLock::new();

pub fn runtime() -> &'static tokio::runtime::Runtime {
    RUNTIME.get_or_init(|| {
        tokio::runtime::Builder::new_multi_thread()
            .worker_threads(2)
            .enable_all()
            .build()
            .expect("failed to build tokio runtime")
    })
}

// ---------------------------------------------------------------------------
// Host online probe (TCP connect, timeout 3s): sidebar red/green dots.
// Input "host:port,host:port,...", reports each via EVT_PROBE.
// ---------------------------------------------------------------------------
#[no_mangle]
pub extern "C" fn qcore_ssh_probe_hosts(list: *const c_char) -> i32 {
    if list.is_null() {
        return -1;
    }
    let s = unsafe { CStr::from_ptr(list) }.to_string_lossy().to_string();
    let rt = runtime();
    rt.spawn(async move {
        for item in s.split(',') {
            let item = item.trim();
            if item.is_empty() {
                continue;
            }
            let Some((host, port)) = item.rsplit_once(':') else {
                continue;
            };
            let Ok(port) = port.parse::<u16>() else {
                continue;
            };
            let addr = format!("{}:{}", host, port);
            let ok = tokio::time::timeout(
                std::time::Duration::from_secs(3),
                tokio::net::TcpStream::connect(&addr),
            )
            .await
            .is_ok();
            qcore_info(&format!("[probe] {} -> {}", addr, ok));
            let payload = format!(
                "{{\"host\":\"{}\",\"port\":{},\"ok\":{}}}",
                host.replace('"', ""), port, ok
            );
            dispatch(0, EVT_PROBE, payload.into_bytes());
        }
    });
    0
}
