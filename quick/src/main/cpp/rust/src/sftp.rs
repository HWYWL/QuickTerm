//! SFTP 文件管理（russh-sftp）。
//!
//! 每个会话建立独立的 sftp subsystem channel，缓存 SftpSession 供后续操作复用。
//! 操作结果经 EVT_SFTP_LIST / EVT_SFTP_TEXT / EVT_SFTP_DONE 事件上行。
//! 目录列表序列化为 JSON 数组（ArkTS 侧 JSON.parse 直接使用）。

use std::collections::HashMap;
use std::ffi::{c_char, CStr};
use std::sync::{Arc, LazyLock, Mutex};

use russh::client::Handle;
use russh_sftp::client::SftpSession;
use tokio::io::AsyncWriteExt;

use crate::ssh::{self, SessionCtx};

/// 会话 ID → SftpSession（操作级互斥：同一时间一个会话只有一个 SFTP 操作）。
static SFTP_SESSIONS: LazyLock<Mutex<HashMap<u64, Arc<SftpSession>>>> =
    LazyLock::new(|| Mutex::new(HashMap::new()));

/// 打开一个新的 SFTP 会话（限时 8s）。
async fn open_sftp_session(
    handle: &Handle<ssh::SshHandler>,
) -> Option<Arc<SftpSession>> {
    let open = async {
        let channel = handle.channel_open_session().await.ok()?;
        channel.request_subsystem(true, "sftp").await.ok()?;
        let sftp = SftpSession::new(channel.into_stream()).await.ok()?;
        Some(Arc::new(sftp))
    };
    tokio::time::timeout(std::time::Duration::from_secs(8), open).await.ok()?
}

/// 从会话上下文打开（或复用）SFTP 会话。
async fn get_sftp(
    session_id: u64,
    handle: &Handle<ssh::SshHandler>,
) -> Option<Arc<SftpSession>> {
    if let Some(s) = SFTP_SESSIONS.lock().unwrap().get(&session_id).cloned() {
        return Some(s);
    }
    match open_sftp_session(handle).await {
        Some(sftp) => {
            SFTP_SESSIONS.lock().unwrap().insert(session_id, sftp.clone());
            Some(sftp)
        }
        None => {
            SFTP_SESSIONS.lock().unwrap().remove(&session_id);
            None
        }
    }
}

/// 目录列表 → JSON：`[{"name":"..","is_dir":true,"size":4096,"mtime":123}, ...]`
fn list_to_json(entries: Vec<russh_sftp::client::fs::DirEntry>) -> String {
    let mut items: Vec<String> = Vec::with_capacity(entries.len());
    for e in entries {
        let name = e.file_name();
        let meta = e.metadata();
        // 目录判断：直接按 POSIX 文件类型位判断（0x4000 = S_IFDIR）。
        // Metadata 即 FileAttributes，permissions 字段是 Option<u32> 原始 mode。
        // 注意：不能用 file_type()——它用 permissions.unwrap_or_default()，
        // 服务器 readdir 缺 permissions 属性时误判为普通文件。
        let mode = meta.permissions.unwrap_or(0);
        let is_dir = (mode & 0xF000) == 0x4000 || (mode & 0xF000) == 0xA000; // S_IFDIR / S_IFLNK
        let size = meta.size.unwrap_or(0);
        let mtime = meta.mtime.unwrap_or(0) as i64;
        let name_esc = name.replace('\\', "\\\\").replace('"', "\\\"");
        items.push(format!(
            "{{\"name\":\"{}\",\"is_dir\":{},\"size\":{},\"mtime\":{}}}",
            name_esc, is_dir, size, mtime
        ));
    }
    format!("[{}]", items.join(","))
}

