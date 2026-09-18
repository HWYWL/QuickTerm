use crate::core::SessionManager;
use crate::core::ssh::SshConnectionHandles;
use crate::error::{AppError, AppResult};
use russh::ChannelMsg;
use serde::Serialize;
use std::collections::HashMap;
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::sync::{Arc, Mutex as StdMutex, OnceLock};
use std::time::Duration;
use tokio::sync::Notify;

#[derive(Debug, Clone, Serialize)]
pub struct RemoteCommandOutput {
    pub stdout: String,
    pub stderr: String,
    pub exit_status: Option<u32>,
}

pub async fn exec_ssh_session_command(
    manager: &Arc<SessionManager>,
    session_id: &str,
    command: &[u8],
    timeout: Duration,
) -> AppResult<RemoteCommandOutput> {
    ensure_remote_exec_enabled(manager, session_id).await?;
    let ssh_handle = get_ssh_handle(manager, session_id).await?;
    exec_ssh_command(&ssh_handle, command, None, timeout).await
}

pub async fn exec_ssh_session_command_with_stdin(
    manager: &Arc<SessionManager>,
    session_id: &str,
    command: &[u8],
    stdin: &[u8],
    timeout: Duration,
) -> AppResult<RemoteCommandOutput> {
    ensure_remote_exec_enabled(manager, session_id).await?;
    let ssh_handle = get_ssh_handle(manager, session_id).await?;
    exec_ssh_command(&ssh_handle, command, Some(stdin), timeout).await
}

async fn ensure_remote_exec_enabled(
    manager: &Arc<SessionManager>,
    session_id: &str,
) -> AppResult<()> {
    let sessions = manager.sessions.lock().await;
    let session = sessions
        .get(session_id)
        .ok_or_else(|| AppError::SessionNotFound(format!("Session '{session_id}' not found")))?;

    if session.ssh_handle.is_none() {
        return Err(AppError::Config("Not an SSH session".to_string()));
    }

    if session.info.remote_stats_enabled {
        Ok(())
    } else {
        Err(AppError::Config(
            "Remote exec probes are disabled for this SSH runtime mode".to_string(),
        ))
    }
}

async fn get_ssh_handle(
    manager: &Arc<SessionManager>,
    session_id: &str,
) -> AppResult<Arc<SshConnectionHandles>> {
    let sessions = manager.sessions.lock().await;
    let session = sessions
        .get(session_id)
        .ok_or_else(|| AppError::SessionNotFound(format!("Session '{session_id}' not found")))?;

    session
        .ssh_handle
        .as_ref()
        .ok_or_else(|| AppError::Config("Not an SSH session".to_string()))?
        .clone()
        .downcast::<SshConnectionHandles>()
        .map_err(|_| AppError::Config("Failed to get SSH handle".to_string()))
}

/// 超时后把通道交给后台「只读不关」的兜底时限。
///
/// 正常情况下远端脚本进程结束、服务端自行关闭通道后，后台任务就会退出；
/// 该时限仅用于远端进程彻底卡死（例如挂载点进入不可中断状态）时收尾，
/// 避免后台任务常驻。
const EXEC_TIMEOUT_DRAIN_LIMIT: Duration = Duration::from_secs(120);

