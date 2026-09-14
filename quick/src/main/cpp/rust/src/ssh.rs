//! 精简 SSH 会话核心。
//!
//! Phase 1：密码认证 SSH 连接 + shell 字节流双向传输。
//! Phase 2：集成 vt100，把 SSH 输出解析成结构化屏幕快照，经 C 回调上行。
//! Phase 3：改用 `channel.wait()` 读取数据（russh 0.49 标准方式，官方示例 /
//!          本项目均如此），写命令经 mpsc 通道送入主循环，避免 Handler::data
//!          回调与 channel 队列双消费导致的数据不一致。

use std::collections::HashMap;
use std::ffi::{c_char, c_void, CStr};
use std::sync::{Arc, LazyLock, Mutex, OnceLock};

use anyhow::Result;
use russh::client::{self, Handle, Handler, Msg};
use russh::{Channel, ChannelMsg, Disconnect};
use tokio::sync::mpsc::{self, UnboundedReceiver, UnboundedSender};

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
pub const EVT_CONNECTED: i32 = 1; // data = 空
pub const EVT_OUTPUT: i32 = 2; // data = 原始字节流（内部使用，一般不上行）
pub const EVT_ERROR: i32 = 3; // data = UTF-8 错误信息
pub const EVT_DISCONNECTED: i32 = 4; // data = 空
pub const EVT_SCREEN: i32 = 5; // data = 序列化屏幕快照（见 serialize_screen）
pub const EVT_MONITOR: i32 = 6; // data = 系统监控输出（MON_CMD 一个周期的原始文本）
pub const EVT_SFTP_LIST: i32 = 7; // data = UTF-8 JSON 目录列表
pub const EVT_SFTP_TEXT: i32 = 8; // data = UTF-8 文件文本内容
pub const EVT_SFTP_DONE: i32 = 9; // data = 空（SFTP 写操作完成）
pub const EVT_SFTP_FILE: i32 = 10; // data = 文件原始字节（SFTP 下载，流式分块）
pub const EVT_SFTP_DL_START: i32 = 11; // data = UTF-8 JSON {"name":"..","total":n}（下载开始）
pub const EVT_TERM_TEXT: i32 = 12; // data = UTF-8 全量终端文本（scrollback+屏，行 \n 分隔，供搜索）
pub const EVT_TERM_LINES: i32 = 13; // data = 新增历史行的段编码（每行 lineLen+segCount+段序列，带颜色），供本地回看
pub const EVT_SYSINFO: i32 = 14; // data = 一次性系统信息 KEY=VALUE 文本（SYS_CMD 输出）
pub const EVT_PROC: i32 = 15; // data = 进程列表文本（PROC_CMD 输出，__ME__ 用户名 + __PS__ ps 行）
pub const EVT_CWD: i32 = 16; // data = UTF-8 远端 cwd 路径（shell 集成 OSC 7，SFTP 面板跟随终端目录）
pub const EVT_PROBE: i32 = 18; // data = UTF-8 JSON {"host":"..","port":n,"ok":bool}（TCP 在线探测结果，逐条上报）
pub const EVT_TUNNEL: i32 = 19; // data = UTF-8 JSON 隧道状态（-L/-R/-D 启动/错误/关闭，逐条上报）
pub const EVT_MFA_PROMPT: i32 = 20; // data = UTF-8 JSON {"prompt":"..","echo":bool}（keyboard-interactive 的 MFA 提示，等待用户输入）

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
        // Phase 1 先跳过 known_hosts 校验，直接信任；后续接入完整的校验逻辑。
        Ok(true)
    }

    async fn auth_banner(&mut self, banner: &str, _session: &mut russh::client::Session) -> Result<()> {
        // 横幅属于终端输出，喂给 vt100 后上行屏幕快照。
        let screen = {
            let mut p = self.parser.lock().unwrap();
            p.process(banner.as_bytes());
            serialize_screen(&mut p)
        };
        dispatch(self.session_id, EVT_SCREEN, screen);
        Ok(())
    }

    async fn server_channel_open_forwarded_tcpip(
        &mut self,
        channel: Channel<Msg>,
        _connected_address: &str,
        connected_port: u32,
        _originator_address: &str,
        _originator_port: u32,
        _session: &mut russh::client::Session,
    ) -> Result<()> {
        // -R 远程转发：远端 SSH 服务端要求我们连接其目标地址。
        if crate::tunnel::handle_forwarded_tcpip(self.session_id, channel, connected_port).await {
            Ok(())
        } else {
            Err(anyhow::anyhow!(
                "no matching -R tunnel for port {connected_port}"
            ))
        }
    }
}

// ---------------------------------------------------------------------------
// 会话注册表
// ---------------------------------------------------------------------------

/// 主循环的写命令。
pub(crate) enum SessionCmd {
    Write(Vec<u8>),
    Resize(u32, u32),
    /// 辅助通道查询（monitor/sysinfo/proc）：必须由主循环 task 打开，
    /// 不能在 detached task 里 `channel_open_session()`——那会与主通道
    /// `channel.wait()` 的 poll 并发，让 russh/严格服务器（堡垒机）在主
    /// monitor 启动时关闭主 PTY。
    Query(QueryKind),
}

#[derive(Clone, Copy, Debug)]
pub(crate) enum QueryKind {
    Monitor,
    Sysinfo,
    Proc,
}

pub struct SessionCtx {
    /// handle 需要 &mut 才能发起 tcpip_forward（-R 远程转发），而会话被
    /// Arc 共享、handle 又不可 Clone，故用 tokio 互斥锁串行化全局请求。
    pub handle: tokio::sync::Mutex<Handle<SshHandler>>,
    pub(crate) cmd_tx: UnboundedSender<SessionCmd>,
    pub parser: Arc<Mutex<vt100::Parser>>,
}

static SESSIONS: LazyLock<Mutex<HashMap<u64, Arc<SessionCtx>>>> =
    LazyLock::new(|| Mutex::new(HashMap::new()));

/// keyboard-interactive 认证期间挂起的 MFA 应答通道：session_id → oneshot。
/// Rust 认证协程在发出 EVT_MFA_PROMPT 后阻塞在此等待；ArkTS 弹窗让用户输入，
/// 经 `qcore_ssh_mfa_response` / `qcore_ssh_mfa_cancel` 送回。
static MFA_WAITERS: LazyLock<Mutex<HashMap<u64, tokio::sync::oneshot::Sender<Option<String>>>>> =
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
/// Shell 类型探测命令：独立 exec 通道
/// 执行，输出含 __QUICKTERM_SHELL__:bash/zsh 才注入钩子。堡垒机/受限 shell/
/// 菜单式登录环境探测失败，跳过注入以免污染交互流程。
const PROMPT_SHELL_PROBE: &[u8] = b"if [ -n \"$BASH_VERSION\" ]; then printf '__QUICKTERM_SHELL__:bash\\n'; \
    elif [ -n \"$ZSH_VERSION\" ]; then printf '__QUICKTERM_SHELL__:zsh\\n'; \
    else printf '__QUICKTERM_SHELL__:other\\n'; fi";

/// 单次探测：exec 探测串并解析 shell 类型。返回 None = 通道/执行失败。
/// 必须 drain 到 Close（含服务器 CHANNEL_CLOSE）再返回，不能看到标记就 break：
/// 有些服务器激进复用 channel id，探测通道尚未拆除就打开下一个通道（交互 shell）
/// 会误拆主通道。
async fn probe_prompt_setup_once(handle: &Handle<SshHandler>) -> Option<bool> {
    let mut channel = handle.channel_open_session().await.ok()?;
    channel.exec(true, PROMPT_SHELL_PROBE).await.ok()?;
    let _ = channel.eof().await;
    let mut output: Vec<u8> = Vec::new();
    let mut supported: Option<bool> = None;
    while let Some(message) = channel.wait().await {
        match message {
            ChannelMsg::Data { data } | ChannelMsg::ExtendedData { data, .. } => {
                if supported.is_none() {
                    output.extend_from_slice(&data);
                    if find_subsequence(&output, b"__QUICKTERM_SHELL__:bash").is_some()
                        || find_subsequence(&output, b"__QUICKTERM_SHELL__:zsh").is_some()
                    {
                        supported = Some(true);
                    } else if find_subsequence(&output, b"__QUICKTERM_SHELL__:other").is_some()
                        || output.len() > 256
                    {
                        supported = Some(false);
                    }
                }
            }
            ChannelMsg::Close => break,
            _ => {}
        }
    }
    supported
}