/// 列目录：`meat_sftp_list(session_id, path)` → EVT_SFTP_LIST(JSON)
#[no_mangle]
pub extern "C" fn meat_sftp_list(session_id: u64, path: *const c_char) -> i32 {
    let Some(ctx) = ssh::get_session(session_id) else {
        return -2;
    };
    let path = unsafe { CStr::from_ptr(path) }.to_string_lossy().into_owned();
    let rt = ssh::runtime();
    rt.spawn(async move {
        // 每次列表新建 sftp 会话：复用缓存会话可能因并发/失效句柄挂起，
        // 新建更可靠（握手开销 ~100ms 可接受）
        match open_sftp_session(&ctx.handle).await {
            Some(sftp) => match sftp.read_dir(&path).await {
                Ok(rd) => {
                    let entries: Vec<_> = rd.collect();
                    ssh::dispatch(session_id, ssh::EVT_SFTP_LIST, list_to_json(entries).into_bytes());
                }
                Err(e) => {
                    ssh::dispatch(session_id, ssh::EVT_ERROR, format!("sftp list {path}: {e}").into_bytes());
                }
            },
            None => {
                ssh::dispatch(session_id, ssh::EVT_ERROR, b"sftp open failed".to_vec());
            }
        }
    });
    0
}

/// 创建目录：`meat_sftp_mkdir(session_id, path)` → EVT_SFTP_DONE
#[no_mangle]
pub extern "C" fn meat_sftp_mkdir(session_id: u64, path: *const c_char) -> i32 {
    let Some(ctx) = ssh::get_session(session_id) else {
        return -2;
    };
    let path = unsafe { CStr::from_ptr(path) }.to_string_lossy().into_owned();
    let rt = ssh::runtime();
    rt.spawn(async move {
        match open_sftp_session(&ctx.handle).await {
            Some(sftp) => match sftp.create_dir(&path).await {
                Ok(_) => ssh::dispatch(session_id, ssh::EVT_SFTP_DONE, Vec::new()),
                Err(e) => ssh::dispatch(session_id, ssh::EVT_ERROR, format!("mkdir {path}: {e}").into_bytes()),
            },
            None => ssh::dispatch(session_id, ssh::EVT_ERROR, b"sftp open failed".to_vec()),
        }
    });
    0
}

/// 删除文件/目录：`meat_sftp_rm(session_id, path, is_dir)` → EVT_SFTP_DONE
#[no_mangle]
pub extern "C" fn meat_sftp_rm(session_id: u64, path: *const c_char, is_dir: i32) -> i32 {
    let Some(ctx) = ssh::get_session(session_id) else {
        return -2;
    };
    let path = unsafe { CStr::from_ptr(path) }.to_string_lossy().into_owned();
    let rt = ssh::runtime();
    rt.spawn(async move {
        match open_sftp_session(&ctx.handle).await {
            Some(sftp) => {
                let r = if is_dir != 0 {
                    sftp.remove_dir(&path).await
                } else {
                    sftp.remove_file(&path).await
                };
                match r {
                    Ok(_) => ssh::dispatch(session_id, ssh::EVT_SFTP_DONE, Vec::new()),
                    Err(e) => ssh::dispatch(session_id, ssh::EVT_ERROR, format!("rm {path}: {e}").into_bytes()),
                }
            }
            None => ssh::dispatch(session_id, ssh::EVT_ERROR, b"sftp open failed".to_vec()),
        }
    });
    0
}

/// 重命名：`meat_sftp_rename(session_id, from, to)` → EVT_SFTP_DONE
#[no_mangle]
pub extern "C" fn meat_sftp_rename(session_id: u64, from: *const c_char, to: *const c_char) -> i32 {
    let Some(ctx) = ssh::get_session(session_id) else {
        return -2;
    };
    let from = unsafe { CStr::from_ptr(from) }.to_string_lossy().into_owned();
    let to = unsafe { CStr::from_ptr(to) }.to_string_lossy().into_owned();
    let rt = ssh::runtime();
    rt.spawn(async move {
        match open_sftp_session(&ctx.handle).await {
            Some(sftp) => match sftp.rename(&from, &to).await {
                Ok(_) => ssh::dispatch(session_id, ssh::EVT_SFTP_DONE, Vec::new()),
                Err(e) => ssh::dispatch(session_id, ssh::EVT_ERROR, format!("rename {from}->{to}: {e}").into_bytes()),
            },
            None => ssh::dispatch(session_id, ssh::EVT_ERROR, b"sftp open failed".to_vec()),
        }
    });
    0
}