async fn exec_ssh_command(
    ssh_handle: &Arc<SshConnectionHandles>,
    command: &[u8],
    stdin: Option<&[u8]>,
    timeout: Duration,
) -> AppResult<RemoteCommandOutput> {
    let handle_mtx = ssh_handle.target_handle();

    // 串行化探测通道并持有到本函数返回：dropbear ≤ 2024.85 在「一个通道关闭的同时
    // 另一个通道打开」时会命中 common-channel.c 的断言并 abort（2024.86 才修复），
    // 收窄并发窗口可降低命中概率。
    let _exec_permit = ssh_handle.acquire_remote_exec_channel_permit().await?;

    // 建立通道本身不设超时：russh 的 CHANNEL_OPEN 一经发出就已登记在会话表里，
    // 若在这里超时丢弃 future，通道会滞留在会话中且无人负责回收。
    let mut channel = {
        let handle = handle_mtx.lock().await;
        handle
            .channel_open_session()
            .await
            .map_err(|e| AppError::Channel(format!("Failed to open channel: {e}")))?
    };

    let deadline = tokio::time::Instant::now() + timeout;
    let mut timed_out = false;

    let outcome: AppResult<RemoteCommandOutput> = 'exec: {
        // dropbear（OpenWrt / iStoreOS 默认 sshd）对 exec 请求里携带的命令字符串有硬
        // 上限（现场实测 9000 字节可通过、9080 字节即被拒，约 9KB）。超长时它并不回失败
        // 包，而是直接终止整个子进程（authpriv 日志：`Exit (root) ...: String too long`）：
        // 套接字被内核关闭，客户端只能读到裸 FIN（russh 报 `UnexpectedEof "early eof"`），
        // 且通道既无 exit-status 也无 exit-signal——表现为「每一轮采集必然断线重连」。
        // GPU 采集脚本单段就有 9311 字节，本身就已越界（monitor / proc 都不到 2KB，
        // 所以毫发无伤）。
        // 因此长脚本一律改走 `sh -s` + stdin：exec 命令字符串恒为 5 字节，脚本体作为
        // CHANNEL_DATA 下发，与命令字符串上限无关，也不再受该缺陷影响。
        const MAX_EXEC_CMD_LEN: usize = 4096;
        // 已经自带 stdin 的调用（scp 传文件等）不能挪用 stdin，其命令本身就是短命令。
        let long_command = stdin.is_none() && command.len() > MAX_EXEC_CMD_LEN;
        let exec_request: &[u8] = if long_command {
            &b"sh -s"[..]
        } else {
            command
        };

        match tokio::time::timeout_at(deadline, channel.exec(true, exec_request)).await {
            Ok(Ok(())) => {}
            Ok(Err(e)) => {
                break 'exec Err(AppError::Channel(format!("Failed to execute command: {e}")));
            }
            Err(_) => {
                timed_out = true;
                break 'exec Err(AppError::Channel("Remote command timed out".to_string()));
            }
        }

        if long_command {
            // 先喂脚本、再关 stdin：脚本体量远小于通道初始窗口，不会死锁。
            if let Err(e) = channel.data(command).await {
                break 'exec Err(AppError::Channel(format!("Failed to send command script: {e}")));
            }
            if let Err(e) = channel.eof().await {
                break 'exec Err(AppError::Channel(format!("Failed to close command stdin: {e}")));
            }
        } else if let Some(stdin) = stdin {
            if let Err(e) = channel.data(stdin).await {
                break 'exec Err(AppError::Channel(format!("Failed to send command stdin: {e}")));
            }
            if let Err(e) = channel.eof().await {
                break 'exec Err(AppError::Channel(format!("Failed to close command stdin: {e}")));
            }
        }

        let mut stdout = String::new();
        let mut stderr = String::new();
        let mut exit_status = None;

        loop {
            let waited = tokio::time::timeout_at(deadline, channel.wait()).await;
            match waited {
                Ok(Some(ChannelMsg::Data { ref data })) => {
                    stdout.push_str(&String::from_utf8_lossy(data));
                }
                Ok(Some(ChannelMsg::ExtendedData { ref data, .. })) => {
                    stderr.push_str(&String::from_utf8_lossy(data));
                }
                Ok(Some(ChannelMsg::ExitStatus {
                    exit_status: status,
                })) => {
                    exit_status = Some(status);
                }
                Ok(Some(ChannelMsg::Eof)) => {
                    if exit_status.is_none() {
                        if let Ok(Some(ChannelMsg::ExitStatus {
                            exit_status: status,
                        })) = tokio::time::timeout_at(deadline, channel.wait()).await
                        {
                            exit_status = Some(status);
                        }
                    }
                    break;
                }
                Ok(Some(_)) => {}
                Ok(None) => break,
                Err(_) => {
                    timed_out = true;
                    break 'exec Err(AppError::Channel("Remote command timed out".to_string()));
                }
            }
        }

        Ok(RemoteCommandOutput {
            stdout,
            stderr,
            exit_status,
        })
    };

    if timed_out {
        // 关键：超时后绝不能主动关闭通道。
        //
        // 超时意味着远端进程很可能仍在运行（脚本卡在挂载点等不可中断状态上），
        // 此刻发送 CHANNEL_CLOSE 会同时踩中 dropbear ≤ 2024.85 的缺陷路径：
        // 服务端响应关闭请求把通道标记为 sent_close 之后，进程结束时的清理流程
        // 会试图再次关闭同一个通道，命中 common-channel.c 的断言
        // `!channel->sent_close` 并直接 abort（2024.86 才修复）。服务端进程一死，
        // 套接字被内核关闭，客户端只能读到裸 FIN——也就是日志里的 `early eof`；
        // 随后自动重连、再次探测、再次超时，形成断连死循环。
        //
        // 因此这里改为「只读不关」：把通道交给后台任务继续读取，直到服务端自己
        // 关闭它（远端进程结束时必然如此）。全程不发送 CHANNEL_CLOSE，既不触发
        // 对端缺陷，也不会像单纯丢弃通道那样把通道和远端进程永远留在服务端。
        let mut channel = channel;
        tokio::spawn(async move {
            let drain_deadline = tokio::time::Instant::now() + EXEC_TIMEOUT_DRAIN_LIMIT;
            loop {
                match tokio::time::timeout_at(drain_deadline, channel.wait()).await {
                    // 服务端已关闭通道（或流正常结束），通道生命周期自然终结。
                    Ok(None) | Ok(Some(ChannelMsg::Close)) => break,
                    Ok(Some(_)) => {}
                    // 兜底时限到：远端始终没结束，停止读取。
                    // 注意这里同样只靠 drop 收尾——russh 的 Channel 被 drop 时不会
                    // 发送 CHANNEL_CLOSE（只有 ChannelCloseOnDrop 包装才会）。
                    Err(_) => break,
                }
            }
        });
    }

    outcome
}

