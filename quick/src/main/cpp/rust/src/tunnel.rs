//! SSH 端口转发（隧道）：-L 本地转发、-R 远程转发、-D 动态 SOCKS5 转发。
//!
//! 与 SFTP 不同，这里每条隧道是独立的、长期存活的 tokio 任务，通过 `TUNNELS`
//! 注册表按 session 维度管理生命周期：会话断开时统一停止（关监听 / cancel 转发）。
//! 状态变化以 `EVT_TUNNEL` 事件逐条上报给 ArkTS 侧渲染面板。

use std::collections::HashMap;
use std::ffi::{c_char, CStr};
use std::sync::{Arc, LazyLock, Mutex};

use russh::client::Msg;
use russh::Channel;
use tokio::io::{AsyncReadExt, AsyncWriteExt};
use tokio::net::{TcpListener, TcpStream};
use tokio::sync::watch;

use crate::ssh::{self, dispatch, SessionCtx};

/// 规则 / 状态字段分隔符（\x1f，避免与 host/name 中的可打印字符冲突）。
const SEP: char = '\u{1f}';

/// 解析自 ArkTS 的单条隧道规则（未启动）。
struct TunnelRule {
    kind: String,
    name: String,
    local_host: String,
    listen_port: u16,
    target_host: String,
    target_port: u16,
}

/// 单条隧道的运行期状态。
struct TunnelState {
    key: String,
    session_id: u64,
    kind: String,
    name: String,
    listen_host: String,
    listen_port: u16,
    actual_port: u16,
    target_host: String,
    target_port: u16,
}

/// 注册表条目：状态 + （-L/-D 专用的）停止信号。
struct TunnelRuntime {
    state: Arc<Mutex<TunnelState>>,
    stop_tx: Option<watch::Sender<bool>>,
}

static TUNNELS: LazyLock<Mutex<HashMap<String, TunnelRuntime>>> =
    LazyLock::new(|| Mutex::new(HashMap::new()));

// ---------------------------------------------------------------------------
// 工具
// ---------------------------------------------------------------------------

pub(crate) fn json_escape(s: &str) -> String {
    let mut out = String::with_capacity(s.len() + 8);
    for c in s.chars() {
        match c {
            '"' => out.push_str("\\\""),
            '\\' => out.push_str("\\\\"),
            '\n' => out.push_str("\\n"),
            '\r' => out.push_str("\\r"),
            '\t' => out.push_str("\\t"),
            c if (c as u32) < 0x20 => out.push_str(&format!("\\u{:04x}", c as u32)),
            c => out.push(c),
        }
    }
    out
}

/// 上报一条隧道状态到 ArkTS。
fn emit_tunnel(state: &Arc<Mutex<TunnelState>>, st: &str, msg: &str) {
    let (session_id, key, kind, name, listen_host, listen_port, actual_port, target_host, target_port) =
        {
            let s = state.lock().unwrap();
            (
                s.session_id,
                s.key.clone(),
                s.kind.clone(),
                s.name.clone(),
                s.listen_host.clone(),
                s.listen_port,
                s.actual_port,
                s.target_host.clone(),
                s.target_port,
            )
        };
    let json = format!(
        r#"{{"key":"{}","kind":"{}","name":"{}","state":"{}","listen":"{}","listenPort":{},"actualPort":{},"target":"{}","targetPort":{},"msg":"{}"}}"#,
        json_escape(&key),
        json_escape(&kind),
        json_escape(&name),
        json_escape(st),
        json_escape(&listen_host),
        listen_port,
        actual_port,
        json_escape(&target_host),
        target_port,
        json_escape(msg),
    );
    dispatch(session_id, ssh::EVT_TUNNEL, json.into_bytes());
}

/// 解析 ArkTS 传下来的规则块（每行一条，字段用 SEP 分隔）。
fn parse_rules(s: &str) -> Vec<TunnelRule> {
    s.lines()
        .filter_map(|line| {
            let f: Vec<&str> = line.split(SEP).collect();
            if f.len() < 5 {
                return None;
            }
            let kind = f[0].to_string();
            if kind != "L" && kind != "R" && kind != "D" {
                return None;
            }
            Some(TunnelRule {
                kind,
                name: f.get(5).copied().unwrap_or("").to_string(),
                local_host: f[1].to_string(),
                listen_port: f[2].parse::<u16>().unwrap_or(0),
                target_host: f[3].to_string(),
                target_port: f[4].parse::<u16>().unwrap_or(0),
            })
        })
        .collect()
}

