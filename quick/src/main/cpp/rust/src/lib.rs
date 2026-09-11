//! quickcore — QuickTerm 核心（HarmonyOS 适配层）。
//!
//! Phase 0：C ABI 探测函数（验证 Rust → .a → libquick.so 链接链路）。
//! Phase 1：精简 SSH 会话核心（russh + tokio），事件经 C 回调 → TSFN → ArkTS。

pub mod credential;
pub mod sftp;
pub mod ssh;
pub mod tunnel;

use std::ffi::{CStr, c_char};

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

/// 字符串探测：验证 Rust → C 的字符串传递。
#[no_mangle]
pub extern "C" fn qcore_echo(input: *const u8) -> *const u8 {
    if input.is_null() {
        return b"<null>\0".as_ptr();
    }
    // 返回输入指针本身即可（只读验证）
    input
}

/// UTF-8 字符串字节数（验证 UTF-8 处理）。
#[no_mangle]
pub extern "C" fn qcore_str_len(input: *const u8) -> i32 {
    if input.is_null() {
        return -1;
    }
    // 这里不做跨语言字符串复制的复杂逻辑，仅用于链路验证
    match unsafe { CStr::from_ptr(input as *const c_char) }.to_str() {
        Ok(s) => s.len() as i32,
        Err(_) => -2,
    }
}
