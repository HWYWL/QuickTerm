//! SFTP 文件管理（russh-sftp）。
//!
//! 每个会话建立独立的 sftp subsystem channel，缓存 SftpSession 供后续操作复用。
//! 操作结果经 EVT_SFTP_LIST / EVT_SFTP_TEXT / EVT_SFTP_DONE 事件上行。
//! 目录列表序列化为 JSON 数组（ArkTS 侧 JSON.parse 直接使用）。

use std::collections::HashMap;
use std::ffi::{c_char, CStr};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, LazyLock, Mutex};

use russh::client::Handle;
use russh_sftp::client::SftpSession;
use tokio::io::AsyncWriteExt;
use tokio::sync::mpsc::{self, UnboundedReceiver, UnboundedSender};
use tokio::task::JoinHandle;

use crate::ssh::{self, SessionCtx};

/// 会话 ID → SftpSession（操作级互斥：同一时间一个会话只有一个 SFTP 操作）。
static SFTP_SESSIONS: LazyLock<Mutex<HashMap<u64, Arc<SftpSession>>>> =
    LazyLock::new(|| Mutex::new(HashMap::new()));

/// 会话 ID → 下载取消标志（cancel 置位后 worker 读循环中止）。
static DOWNLOADS: LazyLock<Mutex<HashMap<u64, Arc<AtomicBool>>>> =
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
        // 目录判断：只认 S_IFDIR（0x4000）。symlink（0xA000）一律按文件处理：
        // READDIR 返回的是链接自身的 lstat 属性，无法区分"指向目录的链接"与
        // "指向文件的链接"；把 symlink 当目录会让 /bin 这类链接目录在树里
        // 展开出大量普通文件（awk/apropos 等 symlink），点击后 read_dir 报
        // No such file。OpenSSH 的 READDIR 带 permissions 属性，普通目录
        // 判断不受影响。
        let mode = meta.permissions.unwrap_or(0);
        let is_dir = (mode & 0xF000) == 0x4000; // S_IFDIR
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
                    // 响应携带请求路径：前端快速连续点击多个节点时，
                    // "当前路径"状态已变，必须按路径归位目录树数据
                    let path_esc = path.replace('\\', "\\\\").replace('"', "\\\"");
                    let json = format!("{{\"path\":\"{}\",\"entries\":{}}}", path_esc, list_to_json(entries));
                    ssh::dispatch(session_id, ssh::EVT_SFTP_LIST, json.into_bytes());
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

/// 下载文件（流式分块）：`meat_sftp_download(session_id, path)`
/// → EVT_SFTP_DL_START(JSON{name,total}) → N × EVT_SFTP_FILE(64KB 块) → EVT_SFTP_DONE；
/// 取消/失败 → EVT_ERROR。ArkTS 侧逐块落盘并计算进度。
#[no_mangle]
pub extern "C" fn meat_sftp_download(session_id: u64, path: *const c_char) -> i32 {
    let Some(ctx) = ssh::get_session(session_id) else {
        return -2;
    };
    let path = unsafe { CStr::from_ptr(path) }.to_string_lossy().into_owned();
    let rt = ssh::runtime();
    let flag = Arc::new(AtomicBool::new(false));
    DOWNLOADS.lock().unwrap().insert(session_id, flag.clone());
    rt.spawn(async move {
        let name = path.rsplit('/').next().unwrap_or(&path).to_string();
        match open_sftp_session(&ctx.handle).await {
            Some(sftp) => match sftp.open(&path).await {
                Ok(mut file) => {
                    // 总大小：fstat 失败不阻塞下载（进度按已传字节显示）
                    let total = file.metadata().await.ok().and_then(|m| m.size).unwrap_or(0);
                    let start = format!(
                        "{{\"name\":\"{}\",\"total\":{}}}",
                        name.replace('\\', "\\\\").replace('"', "\\\""),
                        total
                    );
                    ssh::dispatch(session_id, ssh::EVT_SFTP_DL_START, start.into_bytes());
                    use tokio::io::AsyncReadExt;
                    let mut tmp = [0u8; 65536];
                    loop {
                        if flag.load(Ordering::Relaxed) {
                            ssh::dispatch(session_id, ssh::EVT_ERROR, b"download canceled".to_vec());
                            break;
                        }
                        match file.read(&mut tmp).await {
                            Ok(0) => {
                                ssh::dispatch(session_id, ssh::EVT_SFTP_DONE, Vec::new());
                                break;
                            }
                            Ok(n) => ssh::dispatch(session_id, ssh::EVT_SFTP_FILE, tmp[..n].to_vec()),
                            Err(e) => {
                                ssh::dispatch(session_id, ssh::EVT_ERROR, format!("download {path}: {e}").into_bytes());
                                break;
                            }
                        }
                    }
                }
                Err(e) => ssh::dispatch(session_id, ssh::EVT_ERROR, format!("download {path}: {e}").into_bytes()),
            },
            None => ssh::dispatch(session_id, ssh::EVT_ERROR, b"sftp open failed".to_vec()),
        }
        DOWNLOADS.lock().unwrap().remove(&session_id);
    });
    0
}