/// 双向搬运数据（-L/-R/-D 共用的数据面）。
pub async fn relay(local: TcpStream, channel: Channel<Msg>) {
    let mut local = local;
    let mut remote = channel.into_stream();
    let _ = tokio::io::copy_bidirectional(&mut local, &mut remote).await;
    let _ = local.shutdown().await;
    let _ = remote.shutdown().await;
}

// ---------------------------------------------------------------------------
// -L 本地转发：listen 本地端口 → 经 SSH 连接目标 host:port
// ---------------------------------------------------------------------------

async fn run_local_forward(
    state: Arc<Mutex<TunnelState>>,
    ctx: Arc<SessionCtx>,
    mut stop_rx: watch::Receiver<bool>,
) {
    let (listen_host, listen_port, target_host, target_port) = {
        let st = state.lock().unwrap();
        (
            st.listen_host.clone(),
            st.listen_port,
            st.target_host.clone(),
            st.target_port,
        )
    };

    let addr = format!("{listen_host}:{listen_port}");
    let listener = match TcpListener::bind(&addr).await {
        Ok(l) => l,
        Err(e) => {
            emit_tunnel(&state, "error", &format!("bind {addr}: {e}"));
            return;
        }
    };
    let actual_port = listener.local_addr().map(|a| a.port()).unwrap_or(listen_port);
    {
        let mut st = state.lock().unwrap();
        st.actual_port = actual_port;
    }
    emit_tunnel(&state, "listening", "");
    if *stop_rx.borrow() {
        return;
    }

    loop {
        tokio::select! {
            _ = stop_rx.changed() => break,
            accepted = listener.accept() => {
                let (stream, _) = match accepted {
                    Ok(v) => v,
                    Err(_) => continue,
                };
                let ctx2 = ctx.clone();
                let th = target_host.clone();
                let tp = target_port;
                tokio::spawn(async move {
                    let channel = {
                        let guard = ctx2.handle.lock().await;
                        guard
                            .channel_open_direct_tcpip(th.clone(), tp as u32, "127.0.0.1", 0)
                            .await
                    };
                    if let Ok(ch) = channel {
                        relay(stream, ch).await;
                    }
                });
            }
        }
    }
}

// ---------------------------------------------------------------------------
// -D 动态转发：本地 SOCKS5 代理 → 按目标经 SSH 出站
// ---------------------------------------------------------------------------

async fn run_dynamic_forward(
    state: Arc<Mutex<TunnelState>>,
    ctx: Arc<SessionCtx>,
    mut stop_rx: watch::Receiver<bool>,
) {
    let (listen_host, listen_port) = {
        let st = state.lock().unwrap();
        (st.listen_host.clone(), st.listen_port)
    };

    let addr = format!("{listen_host}:{listen_port}");
    let listener = match TcpListener::bind(&addr).await {
        Ok(l) => l,
        Err(e) => {
            emit_tunnel(&state, "error", &format!("bind {addr}: {e}"));
            return;
        }
    };
    let actual_port = listener.local_addr().map(|a| a.port()).unwrap_or(listen_port);
    {
        let mut st = state.lock().unwrap();
        st.actual_port = actual_port;
    }
    emit_tunnel(&state, "listening", "");
    if *stop_rx.borrow() {
        return;
    }

    loop {
        tokio::select! {
            _ = stop_rx.changed() => break,
            accepted = listener.accept() => {
                if let Ok((stream, _)) = accepted {
                    let ctx2 = ctx.clone();
                    tokio::spawn(async move {
                        handle_socks5(stream, ctx2).await;
                    });
                }
            }
        }
    }
}

