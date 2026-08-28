//! 精简 SSH 会话核心。
//!
//! Phase 1：密码认证 SSH 连接 + shell 字节流双向传输。
//! Phase 2：集成 vt100，把 SSH 输出解析成结构化屏幕快照，经 C 回调上行。
//! Phase 3：改用 `channel.wait()` 读取数据（russh 0.49 标准方式，官方示例 /
//!          meatshell 均如此），写命令经 mpsc 通道送入主循环，避免 Handler::data
//!          回调与 channel 队列双消费导致的数据不一致。

use std::collections::HashMap;
use std::ffi::{c_char, c_void, CStr};
use std::sync::{Arc, LazyLock, Mutex, OnceLock};

use anyhow::Result;
use russh::client::{self, Handle, Handler, Msg};
use russh::{Channel, ChannelMsg, Disconnect};
use tokio::sync::mpsc::{self, UnboundedReceiver, UnboundedSender};
use unicode_width::UnicodeWidthChar;

// ---------------------------------------------------------------------------
// C ABI 事件类型
// ---------------------------------------------------------------------------
pub const EVT_CONNECTED: i32 = 1; // data = 空
pub const EVT_OUTPUT: i32 = 2; // data = 原始字节流（内部使用，一般不上行）
pub const EVT_ERROR: i32 = 3; // data = UTF-8 错误信息
pub const EVT_DISCONNECTED: i32 = 4; // data = 空
pub const EVT_SCREEN: i32 = 5; // data = 序列化屏幕快照（见 serialize_screen）
pub const EVT_MONITOR: i32 = 6; // data = 系统监控输出（MON_CMD 一个周期的原始文本）
pub const EVT_SFTP_LIST: i32 = 7; // data = UTF-8 JSON 目录列表
pub const EVT_SFTP_TEXT: i32 = 8; // data = UTF-8 文件文本内容
pub const EVT_SFTP_DONE: i32 = 9; // data = 空（SFTP 写操作完成）

/// 跨 FFI 的事件负载：Rust 分配，C++ 侧解析后必须调用 meat_free_event 释放。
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
pub extern "C" fn meat_set_event_callback(cb: EventCallback, user_data: *mut c_void) {
    *CALLBACK.lock().unwrap() = Some(CallbackSlot(cb, user_data));
}