/// 取消下载：`meat_sftp_download_cancel(session_id)` — 置位取消标志，
/// worker 读循环中止后发 EVT_ERROR("download canceled")。
#[no_mangle]
pub extern "C" fn meat_sftp_download_cancel(session_id: u64) -> i32 {
    match DOWNLOADS.lock().unwrap().get(&session_id) {
        Some(f) => {
            f.store(true, Ordering::Relaxed);
            0
        }
        None => -1,
    }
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

// ---------------------------------------------------------------------------
// 文件上传：begin / chunk / end / cancel（仿 ssh.rs 的 SessionCmd 通道模式）
// ---------------------------------------------------------------------------
// ArkTS 侧选择本地文件后分块（64KB）经 NAPI 送上来：
//   begin  → spawn upload_loop（异步打开 SFTP 会话 + CREATE|WRITE|TRUNCATE 远端文件）
//   chunk  → 无界通道投递数据块，worker 顺序 write_all（累计已写字节）
//   end    → flush + 关闭 → EVT_SFTP_DONE(JSON {"name":..,"size":..})
//   cancel → 关闭并删除远端半成品 → EVT_ERROR
// 写失败/中断同样删除远端半成品（同 meatshell 行为，不留垃圾文件）。

enum UploadCmd {
    Chunk(Vec<u8>),
    End,
    Cancel,
}

struct UploadCtx {
    tx: UnboundedSender<UploadCmd>,
    #[allow(dead_code)]
    join: JoinHandle<()>,
}

/// 会话 ID → 进行中的上传（同一会话同一时间仅一个上传，begin 前检查）。
static UPLOADS: LazyLock<Mutex<HashMap<u64, UploadCtx>>> =
    LazyLock::new(|| Mutex::new(HashMap::new()));

async fn upload_loop(session_id: u64, remote_path: String, mut rx: UnboundedReceiver<UploadCmd>) {
    let Some(ctx) = ssh::get_session(session_id) else {
        return;
    };
    let Some(sftp) = open_sftp_session(&ctx.handle).await else {
        ssh::dispatch(session_id, ssh::EVT_ERROR, b"sftp open failed (upload)".to_vec());
        return;
    };
    let open = sftp
        .open_with_flags(
            &remote_path,
            russh_sftp::protocol::OpenFlags::CREATE
                | russh_sftp::protocol::OpenFlags::TRUNCATE
                | russh_sftp::protocol::OpenFlags::WRITE,
        )
        .await;
    let mut file = match open {
        Ok(f) => f,
        Err(e) => {
            ssh::dispatch(
                session_id,
                ssh::EVT_ERROR,
                format!("upload open {remote_path}: {e}").into_bytes(),
            );
            return;
        }
    };

    let mut written: u64 = 0;
    let mut failed: Option<String> = None;
    let mut cancelled = false;
    let mut completed = false;
    while let Some(cmd) = rx.recv().await {
        match cmd {
            UploadCmd::Chunk(data) => {
                if failed.is_some() {
                    continue; // 已出错，丢弃后续块
                }
                match file.write_all(&data).await {
                    Ok(()) => written += data.len() as u64,
                    Err(e) => failed = Some(format!("upload write {remote_path}: {e}")),
                }
            }
            UploadCmd::End => {
                completed = true;
                break;
            }
            UploadCmd::Cancel => {
                cancelled = true;
                break;
            }
        }
    }

    // 收尾前立即释放注册（drop tx）：ArkTS 多文件连续上传时，下一个文件
    // 的 begin 不会因上一个 worker 还在 flush/close 而误判 -4。
    UPLOADS.lock().unwrap().remove(&session_id);

    if let Err(e) = file.flush().await {
        failed.get_or_insert(format!("upload flush {remote_path}: {e}"));
    }
    drop(file); // drop = 发送 CLOSE（russh-sftp File 自动关闭远端句柄）

    if let Some(msg) = failed {
        let _ = sftp.remove_file(&remote_path).await; // 清理半成品
        ssh::dispatch(session_id, ssh::EVT_ERROR, msg.into_bytes());
    } else if cancelled {
        let _ = sftp.remove_file(&remote_path).await;
        ssh::dispatch(session_id, ssh::EVT_ERROR, b"upload cancelled".to_vec());
    } else if completed {
        let name = remote_path.rsplit('/').next().unwrap_or(&remote_path);
        let name_esc = name.replace('\\', "\\\\").replace('"', "\\\"");
        let json = format!("{{\"name\":\"{}\",\"size\":{}}}", name_esc, written);
        ssh::dispatch(session_id, ssh::EVT_SFTP_DONE, json.into_bytes());
    } else {
        // rx 关闭（如会话断开时 meat_sftp_close 移除注册）：视为中断，清理半成品
        let _ = sftp.remove_file(&remote_path).await;
        ssh::dispatch(session_id, ssh::EVT_ERROR, b"upload interrupted".to_vec());
    }
}

/// 开始上传：`meat_sftp_upload_begin(session_id, remote_path)` → 0
/// 返回 -2 会话不存在；-4 已有进行中的上传。
#[no_mangle]
pub extern "C" fn meat_sftp_upload_begin(session_id: u64, remote_path: *const c_char) -> i32 {
    if UPLOADS.lock().unwrap().contains_key(&session_id) {
        return -4;
    }
    if ssh::get_session(session_id).is_none() {
        return -2;
    }
    let path = unsafe { CStr::from_ptr(remote_path) }.to_string_lossy().into_owned();
    let (tx, rx) = mpsc::unbounded_channel();
    let join = ssh::runtime().spawn(upload_loop(session_id, path, rx));
    UPLOADS.lock().unwrap().insert(session_id, UploadCtx { tx, join });
    0
}

/// 追加一块数据：`meat_sftp_upload_chunk(session_id, data, len)` → 0
/// 返回 -2 无进行中的上传；-3 worker 已退出。
#[no_mangle]
pub extern "C" fn meat_sftp_upload_chunk(session_id: u64, data: *const u8, len: usize) -> i32 {
    let guard = UPLOADS.lock().unwrap();
    let Some(u) = guard.get(&session_id) else {
        return -2;
    };
    let bytes = unsafe { std::slice::from_raw_parts(data, len) }.to_vec();
    if u.tx.send(UploadCmd::Chunk(bytes)).is_err() {
        return -3;
    }
    0
}

/// 结束上传：`meat_sftp_upload_end(session_id)` → 0
#[no_mangle]
pub extern "C" fn meat_sftp_upload_end(session_id: u64) -> i32 {
    let guard = UPLOADS.lock().unwrap();
    let Some(u) = guard.get(&session_id) else {
        return -2;
    };
    if u.tx.send(UploadCmd::End).is_err() {
        return -3;
    }
    0
}

/// 取消上传：`meat_sftp_upload_cancel(session_id)` → 0（删除远端半成品）
#[no_mangle]
pub extern "C" fn meat_sftp_upload_cancel(session_id: u64) -> i32 {
    let guard = UPLOADS.lock().unwrap();
    let Some(u) = guard.get(&session_id) else {
        return -2;
    };
    if u.tx.send(UploadCmd::Cancel).is_err() {
        return -3;
    }
    0
}

/// 关闭 SFTP 会话（断开连接时调用）。同时终止进行中的上传（worker 收尾清理）。
#[no_mangle]
pub extern "C" fn meat_sftp_close(session_id: u64) -> i32 {
    SFTP_SESSIONS.lock().unwrap().remove(&session_id);
    UPLOADS.lock().unwrap().remove(&session_id);
    0
}