/// 最简 SOCKS5：无认证、支持 CONNECT（IPv4 / 域名 / IPv6）。
async fn handle_socks5(stream: TcpStream, ctx: Arc<SessionCtx>) {
    let mut stream = stream;
    let mut buf = [0u8; 1024];

    // 1) 握手：方法协商
    let n = match stream.read(&mut buf).await {
        Ok(n) => n,
        Err(_) => return,
    };
    if n < 3 || buf[0] != 0x05 {
        return;
    }
    if stream.write_all(&[0x05, 0x00]).await.is_err() {
        return;
    }

    // 2) 请求：CONNECT host:port
    let n = match stream.read(&mut buf).await {
        Ok(n) if n >= 7 => n,
        _ => return,
    };
    if buf[1] != 0x01 {
        let _ = stream.write_all(&[0x05, 0x07, 0x00, 0x01, 0, 0, 0, 0, 0, 0]).await;
        return;
    }
    let (host, port) = match buf[3] {
        0x01 => {
            if n < 10 {
                return;
            }
            (
                format!("{}.{}.{}.{}", buf[4], buf[5], buf[6], buf[7]),
                u16::from_be_bytes([buf[8], buf[9]]),
            )
        }
        0x03 => {
            let len = buf[4] as usize;
            if n < 5 + len + 2 {
                return;
            }
            let h = String::from_utf8_lossy(&buf[5..5 + len]).to_string();
            let p = u16::from_be_bytes([buf[5 + len], buf[6 + len]]);
            (h, p)
        }
        0x04 => {
            if n < 22 {
                return;
            }
            let mut h = String::new();
            for i in 0..8 {
                if i > 0 {
                    h.push(':');
                }
                h.push_str(&format!("{:x}", u16::from_be_bytes([buf[4 + i * 2], buf[5 + i * 2]])));
            }
            let p = u16::from_be_bytes([buf[20], buf[21]]);
            (h, p)
        }
        _ => {
            let _ = stream.write_all(&[0x05, 0x08, 0x00, 0x01, 0, 0, 0, 0, 0, 0]).await;
            return;
        }
    };

    let channel = {
        let guard = ctx.handle.lock().await;
        guard
            .channel_open_direct_tcpip(host.clone(), port as u32, "127.0.0.1", 0)
            .await
    };
    match channel {
        Ok(ch) => {
            if stream
                .write_all(&[0x05, 0x00, 0x00, 0x01, 0, 0, 0, 0, 0, 0])
                .await
                .is_err()
            {
                return;
            }
            relay(stream, ch).await;
        }
        Err(_) => {
            let _ = stream.write_all(&[0x05, 0x05, 0x00, 0x01, 0, 0, 0, 0, 0, 0]).await;
        }
    }
}

// ---------------------------------------------------------------------------
// -R 远程转发：向 SSH 服务端注册 tcpip_forward，数据经 forwarded-tcpip 回调进来
// ---------------------------------------------------------------------------

async fn run_remote_forward(state: Arc<Mutex<TunnelState>>, ctx: Arc<SessionCtx>) {
    let (listen_host, listen_port) = {
        let st = state.lock().unwrap();
        (st.listen_host.clone(), st.listen_port as u32)
    };
    let result = {
        let mut guard = ctx.handle.lock().await;
        guard.tcpip_forward(listen_host.clone(), listen_port).await
    };
    match result {
        Ok(actual_port) => {
            {
                let mut st = state.lock().unwrap();
                st.actual_port = actual_port as u16;
            }
            emit_tunnel(&state, "listening", "");
        }
        Err(e) => {
            emit_tunnel(&state, "error", &format!("tcpip_forward failed: {e}"));
        }
    }
}

/// 由 `SshHandler::server_channel_open_forwarded_tcpip` 调用：远端要求我们
/// 建立到 -R 目标的本地连接。返回 false 表示无匹配隧道（handler 会 reject）。
pub async fn handle_forwarded_tcpip(
    session_id: u64,
    channel: Channel<Msg>,
    connected_port: u32,
) -> bool {
    let target = {
        let map = TUNNELS.lock().unwrap();
        let found = map.values().find(|rt| {
            let st = rt.state.lock().unwrap();
            st.session_id == session_id && st.kind == "R" && st.actual_port as u32 == connected_port
        });
        found.map(|rt| {
            let st = rt.state.lock().unwrap();
            (st.target_host.clone(), st.target_port)
        })
    };
    let Some((host, port)) = target else {
        return false;
    };

    let stream = match TcpStream::connect((host.as_str(), port)).await {
        Ok(s) => s,
        Err(_) => return false,
    };
    tokio::spawn(async move {
        relay(stream, channel).await;
    });
    true
}

// ---------------------------------------------------------------------------
// 会话级生命周期
// ---------------------------------------------------------------------------

