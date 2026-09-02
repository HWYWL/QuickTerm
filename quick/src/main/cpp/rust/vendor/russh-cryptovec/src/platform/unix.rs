use libc::c_void;

// QuickTerm 补丁（本地 vendored 副本，经 [patch.crates-io] 生效）：
// OpenHarmony 应用进程的 RLIMIT_MEMLOCK 很小（约 64KB），russh 会话运行
// 一段时间后 mlock 预算耗尽，上游的 panic!("Failed to lock memory") 会
// 打断 tokio 任务并导致 SSH 连接被静默关闭。mlock 只是"防止敏感数据进
// swap"的加固措施，失败应降级为忽略，而不是致命错误。

/// Unlock memory on drop for Unix-based systems.
pub fn munlock(ptr: *const u8, len: usize) {
    unsafe {
        let _ = libc::munlock(ptr as *const c_void, len);
    }
}

pub fn mlock(ptr: *const u8, len: usize) {
    unsafe {
        let _ = libc::mlock(ptr as *const c_void, len);
    }
}

pub fn memset(ptr: *mut u8, value: i32, size: usize) {
    unsafe {
        libc::memset(ptr as *mut c_void, value, size);
    }
}
