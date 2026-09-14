use crate::core::SessionManager;
use crate::core::ssh::SshConnectionHandles;
use crate::error::{AppError, AppResult};
use russh::ChannelMsg;
use serde::Serialize;
use std::sync::Arc;
use std::time::Duration;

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