async fn start_for_session(session_id: u64, ctx: Arc<SessionCtx>, rules_str: &str) {
    // 先清掉该会话已有隧道，避免重复监听。
    stop_session(session_id).await;

    for (i, r) in parse_rules(rules_str).into_iter().enumerate() {
        let key = i.to_string();
        let listen_host = if r.local_host.is_empty() {
            "127.0.0.1".to_string()
        } else {
            r.local_host.clone()
        };
        let state = Arc::new(Mutex::new(TunnelState {
            key: key.clone(),
            session_id,
            kind: r.kind.clone(),
            name: r.name.clone(),
            listen_host: listen_host.clone(),
            listen_port: r.listen_port,
            actual_port: r.listen_port,
            target_host: r.target_host.clone(),
            target_port: r.target_port,
        }));

        match r.kind.as_str() {
            "L" => {
                let (tx, rx) = watch::channel(false);
                TUNNELS.lock().unwrap().insert(
                    key.clone(),
                    TunnelRuntime {
                        state: state.clone(),
                        stop_tx: Some(tx),
                    },
                );
                emit_tunnel(&state, "starting", "");
                tokio::spawn(run_local_forward(state, ctx.clone(), rx));
            }
            "D" => {
                let (tx, rx) = watch::channel(false);
                TUNNELS.lock().unwrap().insert(
                    key.clone(),
                    TunnelRuntime {
                        state: state.clone(),
                        stop_tx: Some(tx),
                    },
                );
                emit_tunnel(&state, "starting", "");
                tokio::spawn(run_dynamic_forward(state, ctx.clone(), rx));
            }
            "R" => {
                TUNNELS.lock().unwrap().insert(
                    key.clone(),
                    TunnelRuntime {
                        state: state.clone(),
                        stop_tx: None,
                    },
                );
                emit_tunnel(&state, "starting", "");
                tokio::spawn(run_remote_forward(state, ctx.clone()));
            }
            _ => {}
        }
    }
}

/// 停止某个会话的全部隧道。会话断开（session_loop 退出）时自动调用。
pub async fn stop_session(session_id: u64) {
    let removed: Vec<TunnelRuntime> = {
        let mut map = TUNNELS.lock().unwrap();
        let keys: Vec<String> = map
            .iter()
            .filter_map(|(k, rt)| {
                let sid = rt.state.lock().unwrap().session_id;
                if sid == session_id {
                    Some(k.clone())
                } else {
                    None
                }
            })
            .collect();
        keys.iter().filter_map(|k| map.remove(k)).collect()
    };
    if removed.is_empty() {
        return;
    }

    let ctx = ssh::get_session(session_id);
    for rt in removed {
        let TunnelRuntime { state, stop_tx } = rt;
        let (kind, listen_host, actual_port) = {
            let st = state.lock().unwrap();
            (st.kind.clone(), st.listen_host.clone(), st.actual_port)
        };

        if kind == "R" {
            if let Some(c) = &ctx {
                let guard = c.handle.lock().await;
                let _ = guard
                    .cancel_tcpip_forward(listen_host, actual_port as u32)
                    .await;
            }
            emit_tunnel(&state, "closed", "");
        } else if let Some(tx) = stop_tx {
            let _ = tx.send(true);
            emit_tunnel(&state, "closed", "");
        }
    }
}

// ---------------------------------------------------------------------------
// C ABI
// ---------------------------------------------------------------------------

/// 启动（或重建）某个会话的隧道。`rules` 为 NUL 结尾 UTF-8，每行一条规则：
/// `{kind}{SEP}{local_host}{SEP}{listen_port}{SEP}{target_host}{SEP}{target_port}[{SEP}{name}]`
#[no_mangle]
pub extern "C" fn qcore_ssh_tunnel_start(session_id: u64, rules: *const c_char) -> i32 {
    if rules.is_null() {
        return -1;
    }
    let rules_str = unsafe { CStr::from_ptr(rules) }
        .to_string_lossy()
        .into_owned();
    let Some(ctx) = ssh::get_session(session_id) else {
        return -2;
    };
    ssh::runtime().spawn(async move {
        start_for_session(session_id, ctx, &rules_str).await;
    });
    0
}

/// 停止某个会话的全部隧道。
#[no_mangle]
pub extern "C" fn qcore_ssh_tunnel_stop(session_id: u64) -> i32 {
    ssh::runtime().spawn(async move {
        stop_session(session_id).await;
    });
    0
}