/// 探测远端 shell 是否支持提示符钩子注入（bash/zsh）。
/// 单次 exec 通道 + 2 秒超时：正常服务器 exec 探测几百 ms 内返回 bash/zsh；
/// 堡垒机/受限 shell 会卡满超时。原来 4s + 重试会让堡垒机在连接阶段白等 8s
/// （登录慢的根因）。误判为 false 的代价只是失去 cwd 跟随（文件面板不自动
/// 切目录），不影响终端核心功能，故可安全收紧到单次 2s。
async fn remote_supports_prompt_setup(handle: &Handle<SshHandler>) -> bool {
    tokio::time::timeout(
        std::time::Duration::from_millis(2000),
        probe_prompt_setup_once(handle),
    )
    .await
    .ok()
    .flatten()
    .unwrap_or(false)
}

/// 非阻塞 flush 待写输入：只发送当前发送窗口允许的部分，剩余留待下次
/// （收到 WindowAdjusted 或用户继续输入时）再 flush。
///
/// `channel.data()` 在发送窗口耗尽时会阻塞等待远端窗口调整（WindowAdjusted）；
/// 若在主循环内直接 await 会卡死整个会话（读侧也一并停滞）。因此先查
/// `writable_packet_size` 只发窗口能容纳的量（<= min(max_packet, window)），
/// 保证本次 `data()` 绝不阻塞；窗口不足时缓存，窗口恢复后由 WindowAdjusted
/// 分支再次 flush。
async fn flush_write_backlog(session_id: u64, channel: &Channel<Msg>, backlog: &mut Vec<u8>) {
    if backlog.is_empty() {
        return;
    }
    let w = channel.writable_packet_size().await;
    if w == 0 {
        qcore_info(&format!(
            "[ssh:{}] write backlog {}b waiting (window 0)",
            session_id,
            backlog.len()
        ));
        return;
    }
    let n = w.min(backlog.len());
    let chunk: Vec<u8> = backlog.drain(..n).collect();
    qcore_info(&format!("[ssh:{}] flush {}b (window {})", session_id, n, w));
    if let Err(e) = channel.data(&chunk[..]).await {
        qcore_info(&format!("[ssh:{}] write err: {e}", session_id));
    }
}

/// 在主循环 task 内打开辅助通道执行一次采集（
/// 辅助通道必须在主循环 task 打开，不能在 detached task 里并发打开，
/// 否则严格服务器会在主 PTY 上关闭连接）。整体带 timeout 保护，避免
/// 堡垒机上通道打开/命令执行卡住时拖死主循环。
///
/// 返回 false = 通道打开失败/超时（服务器禁止多通道，如堡垒机
/// AdministrativelyProhibited，或负载高时超时）。调用方累计连续失败，
/// 达到阈值后停用该会话的辅助查询——堡垒机场景下重试永远失败，且每次
/// 尝试都在主循环内占用 1~2 秒，用户按键 write 会在命令队列里排队数秒
/// （表现为"输入命令 5 秒后才显示/回车没反应"）。
async fn run_auxiliary_query(session_id: u64, handle: &Handle<SshHandler>, kind: QueryKind) -> bool {
    // 超时统一收紧到 1.5s/2s：正常服务器 exec 采集（awk/ps/lspci）实测远快于
    // 500ms；堡垒机场景下 exec 被静默吞掉、Close 永不返回，超时就是"发现被吞"
    // 的延迟，越短则用户输入排队越短（"tab 补全卡住"根因）。秒级超时会让主循环
    // 每次查询白白占用 3~8 秒。
    let (cmd, evt, timeout_ms) = match kind {
        QueryKind::Monitor => (MON_CMD_ONCE, EVT_MONITOR, 1500u64),
        QueryKind::Proc => (PROC_CMD, EVT_PROC, 1500u64),
        QueryKind::Sysinfo => (SYS_CMD, EVT_SYSINFO, 2000u64),
    };
    let operation = async {
        let mut channel = handle.channel_open_session().await?;
        channel.exec(true, cmd).await?;
        let mut buf: Vec<u8> = Vec::with_capacity(8192);
        while let Some(msg) = channel.wait().await {
            match msg {
                ChannelMsg::Data { data } => buf.extend_from_slice(&data),
                // Eof 表示数据流结束（SSH 协议保证之后无 Data），可安全提前结束，
                // 不必死等 Close——正常服务器上能比 Close 更早收尾；堡垒机 exec
                // 被吞时两者都不来，纯靠外层 timeout 兜底。
                ChannelMsg::Eof | ChannelMsg::Close => break,
                _ => {}
            }
        }
        Ok::<Vec<u8>, anyhow::Error>(buf)
    };
    match tokio::time::timeout(std::time::Duration::from_millis(timeout_ms), operation).await {
        Ok(Ok(buf)) => {
            if !buf.is_empty() {
                dispatch(session_id, evt, buf);
                true
            } else {
                // 空输出 = 命令未真正执行（堡垒机菜单 shell 不执行 exec 命令时
                // 通道能开但无数据）。若仍返回 true，aux_fail 会被清零、熔断永不
                // 生效，监控查询每次都在主循环内白白占用整个超时窗口，用户输入
                // 持续排队（"tab 补全卡住"的直接根因）。视为失败以触发熔断。
                qcore_info(&format!("[ssh:{session_id}] query {kind:?} empty"));
                false
            }
        }
        Ok(Err(e)) => {
            qcore_info(&format!("[ssh:{session_id}] query {kind:?} err: {e}"));
            false
        }
        Err(_) => {
            qcore_info(&format!("[ssh:{session_id}] query {kind:?} timeout"));
            false
        }
    }
}

/// Shell 集成注入串：
/// bash 用 PROMPT_COMMAND 前插、zsh 用 precmd 钩子，每次提示符前输出
/// OSC 7（file://HOST$PWD）回传 cwd。外壳让 fish 短路不执行；ready 标记
/// （PROMPT_SETUP_DONE）先于首次 __ms7 输出，客户端据此丢弃注入回显，
/// 随后立即收到一次初始 cwd。前导空格配合 HISTCONTROL=ignorespace 不进历史。
const PROMPT_SETUP: &str = " test -z \"$FISH_VERSION\" && eval '__ms7(){ printf \"\\033]7;file://%s%s\\007\" \"$HOSTNAME\" \"$PWD\"; }; if [ -n \"$ZSH_VERSION\" ]; then autoload -Uz add-zsh-hook 2>/dev/null; add-zsh-hook precmd __ms7; else PROMPT_COMMAND=\"__ms7${PROMPT_COMMAND:+;$PROMPT_COMMAND}\"; fi; printf \"\\033]699;ready\\007\"; __ms7'\r";

/// 注入回显抑制的结束标记（钩子执行完时由 shell 输出）。
const PROMPT_SETUP_DONE: &[u8] = b"\x1b]699;ready\x07";

