//! quickcore — QuickTerm 核心（HarmonyOS 适配层）。
//!
//! 职责：密钥生成、凭据存储、主机在线探测、事件回调桥接。
//! SSH 会话主体（终端 / SFTP / 隧道 / 监控采集）由 quickterm 后端承载。

pub mod credential;
pub mod keygen;
pub mod ssh;

/// 版本探测：返回 NUL 结尾的版本字符串。
#[no_mangle]
pub extern "C" fn qcore_version() -> *const u8 {
    b"quickcore-0.1.0\0".as_ptr()
}

/// 算术探测：验证跨语言调用参数传递。
#[no_mangle]
pub extern "C" fn qcore_add(a: i32, b: i32) -> i32 {
    a + b
}