/// 释放 Rust 侧分配的事件负载（C++ 的 TSFN callback 拷贝后调用）。
#[no_mangle]
pub extern "C" fn meat_free_event(ptr: *mut CEventData) {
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
// SSH Handler
// ---------------------------------------------------------------------------
//
// 注意：Phase 3 起，channel 数据不再走 Handler::data 回调，而是由主循环
// `channel.wait()` 读取（russh 0.49 的标准做法）。Handler 只保留
// check_server_key（信任密钥）与 auth_banner（认证阶段的横幅）。

pub struct SshHandler {
    session_id: u64,
    parser: Arc<Mutex<vt100::Parser>>,
}

#[async_trait::async_trait]
impl Handler for SshHandler {
    type Error = anyhow::Error;

    async fn check_server_key(&mut self, _server_public_key: &ssh_key::PublicKey) -> Result<bool> {
        // Phase 1 先跳过 known_hosts 校验，直接信任；后续接入 meatshell 的校验逻辑。
        Ok(true)
    }

    async fn auth_banner(&mut self, banner: &str, _session: &mut russh::client::Session) -> Result<()> {
        // 横幅属于终端输出，喂给 vt100 后上行屏幕快照。
        let screen = {
            let mut p = self.parser.lock().unwrap();
            p.process(banner.as_bytes());
            serialize_screen(&p)
        };
        dispatch(self.session_id, EVT_SCREEN, screen);
        Ok(())
    }
}

// ---------------------------------------------------------------------------
// 会话注册表
// ---------------------------------------------------------------------------

/// 主循环的写命令。
enum SessionCmd {
    Write(Vec<u8>),
    Resize(u32, u32),
}

pub struct SessionCtx {
    pub handle: Handle<SshHandler>,
    pub cmd_tx: UnboundedSender<SessionCmd>,
}

static SESSIONS: LazyLock<Mutex<HashMap<u64, Arc<SessionCtx>>>> =
    LazyLock::new(|| Mutex::new(HashMap::new()));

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

/// 获取会话上下文（供其他模块复用）。
pub fn get_session(session_id: u64) -> Option<Arc<SessionCtx>> {
    SESSIONS.lock().unwrap().get(&session_id).cloned()
}

/// 终端初始尺寸（24 行 80 列），连接后由 ArkTS resize 更新。
const INITIAL_ROWS: u16 = 24;
const INITIAL_COLS: u16 = 80;

/// 主循环：同时驱动「写命令」与「channel 数据读取」，把 shell 输出喂给 vt100，
/// 投递屏幕快照到 C 回调。这是 meatshell / russh 官方示例的标准结构。
async fn session_loop(
    session_id: u64,
    mut channel: Channel<Msg>,
    mut cmd_rx: UnboundedReceiver<SessionCmd>,
    parser: Arc<Mutex<vt100::Parser>>,
) {
    loop {
        tokio::select! {
            cmd = cmd_rx.recv() => {
                match cmd {
                    Some(SessionCmd::Write(bytes)) => {
                        eprintln!("[meatcore] write {} bytes", bytes.len());
                        if let Err(e) = channel.data(&bytes[..]).await {
                            eprintln!("[meatcore] write err: {e}");
                        }
                    }
                    Some(SessionCmd::Resize(cols, rows)) => {
                        parser.lock().unwrap().set_size(rows as u16, cols as u16);
                        let _ = channel.window_change(cols, rows, 0, 0).await;
                    }
                    None => {
                        // 命令通道关闭（会话被移除）
                        let _ = channel.eof().await;
                        break;
                    }
                }
            }
            msg = channel.wait() => {
                match msg {
                    Some(ChannelMsg::Data { data }) => {
                        eprintln!("[meatcore] data recv {} bytes", data.len());
                        let screen = {
                            let mut p = parser.lock().unwrap();
                            p.process(&data);
                            serialize_screen(&p)
                        };
                        dispatch(session_id, EVT_SCREEN, screen);
                    }
                    Some(ChannelMsg::ExitStatus { .. }) | None => {
                        // 远端关闭通道或进程退出 → 会话结束
                        dispatch(session_id, EVT_DISCONNECTED, Vec::new());
                        break;
                    }
                    _ => {}
                }
            }
        }
    }
    SESSIONS.lock().unwrap().remove(&session_id);
}

/// 把网格列换算成行文本的字符索引（宽字符占 2 列）。
/// 返回「字符个数」而非字节偏移，便于 ArkTS 用 substring/measureText 定位光标。
fn col_to_char_index(line: &str, target_col: u16) -> usize {
    let mut col: usize = 0;
    let mut count = 0usize;
    for ch in line.chars() {
        if col >= target_col as usize {
            return count;
        }
        col += UnicodeWidthChar::width(ch).unwrap_or(0);
        count += 1;
    }
    line.chars().count()
}

/// 序列化当前可见屏幕为字节流，供 ArkTS 解析渲染。
///
/// 格式（小端）：
/// ```
/// u32 rows, u32 cols, u32 cursor_row, u32 cursor_char_index, u8 is_alt
/// 然后 rows 行，每行：
///   u16 line_byte_len           // 本行所有段的总字节数（不含本字段）
///   u8  seg_count
///   seg × seg_count:
///     u16 fg_code   // 0=default, 1..=256 = 256 色索引+1, 257 = 24bit RGB(后跟3字节)
///     u16 bg_code   // 同上
///     u8  flags     // bit0 = bold
///     u16 text_len  // 段内 UTF-8 字节数
///     [3B RGB if fg_code==257] [3B RGB if bg_code==257]
///     text bytes
/// ```
/// `cursor_char_index` 是光标所在行文本内的字符索引（已换算宽字符）。
fn serialize_screen(parser: &vt100::Parser) -> Vec<u8> {
    let s = parser.screen();
    let (rows, cols) = s.size();
    let (cur_row_raw, cur_col) = s.cursor_position();
    let is_alt = s.alternate_screen();

    // 行文本（用于光标换算）
    let mut line_texts: Vec<String> = Vec::with_capacity(rows as usize);
    for r in 0..rows {
        let mut line = String::new();
        for c in 0..cols {
            if let Some(cell) = s.cell(r, c) {
                line.push_str(&cell.contents());
            }
        }
        line_texts.push(line);
    }

    // 防御：光标行可能短暂等于 rows（越界），clamp 避免索引 panic
    let cur_row = cur_row_raw.min(rows.saturating_sub(1));
    let cur_char = col_to_char_index(&line_texts[cur_row as usize], cur_col);

    // 颜色 → 编码：(code, Option<(r,g,b)>)，code 为 u16
    fn color_code(c: vt100::Color) -> (u16, Option<(u8, u8, u8)>) {
        match c {
            vt100::Color::Default => (0, None),
            vt100::Color::Idx(n) => (n as u16 + 1, None),
            vt100::Color::Rgb(r, g, b) => (257, Some((r, g, b))),
        }
    }

    // 单段：fg/bg 编码 + RGB + flags + 文本
    struct Seg {
        fg: u16,
        fg_rgb: Option<(u8, u8, u8)>,
        bg: u16,
        bg_rgb: Option<(u8, u8, u8)>,
        bold: u8,
        text: Vec<u8>,
    }

    let mut out = Vec::with_capacity(2048);
    out.extend_from_slice(&(rows as u32).to_le_bytes());
    out.extend_from_slice(&(cols as u32).to_le_bytes());
    out.extend_from_slice(&(cur_row as u32).to_le_bytes());
    out.extend_from_slice(&(cur_char as u32).to_le_bytes());
    out.push(if is_alt { 1 } else { 0 });

    for r in 0..rows {
        // 段式编码：合并连续「fg/bg/bold 相同」的字符
        let mut segs: Vec<Seg> = Vec::new();
        let mut pending: Option<Seg> = None;
        for c in 0..cols {
            let Some(cell) = s.cell(r, c) else { continue };
            let contents = cell.contents();
            if contents.is_empty() {
                continue;
            }
            let (fg, fg_rgb) = color_code(cell.fgcolor());
            let (bg, bg_rgb) = color_code(cell.bgcolor());
            let bold = if cell.bold() { 1u8 } else { 0u8 };
            match &mut pending {
                Some(p) if p.fg == fg && p.bg == bg && p.bold == bold => {
                    p.text.extend_from_slice(contents.as_bytes());
                }
                _ => {
                    if let Some(p) = pending.take() {
                        segs.push(p);
                    }
                    let mut text = Vec::with_capacity(contents.len());
                    text.extend_from_slice(contents.as_bytes());
                    pending = Some(Seg { fg, fg_rgb, bg, bg_rgb, bold, text });
                }
            }
        }
        if let Some(p) = pending.take() {
            segs.push(p);
        }

        // 计算本行总字节数：seg_count(1) + 每段头(7B: fg2,bg2,flags1,len2) + RGB 附加 + 文本
        let mut line_len: usize = 1;
        for seg in &segs {
            line_len += 7;
            if seg.fg == 257 {
                line_len += 3;
            }
            if seg.bg == 257 {
                line_len += 3;
            }
            line_len += seg.text.len();
        }
        out.extend_from_slice(&(line_len as u16).to_le_bytes());
        out.push(segs.len() as u8);
        for seg in &segs {
            out.extend_from_slice(&seg.fg.to_le_bytes());
            out.extend_from_slice(&seg.bg.to_le_bytes());
            out.push(seg.bold);
            out.extend_from_slice(&(seg.text.len() as u16).to_le_bytes());
            if seg.fg == 257 {
                let (r, g, b) = seg.fg_rgb.unwrap_or((255, 255, 255));
                out.push(r);
                out.push(g);
                out.push(b);
            }
            if seg.bg == 257 {
                let (r, g, b) = seg.bg_rgb.unwrap_or((0, 0, 0));
                out.push(r);
                out.push(g);
                out.push(b);
            }
            out.extend_from_slice(&seg.text);
        }
    }
    out
}

// ---------------------------------------------------------------------------
// C ABI：连接 / 输入 / 调整尺寸 / 断开
// ---------------------------------------------------------------------------

/// 发起 SSH 连接（异步，立即返回 0）。结果通过 EVT_CONNECTED / EVT_ERROR 上报。
#[no_mangle]
pub extern "C" fn meat_ssh_connect(
    session_id: u64,
    host: *const c_char,
    port: u16,
    user: *const c_char,
    password: *const c_char,
) -> i32 {
    let host = unsafe { CStr::from_ptr(host) }.to_string_lossy().into_owned();
    let user = unsafe { CStr::from_ptr(user) }.to_string_lossy().into_owned();
    let password = unsafe { CStr::from_ptr(password) }.to_string_lossy().into_owned();
    if host.is_empty() || user.is_empty() {
        return -1;
    }

    let parser = Arc::new(Mutex::new(vt100::Parser::new(
        INITIAL_ROWS,
        INITIAL_COLS,
        5000,
    )));
    let handler = SshHandler {
        session_id,
        parser: parser.clone(),
    };

    let rt = runtime();
    rt.spawn(async move {
        let config = client::Config::default();
        let config = Arc::new(config);
        let addr = format!("{host}:{port}");
        match client::connect(config, &addr, handler).await {
            Ok(mut handle) => {
                match handle
                    .authenticate_password(user.as_str(), password.as_str())
                    .await
                {
                    Ok(true) => {
                        match handle.channel_open_session().await {
                            Ok(channel) => {
                                let pty_ok = channel
                                    .request_pty(
                                        true,
                                        "xterm-256color",
                                        INITIAL_COLS as u32,
                                        INITIAL_ROWS as u32,
                                        0,
                                        0,
                                        &[],
                                    )
                                    .await
                                    .is_ok();
                                let shell_ok = channel.request_shell(true).await.is_ok();
                                if !pty_ok || !shell_ok {
                                    dispatch(session_id, EVT_ERROR, b"PTY/shell open failed".to_vec());
                                    return;
                                }
                                let (cmd_tx, cmd_rx) = mpsc::unbounded_channel::<SessionCmd>();
                                let ctx = Arc::new(SessionCtx {
                                    handle,
                                    cmd_tx,
                                });
                                SESSIONS.lock().unwrap().insert(session_id, ctx);
                                rt.spawn(session_loop(session_id, channel, cmd_rx, parser));
                                dispatch(session_id, EVT_CONNECTED, Vec::new());
                            }
                            Err(e) => {
                                dispatch(session_id, EVT_ERROR, format!("channel: {e}").into_bytes());
                            }
                        }
                    }
                    Ok(false) => {
                        dispatch(session_id, EVT_ERROR, b"authentication failed".to_vec());
                    }
                    Err(e) => {
                        dispatch(session_id, EVT_ERROR, format!("auth error: {e}").into_bytes());
                    }
                }
            }
            Err(e) => {
                dispatch(session_id, EVT_ERROR, format!("connect error: {e}").into_bytes());
            }
        }
    });

    0
}

/// 向会话写入终端输入字节。
#[no_mangle]
pub extern "C" fn meat_ssh_write(session_id: u64, data: *const u8, len: usize) -> i32 {
    if data.is_null() || len == 0 {
        return -1;
    }
    let bytes: Vec<u8> = unsafe { std::slice::from_raw_parts(data, len) }.to_vec();
    let Some(ctx) = SESSIONS.lock().unwrap().get(&session_id).cloned() else {
        return -2;
    };
    ctx.cmd_tx.send(SessionCmd::Write(bytes)).map(|_| 0).unwrap_or(-3)
}

/// 调整终端尺寸（PTY window change + vt100 resize）。
#[no_mangle]
pub extern "C" fn meat_ssh_resize(session_id: u64, cols: u32, rows: u32) -> i32 {
    let Some(ctx) = SESSIONS.lock().unwrap().get(&session_id).cloned() else {
        return -2;
    };
    ctx.cmd_tx
        .send(SessionCmd::Resize(cols, rows))
        .map(|_| 0)
        .unwrap_or(-3)
}

/// 断开会话。
#[no_mangle]
pub extern "C" fn meat_ssh_disconnect(session_id: u64) -> i32 {
    let rt = runtime();
    let Some(ctx) = SESSIONS.lock().unwrap().get(&session_id).cloned() else {
        return -2;
    };
    rt.spawn(async move {
        let _ = ctx
            .handle
            .disconnect(Disconnect::ByApplication, "client disconnect", "en")
            .await;
    });
    0
}

/// 会话总数（诊断用）。
#[no_mangle]
pub extern "C" fn meat_ssh_active_count() -> i32 {
    SESSIONS.lock().unwrap().len() as i32
}

// ---------------------------------------------------------------------------
// 系统监控：一次性 exec 采集（ArkTS 侧每 2s 轮询调用）
//
// 不用 while 无限循环：exec 无 PTY 时远程 stdout 是块缓冲（~4KB），
// 循环输出会被缓冲卡住不实时到达；一次性命令执行完退出时缓冲区自动 flush。
// 采集命令仿照 meatshell：用 awk 过滤只输出需要的行，数据量小（每轮 ~500B），
// 避免整文件输出（~4KB）带来的传输/解析不稳定。
// ---------------------------------------------------------------------------

/// 一次性监控命令：CPU + 内存 + 网络 + 磁盘（awk 过滤，输出精简）。
/// `__DF__` 标记之后的行是 df 的磁盘数据。
const MON_CMD_ONCE: &[u8] = b"PATH=/usr/bin:/bin:/usr/sbin:/sbin; export PATH; \
    awk '/^cpu /{print}' /proc/stat; \
    awk '/^MemTotal:/{print}' /proc/meminfo; \
    awk '/^MemFree:/{print}' /proc/meminfo; \
    awk '/^MemAvailable:/{print}' /proc/meminfo; \
    awk '/^Buffers:/{print}' /proc/meminfo; \
    awk '/^Cached:/{print}' /proc/meminfo; \
    awk '/^SwapTotal:/{print}' /proc/meminfo; \
    awk '/^SwapFree:/{print}' /proc/meminfo; \
    cat /proc/net/dev; \
    echo __DF__; \
    df -kP 2>/dev/null || df -k 2>/dev/null || df 2>/dev/null\n";

/// 采集一轮系统监控：打开临时 exec channel 执行 MON_CMD_ONCE，
/// 收集全部输出（命令退出时缓冲 flush），经 EVT_MONITOR 一次性上行。
#[no_mangle]
pub extern "C" fn meat_ssh_monitor_query(session_id: u64) -> i32 {
    let Some(ctx) = SESSIONS.lock().unwrap().get(&session_id).cloned() else {
        return -2;
    };
    let rt = runtime();
    rt.spawn(async move {
        // channel_open_session 是 &self，可共享 handle（russh 0.49）
        match ctx.handle.channel_open_session().await {
            Ok(mut mon_channel) => {
                if mon_channel.exec(true, MON_CMD_ONCE).await.is_err() {
                    return;
                }
                let mut buf: Vec<u8> = Vec::with_capacity(4096);
                while let Some(msg) = mon_channel.wait().await {
                    match msg {
                        ChannelMsg::Data { data } => buf.extend_from_slice(&data),
                        ChannelMsg::ExitStatus { .. } | ChannelMsg::Close | ChannelMsg::Eof => {
                            break;
                        }
                        _ => {}
                    }
                }
                if !buf.is_empty() {
                    dispatch(session_id, EVT_MONITOR, buf);
                }
            }
            Err(_) => {}
        }
    });
    0
}