/// 读取文本文件：`meat_sftp_read_text(session_id, path)` → EVT_SFTP_TEXT
#[no_mangle]
pub extern "C" fn meat_sftp_read_text(session_id: u64, path: *const c_char) -> i32 {
    let Some(ctx) = ssh::get_session(session_id) else {
        return -2;
    };
    let path = unsafe { CStr::from_ptr(path) }.to_string_lossy().into_owned();
    let rt = ssh::runtime();
    rt.spawn(async move {
        match open_sftp_session(&ctx.handle).await {
            Some(sftp) => match sftp.open(&path).await {
                Ok(mut file) => {
                    use tokio::io::AsyncReadExt;
                    let mut buf: Vec<u8> = Vec::new();
                    let mut tmp = [0u8; 8192];
                    loop {
                        match file.read(&mut tmp).await {
                            Ok(0) | Err(_) => break,
                            Ok(n) => buf.extend_from_slice(&tmp[..n]),
                        }
                    }
                    ssh::dispatch(session_id, ssh::EVT_SFTP_TEXT, buf);
                }
                Err(e) => ssh::dispatch(session_id, ssh::EVT_ERROR, format!("read {path}: {e}").into_bytes()),
            },
            None => ssh::dispatch(session_id, ssh::EVT_ERROR, b"sftp open failed".to_vec()),
        }
    });
    0
}

/// 写入文本文件：`meat_sftp_write_text(session_id, path, data, len)` → EVT_SFTP_DONE
#[no_mangle]
pub extern "C" fn meat_sftp_write_text(
    session_id: u64,
    path: *const c_char,
    data: *const u8,
    len: usize,
) -> i32 {
    let Some(ctx) = ssh::get_session(session_id) else {
        return -2;
    };
    let path = unsafe { CStr::from_ptr(path) }.to_string_lossy().into_owned();
    let bytes = unsafe { std::slice::from_raw_parts(data, len) }.to_vec();
    let rt = ssh::runtime();
    rt.spawn(async move {
        match open_sftp_session(&ctx.handle).await {
            Some(sftp) => match sftp
                .open_with_flags(
                    &path,
                    russh_sftp::protocol::OpenFlags::CREATE
                        | russh_sftp::protocol::OpenFlags::TRUNCATE
                        | russh_sftp::protocol::OpenFlags::WRITE,
                )
                .await
            {
                Ok(mut file) => {
                    let wr = file.write_all(&bytes).await;
                    let fl = file.flush().await;
                    match (wr, fl) {
                        (Ok(_), Ok(_)) => ssh::dispatch(session_id, ssh::EVT_SFTP_DONE, Vec::new()),
                        (Err(e), _) => ssh::dispatch(session_id, ssh::EVT_ERROR, format!("write {path}: {e}").into_bytes()),
                        (_, Err(e)) => ssh::dispatch(session_id, ssh::EVT_ERROR, format!("flush {path}: {e}").into_bytes()),
                    }
                }
                Err(e) => ssh::dispatch(session_id, ssh::EVT_ERROR, format!("open {path}: {e}").into_bytes()),
            },
            None => ssh::dispatch(session_id, ssh::EVT_ERROR, b"sftp open failed".to_vec()),
        }
    });
    0
}

/// 关闭 SFTP 会话（断开连接时调用）。
#[no_mangle]
pub extern "C" fn meat_sftp_close(session_id: u64) -> i32 {
    SFTP_SESSIONS.lock().unwrap().remove(&session_id);
    0
}