pub fn ensure_success(
    output: RemoteCommandOutput,
    context: &str,
) -> AppResult<RemoteCommandOutput> {
    if matches!(output.exit_status, Some(0) | None) {
        return Ok(output);
    }

    let stderr = output.stderr.trim();
    let stdout = output.stdout.trim();
    let detail = if !stderr.is_empty() {
        stderr
    } else if !stdout.is_empty() {
        stdout
    } else {
        "remote command failed"
    };

    Err(AppError::Channel(format!("{context}: {detail}")))
}

pub fn sh_quote(value: &str) -> String {
    if value.is_empty() {
        return "''".to_string();
    }
    format!("'{}'", value.replace('\'', "'\"'\"'"))
}

// ── 远端流式命令（长连接）────────────────────────────────────────────────────
//
// 与 exec_ssh_command 的「一次 exec 收全量」不同，这里为 `docker logs -f` 这类
// 不会自己结束的命令提供一条常驻通道，把输出分片回传。

/// 分片回传间隔：把这段时间内的输出攒成一片再上行。
///
/// 日志是逐行小包写入的，不攒就直接推等于把渲染节奏交给远端：每片都要在 ArkUI 侧
/// 重排整段文本，长日志下必然掉帧。攒片后上行频率与远端写入速度解耦。
const STREAM_FLUSH_INTERVAL: Duration = Duration::from_millis(200);
/// 单片的字节上限：高速输出时不等间隔攒够就发，避免延迟越积越大。
const STREAM_FLUSH_BYTES: usize = 16 * 1024;
/// 结束一条流时，等通道令牌让「关」与其它命令的「开」错开的上限。
const STREAM_CLOSE_GATE_TIMEOUT: Duration = Duration::from_secs(10);

/// 一条远端流的取消句柄。
#[derive(Clone)]
pub struct RemoteStreamControl {
    cancelled: Arc<AtomicBool>,
    wake: Arc<Notify>,
}