/// 投递屏幕快照到 C 回调。这是 russh 官方示例的标准结构。
async fn session_loop(
    session_id: u64,
    mut channel: Channel<Msg>,
    mut cmd_rx: UnboundedReceiver<SessionCmd>,
    parser: Arc<Mutex<vt100::Parser>>,
    inject_hook: bool,
) {
    // ── shell 集成状态（cwd 跟随）──────────────────────────────────────────
    let mut to_inject = inject_hook; // 首个非空输出块后注入钩子（探测通过才注入）
    // 注入回显抑制：
    // 注入后、完成标记（OSC 699 ready，由执行的钩子输出）到达前的输出缓冲不显示
    //（该阶段只会是注入串回显，MOTD 已随首块上屏）；标记前整段丢弃、标记后放行。
    // 缓冲上限 64KB（保留尾部 64 字节防标记跨块），ready 丢失时兜底恢复直通
    let mut suppress_echo = false;
    let mut echo_buf: Vec<u8> = Vec::new();
    // 抑制兜底：堡垒机菜单式受限 shell 不执行注入钩子，ready 永不到达。
    // 用户开始敲键即解除抑制；超时（3s）在数据到达时惰性检查（无 timer 开销）。
    // ready 由 shell 在注入后毫秒级输出，3s 已非常宽裕；兜底过长会让堡垒机
    // 会话的开屏输出被多吞数秒（表现为"屏幕长时间无反应"）。
    let mut suppress_deadline = std::time::Instant::now();
    // 辅助查询熔断：首次失败（AdministrativelyProhibited/超时/空输出）即停用
    // 该会话的 monitor/proc/sysinfo 查询。堡垒机只允许单一会话通道，重试永远
    // 失败；每次尝试都在主循环内阻塞整个超时窗口，用户按键的 Write 在 cmd_rx
    // 里排队——"tab 补全卡住"的直接根因。改为 1 次即熔断，堡垒机最多卡一次
    // 就永久流畅；成功即清零，正常服务器 exec 采集几乎不失败，误熔断只影响
    // 监控面板刷新、不影响终端输入输出。
    let mut aux_fail: u32 = 0;
    let mut aux_disabled = false;
    // ── 预测回显（高延迟链路跟手，mosh/Termius 同类方案）─────────────────
    // 可打印字符输入立即本地渲染，不等服务器回显（堡垒机两级代理下单次
    // 回显 1.5s+，直打体验极差）。服务器回显到达后逐字节校验：
    //   匹配 → 吞掉（预测已渲染，依赖 TCP 保序：回显顺序=输入顺序）
    //   分歧 → 回滚到预测前快照，真实数据正常处理
    // 服务器不回显的场景（密码框）由 pred_deadline 超时回滚兜底。
    // 纯可打印字符不会改变 vte 状态机（ground 态），快照恢复安全。
    // 局限：预测渲染不产生 EVT_TERM_LINES（历史行），仅在预测恰好跨行
    // 滚动时本地回看可能缺行；回滚后屏幕以真实数据为准。
    let mut pred_buf: Vec<u8> = Vec::new();
    let mut pred_snapshot: Option<vt100::Screen> = None;
    let mut pred_deadline = std::time::Instant::now();
    // EVT_SCREEN 节流：刷屏上限 60fps（16ms/帧）——ArkTS 端 parse+draw 实测
    // 全场景 <2ms/帧，20fps 会放大输出滚动的跳帧感；用户输入（Write）时总是补发最新屏
    let mut last_screen_at = std::time::Instant::now() - std::time::Duration::from_secs(1);
    let mut screen_dirty = false;
    let mut dirty_deadline = tokio::time::Instant::now(); // 节流跳过帧的补发时间
    let mut pending: Option<Vec<u8>> = None; // 跨块的 OSC 7 序列前缀
    let mut last_cwd = String::new(); // 同路径重复报告不上行（去重）
    // 窗口满时缓存的待写输入（非阻塞写：见 flush_write_backlog）
    let mut write_backlog: Vec<u8> = Vec::new();
    loop {
        tokio::select! {
            _ = tokio::time::sleep_until(dirty_deadline), if screen_dirty => {
                // 节流跳过的帧：16ms 后补发（保证输出静止时最终画面一致）
                let screen = serialize_screen(&mut parser.lock().unwrap());
                dispatch(session_id, EVT_SCREEN, screen);
                last_screen_at = std::time::Instant::now();
                screen_dirty = false;
            }
            cmd = cmd_rx.recv() => {
                match cmd {
                    Some(SessionCmd::Write(bytes)) => {
                        // 用户输入 → 回到实时屏（退出回看）
                        parser.lock().unwrap().set_scrollback(0);
                        // 抑制期收到用户输入：shell 处于可交互状态（如堡垒机菜单/跳转后），
                        // 立即解除抑制恢复直通，否则命令回显被吞、表现为"无法输入"
                        if suppress_echo {
                            suppress_echo = false;
                            echo_buf.clear();
                            qcore_info(&format!("[ssh:{}] suppress off by input", session_id));
                        }
                        qcore_info(&format!("[ssh:{}] write {}b", session_id, bytes.len()));
                        // 预测回显：单次 ≤16 字节且全为可打印 ASCII 时立即本地渲染。
                        // 控制/转义键（Enter/Tab/Ctrl 等）行为依赖服务器状态，不预测；
                        // 抑制期（注入回显阶段）也不预测，避免与抑制逻辑相互干扰。
                        let predictable = !suppress_echo
                            && bytes.len() <= 16
                            && bytes.iter().all(|&b| (0x20..=0x7e).contains(&b));
                        if predictable {
                            // 快照取"最早一笔未确认预测"之前的状态（回滚粒度为整串）
                            if pred_buf.is_empty() {
                                pred_snapshot = Some(parser.lock().unwrap().screen_snapshot());
                            }
                            pred_buf.extend_from_slice(&bytes);
                            pred_deadline = std::time::Instant::now()
                                + std::time::Duration::from_millis(3000);
                            {
                                let mut p = parser.lock().unwrap();
                                p.process(&bytes);
                                dispatch(session_id, EVT_SCREEN, serialize_screen(&mut p));
                            }
                        }
                        // 非阻塞写：缓存输入并只 flush 窗口允许的部分，
                        // 绝不阻塞主循环（堡垒机跳转后不读输入时发送窗口会耗尽）
                        write_backlog.extend_from_slice(&bytes);
                        flush_write_backlog(session_id, &channel, &mut write_backlog).await;
                        // 用户输入时若有被节流跳过的屏幕帧，立即补发最新屏
                        if screen_dirty {
                            let screen = serialize_screen(&mut parser.lock().unwrap());
                            dispatch(session_id, EVT_SCREEN, screen);
                            last_screen_at = std::time::Instant::now();
                            screen_dirty = false;
                        }
                    }
                    Some(SessionCmd::Resize(cols, rows)) => {
                        qcore_info(&format!(
                            "[ssh:{}] resize req {}x{} (pty rows x cols)",
                            session_id, rows, cols
                        ));
                        {
                            let mut p = parser.lock().unwrap();
                            let (old_rows, _) = p.screen().size();
                            let new_rows = rows as u16;
                            if new_rows < old_rows {
                                // 行数缩小（如展开文件模块）：以光标行为锚上滚——
                                // 只滚「保证光标行仍在新屏内」的最小量，把被截断风险
                                // 的顶部旧行滚入 scrollback。vt100 set_size 会直接
                                // 截断底部行；若按 (old-new) 全量上滚，会把折叠扩容
                                // 期间补在网格底部的空行一起保留，表现为大段空白。
                                let (cur_row, _) = p.screen().cursor_position();
                                let k = (i32::from(cur_row) + 1 - i32::from(new_rows)).max(0)
                                    as u16;
                                let k = k.min(old_rows - new_rows);
                                if k > 0 {
                                    p.screen_mut().scroll_up(k);
                                }
                            }
                            p.set_size(new_rows, cols as u16);
                        }
                        match channel.window_change(cols, rows, 0, 0).await {
                            Ok(_) => {
                                qcore_info(&format!("[ssh:{}] window_change ok", session_id));
                            }
                            Err(e) => {
                                qcore_info(&format!(
                                    "[ssh:{}] window_change err: {}",
                                    session_id, e
                                ));
                            }
                        }
                    }
                    Some(SessionCmd::Query(kind)) => {
                        // 辅助通道查询必须在主循环 task 内打开：
                        // detached task 并发打开辅助通道会让严格服务器（堡垒机）
                        // 在主 monitor/proc 启动时关闭主 PTY，表现为跳转后卡死。
                        if aux_disabled {
                            // 已熔断：服务器禁止多通道（堡垒机），重试只会反复
                            // 阻塞主循环、拖延用户输入。直接丢弃查询。
                            continue;
                        }
                        if let Some(ctx) = get_session(session_id) {
                            let guard = ctx.handle.lock().await;
                            if run_auxiliary_query(session_id, &guard, kind).await {
                                aux_fail = 0;
                            } else {
                                aux_fail += 1;
                                if aux_fail >= 1 {
                                    aux_disabled = true;
                                    qcore_info(&format!(
                                        "[ssh:{session_id}] aux queries disabled: server rejects extra channels ({} failure)",
                                        aux_fail
                                    ));
                                }
                            }
                        }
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
                        qcore_info(&format!(
                            "[ssh:{}] data {}b suppress={}",
                            session_id,
                            data.len(),
                            suppress_echo
                        ));
                        let mut data = data.to_vec();
                        // ── 预测回显校验（在一切渲染之前）────────────────────
                        if !pred_buf.is_empty() {
                            // 超时：服务器长时间不回显（密码框等），回滚预测显示
                            if std::time::Instant::now() >= pred_deadline {
                                if let Some(snap) = pred_snapshot.take() {
                                    let screen = {
                                        let mut p = parser.lock().unwrap();
                                        p.restore_screen(snap);
                                        serialize_screen(&mut p)
                                    };
                                    dispatch(session_id, EVT_SCREEN, screen);
                                }
                                pred_buf.clear();
                                qcore_info(&format!(
                                    "[ssh:{}] predict rollback (no echo in 3s)",
                                    session_id
                                ));
                            } else {
                                let k = data
                                    .iter()
                                    .zip(pred_buf.iter())
                                    .take_while(|(a, b)| a == b)
                                    .count();
                                if k > 0 {
                                    data.drain(..k);
                                    pred_buf.drain(..k);
                                }
                                // drain 后双方剩余：pred 空=预测全部确认；data 空=本块
                                // 全是已预测回显（等下一块）；双非空=k 处分歧→回滚
                                if pred_buf.is_empty() {
                                    pred_snapshot = None;
                                } else if data.is_empty() {
                                    qcore_info(&format!(
                                        "[ssh:{}] predict echo absorbed {k}b",
                                        session_id
                                    ));
                                    continue;
                                } else {
                                    if let Some(snap) = pred_snapshot.take() {
                                        parser.lock().unwrap().restore_screen(snap);
                                    }
                                    pred_buf.clear();
                                    qcore_info(&format!(
                                        "[ssh:{}] predict rollback (mismatch at {k})",
                                        session_id
                                    ));
                                }
                            }
                        }
                        // 抑制超时惰性检查：堡垒机菜单 shell 等钩子未执行、ready 永不到达时，
                        // 数据/输入到达即解除（无 timer 常驻开销）
                        if suppress_echo && std::time::Instant::now() >= suppress_deadline {
                            suppress_echo = false;
                            echo_buf.clear();
                            qcore_info(&format!("[ssh:{}] suppress off by timeout", session_id));
                        }
                        // 首屏输出先正常上屏，
                        // 本块处理完后再注入钩子并进入回显抑制
                        let inject_now = to_inject;
                        to_inject = false;
                        // 注入回显抑制：
                        // 完成标记（OSC 699 ready）到达前缓冲不显示——该阶段只会是注入串回显；
                        // 标记到达后：标记前整段丢弃（回显），标记后放行（可能含首个 OSC 7）
                        if !inject_now && suppress_echo {
                            echo_buf.extend_from_slice(&data);
                            if let Some(pos) = find_subsequence(&echo_buf, PROMPT_SETUP_DONE) {
                                let tail = echo_buf[pos + PROMPT_SETUP_DONE.len()..].to_vec();
                                suppress_echo = false;
                                echo_buf.clear();
                                data = tail;
                                qcore_info(&format!("[ssh:{}] suppress off by ready, tail {}b", session_id, data.len()));
                            } else {
                                // 缓冲上限：超限说明钩子未执行（标记不会再来），清空并解除抑制
                                if echo_buf.len() > 65536 {
                                    suppress_echo = false;
                                    echo_buf.clear();
                                    qcore_info(&format!("[ssh:{}] suppress off by 64k", session_id));
                                }
                                continue;
                            }
                        }
                        // 拼接上一块遗留的 OSC 7 序列前缀（跨块序列还原）
                        if let Some(p) = pending.take() {
                            let mut merged = p;
                            merged.extend_from_slice(&data);
                            data = merged;
                        }
                        // 提取全部 OSC 7（cwd 上行，去重）并从显示流中剥离
                        loop {
                            match find_osc7(&data) {
                                Some((cwd, s, e)) => {
                                    data.drain(s..e);
                                    if cwd.starts_with('/') && cwd != last_cwd {
                                        last_cwd = cwd.clone();
                                        dispatch(session_id, EVT_CWD, cwd.into_bytes());
                                    }
                                }
                                None => break,
                            }
                        }
                        // 尾部不完整的 OSC 7 起始前缀留待下一块拼接
                        if let Some(pos) = incomplete_osc7_start(&data) {
                            let tail = data.split_off(pos);
                            if tail.len() <= 16 {
                                pending = Some(tail);
                            }
                        }
                        if data.is_empty() {
                            continue;
                        }
                        let (screen_opt, new_lines) = {
                            let mut p = parser.lock().unwrap();
                            // 输出前后「历史总行数」差 = 本次滚入历史的行数（供本地回看）。
                            // screen().scrollback() 返回「视口 offset」而非总行数（实时屏恒为 0），
                            // 必须用 set_scrollback(MAX) 测量总行数，否则 n 恒为 0、历史永远不入缓冲。
                            let h1 = scrollback_total(&mut p);
                            p.process(&data);
                            let h2 = scrollback_total(&mut p);
                            let n = h2.saturating_sub(h1);
                            let new_lines = if n > 0 {
                                // 单次新增过多时只保留最新 500 行并插入省略标记
                                // （段编码，携带颜色，供本地回看彩色渲染）
                                let keep = n.min(500);
                                let skip = n - keep;
                                let mut v: Vec<u8> = Vec::new();
                                if skip > 0 {
                                    encode_plain_row(&mut v, &format!("... [{} lines omitted] ...", skip));
                                }
                                v.extend_from_slice(&serialize_seg_lines(&mut p, h2, h1 + skip, keep));
                                v
                            } else {
                                Vec::new()
                            };
                            // EVT_SCREEN 节流（60fps）：刷屏时屏幕帧序列化/解析开销实测
                            // 极低（ArkTS parse+draw <2ms/帧），超频时跳过本帧（历史行照发）；
                            // 用户输入时补发最新屏
                            if last_screen_at.elapsed() >= std::time::Duration::from_millis(16) {
                                last_screen_at = std::time::Instant::now();
                                screen_dirty = false;
                                (Some(serialize_screen(&mut p)), new_lines)
                            } else {
                                screen_dirty = true;
                                dirty_deadline = tokio::time::Instant::from_std(
                                    std::time::Instant::now()
                                        + std::time::Duration::from_millis(16),
                                );
                                (None, new_lines)
                            }
                        };
                        if !new_lines.is_empty() {
                            dispatch(session_id, EVT_TERM_LINES, new_lines);
                        }
                        if let Some(screen) = screen_opt {
                            dispatch(session_id, EVT_SCREEN, screen);
                        }
                        // 首屏已上屏，现在注入 shell 集成钩子（cwd 跟随）并进入回显抑制
                        if inject_now {
                            suppress_echo = true;
                            echo_buf.clear();
                            suppress_deadline = std::time::Instant::now()
                                + std::time::Duration::from_millis(3000);
                            qcore_info(&format!("[ssh:{}] inject -> suppress on", session_id));
                            let _ = channel.data(PROMPT_SETUP.as_bytes()).await;
                        }
                    }
                    Some(ChannelMsg::WindowAdjusted { new_size }) => {
                        // 远端补充发送窗口 → flush 因窗口满而缓存的输入
                        qcore_info(&format!("[ssh:{}] window adjusted {new_size}", session_id));
                        flush_write_backlog(session_id, &channel, &mut write_backlog).await;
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
    // 断开后清理该会话的全部隧道（-L/-D 关监听、-R cancel_tcpip_forward）。
    // 必须在 SESSIONS.remove 之前：cancel 需要 ctx.handle 仍可获取。
    crate::tunnel::stop_session(session_id).await;
    SESSIONS.lock().unwrap().remove(&session_id);
}

/// 在字节流中查找子序列起始偏移。
fn find_subsequence(haystack: &[u8], needle: &[u8]) -> Option<usize> {
    if needle.is_empty() || haystack.len() < needle.len() {
        return None;
    }
    haystack.windows(needle.len()).position(|w| w == needle)
}

/// 查找完整的 OSC 7 序列（ESC ] 7 ; payload BEL / ST），
/// 返回 (cwd 路径, 序列起始, 序列结束排除)。payload 形如 file://HOST/PATH。
fn find_osc7(data: &[u8]) -> Option<(String, usize, usize)> {
    let start = find_subsequence(data, b"\x1b]7;")?;
    let rest = &data[start + 4..];
    let bel = rest.iter().position(|&b| b == 0x07);
    let st = find_subsequence(rest, b"\x1b\\");
    let (payload_len, term_len) = match (bel, st) {
        (Some(e), Some(s)) => {
            if e <= s {
                (e, 1)
            } else {
                (s, 2)
            }
        }
        (Some(e), None) => (e, 1),
        (None, Some(s)) => (s, 2),
        (None, None) => return None,
    };
    let payload = &rest[..payload_len];
    // file://HOSTNAME/PATH → 取 PATH（file:// 后第一个 '/' 起）
    let cwd = if payload.starts_with(b"file://") {
        let after = &payload[7..];
        match after.iter().position(|&b| b == b'/') {
            Some(i) => String::from_utf8_lossy(&after[i..]).to_string(),
            None => String::new(),
        }
    } else {
        String::from_utf8_lossy(payload).to_string()
    };
    Some((cwd, start, start + 4 + payload_len + term_len))
}

/// 检查块尾部是否为不完整的 OSC 7 起始序列（"\x1b]7;" 的任意前缀），
/// 返回切分点（该前缀留到下一块拼接还原，防止跨块序列丢失）。
fn incomplete_osc7_start(data: &[u8]) -> Option<usize> {
    let n = data.len();
    if n == 0 {
        return None;
    }
    let from = n.saturating_sub(4);
    for i in from..n {
        if b"\x1b]7;".starts_with(&data[i..]) {
            return Some(i);
        }
    }
    None
}

/// 序列化当前可见屏幕为字节流，供 ArkTS 解析渲染。
///
/// 调用前先用 `parser.set_scrollback(offset)` 设定视口（0=实时屏，
/// N=回看 N 行历史）；新输出到达时 vt100 自动保持视口锚点。
///
/// 格式（小端）：
/// ```
/// u32 rows, u32 cols, u32 cursor_row, u32 cursor_col, u8 is_alt,
/// u32 scroll_max, u32 view_offset
/// 然后 rows 行，每行：
///   u16 line_byte_len           // 本行所有段的总字节数（不含本字段）
///   u8  seg_count
///   seg × seg_count:
///     u16 fg_code   // 0=default, 1..=256 = 256 色索引+1, 257 = 24bit RGB(后跟3字节)
///     u16 bg_code   // 同上
///     u8  flags     // bit0 = bold, bit1 = inverse
///     u16 col       // 段起始网格列
///     u16 cells     // 段占用的网格列数（空白 cell 按 1 列计入）
///     u16 text_len  // 段内 UTF-8 字节数
///     [3B RGB if fg_code==257] [3B RGB if bg_code==257]
///     text bytes
/// ```
/// `cursor_col` 是光标的网格列；UI 按 col × cell 宽绝对定位所有段与光标
/// （与后端的 (row, col) × cell 布局一致，CJK 宽字符不错位）。
/// 回看中（view_offset > 0）cursor_row = u32::MAX，UI 隐藏实时光标。
/// 测量当前实际保留的历史总行数（实时屏上方所有 scrollback 行）。
/// screen().scrollback() 返回「视口 offset」而非总行数，必须 set_scrollback(MAX) 后测量。
fn scrollback_total(parser: &mut vt100::Parser) -> usize {
    let cur = parser.screen().scrollback();
    parser.set_scrollback(usize::MAX);
    let total = parser.screen().scrollback();
    parser.set_scrollback(cur);
    total
}

// 颜色 → 编码：(code, Option<(r,g,b)>)，code 为 u16
fn color_code(c: vt100::Color) -> (u16, Option<(u8, u8, u8)>) {
    match c {
        vt100::Color::Default => (0, None),
        vt100::Color::Idx(n) => (n as u16 + 1, None),
        vt100::Color::Rgb(r, g, b) => (257, Some((r, g, b))),
    }
}

// 单段：fg/bg 编码 + RGB + flags + 起始列 + 占列数 + 文本
// flags: bit0=bold bit1=inverse（反显由 UI 交换 fg/bg 渲染）
struct Seg {
    fg: u16,
    fg_rgb: Option<(u8, u8, u8)>,
    bg: u16,
    bg_rgb: Option<(u8, u8, u8)>,
    flags: u8,
    col: u16,
    cells: u16,
    text: Vec<u8>,
}

// 编码视口第 r 行（含 lineLen 头 + segCount + 段序列），与 serialize_screen 的行编码一致。
// 空白 cell 一律按 " " 归并（保留 bg/inverse），保证 htop/btop 彩色面板背景完整铺满。
fn encode_row(out: &mut Vec<u8>, s: &vt100::Screen, r: u16, cols: u16) {
    let mut segs: Vec<Seg> = Vec::new();
    let mut pending: Option<Seg> = None;
    for c in 0..cols {
        let (contents, fg, fg_rgb, bg, bg_rgb, flags) = match s.cell(r, c) {
            Some(cell) => {
                let raw = cell.contents();
                let (fg, fg_rgb) = color_code(cell.fgcolor());
                let (bg, bg_rgb) = color_code(cell.bgcolor());
                let mut flags = if cell.bold() { 1u8 } else { 0u8 };
                if cell.inverse() {
                    flags |= 2;
                }
                let text = if raw.is_empty() { " ".to_string() } else { raw };
                (text, fg, fg_rgb, bg, bg_rgb, flags)
            }
            None => (" ".to_string(), 0, None, 0, None, 0u8),
        };
        match &mut pending {
            Some(p) if p.fg == fg && p.bg == bg && p.flags == flags => {
                p.text.extend_from_slice(contents.as_bytes());
                p.cells += 1;
            }
            _ => {
                if let Some(p) = pending.take() {
                    segs.push(p);
                }
                let mut text = Vec::with_capacity(contents.len());
                text.extend_from_slice(contents.as_bytes());
                pending = Some(Seg {
                    fg,
                    fg_rgb,
                    bg,
                    bg_rgb,
                    flags,
                    col: c,
                    cells: 1,
                    text,
                });
            }
        }
    }
    if let Some(p) = pending.take() {
        segs.push(p);
    }

    // 行总字节：seg_count(1) + 每段头(11B) + RGB 附加 + 文本
    let mut line_len: usize = 1;
    for seg in &segs {
        line_len += 11;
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
        out.push(seg.flags);
        out.extend_from_slice(&seg.col.to_le_bytes());
        out.extend_from_slice(&seg.cells.to_le_bytes());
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

// 编码一行纯文本（省略标记等无颜色行）：单段默认色。
fn encode_plain_row(out: &mut Vec<u8>, text: &str) {
    let bytes = text.as_bytes();
    let line_len: usize = 1 + 11 + bytes.len();
    out.extend_from_slice(&(line_len as u16).to_le_bytes());
    out.push(1u8);
    out.extend_from_slice(&0u16.to_le_bytes()); // fg=默认
    out.extend_from_slice(&0u16.to_le_bytes()); // bg=默认
    out.push(0u8); // flags
    out.extend_from_slice(&0u16.to_le_bytes()); // col
    out.extend_from_slice(&(bytes.len() as u16).to_le_bytes()); // cells
    out.extend_from_slice(&(bytes.len() as u16).to_le_bytes()); // text len
    out.extend_from_slice(bytes);
}

// 提取全局行 [start, start+n) 的段编码（返回顺序 = 全局行序，最老在前）。
// scroll_max = 历史总行数；全局行 gi 通过视口 back = scroll_max - gi 时位于视口第 0 行取回。
// 读完把视口归位到实时屏（scrollback = 0）。
fn serialize_seg_lines(
    parser: &mut vt100::Parser,
    scroll_max: usize,
    start: usize,
    n: usize,
) -> Vec<u8> {
    let mut out = Vec::with_capacity(n * 64);
    let cols = parser.screen().size().1;
    for i in 0..n {
        let gi = start + i;
        parser.set_scrollback(scroll_max - gi);
        let s = parser.screen();
        encode_row(&mut out, &s, 0, cols);
    }
    parser.set_scrollback(0);
    out
}

fn serialize_screen(parser: &mut vt100::Parser) -> Vec<u8> {
    let view_offset = parser.screen().scrollback();
    // 测量实际保留的历史行数：set_scrollback 会 clamp，测完恢复视口
    parser.set_scrollback(usize::MAX);
    let scroll_max = parser.screen().scrollback() as u32;
    parser.set_scrollback(view_offset);

    let s = parser.screen();
    let (rows, cols) = s.size();
    let (cur_row_raw, cur_col) = s.cursor_position();
    let is_alt = s.alternate_screen();

    let cur_row: u32 = if view_offset > 0 {
        u32::MAX
    } else {
        cur_row_raw.min(rows.saturating_sub(1)) as u32
    };

    let mut out = Vec::with_capacity(2048);
    out.extend_from_slice(&(rows as u32).to_le_bytes());
    out.extend_from_slice(&(cols as u32).to_le_bytes());
    out.extend_from_slice(&cur_row.to_le_bytes());
    out.extend_from_slice(&(cur_col as u32).to_le_bytes());
    out.push(if is_alt { 1 } else { 0 });
    out.extend_from_slice(&scroll_max.to_le_bytes());
    out.extend_from_slice(&(view_offset as u32).to_le_bytes());

    for r in 0..rows {
        // 段式编码：合并连续「fg/bg/flags 相同」的单元格
        let mut segs: Vec<Seg> = Vec::new();
        let mut pending: Option<Seg> = None;
        for c in 0..cols {
            let (contents, fg, fg_rgb, bg, bg_rgb, flags) = match s.cell(r, c) {
                Some(cell) => {
                    let raw = cell.contents();
                    let (fg, fg_rgb) = color_code(cell.fgcolor());
                    let (bg, bg_rgb) = color_code(cell.bgcolor());
                    let mut flags = if cell.bold() { 1u8 } else { 0u8 };
                    if cell.inverse() {
                        flags |= 2;
                    }
                    let text = if raw.is_empty() { " ".to_string() } else { raw };
                    (text, fg, fg_rgb, bg, bg_rgb, flags)
                }
                None => (" ".to_string(), 0, None, 0, None, 0u8),
            };
            match &mut pending {
                Some(p) if p.fg == fg && p.bg == bg && p.flags == flags => {
                    p.text.extend_from_slice(contents.as_bytes());
                    p.cells += 1;
                }
                _ => {
                    if let Some(p) = pending.take() {
                        segs.push(p);
                    }
                    let mut text = Vec::with_capacity(contents.len());
                    text.extend_from_slice(contents.as_bytes());
                    pending = Some(Seg {
                        fg,
                        fg_rgb,
                        bg,
                        bg_rgb,
                        flags,
                        col: c,
                        cells: 1,
                        text,
                    });
                }
            }
        }
        if let Some(p) = pending.take() {
            segs.push(p);
        }

        // 计算本行总字节数：seg_count(1) + 每段头(11B: fg2,bg2,flags1,col2,cells2,len2) + RGB 附加 + 文本
        let mut line_len: usize = 1;
        for seg in &segs {
            line_len += 11;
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
            out.push(seg.flags);
            out.extend_from_slice(&seg.col.to_le_bytes());
            out.extend_from_slice(&seg.cells.to_le_bytes());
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

/// 为私钥统一配置签名算法：RSA 必须显式 SHA-2，
/// 其余密钥类型自带算法，无需覆盖。
fn with_hash_alg(
    key: russh_keys::PrivateKey,
) -> Result<russh_keys::key::PrivateKeyWithHashAlg, russh_keys::Error> {
    let hash = key.algorithm().is_rsa().then_some(russh_keys::HashAlg::Sha256);
    russh_keys::key::PrivateKeyWithHashAlg::new(Arc::new(key), hash)
}

/// 发起 SSH 连接（异步，立即返回 0）。结果通过 EVT_CONNECTED / EVT_ERROR 上报。
/// `auth_method`：显式认证方式 "password" | "key" | "keyboard-interactive"；
/// 空字符串时按旧规则回退（key_data 内存私钥 > key_path 文件 > 密码）。
/// 私钥加载失败以 EVT_ERROR 上报中文错误信息。
#[no_mangle]
pub extern "C" fn qcore_ssh_connect(
    session_id: u64,
    host: *const c_char,
    port: u16,
    user: *const c_char,
    password: *const c_char,
    key_path: *const c_char,
    key_passphrase: *const c_char,
    key_data: *const c_char,
    auth_method: *const c_char,
) -> i32 {
    let host = unsafe { CStr::from_ptr(host) }.to_string_lossy().into_owned();
    let user = unsafe { CStr::from_ptr(user) }.to_string_lossy().into_owned();
    let password = unsafe { CStr::from_ptr(password) }.to_string_lossy().into_owned();
    let key_path = unsafe { CStr::from_ptr(key_path) }.to_string_lossy().into_owned();
    let key_passphrase = unsafe { CStr::from_ptr(key_passphrase) }
        .to_string_lossy()
        .into_owned();
    // 私钥内容（前端解密后的明文，内存私钥）；非空时优先于 key_path 文件加载
    let key_data = unsafe { CStr::from_ptr(key_data) }.to_string_lossy().into_owned();
    // 显式认证方式；空则回退旧优先级规则（兼容旧调用方）
    let auth_method = unsafe { CStr::from_ptr(auth_method) }.to_string_lossy().into_owned();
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
        // TCP_NODELAY：russh 的 connect() 不设置该选项，Nagle 算法会把单次按键
        // 的小包缓冲等待 ACK，堡垒机两级代理下交互回显延迟可达 1~2 秒/字符。
        // 交互式 SSH 必须禁用 Nagle（OpenSSH/PuTTY 默认即如此）。russh 无配置
        // 项，改为自建 TcpStream 设置 nodelay 后经 connect_stream 传入。
        // TCP 连接超时 12s：不可达主机不再无限「连接中」。
        let tcp = tokio::time::timeout(
            std::time::Duration::from_secs(12),
            tokio::net::TcpStream::connect(&addr),
        )
        .await;
        let connected = match tcp {
            Ok(Ok(stream)) => {
                let _ = stream.set_nodelay(true);
                // SSH 握手 + 认证整体超时 20s
                match tokio::time::timeout(
                    std::time::Duration::from_secs(20),
                    client::connect_stream(config, stream, handler),
                )
                .await
                {
                    Ok(r) => r,
                    Err(_) => Err(anyhow::Error::msg("SSH 握手/认证超时（20 秒）")),
                }
            }
            Ok(Err(e)) => Err(anyhow::Error::new(e)),
            Err(_) => Err(anyhow::Error::msg(format!(
                "连接超时（{}:{} 12 秒无响应，请确认主机在线）",
                host, port
            ))),
        };
        match connected {
            Ok(mut handle) => {
                // 认证：内存私钥内容 > 私钥文件路径 > 密码
                let pass = if key_passphrase.is_empty() {
                    None
                } else {
                    Some(key_passphrase.as_str())
                };
                // Unpad Error 是 OpenSSH 加密私钥解密后的 padding 校验失败，
                // 密码学上等价于口令不匹配（或加密算法不受支持）
                let unpad_hint = |e: &russh_keys::Error| {
                    if e.to_string().contains("Unpad") {
                        "（口令不匹配或加密算法不受支持，请核对私钥口令）"
                    } else {
                        ""
                    }
                };
                // 认证：显式 keyboard-interactive 优先；否则按旧规则（内存私钥 > 文件 > 密码）
                let authed = if auth_method == "keyboard-interactive" {
                    // 键盘交互认证（JumpServer 等强制 MFA 的堡垒机）：
                    // 第一条密码类提示用保存的密码自动应答，其余（验证码/动态口令）
                    // 经 EVT_MFA_PROMPT 弹窗让用户输入，认证协程阻塞等待。
                    match keyboard_interactive_auth(
                        &mut handle,
                        user.as_str(),
                        password.as_str(),
                        session_id,
                        &host,
                    )
                    .await
                    {
                        Ok(v) => Ok(v),
                        Err(e) => {
                            dispatch(
                                session_id,
                                EVT_ERROR,
                                format!("键盘交互认证失败: {e}").into_bytes(),
                            );
                            return;
                        }
                    }
                } else if !key_data.is_empty() {
                    match russh_keys::decode_secret_key(&key_data, pass).and_then(with_hash_alg) {
                        Ok(key) => handle.authenticate_publickey(user.as_str(), key).await,
                        Err(e) => {
                            dispatch(
                                session_id,
                                EVT_ERROR,
                                format!("解密私钥失败: {}{}", e, unpad_hint(&e)).into_bytes(),
                            );
                            return;
                        }
                    }
                } else if !key_path.is_empty() {
                    match russh_keys::load_secret_key(&key_path, pass).and_then(with_hash_alg) {
                        Ok(key) => handle.authenticate_publickey(user.as_str(), key).await,
                        Err(e) => {
                            dispatch(
                                session_id,
                                EVT_ERROR,
                                format!("加载私钥失败({}): {}{}", key_path, e, unpad_hint(&e)).into_bytes(),
                            );
                            return;
                        }
                    }
                } else {
                    handle
                        .authenticate_password(user.as_str(), password.as_str())
                        .await
                };
                match authed {
                    Ok(true) => {
                        // shell 类型探测：
                        // 堡垒机/受限 shell 跳过注入，避免注入串污染交互菜单、
                        // 且回显抑制吞掉菜单输出
                        let prompt_setup_supported =
                            remote_supports_prompt_setup(&handle).await;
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
                                    handle: tokio::sync::Mutex::new(handle),
                                    cmd_tx,
                                    parser: parser.clone(),
                                });
                                SESSIONS.lock().unwrap().insert(session_id, ctx);
                                rt.spawn(session_loop(session_id, channel, cmd_rx, parser, prompt_setup_supported));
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

/// 判断 keyboard-interactive 的某条提示是否为 MFA / 验证码类。
/// 覆盖 JumpServer、Google Authenticator (PAM)、Duo 等常见中英文措辞。
fn looks_like_mfa(prompt: &str) -> bool {
    let t = prompt.to_lowercase();
    t.contains("code")
        || t.contains("otp")
        || t.contains("mfa")
        || t.contains("2fa")
        || t.contains("factor")
        || t.contains("duo")
        || t.contains("verification")
        || t.contains("verify")
        || t.contains("token")
        || t.contains("authenticator")
        || t.contains("passcode")
        || t.contains("one-time")
        || t.contains("one time")
        || t.contains("验证码")
        || t.contains("动态")
        || t.contains("令牌")
}

/// keyboard-interactive 认证：第一条密码类提示用保存的
/// 密码自动应答，其余提示（MFA 验证码）经 EVT_MFA_PROMPT 弹窗询问用户，认证协程
/// 阻塞等待用户输入。
async fn keyboard_interactive_auth(
    handle: &mut Handle<SshHandler>,
    user: &str,
    password: &str,
    session_id: u64,
    host: &str,
) -> Result<bool, russh::Error> {
    use russh::client::KeyboardInteractiveAuthResponse as Kb;
    let mut res = handle
        .authenticate_keyboard_interactive_start(user.to_string(), None)
        .await?;
    let mut password_used = false;
    // 限制交互轮数，防止异常服务器无限循环
    for _ in 0..16 {
        match res {
            Kb::Success => return Ok(true),
            Kb::Failure => return Ok(false),
            Kb::InfoRequest { prompts, .. } => {
                let mut responses = Vec::with_capacity(prompts.len());
                for p in &prompts {
                    if !password_used && !password.is_empty() && !looks_like_mfa(&p.prompt) {
                        responses.push(password.to_string());
                        password_used = true;
                    } else {
                        match ask_mfa_prompt(session_id, host, &p.prompt, p.echo).await {
                            Some(answer) => responses.push(answer),
                            None => return Ok(false), // 用户取消
                        }
                    }
                }
                res = handle
                    .authenticate_keyboard_interactive_respond(responses)
                    .await?;
            }
        }
    }
    Ok(false)
}

/// 向 UI 询问单条 keyboard-interactive 应答（MFA 验证码），阻塞等待用户输入。
/// 返回 None 表示用户取消或事件上行失败。
async fn ask_mfa_prompt(session_id: u64, host: &str, prompt: &str, echo: bool) -> Option<String> {
    let (tx, rx) = tokio::sync::oneshot::channel();
    MFA_WAITERS.lock().unwrap().insert(session_id, tx);
    let payload = format!(
        "{{\"host\":\"{}\",\"prompt\":\"{}\",\"echo\":{}}}",
        crate::tunnel::json_escape(host),
        crate::tunnel::json_escape(prompt),
        echo
    );
    dispatch(session_id, EVT_MFA_PROMPT, payload.into_bytes());
    rx.await.ok().flatten()
}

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

/// 向会话写入终端输入字节。
#[no_mangle]
pub extern "C" fn qcore_ssh_write(session_id: u64, data: *const u8, len: usize) -> i32 {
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
pub extern "C" fn qcore_ssh_resize(session_id: u64, cols: u32, rows: u32) -> i32 {
    let Some(ctx) = SESSIONS.lock().unwrap().get(&session_id).cloned() else {
        return -2;
    };
    ctx.cmd_tx
        .send(SessionCmd::Resize(cols, rows))
        .map(|_| 0)
        .unwrap_or(-3)
}

/// 设置回看视口（offset = 距实时屏底部的行数，0 = 实时屏），
/// 立即序列化并回发一帧 EVT_SCREEN。新输出到达时 vt100 自动保持视口锚点。
#[no_mangle]
pub extern "C" fn qcore_ssh_view(session_id: u64, offset: u32) -> i32 {
    let Some(ctx) = SESSIONS.lock().unwrap().get(&session_id).cloned() else {
        return -2;
    };
    let rt = runtime();
    rt.spawn(async move {
        let screen = {
            let mut p = ctx.parser.lock().unwrap();
            p.set_scrollback(offset as usize); // 内部按实际历史长度 clamp
            serialize_screen(&mut p)
        };
        dispatch(session_id, EVT_SCREEN, screen);
    });
    0
}

/// 终端搜索：单次锁定内扫描全量文本（scrollback + 实时屏）中包含 keyword 的行。
/// 命中后：① dispatch EVT_TERM_TEXT（JSON {"sm":scroll_max,"hits":[全局行号...]}，0=最老）；
/// ② 将视口直接定位到第一处命中并 dispatch EVT_SCREEN 回帧（定位与帧同源自洽）。
#[no_mangle]
pub extern "C" fn qcore_ssh_term_search(session_id: u64, keyword: *const c_char) -> i32 {
    let Some(ctx) = SESSIONS.lock().unwrap().get(&session_id).cloned() else {
        return -2;
    };
    let kw = unsafe { CStr::from_ptr(keyword) }.to_string_lossy().into_owned();
    let rt = runtime();
    rt.spawn(async move {
        let (payload, screen) = {
            let mut p = ctx.parser.lock().unwrap();
            let view = p.screen().scrollback();
            p.set_scrollback(usize::MAX); // clamp 到最老，测出实际保留的历史行数
            let scroll_max = p.screen().scrollback();
            let (rows, cols) = p.screen().size();
            let total = scroll_max + rows as usize;
            let mut lines: Vec<String> = Vec::with_capacity(total);
            for i in 0..total {
                // 全局行 i 的取回视口：back = scroll_max - i 时该行位于视口顶行（i ≤ scroll_max），
                // 否则 back = 0、位于实时屏第 i - scroll_max 行。
                // 必须每次 set_scrollback 后再读，否则视口固定在最老位置、所有历史行都会读成同一行。
                let back = scroll_max.saturating_sub(i);
                p.set_scrollback(back);
                let r = i.saturating_sub(scroll_max) as u16;
                let mut line = String::new();
                {
                    let s = p.screen();
                    for c in 0..cols {
                        if let Some(cell) = s.cell(r, c) {
                            line.push_str(&cell.contents());
                        }
                    }
                }
                lines.push(line);
            }
            let mut hits: Vec<usize> = Vec::new();
            let mut first_hit_back: usize = 0;
            for (i, line) in lines.iter().enumerate() {
                if !kw.is_empty() && line.contains(&kw) {
                    if hits.is_empty() {
                        // 让第一处命中落在视口中间（rows/2 居中偏移，clamp 到 [0, scroll_max]）
                        first_hit_back = scroll_max
                            .saturating_sub(i)
                            .saturating_add(rows as usize / 2)
                            .min(scroll_max);
                    }
                    hits.push(i);
                }
            }
            // 命中则把视口定位到第一处命中；未命中恢复原视口
            p.set_scrollback(if hits.is_empty() { view } else { first_hit_back });
            let screen = serialize_screen(&mut p);
            // 诊断样本：实时屏区域前 5 个非空行（确认屏区行内容）
            let sample: String = lines
                .iter()
                .skip(scroll_max)
                .filter(|l: &&String| !l.trim().is_empty())
                .take(5)
                .map(|l: &String| l.trim().replace('\\', "\\\\").replace('"', "'"))
                .collect::<Vec<_>>()
                .join(" | ");
            let sample: String = sample.chars().take(200).collect();
            let hits_json = format!("[{}]", hits.iter().map(|h| h.to_string()).collect::<Vec<_>>().join(","));
            (format!("{{\"sm\":{},\"hits\":{},\"sample\":\"{}\"}}", scroll_max, hits_json, sample), screen)
        };
        dispatch(session_id, EVT_TERM_TEXT, payload.into_bytes());
        dispatch(session_id, EVT_SCREEN, screen);
    });
    0
}

/// 断开会话。
#[no_mangle]
pub extern "C" fn qcore_ssh_disconnect(session_id: u64) -> i32 {
    // 认证阶段（MFA 等待中）会话尚未入表：先取消挂起的 MFA 等待，避免认证协程永久阻塞
    if let Some(tx) = MFA_WAITERS.lock().unwrap().remove(&session_id) {
        let _ = tx.send(None);
    }
    let rt = runtime();
    let Some(ctx) = SESSIONS.lock().unwrap().get(&session_id).cloned() else {
        return -2;
    };
    rt.spawn(async move {
        let _ = ctx
            .handle
            .lock()
            .await
            .disconnect(Disconnect::ByApplication, "client disconnect", "en")
            .await;
    });
    0
}

/// 会话总数（诊断用）。
#[no_mangle]
pub extern "C" fn qcore_ssh_active_count() -> i32 {
    SESSIONS.lock().unwrap().len() as i32
}

// ---------------------------------------------------------------------------
// 系统监控：一次性 exec 采集（ArkTS 侧每 2s 轮询调用）
//
// 不用 while 无限循环：exec 无 PTY 时远程 stdout 是块缓冲（~4KB），
// 循环输出会被缓冲卡住不实时到达；一次性命令执行完退出时缓冲区自动 flush。
// 采集命令用 awk 过滤只输出需要的行，数据量小（每轮 ~500B），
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

/// 采集一轮系统监控：经主循环 task 打开临时 exec channel 执行 MON_CMD_ONCE，
/// 收集全部输出后经 EVT_MONITOR 一次性上行（辅助通道
/// 必须由主循环 task 打开，不能 detached task 并发打开）。
#[no_mangle]
pub extern "C" fn qcore_ssh_monitor_query(session_id: u64) -> i32 {
    let Some(ctx) = SESSIONS.lock().unwrap().get(&session_id).cloned() else {
        return -2;
    };
    ctx.cmd_tx
        .send(SessionCmd::Query(QueryKind::Monitor))
        .map(|_| 0)
        .unwrap_or(-3)
}

/// 一次性系统信息命令：__SYS__ 之前为轻量
/// 样本节（/proc/stat cpu 行、meminfo、/proc/net/dev、df），供弹窗的
/// CPU 占用/内存/交换/网卡/文件系统卡；之后为 KEY=VALUE 详情行。
/// lspci/hostname 在个别主机上可能偏慢，故做成按需手动触发的一次性 exec，
/// 绝不随监控轮询执行。解析端按 __SYS__ 分节 + split_once('=') 拆键值。
const SYS_CMD: &[u8] = b"PATH=/usr/bin:/bin:/usr/sbin:/sbin; export PATH; \
    awk '/^cpu /{print}' /proc/stat; \
    awk '/^(MemTotal|MemAvailable|SwapTotal|SwapFree|Buffers|Cached):/{print}' /proc/meminfo; \
    cat /proc/net/dev; \
    echo __DF__; \
    df -kP 2>/dev/null; \
    echo __SYS__; \
    { . /etc/os-release 2>/dev/null; echo OS=${PRETTY_NAME:-$(uname -o 2>/dev/null)}; }; \
    echo KERNEL=$(uname -s 2>/dev/null); \
    echo KERNEL_RELEASE=$(uname -r 2>/dev/null); \
    echo ARCH=$(uname -m 2>/dev/null); \
    echo HOSTNAME=$(hostname 2>/dev/null); \
    echo IPS=$(hostname -I 2>/dev/null); \
    echo UPTIME=$(uptime -p 2>/dev/null); \
    echo LOAD=$(cut -d' ' -f1-3 /proc/loadavg 2>/dev/null); \
    awk -F: '/model name|Hardware/{gsub(/^[ \\t]+/,\"\",$2); print \"CPU_MODEL=\"$2; exit}' /proc/cpuinfo 2>/dev/null; \
    echo CPU_CORES=$(grep -c '^processor' /proc/cpuinfo 2>/dev/null); \
    awk -F: '/cache size/{gsub(/^[ \\t]+/,\"\",$2); print \"CPU_CACHE=\"$2; exit}' /proc/cpuinfo 2>/dev/null; \
    awk -F: '/bogomips/{gsub(/^[ \\t]+/,\"\",$2); print \"CPU_BOGO=\"$2; exit}' /proc/cpuinfo 2>/dev/null; \
    lspci 2>/dev/null | awk -F': ' '/VGA|3D|Display/{print \"GPU=\" $2; exit}'\n";

/// 采集一次详细系统信息：经主循环 task 打开临时 exec channel 执行 SYS_CMD，
/// 收满全部输出后经 EVT_SYSINFO 上行。
#[no_mangle]
pub extern "C" fn qcore_ssh_sysinfo_query(session_id: u64) -> i32 {
    let Some(ctx) = SESSIONS.lock().unwrap().get(&session_id).cloned() else {
        return -2;
    };
    ctx.cmd_tx
        .send(SessionCmd::Query(QueryKind::Sysinfo))
        .map(|_| 0)
        .unwrap_or(-3)
}

/// 进程采样命令：
/// ps 取 5 列按 CPU% 降序，head 19 = 表头 + top-18，行截 200 字符防超长命令行。
/// __ME__ 后为有效用户名（id -un），__PS__ 后为 ps 输出。此处用远端 while 循环
/// + 专用通道，这里与监控采集同构：每 3s 新开临时 exec，防 ps 卡死污染主通道。
/// 与 quickterm 侧一致：OpenWrt / iStoreOS 的 ps 是 busybox（不认 -e/-o/--sort），
/// 先探测 procps，不可用则用 `top -bn1` 取 CPU%、由 /proc/<pid>/statm 换算内存占比。
const PROC_CMD: &[u8] = b"PATH=/usr/bin:/bin:/usr/sbin:/sbin; export PATH; \
echo __ME__; id -un 2>/dev/null; \
echo __PS__; \
if ps -eo pid,user:32,pcpu,pmem,args --sort=-pcpu >/dev/null 2>&1; then \
  ps -eo pid,user:32,pcpu,pmem,args --sort=-pcpu 2>/dev/null | head -n 19 | cut -c -200; \
else \
  top -bn1 2>/dev/null | awk -v total=\"$(awk '/^MemTotal:/{print $2;exit}' /proc/meminfo)\" '
function rss(pid, l, a, r) {
r = 0
if ((getline l < (\"/proc/\" pid \"/statm\")) > 0) { split(l, a, \" \"); r = a[2] * 4 }
close(\"/proc/\" pid \"/statm\")
return r
}
NR > 4 && $1 ~ /^[0-9]+$/ {
m = (total > 0) ? (rss($1) * 100) / total : 0
cmd = $8
for (i = 9; i <= NF; i++) cmd = cmd \" \" $i
printf \"%s %s %.1f %.1f %s\\n\", $1, $3, $7, m, substr(cmd, 1, 200)
}' | head -n 19; \
fi\n";

/// 采样一次进程列表：经主循环 task 打开临时 exec channel 执行 PROC_CMD，
/// 收满全部输出后经 EVT_PROC 上行。
#[no_mangle]
pub extern "C" fn qcore_ssh_proc_query(session_id: u64) -> i32 {
    let Some(ctx) = SESSIONS.lock().unwrap().get(&session_id).cloned() else {
        return -2;
    };
    ctx.cmd_tx
        .send(SessionCmd::Query(QueryKind::Proc))
        .map(|_| 0)
        .unwrap_or(-3)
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