impl RemoteStreamControl {
    fn new() -> Self {
        Self {
            cancelled: Arc::new(AtomicBool::new(false)),
            wake: Arc::new(Notify::new()),
        }
    }

    /// 请求结束这条流。用 `notify_one` 而非 `notify_waiters`：前者会留下许可，
    /// 即使此刻流还没走到等待点，信号也不会丢。
    pub fn cancel(&self) {
        self.cancelled.store(true, Ordering::Relaxed);
        self.wake.notify_one();
    }

    fn is_cancelled(&self) -> bool {
        self.cancelled.load(Ordering::Relaxed)
    }
}

/// 一条流的结束原因。前端据此区分「远端自己结束（要熄掉跟随）」与
/// 「本端主动取消（用户点的停止 / 重开同一条流，忽略即可）」：
/// 只看 `ok` 是分不出来的 —— 被取消的流同样是正常返回。
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum RemoteStreamEnd {
    /// 远端自己结束（命令跑完、连接断开等）
    Remote,
    /// 本端主动取消
    Cancelled,
}

/// 按 key 登记在跑的流，供 UI 侧的「停止」找到对应取消句柄。
/// 值里带一个自增 id：同 key 重开时新旧两条流会短暂并存，收尾时只认自己那一条，
/// 否则旧流的 `unregister` 会把刚登记的新流一起摘掉，新流从此再也停不下来。
static REMOTE_STREAMS: OnceLock<StdMutex<HashMap<String, (u64, RemoteStreamControl)>>> =
    OnceLock::new();
/// 流 id 发号器（只需单调递增，不必防溢出回绕）。
static NEXT_STREAM_ID: AtomicU64 = AtomicU64::new(1);

fn remote_streams() -> &'static StdMutex<HashMap<String, (u64, RemoteStreamControl)>> {
    REMOTE_STREAMS.get_or_init(|| StdMutex::new(HashMap::new()))
}

/// 登记一条流，返回 (流 id, 取消句柄)。同 key 重开时先取消旧流：不这么做，
/// 旧通道会一直挂在服务端，而且再没人能停掉它（跟随被反复重开时最容易踩到）。
pub fn register_remote_stream(key: &str) -> (u64, RemoteStreamControl) {
    let control = RemoteStreamControl::new();
    let id = NEXT_STREAM_ID.fetch_add(1, Ordering::Relaxed);
    if let Ok(mut streams) = remote_streams().lock() {
        if let Some((_, previous)) = streams.insert(key.to_string(), (id, control.clone())) {
            previous.cancel();
        }
    }
    (id, control)
}

/// 停止一条流；返回是否确实有在跑的流（调用方据此区分「已停」与「本来就没在跟」）。
pub fn stop_remote_stream(key: &str) -> bool {
    match remote_streams().lock() {
        Ok(mut streams) => match streams.remove(key) {
            Some((_, control)) => {
                control.cancel();
                true
            }
            None => false,
        },
        Err(_) => false,
    }
}

/// 注销一条流。只在自己仍是当前登记项时移除 —— 旧流的收尾不能误摘新流。
fn unregister_remote_stream(key: &str, id: u64) {
    if let Ok(mut streams) = remote_streams().lock() {
        if let Some((current, _)) = streams.get(key) {
            if *current == id {
                streams.remove(key);
            }
        }
    }
}

/// 在一条常驻通道上执行命令，把输出分片回调给 `on_chunk`，直到远端结束或被取消。
///
/// 两处与 `exec_ssh_command` 刻意不同：
///
/// 1. **不申请 remote_exec 通道令牌。** 那枚令牌是「同一时刻只有一条在途 exec」的
///    串行闸门（见 exec_ssh_command 中的 dropbear 说明），而日志跟随是长连接：
///    持有令牌会把采集、inspect 之类的短命令全部堵死。终端 tab 的 PTY 通道本就是
///    长期占住一条会话通道、同时其它命令照常开关的，这里与之同类。
/// 2. **结束时主动关通道。** exec_ssh_command 超时后不敢关，是怕远端进程还活着时
///    踩到 dropbear 的 `!channel->sent_close` 断言；而这里要的恰恰是把远端的
///    `docker logs -f` 一并了结。关闭前先抢一次令牌，把「关」与其它命令的「开」
///    错开 —— 那正是 dropbear ≤2024.85 会 abort 的窗口。
pub async fn stream_ssh_session_command<F>(
    manager: &Arc<SessionManager>,
    session_id: &str,
    key: &str,
    command: &[u8],
    mut on_chunk: F,
) -> AppResult<RemoteStreamEnd>
where
    F: FnMut(&str) + Send,
{
    ensure_remote_exec_enabled(manager, session_id).await?;
    let ssh_handle = get_ssh_handle(manager, session_id).await?;
    let (stream_id, control) = register_remote_stream(key);

    let handle_mtx = ssh_handle.target_handle();
    let opened = {
        let handle = handle_mtx.lock().await;
        handle.channel_open_session().await
    };

    let mut channel = match opened {
        Ok(channel) => channel,
        Err(error) => {
            unregister_remote_stream(key, stream_id);
            // 已被取消时按「取消」上报：这一脚多半是用户刚点停止 / 界面重开了同一条流
            // 踩出来的附带结果，报成错误会让前端的重开逻辑把自己刚开的新流一起熄掉。
            return if control.is_cancelled() {
                Ok(RemoteStreamEnd::Cancelled)
            } else {
                Err(AppError::Channel(format!("Failed to open channel: {error}")))
            };
        }
    };

    let outcome: AppResult<RemoteStreamEnd> = 'stream: {
        if let Err(error) = channel.exec(true, command).await {
            break 'stream Err(AppError::Channel(format!(
                "Failed to execute command: {error}"
            )));
        }

        let mut pending = String::new();
        loop {
            if control.is_cancelled() {
                break;
            }

            let waited = tokio::select! {
                _ = control.wake.notified() => None,
                result = tokio::time::timeout(STREAM_FLUSH_INTERVAL, channel.wait()) => Some(result),
            };

            let Some(waited) = waited else {
                break;
            };

            match waited {
                Ok(Some(ChannelMsg::Data { ref data }))
                | Ok(Some(ChannelMsg::ExtendedData { ref data, .. })) => {
                    // 分片边界可能落在多字节字符中间，有损解码会把它显示成 U+FFFD。
                    // 代价可接受，换来的是不必在这里维护跨分片的增量解码状态。
                    pending.push_str(&String::from_utf8_lossy(data));
                    if pending.len() >= STREAM_FLUSH_BYTES {
                        on_chunk(&pending);
                        pending.clear();
                    }
                }
                Ok(Some(ChannelMsg::Eof)) | Ok(Some(ChannelMsg::Close)) | Ok(None) => break,
                Ok(Some(_)) => {}
                // 间隔到点：把攒下的内容送出去，然后接着等
                Err(_) => {
                    if !pending.is_empty() {
                        on_chunk(&pending);
                        pending.clear();
                    }
                }
            }
        }

        // 最后一片不能丢：用户点「停止」时要的正是断在这几行。
        if !pending.is_empty() {
            on_chunk(&pending);
        }
        // 取消标记只有在这里读才有意义：循环内的 break 无论是「远端 EOF」还是
        // 「被取消」都走同一条路，靠它来回溯真正的原因。
        Ok(if control.is_cancelled() {
            RemoteStreamEnd::Cancelled
        } else {
            RemoteStreamEnd::Remote
        })
    };

    unregister_remote_stream(key, stream_id);

    // 主动收尾：先 EOF 再关通道，远端的 `docker logs -f` 随之结束。
    // 抢令牌只为把「关」与其它命令的「开」错开；抢不到（例如已有长命令在途）
    // 也不能让收尾无限期挂着，设上限后照样关。
    let _ = tokio::time::timeout(
        STREAM_CLOSE_GATE_TIMEOUT,
        ssh_handle.acquire_remote_exec_channel_permit(),
    )
    .await;
    let _ = channel.eof().await;
    let _ = channel.close().await;

    outcome
}
