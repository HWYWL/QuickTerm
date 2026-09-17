import { hilog } from '@kit.PerformanceAnalysisKit';
import { util } from '@kit.ArkTS';
import { KeyCode, pointer } from '@kit.InputKit';
import { inputMethod } from '@kit.IMEKit';
import { BusinessError, pasteboard } from '@kit.BasicServicesKit';
import { promptAction, display, window } from '@kit.ArkUI';
import { abilityAccessCtrl, common, PermissionRequestResult } from '@kit.AbilityKit';
import { fileIo as fs, fileUri, picker } from '@kit.CoreFileKit';
import { image } from '@kit.ImageKit';
import { systemShare } from '@kit.ShareKit';
import { preferences as dataPreferences } from '@kit.ArkData';
import { notificationManager } from '@kit.NotificationKit';
import { statistics } from '@kit.NetworkKit';
import testNapi from 'libquick.so';

import { RdpDiagnosticsHud, RdpRenderStats, EMPTY_RDP_RENDER_STATS } from '../view/RdpDiagnosticsHud';

import { Session, envLabel, envTint } from '../model/Session';
import { SessionStore } from '../model/SessionStore';
import { AssetStats, CmdLineTracker, AssetStatCounts, rangeToDays,
  RANGE_SESSION, RANGE_ALL } from '../model/AssetStats';
import { CloudSyncStore } from '../model/cloud/CloudSyncStore';
import { CloudSyncEngine, SyncPayload } from '../model/cloud/CloudSyncEngine';
import { CloudCrypto } from '../model/cloud/CloudCrypto';
import { TermTab, RdpState, SysNetRow, SysFsRow, ProcRow, TunnelInfo,
  GpuOverview, NpuOverview, DockerOverview, DockerResources, DockerContainerDetails,
  CausalityReport } from '../model/TermTab';
import { ScreenSegment, ScreenFrame, SftpEntry, SftpTreeNode, DiskInfo, NetCounter, idxToColor,
  setTermThemeByKey, termFgColor, HighlightRule, HlSpan,
  defaultHighlightRules, computeHighlights,
  ShortcutRowData, ShortcutGroup, UIPrefItem,
  QuickHostKeyInfo, QuickSshAuthPrompt, QuickOtpItem, QuickOtpPrompt, TransferItem, Snippet } from '../model/Types';
import { VtTerminal } from '../model/VtTerminal';
import { SyntaxHighlighter, HlToken } from '../model/SyntaxHighlighter';
import { FormatUtil } from '../model/FormatUtil';
import { KeyEncoder } from '../model/KeyEncoder';
import { T_TERM_BG, T_TERM_FG, T_BG_ROOT, T_BG_PANEL_ALT, T_BG_ELEVATED,
  T_BORDER_SUBTLE, T_BORDER_STRONG, T_TEXT_PRIMARY, T_TEXT_SECONDARY, T_TEXT_MUTED,
  T_ACCENT, T_SUCCESS, T_WARNING, T_DANGER, FONT_XS, FONT_S, RAD_XS, RAD_S,
  T_BTN_SECONDARY, T_INPUT_BG, T_BTN_NEUTRAL, DIALOG_W_S, DIALOG_MASK, withAlpha,
  DUR_BASE, DUR_PANEL, CURVE_STD, CURVE_SCROLL, SP_S, SP_XS, SP_M, SP_XL, SP_L } from '../model/Theme';
import { WallpaperGlow, wallpaperPresetOf, migrateWallpaperId, WALLPAPER_MASK_IMAGE } from '../model/Wallpaper';
import { DialogShell } from '../view/DialogShell';
import { WelcomeView } from '../view/WelcomeView';
import { ActivityBar, ACT_SESSION, ACT_FILES, ACT_MONITOR, ACT_DOCKER,
  ACT_AI } from '../view/ActivityBar';
import { SessionDialogView } from '../view/SessionDialogView';
import { KeyManagerDialog, SshTarget } from '../view/KeyManagerDialog';
import { TextInputDialog } from '../view/TextInputDialog';
import { TabBarView } from '../view/TabBarView';
import { MonitorPanel } from '../view/MonitorPanel';
import { AboutDialog } from '../view/AboutDialog';
import { UIPrefsDialog } from '../view/UIPrefsDialog';
import { FilePropsDialog } from '../view/FilePropsDialog';
import { SysInfoDialog } from '../view/SysInfoDialog';
import { SysInfoState } from '../model/SysInfoState';
import { TermCtxMenu, TabCtxMenu } from '../view/CtxMenus';
import { QuickHostKeyDialog, QuickAuthDialog, QuickOtpDialog, MfaDialog, ConnectingDialog } from '../view/ConnDialogs';
import { TransferHistoryBody } from '../view/TransferHistory';
import { TransferManagerDialog } from '../view/TransferManagerDialog';
import { PasteConfirmDialog } from '../view/PasteConfirmDialog';
import { MonitorDialog } from '../view/MonitorDialog';
import { ProcActionDialog } from '../view/ProcActionDialog';
import { TunnelDialog } from '../view/TunnelDialog';
import { BatchExecDialog, BatchResult, BatchServerItem } from '../view/BatchExecDialog';
import { DashboardDialog, DistItem, BarItem, protoLabel, protoColor,
  SHARE_BTN_ID } from '../view/DashboardDialog';
import { DockerDialog, DockerTab } from '../view/DockerDialog';
import { DockerPanel } from '../view/DockerPanel';
import { HlRuleDialog } from '../view/HlRuleDialog';
import { SnippetsDialog } from '../view/SnippetsDialog';
import { RecordingDialog } from '../view/RecordingDialog';
import { RecStartReq, RecRotationReq, RecContextReq, REC_ROT_SIZE, REC_MODE_RAW,
  REC_MODE_TRANSCRIPT } from '../model/RecConfig';
import { AiResultDialog } from '../view/AiResultDialog';
import { AiChatPanel } from '../view/AiChatPanel';
import { AiStore } from '../model/ai/AiStore';
import { AiCustomAction, AiHistoryEntry, AiSettings, AiTurn, AI_MAX_CTX_TURNS,
  enabledAiActions, findAiAction } from '../model/ai/AiTypes';
import { AiClient, AiChatMessage } from '../model/ai/AiClient';
import { HttpStream } from '../model/cloud/HttpUtil';

// SFTP 目录列表的数据源（配合 List + LazyForEach 懒加载）。
// 用 ForEach 时 List 会在一次渲染里把「整个目录」的 ListItem 全部建出来，
// 遇到几千条目的目录会明显卡顿；LazyForEach 只创建视口（含 cachedCount 缓冲）内的节点。
// 列表始终是整体替换（列目录 / 切标签 / 断开），所以只需要 reload + onDataReloaded。
class SftpEntryDataSource implements IDataSource {
  private listeners: DataChangeListener[] = [];
  private items: SftpEntry[] = [];

  totalCount(): number {
    return this.items.length;
  }

  getData(index: number): SftpEntry {
    return this.items[index];
  }

  registerDataChangeListener(listener: DataChangeListener): void {
    if (this.listeners.indexOf(listener) < 0) {
      this.listeners.push(listener);
    }
  }

  unregisterDataChangeListener(listener: DataChangeListener): void {
    const pos = this.listeners.indexOf(listener);
    if (pos >= 0) {
      this.listeners.splice(pos, 1);
    }
  }

  reload(items: SftpEntry[]): void {
    this.items = items;
    for (const listener of this.listeners) {
      listener.onDataReloaded();
    }
  }
}

// SFTP 列表懒加载的预取条数（视口外上下各缓存若干行，滚动时不易露白）
const SFTP_LIST_CACHED: number = 6;

const DOMAIN = 0x0000;
// RDP 右侧工具条（滑出面板）宽度（vp）
const RDP_SIDE_W = 112;

// 监控趋势条：10s 一点，滚动保留 30 点（=5 分钟窗口）。
// 监控轮询是 2s 一轮，逐轮入栈会把窗口压成 1 分钟，所以按时间降采样。
const TREND_POINTS = 30;
const TREND_INTERVAL_MS = 10000;
// 阈值告警：指标连续 2 次采样超阈值才提醒；同一指标 15 分钟内不重复推送
const ALERT_STREAK = 2;
const ALERT_DEDUP_MS = 900000;
// 阈值告警的通知 id（长命令完成用 9001，区分开避免互相覆盖）
const ALERT_NOTIFY_ID = 9002;

// AI 流式刷新：每 AI_FLUSH_MS 毫秒内的多次增量合并成一次 UI 更新。
// 必须是「纯时间节流」。曾在这里额外加过「单批攒够 N 字符立即刷」的捷径，
// 但服务端推流通常是每几毫秒一片小包，那条捷径会被反复命中，实际刷新率反而
// 飙到每秒几十次 —— 长文本重排把主线程占满，现象就是整个弹窗连「停止生成 /
// 关闭 / 右上角 X」都点不动。刷新频率必须只由时间决定。
const AI_FLUSH_MS: number = 200;

// quick-exec 事件负载：进程操作类一次性命令（kill / renice / 查端口）的执行回执
interface QuickExecResult {
  session_id: string;
  ok: boolean;
  exit_status: number | null;
  stdout: string;
  stderr: string;
}

// quick-causality 事件负载：进程因果链（溯源）回执。data 是 CausalityReport 的 JSON 文本
// （与 quick-proc / quick-docker 一致：data 为字符串，不在此层展开）
interface QuickCausalityResult {
  session_id: string;
  ok: boolean;
  data: string;
}
const EVT_CONNECTED = 1;
const EVT_OUTPUT = 2;
const EVT_ERROR = 3;
const EVT_DISCONNECTED = 4;
const EVT_SCREEN = 5;
const EVT_MONITOR = 6;
const EVT_SFTP_LIST = 7;
const EVT_SFTP_TEXT = 8;
const EVT_SFTP_DONE = 9;
const EVT_SFTP_FILE = 10;
const EVT_SFTP_DL_START = 11;
const EVT_TERM_TEXT = 12;
const EVT_TERM_LINES = 13;
const EVT_SYSINFO = 14;
const EVT_PROC = 15;
const EVT_CWD = 16;
const EVT_PROBE = 18;
const EVT_TUNNEL = 19;
const EVT_MFA_PROMPT = 20;
// 头字节嗅探结果（Rust quick_sftp_read_head 回传），用于按魔数判断文件真实类型
const EVT_SFTP_HEAD = 21;

// 监控探测的在途兜底上限（ms）：必须大于 Rust 侧命令超时（monitor/proc 8s、加速卡 15s）。
// 超过该时限仍未回传即视为响应丢失（例如重连换了 sessionId），允许重新发起，
// 否则轮询会被永久卡死。
const MONITOR_INFLIGHT_MS = 12000;
const PROC_INFLIGHT_MS = 12000;
const ACCEL_INFLIGHT_MS = 20000;

// 加速卡 / 容器合并采集的分段位掩码，取值与 Rust 侧 ACCEL_SECTION_* 一一对应
// （cpp/rust/quickterm/src/ffi.rs）。传给 quickAccelQuery 后，只有被选中的分段会被
// 拼进远端脚本并回传事件 —— 用户关掉的监控不只是不画，而是连脚本都不执行。
const ACCEL_SEC_GPU = 1;
const ACCEL_SEC_NPU = 2;
const ACCEL_SEC_DOCKER = 4;
// 加速卡 = GPU + NPU，对应「加速卡监控」一个开关
const ACCEL_SEC_ACCEL = ACCEL_SEC_GPU | ACCEL_SEC_NPU;
// 空采（一段都没采到东西）时允许的嗅探重试次数：首次探测常撞上刚连上时的通道抖动，
// 一次失败就断定「远端没这块硬件」会让区块永久消失，因此给几次机会再下结论。
const ACCEL_SNIFF_MAX_TRIES = 3;


// 远端资源监控（core::monitoring::stats 的 RemoteStats JSON，quick-monitor 事件负载）
interface RemoteSystemStats {
  hostname: string;
  uptime_sec: number;
  os: string;
  arch: string;
}

interface RemoteLoadStats {
  load1: number;
  load5: number;
  load15: number;
}

interface RemoteCpuCoreStats {
  id: number;
  usage: number;
}

interface RemoteCpuStats {
  model: string;
  cores: number;
  usage: number | null;
  per_core: RemoteCpuCoreStats[];
  sample_window_ms: number | null;
  usage_source: string;
}

interface RemoteMemoryStats {
  used: number;
  available: number;
  cached: number;
}

interface RemoteNetworkStats {
  nic: string;
  state: string;
  rx_bytes_per_sec: number;
  tx_bytes_per_sec: number;
}

interface RemoteNetworkSummaryStats {
  rx_bytes_per_sec: number;
  tx_bytes_per_sec: number;
}

interface RemoteDiskStats {
  device: string;
  mount: string;
  total: number;
  available: number;
  use_percent: number;
}

interface RemoteMonitorStats {
  system: RemoteSystemStats;
  load: RemoteLoadStats;
  cpu: RemoteCpuStats;
  memory: RemoteMemoryStats;
  networks: RemoteNetworkStats[];
  network_summary: RemoteNetworkSummaryStats;
  disks: RemoteDiskStats[];
}

// 命令片段（常用命令收藏，点击发送到当前终端执行）
// 主机在线探测结果（EVT_PROBE 负载）
interface ProbeResult {
  host: string;
  port: number;
  ok: boolean;
}

// 隧道地址解析结果（"host:port"，host 可省略默认 127.0.0.1）
interface TunnelAddr {
  host: string;
  port: number;
}

// keyboard-interactive MFA 提示（Rust EVT_MFA_PROMPT 负载）
interface MfaPromptInfo {
  host: string;
  prompt: string;
  echo: boolean;
}

// quickterm 认证信息（QuickTerm SshAuth JSON，内部 tag=type）
interface QuickAuth {
  type: string;            // 'password' | 'key' | 'none' | 'agent'
  password?: string;
  key_data?: string;       // 私钥内容（PEM 明文）
  passphrase?: string;
}

// quickterm SSH 配置（QuickTerm SshConfig JSON，snake_case 字段）
interface QuickSshConfig {
  name: string;
  host: string;
  port: number;
  username: string;
  auth: QuickAuth;
  encoding: string;
  connection_id?: string;  // 用于 session-created 回传匹配前端标签
  // ── 断线重连（不传则 Rust 侧默认启用，最多重试 5 次）──
  reconnect_enabled?: boolean;          // 传输意外中断后自动重连
  reconnect_max_attempts?: number;      // 最大连续重连次数
  reconnect_tmux?: boolean;             // 连接后自动附着远端 tmux 会话
  reconnect_tmux_session?: string;      // tmux 会话名，空串 = 使用会话名称
  post_login?: QuickPostLogin;          // 登录后自动执行一次命令（不传 = 不执行）
}

// quickterm 登录后自动执行（SshConfig.post_login，snake_case）
interface QuickPostLogin {
  command: string;
  delay_ms: number;
}

// quickterm Telnet 配置（QuickTerm TelnetSessionConfig JSON，snake_case 字段）
interface QuickTelnetConfig {
  name: string;
  host: string;
  port: number;
  username: string;
  password?: string;
  encoding: string;
  connection_id?: string;
}

// quickterm Serial 配置（QuickTerm SerialSessionConfig JSON，snake_case 字段）
interface QuickSerialConfig {
  name: string;
  port_path: string;
  baud_rate: number;
  data_bits: number;
  stop_bits: number;
  parity: string;
  flow_control: string;
  encoding: string;
  connection_id?: string;
}

// RDP 连接参数（对齐原生 RdpConnectConfig，camelCase 直接传对象给 rdpConnect）
interface RdpConnectCfg {
  host: string;
  port: number;
  username: string;
  password: string;
  domain: string;
  width: number;
  height: number;
  colorDepth: number;
  codec: string;
  targetServerName: string;
  clientHostname: string;
  rdpAuthMode: string;
  expectedRdpCertificateFingerprintSha256?: string;
  rdpAllowUntrustedRoot?: boolean;
  rdpAllowHostMismatch?: boolean;
  rdpCertificateAllowUnpinnedOnce?: boolean;
  rdAudioEnabled: boolean;
  rdClipboardEnabled: boolean;
}

// RDP 证书预检结果（对齐原生 RdpCertificateInfo，rdpProbeCertificate 返回值）
interface RdpCertProbe {
  ok: boolean;
  host: string;
  port: number;
  serverName: string;
  commonName: string;
  subject: string;
  issuer: string;
  fingerprintSha256: string;
  notBeforeMs: number;
  notAfterMs: number;
  flags: number;
  rootTrusted: boolean;
  hostMismatch: boolean;
  errorCode: number;
  errorMessage: string;
  preflightStatus: string;
  riskFlags: string[];
}

// VNC 连接参数（对齐原生 VncConnectConfig，camelCase 直接传对象给 vncConnect）
interface VncConnectCfg {
  host: string;
  port: number;
  password: string;
  width: number;
  height: number;
  vncTransport: string;
  vncTls: boolean;
  vncSecurityPolicy: string;
  vncViewOnly: boolean;
  vncClipboardEnabled: boolean;
  vncPreferredEncoding: string;
  vncColorDepth: string;
  vncFrameRateLimit: number;
  vncServerName: string;
  vncExpectedCertificateFingerprintSha256?: string;
}

// VNC 证书预检结果（对齐原生 VncCertificateInfo，vncProbeCertificate 返回值）
interface VncCertProbe {
  ok: boolean;
  host: string;
  port: number;
  serverName: string;
  fingerprintSha256: string;
  commonName: string;
  subject: string;
  issuer: string;
  notBeforeMs: number;
  notAfterMs: number;
  rootTrusted: boolean;
  hostMismatch: boolean;
  tlsVersion: string;
  cipherCategory: string;
  errorCode: number;
  errorCategory: string;
  errorMessage: string;
}

// VNC 服务端上报的单块显示器矩形（对齐原生 VncDisplayScreen，桌面坐标系）
interface VncScreenItem {
  id: number;
  x: number;
  y: number;
  width: number;
  height: number;
  active: boolean;
}

// VNC 多显示器布局与当前显示区域（对齐原生 VncDisplayInfo）
// layoutReported 为 false 时 screens 为空，UI 退化为按比例切分。
interface VncDisplaySnapshot {
  ok: boolean;
  connected: boolean;
  layoutReported: boolean;
  desktopWidth: number;
  desktopHeight: number;
  viewX: number;
  viewY: number;
  viewWidth: number;
  viewHeight: number;
  screens: VncScreenItem[];
}

const EMPTY_VNC_DISPLAY: VncDisplaySnapshot = {
  ok: false,
  connected: false,
  layoutReported: false,
  desktopWidth: 0,
  desktopHeight: 0,
  viewX: 0,
  viewY: 0,
  viewWidth: 0,
  viewHeight: 0,
  screens: []
};

// RDP 原生枚举镜像（避免依赖 .d.ts 的 const enum 导出）
const RDP_STATE_DISCONNECTED: number = 0;
const RDP_STATE_CONNECTING: number = 1;
const RDP_STATE_CONNECTED: number = 2;
const RDP_STATE_RECONNECTING: number = 3;
const RDP_STATE_ERROR: number = 4;
const RDP_STATE_AUTHENTICATING: number = 5;
const RDP_MOUSE_LEFT: number = 0;
const RDP_MOUSE_MIDDLE: number = 1;
const RDP_MOUSE_RIGHT: number = 2;
const RDP_MOUSE_MOVE: number = -1; // rdpSendMouse 传 -1：仅移动指针
// RDP 滚轮：原生把每格幅度固定为 0x78(120)，只用 delta 的正负决定滚动方向
const RDP_WHEEL_DELTA: number = 120;
const RDP_WHEEL_ACCUM_PX: number = 40; // 触摸板累计多少像素位移折算一格滚轮

// quickterm 主机密钥确认请求（host-key-verify，snake_case 负载）
// QuickHostKeyInfo / QuickSshAuthPrompt / QuickOtpItem / QuickOtpPrompt 已移至 model/Types.ets

// quickterm 终端输出负载（terminal-output-{sid}，camelCase：data/bytes/droppedBytes）
interface QuickTerminalOutput {
  data: string;
  bytes: number;
  droppedBytes: number;
}

// quickterm 文件传输进度（transfer-event 负载，snake_case）
interface QuickTransferEvent {
  id: string;
  session_id: string;
  file_name: string;
  remote_path: string;
  local_path: string;
  direction: string;  // upload | download
  kind: string;       // file | directory
  status: string;     // started | progress | completed | cancelled | error
  size: number;
  bytes_transferred: number;
  total_size: number;
  parent_id?: string | null;
  item_count_total?: number | null;
  item_count_completed?: number | null;
  error_msg?: string | null;
}

// quickterm 隧道运行时状态（tunnel-runtime-state-changed 负载，后端 camelCase 序列化）
interface QuickTunnelState {
  tunnelId: string;
  status: string;   // running | stopped | error | starting | ...
  error?: string | null;
  updatedAt?: number | null;
}

// quickterm 隧道配置（quickTunnelStart 的 tunnel 部分，snake_case）
interface QuickTunnelConfig {
  id: string;
  name: string;
  tunnel_type: string;      // 'local' | 'remote' | 'dynamic'
  connection_id?: string;
  listen_port: number;
  target_host: string;
  target_port: number;
  bind_localhost: boolean;
}

// 下载开始事件负载（Rust EVT_SFTP_DL_START 的 JSON）
interface DlStartInfo {
  name: string;
  total: number;
}

// 终端搜索结果（Rust EVT_TERM_TEXT 的 JSON）
interface TermSearchResult {
  sm: number;
  hits: number[];
  sample?: string;
}

// 快捷键弹窗行/分组
// ShortcutRowData / ShortcutGroup / UIPrefItem 已移至 model/Types.ets（设置弹窗组件共用）

// 深色主题别名（沿用旧渲染代码中的命名）
const COL_BG = T_TERM_BG;
const COL_SIDEBAR = T_BG_PANEL_ALT;
const COL_PANEL = T_BG_ELEVATED;
const COL_BORDER = T_BORDER_SUBTLE;
const COL_FG = T_TEXT_PRIMARY;
const COL_FG_DIM = T_TEXT_MUTED;
const COL_ACCENT = T_ACCENT;
const COL_GREEN = T_SUCCESS;
const COL_RED = T_DANGER;

// ── SFTP 双击打开方式：扩展名初判 + 头部魔数兜底 ────────────────────────────
// 图片：可交给 ImageKit 解码的位图格式。svg 虽归在图片配色里，但它本身是 XML
// 文本，双击应进内置编辑器（在 SFTP_TEXT_EXTS 中），故不列在这里。
const SFTP_IMAGE_EXTS: string[] = ['png', 'jpg', 'jpeg', 'jpe', 'jfif', 'gif', 'bmp', 'webp', 'ico', 'heic', 'heif', 'avif'];
// 常见文本 / 脚本 / 配置：直接进内置编辑器，省掉一次头部读取
const SFTP_TEXT_EXTS: string[] = [
  'txt', 'text', 'log', 'md', 'markdown', 'rst', 'csv', 'tsv', 'srt', 'vtt', 'tex',
  'ini', 'conf', 'config', 'cfg', 'json', 'json5', 'jsonc', 'yaml', 'yml', 'toml', 'xml',
  'properties', 'env', 'service', 'desktop', 'list', 'repo', 'pub', 'pem', 'crt', 'csr',
  'sh', 'bash', 'zsh', 'fish', 'ksh', 'bat', 'cmd', 'ps1', 'py', 'pl', 'rb', 'lua', 'tcl', 'r',
  'js', 'mjs', 'cjs', 'ts', 'tsx', 'jsx', 'vue', 'svelte', 'dart',
  'c', 'h', 'cc', 'cpp', 'cxx', 'hpp', 'cs', 'java', 'kt', 'go', 'rs', 'php', 'sql', 'swift', 'scala',
  'html', 'htm', 'css', 'scss', 'less', 'styl', 'svg', 'diff', 'patch', 'lock', 'mk', 'cmake', 'gradle',
];
// 明确的二进制 / 归档 / 媒体 / 办公文档：双击直接下载，不再白试一次文本读取
const SFTP_BINARY_EXTS: string[] = [
  'zip', 'tar', 'gz', 'tgz', 'bz2', 'xz', '7z', 'rar', 'jar', 'war', 'zst', 'whl', 'apk', 'aab',
  'mp3', 'wav', 'flac', 'ogg', 'aac', 'm4a', 'mp4', 'mkv', 'avi', 'mov', 'webm', 'flv', 'wmv',
  'pdf', 'doc', 'docx', 'xls', 'xlsx', 'ppt', 'pptx', 'odt', 'ods', 'odp',
  'exe', 'dll', 'so', 'dylib', 'a', 'o', 'obj', 'class', 'pyc', 'wasm', 'bin', 'iso', 'img',
  'deb', 'rpm', 'appimage', 'dmg', 'msi', 'pkg', 'snap', 'flatpak',
  'db', 'sqlite', 'sqlite3', 'mdb', 'ttf', 'otf', 'woff', 'woff2', 'eot', 'psd', 'ai', 'sketch',
];
// 无扩展名的常见文本文件名（全小写整名匹配）：Makefile / Dockerfile 这类直接进编辑器
const SFTP_TEXT_BASENAMES: string[] = [
  'makefile', 'dockerfile', 'cmakelists.txt', 'readme', 'license', 'licence', 'notice', 'changelog',
  'authors', 'contributors', 'gemfile', 'rakefile', 'procfile', 'vagrantfile', 'brewfile',
  '.gitignore', '.gitattributes', '.gitmodules', '.env', '.bashrc', '.bash_profile', '.zshrc',
  '.profile', '.vimrc', '.npmrc', '.editorconfig', '.dockerignore', '.htaccess', '.babelrc',
];

// 图片查看器上限：超过则拒绝预览（解码后的位图会按最长边降采样，见 decodeSftpImage）
const SFTP_IMAGE_MAX_BYTES = 32 * 1024 * 1024;
const SFTP_IMAGE_MAX_SIDE = 2560;

// 取小写扩展名（无扩展名返回 ''；以点开头的隐藏文件如 .bashrc 视为无扩展名）
function sftpExtOf(name: string): string {
  const lower = name.toLowerCase();
  const dot = lower.lastIndexOf('.');
  return dot > 0 ? lower.substring(dot + 1) : '';
}

// 按头部字节的十六进制串判断图片类型，返回空串表示"不是已知图片"。
// 参数来自 Rust 侧 read_file_head 的回传（大写十六进制）。
function imageKindFromHead(headHex: string): string {
  const h = headHex.toUpperCase();
  if (h.length < 8) {
    return '';
  }
  if (h.startsWith('89504E47')) {
    return 'png';
  }
  if (h.startsWith('FFD8FF')) {
    return 'jpeg';
  }
  if (h.startsWith('47494638')) {
    return 'gif';
  }
  if (h.startsWith('424D')) {
    return 'bmp';
  }
  // WebP：RIFF....WEBP（偏移 8 起为 'WEBP'），只认 RIFF 会把 wav/avi 误判成图片
  if (h.startsWith('52494646') && h.substring(16, 24) === '57454250') {
    return 'webp';
  }
  if (h.startsWith('00000100')) {
    return 'ico';
  }
  // HEIF / AVIF：ISO BMFF 容器，偏移 4 起为 'ftyp'，主品牌见偏移 8
  if (h.substring(8, 16) === '66747970') {
    const brand = h.substring(16, 24);
    if (brand === '61766966' || brand === '68656963' || brand === '68656978'
      || brand === '6D696631' || brand === '6D696632' || brand === '6D736631') {
      return 'heif';
    }
  }
  return '';
}
// 语法高亮配色与关键字表已移至 model/SyntaxHighlighter.ets
// 远端文本编辑器搜索：单次最多记录的匹配数（防止超长文件把数组铺满导致卡顿）
const SFTP_MATCH_LIMIT = 5000;
// 终端专用：默认前景 = theme.slint term-fg；画布内边距左 10px / 顶 8px
const COL_TERM_FG = T_TERM_FG;
const TERM_PAD_L = 10;
const TERM_PAD_T = 8;

@Entry
@Component
struct Index {
  private settings: RenderingContextSettings = new RenderingContextSettings(true);
  private context: CanvasRenderingContext2D = new CanvasRenderingContext2D(this.settings);
  private decoder: util.TextDecoder = util.TextDecoder.create('utf-8');
  private encoder: util.TextEncoder = new util.TextEncoder();

  // ── 标签页 ─────────────────────────────────────────────────────────────
  // 标签仅为会话（对齐桌面版）；无标签时中栏显示空提示，从左侧选择连接
  @State tabs: TermTab[] = [];
  @State activeTabId: string = '';
  @State activeTab: TermTab = new TermTab('', 'none', '');

  // 活动标签镜像（@State 触发渲染；切换标签时与 TermTab 双向同步）
  @State status: string = '未连接';
  @State sftpEntries: SftpEntry[] = [];
  // sftpEntries 的懒加载数据源副本：写入一律走 setSftpEntries()，保证两者不分叉
  private sftpDs: SftpEntryDataSource = new SftpEntryDataSource();
  @State tunnels: TunnelInfo[] = [];
  @State sftpPath: string = '/';
  @State sftpTreeNodes: SftpTreeNode[] = [];
  // @Watch 同步维护 selectedSet：列表项在 build 里要按名字判断选中态，
  // 数组 indexOf 是 O(n)，上千条目的目录 × 每行一次查找会退化成 O(n²)。
  @State @Watch('onSelectedNamesChanged') selectedNames: string[] = [];
  private selectedSet: Set<string> = new Set<string>();
  private sftpLoading: boolean = false;
  // 非活动标签在后台收到的 cwd（终端 cd 跟随）：文件面板是全局单例，此刻不能切它，
  // 只能记下 tab.sftpPath；切回该标签时补一次列目录，否则会出现「路径已变、
  // 列表还是旧目录」的错位。
  private cwdStaleTabs: Set<string> = new Set();
  // 连接后正在等「远端家目录」回传的标签（初始目录）。连接瞬间直接列 '/' 会先显示
  // 根目录，而 shell 集成上报真实 cwd（OSC 7）要等 1.4~3.4s，观感就是「默认停在 /」。
  private sftpHomePending: Set<string> = new Set();
  // loading 期间被守卫挡掉的列目录请求：响应回来后补发（否则快速连点
  // 两个树节点时第二个请求被吞，表现为"再深一层点了没反应"）
  private pendingListPath: string = '';
  private pendingForCd: boolean = false;   // 排队请求是否为 cd 补全列目录
  // 列目录看门狗：内核首帧可能因 SFTP 后端冷启动（SFTP 不可用时回退 SCP 探测链、
  // 通道打开重试）长时间不返回，事件迟迟不来。若不兜底复位，sftpLoading 会永久为
  // true，文件面板与目录树整体卡死（表现为「连上后树是空的，点一下才出来」）。
  private sftpListTimer: number = -1;
  private firstScreenLogged: Set<number> = new Set(); // 首屏日志（每会话一次）
  @State sftpTextContent: string = '';
  // 高亮行结果存为 @State：@Builder 内若通过方法读 @State（sftpHlLines()），
  // ArkUI 不追踪方法内部依赖，输入后不会刷新，必须显式持有才能触发重绘
  @State hlLines: HlToken[][] = [];
  @State sftpTextPath: string = '';
  @State showSftpTextEditor: boolean = false;
  @State sftpEditorTitle: string = '';
  @State sftpTextDirty: boolean = false;
  @State sftpTextSaving: boolean = false;
  @State sftpTextSize: number = 0;
  @State sftpTextMtime: number = 0;
  @State sftpTextSaved: boolean = false;
  @State sftpTextReadonly: boolean = false;
  private sftpTextBaseContent: string = '';
  // 本次编辑开始时的远端内容 SHA-256（后端读取时随 RemoteTextFile 返回），
  // 保存时回传给后端做冲突检测，避免覆盖别人在这期间的改动
  private sftpTextHash: string = '';
  private sftpSaveReqId: number = -1;
  // 首次保存前自动在远端生成 `<文件名>.bak`（同一编辑会话只备份一次，见 sftpSaveText）
  @State sftpBackupDone: boolean = false;
  private sftpBackupReqId: number = -1;
  // 双击入口标记：远端判定该文件非文本/超出编辑器上限时，自动回退为下载
  private editorAutoFallback: boolean = false;
  // ── 远端图片查看器 ──────────────────────────────────────────────────────
  // 双击图片：先落到沙箱缓存文件再交给 ImageKit 解码。不走 base64 回传是因为
  // 大图的 base64 字符串会整块压进 JS 堆，而缓存文件路径可以只按需解码。
  @State showSftpImageViewer: boolean = false;
  @State sftpImageName: string = '';
  @State sftpImagePath: string = '';
  @State sftpImageSize: number = 0;
  @State sftpImageMtime: number = 0;
  @State sftpImageLoading: boolean = false;
  @State sftpImageError: string = '';
  // 显示倍率：1 = 适应窗口；>1 放大后在剪裁容器内滚动查看
  @State sftpImageZoom: number = 1;
  // 已解码的位图（同 wallpaperPixelMap：@State 持有 PixelMap，赋值即触发重绘）
  @State sftpImagePixmap: image.PixelMap | null = null;
  private sftpImageReqId: number = -1;     // quickSftpDownload 返回的 requestId
  private sftpImageCachePath: string = ''; // 沙箱缓存文件，关闭查看器时删除
  // 头字节嗅探（扩展名缺失或不可信时启用）
  private sniffReqId: number = -1;
  private sniffTarget: SftpEntry | null = null;
  private highlighter: SyntaxHighlighter = new SyntaxHighlighter();
  private sftpHlScroll: Scroller = new Scroller();
  private sftpEditorCtrl: TextAreaController = new TextAreaController();
  // ── 远端文本编辑器：查找替换 / 行定位 ──────────────────────────────────
  @State sftpSearchOpen: boolean = false;
  @State sftpSearchQuery: string = '';
  @State sftpReplaceQuery: string = '';
  @State sftpMatchCount: number = 0;
  @State sftpMatchIndex: number = 0;      // 1-based，仅用于显示「第 x/y 处」
  @State sftpGotoLineText: string = '';   // 「跳转到行」输入
  @State sftpCaretLine: number = 1;
  @State sftpCaretCol: number = 1;
  @State sftpLineCount: number = 1;
  private sftpMatches: number[] = [];     // 命中位置（offset）
  private sftpLineStarts: number[] = [0]; // 每行起始 offset
  // 内容变化后行索引失效，下次用到时再重建（避免每次按键都做整文遍历）
  private sftpLineIndexDirty: boolean = true;
  @State hoveredName: string = '';
  @State hoveredTree: string = '';

  // ── 会话管理 ───────────────────────────────────────────────────────────
  @State sessions: Session[] = [];
  @State extraGroups: string[] = [];
  @State collapsedGroups: string[] = [];
  @State showSessionDialog: boolean = false;
  private editingSession: Session | null = null;
  // 通用文本输入弹窗（新建/重命名分组、标签重命名）
  @State showTextInput: boolean = false;
  private textInputTitle: string = '';
  private textInputInitial: string = '';
  private textInputMode: string = '';
  private textInputTarget: string = '';

  // 标签上下文菜单
  @State ctxTabId: string = '';
  // 终端长按菜单（粘贴 / 复制选区）
  @State showTermMenu: boolean = false;
  // 关于弹窗（logo + 名称/版本 + 介绍 + 开源链接 + 许可证）
  @State showAbout: boolean = false;
  // 界面设置弹窗（左侧分类列表 + 右侧内容区，内容开发中）
  @State showUIPrefs: boolean = false;
  // SSH 密钥管理弹窗（顶部工具栏钥匙按钮入口）
  @State showKeys: boolean = false;
  // 设置弹窗打开时定位到的分类（-1 = 默认「字体」；侧栏 AI 面板的「设置」置为 9 = AI 助手）
  @State uiPrefSel: number = -1;
  // AI 助手（终端选中内容 → 大模型）
  private aiSettings: AiSettings = new AiSettings();
  @State aiMenuActions: AiCustomAction[] = [];
  @State showAiResult: boolean = false;
  @State aiBusy: boolean = false;
  // AI 配置是否可用。必须用 @State 而不是每次 build 里现算 aiChatReady()：
  // aiSettings 是普通字段（不可观测），用户在设置里补完 API Key 后如果只有它变化，
  // 界面不会重绘，侧栏「AI 对话」就会一直挂着「去设置里配置」的提示。
  @State aiReady: boolean = false;
  @State aiHint: string = 'AI 助手尚未配置';
  @State aiActionName: string = '';
  @State aiQuestion: string = '';
  @State aiAnswer: string = '';
  @State aiReasoning: string = '';  // 推理模型的思考过程（弹窗里默认折叠）
  @State aiError: string = '';
  @State aiModelLabel: string = '';
  // 已完成的轮次（多轮追问）。当前轮仍旧走上面那组扁平状态：流式期间只有它在变，
  // 会话数组保持不动，省掉每个刷新周期对整段会话的深拷贝。
  @State aiTurns: AiTurn[] = [];
  private aiCurPrompt: string = '';        // 当前轮实际发给模型的内容
  private aiAttachedContext: string = '';  // 打开自由问答时挂载的终端选中内容（仅首轮附带）
  private aiInterrupted: boolean = false;  // 当前轮是否被「停止生成」打断
  private aiStream: HttpStream | null = null;   // 当前流式请求，关闭面板时中断
  private aiReqSeq: number = 0;                 // 请求序号：丢弃过期回调
  private aiPending: string = '';               // 待刷入界面的正文增量
  private aiReasoningPending: string = '';      // 待刷入界面的思考增量
  private aiFlushTimer: number = -1;            // 刷新节流定时器
  @State cursorPickerOpen: boolean = false; // 光标颜色选择面板

  // ── 布局状态 ───────────────────────────────────────────────────────────
  @State showTerminal: boolean = true;
  @State fileTab: number = 0; // 0=Files 1=收藏 2=Tunnels
  @State showMonitor: boolean = false;
  // Docker 容器管理弹窗（由监控面板或右键菜单打开）
  @State showDocker: boolean = false;
  @State dockerTab: number = DockerTab.CONTAINERS;
  // 隧道（端口转发）添加对话框表单
  @State showTunnelDialog: boolean = false;
  @State tunnelKind: string = 'L';
  @State tunnelListen: string = '';
  @State tunnelTarget: string = '';
  @State tunnelName: string = '';
  // 三栏布局折叠状态（左侧快速连接 / 右侧运行状态 / 下方文件模块）
  // 左侧功能栏（Activity Bar）当前选中的功能页：会话 / 文件 / 监控 / AI。
  // 决定左侧栏渲染哪个面板；侧栏折叠不影响它，展开后仍回到上次那页。
  @State activityTab: string = ACT_SESSION;
  @State sidebarCollapsed: boolean = false;
  @State monitorCollapsed: boolean = false;
  // ── 加速卡 / 容器监控开关（设置-侧栏，Preferences 持久化）────────────────
  // 这两个开关决定「采不采」，而不只是「画不画」：
  //   · 关掉 → 连探测都不发（未选中的分段不会拼进远端脚本），弱机/普通 VPS 零成本；
  //   · 打开 → 每轮采集，但真正显示与否还要过一遍首轮的「能力嗅探」（见 pollMonitor）：
  //     远端没有 GPU/NPU 或没有 docker 时对应区块永久隐藏，避免常驻一块永远空着的版面。
  // 用户若在开关上手动打开，视为「强制显示」，此时不再依赖嗅探结果。
  // 默认关闭：这两项采集都要在远端跑较重的脚本（nvidia-smi / npu-smi / docker ps），
  // 而多数会话根本用不上，「默认开 + 靠嗅探自我关停」仍然会在首轮白跑一遍。
  // 注意容器例外：容器监控关着只表示「不后台轮询」，左侧栏「容器」页照样能用（按需取数）。
  @State accelMonitorEnabled: boolean = false;
  @State containerMonitorEnabled: boolean = false;

  @State sftpCollapsed: boolean = false;
  @State rdpPopup: boolean = false;           // RDP 桌面全屏视图（连接成功自动打开）
  @State rdpSideOpen: boolean = false;        // 右侧滑出工具条（可滑动显隐）

  // ── RDP 远程桌面（独立弹窗，XComponent + GL 原生渲染，不占用标签页）──────
  @State rdpSession: Session | null = null;   // 当前 RDP 会话配置
  @State rdpConnected: boolean = false;        // 是否已连接
  @State rdpStatus: string = '未连接';          // 连接状态文本
  @State rdpState: RdpState = new RdpState();  // 运行时状态（sessionId/state/message）
  @State rdpProbe: RdpCertProbe | null = null; // 待用户确认的证书预检结果
  @State showRdpCert: boolean = false;
  @State rdpMuted: boolean = false;            // 远端音频静音状态
  @State rdpShowStats: boolean = false;         // 性能监视悬浮面板显隐
  @State rdpStatsData: RdpRenderStats = EMPTY_RDP_RENDER_STATS; // 性能监视采样数据（1s）
  @State rdpHudW: number = 0;                   // 悬浮面板可用宽（vp，拖动钳制用）
  @State rdpHudH: number = 0;                   // 悬浮面板可用高（vp）
  @State rdpSideDragDx: number = 0;             // 右侧工具条拖动位移（vp，跟手拖动量）
  @State rdpSideDragging: boolean = false;      // 右侧工具条是否正在拖动（拖动中禁用动画）
  @State vncDisplay: VncDisplaySnapshot = EMPTY_VNC_DISPLAY; // VNC 多显示器布局与当前显示区域
  private rdpXc: XComponentController = new XComponentController(); // XComponent 控制器
  private rdpRenderer: number = 0;             // 原生 GL 渲染器句柄（>0 有效）
  private rdpSurfaceId: string = '';           // 当前 XComponent SurfaceId
  private rdpSurfaceW: number = 0;             // Surface 像素宽（getRendererViewport 映射用）
  private rdpSurfaceH: number = 0;
  private rdpPendingCfg: Object | null = null; // 证书确认后待发起的连接参数（RDP / VNC 共用）
  private rdpViewW: number = 0;   // RDP 视图组件尺寸（vp，坐标映射用）
  private rdpViewH: number = 0;
  private rdpLastX: number = 0;   // 最近一次指针位置（滚轮事件无坐标，用上次位置）
  private rdpLastY: number = 0;
  private rdpWheelAccum: number = 0; // 触摸板轴位移累计（折算滚轮格数，避免高频事件刷爆远端）
  private rdpBtnDown: string = ''; // 当前按下的鼠标按钮（touch 映射）
  private rdpTouchId: number = -1; // 活动触点 id
  private rdpCtrlDown: boolean = false; // RDP 键盘 Ctrl 修饰键状态（Ctrl+V 剪贴板粘贴用）
  private rdpClipTimer: number = -1; // 本地剪贴板 ↔ RDP 远端同步定时器
  private rdpRemoteClipGuard: number = 0; // 远端写入本地剪贴板后的防回环截止时间
  private rdpClipReadWarned: boolean = false; // 本地剪贴板读取受限已告警（避免刷日志）
  private rdpInputAckTimer: number = -1; // 输入几何栅栏观察定时器（DesktopResize 后重新放行指针）
  private rdpLastViewW: number = 0; // RDP 视图上次宽度（动态分辨率触发用）
  private rdpLastViewH: number = 0; // RDP 视图上次高度
  private rdpReqW: number = 0;      // 已向远端请求的桌面物理分辨率（resize 去重用）
  private rdpReqH: number = 0;
  private rdpBindTimer: number = -1; // 渲染器绑定重试定时器（Surface 就绪竞态兜底）
  private rdpStatsTimer: number = -1; // 渲染统计采样定时器

  // ── 终端渲染 ───────────────────────────────────────────────────────────
  private frame: ScreenFrame = new ScreenFrame();
  private canvasW: number = 800;
  private canvasH: number = 480;
  private cellW: number = 9.6;
  private cellH: number = 21; // 20px 字体配 21px 行高（20px 字形在 17px 行高内会重叠）
  private cursorVisible: boolean = true;
  private lastResize: number = 0;
  private lastSentCols: number = 0;
  private lastSentRows: number = 0;
  private pendingResizeTimer: number = -1;
  private ctrlDown: boolean = false;
  private shiftDown: boolean = false;
  private altDown: boolean = false;
  private lastCtrlTime: number = 0;
  private lastShiftTime: number = 0;
  private lastAltTime: number = 0;
  // ── 划选状态（可视屏网格坐标）──
  private selStartRow: number = -1;
  private selStartCol: number = -1;
  private selEndRow: number = -1;
  private selEndCol: number = -1;
  private selMoved: boolean = false;
  private lastTapTime: number = 0;
  private lastTapRow: number = -1;
  private lastTapCol: number = -1;
  // 应用内剪贴板回退：模拟器 PasteboardService 不落盘（setData 成功、读回为空），
  // 系统剪贴板为空时用最近一次复制内容粘贴，真机上走系统剪贴板
  private lastCopied: string = '';
  // VNC(RFB) 剪贴板字节编码：规范定义是 ISO-8859-1，中文服务端（Windows cp936）实际用
  // GB18030。默认按 GB18030 处理，一旦收到能严格解码为 UTF-8 的非 ASCII 负载就自动切换。
  private vncClipboardEncoding: string = 'gb18030';
  // ── 滚轮回看（terminal-scroll / scrollbar）──────────────
  private scrollbarDragging: boolean = false; // 滚动条拖动中（Down 命中 track 后 Move 直接映射 offset）
  private scrollPanLast: number = 0; // 双指滑动上次 offsetY
  // 终端边界回弹（自绘弹性动画）：overscrollY 为视觉偏移（负=顶部回弹方向）
  private overscrollY: number = 0;
  private overscrollAnim: number = -1;
  private overscrollFired: boolean = false; // 本次连续超界已回弹过（滑回界内才重置）
  // 终端重绘节流：find / 等高频输出时合并同一批事件，避免每 chunk 全量重绘卡死
  private drawPending: boolean = false;

  // ── 连接测试 ─────────────────────────────────────────────────────────────
  // 本机流量采样（statistics API，2s 周期）
  private statTimer: number = -1;
  private statPrev: number[] = [0, 0];
  private statPrevTick: number = 0;
  // 远端运行状态轮询（quickterm：监控 2s / 进程 3s）
  private monitorTimer: number = -1;
  private testSid: string = ''; // '' 空闲；'pending' 测试中；否则为实际 session id
  private testResolve: ((msg: string) => void) | null = null;
  private testTimer: number = -1;

  // 全屏沉浸：顶部状态栏避让高度（vp，QuickAbility 启动时写入）
  @StorageProp('topAvoidVp') topAvoidVp: number = 0;

  // ── 终端外观偏好（设置-字体分类；Preferences 持久化）────────────────────
  @State termFontPx: number = 20;      // 终端字体大小
  @State termLineSpacing: number = 100; // 终端行距百分比（50~200）
  @State termBoldNormal: boolean = false; // 普通输出使用加粗字重
  @State cursorStyle: string = 'block';   // block | bar | underline
  @State cursorColorHex: string = '#D4D4D4';
  @State pasteConfirmMulti: boolean = true;    // 确认多行粘贴（发送前弹确认）
  @State pasteExtraShortcuts: boolean = true;  // 额外粘贴快捷键（Ctrl+Alt+V/Shift+Insert/中键）
  @State pasteConfirmText: string = '';        // 非空 = 多行粘贴确认弹窗待确认内容
  @State rendererFps: number = 0;              // 终端重绘帧率限制（0=自动，30/60 限帧省电）
  @State wallpaper: string = 'img:ms_cyan';    // none | 渐变预设 id（见 model/Wallpaper.ets）| color:#hex | img:* | custom
  @State wallpaperOpacity: number = 90;        // 壁纸遮罩透明度%（壁纸透过终端背景的程度）
  @State dialogOpacity: number = 30;           // 弹窗面板不透明度%（底色 alpha，叠加背景模糊）
  @State dockOpacity: number = 65;             // dock 活动栏不透明度%（独立设置）
  @State termThemeKey: string = 'github-dark';  // 终端配色主题（ANSI 16 色 + 默认前景）
  @State customWallpaperPath: string = '';     // 自定义壁纸（应用沙箱路径）
  @State wallpaperDominant: string = '#1b1d23'; // 壁纸平均主色（沉浸式蒙层基色）
  @State wallpaperPixelMap: image.PixelMap | null = null; // 自定义壁纸像素图（重启后异步加载）
  // 壁纸蒙层色：内容三栏的半透明底色（有壁纸时壁纸从其下透出）
  @StorageProp('wallpaperTint') wallpaperTint: string = T_BG_ROOT;
  // 弹窗面板/侧栏色（跟随壁纸主色派生；由 syncWallpaperTint 写入）
  @StorageProp('dialogPanel') dialogPanel: string = COL_PANEL;
  @StorageProp('dialogSidebar') dialogSidebar: string = COL_SIDEBAR;
  private uiPrefStore: dataPreferences.Preferences | null = null;

  // 壁纸蒙层色写入 AppStorage（沉浸式适配壁纸颜色）：
  //   渐变预设 = 预设基色 + alpha(遮罩%)；图片 = 主色 + alpha(遮罩%)；
  //   自定义 = 采样主色 + alpha；无壁纸 = 不透明根色。
  //   ArkUI 8 位颜色为 #AARRGGBB（alpha 在前）
  // 壁纸主色（派生弹窗面板色用）：渐变预设取基色，图片壁纸取基色，自定义取采样主色
  private wallpaperBaseColor(): string {
    const preset = wallpaperPresetOf(this.wallpaper);
    if (preset !== null) {
      return preset.base;
    }
    if (this.wallpaper === 'img:ms') {
      return '#1c2942';
    }
    if (this.wallpaper === 'img:miku') {
      return '#e89aa8';
    }
    if (this.wallpaper === 'img:miku_cp') {
      return '#1c3048';
    }
    if (this.wallpaper === 'img:ms_cyan') {
      return '#143840';
    }
    if (this.wallpaper === 'img:ms_purple') {
      return '#241a44';
    }
    if (this.wallpaper === 'img:win') {
      return '#1e3a5f';
    }
    if (this.wallpaper === 'custom' && this.wallpaperDominant.length >= 7) {
      return this.wallpaperDominant;
    }
    return '';
  }

  // 主色 → 深色面板（保持色相、压缩亮度，保证与浅色文字的对比度）
  private derivePanel(base: string, k: number, add: number): string {
    const ch = (i: number): number => Math.min(255, Math.round(parseInt(base.substring(i, i + 2), 16) * k + add));
    const h = (v: number): string => v.toString(16).padStart(2, '0');
    return '#' + h(ch(1)) + h(ch(3)) + h(ch(5));
  }

  // 弹窗面板色 → 半透明版：统一走 Theme.withAlpha（原先 Index 自带一份同名副本，
  // 与 PasteConfirmDialog / MonitorDialog / FilePropsDialog 三处重复，P2 收敛为一份）。
  // 面板本身的不透明度合成已移进 DialogShell；这里只服务浮层菜单与终端搜索栏。

  private syncWallpaperTint(): void {
    let tint = T_BG_ROOT;
    const a = Math.round((100 - Math.min(100, Math.max(0, this.wallpaperOpacity))) * 2.55)
      .toString(16).padStart(2, '0');
    // 渐变预设：基色 + alpha(遮罩)，壁纸层渐变得以透出
    const preset = wallpaperPresetOf(this.wallpaper);
    if (preset !== null) {
      tint = '#' + a + preset.base.substring(1);
    } else if (this.wallpaper === 'img:ms') {
      tint = '#' + a + '1c2942';
    } else if (this.wallpaper === 'img:miku') {
      tint = '#' + a + 'e89aa8';
    } else if (this.wallpaper === 'img:miku_cp') {
      tint = '#' + a + '1c3048';
    } else if (this.wallpaper === 'img:ms_cyan') {
      tint = '#' + a + '143840';
    } else if (this.wallpaper === 'img:ms_purple') {
      tint = '#' + a + '241a44';
    } else if (this.wallpaper === 'img:win') {
      tint = '#' + a + '1e3a5f';
    } else if (this.wallpaper === 'custom' && this.wallpaperDominant.length >= 7) {
      tint = '#' + a + this.wallpaperDominant.substring(1);
    } else if (this.wallpaper.startsWith('color:')) {
      tint = this.wallpaper.substring(6);
    }
    // 'none' 保持不透明根色
    AppStorage.setOrCreate('wallpaperTint', tint);
    // 弹窗面板/侧栏色：跟随壁纸主色派生（沉浸式适配）
    const base = this.wallpaperBaseColor();
    const panel = base !== '' ? this.derivePanel(base, 0.22, 14) : COL_PANEL;
    const sidebar = base !== '' ? this.derivePanel(base, 0.16, 10) : COL_SIDEBAR;
    AppStorage.setOrCreate('dialogPanel', panel);
    AppStorage.setOrCreate('dialogSidebar', sidebar);
    // 弹窗面板底色：这里只下发「基准色」，「不透明度」单独下发（dialogOpacity），
    // 由各弹窗用 withAlpha(base, opacity) 现场合成。
    // P2 之前此处额外下发过已合成的 dialogPanelBlur / dialogHeaderBlur，
    // 于是「在 Index 合成」与「在弹窗内合成」两套并行管线长期共存、行为不一致；
    // 现已统一为「基准色 + 不透明度」一套（外壳 DialogShell 同理）。
    AppStorage.setOrCreate('dialogOpacity', this.dialogOpacity);
    // dock 活动栏不透明度：独立设置项（不再与弹窗透明度绑定）
    AppStorage.setOrCreate('dockOpacity', this.dockOpacity);
  }

  // 当前壁纸是否为图片类（遮罩滑条仅图片壁纸时生效；纯色壁纸无需遮罩）
  isWallpaperImage(): boolean {
    return this.wallpaper.startsWith('img:') || this.wallpaper === 'custom';
  }

  loadTermPrefs(): void {
    try {
      const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
      this.uiPrefStore = dataPreferences.getPreferencesSync(ctx, { name: 'uiprefs' });
      this.termFontPx = this.uiPrefStore.getSync('termFontPx', 20) as number;
      this.termLineSpacing = this.uiPrefStore.getSync('termLineSpacing', 100) as number;
      this.termBoldNormal = this.uiPrefStore.getSync('termBoldNormal', false) as boolean;
      this.cursorStyle = this.uiPrefStore.getSync('cursorStyle', 'block') as string;
      this.cursorColorHex = this.uiPrefStore.getSync('cursorColorHex', '#D4D4D4') as string;
      this.pasteConfirmMulti = this.uiPrefStore.getSync('pasteConfirmMulti', true) as boolean;
      this.pasteExtraShortcuts = this.uiPrefStore.getSync('pasteExtraShortcuts', true) as boolean;
      this.rendererFps = this.uiPrefStore.getSync('rendererFps', 0) as number;
      const savedWallpaper = this.uiPrefStore.getSync('wallpaper', 'img:ms_cyan') as string;
      // 旧纯色预设 id（light/dark/fantasy/ms）迁移为新的渐变预设
      this.wallpaper = migrateWallpaperId(savedWallpaper);
      this.wallpaperOpacity = this.uiPrefStore.getSync('wallpaperOpacity', 48) as number;
      this.dialogOpacity = this.uiPrefStore.getSync('dialogOpacity', 30) as number;
      this.dockOpacity = this.uiPrefStore.getSync('dockOpacity', 65) as number;
      this.termThemeKey = this.uiPrefStore.getSync('termThemeKey', 'github-dark') as string;
      setTermThemeByKey(this.termThemeKey);
      this.notifyOnDone = this.uiPrefStore.getSync('notifyOnDone', true) as boolean;
      // 监控阈值告警（设置面板「通知」分类）：三项默认都是 90%
      this.alertEnabled = this.uiPrefStore.getSync('alertEnabled', false) as boolean;
      // 早期版本 CPU 默认 85%，把「还是旧默认值」的一次性抬到 90；手调过的原样保留
      const savedAlertCpu = this.uiPrefStore.getSync('alertCpu', 90) as number;
      this.alertCpu = savedAlertCpu === 85 ? 90 : savedAlertCpu;
      if (savedAlertCpu === 85) {
        this.uiPrefStore.putSync('alertCpu', 90);
      }
      this.alertMem = this.uiPrefStore.getSync('alertMem', 90) as number;
      this.alertDisk = this.uiPrefStore.getSync('alertDisk', 90) as number;
      // 录制偏好（设置面板「录制」分类）
      this.recAutoStart = this.uiPrefStore.getSync('recAutoStart', false) as boolean;
      this.recRawMode = this.uiPrefStore.getSync('recRawMode', false) as boolean;
      this.recTimestamps = this.uiPrefStore.getSync('recTimestamps', true) as boolean;
      this.recIoLabels = this.uiPrefStore.getSync('recIoLabels', true) as boolean;
      this.recSessionMeta = this.uiPrefStore.getSync('recSessionMeta', false) as boolean;
      this.recRotation = this.uiPrefStore.getSync('recRotation', 'session') as string;
      this.recRotationMb = this.uiPrefStore.getSync('recRotationMb', 8) as number;
      this.recPathTemplate = this.uiPrefStore.getSync('recPathTemplate', '') as string;
      // 文本高亮规则：首次无数据时写入预设
      const savedHl = this.uiPrefStore.getSync('highlightRules', '') as string;
      if (savedHl.length > 0) {
        try {
          this.highlightRules = JSON.parse(savedHl) as HighlightRule[];
        } catch (e) {
          this.highlightRules = defaultHighlightRules();
          }
      } else {
        this.highlightRules = defaultHighlightRules();
        try {
          this.uiPrefStore.putSync('highlightRules', JSON.stringify(this.highlightRules));
        } catch (e) {
          }
      }
      // 三栏折叠状态持久化（默认都展开显示）
      this.sidebarCollapsed = this.uiPrefStore.getSync('sidebarCollapsed', false) as boolean;
      // 左侧功能栏停留页（默认「会话」）
      this.activityTab = this.uiPrefStore.getSync('activityTab', ACT_SESSION) as string;
      this.monitorCollapsed = this.uiPrefStore.getSync('monitorCollapsed', false) as boolean;
      // 加速卡 / 容器监控开关（默认关：要用的用户在设置里自行打开，打开后首轮自动探测）
      this.accelMonitorEnabled = this.uiPrefStore.getSync('accelMonitor', false) as boolean;
      this.containerMonitorEnabled = this.uiPrefStore.getSync('containerMonitor', false) as boolean;
      this.sftpCollapsed = this.uiPrefStore.getSync('sftpCollapsed', false) as boolean;
      this.customWallpaperPath = this.uiPrefStore.getSync('customWallpaperPath', '') as string;
      // 壁纸恢复完成后再刷新蒙层/弹窗派生色（否则启动时蒙层为不透明根色，壁纸被盖住）
      this.syncWallpaperTint();
    } catch (e) {
      hilog.error(DOMAIN, 'quickcore', 'loadTermPrefs err: %{public}s', JSON.stringify(e));
    }
  }

  saveTermPrefs(): void {
    if (!this.uiPrefStore) {
      return;
    }
    try {
      this.uiPrefStore.putSync('termFontPx', this.termFontPx);
      this.uiPrefStore.putSync('termLineSpacing', this.termLineSpacing);
      this.uiPrefStore.putSync('termBoldNormal', this.termBoldNormal);
      this.uiPrefStore.putSync('cursorStyle', this.cursorStyle);
      this.uiPrefStore.putSync('cursorColorHex', this.cursorColorHex);
      this.uiPrefStore.putSync('pasteConfirmMulti', this.pasteConfirmMulti);
      this.uiPrefStore.putSync('pasteExtraShortcuts', this.pasteExtraShortcuts);
      this.uiPrefStore.putSync('rendererFps', this.rendererFps);
      this.uiPrefStore.putSync('wallpaper', this.wallpaper);
      this.uiPrefStore.putSync('wallpaperOpacity', this.wallpaperOpacity);
      this.uiPrefStore.putSync('dialogOpacity', this.dialogOpacity);
      this.uiPrefStore.putSync('dockOpacity', this.dockOpacity);
      this.uiPrefStore.putSync('termThemeKey', this.termThemeKey);
      this.uiPrefStore.putSync('notifyOnDone', this.notifyOnDone);
      this.uiPrefStore.putSync('alertEnabled', this.alertEnabled);
      this.uiPrefStore.putSync('alertCpu', this.alertCpu);
      this.uiPrefStore.putSync('alertMem', this.alertMem);
      this.uiPrefStore.putSync('alertDisk', this.alertDisk);
      this.uiPrefStore.putSync('recAutoStart', this.recAutoStart);
      this.uiPrefStore.putSync('recRawMode', this.recRawMode);
      this.uiPrefStore.putSync('recTimestamps', this.recTimestamps);
      this.uiPrefStore.putSync('recIoLabels', this.recIoLabels);
      this.uiPrefStore.putSync('recSessionMeta', this.recSessionMeta);
      this.uiPrefStore.putSync('recRotation', this.recRotation);
      this.uiPrefStore.putSync('recRotationMb', this.recRotationMb);
      this.uiPrefStore.putSync('recPathTemplate', this.recPathTemplate);
      this.uiPrefStore.putSync('sidebarCollapsed', this.sidebarCollapsed);
      this.uiPrefStore.putSync('activityTab', this.activityTab);
      this.uiPrefStore.putSync('monitorCollapsed', this.monitorCollapsed);
      this.uiPrefStore.putSync('accelMonitor', this.accelMonitorEnabled);
      this.uiPrefStore.putSync('containerMonitor', this.containerMonitorEnabled);
      this.uiPrefStore.putSync('sftpCollapsed', this.sftpCollapsed);
      this.uiPrefStore.putSync('customWallpaperPath', this.customWallpaperPath);
      this.syncWallpaperTint();
      this.uiPrefStore.flush();
    } catch (e) {
      hilog.error(DOMAIN, 'quickcore', 'saveTermPrefs err: %{public}s', JSON.stringify(e));
    }
  }

  // 应用外观偏好：重算格子尺寸 → 同步 PTY 尺寸 → 重绘
  applyTermPrefs(): void {
    this.termFontPx = Math.min(32, Math.max(10, Math.round(this.termFontPx)));
    this.termLineSpacing = Math.min(200, Math.max(50, Math.round(this.termLineSpacing / 10) * 10));
    try {
      this.context.font = this.termFontPx + 'px monospace';
      this.cellW = this.context.measureText('M').width;
    } catch (e) {
    }
    this.cellH = Math.max(10, Math.round(this.termFontPx * 1.05 * this.termLineSpacing / 100));
    this.saveTermPrefs();
    this.onTerminalResize();
    this.draw();
  }

  aboutToDisappear(): void {
    // 页面销毁时释放录制计时器，避免定时器句柄泄漏
    this.stopRecTick();
    // 资产统计是 5 秒合并写盘的，退出前强制落一次，避免丢掉最后一小段计数
    AssetStats.flushNow();
  }

  aboutToAppear(): void {
    testNapi.setEventCallback((sid: number, type: number, data: Uint8Array): void => {
      this.onEvent(sid, type, data);
    });
    // 注意：AI 配置不能在这里读。其中的 API Key 是加密落盘的，而主密钥要等
    // 下面 credentialInit 才就绪；读早了 Key 会恒为空串，界面就会把「已配置」
    // 误判成「未配置」。真正的加载放在 credentialInit 之后。
    // quickterm 后端事件回调（真机验证）：(event, payload) 字符串对
    testNapi.quickSetEventCallback((event: string, payload: string): void => {
      this.onQuickEvent(event, payload);
    });
    // RDP（FreeRDP 原生后端）连接状态回调：sessionId / state / message。
    // 逐帧数据不经 ArkTS，直接由原生回调投递到 XComponent 上的 GL 渲染器。
    testNapi.rdpSetEventCallback((sid: number, state: number, message: string): void => {
      this.onRdpState(sid, state, message);
    });
    const ctx = this.getUIContext().getHostContext();
    if (ctx) {
      // 初始化凭据加密主密钥（filesDir/.credkey），load 前必须就绪以便解密
      testNapi.credentialInit(ctx.filesDir);
      // 载入 AI 助手配置（决定终端右键菜单是否显示 AI 动作、侧栏对话是否就绪）；
      // 菜单每次打开时也会刷新一次，见右键/长按处理。
      this.reloadAiSettings();
      // quickterm 后端初始化：配置目录 + 日志目录
      testNapi.quickInit(ctx.filesDir, ctx.filesDir + '/logs');
      // 【临时诊断】ssh-diag.log 只存在于应用沙盒（hdc 读不到），倒进 hilog 便于导出分析
      this.startDiagDump(ctx.filesDir + '/logs/ssh-diag.log');
      // ── quickterm 真机验证：填入真实主机信息后取消注释即可测试 SSH 闭环 ──
      // this.quickTest('192.168.1.10', 22, 'root', 'your-password');
      this.sessions = SessionStore.load(ctx);
      // 资产大盘统计：装载历史分桶（登录 / 命令），供「资产」弹窗按区间聚合
      AssetStats.init(ctx);
      this.extraGroups = SessionStore.loadExtraGroups(ctx);
      this.collapsedGroups = SessionStore.loadCollapsed(ctx);
      this.loadTermPrefs();
      if (this.wallpaper === 'custom') {
        this.loadWallpaperPixelMap(); // 重启后异步恢复自定义壁纸
      }
      // 主机在线探测：侧栏红绿点（超时 3s，逐条 EVT_PROBE 回报）
      if (this.sessions.length > 0) {
        const list = this.sessions.map((s: Session): string => s.host + ':' + s.port).join(',');
        testNapi.probeHosts(list);
      }
      // 传输记录启动即加载：设置-下载分类无需先点文件模块「记录」
      this.loadTransfers();
      this.loadSnippets();
      this.loadFavorites();
      // 会话同步：启动时静默检查云端（开启「记住主密码」时自动解锁）
      this.startupCloudCheck();
    }
    // 长命令完成通知：应用后台期间终端输出停止 ≥2.5s → 判定执行完成，发系统通知
    setInterval((): void => {
      const bg = AppStorage.get<boolean>('appInBackground') === true;
      if (!bg) {
        // 回前台：复位，等待下一次后台
        this.bgNotified = false;
        this.bgHadOutput = false;
        return;
      }
      if (!this.notifyOnDone || this.bgNotified || !this.bgHadOutput) {
        return;
      }
      const idle = Date.now() - this.lastTermOutputTick;
      if (this.lastTermOutputTick > 0 && idle >= 2500) {
        this.bgNotified = true;
        this.bgHadOutput = false;
        const conn = this.activeTab.connected && this.isTerminalActive();
        if (!conn) {
          return;
          }
        const title = (this.activeTab.session ? this.activeTab.session.displayHost() : '终端') + ' 命令执行完成';
        const text = `已停止输出 ${Math.round(idle / 1000)} 秒，点击返回查看`;
        notificationManager.publish({
          id: 9001,
          content: {
            notificationContentType: notificationManager.ContentType.NOTIFICATION_CONTENT_BASIC_TEXT,
            normal: { title: title, text: text, additionalText: 'QuickTerm' }
            }
        }).catch((e: BusinessError): void => {
          hilog.error(DOMAIN, 'quickcore', 'notify publish err %{public}d', e.code);
        });
      }
    }, 1000);
    // 首次启动请求通知授权（拒绝则静默，不影响功能）
    notificationManager.requestEnableNotification(
      this.getUIContext().getHostContext() as common.UIAbilityContext).catch((): void => {
    });
    setInterval((): void => {
      this.cursorVisible = !this.cursorVisible;
      if (this.isTerminalActive() && this.activeTab.connected) {
        this.draw();
      }
      // 修饰键状态超时复位：物理键盘偶发 Up 事件丢失导致 ctrl/shift 卡死
      const now = Date.now();
      if (this.ctrlDown && now - this.lastCtrlTime > 3000) {
        this.ctrlDown = false;
      }
      if (this.shiftDown && now - this.lastShiftTime > 3000) {
        this.shiftDown = false;
      }
      if (this.altDown && now - this.lastAltTime > 3000) {
        this.altDown = false;
      }
    }, 500);
    // 定期恢复终端焦点：连接后焦点偶尔被系统/组件抢走
    // （任何含输入框的弹层打开期间必须跳过，否则输入框焦点每 2s 被抢走）
    setInterval((): void => {
      if (this.isTerminalActive() && !this.isRdpActive() && this.activeTab.connected && this.showTerminal
        && !this.hasTextInputLayer()) {
        this.getUIContext().getFocusController().requestFocus('terminal_area');
      }
    }, 2000);
    setTimeout((): void => {
      if (this.isTerminalActive()) {
        this.getUIContext().getFocusController().requestFocus('terminal_area');
      }
      hilog.info(DOMAIN, 'quickcore', 'aboutToAppear ready');
    }, 500);
    // 本机流量采样：设备自身收发字节（statistics API），5s 周期计算速率入历史
    this.statTimer = setInterval((): void => {
      const active = this.tabs.find((t: TermTab): boolean => t.id === this.activeTabId);
      if (!active || active.kind !== 'terminal' || !active.connected) {
        return;
      }
      const now = Date.now();
      statistics.getAllRxBytes().then((rx: number): void => {
        statistics.getAllTxBytes().then((tx: number): void => {
          const dt = (now - this.statPrevTick) / 1000;
          if (this.statPrevTick > 0 && dt > 0.5) {
            const downRate = Math.max(0, (rx - this.statPrev[0]) / dt);
            const upRate = Math.max(0, (tx - this.statPrev[1]) / dt);
            active.localDown = this.fmtRate(downRate);
            active.localUp = this.fmtRate(upRate);
            active.localHistory = active.localHistory.concat(Math.min(1e6, downRate)).slice(-60);
            }
          this.statPrev = [rx, tx];
          this.statPrevTick = now;
        });
      });
    }, 5000);
    // 远端运行状态轮询：活动标签每 2s 采监控、每 3s 采进程（监控栏展开时）。
    // 数据直接写入 tab 的一级属性，MonitorPanel 经 @ObjectLink 直读自动刷新。
    this.monitorTimer = setInterval((): void => {
      const t = this.activeTab;
      if (t.kind !== 'terminal' || !t.connected || t.sessionId === '') {
        return;
      }
      // 监控栏折叠时不采集（省流量）；系统信息 / Docker 弹窗 / 左侧容器页打开时也需数据，故放行
      if (this.monitorCollapsed && !this.showSysInfo && !this.showDocker
        && this.activityTab !== ACT_DOCKER) {
        return;
      }
      const now = Date.now();
      // 每类探测都做在途保护：上一次还没回传就不再发起下一次。
      // 弱机（路由器等）上单条探测可能远慢于轮询间隔，叠发会让远端不断堆积
      // SSH 通道与脚本进程，堆到服务端上限后整条连接会被服务器断开。
      // 兜底时限用于响应丢失（例如重连换了 sessionId）时自行恢复，避免轮询永久卡死。
      // 每个 tick 最多只发起一条探测：三类探测原先会在同一毫秒内一起发出，
      // 在服务端看来就是「关通道 / 开通道」背靠背交替。dropbear ≤ 2024.85 恰好会在
      // 「一个通道打开的同时另一个通道关闭」时命中断言并 abort（2024.86 才修复），
      // OpenWrt 路由器正落在这个区间，于是每轮轮询都可能把连接打断一次再自动重连。
      // 错开后任意两次探测至少相隔一个 tick（本定时器 1s 一跳），服务端只看到稀疏、
      // 不重叠的通道开关。被推迟的那类探测下一跳仍满足时间条件，不会漏采。
      const monitorBusy = t.monitorQuerying && now - t.lastMonitorQuery < MONITOR_INFLIGHT_MS;
      if (!monitorBusy && now - t.lastMonitorQuery >= 2000) {
        t.monitorQuerying = true;
        t.lastMonitorQuery = now;
        hilog.info(DOMAIN, 'probe', 'ISSUE monitor sid=%{public}s', t.sessionId);
        testNapi.quickMonitorQuery(t.sessionId);
        return;
      }
      const procBusy = t.procQuerying && now - t.lastProcQuery < PROC_INFLIGHT_MS;
      if (!procBusy && now - t.lastProcQuery >= 3000) {
        t.procQuerying = true;
        t.lastProcQuery = now;
        hilog.info(DOMAIN, 'probe', 'ISSUE proc sid=%{public}s', t.sessionId);
        testNapi.quickProcQuery(t.sessionId);
        return;
      }
      // 加速卡/容器：采集脚本较重（nvidia-smi / npu-smi / docker ps -a），
      // 折叠期间只在容器相关界面（Docker 弹窗 / 左侧容器页）打开时才继续轮询。
      // 两段已由后端合并为一条通道（一次 exec），故这里只发一条请求，
      // 并用 sections 位掩码告诉后端要采哪几段；回传事件数 = 掩码置位数。
      // 兜底：超过在途上限仍未收齐分段（响应丢失 / 重连换了 sessionId）时把计数清零，
      // 否则 accelPending 会永远 >0，后续的嗅探收尾判断再也等不到「归零」那一刻。
      if (t.accelPending > 0 && now - t.lastAccelQuery >= ACCEL_INFLIGHT_MS) {
        t.accelPending = 0;
      }
      const sections = this.accelSections(t);
      const accelBusy = t.accelPending > 0 && now - t.lastAccelQuery < ACCEL_INFLIGHT_MS;
      if (sections !== 0
        && (!this.monitorCollapsed || this.showDocker || this.activityTab === ACT_DOCKER)
        && !accelBusy && now - t.lastAccelQuery >= 10000) {
        t.lastAccelQuery = now;
        t.accelPending = this.accelSectionCount(sections);
        hilog.info(DOMAIN, 'probe', 'ISSUE accel sid=%{public}s sec=%{public}d sniff=%{public}d',
          t.sessionId, sections, t.accelSniffDone ? 0 : 1);
        // 容器：只有容器界面会显示尺寸，监控栏仅用「运行/总数」与版本号，
        // 故界面未打开时走不带 --size 的轻量采集（--size 要逐容器统计可写层，最慢）。
        const withSize = this.showDocker || this.activityTab === ACT_DOCKER;
        testNapi.quickAccelQuery(t.sessionId, withSize, sections);
        // 本 tick 已发过探测，不再往下走（保持「一个 tick 最多一条探测」的约定）
        return;
      }
      // 左栏容器页：容器监控关着时这一页不会自动刷新，补一次按需探测兜底
      // （启动后就停在这一页、或上一次响应丢了）。30s 节流 —— 它只是兜底，
      // 不是把 tick 变成隐形轮询；要自动刷新请打开「容器监控」开关。
      // 本 tick 已发过一条探测就不再往下走，保持「一个 tick 最多一条探测」的约定。
      if (this.activityTab === ACT_DOCKER && !this.containerMonitorEnabled
        && t.docker === null) {
        this.probeDockerOnce(30000);
        return;
      }
      // 左栏容器页停在资源类页签（镜像/卷/网络/Compose）时补一次按需拉取：
      // 这几页不随监控刷新，若上次退出正停在「镜像」，再进来会一直停在「采集中...」
      if (this.activityTab === ACT_DOCKER && this.dockerTab !== DockerTab.CONTAINERS
        && t.docker !== null && t.docker.available && t.dockerRes === null
        && !t.dockerResQuerying) {
        this.requestDockerResources();
      }
    }, 1000);
  }

  // ── 加速卡 / 容器：采集范围与显隐 ────────────────────────────────────────
  // 这一组判定同时管两件事：发不发探测、画不画区块。二者必须一致 ——
  // 若只在渲染层隐藏，探测仍在每 10s 白跑一轮，正是「感觉没用却还在耗流量」的根源。

  // 本轮该采的分段位掩码；0 表示一段都不该采（调用方整轮跳过，通道都不会开）。
  private accelSections(tab: TermTab): number {
    // 还没完成嗅探时，只要对应开关是开的就先采一轮把结果拿到 —— 否则无从判断该不该显示。
    // 嗅探只做一次（见 finalizeAccelSniff），之后「采不采」由开关 + 嗅探结论共同决定。
    const sniffing = !tab.accelSniffDone;
    const wantAccel = sniffing
      ? this.accelMonitorEnabled
      : (this.accelMonitorEnabled && tab.accelDetected);
    const wantDocker = sniffing
      ? this.containerMonitorEnabled
      : (this.containerMonitorEnabled && tab.dockerDetected);
    let sections = 0;
    if (wantAccel) {
      sections = sections | ACCEL_SEC_ACCEL;
    }
    if (wantDocker) {
      sections = sections | ACCEL_SEC_DOCKER;
    }
    return sections;
  }

  // 掩码里置了几位 = 这一轮会有几个事件回传，据此记在途计数。
  private accelSectionCount(sections: number): number {
    let count = 0;
    if ((sections & ACCEL_SEC_GPU) !== 0) {
      count = count + 1;
    }
    if ((sections & ACCEL_SEC_NPU) !== 0) {
      count = count + 1;
    }
    if ((sections & ACCEL_SEC_DOCKER) !== 0) {
      count = count + 1;
    }
    return count;
  }

  // 首轮采集收齐后给这次「能力嗅探」下结论：远端到底有没有加速卡 / docker。
  // 采到任意一样就立刻认定；一次空采则再给两轮机会（首轮常撞上刚连上时的通道抖动），
  // 仍为空才认定没有 —— 之后这一段不再参与采集，普通 VPS 上等于彻底静默。
  private finalizeAccelSniff(tab: TermTab): void {
    const accel = (tab.gpu !== null && tab.gpu.available && tab.gpu.gpus.length > 0)
      || (tab.npu !== null && tab.npu.available && tab.npu.npus.length > 0);
    const docker = tab.docker !== null && tab.docker.available;
    tab.accelDetected = accel;
    tab.dockerDetected = docker;
    if (accel || docker || tab.accelSniffTries >= ACCEL_SNIFF_MAX_TRIES - 1) {
      tab.accelSniffDone = true;
      return;
    }
    tab.accelSniffTries = tab.accelSniffTries + 1;
  }

  // 加速卡区块（GPU/NPU 卡片）是否显示：开关打开且（已确认有硬件或还在嗅探中）。
  // 嗅探期间保持可见，避免首轮数据到达前后区块闪一下再消失。
  private accelCardsVisible(): boolean {
    const tab = this.activeTab;
    return this.accelMonitorEnabled && (tab.accelDetected || !tab.accelSniffDone);
  }

  // 容器区块是否显示。注意它只影响「监控栏那行摘要」：
  // 左侧功能栏的容器页是一级入口，无论远端有没有 docker 都在（没有则显示引导页）。
  private dockerSectionVisible(): boolean {
    const tab = this.activeTab;
    return this.containerMonitorEnabled && (tab.dockerDetected || !tab.accelSniffDone);
  }

  // 设置里的两个开关：关掉即停止采集。重新打开时把嗅探状态清零重新探测一次 ——
  // 远端刚装好驱动 / docker 时，用户不必重连会话就能等到区块出现，
  // 「关掉再打开」也就是这个功能的「重新探测」入口。
  private setAccelMonitor(on: boolean): void {
    this.accelMonitorEnabled = on;
    if (on) {
      this.rearmAccelSniff(true);
    }
    this.saveTermPrefs();
  }

  private setContainerMonitor(on: boolean): void {
    this.containerMonitorEnabled = on;
    if (on) {
      this.rearmAccelSniff(false);
    }
    this.saveTermPrefs();
  }

  private rearmAccelSniff(resetAccel: boolean): void {
    this.tabs.forEach((t: TermTab): void => {
      t.accelSniffDone = false;
      t.accelSniffTries = 0;
      if (resetAccel) {
        t.accelDetected = false;
      } else {
        t.dockerDetected = false;
      }
    });
    // 立刻催一轮，不必等下一个 10s 窗口。仅在上一轮确实已经收齐时才清零时间戳，
    // 否则会把「在途保护」一并抹掉 —— 弱机上正慢慢跑的探测会被叠发打断。
    const tab = this.activeTab;
    if (tab.sessionId !== '' && tab.accelPending === 0 && Date.now() - tab.lastAccelQuery > 2000) {
      tab.lastAccelQuery = 0;
    }
  }

  isTerminalActive(): boolean {
    return this.activeTab.kind === 'terminal';
  }

  // 是否有「含输入框的浮层」正在打开。
  // 焦点恢复定时器每 2s 会把焦点抢回终端，只要上面叠着任何可输入浮层就必须让路，
  // 否则用户打字途中每 2s 掉一次焦点（中文拼音组合输入时表现为直接断字）。
  // 新增带输入框的弹窗时，务必把它的显隐状态补进这里。
  private hasTextInputLayer(): boolean {
    return this.showSessionDialog || this.showMonitor
      || this.showSftpTextEditor || this.showTextInput || this.showSearchBar
      || this.showSnippets || this.showTransferManager || this.showUIPrefs
      || this.showAiResult || this.showHlDialog || this.showTunnelDialog
      || this.showBatchExec || this.showMfaPrompt || this.showQuickAuth
      || this.showQuickOtp || this.showKeys;
  }

  // 是否有活跃的 RDP 远程桌面会话（独立弹窗，不占用标签页）
  isRdpActive(): boolean {
    return this.rdpSession !== null && this.rdpConnected;
  }

  // 当前远程会话是否为 VNC（RDP/VNC 共用同一套弹窗与渲染管线，少数 RDP 专有能力需按此区分）
  private isVncSession(): boolean {
    return this.rdpSession !== null && this.rdpSession.proto === 'vnc';
  }

  // RDP 全屏期间隐藏系统栏（状态栏+导航栏），退出恢复
  private applyRdpSystemBars(): void {
    try {
      window.getLastWindow(this.getUIContext().getHostContext() as common.UIAbilityContext).then((win: window.Window): void => {
        if (this.rdpPopup) {
          win.setWindowSystemBarEnable([]);
        } else {
          win.setWindowSystemBarEnable(['status', 'navigation']);
        }
      }).catch((e: BusinessError): void => {
        hilog.error(DOMAIN, 'quickcore', 'applyRdpSystemBars failed: %{public}s', JSON.stringify(e));
      });
    } catch (e) {
      hilog.error(DOMAIN, 'quickcore', 'applyRdpSystemBars failed: %{public}s', JSON.stringify(e));
    }
  }

  // 当前任务网速：按分块累计字节的时间差计算（≥0.5s 采样一次，避免抖动）
  private updateTransferSpeed(accBytes: number): void {
    const now = Date.now();
    if (this.speedLastTick > 0) {
      const dt = (now - this.speedLastTick) / 1000;
      if (dt >= 0.5) {
        const rate = Math.max(0, (accBytes - this.speedLastBytes) / dt);
        this.transferSpeed = this.fmtRate(rate);
        this.speedLastTick = now;
        this.speedLastBytes = accBytes;
      }
    } else {
      this.speedLastTick = now;
      this.speedLastBytes = accBytes;
    }
  }

  private resetTransferSpeed(): void {
    this.transferSpeed = '';
    this.speedLastTick = 0;
    this.speedLastBytes = 0;
  }

  // ── 标签页切换：镜像状态双向同步 ────────────────────────────────────────
  flushActive(): void {
    const t = this.activeTab;
    if (t.kind !== 'terminal') {
      return;
    }
    t.status = this.status;
    t.sftpPath = this.sftpPath;
    t.sftpEntries = this.sftpEntries;
    t.selectedNames = this.selectedNames;
    t.tunnels = this.tunnels;
  }

  loadActive(): void {
    const t = this.activeTab;
    this.hoveredName = '';
    this.hoveredTree = '';
    this.selStartRow = -1;
    this.selStartCol = -1;
    this.selEndRow = -1;
    this.selEndCol = -1;
    this.selMoved = false;
    if (t.kind !== 'terminal') {
      return;
    }
    this.status = t.status;
    this.sftpPath = t.sftpPath;
    this.setSftpEntries(t.sftpEntries);
    this.selectedNames = t.selectedNames;
    this.tunnels = t.tunnels;
    this.frame = t.frame;
    this.sftpLoading = false;
    this.rebuildTree();
    // 后台收到过 cd 跟随的标签：面板路径已随 tab.sftpPath 恢复，但 sftpEntries
    // 还是它离开时的旧目录，补一次列目录让两者一致（此处 sftpLoading 已复位，
    // 请求会真正发出；loading 被占则自动入队补发）。
    if (this.cwdStaleTabs.has(t.id)) {
      this.cwdStaleTabs.delete(t.id);
      this.sftpTreeGoto(t.sftpPath);
    }
    setTimeout((): void => {
      this.draw();
      if (t.connected) {
        this.onTerminalResize();
      }
    }, 60);
  }

  switchTab(id: string): void {
    if (id === this.activeTabId) {
      return;
    }
    this.flushActive();
    // 无活动标签（''）：清空中栏镜像状态
    if (id === '') {
      this.activeTab = new TermTab('', 'none', '');
      this.activeTabId = '';
      this.hoveredName = '';
      this.hoveredTree = '';
      this.selStartRow = -1;
      this.selStartCol = -1;
      this.selEndRow = -1;
      this.selEndCol = -1;
      this.frame = new ScreenFrame();
      this.status = '未连接';
      this.setSftpEntries([]);
      this.selectedNames = [];
      this.tunnels = [];
      this.sftpTreeNodes = [];
      this.sftpPath = '/';
      this.termRecording = false;
      this.draw();
      this.refreshEnvBanner();
      return;
    }
    const tab = this.tabs.find((t: TermTab): boolean => t.id === id);
    if (!tab) {
      return;
    }
    this.activeTab = tab;
    this.activeTabId = id;
    this.loadActive();
    this.syncRecordingState();
    this.refreshEnvBanner();
  }

  // ── 连接管理 ───────────────────────────────────────────────────────────
  // 每次点击会话都新建标签（不复用已连接标签）；
  // 新标签追加到标签栏末尾：最早的标签在模块最左（"已连接"行上方），
  // 后续新建的一个一个往后排
  connectSession(s: Session, pendingCmd?: string): TermTab {
    if (s.auth === 'key' && s.keyPath.trim() === '') {
      this.getUIContext().getPromptAction().showToast({ message: '请先在会话设置中填写私钥路径' });
      const dummy = new TermTab(util.generateRandomUUID(true), 'none', s.displayName());
      return dummy;
    }
    // RDP / VNC 走独立弹窗，不占用标签页
    const proto = s.proto || 'ssh';
    if (proto === 'rdp' || proto === 'vnc') {
      this.startRdpConnect(s);
      return new TermTab(util.generateRandomUUID(true), 'none', s.displayName());
    }
    const tab = new TermTab(util.generateRandomUUID(true), 'terminal', s.displayName());
    tab.session = s;
    tab.pendingCmd = pendingCmd ?? '';
    this.tabs = this.tabs.concat(tab);
    this.switchTab(tab.id);
    this.startConnect(tab);
    return tab;
  }

  startConnect(tab: TermTab): void {
    const s = tab.session;
    if (!s || tab.connected) {
      return;
    }
    const proto = s.proto || 'ssh';
    // VNC / RDP 走独立弹窗连接，不占用标签页（兜底：正常流程在 connectSession 已分流）
    if (proto === 'rdp' || proto === 'vnc') {
      this.startRdpConnect(s);
      return;
    }
    tab.sessionId = ''; // quickterm session id 由 session-created 事件回填
    tab.vt = new VtTerminal(80, 24);
    tab.frame = new ScreenFrame();
    tab.connected = false;
    tab.status = '连接中...';
    // 连接中弹窗（Spinner 动画 + 取消）：批量执行时不弹（多台会互相覆盖），失败时切换为失败弹窗
    if (tab.pendingCmd.length === 0) {
      this.connectingName = s.displayName();
      this.showConnecting = true;
      this.showConnectFail = false;
    }
    if (tab.id === this.activeTabId) {
      this.frame = tab.frame;
      this.status = tab.status;
      this.draw();
    }
    if (proto === 'ssh') {
      const cfg = this.buildSshConfig(s, tab.id);
      if (cfg === null) {
        this.getUIContext().getPromptAction().showToast({ message: '私钥读取失败，请检查私钥路径' });
        tab.status = '连接失败';
        if (tab.id === this.activeTabId) {
          this.status = tab.status;
        }
        return;
      }
      hilog.info(DOMAIN, 'quickcore', 'connect auth=%{public}s host=%{public}s user=%{public}s',
        s.auth, s.host, s.user);
      try {
        testNapi.quickCreateSession(JSON.stringify(cfg));
      } catch (e) {
        // NAPI 层可能抛 TypeError 等异常（此前未捕获会导致 jscrash 闪退）
        hilog.error(DOMAIN, 'quickcore', 'quickCreateSession threw: %{public}s', JSON.stringify(e));
        tab.status = '连接失败';
        if (tab.id === this.activeTabId) {
          this.status = tab.status;
        }
        this.tabs = this.tabs.slice();
        this.getUIContext().getPromptAction().showToast({ message: '连接失败: ' + JSON.stringify(e).substring(0, 100) });
        return;
      }
    } else if (proto === 'telnet') {
      // Telnet 连接
      const cfg = this.buildTelnetConfig(s, tab.id);
      hilog.info(DOMAIN, 'quickcore', 'connect telnet host=%{public}s port=%{public}s',
        s.host, s.port);
      try {
        testNapi.quickCreateTelnetSession(JSON.stringify(cfg));
      } catch (e) {
        hilog.error(DOMAIN, 'quickcore', 'quickCreateTelnetSession threw: %{public}s', JSON.stringify(e));
        tab.status = '连接失败';
        if (tab.id === this.activeTabId) {
          this.status = tab.status;
        }
        this.tabs = this.tabs.slice();
        this.getUIContext().getPromptAction().showToast({ message: '连接失败: ' + JSON.stringify(e).substring(0, 100) });
        return;
      }
    } else {
      // 串口连接
      const cfg = this.buildSerialConfig(s, tab.id);
      hilog.info(DOMAIN, 'quickcore', 'connect serial port=%{public}s baud=%{public}d',
        s.portPath, s.baudRate);
      try {
        testNapi.quickCreateSerialSession(JSON.stringify(cfg));
      } catch (e) {
        hilog.error(DOMAIN, 'quickcore', 'quickCreateSerialSession threw: %{public}s', JSON.stringify(e));
        tab.status = '连接失败';
        if (tab.id === this.activeTabId) {
          this.status = tab.status;
        }
        this.tabs = this.tabs.slice();
        this.getUIContext().getPromptAction().showToast({ message: '连接失败: ' + JSON.stringify(e).substring(0, 100) });
        return;
      }
    }
  }

  // 读取私钥文件内容：.enc 后缀解密为内存明文，否则直接读原文（PEM）。
  // 失败返回 ''（调用方负责提示）。
  loadKeyData(keyPath: string): string {
    if (keyPath.trim() === '') {
      return '';
    }
    try {
      const f = fs.openSync(keyPath, fs.OpenMode.READ_ONLY);
      const stat = fs.statSync(f.fd);
      const buf = new ArrayBuffer(stat.size);
      fs.readSync(f.fd, buf);
      fs.closeSync(f.fd);
      const raw = this.decoder.decodeToString(new Uint8Array(buf));
      if (keyPath.endsWith('.enc')) {
        return testNapi.credentialDecrypt(raw) ?? '';
      }
      return raw;
    } catch (e) {
      hilog.error(DOMAIN, 'quickcore', 'load key failed: %{public}s', JSON.stringify(e));
      return '';
    }
  }

  // 构造 quickterm SshConfig（含认证信息）；key 认证读私钥失败返回 null（调用方负责提示）
  buildSshConfig(s: Session, connectionId: string): QuickSshConfig | null {
    let auth: QuickAuth;
    if (s.auth === 'key') {
      const keyData = this.loadKeyData(s.keyPath);
      if (keyData.length === 0) {
        return null;
      }
      auth = { type: 'key', key_data: keyData, passphrase: (s.keyPassphrase ?? '') };
    } else {
      auth = { type: 'password', password: s.password };
    }
    const cfg: QuickSshConfig = {
      name: s.displayName(),
      host: s.host,
      port: parseInt(s.port || '22'),
      username: s.user,
      auth: auth,
      encoding: s.charset.length > 0 ? s.charset : 'UTF-8',
      connection_id: connectionId,
      reconnect_enabled: s.sshReconnect,
      reconnect_max_attempts: s.sshReconnectMaxAttempts > 0 ? s.sshReconnectMaxAttempts : 5,
      reconnect_tmux: s.sshTmuxAttach,
      reconnect_tmux_session: s.sshTmuxSession,
    };
    // 登录后自动执行：命令非空才下发，否则不带该字段（Rust 侧即不执行）
    if (s.postLoginEnabled && s.postLoginCommand.trim().length > 0) {
      cfg.post_login = {
        command: s.postLoginCommand,
        delay_ms: s.postLoginDelayMs > 0 ? s.postLoginDelayMs : 1000,
      };
    }
    return cfg;
  }

  // 构造 quickterm Telnet 配置（snake_case）
  buildTelnetConfig(s: Session, connectionId: string): QuickTelnetConfig {
    const cfg: QuickTelnetConfig = {
      name: s.displayName(),
      host: s.host,
      port: parseInt(s.port || '23'),
      username: s.user,
      password: s.password,
      encoding: s.charset.length > 0 ? s.charset : 'UTF-8',
      connection_id: connectionId,
    };
    return cfg;
  }

  buildSerialConfig(s: Session, connectionId: string): QuickSerialConfig {
    const cfg: QuickSerialConfig = {
      name: s.displayName(),
      port_path: s.portPath,
      baud_rate: s.baudRate > 0 ? s.baudRate : 115200,
      data_bits: s.dataBits > 0 ? s.dataBits : 8,
      stop_bits: s.stopBits > 0 ? s.stopBits : 1,
      parity: s.parity.length > 0 ? s.parity : 'none',
      flow_control: s.flowControl.length > 0 ? s.flowControl : 'none',
      encoding: s.charset.length > 0 ? s.charset : 'UTF-8',
      connection_id: connectionId,
    };
    return cfg;
  }

  // 启动远程桌面独立弹窗连接（不占用标签页）：证书预检 → rdpConnect/vncConnect → XComponent+GL 原生渲染
  startRdpConnect(s: Session): void {
    // 若已有活动远程会话，先关闭旧的
    if (this.rdpState.sessionId > 0) {
      try {
        testNapi.rdpDisconnect(this.rdpState.sessionId);
      } catch (e) {
        // 忽略关闭旧会话异常
      }
    }
    this.releaseRdpRenderer();
    this.stopRdpClipSync();
    this.rdpSession = s;
    this.rdpConnected = false;
    this.rdpStatus = '连接中...';
    this.rdpState = new RdpState();
    this.rdpProbe = null;
    this.rdpPendingCfg = null;
    this.showRdpCert = false;
    this.rdpPopup = false;
    this.rdpSideOpen = false;
    this.rdpReqW = 0;
    this.rdpReqH = 0;
    this.rdpLastViewW = 0;
    this.rdpLastViewH = 0;
    this.connectingName = s.displayName();
    this.showConnecting = true;
    this.showConnectFail = false;
    if (s.proto === 'vnc') {
      this.startVncConnectFlow(s);
      return;
    }
    const cfg = this.buildRdpConfig(s);
    // 连接前证书预检：拿到指纹做 pin；若存在风险（自签名 / 主机名不匹配 / 根不受信任等）
    // 先弹窗让用户确认一次，确认后放开约束再连。
    let probe: RdpCertProbe | null = null;
    try {
      probe = testNapi.rdpProbeCertificate(s.host, cfg.port, s.host) as RdpCertProbe;
    } catch (e) {
      hilog.error(DOMAIN, 'quickcore', 'rdpProbeCertificate threw: %{public}s', JSON.stringify(e));
    }
    if (probe !== null && probe.fingerprintSha256.length > 0) {
      cfg.expectedRdpCertificateFingerprintSha256 = probe.fingerprintSha256;
    }
    if (probe !== null && probe.fingerprintSha256.length > 0 && probe.riskFlags.length > 0) {
      this.rdpProbe = probe;
      this.rdpPendingCfg = cfg;
      this.showRdpCert = true;
      this.showConnecting = false;
      return;
    }
    this.doRdpConnect(cfg);
  }

  // VNC 连接流程：启用 TLS 时先做一次证书预检，风险交由用户确认一次。
  private startVncConnectFlow(s: Session): void {
    const cfg = this.buildVncConfig(s);
    if (s.vncTls) {
      let probe: VncCertProbe | null = null;
      try {
        // 只做 TCP + TLS 握手，不发任何 RFB 字节；服务器未启用 TLS 时探测失败也不阻断后续连接。
        probe = testNapi.vncProbeCertificate(s.host, cfg.port, s.host, 8000) as VncCertProbe;
      } catch (e) {
        hilog.error(DOMAIN, 'quickcore', 'vncProbeCertificate threw: %{public}s', JSON.stringify(e));
      }
      if (probe !== null && probe.ok && probe.fingerprintSha256.length > 0) {
        const pinned = s.vncCertFingerprint.length > 0;
        const changed = pinned && s.vncCertFingerprint !== probe.fingerprintSha256;
        const untrusted = !probe.rootTrusted || probe.hostMismatch;
        if (changed || (untrusted && !pinned)) {
          this.rdpProbe = this.vncProbeAsCertProbe(probe, changed);
          this.rdpPendingCfg = cfg;
          this.showRdpCert = true;
          this.showConnecting = false;
          return;
        }
        cfg.vncExpectedCertificateFingerprintSha256 = probe.fingerprintSha256;
      }
    }
    this.doRdpConnect(cfg);
  }

  // 把 VNC 证书探测结果映射成证书确认弹窗使用的结构（两种协议共用同一个弹窗）
  private vncProbeAsCertProbe(p: VncCertProbe, fingerprintChanged: boolean): RdpCertProbe {
    const risks: string[] = [];
    if (fingerprintChanged) {
      risks.push('证书指纹与已信任的不一致');
    }
    if (!p.rootTrusted) {
      risks.push('证书签发根不受系统信任');
    }
    if (p.hostMismatch) {
      risks.push('证书主机名与地址不匹配');
    }
    const probe: RdpCertProbe = {
      ok: p.ok,
      host: p.host,
      port: p.port,
      serverName: p.serverName,
      commonName: p.commonName,
      subject: p.subject,
      issuer: p.issuer,
      fingerprintSha256: p.fingerprintSha256,
      notBeforeMs: p.notBeforeMs,
      notAfterMs: p.notAfterMs,
      flags: 0,
      rootTrusted: p.rootTrusted,
      hostMismatch: p.hostMismatch,
      errorCode: p.errorCode,
      errorMessage: p.errorMessage,
      preflightStatus: p.ok ? 'ok' : p.errorCategory,
      riskFlags: risks,
    };
    return probe;
  }

  // 真正发起原生连接（证书确认后也会走这里）：按会话协议选择 rdpConnect / vncConnect
  private doRdpConnect(cfg: RdpConnectCfg | VncConnectCfg): void {
    try {
      const isVnc = this.rdpSession !== null && this.rdpSession.proto === 'vnc';
      const sid = isVnc
        ? testNapi.vncConnect(cfg as VncConnectCfg)
        : testNapi.rdpConnect(cfg as RdpConnectCfg);
      if (sid <= 0) {
        this.rdpStatus = '连接失败';
        this.showConnecting = false;
        this.connectFailMsg = isVnc ? 'VNC 连接失败（地址、密码或安全类型不匹配）' : 'RDP 连接参数无效';
        this.showConnectFail = true;
        return;
      }
      this.rdpState.sessionId = sid;
      // 记录连接实际请求的桌面尺寸：后续所有 resize 与之相同则不再触发
      // Reactivation（同尺寸 Reactivation 会让服务器全屏重发并易触发解码坏块）
      this.rdpReqW = cfg.width;
      this.rdpReqH = cfg.height;
      // Surface 可能已经存在（重连 / 弹窗已挂载）→ 直接绑定渲染器并请求关键帧
      this.tryBindRdpRenderer();
    } catch (e) {
      hilog.error(DOMAIN, 'quickcore', 'remote connect threw: %{public}s', JSON.stringify(e));
      this.rdpStatus = '连接失败';
      this.showConnecting = false;
      this.connectFailMsg = '连接失败: ' + JSON.stringify(e).substring(0, 100);
      this.showConnectFail = true;
    }
  }

  // 按应用窗口视口（vp，弹窗全屏覆盖同一窗口 → 比例一致）计算远端桌面分辨率。
  // 保持与视口相同宽高比 → 原生 GL 渲染器等比铺满、无黑边；
  // 像素按屏幕密度换算保证清晰度，最大边限制 1600 控制带宽/渲染负载（流畅优先），
  // 尺寸对齐 4 像素满足 RDP 协议要求。
  private rdpDesktopSize(vwVp: number, vhVp: number): number[] {
    if (vwVp <= 0 || vhVp <= 0) {
      return [1280, 800];
    }
    let density = 1;
    try {
      density = Math.max(1, display.getDefaultDisplaySync().densityDPI / 160);
    } catch (e) {
    }
    const dw = vwVp * density;
    const dh = vhVp * density;
    const scale = Math.min(1, 1600 / Math.max(dw, dh));
    return [Math.max(200, Math.floor(dw * scale / 4) * 4),
      Math.max(200, Math.floor(dh * scale / 4) * 4)];
  }

  // 构造原生 RDP 连接参数（camelCase，对齐 RdpConnectConfig）。
  // 分辨率一律按主窗口视口比例请求（RDP 桌面 = 全屏弹窗，比例一致 → 铺满无黑边）。
  buildRdpConfig(s: Session): RdpConnectCfg {
    const size = (this.menuAreaW > 0 && this.menuAreaH > 0)
      ? this.rdpDesktopSize(this.menuAreaW, this.menuAreaH)
      : [1280, 800];
    const port = parseInt(s.port || '3389');
    const cfg: RdpConnectCfg = {
      host: s.host,
      port: isNaN(port) ? 3389 : port,
      username: s.user,
      password: s.password,
      domain: s.domain,
      width: size[0],
      height: size[1],
      colorDepth: s.rdpColorDepth > 0 ? s.rdpColorDepth : 32,
      codec: 'h264',
      targetServerName: s.host,
      clientHostname: 'QuickTerm',
      rdpAuthMode: 'password',
      rdAudioEnabled: true,
      rdClipboardEnabled: true,
    };
    return cfg;
  }

  // 构造原生 VNC 连接参数（camelCase，对齐 VncConnectConfig）。
  // 分辨率同样按视口比例请求；RFB 服务器会按自己的桌面尺寸回帧，渲染端等比铺满。
  buildVncConfig(s: Session): VncConnectCfg {
    const size = (this.menuAreaW > 0 && this.menuAreaH > 0)
      ? this.rdpDesktopSize(this.menuAreaW, this.menuAreaH)
      : [1280, 800];
    const port = parseInt(s.port || '5900');
    const cfg: VncConnectCfg = {
      host: s.host,
      port: isNaN(port) ? 5900 : port,
      password: s.password,
      width: size[0],
      height: size[1],
      vncTransport: 'direct_tcp',
      vncTls: s.vncTls,
      vncSecurityPolicy: s.vncSecurityPolicy.length > 0 ? s.vncSecurityPolicy : 'trusted_network',
      vncViewOnly: s.vncViewOnly,
      vncClipboardEnabled: s.vncClipboardEnabled,
      vncPreferredEncoding: s.vncPreferredEncoding.length > 0 ? s.vncPreferredEncoding : 'auto',
      vncColorDepth: s.vncColorDepth.length > 0 ? s.vncColorDepth : 'auto',
      vncFrameRateLimit: s.vncFrameRateLimit,
      vncServerName: s.host,
    };
    if (s.vncCertFingerprint.length > 0) {
      cfg.vncExpectedCertificateFingerprintSha256 = s.vncCertFingerprint;
    }
    return cfg;
  }

  // 断开 RDP 会话并关闭桌面弹窗
  private disconnectRdp(): void {
    if (this.rdpState.sessionId > 0) {
      try {
        testNapi.rdpDisconnect(this.rdpState.sessionId);
      } catch (e) {
        // 忽略关闭异常
      }
    }
    this.stopRdpClipSync();
    this.releaseRdpRenderer();
    this.rdpConnected = false;
    this.rdpStatus = '已断开';
    this.rdpState = new RdpState();
    this.rdpProbe = null;
    this.rdpPendingCfg = null;
    this.showRdpCert = false;
    this.rdpPopup = false;
    this.rdpSideOpen = false;
    this.applyRdpSystemBars();
  }

  disconnectActive(): void {
    // RDP 独立弹窗优先
    if (this.isRdpActive()) {
      this.disconnectRdp();
      return;
    }
    if (this.isTerminalActive() && this.activeTab.connected && this.activeTab.sessionId !== '') {
      testNapi.quickDisconnect(this.activeTab.sessionId);
    }
  }

  closeTab(id: string): void {
    const tab = this.tabs.find((t: TermTab): boolean => t.id === id);
    if (!tab) {
      return;
    }
    if (tab.connected || tab.sessionId !== '') {
      testNapi.quickDisconnect(tab.sessionId);
    }
    const arr = this.tabs.filter((t: TermTab): boolean => t.id !== id);
    this.tabs = arr;
    if (this.activeTabId === id) {
      // 切到相邻标签；无标签则回到空窗格
      this.switchTab(arr.length > 0 ? arr[arr.length - 1].id : '');
    }
  }

  duplicateTab(id: string): void {
    const tab = this.tabs.find((t: TermTab): boolean => t.id === id);
    if (tab && tab.session) {
      this.connectSession(tab.session);
    }
  }

  // 释放标签的连接与 SFTP 资源（批量关闭共用）
  releaseTab(tab: TermTab): void {
    // 会话若在录制中，先落盘收尾再断开（stop 由后端完成 flush 并回传文件名）
    if (tab.sessionId !== '' && this.recordingSids.has(tab.sessionId)) {
      testNapi.quickRecStop(tab.sessionId);
      this.recordingSids.delete(tab.sessionId);
      if (tab.sessionId === this.activeTab.sessionId) {
        this.termRecording = false;
      }
    }
    if (tab.connected || tab.sessionId !== '') {
      testNapi.quickDisconnect(tab.sessionId);
    }
  }

  // ── 【临时诊断】把沙盒里的 ssh-diag.log 新增内容倒进 hilog ──────────────
  // 该文件记有每次断线/重连的 close reason、transport_lost、exit_status，
  // 而沙盒路径 hdc 取不到，只能由应用自己转写到 hilog。问题定位后即删。
  private diagLogLength: number = 0;

  private startDiagDump(diagPath: string): void {
    setInterval((): void => {
      try {
        if (!fs.accessSync(diagPath)) {
          return;
        }
        const text = fs.readTextSync(diagPath);
        if (text.length <= this.diagLogLength) {
          return;
        }
        const fresh = text.substring(this.diagLogLength);
        this.diagLogLength = text.length;
        const flat = fresh.replace(/\r?\n/g, ' | ');
        for (let i = 0; i < flat.length; i += 1200) {
          hilog.info(DOMAIN, 'diag', '%{public}s', flat.substring(i, i + 1200));
        }
      } catch (err) {
        // 诊断读取失败不影响主流程
      }
    }, 2000);
  }

  // ── 会话录制 ───────────────────────────────────────────────────────────
  // 落盘位置：应用沙箱 filesDir/recordings（持久化，不会被系统清理缓存），
  // 文件名带会话名与时间戳，避免多会话 / 多次录制互相覆盖。
  private recordingDir(): string {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    return ctx.filesDir + '/recordings';
  }

  // 组装内核录制启动配置（quickRecStartProfile 的请求体）。
  // 文件路径交由内核按 base_path + path_template 生成：旧接口显式传死路径会让
  // 「按天/按大小轮转」与「已存在文件策略」失去作用，因此改走该接口。
  private recStartJson(tab: TermTab): string {
    const rotation: RecRotationReq = this.recRotation === REC_ROT_SIZE
      ? { type: REC_ROT_SIZE, max_bytes: Math.max(1, Math.round(this.recRotationMb)) * 1024 * 1024 }
      : { type: this.recRotation };
    const s = tab.session;
    const context: RecContextReq = {
      session_name: s ? s.displayName() : tab.title,
      connection_id: tab.id,
      connection_name: s ? s.displayName() : tab.title,
      group_path: s ? s.group : '',
      protocol: s ? s.proto : '',
      host: s ? s.host : '',
      port: s ? (parseInt(s.port, 10) || 0) : 0,
      username: s ? s.user : '',
    };
    const req: RecStartReq = {
      base_path: this.recordingDir(),
      path_template: this.recPathTemplate.trim(),
      mode: this.recRawMode ? REC_MODE_RAW : REC_MODE_TRANSCRIPT,
      include_timestamps: this.recTimestamps,
      include_io_labels: this.recIoLabels,
      include_session_metadata: this.recSessionMeta,
      rotation: rotation,
      existing_file_behavior: 'unique',
      context: context,
    };
    return JSON.stringify(req);
  }

  // 确保录制根目录存在（首次录制时创建）
  private ensureRecordingDir(): void {
    const dir = this.recordingDir();
    try {
      if (!fs.accessSync(dir)) {
        fs.mkdirSync(dir, true);
      }
    } catch (e) {
      hilog.info(DOMAIN, 'quickcore', 'rec dir err: %{public}s', JSON.stringify(e));
    }
  }

  // 切换当前活动会话的录制状态（终端右键菜单入口）
  toggleRecording(): void {
    const tab = this.activeTab;
    if (!tab.connected || tab.sessionId === '') {
      this.getUIContext().getPromptAction().showToast({ message: '会话未连接，无法录制' });
      return;
    }
    if (this.recordingSids.has(tab.sessionId)) {
      // 用户主动停止：标记待导出，停止回调到达后自动弹出系统保存选择器
      this.pendingRecExportSid = tab.sessionId;
      testNapi.quickRecStop(tab.sessionId);
      return;
    }
    this.ensureRecordingDir();
    const rc = testNapi.quickRecStartProfile(tab.sessionId, this.recStartJson(tab));
    if (rc < 0) {
      this.getUIContext().getPromptAction().showToast({ message: '启动录制失败' });
    }
  }

  // 连接成功后按设置自动开始录制（设置面板「录制 → 连接后自动录制」）
  private maybeAutoStartRecording(tab: TermTab): void {
    if (!this.recAutoStart || tab.kind !== 'terminal' || tab.sessionId === '') {
      return;
    }
    if (this.recordingSids.has(tab.sessionId)) {
      return;
    }
    this.ensureRecordingDir();
    testNapi.quickRecStartProfile(tab.sessionId, this.recStartJson(tab));
  }

  // ── 录制时长计时（顶部录制条每秒刷新）────────────────────────────────
  private pad2(v: number): string {
    return v < 10 ? '0' + v : '' + v;
  }

  private startRecTick(): void {
    if (this.recTickTimer >= 0) {
      return;
    }
    this.updateRecElapsed();
    this.recTickTimer = setInterval((): void => {
      this.updateRecElapsed();
    }, 1000);
  }

  private stopRecTick(): void {
    if (this.recTickTimer >= 0) {
      clearInterval(this.recTickTimer);
      this.recTickTimer = -1;
    }
    this.recElapsed = '00:00:00';
  }

  private updateRecElapsed(): void {
    const tab = this.activeTab;
    const started = tab.sessionId !== '' ? this.recStartedAt.get(tab.sessionId) : undefined;
    if (started === undefined) {
      this.recElapsed = '00:00:00';
      return;
    }
    const total = Math.max(0, Math.floor((Date.now() - started) / 1000));
    this.recElapsed = this.pad2(Math.floor(total / 3600)) + ':'
      + this.pad2(Math.floor((total % 3600) / 60)) + ':' + this.pad2(total % 60);
  }

  // 正在录制的标签 id 列表（传给标签栏做红点标记；recVersion 用于建立刷新依赖）
  private recordingTabIds(): string[] {
    const out: string[] = [];
    if (this.recVersion >= 0) {
      for (let i = 0; i < this.tabs.length; i++) {
        const t = this.tabs[i];
        if (t.sessionId !== '' && this.recordingSids.has(t.sessionId)) {
          out.push(t.id);
        }
      }
    }
    return out;
  }

  // 依据活动会话刷新 termRecording（切换标签 / 收到录制事件后调用）
  private syncRecordingState(): void {
    const tab = this.activeTab;
    this.termRecording = tab.connected && tab.sessionId !== '' && this.recordingSids.has(tab.sessionId);
    // 只要还有会话在录制就保持秒级计时器，全部停止后释放
    if (this.recordingSids.size > 0) {
      this.startRecTick();
    } else {
      this.stopRecTick();
    }
    this.updateRecElapsed();
    // 通知标签栏重算红点（Set 内容变化不产生可观察依赖）
    this.recVersion++;
  }

  // 录制启停结果（quick-rec-state 负载：session_id / recording / file_path）
  private onQuickRecState(payload: string): void {
    const info = JSON.parse(payload) as Record<string, string | boolean>;
    const sid = (info['session_id'] ?? '') as string;
    const recording = info['recording'] === true;
    const path = (info['file_path'] ?? '') as string;
    if (sid === '') {
      return;
    }
    if (path !== '') {
      this.recordingPaths.set(sid, path);
    }
    if (recording) {
      this.recordingSids.add(sid);
      if (!this.recStartedAt.has(sid)) {
        this.recStartedAt.set(sid, Date.now());
      }
    } else {
      this.recordingSids.delete(sid);
      this.recStartedAt.delete(sid);
    }
    this.syncRecordingState();
    const fileName = path.substring(path.lastIndexOf('/') + 1);
    // 用户主动停止录制：直接弹出系统保存选择器（保存即导出，无需再点菜单）
    if (!recording && sid === this.pendingRecExportSid) {
      this.pendingRecExportSid = '';
      if (path !== '') {
        // 延迟触发：等回调所在帧结束后再弹选择器，避免与菜单/合成事件抢焦点
        setTimeout((): void => {
          this.exportRecordingFile(path, fileName);
        }, 150);
      }
      return;
    }
    this.getUIContext().getPromptAction().showToast({
      message: (recording ? '已开始录制: ' : '录制已保存: ') + fileName,
    });
  }

  // 手动导出当前会话最近一次的录制文件（右键菜单"导出录制"）
  exportRecording(): void {
    const tab = this.activeTab;
    if (tab.sessionId !== '' && this.recordingSids.has(tab.sessionId)) {
      this.getUIContext().getPromptAction().showToast({ message: '录制进行中，请先停止录制' });
      return;
    }
    const filePath = this.latestRecordingPath(tab);
    if (filePath === '') {
      this.getUIContext().getPromptAction().showToast({ message: '该会话暂无录制文件' });
      return;
    }
    this.exportRecordingFile(filePath, filePath.substring(filePath.lastIndexOf('/') + 1));
  }

  // 查最近一次录制文件：优先内存记录，重启后回退为递归扫描录制目录
  // （模板会按 组/会话/日期 分目录，无法再用文件名前缀定位，改为按会话 id 前缀 + 修改时间）
  private latestRecordingPath(tab: TermTab): string {
    const remembered: string | undefined =
      tab.sessionId !== '' ? this.recordingPaths.get(tab.sessionId) : undefined;
    if (remembered !== undefined && fs.accessSync(remembered)) {
      return remembered;
    }
    this.recScanBest = '';
    this.recScanBestTs = -1;
    this.recScanFallback = '';
    this.recScanFallbackTs = -1;
    const shortId = tab.sessionId.length >= 8 ? tab.sessionId.substring(0, 8) : tab.sessionId;
    this.scanRecordingTree(this.recordingDir(), shortId);
    return this.recScanBest !== '' ? this.recScanBest : this.recScanFallback;
  }

  // 递归遍历录制目录：命中会话 id 前缀的取最新，同时记录全局最新作为兜底
  private scanRecordingTree(dir: string, shortId: string): void {
    let names: string[] = [];
    try {
      if (!fs.accessSync(dir)) {
        return;
      }
      names = fs.listFileSync(dir);
    } catch (e) {
      return;
    }
    for (let i = 0; i < names.length; i++) {
      const name = names[i];
      const full = dir + '/' + name;
      let isDir = false;
      let mtimeMs = 0;
      try {
        const st = fs.statSync(full);
        isDir = st.isDirectory();
        mtimeMs = st.mtime * 1000;
      } catch (e) {
        continue;
      }
      if (isDir) {
        this.scanRecordingTree(full, shortId);
        continue;
      }
      if (!name.endsWith('.log')) {
        continue;
      }
      if (mtimeMs > this.recScanFallbackTs) {
        this.recScanFallbackTs = mtimeMs;
        this.recScanFallback = full;
      }
      if (shortId !== '' && name.includes(shortId) && mtimeMs > this.recScanBestTs) {
        this.recScanBestTs = mtimeMs;
        this.recScanBest = full;
      }
    }
  }

  // 把沙箱内的录制文件另存到用户指定位置（系统保存选择器）
  private exportRecordingFile(filePath: string, fileName: string): void {
    if (filePath === '' || !fs.accessSync(filePath)) {
      this.getUIContext().getPromptAction().showToast({ message: '录制文件不存在' });
      return;
    }
    try {
      const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const savePicker = new picker.DocumentViewPicker(ctx);
      const opts = new picker.DocumentSaveOptions();
      opts.newFileNames = [fileName];
      savePicker.save(opts).then((uris: Array<string>): void => {
        if (uris.length === 0) {
          return; // 用户取消保存
        }
        const src = fs.openSync(filePath, fs.OpenMode.READ_ONLY);
        const dst = fs.openSync(uris[0], fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
        fs.copyFileSync(src.fd, dst.fd);
        fs.closeSync(src.fd);
        fs.closeSync(dst.fd);
        this.getUIContext().getPromptAction().showToast({ message: '录制已导出: ' + fileName });
      }).catch((_e: BusinessError): void => {
        this.getUIContext().getPromptAction().showToast({ message: '导出失败' });
      });
    } catch (e) {
      this.getUIContext().getPromptAction().showToast({ message: '导出失败' });
    }
  }

  // ── 终端日志导出 ────────────────────────────────────────────────────────
  // 把当前会话的完整回看缓冲（scrollback）与实时屏拼接为纯文本，
  // 经系统保存选择器写入用户指定位置（文件名带会话名与时间戳）。
  exportTerminalLog(): void {
    if (!this.isTerminalActive()) {
      this.getUIContext().getPromptAction().showToast({ message: '当前无终端会话' });
      return;
    }
    const tab = this.activeTab;
    const vt = tab.vt;
    if (vt === null) {
      this.getUIContext().getPromptAction().showToast({ message: '终端尚未就绪' });
      return;
    }
    const lines: string[] = [];
    const sb = vt.getScrollback();
    for (let i = 0; i < sb.length; i++) {
      lines.push(this.segsToLine(sb[i]).replace(/\s+$/, ''));
    }
    const screen = tab.frame.lines;
    for (let j = 0; j < screen.length; j++) {
      lines.push(screen[j].replace(/\s+$/, ''));
    }
    // 去掉末尾连续空行，避免日志尾部残留大段空白
    while (lines.length > 0 && lines[lines.length - 1] === '') {
      lines.pop();
    }
    const text = lines.join('\n') + '\n';
    const rawName = tab.session ? tab.session.displayName() : tab.title;
    const safe = rawName.replace(/[\\/:*?"<>|\s]+/g, '_');
    const fileName = 'terminal_' + (safe.length > 0 ? safe : 'session') + '_' + Date.now() + '.log';
    try {
      const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const savePicker = new picker.DocumentViewPicker(ctx);
      const opts = new picker.DocumentSaveOptions();
      opts.newFileNames = [fileName];
      savePicker.save(opts).then((uris: Array<string>): void => {
        if (uris.length === 0) {
          return; // 用户取消保存
        }
        const file = fs.openSync(uris[0], fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
        fs.writeSync(file.fd, text);
        fs.closeSync(file.fd);
        this.getUIContext().getPromptAction().showToast({ message: '日志已导出: ' + fileName });
      }).catch((_e: BusinessError): void => {
        this.getUIContext().getPromptAction().showToast({ message: '导出失败' });
      });
    } catch (e) {
      this.getUIContext().getPromptAction().showToast({ message: '导出失败' });
    }
  }

  // 关闭除指定标签外的全部标签（右键菜单：关闭其他）
  closeOtherTabs(id: string): void {
    this.tabs.forEach((t: TermTab): void => {
      if (t.id !== id) {
        this.releaseTab(t);
      }
    });
    this.tabs = this.tabs.filter((t: TermTab): boolean => t.id === id);
    this.switchTab(id);
  }

  // 关闭指定标签右侧的全部标签（右键菜单）
  closeRightTabs(id: string): void {
    const idx = this.tabs.findIndex((t: TermTab): boolean => t.id === id);
    if (idx < 0) {
      return;
    }
    const keep = this.tabs.slice(0, idx + 1);
    this.tabs.slice(idx + 1).forEach((t: TermTab): void => {
      this.releaseTab(t);
    });
    this.tabs = keep;
    if (!keep.some((t: TermTab): boolean => t.id === this.activeTabId)) {
      this.switchTab(id);
    }
  }

  // 关闭全部标签（右键菜单），回到欢迎页
  closeAllTabs(): void {
    this.tabs.forEach((t: TermTab): void => {
      this.releaseTab(t);
    });
    this.tabs = [];
    this.switchTab('');
  }

  reorderTab(id: string, dir: number): boolean {
    const idx = this.tabs.findIndex((t: TermTab): boolean => t.id === id);
    const j = idx + dir;
    if (idx < 0 || j < 0 || j >= this.tabs.length) {
      return false;
    }
    const arr = this.tabs.slice();
    const tmp = arr[idx];
    arr[idx] = arr[j];
    arr[j] = tmp;
    this.tabs = arr;
    return true;
  }

  // ── quickterm 事件回调（正式接入）──────────────────────────────────────────
  // 事件回调来自 native 线程（TSFN），整体兜底捕获避免 jscrash
  onQuickEvent(event: string, payload: string): void {
    try {
      // 1. 会话创建成功
      if (event === 'session-created') {
        const info = JSON.parse(payload) as Record<string, string>;
        const sid = (info['session_id'] ?? '') as string;
        const connId = (info['connection_id'] ?? '') as string;
        // 测试连接（testSession 发起的会话）
        if (connId.startsWith('test:')) {
          this.testSid = sid;
          this.finishTest('连接成功', true);
          return;
        }
        const tab = this.tabs.find((t: TermTab): boolean => t.id === connId);
        if (!tab || tab.kind !== 'terminal') {
          testNapi.quickDisconnect(sid);
          return;
        }
        tab.sessionId = sid;
        tab.connected = true;
        tab.status = '已连接';
        this.showConnecting = false;
        this.showConnectFail = false;
        // 资产大盘：记一次登录成功（「测试连接」在上面已提前 return，不计入）
        AssetStats.addLogin(true);
        // 设置中开启「连接后自动录制」时，连接成功立即开录
        this.maybeAutoStartRecording(tab);
        // 连接后自动采集一次详细系统信息：填充运行状态栏的硬件架构/操作系统
        setTimeout((): void => {
          if (tab.connected && tab.sessionId !== '') {
            testNapi.quickSysinfoQuery(tab.sessionId);
          }
        }, 1500);
        // 批量执行：连接成功即自动执行挂起命令
        if (tab.pendingCmd.length > 0) {
          const cmd = tab.pendingCmd;
          tab.pendingCmd = '';
          setTimeout((): void => {
            if (tab.connected) {
              testNapi.quickWrite(tab.sessionId, this.strBytes(cmd + '\r'));
            }
          }, 500);
          this.updateBatchResult(tab.id, tab.sessionId, 'ok');
        }
        if (tab.session) {
          tab.session.lastUsed = new Date().toISOString();
        }
        // 初始化 SFTP 状态
        tab.sftpPath = '/';
        tab.treeDirs.clear();
        tab.treeExpanded.clear();
        tab.treeExpanded.add('/');
        tab.selectedNames = [];
        this.tabs = this.tabs.slice();
        // 初始目录以远端登录目录为准：连接时并发请求家目录，回传后切过去，
        // 不再依赖 shell 集成上报（那要等提示符出现，慢 1~3 秒）。
        this.requestInitialSftpDir(tab);
        if (tab.id === this.activeTabId) {
          this.status = tab.status;
          this.sftpPath = '/';
          this.selectedNames = [];
          this.rebuildTree();
          this.sftpList();
          // 延迟到 Canvas 首次布局稳定后再 resize：快速连接时 session-created
          // 可能早于 Canvas onAreaChange/onReady，立即 resize 会用到默认
          // canvasW=800 计算出偏小 cols（onTerminalResize 内另有默认值保护兜底）。
          setTimeout((): void => {
            this.onTerminalResize();
          }, 120);
          setTimeout((): void => {
            // 上面叠着输入浮层时收键盘会直接打断用户正在进行的输入
            if (this.hasTextInputLayer()) {
              return;
            }
            try {
              inputMethod.getController().hideTextInput();
            } catch (e) {
              hilog.info(DOMAIN, 'quickcore', 'hideTextInput err');
            }
            if (this.activeTabId === tab.id) {
              this.getUIContext().getFocusController().requestFocus('terminal_area');
            }
          }, 300);
        }
        return;
      }
      // 2. 会话错误（JSON {connection_id,error} 或纯字符串）
      if (event === 'session-error') {
        let msg = payload;
        let connId = '';
        try {
          const e = JSON.parse(payload) as Record<string, string>;
          if (e['connection_id'] !== undefined) {
            connId = e['connection_id'];
            msg = e['error'] ?? payload;
          }
        } catch (e) {
          // 纯字符串错误
        }
        if (this.testSid === 'pending') {
          this.finishTest(msg.length > 0 ? msg : '连接失败', false);
          return;
        }
        const tab = connId !== ''
          ? this.tabs.find((t: TermTab): boolean => t.id === connId)
          : this.tabs.find((t: TermTab): boolean =>
              t.kind === 'terminal' && !t.connected && t.sessionId === '');
        if (tab) {
          tab.status = '连接失败';
          // 资产大盘：记一次登录失败（认证失败 / 主机不可达都算，测试连接已在上面 return）
          AssetStats.addLogin(false);
          if (this.showConnecting) {
            this.showConnecting = false;
            this.connectFailMsg = msg.length > 0 ? msg : '连接失败';
            this.showConnectFail = true;
          } else {
            this.updateBatchResult(tab.id, tab.sessionId, 'fail');
          }
          if (tab.id === this.activeTabId) {
            this.status = tab.status;
          }
          this.tabs = this.tabs.slice();
        }
        return;
      }
      // 2.5 RDP 远程桌面：状态/证书/剪贴板均由原生 rdpSetEventCallback 直接回调，
      //     逐帧画面直接投递到 XComponent 上的 GL 渲染器，不再经由 quickterm 事件通道。
      // 3. 终端流式输出（前端 VtTerminal 模拟器渲染）
      if (event.startsWith('terminal-output-')) {
        const sid = event.substring('terminal-output-'.length);
        const tab = this.tabs.find((t: TermTab): boolean => t.sessionId === sid);
        if (!tab || tab.vt === null) {
          return;
        }
        const out = JSON.parse(payload) as QuickTerminalOutput;
        tab.vt.write(out.data);
        // 回执已消费字节数：驱动后端输出合并器流控水位回落，
        // 否则 unacked_bytes 累积到 1MB 触发 PauseOutput、64MB 触发 Close。
        testNapi.quickAckOutput(sid, out.bytes);
        this.lastTermOutputTick = Date.now();
        if (AppStorage.get<boolean>('appInBackground') === true) {
          this.bgHadOutput = true;
        }
        const prevOffset = tab.frame.viewOffset;
        const frame = tab.vt.getFrame();
        // 回看锚点：新输出到达时保持本地视口位置（getFrame 默认 viewOffset=0）
        if (prevOffset > 0) {
          frame.viewOffset = Math.min(prevOffset, frame.scrollMax);
        }
        if (this.highlightRules.length > 0) {
          this.hlCache = [];
          const hlLines = frame.lines;
          for (let r = 0; r < hlLines.length; r++) {
            this.hlCache.push(hlLines[r].length > 0
              ? computeHighlights(hlLines[r], this.highlightRules) : []);
          }
        }
        tab.frame = frame;
        if (tab.id === this.activeTabId) {
          this.frame = frame;
          this.scheduleDraw();
        }
        return;
      }
      // 3.5 终端 cwd 跟随（shell 集成 OSC 7）：远端 shell 在每个提示符前上报 PWD，
      //     后端按 operational 路径去重后经 cwd-changed-<sid> 推来「JSON 字符串路径」
      //     （空串表示 shell 集成失效、cwd 已失效）。文件面板跟随该目录，
      //     即「终端里 cd 到哪，右侧文件列表就跟到哪」。
      if (event.startsWith('cwd-changed-')) {
        const sid = event.substring('cwd-changed-'.length);
        const tab = this.tabs.find((t: TermTab): boolean => t.sessionId === sid);
        if (!tab) {
          return;
        }
        let cwd = '';
        try {
          cwd = JSON.parse(payload) as string;
        } catch (e) {
          cwd = '';
        }
        hilog.info(DOMAIN, 'quickcore', 'cwd-changed sid=%{public}s cwd=%{public}s panel=%{public}s active=%{public}s',
          sid, cwd, tab.sftpPath, String(tab.id === this.activeTabId));
        // 首个 cwd 就是真实登录目录，比家目录查询更权威：取消初始目录等待，
        // 避免家目录回传再把面板拨回去。
        this.sftpHomePending.delete(tab.id);
        // 空串 = 清除通知；非绝对路径（相对路径 / Windows 盘符）无法映射到 SFTP，
        // 一律忽略。tab.sftpPath 相同说明面板已在该目录（后端已去重，此处兜底）。
        if (cwd.length === 0 || !cwd.startsWith('/') || cwd === tab.sftpPath) {
          return;
        }
        if (tab.id === this.activeTabId) {
          // 走 sftpTreeGoto 而非直接赋值：内部是带串行守卫的 sftpListPath，
          // 会同步 tab.sftpPath 并触发一次列目录（loading 中则入队补发）。
          this.selectedNames = [];
          this.sftpTreeGoto(cwd);
        } else {
          // 非活动标签：面板此刻属于别的标签，只能记路径 + 标记待刷新
          tab.sftpPath = cwd;
          this.cwdStaleTabs.add(tab.id);
        }
        return;
      }
      // 4. 会话关闭
      if (event.startsWith('session-closed-')) {
        const sid = event.substring('session-closed-'.length);
        const tab = this.tabs.find((t: TermTab): boolean => t.sessionId === sid);
        if (!tab) {
          return;
        }
        tab.connected = false;
        tab.status = '已断开';
        tab.vt = null;
        tab.tunnels = [];
        this.sftpHomePending.delete(tab.id);
        this.cwdStaleTabs.delete(tab.id);
        if (this.showConnecting) {
          this.showConnecting = false;
          this.connectFailMsg = '连接被远端关闭';
          this.showConnectFail = true;
        } else {
          this.updateBatchResult(tab.id, sid, 'fail');
        }
        this.tabs = this.tabs.slice();
        if (tab.id === this.activeTabId) {
          this.status = tab.status;
          this.setSftpEntries([]);
          this.selectedNames = [];
          this.tunnels = [];
          this.sftpTreeNodes = [];
        }
        return;
      }
      // 5. 认证交互（复用既有弹窗）
      if (event === 'host-key-verify') {
        this.quickHostKey = JSON.parse(payload) as QuickHostKeyInfo;
        this.showQuickHostKey = true;
        return;
      }
      if (event === 'ssh-auth-request') {
        this.quickAuth = JSON.parse(payload) as QuickSshAuthPrompt;
        this.quickAuthInput = '';
        this.showQuickAuth = true;
        return;
      }
      if (event === 'otp-request') {
        this.quickOtp = JSON.parse(payload) as QuickOtpPrompt;
        this.quickOtpInput = '';
        this.showQuickOtp = true;
        return;
      }
      // 6. SFTP 结果事件（payload 含 session_id + requestId + ok + data）
      if (event === 'quick-sftp-list') {
        this.onQuickSftpList(payload);
        return;
      }
      if (event === 'quick-sftp-text') {
        this.onQuickSftpText(payload);
        return;
      }
      if (event === 'quick-sftp-head') {
        this.onQuickSftpHead(payload);
        return;
      }
      if (event === 'quick-sftp-done') {
        this.onQuickSftpDone(payload);
        return;
      }
      if (event === 'quick-sftp-transfer-error') {
        // 暂停/恢复/取消失败（目标传输已结束或不存在时后端静默处理，不会走到这里）
        this.getUIContext().getPromptAction().showToast({ message: '传输控制失败: ' + payload });
        return;
      }
      if (event === 'quick-sftp-home') {
        // home 目录回传：作为刚连接会话的初始目录
        this.onQuickSftpHome(payload);
        return;
      }
      // 7. 文件传输进度
      if (event === 'transfer-event') {
        this.onQuickTransfer(JSON.parse(payload) as QuickTransferEvent);
        return;
      }
      // 8. 隧道运行时状态
      if (event === 'tunnel-runtime-state-changed') {
        this.onQuickTunnelState(JSON.parse(payload) as QuickTunnelState);
        return;
      }
      if (event === 'tunnel-error') {
        this.getUIContext().getPromptAction().showToast({ message: '隧道错误: ' + payload.substring(0, 80) });
        return;
      }
      // 9. 系统监控 / 系统信息 / 进程采样结果（payload 含 session_id + ok + data）
      // 诊断：探测回传摘要。沙盒内的 ssh-diag.log 外部读不到，hilog 可用 hdc 导出；
      // 与 tick 中的 ISSUE 记录配对，即可定位弱机上哪条探测迟迟不回（把连接拖死的那条）。
      if (event === 'quick-monitor' || event === 'quick-proc' || event === 'quick-sysinfo'
        || event === 'quick-gpu' || event === 'quick-npu' || event === 'quick-docker') {
        hilog.info(DOMAIN, 'probe', 'DONE %{public}s %{public}s', event, payload.substring(0, 200));
      }
      if (event === 'quick-monitor') {
        this.onQuickMonitor(payload);
        return;
      }
      if (event === 'quick-sysinfo') {
        this.onQuickSysinfo(payload);
        return;
      }
      if (event === 'quick-proc') {
        this.onQuickProc(payload);
        return;
      }
      // 9.2 一次性命令（进程操作：终止 / 降优先级 / 查端口）执行回执
      if (event === 'quick-exec') {
        this.onQuickExec(payload);
        return;
      }
      // 9.3 进程因果链（溯源）回执
      if (event === 'quick-causality') {
        this.onQuickCausality(payload);
        return;
      }
      // 9.1 加速卡 / 容器采集结果
      if (event === 'quick-gpu') {
        this.onQuickGpu(payload);
        return;
      }
      if (event === 'quick-npu') {
        this.onQuickNpu(payload);
        return;
      }
      if (event === 'quick-docker') {
        this.onQuickDocker(payload);
        return;
      }
      if (event === 'quick-docker-res') {
        this.onQuickDockerRes(payload);
        return;
      }
      if (event === 'quick-docker-inspect') {
        this.onQuickDockerInspect(payload);
        return;
      }
      // 10. 会话录制状态（payload 含 session_id + recording + file_path）
      if (event === 'quick-rec-state') {
        this.onQuickRecState(payload);
        return;
      }
      if (event === 'quick-rec-error') {
        this.getUIContext().getPromptAction().showToast({ message: '录制失败: ' + payload });
        return;
      }
    } catch (e) {
      hilog.error(DOMAIN, 'quickcore', 'quick evt err: %{public}s', JSON.stringify(e));
    }
  }

  // ── RDP 远程桌面（FreeRDP 原生后端 + XComponent/GL 渲染）─────────────────
  // 原生连接状态回调：sessionId / state(RdpConnectionState) / message。
  // 逐帧数据不经 ArkTS，由原生直接投递到 XComponent 上的 GL 渲染器。
  private onRdpState(sid: number, state: number, message: string): void {
    if (sid !== this.rdpState.sessionId) {
      return; // 忽略已废弃会话（旧会话关闭后到达的迟到事件）
    }
    this.rdpState.state = state;
    this.rdpState.message = message;
    switch (state) {
      case RDP_STATE_CONNECTED:
        // 资产大盘：重连成功不重复计一次登录（已在连接态时是重连后的状态回调）
        if (!this.rdpConnected) {
          AssetStats.addLogin(true);
        }
        this.rdpConnected = true;
        this.rdpStatus = '已连接';
        this.showConnecting = false;
        this.showConnectFail = false;
        this.rdpPopup = true; // 连接成功直接进入全屏桌面（挂载 XComponent）
        this.rdpSideOpen = true; // 首次进入展开右侧工具条，避免操作入口不可见
        this.refreshVncDisplayInfo();
        // ExtendedDesktopSize 布局通常随首帧一起到达，稍后再补采一次
        setTimeout((): void => {
          if (this.rdpPopup) {
            this.refreshVncDisplayInfo();
          }
        }, 1500);
        this.applyRdpSystemBars();
        this.requestPasteboardPermission();
        this.startRdpClipSync();
        // 连接后立即开始输入几何回执轮询：首次自适应分辨率会关闭指针栅栏
        this.startRdpInputAckLoop();
        break;
      case RDP_STATE_RECONNECTING:
        this.rdpStatus = '重连中...';
        break;
      case RDP_STATE_AUTHENTICATING:
        this.rdpStatus = '认证中...';
        break;
      case RDP_STATE_CONNECTING:
        this.rdpStatus = '连接中...';
        break;
      case RDP_STATE_DISCONNECTED:
        this.onRdpClosed(message, false);
        break;
      case RDP_STATE_ERROR:
        // 资产大盘：RDP/VNC 建链或认证失败
        AssetStats.addLogin(false);
        this.onRdpClosed(message, true);
        break;
      default:
        this.rdpStatus = '连接中...';
        break;
    }
  }

  // 会话终止统一处理（远端断开 / 错误 / 主动关闭）
  private onRdpClosed(message: string, isError: boolean): void {
    this.stopRdpClipSync();
    this.stopRdpInputAckLoop();
    this.releaseRdpRenderer();
    this.applyRdpSystemBars();
    this.rdpConnected = false;
    this.rdpStatus = isError ? '连接失败' : '已断开';
    this.rdpPopup = false;
    if (this.showConnecting) {
      this.showConnecting = false;
      this.connectFailMsg = message.length > 0 ? message
        : (isError ? 'RDP 连接失败' : 'RDP 会话已断开');
      this.showConnectFail = true;
    }
  }

  // ── XComponent + 原生 GL 渲染器生命周期 ─────────────────────────────────
  // XComponent 加载完成：注册原生 XComponent 绑定 → 上报 SurfaceId → 初始化渲染器。
  private setupRdpSurface(): void {
    if (this.rdpRenderer > 0) {
      this.tryBindRdpRenderer();
      return;
    }
    try {
      testNapi.registerNativeXComponent();
      const surfaceId = this.rdpXc.getXComponentSurfaceId();
      if (surfaceId === undefined || surfaceId.length === 0) {
        this.scheduleRdpBindRetry();
        return;
      }
      const vw = this.rdpViewW > 0 ? this.rdpViewW : 1280;
      const vh = this.rdpViewH > 0 ? this.rdpViewH : 800;
      const wPx = Math.max(1, Math.round(this.getUIContext().vp2px(vw)));
      const hPx = Math.max(1, Math.round(this.getUIContext().vp2px(vh)));
      this.rdpSurfaceId = surfaceId;
      this.rdpSurfaceW = wPx;
      this.rdpSurfaceH = hPx;
      if (!testNapi.setXComponentSurfaceId(surfaceId, wPx, hPx)) {
        this.scheduleRdpBindRetry();
        return;
      }
      const handle = testNapi.initRenderer('rdp_area', wPx, hPx);
      if (handle > 0) {
        this.rdpRenderer = handle;
      } else {
        this.scheduleRdpBindRetry();
      }
    } catch (e) {
      hilog.error(DOMAIN, 'quickcore', 'setupRdpSurface err: %{public}s', JSON.stringify(e));
      this.scheduleRdpBindRetry();
    }
    this.tryBindRdpRenderer();
  }

  // 把原生渲染器绑定到当前 RDP 会话（两者都就绪才绑定），并请求一次关键帧
  private tryBindRdpRenderer(): void {
    if (this.rdpState.sessionId <= 0 || this.rdpRenderer <= 0) {
      return;
    }
    try {
      const ok = testNapi.rdpBindRenderer(this.rdpState.sessionId, this.rdpRenderer);
      if (ok) {
        testNapi.rdpRequestFrameRefresh(this.rdpState.sessionId);
      } else {
        this.scheduleRdpBindRetry();
      }
    } catch (e) {
      hilog.error(DOMAIN, 'quickcore', 'rdpBindRenderer err: %{public}s', JSON.stringify(e));
    }
  }

  // Surface/渲染器就绪存在竞态（onLoad 时 Surface 可能尚未创建），做有限次退避重试
  private scheduleRdpBindRetry(): void {
    if (this.rdpBindTimer >= 0 || !this.rdpPopup) {
      return;
    }
    this.rdpBindTimer = setTimeout((): void => {
      this.rdpBindTimer = -1;
      if (this.rdpPopup) {
        this.setupRdpSurface();
      }
    }, 150);
  }

  // 释放原生渲染器并解绑会话（断开 / 关闭弹窗时调用）
  private releaseRdpRenderer(): void {
    this.stopRdpStats();
    this.rdpShowStats = false;
    this.rdpSideDragging = false;
    this.rdpSideDragDx = 0;
    this.vncDisplay = EMPTY_VNC_DISPLAY;
    if (this.rdpBindTimer >= 0) {
      clearTimeout(this.rdpBindTimer);
      this.rdpBindTimer = -1;
    }
    if (this.rdpRenderer > 0) {
      try {
        testNapi.markXComponentSurfaceDestroyed();
        testNapi.destroyRenderer(this.rdpRenderer);
      } catch (e) {
        // 忽略销毁异常
      }
      this.rdpRenderer = 0;
    }
    this.rdpSurfaceId = '';
    this.rdpSurfaceW = 0;
    this.rdpSurfaceH = 0;
  }

  // 视图坐标（vp，相对 XComponent）→ RDP 桌面坐标。
  // 原生 GL 渲染器按 Contain 等比缩放 + 居中；桌面分辨率优先取渲染器视口
  // （sourceWidth/Height），回退到会话渲染统计。
  private rdpMapPoint(x: number, y: number): number[] {
    let w = 0;
    let h = 0;
    try {
      if (this.rdpRenderer > 0) {
        const vp = testNapi.getRendererViewport(this.rdpRenderer);
        if (vp !== null && vp.sourceWidth > 0 && vp.sourceHeight > 0) {
          w = vp.sourceWidth;
          h = vp.sourceHeight;
        }
      }
      if ((w <= 0 || h <= 0) && this.rdpState.sessionId > 0) {
        const st = testNapi.rdpGetRenderStats(this.rdpState.sessionId);
        w = st.desktopWidth;
        h = st.desktopHeight;
      }
    } catch (e) {
      // 取视口失败 → 退回原点映射
    }
    if (w <= 0 || h <= 0 || this.rdpViewW <= 0 || this.rdpViewH <= 0) {
      return [0, 0];
    }
    const scale = Math.min(this.rdpViewW / w, this.rdpViewH / h);
    const ox = (this.rdpViewW - w * scale) / 2;
    const oy = (this.rdpViewH - h * scale) / 2;
    const dx = Math.max(0, Math.min(w - 1, Math.floor((x - ox) / scale)));
    const dy = Math.max(0, Math.min(h - 1, Math.floor((y - oy) / scale)));
    return [dx, dy];
  }

  // 指针移动（button=-1：不携带按键状态）
  private rdpSendMouseMove(sid: number, x: number, y: number): void {
    this.rdpLastX = x;
    this.rdpLastY = y;
    testNapi.rdpSendMouse(sid, x, y, RDP_MOUSE_MOVE, false);
  }

  // 按键注入：RDP_MOUSE_LEFT / MIDDLE / RIGHT
  private rdpSendMouseButton(sid: number, btn: number, pressed: boolean, x: number, y: number): void {
    this.rdpLastX = x;
    this.rdpLastY = y;
    testNapi.rdpSendMouse(sid, x, y, btn, pressed);
  }

  private rdpMouseButton(b: MouseButton): number {
    if (b === MouseButton.Right) {
      return RDP_MOUSE_RIGHT;
    }
    if (b === MouseButton.Middle) {
      return RDP_MOUSE_MIDDLE;
    }
    return RDP_MOUSE_LEFT;
  }

  // RDP 触摸输入：单指 → 左键按下/移动/抬起
  private rdpTouch(e: TouchEvent): void {
    if (!this.isRdpActive() || e.touches.length === 0) {
      return;
    }
    const sid = this.rdpState.sessionId;
    const t = e.touches[0];
    const p = this.rdpMapPoint(t.x, t.y);
    if (e.type === TouchType.Down) {
      this.rdpSideOpen = false; // 触摸画面即收起工具条（本次事件仍照常转发远端）
      this.rdpBtnDown = 'left';
      this.rdpTouchId = t.id;
      this.getUIContext().getFocusController().requestFocus('rdp_area');
      this.rdpSendMouseButton(sid, RDP_MOUSE_LEFT, true, p[0], p[1]);
    } else if (e.type === TouchType.Move) {
      if (this.rdpBtnDown === 'left') {
        this.rdpSendMouseMove(sid, p[0], p[1]);
      }
    } else if (e.type === TouchType.Up || e.type === TouchType.Cancel) {
      this.rdpSendMouseButton(sid, RDP_MOUSE_LEFT, false, p[0], p[1]);
      this.rdpBtnDown = '';
      this.rdpTouchId = -1;
    }
  }

  // RDP 鼠标输入：移动 / 按下 / 抬起
  private rdpMouse(e: MouseEvent): void {
    if (!this.isRdpActive()) {
      return;
    }
    const sid = this.rdpState.sessionId;
    const p = this.rdpMapPoint(e.x, e.y);
    if (e.action === MouseAction.Move) {
      this.rdpSendMouseMove(sid, p[0], p[1]);
    } else if (e.action === MouseAction.Press) {
      this.rdpSideOpen = false; // 按下画面即收起工具条（本次事件仍照常转发远端）
      hilog.info(DOMAIN, 'quickcore', 'rdp mouse press map=%{public}d,%{public}d view=%{public}dx%{public}d',
        p[0], p[1], this.rdpViewW, this.rdpViewH);
      this.rdpSendMouseButton(sid, this.rdpMouseButton(e.button), true, p[0], p[1]);
    } else if (e.action === MouseAction.Release) {
      this.rdpSendMouseButton(sid, this.rdpMouseButton(e.button), false, p[0], p[1]);
    }
  }

  // RDP 鼠标滚轮 / 触摸板轴事件。
  // 方向必须取自 getVerticalAxisValue()：scrollStep 恒为正值，只用来区分「鼠标滚轮」
  // 与「触摸板」，早先按 (scrollStep * 120) 取增量会把正负号整体抹平，两个方向算出
  // 同一个正 delta，远端于是永远朝同一个方向滚。
  // 方向：轴值为正 = 滚轮向后。远端期望「向后 → 内容往下、向前 → 内容往上」，
  // 与轴的符号相反，故发 delta 时取反。
  private rdpAxis(e: AxisEvent): void {
    if (!this.isRdpActive()) {
      return;
    }
    const axis = e.getVerticalAxisValue();
    if (axis === 0) {
      return;
    }
    const step = e.scrollStep;
    let notches: number;
    if (step !== undefined && step !== null && step > 0) {
      notches = axis / step; // 鼠标滚轮：axis 为像素位移，step 为每格像素
    } else {
      // 触摸板：axis 即像素位移，且事件极为密集，累计满一格才发一次
      this.rdpWheelAccum += axis;
      notches = Math.trunc(this.rdpWheelAccum / RDP_WHEEL_ACCUM_PX);
      if (notches === 0) {
        return;
      }
      this.rdpWheelAccum -= notches * RDP_WHEEL_ACCUM_PX;
    }
    testNapi.rdpSendMouseWheel(this.rdpState.sessionId, this.rdpLastX, this.rdpLastY,
      notches > 0 ? -RDP_WHEEL_DELTA : RDP_WHEEL_DELTA);
  }

  // RDP 键盘输入：直接透传 HarmonyOS KeyCode，由原生层映射到 RDP scancode
  private rdpKey(e: KeyEvent): boolean {
    if (!this.isRdpActive()) {
      return true;
    }
    const down = e.type === KeyType.Down;
    // 跟踪 Ctrl 修饰键状态（用于 Ctrl+V 剪贴板粘贴）
    if (e.keyCode === KeyCode.KEYCODE_CTRL_LEFT || e.keyCode === KeyCode.KEYCODE_CTRL_RIGHT) {
      this.rdpCtrlDown = down;
    }
    // Ctrl+V：同步本地剪贴板到远端，并让 V 键透传到远端触发粘贴
    if (down && this.rdpCtrlDown && e.keyCode === KeyCode.KEYCODE_V) {
      this.rdpPasteClipboard();
    }
    testNapi.rdpSendKey(this.rdpState.sessionId, e.keyCode, down);
    return true;
  }

  // VNC 的 RFB CutText 是字节通道：本地 → 远端按服务端字符集编码，远端 → 本地按服务端
  // 字符集解码。RDP 走 CLIPRDR 的 UTF-16 协商，直接传字符串即可。
  private pushClipboardToRemote(sid: number, text: string): void {
    if (this.isVncSession()) {
      testNapi.rdpSetClipboardBytes(sid, this.encodeVncClipboard(text));
      return;
    }
    testNapi.rdpSetClipboardText(sid, text);
  }

  private encodeVncClipboard(text: string): Uint8Array {
    if (text.length === 0) {
      return new Uint8Array(0);
    }
    return util.TextEncoder.create(this.vncClipboardEncoding).encodeInto(text);
  }

  private decodeVncClipboard(bytes: Uint8Array): string {
    if (bytes.length === 0) {
      return '';
    }
    if (this.vncClipboardLooksLikeUtf8(bytes)) {
      // 纯 ASCII 在两种编码下字节相同，无法据此推断服务端编码，不要覆盖已学到的结论。
      if (this.vncClipboardHasNonAscii(bytes)) {
        this.vncClipboardEncoding = 'utf-8';
      }
      return util.TextDecoder.create('utf-8').decodeToString(bytes);
    }
    this.vncClipboardEncoding = 'gb18030';
    return util.TextDecoder.create('gb18030').decodeToString(bytes);
  }

  private vncClipboardHasNonAscii(bytes: Uint8Array): boolean {
    for (let i = 0; i < bytes.length; i++) {
      if (bytes[i] >= 0x80) {
        return true;
      }
    }
    return false;
  }

  // RFC 3629 严格校验。GBK/GB18030 双字节的高位落在 0x81-0xFE、低位落在 0x40-0xFE，
  // 与 UTF-8 的续字节区间（0x80-0xBF）大量重叠，因此「能否严格解码为 UTF-8」是区分
  // UTF-8 与 GB18030 服务端的可靠判据：中文的 GBK 字节几乎不可能是合法 UTF-8 序列。
  private vncClipboardLooksLikeUtf8(bytes: Uint8Array): boolean {
    let i = 0;
    while (i < bytes.length) {
      const lead = bytes[i];
      if (lead < 0x80) {
        i += 1;
        continue;
      }
      let extra = 0;
      let minCodePoint = 0;
      if (lead >= 0xC2 && lead <= 0xDF) {
        extra = 1;
        minCodePoint = 0x80;
      } else if (lead >= 0xE0 && lead <= 0xEF) {
        extra = 2;
        minCodePoint = 0x800;
      } else if (lead >= 0xF0 && lead <= 0xF4) {
        extra = 3;
        minCodePoint = 0x10000;
      } else {
        return false;
      }
      if (i + extra >= bytes.length) {
        return false;
      }
      let codePoint = lead & (0x7F >> extra);
      for (let k = 1; k <= extra; k++) {
        const next = bytes[i + k];
        if (next < 0x80 || next > 0xBF) {
          return false;
        }
        codePoint = (codePoint << 6) | (next & 0x3F);
      }
      if (codePoint < minCodePoint || codePoint > 0x10FFFF) {
        return false;
      }
      if (codePoint >= 0xD800 && codePoint <= 0xDFFF) {
        return false;
      }
      i += extra + 1;
    }
    return true;
  }

  // RDP 剪贴板粘贴：读取系统剪贴板文本，经剪贴板重定向推送到远端剪贴板
  private rdpPasteClipboard(): void {
    const sid = this.rdpState.sessionId;
    pasteboard.getSystemPasteboard().getData().then((data: pasteboard.PasteData): void => {
      let text = data.getPrimaryText() ?? '';
      if (text.length === 0 && this.lastCopied.length > 0) {
        text = this.lastCopied; // 模拟器剪贴板不落盘回退
      }
      if (text.length > 0) {
        this.lastCopied = text;
        this.pushClipboardToRemote(sid, text);
      } else {
        // 无权限时自定义控件的读取会被管控为「无数据」，提示去开启「剪切板」权限
        hilog.warn(DOMAIN, 'quickcore',
          'rdp paste: local clipboard unreadable (READ_PASTEBOARD?)');
        if (!this.rdpClipReadWarned) {
          this.rdpClipReadWarned = true;
          this.getUIContext().getPromptAction().showToast({ message: '本地剪贴板读取受限，请在设置中开启「剪切板」权限' });
        }
      }
    }).catch((e: BusinessError): void => {
      hilog.warn(DOMAIN, 'quickcore', 'rdp paste getData err %{public}d %{public}s', e.code, e.message);
    });
  }

  // 申请剪贴板读取权限（ohos.permission.READ_PASTEBOARD，user_grant，需 Profile 授予 ACL）；
  // 授权后本地复制的内容由 1s 轮询自动推送到远端剪贴板，远端按 Ctrl+V 即可粘贴。
  private requestPasteboardPermission(): void {
    try {
      const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
      abilityAccessCtrl.createAtManager()
        .requestPermissionsFromUser(ctx, ['ohos.permission.READ_PASTEBOARD'])
        .then((res: PermissionRequestResult): void => {
          const ok = res.authResults.length > 0 && res.authResults[0] === 0;
          hilog.info(DOMAIN, 'quickcore', 'READ_PASTEBOARD results=%{public}s',
            JSON.stringify(res.authResults));
          if (ok) {
            this.rdpClipReadWarned = false; // 放行剪贴板读取告警，本轮同步立即生效
          } else {
            this.getUIContext().getPromptAction().showToast({ message: '未授权剪贴板读取，本地复制不会同步到远端' });
          }
        })
        .catch((e: BusinessError): void => {
          hilog.warn(DOMAIN, 'quickcore', 'request READ_PASTEBOARD err %{public}d %{public}s',
            e.code, e.message);
        });
    } catch (e) {
      hilog.warn(DOMAIN, 'quickcore', 'request READ_PASTEBOARD threw: %{public}s', JSON.stringify(e));
    }
  }

  // 启动剪贴板双向同步（1s 轮询）：
  //   本地 → 远端：推送系统剪贴板文本（防回环窗口内跳过远端刚写入的内容）；
  //   远端 → 本地：拉取远端剪贴板文本，变化则写入系统剪贴板并标记防回环。
  private startRdpClipSync(): void {
    this.stopRdpClipSync();
    this.rdpClipReadWarned = false;
    this.rdpClipTimer = setInterval((): void => {
      if (!this.isRdpActive()) {
        return;
      }
      const sid = this.rdpState.sessionId;
      pasteboard.getSystemPasteboard().getData().then((data: pasteboard.PasteData): void => {
        const text = data.getPrimaryText() ?? '';
        if (text.length > 0 && !(Date.now() < this.rdpRemoteClipGuard && text === this.lastCopied)) {
          this.lastCopied = text;
          this.pushClipboardToRemote(sid, text);
        } else if (text.length === 0 && !this.rdpClipReadWarned) {
          // 自定义控件读取剪贴板受 READ_PASTEBOARD 管控：未授权时取不到外部内容；
          // 远端 → 本地不受影响（写入无需权限），本地 → 远端需在设置中授权「剪切板」。
          this.rdpClipReadWarned = true;
          hilog.info(DOMAIN, 'quickcore',
            'rdp clip sync: local clipboard unreadable without READ_PASTEBOARD');
        }
      }).catch((e: BusinessError): void => {
        if (!this.rdpClipReadWarned) {
          this.rdpClipReadWarned = true;
          hilog.warn(DOMAIN, 'quickcore', 'rdp clip sync getData err %{public}d %{public}s',
            e.code, e.message);
        }
      });
      this.pollRdpRemoteClipboard(sid);
    }, 1000);
  }

  // 拉取远端剪贴板并同步到本地（无内容 / 未变化则忽略）
  private pollRdpRemoteClipboard(sid: number): void {
    let remote = '';
    try {
      remote = this.isVncSession()
        ? this.decodeVncClipboard(testNapi.rdpGetClipboardBytes(sid))
        : testNapi.rdpGetClipboardText(sid);
    } catch (e) {
      return;
    }
    if (remote.length === 0 || remote === this.lastCopied) {
      return;
    }
    this.lastCopied = remote;
    this.rdpRemoteClipGuard = Date.now() + 1500;
    pasteboard.getSystemPasteboard()
      .setData(pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, remote)).catch((): void => {
      });
  }

  private stopRdpClipSync(): void {
    if (this.rdpClipTimer >= 0) {
      clearInterval(this.rdpClipTimer);
      this.rdpClipTimer = -1;
    }
  }

  // 全屏视图尺寸变化（旋转/分屏/系统栏隐藏）→ 同步视口与渲染器尺寸，
  // 并在视口比例显著变化时请求一次远端桌面分辨率热更新。
  private rdpOnViewResize(w: number, h: number): void {
    this.rdpViewW = w;
    this.rdpViewH = h;
    // 同步原生渲染器尺寸（Surface 已就绪时）
    if (this.rdpRenderer > 0 && w > 0 && h > 0) {
      const wPx = Math.max(1, Math.round(this.getUIContext().vp2px(w)));
      const hPx = Math.max(1, Math.round(this.getUIContext().vp2px(h)));
      if (wPx !== this.rdpSurfaceW || hPx !== this.rdpSurfaceH) {
        this.rdpSurfaceW = wPx;
        this.rdpSurfaceH = hPx;
        try {
          testNapi.resizeRenderer(this.rdpRenderer, wPx, hPx);
        } catch (e) {
          // 忽略渲染器尺寸同步异常
        }
      }
    }
    if (!this.isRdpActive() || this.rdpState.sessionId <= 0) {
      return;
    }
    if (this.rdpLastViewW > 0 && Math.abs(w - this.rdpLastViewW) < 80
      && Math.abs(h - this.rdpLastViewH) < 80) {
      return;
    }
    this.rdpLastViewW = w;
    this.rdpLastViewH = h;
    // 视口比例 → 桌面物理分辨率（vp × density，等比），保证铺满无黑边
    const size = this.rdpDesktopSize(w, h);
    this.rdpRequestResize(size[0], size[1]);
  }

  // 向远端请求桌面分辨率（唯一出口）。与上次已请求尺寸相同则忽略：
  // 同尺寸 Resize 同样会让服务器执行 Reactivation 并全屏重发位图，
  // 只有真实尺寸/比例变化才值得一次 Reactivation。
  private rdpRequestResize(w: number, h: number): void {
    if (!this.isRdpActive() || this.rdpState.sessionId <= 0) {
      return;
    }
    // VNC 不支持客户端请求动态分辨率（远端桌面尺寸固定），只做渲染端等比铺满，不发显示控制请求
    if (this.isVncSession()) {
      return;
    }
    if (w === this.rdpReqW && h === this.rdpReqH) {
      return;
    }
    hilog.info(DOMAIN, 'quickcore', 'rdp resize req %{public}dx%{public}d (cur %{public}dx%{public}d)',
      w, h, this.rdpReqW, this.rdpReqH);
    this.rdpReqW = w;
    this.rdpReqH = h;
    const r = testNapi.rdpRequestDisplayLayout(this.rdpState.sessionId, w, h);
    if (!r.accepted) {
      hilog.info(DOMAIN, 'quickcore', 'rdp display layout reject: %{public}s', r.code);
      return;
    }
    // resize 会让原生关闭指针输入栅栏，必须回执新几何才能恢复指针输入
    this.startRdpInputAckLoop();
  }

  // 连接激活后按弹窗真实视口校准一次：首帧 onAreaChange 可能尚未拿到弹窗
  // 视口，此兜底确保最终比例贴满无黑边（尺寸与已请求相同则去重不重发）。
  private rdpEnsureFit(): void {
    if (!this.isRdpActive() || this.rdpState.sessionId <= 0) {
      return;
    }
    if (this.rdpViewW <= 0 || this.rdpViewH <= 0) {
      return;
    }
    this.rdpLastViewW = this.rdpViewW;
    this.rdpLastViewH = this.rdpViewH;
    const size = this.rdpDesktopSize(this.rdpViewW, this.rdpViewH);
    this.rdpRequestResize(size[0], size[1]);
  }

  // ── RDP 输入几何栅栏回执 ────────────────────────────────────────────────
  // 远端桌面分辨率热更新（DesktopResize）时，原生会关闭指针输入栅栏：
  // 此后指针事件仍携带旧几何 epoch，会在原生最终派发处被整体丢弃，
  // 现象就是画面与渲染统计正常，但点击/拖动/滚轮/右键全部无反应。
  // 栅栏只有在本端采纳新几何并回执（epoch 与桌面尺寸完全匹配）后才重新放行。
  //
  // resize 既可能由本端请求触发，也可能由服务器在连接过程中直接下发，
  // 而且原生不会向 ArkTS 推送栅栏变化事件，因此必须在整个会话期间持续
  // 观察栅栏状态，一旦发现关闭就立即回执——不能因为「当前已放行」而停止观察，
  // 否则服务器紧随其后下发的 resize 将永久锁死指针输入。
  private startRdpInputAckLoop(): void {
    if (this.rdpInputAckTimer >= 0) {
      return;
    }
    this.rdpInputAckTimer = setInterval((): void => {
      this.observeRdpInputGeometry();
    }, 200);
  }

  private stopRdpInputAckLoop(): void {
    if (this.rdpInputAckTimer >= 0) {
      clearInterval(this.rdpInputAckTimer);
      this.rdpInputAckTimer = -1;
    }
  }

  // 观察一次栅栏：关闭时用当前权威几何回执。resize 尚未落地或尺寸无效时
  // 静默返回交给下一轮重试（回执失败同样如此）。
  private observeRdpInputGeometry(): void {
    if (!this.isRdpActive() || this.rdpState.sessionId <= 0) {
      this.stopRdpInputAckLoop();
      return;
    }
    const sid = this.rdpState.sessionId;
    let ready = true;
    let epoch = 0;
    let w = 0;
    let h = 0;
    try {
      const st = testNapi.rdpGetRenderStats(sid);
      ready = st.inputGeometryReady === true;
      epoch = st.graphicsEpoch;
      w = st.desktopWidth;
      h = st.desktopHeight;
    } catch (e) {
      return; // 统计暂不可用，下一轮重试
    }
    if (ready || w <= 0 || h <= 0) {
      return;
    }
    if (testNapi.rdpAckInputGeometry(sid, epoch, w, h)) {
      hilog.info(DOMAIN, 'quickcore',
        'rdp input geometry acked epoch=%{public}d %{public}dx%{public}d', epoch, w, h);
    }
  }

  // 远程桌面证书预检确认：接受则放开约束重新发起连接，拒绝则取消
  private rdpRespondCert(accepted: boolean): void {
    const cfg = this.rdpPendingCfg;
    this.showRdpCert = false;
    this.rdpProbe = null;
    this.rdpPendingCfg = null;
    const isVnc = this.rdpSession !== null && this.rdpSession.proto === 'vnc';
    if (accepted && cfg !== null) {
      this.rdpStatus = '连接中...';
      this.showConnecting = true;
      if (isVnc) {
        // VNC：用户已确认，本次不再做指纹校验（自签名 / 证书轮换场景）
        const vcfg = cfg as VncConnectCfg;
        vcfg.vncExpectedCertificateFingerprintSha256 = '';
        this.doRdpConnect(vcfg);
        return;
      }
      // RDP：用户已确认风险，清空 pin 并放开根信任 / 主机名校验（仅本次连接有效）
      const rcfg = cfg as RdpConnectCfg;
      rcfg.expectedRdpCertificateFingerprintSha256 = '';
      rcfg.rdpAllowUntrustedRoot = true;
      rcfg.rdpAllowHostMismatch = true;
      rcfg.rdpCertificateAllowUnpinnedOnce = true;
      this.doRdpConnect(rcfg);
    } else {
      this.rdpStatus = '已取消';
      this.showConnecting = false;
    }
  }

  // ── RDP 顶部工具栏操作 ───────────────────────────────────────────────────
  // 请求原生重发关键帧（画面异常 / 卡死时手动恢复）
  private rdpToolbarRefresh(): void {
    if (this.rdpState.sessionId > 0) {
      try {
        testNapi.rdpRequestFrameRefresh(this.rdpState.sessionId);
      } catch (e) {
        // 忽略刷新异常
      }
    }
  }

  // 远端音频静音切换
  private rdpToolbarMute(): void {
    try {
      testNapi.rdpSetAudioMuted(!this.rdpMuted);
      this.rdpMuted = testNapi.rdpGetAudioMuted();
    } catch (e) {
      // 忽略音频控制异常
    }
  }

  // 发送 Ctrl+Alt+Del 组合键（远端锁屏 / 任务管理器）
  private rdpToolbarCtrlAltDel(): void {
    const sid = this.rdpState.sessionId;
    if (sid <= 0) {
      return;
    }
    const seq: number[] = [KeyCode.KEYCODE_CTRL_LEFT, KeyCode.KEYCODE_ALT_LEFT,
      KeyCode.KEYCODE_FORWARD_DEL];
    try {
      for (let i = 0; i < seq.length; i++) {
        testNapi.rdpSendKey(sid, seq[i], true);
      }
      for (let i = seq.length - 1; i >= 0; i--) {
        testNapi.rdpSendKey(sid, seq[i], false);
      }
    } catch (e) {
      // 忽略按键注入异常
    }
  }

  // 性能监视悬浮面板开关（开启时每秒采样一次）
  private rdpToolbarStats(): void {
    this.rdpShowStats = !this.rdpShowStats;
    if (this.rdpShowStats) {
      this.refreshRdpStats();
      if (this.rdpStatsTimer < 0) {
        this.rdpStatsTimer = setInterval((): void => {
          this.refreshRdpStats();
        }, 1000);
      }
    } else {
      this.stopRdpStats();
    }
  }

  private stopRdpStats(): void {
    if (this.rdpStatsTimer >= 0) {
      clearInterval(this.rdpStatsTimer);
      this.rdpStatsTimer = -1;
    }
  }

  // 采样一次渲染统计：面板每秒取一次原生指标快照
  private refreshRdpStats(): void {
    const sid = this.rdpState.sessionId;
    if (sid <= 0) {
      this.rdpStatsData = EMPTY_RDP_RENDER_STATS;
      return;
    }
    try {
      this.rdpStatsData = testNapi.rdpGetRenderStats(sid) as RdpRenderStats;
    } catch (e) {
      this.rdpStatsData = EMPTY_RDP_RENDER_STATS;
    }
  }

  // ── VNC 多显示器：布局刷新与显示区域切换 ─────────────────────────────────
  // RFB 协议没有「切换显示器」指令，服务端把多屏拼成一块 framebuffer 推送；
  // 这里只本地裁剪显示区域，并让原生只请求该子矩形以节省带宽。
  private refreshVncDisplayInfo(): void {
    const sid = this.rdpState.sessionId;
    if (!this.isVncSession() || sid <= 0) {
      this.vncDisplay = EMPTY_VNC_DISPLAY;
      return;
    }
    try {
      // 原生在任何情况下都会返回对象；ok=false 表示会话不存在或不是 VNC。
      const raw = testNapi.vncGetDisplayInfo(sid) as VncDisplaySnapshot;
      this.vncDisplay = raw.ok ? raw : EMPTY_VNC_DISPLAY;
    } catch (e) {
      this.vncDisplay = EMPTY_VNC_DISPLAY;
    }
  }

  // 切换显示区域（桌面坐标）；传整块桌面即「显示全部」
  private selectVncRegion(x: number, y: number, width: number, height: number): void {
    const sid = this.rdpState.sessionId;
    if (sid <= 0 || width <= 0 || height <= 0) {
      return;
    }
    try {
      if (testNapi.vncSelectDisplayRegion(sid, x, y, width, height)) {
        this.refreshVncDisplayInfo();
      }
    } catch (e) {
      // 忽略切换异常
    }
  }

  // 服务端未上报 ExtendedDesktopSize 时的比例兜底：按整块桌面切分
  private selectVncRatio(part: string): void {
    const w: number = this.vncDisplay.desktopWidth;
    const h: number = this.vncDisplay.desktopHeight;
    if (w <= 0 || h <= 0) {
      return;
    }
    const hw: number = Math.max(1, Math.floor(w / 2));
    const hh: number = Math.max(1, Math.floor(h / 2));
    if (part === 'left') {
      this.selectVncRegion(0, 0, hw, h);
    } else if (part === 'right') {
      this.selectVncRegion(w - hw, 0, hw, h);
    } else if (part === 'top') {
      this.selectVncRegion(0, 0, w, hh);
    } else if (part === 'bottom') {
      this.selectVncRegion(0, h - hh, w, hh);
    } else {
      this.selectVncRegion(0, 0, w, h);
    }
  }

  private vncRegionSelected(x: number, y: number, width: number, height: number): boolean {
    const v = this.vncDisplay;
    return v.viewX === x && v.viewY === y && v.viewWidth === width && v.viewHeight === height;
  }

  private vncIsFullDesktop(): boolean {
    const v = this.vncDisplay;
    return v.desktopWidth > 0 && v.desktopHeight > 0 && v.viewX === 0 && v.viewY === 0 &&
      v.viewWidth === v.desktopWidth && v.viewHeight === v.desktopHeight;
  }

  private vncScreenSelected(s: VncScreenItem): boolean {
    return this.vncRegionSelected(s.x, s.y, s.width, s.height);
  }

  private vncRatioSelected(part: string): boolean {
    const w: number = this.vncDisplay.desktopWidth;
    const h: number = this.vncDisplay.desktopHeight;
    if (w <= 0 || h <= 0) {
      return false;
    }
    const hw: number = Math.max(1, Math.floor(w / 2));
    const hh: number = Math.max(1, Math.floor(h / 2));
    if (part === 'left') {
      return this.vncRegionSelected(0, 0, hw, h);
    }
    if (part === 'right') {
      return this.vncRegionSelected(w - hw, 0, hw, h);
    }
    if (part === 'top') {
      return this.vncRegionSelected(0, 0, w, hh);
    }
    if (part === 'bottom') {
      return this.vncRegionSelected(0, h - hh, w, hh);
    }
    return this.vncIsFullDesktop();
  }

  // ── quickterm 监控/系统信息/进程事件处理 ──────────────────────────────────
  private onQuickMonitor(payload: string): void {
    try {
      const p = JSON.parse(payload) as Record<string, Object>;
      const sid = p['session_id'] as string;
      const tab = this.tabs.find((t: TermTab): boolean => t.sessionId === sid);
      if (!tab) {
        return;
      }
      // 先解除在途标记：成功与失败都算本轮结束，否则一次失败就让轮询停摆
      tab.monitorQuerying = false;
      if (p['ok'] === true) {
        this.parseMonitorJson(tab, p['data'] as string);
      }
    } catch (e) {
      hilog.error(DOMAIN, 'quickcore', 'quick monitor parse err');
    }
  }

  private onQuickSysinfo(payload: string): void {
    try {
      const p = JSON.parse(payload) as Record<string, Object>;
      const sid = p['session_id'] as string;
      const tab = this.tabs.find((t: TermTab): boolean => t.sessionId === sid);
      if (!tab) {
        return;
      }
      if (p['ok'] === true) {
        this.parseSysInfo(tab, p['data'] as string);
        if (tab.id === this.activeTabId && this.showSysInfo) {
          this.syncSysInfo(tab);
        }
      }
    } catch (e) {
      hilog.error(DOMAIN, 'quickcore', 'quick sysinfo parse err');
    }
  }

  private onQuickProc(payload: string): void {
    try {
      const p = JSON.parse(payload) as Record<string, Object>;
      const sid = p['session_id'] as string;
      const tab = this.tabs.find((t: TermTab): boolean => t.sessionId === sid);
      if (!tab) {
        return;
      }
      // 先解除在途标记：成功与失败都算本轮结束，否则一次失败就让轮询停摆
      tab.procQuerying = false;
      if (p['ok'] === true) {
        this.parseProcs(tab, p['data'] as string);
      }
    } catch (e) {
      hilog.error(DOMAIN, 'quickcore', 'quick proc parse err');
    }
  }

  // quick-exec 回执：进程操作类一次性命令的执行结果（stdout/stderr/退出码）。
  // 成功终止进程后先摘除该行做即时反馈，再回拉一次列表拿远端真实状态
  // （等下一轮 3s 轮询会让用户以为没生效）。
  private onQuickExec(payload: string): void {
    let r: QuickExecResult;
    try {
      r = JSON.parse(payload) as QuickExecResult;
    } catch (e) {
      hilog.error(DOMAIN, 'quickcore', 'quick exec parse err');
      return;
    }
    const tab = this.tabs.find((t: TermTab): boolean => t.sessionId === r.session_id);
    if (!tab) {
      return;
    }
    tab.execBusy = false;
    tab.execOk = r.ok;
    const out = r.stdout === null || r.stdout === undefined ? '' : r.stdout.trim();
    const err = r.stderr === null || r.stderr === undefined ? '' : r.stderr.trim();
    if (out.length > 0) {
      tab.execOut = out;
    } else if (err.length > 0) {
      tab.execOut = err;
    } else if (r.ok) {
      tab.execOut = '执行成功（远端无输出）';
    } else {
      const code = r.exit_status === null || r.exit_status === undefined
        ? '未知' : String(r.exit_status);
      tab.execOut = '执行失败，退出码 ' + code;
    }
    if (r.ok && tab.execPid.length > 0) {
      const gone = tab.execPid;
      tab.procs = tab.procs.filter((p: ProcRow): boolean => p.pid !== gone);
      setTimeout((): void => {
        if (tab.sessionId.length > 0 && tab.connected) {
          testNapi.quickProcQuery(tab.sessionId);
        }
      }, 600);
    }
    tab.execPid = '';
    this.tabs = this.tabs.slice();
  }

  // quick-causality 回执：进程因果链（溯源）结果。
  // 完全不参与监控轮询，只在用户点开进程时发起一次；因此没有在途计数，
  // 只需用发起时记下的 PID 做一次校验——事件是异步的，期间用户可能又点了别的进程。
  private onQuickCausality(payload: string): void {
    try {
      const p = JSON.parse(payload) as Record<string, Object>;
      const sid = p['session_id'] as string;
      const tab = this.tabs.find((t: TermTab): boolean => t.sessionId === sid);
      if (!tab) {
        return;
      }
      tab.causalityQuerying = false;
      const want = tab.causalityPid;
      if (want.length === 0) {
        return;
      }
      if (p['ok'] === true) {
        const report = JSON.parse(p['data'] as string) as CausalityReport;
        if (String(report.pid) === want) {
          tab.causality = report;
        }
      } else {
        // 通道失败（会话断开 / 命令被拒）：给一个空报告，让弹窗显示原因而不是一直转圈
        tab.causality = {
          found: false,
          degraded: false,
          pid: parseInt(want),
          nodes: [],
          warnings: [],
          cwd: '',
          exe: '',
          reason: '采集失败：会话不可用或远端拒绝执行'
        };
      }
      this.tabs = this.tabs.slice();
    } catch (e) {
      hilog.error(DOMAIN, 'quickcore', 'quick causality parse err');
    }
  }

  // 阈值告警：CPU / 内存 / 磁盘连续两次采样超阈值 → 系统通知。
  // 只在应用后台时提醒（前台用户正看着面板），同一指标 15 分钟内不重复推送。
  private checkAlerts(tab: TermTab): void {
    if (!this.alertEnabled) {
      return;
    }
    if (AppStorage.get<boolean>('appInBackground') !== true) {
      return;
    }
    let disk = 0;
    for (const d of tab.diskList) {
      disk = Math.max(disk, Math.round(d.percent * 100));
    }
    this.alertOne(tab, 'cpu', tab.cpuUsage, this.alertCpu, 'CPU');
    this.alertOne(tab, 'mem', tab.memUsage, this.alertMem, '内存');
    this.alertOne(tab, 'disk', disk, this.alertDisk, '磁盘');
  }

  private alertOne(tab: TermTab, kind: string, value: number, limit: number, label: string): void {
    const key = tab.id + '|' + kind;
    const streak = value >= limit ? (this.alertStreak.get(key) ?? 0) + 1 : 0;
    this.alertStreak.set(key, streak);
    if (streak < ALERT_STREAK) {
      return;
    }
    const last = this.alertLastPush.get(key) ?? 0;
    if (Date.now() - last < ALERT_DEDUP_MS) {
      return;
    }
    this.alertLastPush.set(key, Date.now());
    const host = tab.session ? tab.session.displayHost() : '终端';
    notificationManager.publish({
      id: ALERT_NOTIFY_ID,
      content: {
        notificationContentType: notificationManager.ContentType.NOTIFICATION_CONTENT_BASIC_TEXT,
        normal: {
          title: host + ' ' + label + ' ' + value + '%',
          text: '已连续两次超过阈值 ' + limit + '% ，请留意',
          additionalText: 'QuickTerm'
        }
      }
    }).catch((e: BusinessError): void => {
      hilog.error(DOMAIN, 'quickcore', 'alert notify err %{public}d', e.code);
    });
  }

  // ── 加速卡 / 容器采集结果 ────────────────────────────────────────────────
  // 三者 payload 统一为 { session_id, ok, data }，data 是 parse_* 输出的 JSON 串。
  // 采集失败（SSH 通道异常）时静默保留上一次数据，避免面板闪成空态。

  private onQuickGpu(payload: string): void {
    this.applyAccelData(payload, (tab: TermTab, data: string): void => {
      tab.gpu = JSON.parse(data) as GpuOverview;
    });
  }

  private onQuickNpu(payload: string): void {
    this.applyAccelData(payload, (tab: TermTab, data: string): void => {
      tab.npu = JSON.parse(data) as NpuOverview;
    });
  }

  private onQuickDocker(payload: string): void {
    this.applyAccelData(payload, (tab: TermTab, data: string): void => {
      tab.docker = JSON.parse(data) as DockerOverview;
    });
  }

  private applyAccelData(payload: string, assign: (tab: TermTab, data: string) => void): void {
    try {
      const p = JSON.parse(payload) as Record<string, Object>;
      const sid = p['session_id'] as string;
      const tab = this.tabs.find((t: TermTab): boolean => t.sessionId === sid);
      if (!tab) {
        return;
      }
      // 各分段回传（成功或失败）都要递减在途计数，全部到齐才放行下一轮
      if (tab.accelPending > 0) {
        tab.accelPending = tab.accelPending - 1;
      }
      if (p['ok'] === true) {
        assign(tab, p['data'] as string);
      }
      // 本轮就是这次连接的首轮探测：本段收齐即给它下结论（决定这两个区块此后显不显示）。
      // 判断条件里的 accelSniffDone 为 false 恰好等价于「当前这一轮是嗅探轮」——
      // 因为非嗅探轮的前提就是这个标志已经为 true。
      if (!tab.accelSniffDone && tab.accelPending === 0) {
        this.finalizeAccelSniff(tab);
      }
    } catch (e) {
      hilog.error(DOMAIN, 'quickcore', 'quick accel parse err');
    }
  }

  private onQuickDockerRes(payload: string): void {
    try {
      const p = JSON.parse(payload) as Record<string, Object>;
      const sid = p['session_id'] as string;
      const tab = this.tabs.find((t: TermTab): boolean => t.sessionId === sid);
      if (!tab) {
        return;
      }
      tab.dockerResQuerying = false;
      if (p['ok'] === true) {
        tab.dockerRes = JSON.parse(p['data'] as string) as DockerResources;
      }
    } catch (e) {
      hilog.error(DOMAIN, 'quickcore', 'quick docker resources parse err');
    }
  }

  private onQuickDockerInspect(payload: string): void {
    try {
      const p = JSON.parse(payload) as Record<string, Object>;
      const sid = p['session_id'] as string;
      const cid = p['container_id'] as string;
      const tab = this.tabs.find((t: TermTab): boolean => t.sessionId === sid);
      if (!tab) {
        return;
      }
      // 丢弃已切走容器的迟到响应（用户可能连点了两个容器）
      if (tab.dockerInspectId !== cid) {
        return;
      }
      tab.dockerInspectQuerying = false;
      if (p['ok'] === true) {
        tab.dockerInspect = JSON.parse(p['data'] as string) as DockerContainerDetails;
      } else {
        tab.dockerInspect = null;
        this.getUIContext().getPromptAction().showToast({
          message: '容器详情读取失败: ' + (p['error'] as string).substring(0, 80)
        });
      }
    } catch (e) {
      hilog.error(DOMAIN, 'quickcore', 'quick docker inspect parse err');
    }
  }

  // 打开进程操作浮层，同时发起一次因果链（溯源）查询。
  // 因果链是「用户显式触发」的一次性查询，不参与 3s 轮询：进程状态随时会变，
  // 每次打开都重新拉一遍；换进程时先把上一条链清掉，免得旧结果回来与新目标混在一起。
  private openProcAction(p: ProcRow): void {
    this.procActionRow = p;
    this.showProcAction = true;
    const tab = this.activeTab;
    tab.causality = null;
    tab.causalityPid = '';
    tab.causalityQuerying = false;
    const pid = parseInt(p.pid);
    if (isNaN(pid) || pid <= 0 || tab.sessionId.length === 0 || !tab.connected) {
      this.tabs = this.tabs.slice();
      return;
    }
    tab.causalityPid = p.pid;
    tab.causalityQuerying = true;
    testNapi.quickCausalityQuery(tab.sessionId, pid);
    this.tabs = this.tabs.slice();
  }

  // 打开 Docker 弹窗：立即拉一次容器列表，镜像/卷/网络/Compose 由弹窗按页请求。
  // keepTab 为 true 时保留当前页签与已展开的详情 —— 左侧容器页的「完整容器管理」
  // 走这条路：用户正看着「卷」时点进去，不该被弹回「容器」。
  private openDocker(keepTab: boolean = false): void {
    const tab = this.activeTab;
    if (tab.sessionId === '') {
      this.getUIContext().getPromptAction().showToast({ message: '当前会话未连接' });
      return;
    }
    if (!keepTab) {
      this.dockerTab = DockerTab.CONTAINERS;
      tab.dockerInspect = null;
      tab.dockerInspectId = '';
    }
    this.showDocker = true;
    // 面板需要显示容器尺寸，此处取完整数据（面板打开期间轮询也走完整模式）
    testNapi.quickDockerQuery(tab.sessionId, true);
  }

  // 从左栏容器页点某个容器：打开完整管理弹窗并直接展开该容器详情
  private openDockerInspect(containerId: string): void {
    const tab = this.activeTab;
    if (tab.sessionId === '' || containerId === '') {
      return;
    }
    this.dockerTab = DockerTab.CONTAINERS;
    this.showDocker = true;
    this.requestDockerInspect(containerId);
  }

  // 左栏容器页的「重新检测」：远端可能刚装好 docker，或用户刚被加进 docker 组。
  // 监控开着时清零嗅探状态，让轮询重新判定并恢复周期采集；关着时只补一轮一次性探测 ——
  // 这个动作的语义是「重新取一次数」，不该顺手把用户的开关拨开。
  private redetectContainer(): void {
    if (this.containerMonitorEnabled) {
      this.rearmAccelSniff(false);
    } else {
      this.probeDockerOnce();
    }
  }

  // 按需探测容器列表：容器监控关着时，左栏「容器」页就靠它取数 ——
  // 开关只决定「要不要后台每 10s 轮询」，与「这一页能不能用」无关。
  // minGapMs 是节流窗口：页面入口用默认值，挡掉「刚切进这一页」与「紧接着手点刷新」
  // 在同一瞬间各发一轮；定时器那条兜底路径放宽到 30s，避免响应一直不来时反复空发。
  private probeDockerOnce(minGapMs: number = 1500): void {
    const tab = this.activeTab;
    if (tab.sessionId === '' || !tab.connected) {
      return;
    }
    const now = Date.now();
    if (now - tab.lastDockerProbe < minGapMs) {
      return;
    }
    tab.lastDockerProbe = now;
    // 左栏容器页要显示可写层尺寸，固定走完整采集（--size）
    testNapi.quickDockerQuery(tab.sessionId, true);
  }

  // 按需拉取镜像/卷/网络/Compose（同一会话 3s 内不重复请求）
  private requestDockerResources(): void {
    const tab = this.activeTab;
    if (tab.sessionId === '' || tab.dockerResQuerying) {
      return;
    }
    tab.dockerResQuerying = true;
    testNapi.quickDockerResourcesQuery(tab.sessionId);
  }

  private requestDockerInspect(containerId: string): void {
    const tab = this.activeTab;
    if (tab.sessionId === '' || containerId === '') {
      return;
    }
    tab.dockerInspect = null;
    tab.dockerInspectId = containerId;
    tab.dockerInspectQuerying = true;
    testNapi.quickDockerInspectQuery(tab.sessionId, containerId);
  }

  // ── 连接后的初始目录 ──────────────────────────────────────────────────────

  // 向内核请求远端家目录（SFTP canonicalize "."，单次往返、毫秒级）。
  // 回传后由 onQuickSftpHome 把它设为文件面板的初始目录。
  private requestInitialSftpDir(tab: TermTab): void {
    if (tab.sessionId === '') {
      return;
    }
    this.sftpHomePending.add(tab.id);
    const req = testNapi.quickSftpHome(tab.sessionId);
    hilog.info(DOMAIN, 'quickcore', 'sftp home req sid=%{public}s req=%{public}d', tab.sessionId, req);
    // 兜底：家目录迟迟不回（服务端未开 SFTP 子系统等）时放弃等待，
    // 沿用连接时已发出的 '/' 列目录，保持旧行为不倒退。
    setTimeout((): void => {
      if (this.sftpHomePending.has(tab.id)) {
        this.sftpHomePending.delete(tab.id);
        hilog.info(DOMAIN, 'quickcore', 'sftp home timeout sid=%{public}s', tab.sessionId);
      }
    }, 1500);
  }

  private onQuickSftpHome(payload: string): void {
    let sid = '';
    let ok = false;
    let home = '';
    try {
      const p = JSON.parse(payload) as Record<string, Object>;
      sid = p['session_id'] as string;
      ok = p['ok'] === true;
      home = ok ? (p['data'] as string) : '';
    } catch (e) {
      return;
    }
    const tab = this.tabs.find((t: TermTab): boolean => t.sessionId === sid);
    // 只认仍在等初始目录的标签：若首个 cwd 已抢先确定目录，家目录回传应被忽略
    if (!tab || !this.sftpHomePending.has(tab.id)) {
      return;
    }
    this.sftpHomePending.delete(tab.id);
    const dir = (home.length > 0 && home.startsWith('/')) ? home : '/';
    hilog.info(DOMAIN, 'quickcore', 'sftp home sid=%{public}s ok=%{public}s dir=%{public}s',
      sid, String(ok), dir);
    // 家目录就是根（或查询失败）：连接时已列过 '/'，不必重复请求
    if (dir === tab.sftpPath) {
      return;
    }
    this.applyInitialSftpDir(tab, dir);
  }

  // 把初始目录落到面板：活动标签直接切过去；非活动标签只记路径 + 标记待刷新，
  // 切回该标签时由 loadActive 补列目录（面板是全局单例，不能替别的标签切）。
  private applyInitialSftpDir(tab: TermTab, dir: string): void {
    tab.sftpPath = dir;
    if (tab.id !== this.activeTabId) {
      this.cwdStaleTabs.add(tab.id);
      return;
    }
    this.sftpPath = dir;
    this.selectedNames = [];
    tab.selectedNames = [];
    this.rebuildTree();
    this.sftpTreeGoto(dir);
  }

  // ── quickterm SFTP 事件处理 ────────────────────────────────────────────────
  private onQuickSftpList(payload: string): void {
    try {
      const p = JSON.parse(payload) as Record<string, Object>;
      const sid = p['session_id'] as string;
      const tab = this.tabs.find((t: TermTab): boolean => t.sessionId === sid);
      if (!tab) {
        // 标签已关闭也必须复位，否则 sftpLoading 永久为 true，整个文件面板卡死
        this.resumeSftpQueue();
        return;
      }
      // 必须先快照本次响应对应的请求路径，再补发排队请求：resumeSftpQueue 会经
      // sftpListPath 同步改写 tab.sftpPath，顺序颠倒会把本次数据挂到下一个目录的
      // 键上——连接后 '/' 的数据被挂到 cwd 目录，目录树里 '/' 便永远没有子节点
      // （表现为根目录不展开，手动点一下 '/' 才出来）
      const dirPath = this.cdReqPath !== '' ? this.cdReqPath : tab.sftpPath;
      this.resumeSftpQueue();
      if (p['ok'] !== true) {
        hilog.info(DOMAIN, 'quickcore', 'sftp list err: %{public}s', String(p['error'] ?? ''));
        tab.sftpEntries = [];
        if (tab.id === this.activeTabId) {
          this.setSftpEntries([]);
        }
        return;
      }
      const arr = (p['data'] as object[]) ?? [];
      const list: SftpEntry[] = [];
      for (const item of arr) {
        const o = item as Record<string, Object>;
        list.push(new SftpEntry(o['name'] as string, o['is_dir'] as boolean,
          o['size'] as number, o['mtime'] as number));
      }
      list.sort((a: SftpEntry, b: SftpEntry): number => {
        if (a.isDir !== b.isDir) {
          return a.isDir ? -1 : 1;
        }
        return a.name < b.name ? -1 : 1;
      });
      const dirsOnly = list.filter((e: SftpEntry): boolean => e.isDir);
      // cd 补全专用响应：只喂补全列表，不动文件面板
      if (this.cdPopupOpen && this.cdReqPath !== '' && dirPath === this.cdReqPath) {
        this.cdReqPath = '';
        tab.treeDirs.set(dirPath, dirsOnly);
        this.cdAllDirs = dirsOnly;
        this.cdEntries = dirsOnly.filter((e: SftpEntry): boolean => e.name.startsWith(this.cdPrefix));
        if (this.cdFromTab) {
          if (this.cdEntries.length === 1) {
            this.confirmCdEntry(0);
            return;
          }
          if (this.cdEntries.length > 1) {
            this.cdFromTab = false;
          }
        }
        return;
      }
      tab.treeDirs.set(dirPath, dirsOnly);
      tab.sftpEntries = list;
      hilog.info(DOMAIN, 'quickcore', 'sftp list ok dir=%{public}s n=%{public}d active=%{public}s',
        dirPath, list.length, String(tab.id === this.activeTabId));
      if (this.cdPopupOpen && dirPath === this.cdBaseDir) {
        this.cdAllDirs = dirsOnly;
        this.cdEntries = dirsOnly.filter((e: SftpEntry): boolean => e.name.startsWith(this.cdPrefix));
        if (this.cdFromTab) {
          if (this.cdEntries.length === 1) {
            this.confirmCdEntry(0);
            return;
          }
          if (this.cdEntries.length > 1) {
            this.cdFromTab = false;
          }
        }
      }
      if (tab.id === this.activeTabId) {
        this.setSftpEntries(list);
        this.rebuildTree();
      }
    } catch (e) {
      hilog.info(DOMAIN, 'quickcore', 'onQuickSftpList err: %{public}s', JSON.stringify(e));
    }
  }

  private onQuickSftpText(payload: string): void {
    try {
      const p = JSON.parse(payload) as Record<string, Object>;
      const sid = p['session_id'] as string;
      const tab = this.tabs.find((t: TermTab): boolean => t.sessionId === sid);
      // loading 是全局状态：无论响应所属标签是否活动都必须复位并补发排队请求，
      // 否则非活动标签的文本响应会漏掉复位，导致列目录守卫永久卡死
      this.resumeSftpQueue();
      if (!tab || tab.id !== this.activeTabId) {
        return;
      }
      if (p['ok'] !== true) {
        // 双击入口：远端拒绝（二进制 / 超大 / 无权限）→ 回退为下载，保持双击的直觉
        if (this.editorAutoFallback) {
          this.editorAutoFallback = false;
          const fallback = this.sftpEntries.find((it: SftpEntry): boolean => it.name === this.editorTargetName);
          if (fallback !== undefined && !fallback.isDir) {
            this.getUIContext().getPromptAction().showToast({ message: '该文件不支持内置编辑，已转为下载' });
            this.downloadEntry(fallback);
            return;
          }
        }
        this.getUIContext().getPromptAction().showToast({ message: '读取失败: ' + String(p['error'] ?? '') });
        return;
      }
      const file = p['data'] as Record<string, Object>;
      this.sftpTextContent = (file['content'] as string) ?? '';
      this.sftpTextBaseContent = this.sftpTextContent;
      this.sftpTextPath = (file['path'] as string) ?? this.joinPath(this.sftpPath, this.editorTargetName);
      this.refreshHlLines();
      this.sftpTextSize = (file['size'] as number) ?? this.sftpTextContent.length;
      this.sftpTextMtime = (file['mtime'] as number) ?? 0;
      // 记录基线快照：保存时若远端 mtime/size/hash 与它不一致，说明文件被他人改过
      this.sftpTextHash = (file['contentHash'] as string) ?? '';
      // 换文件：清空查找状态并按新内容重建行索引（光标回到首行首列）
      this.sftpSearchQuery = '';
      this.sftpReplaceQuery = '';
      this.sftpMatches = [];
      this.sftpMatchCount = 0;
      this.sftpMatchIndex = 0;
      this.sftpCaretLine = 1;
      this.sftpCaretCol = 1;
      this.sftpRebuildLineIndex();
      this.sftpTextDirty = false;
      this.sftpTextSaved = false;
      // 新的一次编辑会话：重置自动备份状态，下次保存重新生成 .bak
      this.sftpBackupDone = false;
      this.sftpBackupReqId = -1;
      this.editorAutoFallback = false;
      this.sftpEditorTitle = this.sftpTextPath;
      this.showSftpTextEditor = true;
    } catch (e) {
      hilog.info(DOMAIN, 'quickcore', 'onQuickSftpText err: %{public}s', JSON.stringify(e));
    }
  }

  // 头字节嗅探结果（双击扩展名未知的文件时发起）。
  // 判定规则：命中图片魔数 → 图片查看器；否则一律退回文本编辑器，
  // 由编辑器自身的失败分支（二进制/超大）再回退为下载——与原有双击直觉一致。
  private onQuickSftpHead(payload: string): void {
    try {
      const p = JSON.parse(payload) as Record<string, Object>;
      const reqId = p['requestId'] as number;
      if (this.sniffReqId < 0 || reqId !== this.sniffReqId) {
        return; // 过期响应：用户已改双击别的文件
      }
      this.sniffReqId = -1;
      const target = this.sniffTarget;
      this.sniffTarget = null;
      if (target === null) {
        return;
      }
      // 列表可能已刷新，按名字重新定位；找不到就用当时那一份（size/mtime 可能略旧）
      const entry = this.sftpEntries.find((it: SftpEntry): boolean => it.name === target.name) ?? target;
      if (p['ok'] !== true) {
        // 嗅探失败（无权限/会话已断）：退回编辑器路径，其失败分支会转下载
        hilog.info(DOMAIN, 'quickcore', 'sniff head failed: %{public}s', String(p['error'] ?? ''));
        this.sftpViewEntry(entry, false, true);
        return;
      }
      const data = p['data'] as Record<string, Object>;
      const kind = imageKindFromHead((data['headHex'] as string) ?? '');
      if (kind.length > 0) {
        hilog.info(DOMAIN, 'quickcore', 'sniff head → image(%{public}s): %{public}s', kind, entry.name);
        this.openImageEntry(entry);
        return;
      }
      this.sftpViewEntry(entry, false, true);
    } catch (e) {
      hilog.info(DOMAIN, 'quickcore', 'onQuickSftpHead err: %{public}s', JSON.stringify(e));
    }
  }

  private onQuickSftpDone(payload: string): void {
    try {
      const p = JSON.parse(payload) as Record<string, Object>;
      const sid = p['session_id'] as string;
      const tab = this.tabs.find((t: TermTab): boolean => t.sessionId === sid);
      if (!tab) {
        return;
      }
      const ok = p['ok'] === true;
      const reqId = p['requestId'] as number;
      // 保存前的自动备份完成 → 接着发起正式写入。
      // 备份与正文必须串行：同一 SFTP 会话并发写请求会互相干扰。
      if (this.sftpBackupReqId >= 0 && reqId === this.sftpBackupReqId) {
        this.sftpBackupReqId = -1;
        if (ok) {
          this.sftpBackupDone = true;
        } else {
          // 备份失败不阻断保存（例如目标目录只读），仅提示
          this.getUIContext().getPromptAction().showToast({ message: '备份失败，继续保存' });
        }
        this.sftpWriteTextBody(sid);
        return;
      }
      // 图片查看器的落地下载完成（不占用 downloading，故先于下载分支匹配）
      if (this.sftpImageReqId >= 0 && reqId === this.sftpImageReqId) {
        this.onSftpImageDone(ok, p);
        return;
      }
      // 下载完成事件（按 requestId 精确匹配，避免与普通 SFTP 操作串扰）
      if (this.downloading && reqId === this.downloadReqId) {
        if (this.downloadCanceled) {
          this.failDownload(); // 已取消：后端传输可能仍在继续，结果忽略
        } else if (ok) {
          this.finishDownload();
        } else {
          this.failDownload();
          this.getUIContext().getPromptAction().showToast({ message: '下载失败: ' + String(p['error'] ?? '') });
        }
        return;
      }
      // 上传完成事件（按 requestId 精确匹配）
      if (this.uploading && reqId === this.uploadReqId) {
        this.cleanupUploadTmp();
        if (ok) {
          this.addTransfer(this.uploadName, this.uploadTotal, '已完成', '上传');
          this.getUIContext().getPromptAction().showToast({ message: '上传完成: ' + this.uploadName });
        } else {
          this.addTransfer(this.uploadName, this.uploadAcc, '失败', '上传');
          this.getUIContext().getPromptAction().showToast({ message: '上传失败: ' + String(p['error'] ?? '') });
        }
        this.uploadReqId = -1;
        this.uploadTransferId = '';
        this.uploadPaused = false;
        // 继续队列中下一个文件；队列耗尽时内部复位 uploading
        this.uploadStartNext();
        if (tab.id === this.activeTabId) {
          this.sftpList(); // 上传后远端目录发生变化，刷新
        }
        return;
      }
      // 编辑器保存完成（按 requestId 匹配，与普通 SFTP 操作区分）
      if (this.sftpTextSaving && reqId === this.sftpSaveReqId) {
        this.sftpTextSaving = false;
        this.sftpSaveReqId = -1;
        if (ok) {
          const d = p['data'] as Record<string, Object> | undefined;
          const status = d ? (d['status'] as string) : 'saved';
          if (status === 'conflict') {
            // 远端已被他人修改：交给用户决定重新加载还是强行覆盖
            this.handleSftpSaveConflict(sid);
          } else {
            this.sftpTextBaseContent = this.sftpTextContent;
            this.sftpTextDirty = false;
            this.sftpTextSaved = true;
            const sz = d ? (d['size'] as number) : 0;
            const mt = d ? (d['mtime'] as number) : 0;
            this.sftpTextSize = sz > 0 ? sz : this.sftpTextContent.length;
            this.sftpTextMtime = mt > 0 ? mt : this.sftpTextMtime;
            // 基线快照同步到刚写入的版本，否则下一次保存会被自己判成冲突
            const h: string = d ? ((d['contentHash'] as string) ?? '') : '';
            if (h.length > 0) {
              this.sftpTextHash = h;
            }
            this.getUIContext().getPromptAction().showToast({ message: '已保存' });
          }
        } else {
          this.getUIContext().getPromptAction().showToast({ message: '保存失败: ' + String(p['error'] ?? '') });
        }
        // 保存后远端目录发生变化，刷新文件列表（大小/时间）
        if (tab.id === this.activeTabId) {
          this.sftpList();
        }
        return;
      }
      // 普通 SFTP 操作完成（mkdir/rm/rename/newfile 等）
      this.sftpLoading = false;
      if (this.pendingListPath.length > 0) {
        this.resumeSftpQueue();
      } else if (tab.id === this.activeTabId) {
        this.sftpList();
      }
      if (!ok) {
        this.getUIContext().getPromptAction().showToast({ message: '操作失败: ' + String(p['error'] ?? '') });
      }
    } catch (e) {
      hilog.info(DOMAIN, 'quickcore', 'onQuickSftpDone err: %{public}s', JSON.stringify(e));
    }
  }

  // 文件传输进度（进度 / 暂停 / 恢复 / 目录子项计数均由 transfer-event 回报）
  private onQuickTransfer(ev: QuickTransferEvent): void {
    if (ev.direction === 'download' && this.downloading) {
      // 记录 transferId：暂停/恢复/取消需要它（事件先于用户操作到达）
      if (ev.id.length > 0) {
        this.downloadTransferId = ev.id;
      }
      // 目录传输：顶层目录事件携带子项总数/完成数，进度按"已传文件数"呈现
      if (ev.kind === 'directory') {
        this.downloadIsDir = true;
        if (ev.item_count_total != null && ev.item_count_total > 0) {
          this.downloadDirTotal = ev.item_count_total;
        }
        if (ev.item_count_completed != null) {
          this.downloadDirDone = ev.item_count_completed;
        }
      }
      if (ev.status === 'paused') {
        this.downloadPaused = true;
        return;
      }
      if (ev.status === 'resumed') {
        this.downloadPaused = false;
      }
      this.downloadAcc = ev.bytes_transferred;
      this.downloadTotal = ev.total_size;
      // 节流渲染：每累计 256KB 或到达末尾才刷新进度与网速（后端 50ms 一次回报）
      if (ev.bytes_transferred - this.downloadDone >= 256 * 1024 ||
        ev.bytes_transferred >= this.downloadTotal) {
        this.downloadDone = ev.bytes_transferred;
        this.updateTransferSpeed(ev.bytes_transferred);
      }
    } else if (ev.direction === 'upload' && this.uploading) {
      if (ev.id.length > 0) {
        this.uploadTransferId = ev.id;
      }
      if (ev.status === 'paused') {
        this.uploadPaused = true;
        return;
      }
      if (ev.status === 'resumed') {
        this.uploadPaused = false;
      }
      this.uploadAcc = ev.bytes_transferred;
      this.uploadTotal = ev.total_size;
      if (ev.bytes_transferred - this.uploadDone >= 256 * 1024 ||
        ev.bytes_transferred >= this.uploadTotal) {
        this.uploadDone = ev.bytes_transferred;
        this.updateTransferSpeed(ev.bytes_transferred);
      }
    }
  }

  // 隧道运行时状态（tunnel_id 关联）
  // 隧道运行时状态 → TunnelInfo：按 tunnelId（=TunnelInfo.key）定位所属标签，
  // 更新 state / msg；closed 时移除。事件是全局的（隧道按 connection_id 归属标签）。
  private onQuickTunnelState(s: QuickTunnelState): void {
    hilog.info(DOMAIN, 'quickcore', 'tunnel state id=%{public}s status=%{public}s', s.tunnelId, s.status);
    const state = this.mapTunnelState(s.status);
    for (const tab of this.tabs) {
      const idx = tab.tunnels.findIndex((t: TunnelInfo): boolean => t.key === s.tunnelId);
      if (idx < 0) {
        continue;
      }
      const list = tab.tunnels.slice();
      if (state === 'closed') {
        list.splice(idx, 1);
      } else {
        const cur = list[idx];
        list.splice(idx, 1, {
          key: cur.key,
          kind: cur.kind,
          name: cur.name,
          state: state,
          listen: cur.listen,
          listenPort: cur.listenPort,
          actualPort: cur.actualPort,
          target: cur.target,
          targetPort: cur.targetPort,
          msg: s.error ?? (state === 'error' ? '隧道错误' : ''),
        });
      }
      tab.tunnels = list;
      if (tab.id === this.activeTabId) {
        this.tunnels = list;
      }
      return;
    }
  }

  // 后端 TunnelRuntimeStatus（snake_case）→ 前端 TunnelInfo.state
  private mapTunnelState(status: string): string {
    if (status === 'running') {
      return 'listening';
    }
    if (status === 'error') {
      return 'error';
    }
    if (status === 'stopped' || status === 'disconnected') {
      return 'closed';
    }
    return 'starting'; // starting | reconnecting
  }

  // ── 事件路由（按 sessionId 找到所属标签）────────────────────────────────
  // 事件回调来自 native 线程（TSFN），处理链抛出的未捕获异常会导致 jscrash 闪退，
  // 因此整体兜底捕获并记录
  onEvent(sid: number, type: number, data: Uint8Array): void {
    try {
      this.handleEvent(sid, type, data);
    } catch (e) {
      hilog.error(DOMAIN, 'quickcore', 'onEvent err type=%{public}d: %{public}s', type, JSON.stringify(e));
    }
  }

  private handleEvent(sid: number, type: number, data: Uint8Array): void {
    if (type >= EVT_PROBE) {
      hilog.info(DOMAIN, 'quickcore', 'evt sid=%{public}d type=%{public}d len=%{public}d',
        sid, type, data.byteLength);
    }
    // 主机在线探测（全局事件，与标签无关）：侧栏红绿点
    if (type === EVT_PROBE) {
      const probeStr = this.decoder.decodeToString(data);
      hilog.info(DOMAIN, 'quickcore', 'probe raw: %{public}s sessions=%{public}d',
        probeStr, this.sessions.length);
      try {
        const r = JSON.parse(probeStr) as ProbeResult;
        let changed = false;
        this.sessions.forEach((s: Session): void => {
          if (s.host === r.host && parseInt(s.port || '22') === r.port && s.online !== (r.ok ? 1 : 0)) {
            s.online = r.ok ? 1 : 0;
            changed = true;
            }
        });
        hilog.info(DOMAIN, 'quickcore', 'probe done changed=%{public}s', String(changed));
        if (changed) {
          this.sessions = this.sessions.slice();
          this.saveAll();
          }
      } catch (e) {
        hilog.error(DOMAIN, 'quickcore', 'probe parse err: %{public}s', JSON.stringify(e));
      }
      return;
    }
    // keyboard-interactive MFA 提示：弹窗让用户输入验证码/动态口令
    // 无论普通标签还是测试连接（sid===testSid）都需处理，故放在 testSid 分支之前
    if (type === EVT_MFA_PROMPT) {
      const raw = this.decoder.decodeToString(data);
      try {
        const m = JSON.parse(raw) as MfaPromptInfo;
        this.mfaSid = sid;
        this.mfaHost = m.host ?? '';
        this.mfaPrompt = m.prompt ?? '';
        this.mfaEcho = m.echo === true;
        this.mfaInput = '';
        this.showMfaPrompt = true;
      } catch (e) {
        hilog.error(DOMAIN, 'quickcore', 'mfa prompt parse err: %{public}s', JSON.stringify(e));
        testNapi.mfaCancel(sid);
      }
      return;
    }
    const tab = this.tabs.find((t: TermTab): boolean => t.kind === 'terminal' && t.sessionId === String(sid));
    if (!tab) {
      // sid=0 的 EVT_ERROR 来自 Rust panic hook
      if (sid === 0 && type === EVT_ERROR) {
        const pmsg = this.decoder.decodeToString(data);
        hilog.error(DOMAIN, 'quickcore', 'rust panic: %{public}s', pmsg);
        this.getUIContext().getPromptAction().showToast({ message: 'PANIC: ' + pmsg.substring(0, 120), duration: 8000 });
      }
      return;
    }
    const isActive = tab.id === this.activeTabId;
    if (type === EVT_TERM_LINES) {
      // 新增历史行（段式带颜色）：仅入内存缓冲（每标签独立，关标签随对象释放）
      const active = this.tabs.find((t: TermTab): boolean => t.sessionId === String(sid));
      if (active) {
        const newSegs = this.parseSegLines(data);
        hilog.info(DOMAIN, 'quickcore', 'term lines +{public}d total={public}d', newSegs.length, active.histSegs.length + newSegs.length);
        const added = newSegs.length;
        active.histSegs.push(...newSegs);
        if (active.histSegs.length > 22000) {
          active.histSegs = active.histSegs.slice(-20000);
          }
        if (active.id === this.activeTabId) {
          const sm = active.histSegs.length;
          // 回看锚点：新行推入历史时视口跟随（保持所见内容不动）
          if (this.frame.viewOffset > 0) {
            this.frame.viewOffset = Math.min(sm, this.frame.viewOffset + added);
            }
          this.scheduleDraw();
          }
      }
    } else if (type === EVT_SCREEN) {
      // 本地回看中：保留该标签的本地视口位置（Rust 侧始终回实时屏 view_offset=0）
      const prevOffset = tab.frame.viewOffset;
      const newFrame = this.parseScreen(data);
      // 后台通知：记录最近输出时刻（用于判定「后台命令执行完成」）
      this.lastTermOutputTick = Date.now();
      if (AppStorage.get<boolean>('appInBackground') === true) {
        this.bgHadOutput = true;
      }
      // 文本高亮：对新帧逐行计算匹配区间（draw 直接消费缓存）
      if (this.highlightRules.length > 0) {
        this.hlCache = [];
        const hlLines = newFrame.lines;
        for (let r = 0; r < hlLines.length; r++) {
          this.hlCache.push(hlLines[r].length > 0
            ? computeHighlights(hlLines[r], this.highlightRules) : []);
          }
      }
      if (!this.firstScreenLogged.has(sid)) {
        this.firstScreenLogged.add(sid);
        const s = newFrame.lines.join(' | ').substring(0, 400);
        hilog.info(DOMAIN, 'quickcore', 'first screen sid=%{public}d rows=%{public}d: %{public}s', sid, newFrame.rows, s);
      }
      if (prevOffset > 0) {
        newFrame.viewOffset = Math.min(prevOffset, tab.histSegs.length);
      }
      tab.frame = newFrame;
      if (isActive) {
        this.frame = tab.frame;
        this.scheduleDraw();
      }
    } else if (type === EVT_CONNECTED) {
      tab.connected = true;
      tab.status = '已连接';
      tab.monitoring = false;
      // 新会话（含重连）不存在旧会话的在途探测，清空标记让轮询立即恢复
      tab.monitorQuerying = false;
      tab.procQuerying = false;
      tab.accelPending = 0;
      this.showConnecting = false;
      this.showConnectFail = false;
      // 设置中开启「连接后自动录制」时，连接成功立即开录
      this.maybeAutoStartRecording(tab);
      // 连接后自动采集一次详细系统信息：填充运行状态栏的硬件架构/操作系统
      setTimeout((): void => {
        if (tab.connected && tab.sessionId !== '') {
          testNapi.quickSysinfoQuery(tab.sessionId);
        }
      }, 1500);
      // 批量执行：连接成功即自动执行挂起命令，并更新批量结果状态
      if (tab.pendingCmd.length > 0) {
        const cmd = tab.pendingCmd;
        tab.pendingCmd = '';
        setTimeout((): void => {
          // 等待 shell 提示符稳定后再发送
          testNapi.quickWrite(tab.sessionId, this.strBytes(cmd + '\r'));
        }, 500);
        this.updateBatchResult(tab.id, tab.sessionId, 'ok');
      }
      if (tab.session) {
        tab.session.lastUsed = new Date().toISOString();
      }
      // 初始化该标签的 SFTP 状态
      tab.sftpPath = '/';
      tab.treeDirs.clear();
      tab.treeExpanded.clear();
      tab.treeExpanded.add('/'); // 登录后目录树默认展开根
      tab.selectedNames = [];
      // 初始化本地终端历史缓冲（仅内存，关标签随对象释放）
      tab.histSegs = [];
      this.tabs = this.tabs.slice();
      if (isActive) {
        this.status = tab.status;
        this.sftpPath = '/';
        this.selectedNames = [];
        this.rebuildTree();
        this.sftpList();
        // 首次连接：Canvas 在连接前已布局完成且之后尺寸不再变化，
        // 必须在此显式同步 PTY 尺寸（否则远端一直是初始 80x24）
        this.onTerminalResize();
        // 收起软键盘，把焦点交给终端（叠着输入浮层时改为不动，
        // 否则会收掉键盘并抢走焦点，打断用户正在输入的提问）
        setTimeout((): void => {
          if (this.hasTextInputLayer()) {
            return;
          }
          try {
            inputMethod.getController().hideTextInput();
          } catch (e) {
            hilog.info(DOMAIN, 'quickcore', 'hideTextInput err');
            }
          if (this.activeTabId === tab.id) {
            this.getUIContext().getFocusController().requestFocus('terminal_area');
            }
        }, 300);
      }
    } else if (type === EVT_ERROR) {
      tab.status = '错误';
      // 系统信息采集失败（lspci/hostname 卡死等）：复位弹窗 loading
      if (this.sysInfo.loading) {
        this.sysInfo.loading = false;
      }
      // 下载失败/取消：关闭本地文件、删除半成品、记历史
      if (this.downloading) {
        this.failDownload();
      }
      // 任何 SFTP/下载错误都可能发生在请求途中，不复位会永久卡死
      // sftpListPath 的 loading 守卫（表现为"目录树只能点一次"）
      if (isActive) {
        this.resumeSftpQueue();
      }
      const msg = this.decoder.decodeToString(data);
      hilog.info(DOMAIN, 'quickcore', 'error sid=%{public}d: %{public}s', sid, msg);
      if (isActive) {
        this.status = tab.status;
      }
      // 连接中的错误 → 连接失败弹窗（不再静默卡「连接中」）；批量中则更新结果
      if (this.showConnecting) {
        this.showConnecting = false;
        this.connectFailMsg = msg.length > 0 ? msg : '连接失败';
        this.showConnectFail = true;
      } else {
        this.updateBatchResult(tab.id, tab.sessionId, 'fail');
      }
      if (isActive && !this.batchRunning) {
        this.getUIContext().getPromptAction().showToast({ message: '连接错误: ' + msg.substring(0, 80) });
      }
    } else if (type === EVT_DISCONNECTED) {
      hilog.info(DOMAIN, 'quickcore', 'disconnected sid=%{public}d', sid);
      tab.connected = false;
      tab.status = '已断开';
      tab.monitoring = false;
      // 连接中收到断开（服务器拒绝/断开）→ 连接失败弹窗；批量中更新结果
      if (this.showConnecting) {
        this.showConnecting = false;
        this.connectFailMsg = '连接被远端关闭';
        this.showConnectFail = true;
      } else if (this.batchRunning) {
        this.updateBatchResult(tab.id, tab.sessionId, 'fail');
      }
      tab.procs = [];
      tab.procQuerying = false;
      tab.monitorQuerying = false;
      tab.accelPending = 0;
      tab.tunnels = [];
      // 断开清空系统信息缓存：避免运行状态栏残留旧的硬件架构/操作系统
      tab.sysKv = {};
      tab.sysCpu = null;
      tab.sysMem = null;
      tab.sysSwap = null;
      tab.sysNets = [];
      tab.sysFss = [];
      this.tabs = this.tabs.slice();
      if (isActive) {
        this.status = tab.status;
        this.setSftpEntries([]);
        this.selectedNames = [];
        this.tunnels = [];
        this.sftpTreeNodes = [];
      }
    } else if (type === EVT_MONITOR) {
      tab.monitoring = false;
      this.parseMonitor(tab, this.decoder.decodeToString(data));
    } else if (type === EVT_SYSINFO) {
      this.parseSysInfo(tab, this.decoder.decodeToString(data));
      this.tabs = this.tabs.slice();
      if (isActive && this.showSysInfo) {
        this.syncSysInfo(tab);
      }
    } else if (type === EVT_PROC) {
      this.parseProcs(tab, this.decoder.decodeToString(data));
      tab.procQuerying = false;
    } else if (type === EVT_CWD) {
      // 终端 cwd 跟随（shell 集成 OSC 7）：cd 后文件面板自动切到远端当前目录。
      // 同路径 Rust 端已去重；活动标签直接走 sftpTreeGoto（带 loading 队列守卫）
      const cwd = this.decoder.decodeToString(data);
      hilog.info(DOMAIN, 'quickcore', 'cwd evt: %{public}s panel=%{public}s active=%{public}s loading=%{public}s',
        cwd, tab.sftpPath, String(isActive), String(this.sftpLoading));
      if (cwd.startsWith('/') && cwd !== tab.sftpPath) {
        if (isActive) {
          this.selectedNames = [];
          this.sftpTreeGoto(cwd);
        } else {
          tab.sftpPath = cwd;
          }
      }
    } else if (type === EVT_SFTP_LIST) {
      this.parseSftpList(tab, this.decoder.decodeToString(data));
      // sftpLoading 是全局状态：无论响应所属标签是否活动都必须复位，
      // 否则切标签后 loading 永久卡死，cd 跟随等所有列目录全部失效
      this.resumeSftpQueue();
    } else if (type === EVT_SFTP_TEXT) {
      // 仅当发起请求的标签仍是活动标签时才弹出编辑器（防止切标签后误弹）
      if (isActive) {
        this.sftpLoading = false;
        this.sftpTextContent = this.decoder.decodeToString(data);
        this.sftpTextBaseContent = this.sftpTextContent;
        this.sftpTextPath = this.joinPath(this.sftpPath, this.editorTargetName);
        this.refreshHlLines();
        this.sftpTextSize = this.sftpTextContent.length;
        this.sftpTextMtime = 0;
        // 该路径没有 mtime/hash 基线：置空后保存时跳过冲突检测
        this.sftpTextHash = '';
        this.sftpSearchQuery = '';
        this.sftpReplaceQuery = '';
        this.sftpMatches = [];
        this.sftpMatchCount = 0;
        this.sftpMatchIndex = 0;
        this.sftpCaretLine = 1;
        this.sftpCaretCol = 1;
        this.sftpRebuildLineIndex();
        this.sftpTextDirty = false;
        this.sftpTextSaved = false;
        this.sftpBackupDone = false;
        this.sftpBackupReqId = -1;
        this.sftpEditorTitle = this.sftpTextPath;
        this.showSftpTextEditor = true;
      }
    } else if (type === EVT_SFTP_DONE) {
      if (this.downloading) {
        // 下载完成：关文件 + 记历史 + 复位状态（finishDownload 内部已 resume 队列）
        this.finishDownload();
      } else {
        // loading 全局复位不依赖 isActive（同 EVT_SFTP_LIST，防切标签卡死）
        this.sftpLoading = false;
        if (this.pendingListPath.length > 0) {
          // 有排队的列目录请求则优先补发（否则 sftpList 刷新当前目录）
          this.resumeSftpQueue();
        } else if (isActive) {
          this.sftpList();
          }
      }
    } else if (type === EVT_TERM_TEXT) {
      // 终端搜索结果：JSON {"sm":快照时刻scrollMax,"hits":[全局行号...]}；
      // Rust 已同时将视口定位到第一处命中（随后的 EVT_SCREEN 会刷新绘制）
      try {
        const r = JSON.parse(this.decoder.decodeToString(data)) as TermSearchResult;
        this.termHitSm = r.sm;
        this.searchHitRows = r.hits;
        // 跳到第一个命中（Rust 已定位视口，这里同步高亮索引）
        this.searchCur = r.hits.length > 0 ? 0 : -1;
        this.draw();
      } catch (e) {
      }
    } else if (type === EVT_TUNNEL) {
      // 隧道状态上报：按 key 增量更新（-L/-D/-R 启动/错误/关闭逐条回报）
      this.parseTunnel(tab, this.decoder.decodeToString(data));
    }
  }

  // 解析 EVT_TUNNEL JSON，增量更新 tab.tunnels；活动标签同步组件级镜像
  private parseTunnel(tab: TermTab, json: string): void {
    let info: TunnelInfo;
    try {
      info = JSON.parse(json) as TunnelInfo;
    } catch (e) {
      return;
    }
    const list = tab.tunnels.slice();
    const idx = list.findIndex((t: TunnelInfo): boolean => t.key === info.key);
    if (info.state === 'closed') {
      if (idx >= 0) {
        list.splice(idx, 1);
      }
    } else if (idx >= 0) {
      list.splice(idx, 1, info);
    } else {
      list.push(info);
    }
    tab.tunnels = list;
    if (tab.id === this.activeTabId) {
      this.tunnels = list;
    }
  }

  // 打开隧道添加对话框（默认 -L 本地转发）
  openTunnelDialog(): void {
    this.tunnelKind = 'L';
    this.tunnelListen = '';
    this.tunnelTarget = '';
    this.tunnelName = '';
    this.showTunnelDialog = true;
  }

  // 解析 "host:port"（host 可省略，默认 127.0.0.1）
  private parseHostPort(s: string): TunnelAddr | null {
    const str = s.trim();
    if (str === '') {
      return null;
    }
    const idx = str.lastIndexOf(':');
    if (idx < 0) {
      return null;
    }
    const host = idx === 0 ? '127.0.0.1' : str.substring(0, idx);
    const port = parseInt(str.substring(idx + 1));
    if (isNaN(port) || port <= 0 || port > 65535) {
      return null;
    }
    return { host: host, port: port };
  }

  // 提交隧道：复用当前会话凭据构造 SshConfig + TunnelConfig，调用 quickTunnelStart
  submitTunnel(): void {
    const t = this.activeTab;
    if (t.kind !== 'terminal' || !t.connected) {
      this.getUIContext().getPromptAction().showToast({ message: '请先连接会话' });
      return;
    }
    const s = t.session;
    if (!s) {
      this.getUIContext().getPromptAction().showToast({ message: '请先连接会话' });
      return;
    }
    const listen = this.parseHostPort(this.tunnelListen);
    const target: TunnelAddr | null = this.tunnelKind === 'D'
      ? { host: '0.0.0.0', port: 0 }
      : this.parseHostPort(this.tunnelTarget);
    if (!listen || !target) {
      this.getUIContext().getPromptAction().showToast({ message: '请输入有效的监听地址与目标地址（host:port）' });
      return;
    }
    const cfg = this.buildSshConfig(s, t.id);
    if (cfg === null) {
      this.getUIContext().getPromptAction().showToast({ message: '私钥读取失败，请检查私钥路径' });
      return;
    }
    const tunnelId = util.generateRandomUUID(true);
    const tunnelCfg: QuickTunnelConfig = {
      id: tunnelId,
      name: this.tunnelName.trim(),
      tunnel_type: this.tunnelKind === 'L' ? 'local' : (this.tunnelKind === 'R' ? 'remote' : 'dynamic'),
      connection_id: t.id,
      listen_port: listen.port,
      target_host: target.host,
      target_port: target.port,
      bind_localhost: listen.host === '127.0.0.1' || listen.host === 'localhost' || listen.host === '::1',
    };
    // 先在前端占位（starting），后续由 tunnel-runtime-state-changed 更新
    const tun: TunnelInfo = {
      key: tunnelId,
      kind: this.tunnelKind,
      name: this.tunnelName.trim(),
      state: 'starting',
      listen: listen.host,
      listenPort: listen.port,
      actualPort: listen.port,
      target: target.host,
      targetPort: target.port,
      msg: '',
    };
    t.tunnels = t.tunnels.concat(tun);
    if (t.id === this.activeTabId) {
      this.tunnels = t.tunnels;
    }
    try {
      testNapi.quickTunnelStart(JSON.stringify({ ssh: cfg, tunnel: tunnelCfg }));
    } catch (e) {
      hilog.error(DOMAIN, 'quickcore', 'quickTunnelStart threw: %{public}s', JSON.stringify(e));
      this.getUIContext().getPromptAction().showToast({ message: '隧道启动失败' });
    }
    this.showTunnelDialog = false;
  }

  // 停止活动会话的全部隧道
  stopAllTunnels(): void {
    const t = this.activeTab;
    if (t.kind !== 'terminal' || !t.connected) {
      return;
    }
    for (const tun of t.tunnels) {
      try {
        testNapi.quickTunnelStop(tun.key);
      } catch (e) {
        hilog.error(DOMAIN, 'quickcore', 'quickTunnelStop threw: %{public}s', JSON.stringify(e));
      }
    }
  }

  // ── 连接测试（SessionDialog「测试连接」）────────────────────────────────
  testSession(s: Session): Promise<string> {
    return new Promise<string>((resolve: (v: string) => void) => {
      const proto = s.proto || 'ssh';
      // VNC：TLS 时用证书预检顺带验证连通性；非 TLS 无独立探针，提示直接连接验证
      if (proto === 'vnc') {
        const portNum = parseInt(s.port || '5900');
        const port = isNaN(portNum) ? 5900 : portNum;
        if (!s.vncTls) {
          resolve('VNC（非 TLS）无独立连通性测试，请保存后直接连接验证');
          return;
        }
        try {
          const probe = testNapi.vncProbeCertificate(s.host, port, s.host, 8000) as VncCertProbe;
          if (probe !== null && probe.ok && probe.fingerprintSha256.length > 0) {
            const risk = (!probe.rootTrusted || probe.hostMismatch) ? '（证书存在风险）' : '';
            resolve('连接成功' + risk);
          } else {
            const msg = (probe !== null && probe.errorMessage.length > 0) ? probe.errorMessage : 'TLS 握手失败';
            resolve('连接失败：' + msg);
          }
        } catch (e) {
          resolve('连接失败: ' + JSON.stringify(e).substring(0, 100));
        }
        return;
      }
      if (proto !== 'ssh' && proto !== 'telnet' && proto !== 'serial') {
        resolve(proto.toUpperCase() + ' 连接暂未支持');
        return;
      }
      if (s.auth === 'key') {
        resolve('私钥认证暂未支持，请使用密码');
        return;
      }
      if (this.testSid !== '') {
        resolve('已有测试进行中');
        return;
      }
      this.testSid = 'pending';
      this.testResolve = resolve;
      this.testTimer = setTimeout((): void => {
        this.finishTest('连接超时', true);
      }, 15000);
      if (proto === 'ssh') {
        const cfg: QuickSshConfig = {
          name: s.displayName(),
          host: s.host,
          port: parseInt(s.port || '22'),
          username: s.user,
          auth: { type: 'password', password: s.password },
          encoding: 'UTF-8',
          connection_id: 'test:' + Date.now(),
        };
        testNapi.quickCreateSession(JSON.stringify(cfg));
      } else if (proto === 'telnet') {
        const cfg: QuickTelnetConfig = {
          name: s.displayName(),
          host: s.host,
          port: parseInt(s.port || '23'),
          username: s.user,
          password: s.password,
          encoding: 'UTF-8',
          connection_id: 'test:' + Date.now(),
        };
        testNapi.quickCreateTelnetSession(JSON.stringify(cfg));
      } else {
        const cfg: QuickSerialConfig = {
          name: s.displayName(),
          port_path: s.portPath,
          baud_rate: s.baudRate > 0 ? s.baudRate : 115200,
          data_bits: s.dataBits > 0 ? s.dataBits : 8,
          stop_bits: s.stopBits > 0 ? s.stopBits : 1,
          parity: s.parity.length > 0 ? s.parity : 'none',
          flow_control: s.flowControl.length > 0 ? s.flowControl : 'none',
          encoding: 'UTF-8',
          connection_id: 'test:' + Date.now(),
        };
        testNapi.quickCreateSerialSession(JSON.stringify(cfg));
      }
    });
  }

  finishTest(msg: string, doDisconnect: boolean): void {
    if (this.testTimer !== -1) {
      clearTimeout(this.testTimer);
      this.testTimer = -1;
    }
    const r = this.testResolve;
    this.testResolve = null;
    const sid = this.testSid;
    this.testSid = '';
    if (doDisconnect && sid !== '' && sid !== 'pending') {
      testNapi.quickDisconnect(sid);
    }
    if (r) {
      r(msg);
    }
  }

  // ── 会话 CRUD（欢迎页回调）─────────────────────────────────────────────
  saveAll(): void {
    this.saveAllSilent();
    this.scheduleAutoSync();
  }

  // 仅落盘，不触发云同步（避免拉取后回写引起自动上传循环）
  saveAllSilent(): void {
    const ctx = this.getUIContext().getHostContext();
    if (ctx) {
      SessionStore.save(ctx, this.sessions, this.extraGroups, this.collapsedGroups);
    }
  }

  // ── 会话同步（设置 → 会话同步）─────────────────────────────────────────
  private syncTimer: number = -1;

  // 提供给同步面板的当前会话数据快照
  provideSyncPayload = (): SyncPayload => {
    return {
      sessions: this.sessions,
      extraGroups: this.extraGroups,
      collapsedGroups: this.collapsedGroups,
    };
  };

  // 应用云端会话：覆盖列表并落盘，随后刷新在线探测
  applySyncedSessions = (sessions: Session[], extraGroups: string[], collapsed: string[]): void => {
    this.sessions = sessions;
    this.extraGroups = extraGroups;
    this.collapsedGroups = collapsed;
    this.saveAllSilent();
    if (this.sessions.length > 0) {
      const list = this.sessions.map((s: Session): string => s.host + ':' + s.port).join(',');
      testNapi.probeHosts(list);
    }
  };

  // 会话变更后延时自动上传（防抖 5s）
  scheduleAutoSync(): void {
    const ctx = this.getUIContext().getHostContext();
    if (!ctx) {
      return;
    }
    const settings = CloudSyncStore.loadSettings(ctx);
    if (!settings.enabled || !settings.autoPushOnChange || !CloudCrypto.hasMasterPassword()) {
      return;
    }
    if (this.syncTimer >= 0) {
      clearTimeout(this.syncTimer);
    }
    this.syncTimer = setTimeout((): void => {
      this.syncTimer = -1;
      this.runCloudPush('自动上传');
    }, 5000);
  }

  private async runCloudPush(trigger: string): Promise<void> {
    const ctx = this.getUIContext().getHostContext();
    if (!ctx) {
      return;
    }
    const settings = CloudSyncStore.loadSettings(ctx);
    if (!settings.enabled || !CloudCrypto.hasMasterPassword()) {
      return;
    }
    const state = CloudSyncStore.loadState(ctx);
    try {
      await CloudSyncEngine.push(ctx, settings, state, this.provideSyncPayload(), trigger);
    } catch (e) {
      hilog.info(DOMAIN, 'quickcore', 'cloud auto push failed');
    }
  }

  // 解锁后 / 启动时检查云端更新（仅在本机无改动时静默拉取）
  async checkCloudRemote(): Promise<void> {
    const ctx = this.getUIContext().getHostContext();
    if (!ctx) {
      return;
    }
    const settings = CloudSyncStore.loadSettings(ctx);
    if (!settings.enabled || !settings.autoCheckOnStartup || !CloudCrypto.hasMasterPassword()) {
      return;
    }
    const state = CloudSyncStore.loadState(ctx);
    try {
      const pointer = await CloudSyncEngine.fetchPointer(settings);
      if (!CloudSyncEngine.remoteChanged(state, pointer)) {
        return;
      }
      if (CloudSyncEngine.localChanged(state, this.provideSyncPayload())) {
        return;   // 冲突：交由用户在设置面板中处理
      }
      const outcome = await CloudSyncEngine.pull(ctx, settings, state, '自动检查');
      if (outcome.ok && outcome.payload !== null) {
        this.applySyncedSessions(outcome.payload.sessions, outcome.payload.extraGroups,
          outcome.payload.collapsedGroups);
        this.getUIContext().getPromptAction().showToast({ message: '已从云端同步会话' });
      }
    } catch (e) {
      hilog.info(DOMAIN, 'quickcore', 'cloud remote check failed');
    }
  }

  // 启动时：若开启本机记住主密码则自动解锁，随后检查云端更新
  async startupCloudCheck(): Promise<void> {
    const ctx = this.getUIContext().getHostContext();
    if (!ctx) {
      return;
    }
    const settings = CloudSyncStore.loadSettings(ctx);
    if (!settings.enabled || !settings.autoCheckOnStartup) {
      return;
    }
    if (!CloudCrypto.hasMasterPassword() && settings.rememberPassword
      && settings.masterPasswordToken.length > 0) {
      const saved = CloudSyncStore.loadRememberedPassword(ctx);
      if (saved.length === 0) {
        return;
      }
      try {
        const good = await CloudCrypto.verifyPassword(saved, settings.masterPasswordToken);
        if (!good) {
          CloudSyncStore.clearRememberedPassword(ctx);
          return;
        }
        CloudCrypto.setMasterPassword(saved);
      } catch (e) {
        CloudSyncStore.clearRememberedPassword(ctx);
        return;
      }
    }
    await this.checkCloudRemote();
  }


  // 密钥管理里「装到服务器」的目标：只有已连上的会话才有 sessionId 可下发命令
  keyTargets(): SshTarget[] {
    const out: SshTarget[] = [];
    for (const t of this.tabs) {
      if (t.kind === 'terminal' && t.connected && t.sessionId.length > 0) {
        out.push({ sessionId: t.sessionId, label: t.title.length > 0 ? t.title : t.sessionId });
      }
    }
    return out;
  }

  dialogGroups(): string[] {
    const names: string[] = [];
    for (const s of this.sessions) {
      if (s.group !== '' && !names.includes(s.group)) {
        names.push(s.group);
      }
    }
    for (const g of this.extraGroups) {
      if (g !== '' && !names.includes(g)) {
        names.push(g);
      }
    }
    return names;
  }

  // 会话列表 ForEach 以 id(+online) 为 key：提交编辑后行组件被复用、item builder 不再重跑，
  // 行回调闭包仍持有编辑前的旧 Session 对象 →「保存后必须重启应用才生效」。
  // 统一按 id 从当前列表取最新对象，杜绝读到陈旧副本。
  private currentSession(s: Session): Session {
    return this.sessions.find((x: Session): boolean => x.id === s.id) ?? s;
  }

  submitSession(s: Session): void {
    if (this.editingSession) {
      const idx = this.sessions.findIndex((x: Session): boolean => x.id === s.id);
      if (idx >= 0) {
        const arr = this.sessions.slice();
        arr.splice(idx, 1, s);
        this.sessions = arr;
      }
      // 保存进来的是新对象，已打开的标签页还攥着旧实例（环境标记 / 会话名都从它取），
      // 不同步就会「保存了要重启应用才生效」
      this.syncTabsSession();
    } else {
      this.sessions = this.sessions.concat(s);
    }
    this.saveAll();
    this.showSessionDialog = false;
    this.editingSession = null;
  }

  // 会话对象被整体替换后（编辑保存 / 批量导入），把列表里的最新实例灌回已打开的标签页。
  // TermTab.session 只是"当时那份"引用，列表行的闭包同理（见 currentSession）。
  private syncTabsSession(): void {
    let touched = false;
    for (const t of this.tabs) {
      const cur = t.session;
      if (cur === null) {
        continue;
      }
      const latest = this.sessions.find((x: Session): boolean => x.id === cur.id);
      if (latest !== undefined && latest !== cur) {
        t.session = latest;
        touched = true;
      }
    }
    if (touched) {
      this.tabs = this.tabs.slice();
    }
    this.refreshEnvBanner();
  }

  duplicateSession(s: Session): void {
    const c = s.copy();
    c.name = s.displayName() + ' 副本';
    const idx = this.sessions.findIndex((x: Session): boolean => x.id === s.id);
    const arr = this.sessions.slice();
    arr.splice(idx + 1, 0, c);
    this.sessions = arr;
    this.saveAll();
  }

  removeSession(s: Session): void {
    this.sessions = this.sessions.filter((x: Session): boolean => x.id !== s.id);
    this.saveAll();
  }

  moveSession(s: Session, group: string): void {
    s.group = group;
    this.sessions = this.sessions.slice();
    this.saveAll();
  }

  // 分组内拖拽排序：与相邻同分组会话交换
  reorderSession(id: string, dir: number): boolean {
    const idx = this.sessions.findIndex((s: Session): boolean => s.id === id);
    if (idx < 0) {
      return false;
    }
    const g = this.sessions[idx].group;
    let j = idx + dir;
    while (j >= 0 && j < this.sessions.length && this.sessions[j].group !== g) {
      j += dir;
    }
    if (j < 0 || j >= this.sessions.length) {
      return false;
    }
    const arr = this.sessions.slice();
    const tmp = arr[idx];
    arr[idx] = arr[j];
    arr[j] = tmp;
    this.sessions = arr;
    return true;
  }

  toggleGroup(g: string): void {
    if (this.collapsedGroups.includes(g)) {
      this.collapsedGroups = this.collapsedGroups.filter((x: string): boolean => x !== g);
    } else {
      this.collapsedGroups = this.collapsedGroups.concat(g);
    }
    this.saveAll();
  }

  newGroup(name: string): void {
    if (!this.extraGroups.includes(name) && !this.dialogGroups().includes(name)) {
      this.extraGroups = this.extraGroups.concat(name);
      this.saveAll();
    }
  }

  renameGroup(oldName: string, newName: string): void {
    for (const s of this.sessions) {
      if (s.group === oldName) {
        s.group = newName;
      }
    }
    this.extraGroups = this.extraGroups.map((g: string): string => g === oldName ? newName : g);
    this.collapsedGroups = this.collapsedGroups.map((g: string): string => g === oldName ? newName : g);
    this.sessions = this.sessions.slice();
    this.saveAll();
  }

  deleteGroup(g: string): void {
    this.extraGroups = this.extraGroups.filter((x: string): boolean => x !== g);
    this.collapsedGroups = this.collapsedGroups.filter((x: string): boolean => x !== g);
    this.saveAll();
  }

  // 通用文本输入弹窗确认
  onTextInputOk(v: string): void {
    const mode = this.textInputMode;
    const target = this.textInputTarget;
    this.showTextInput = false;
    if (mode === 'new_group') {
      this.newGroup(v);
    } else if (mode === 'rename_group') {
      this.renameGroup(target, v);
    } else if (mode === 'rename_tab') {
      const tab = this.tabs.find((t: TermTab): boolean => t.id === target);
      if (tab) {
        tab.title = v;
        this.tabs = this.tabs.slice();
      }
    } else if (mode === 'rename_sftp') {
      // SFTP 重命名：target 为旧文件名
      this.sftpRenameEntry(this.sftpMenuTarget as SftpEntry, v);
      this.sftpMenuTarget = null;
    } else if (mode === 'new_sftp_dir') {
      testNapi.quickSftpMkdir(this.activeTab.sessionId, this.joinPath(this.sftpPath, v));
    } else if (mode === 'new_sftp_file') {
      this.sftpNewFile(v);
    } else if (mode === 'move_sftp') {
      // SFTP 移动：sftpMenuTarget 为源条目，输入为目标目录路径
      this.sftpMoveEntry(this.sftpMenuTarget as SftpEntry, v);
      this.sftpMenuTarget = null;
    } else if (mode === 'term_search') {
      this.startTermSearch(v);
    }
  }

  openTextInput(title: string, initial: string, mode: string, target: string): void {
    this.textInputTitle = title;
    this.textInputInitial = initial;
    this.textInputMode = mode;
    this.textInputTarget = target;
    this.showTextInput = true;
  }

  // ── 系统监控数据解析（写入指定标签）────────────────────────────────────
  parseMonitor(tab: TermTab, text: string): void {
    const lines = text.split('\n');
    let cpu: number[] = [];
    const mem: Map<string, number> = new Map();
    const netRxTx: Map<string, number[]> = new Map();
    const disks: DiskInfo[] = [];
    let inDf = false;
    for (const raw of lines) {
      const line = raw.trim();
      if (line.length === 0) {
        continue;
      }
      if (line === '__DF__') {
        inDf = true;
        continue;
      }
      if (line.startsWith('cpu ') || line.startsWith('cpu\t')) {
        const parts = line.split(/\s+/);
        cpu = parts.slice(1).map((s: string): number => parseInt(s) || 0);
        continue;
      }
      if (inDf) {
        const parts = line.split(/\s+/);
        // 数据行判定：第二列是纯数字（header 的 "1024-blocks"/"1K-blocks" 含非数字字符；
        // 本地化 header 如 "文件系统" 也非数字，可一并跳过）
        if (parts.length >= 6 && /^\d+$/.test(parts[1])) {
          const path = parts[parts.length - 1];
          const sizeKb = parseInt(parts[1]) || 0;
          const availKb = parseInt(parts[3]) || 0;
          if (sizeKb > 0) {
            disks.push(new DiskInfo(path, this.fmtSize(availKb * 1024), this.fmtSize(sizeKb * 1024),
              Math.min(1, Math.max(0, (sizeKb - availKb) / sizeKb))));
            }
          }
        continue;
      }
      const colon = line.indexOf(':');
      if (colon <= 0) {
        continue;
      }
      const key = line.substring(0, colon).trim();
      const rest = line.substring(colon + 1).trim();
      if (key.startsWith('Mem') || key.startsWith('Swap') || key === 'Buffers' || key === 'Cached') {
        const kv = rest.split(/\s+/);
        mem.set(key, parseInt(kv[0]) || 0);
      } else {
        const kv = rest.split(/\s+/).map((s: string): number => parseInt(s) || 0);
        if (kv.length >= 9) {
          netRxTx.set(key, [kv[0], kv[8]]);
          }
      }
    }

    if (cpu.length >= 5) {
      const idleIdx = 3;
      const iowaitIdx = 4;
      const total = cpu.reduce((a: number, b: number): number => a + b, 0);
      const idle = cpu[idleIdx] + (cpu[iowaitIdx] || 0);
      if (tab.cpuPrev.length >= 5) {
        const prevTotal = tab.cpuPrev.reduce((a: number, b: number): number => a + b, 0);
        const prevIdle = tab.cpuPrev[idleIdx] + (tab.cpuPrev[iowaitIdx] || 0);
        const dt = total - prevTotal;
        const di = idle - prevIdle;
        if (dt > 0) {
          tab.cpuUsage = Math.min(100, Math.max(0, Math.round((dt - di) / dt * 100)));
          }
      }
      tab.cpuPrev = cpu;
    }

    const memTotal = mem.get('MemTotal') || 0;
    const memAvail = mem.get('MemAvailable') || mem.get('MemFree') || 0;
    if (memTotal > 0) {
      tab.memUsage = Math.min(100, Math.round((memTotal - memAvail) / memTotal * 100));
      tab.memUsed = this.fmtSize((memTotal - memAvail) * 1024);
      tab.memTotal = this.fmtSize(memTotal * 1024);
    }
    const swapTotal = mem.get('SwapTotal') || 0;
    const swapFree = mem.get('SwapFree') || 0;
    if (swapTotal > 0) {
      tab.swapUsage = Math.min(100, Math.round((swapTotal - swapFree) / swapTotal * 100));
      tab.swapUsed = this.fmtSize((swapTotal - swapFree) * 1024);
      tab.swapTotal = this.fmtSize(swapTotal * 1024);
    }

    let iface = '';
    let rx = 0;
    let tx = 0;
    netRxTx.forEach((kv: number[], name: string): void => {
      if (name === 'lo' || iface !== '') {
        return;
      }
      iface = name;
      rx = kv[0];
      tx = kv[1];
    });
    if (iface !== '') {
      tab.netIface = iface;
      const now = Date.now();
      const dt = (now - tab.lastMonitorTick) / 1000;
      if (tab.lastMonitorTick > 0 && dt > 0.5) {
        const downRate = Math.max(0, (rx - tab.netPrev.rx) / dt);
        const upRate = Math.max(0, (tx - tab.netPrev.tx) / dt);
        tab.netDown = this.fmtRate(downRate);
        tab.netUp = this.fmtRate(upRate);
        // 采样入历史（保底窗口 60 个点，供 sparkline 渲染）
        tab.netHistory = tab.netHistory.concat(Math.min(1e6, downRate)).slice(-60);
        tab.localHistory = tab.localHistory.concat(0).slice(-60);
      }
      tab.lastMonitorTick = now;
      tab.netPrev = new NetCounter(rx, tx);
    }
    tab.diskList = disks.slice(0, 8);
  }

  // 解析 quick-monitor 的结构化 JSON（RemoteStats）：
  // CPU 使用率与网络速率已由 Rust 采样器跨次差分计算，这里只做单位格式化与历史入栈。
  parseMonitorJson(tab: TermTab, text: string): void {
    let s: RemoteMonitorStats;
    try {
      s = JSON.parse(text) as RemoteMonitorStats;
    } catch (e) {
      return;
    }
    // CPU（usage 可能为 null：采样器尚在预热）
    if (s.cpu !== undefined && s.cpu !== null) {
      const cu: number | null = s.cpu.usage;
      if (cu !== null && cu !== undefined) {
        tab.cpuUsage = Math.min(100, Math.max(0, Math.round(cu)));
      }
    }
    // 内存：新数据源无总量字段，已用 + 可用 ≈ 总量；cached 单列展示
    if (s.memory !== undefined && s.memory !== null) {
      const total = s.memory.used + s.memory.available;
      if (total > 0) {
        tab.memUsage = Math.min(100, Math.round(s.memory.used / total * 100));
        tab.memUsed = this.fmtSize(s.memory.used);
        tab.memTotal = this.fmtSize(total);
        tab.cacheUsage = Math.min(100, Math.round(s.memory.cached / total * 100));
        tab.cacheUsed = this.fmtSize(s.memory.cached);
        tab.cacheTotal = this.fmtSize(total);
      }
    }
    // 负载（1/5/15 分钟）
    if (s.load !== undefined && s.load !== null) {
      tab.loadText = s.load.load1.toFixed(2) + ' / ' + s.load.load5.toFixed(2) + ' / ' + s.load.load15.toFixed(2);
    }
    // 网络：Rust 已排除 lo 与虚拟网卡，汇总速率可直接使用
    if (s.network_summary !== undefined && s.network_summary !== null) {
      tab.netDown = this.fmtRate(s.network_summary.rx_bytes_per_sec);
      tab.netUp = this.fmtRate(s.network_summary.tx_bytes_per_sec);
      tab.netHistory = tab.netHistory.concat(Math.min(1e6, s.network_summary.rx_bytes_per_sec)).slice(-60);
      tab.localHistory = tab.localHistory.concat(0).slice(-60);
    }
    if (s.networks !== undefined && s.networks !== null && s.networks.length > 0) {
      tab.netIface = s.networks[0].nic;
    }
    // 磁盘
    if (s.disks !== undefined && s.disks !== null) {
      const list: DiskInfo[] = [];
      for (const d of s.disks) {
        if (d.total > 0) {
          list.push(new DiskInfo(d.mount, this.fmtSize(d.available), this.fmtSize(d.total),
            Math.min(1, Math.max(0, d.use_percent / 100))));
        }
      }
      tab.diskList = list.slice(0, 8);
    }
    // 趋势入栈：10s 一点（监控 2s 一轮，逐轮入栈会把 30 点窗口压成 1 分钟）
    const nowTick = Date.now();
    if (tab.trendTick === 0 || nowTick - tab.trendTick >= TREND_INTERVAL_MS) {
      tab.trendTick = nowTick;
      tab.cpuHistory = tab.cpuHistory.concat(tab.cpuUsage).slice(-TREND_POINTS);
      tab.memHistory = tab.memHistory.concat(tab.memUsage).slice(-TREND_POINTS);
    }
    // 阈值告警（CPU/内存/磁盘均已更新完毕）
    this.checkAlerts(tab);
  }

  // 解析 EVT_PROC：__ME__ 后为有效用户名，
  // __PS__ 后为 ps 行；首列非数字（表头 PID）自动跳过，命令列合并内部空格。
  private parseProcs(tab: TermTab, text: string): void {
    const meIdx = text.indexOf('__ME__');
    const psIdx = text.indexOf('__PS__');
    if (meIdx >= 0) {
      const meEnd = psIdx >= 0 ? psIdx : text.length;
      const meLine = text.substring(meIdx + 6, meEnd).trim().split('\n')[0].trim();
      if (meLine.length > 0) {
        tab.procUser = meLine;
      }
    }
    if (psIdx < 0) {
      return;
    }
    const rows: ProcRow[] = [];
    for (const raw of text.substring(psIdx + 6).split('\n')) {
      const line = raw.trim();
      if (line.length === 0) {
        continue;
      }
      const parts = line.split(/\s+/);
      if (parts.length < 5) {
        continue;
      }
      const pid = parseInt(parts[0]);
      if (isNaN(pid)) {
        continue; // 表头行 "PID USER ..."
      }
      const cpuV = parseFloat(parts[2]) || 0;
      // ProcRow 是 @Observed 类：必须构造实例再赋值，监听才能生效
      const row = new ProcRow();
      row.pid = String(pid);
      row.user = parts[1];
      row.cpu = cpuV.toFixed(1);
      row.mem = (parseFloat(parts[3]) || 0).toFixed(1);
      row.command = parts.slice(4).join(' ');
      row.cpuV = Math.min(100, Math.max(0, cpuV));
      rows.push(row);
      if (rows.length >= 15) {
        break; // 远端 head -n 16 已限 top-15，此处兜底
      }
    }
    tab.procs = rows;
  }

  // ── SFTP 文件管理（按标签操作）─────────────────────────────────────────
  parseSftpList(tab: TermTab, txt: string): void {
    try {
      // 响应格式 {"path":"/xx","entries":[...]}：path 是请求路径。
      // 快速连点多个节点时"当前路径"已变，目录树数据必须按响应携带的
      // 请求路径归位（treeDirs 的键），否则挂错节点、展开后无内容
      const wrapper = JSON.parse(txt) as Record<string, Object>;
      const dirPath = wrapper['path'] as string;
      const arr = wrapper['entries'] as object[];
      const list: SftpEntry[] = [];
      for (const item of arr) {
        const obj = item as Record<string, Object>;
        const name = obj['name'] as string;
        const isDir = obj['is_dir'] as boolean;
        const size = obj['size'] as number;
        const mtime = obj['mtime'] as number;
        list.push(new SftpEntry(name, isDir, size, mtime));
      }
      list.sort((a: SftpEntry, b: SftpEntry): number => {
        if (a.isDir !== b.isDir) {
          return a.isDir ? -1 : 1;
          }
        return a.name < b.name ? -1 : 1;
      });
      const dirsOnly = list.filter((e: SftpEntry): boolean => e.isDir);
      // cd 补全专用响应：只填充补全列表，文件面板保持原目录（回车执行 cd 后经 OSC 7 跟随）
      if (this.cdPopupOpen && this.cdReqPath !== '' && dirPath === this.cdReqPath) {
        this.cdReqPath = '';
        tab.treeDirs.set(dirPath, dirsOnly);
        this.cdAllDirs = dirsOnly;
        this.cdEntries = dirsOnly.filter((e: SftpEntry): boolean => e.name.startsWith(this.cdPrefix));
        if (this.cdFromTab) {
          if (this.cdEntries.length === 1) {
            this.confirmCdEntry(0);
            return;
            }
          if (this.cdEntries.length > 1) {
            this.cdFromTab = false;
            }
          }
        return;
      }
      tab.treeDirs.set(dirPath, dirsOnly);
      tab.sftpEntries = list;
      // cd 补全：响应目录与补全目录一致时，按前缀过滤填充弹窗列表；
      // Tab 触发且唯一匹配 → 直接补全（shell Tab 语义），多项则列表待选
      if (this.cdPopupOpen && dirPath === this.cdBaseDir) {
        this.cdAllDirs = dirsOnly;
        this.cdEntries = dirsOnly.filter((e: SftpEntry): boolean => e.name.startsWith(this.cdPrefix));
        if (this.cdFromTab) {
          if (this.cdEntries.length === 1) {
            this.confirmCdEntry(0);
            return;
            }
          if (this.cdEntries.length > 1) {
            this.cdFromTab = false;
            }
          }
      }
      if (tab.id === this.activeTabId) {
        this.setSftpEntries(list);
        this.rebuildTree();
      }
    } catch (e) {
      hilog.info(DOMAIN, 'quickcore', 'parseSftpList err: %{public}s', txt.substring(0, 100));
      tab.sftpEntries = [];
      if (tab.id === this.activeTabId) {
        this.setSftpEntries([]);
      }
    }
  }

  // 按文件类型着色的图标颜色（对齐终端 ls 配色习惯）。
  // 图片与文本这两类刻意复用 sftpOpenEntry 的同一份判定集合，避免"图标说是一类、
  // 双击行为却是另一类"的割裂：svg 因按文本打开，这里也不再涂成图片色。
  entryIconColor(e: SftpEntry): ResourceColor {
    if (e.isDir) {
      return '#e2c08d'; // 文件夹：金黄
    }
    const name = e.name.toLowerCase();
    const ext = sftpExtOf(name);
    if (SFTP_IMAGE_EXTS.includes(ext)) {
      return '#d2a8ff'; // 图片：双击进图片查看器
    }
    if (['sh', 'bash', 'zsh', 'fish', 'py', 'pl', 'rb', 'lua', 'js', 'ts', 'run'].includes(ext)) {
      return '#4ade80'; // 脚本：双击进内置编辑器
    }
    if (['zip', 'tar', 'gz', 'tgz', 'bz2', 'xz', '7z', 'rar', 'jar', 'war', 'zst'].includes(ext)) {
      return '#f0883e'; // 压缩包
    }
    if (['mp3', 'wav', 'flac', 'ogg', 'mp4', 'mkv', 'avi', 'mov', 'webm'].includes(ext)) {
      return '#f472b6'; // 音视频
    }
    if (['pdf', 'doc', 'docx', 'xls', 'xlsx', 'ppt', 'pptx'].includes(ext)) {
      return '#79c0ff'; // 办公文档
    }
    if (['conf', 'config', 'ini', 'json', 'yaml', 'yml', 'toml', 'xml', 'env', 'service'].includes(ext)) {
      return '#a5b4fc'; // 配置
    }
    if (SFTP_BINARY_EXTS.includes(ext)) {
      return '#8b949e'; // 其他二进制：双击直接转下载
    }
    // 无扩展名以及未列举的扩展名：与双击行为一致——先嗅探头部，按文本或图片打开
    return T_TEXT_SECONDARY;
  }

  // sftpEntries 的唯一写入口：@State（驱动 if/计数）与 LazyForEach 的数据源必须同时更新。
  setSftpEntries(list: SftpEntry[]): void {
    this.sftpEntries = list;
    this.sftpDs.reload(list);
  }

  rebuildTree(): void {
    const t = this.activeTab;
    if (t.kind !== 'terminal') {
      this.sftpTreeNodes = [];
      return;
    }
    const nodes: SftpTreeNode[] = [];
    const walk = (path: string, depth: number): void => {
      const name = path === '/' ? '/' : path.substring(path.lastIndexOf('/') + 1);
      const dirs = t.treeDirs.get(path) || [];
      const expanded = t.treeExpanded.has(path);
      nodes.push(new SftpTreeNode(path, name, depth, expanded, dirs.length > 0));
      if (expanded) {
        for (const d of dirs) {
          const child = this.joinPath(path, d.name);
          walk(child, depth + 1);
          }
      }
    };
    if (!t.treeDirs.has('/')) {
      // 数据未到时也要尊重 treeExpanded：连接成功即把 '/' 标记为展开，
      // 这里硬编码折叠会让根节点在首个响应到达前显示成「未展开」的空壳
      nodes.push(new SftpTreeNode('/', '/', 0, t.treeExpanded.has('/'), true));
    } else {
      walk('/', 0);
    }
    this.sftpTreeNodes = nodes;
  }

  sftpTreeClick(node: SftpTreeNode): void {
    const t = this.activeTab;
    // 单击目录：展开（懒加载）并在右侧显示该目录内容
    if (!t.treeExpanded.has(node.path)) {
      t.treeExpanded.add(node.path);
      if (!t.treeDirs.has(node.path)) {
        this.sftpListPath(node.path);
      } else {
        this.rebuildTree();
      }
    }
    this.sftpTreeGoto(node.path);
  }

  sftpTreeGoto(path: string): void {
    this.sftpPath = path;
    this.sftpListPath(path);
  }

  sftpList(): void {
    this.sftpListPath(this.sftpPath);
  }

  // forCd = cd 补全列目录：不改面板路径、响应由 parseSftpList 按 cdReqPath 识别后只喂补全。
  // 仍走 loading 队列（串行），避免与面板请求并发破坏 Rust 端 SFTP 通道
  sftpListPath(path: string, forCd: boolean = false): void {
    const t = this.activeTab;
    if (t.kind !== 'terminal' || !t.connected) {
      return;
    }
    if (this.sftpLoading) {
      // 记录最新意图，当前响应回来后补发
      hilog.info(DOMAIN, 'quickcore', 'sftpList queued: %{public}s forCd=%{public}s', path, String(forCd));
      this.pendingListPath = path;
      this.pendingForCd = forCd;
      return;
    }
    if (forCd) {
      this.cdReqPath = path;
    } else {
      // 先记录请求路径：parseSftpList 以 tab.sftpPath 为 treeDirs 存储键，
      // 不同步会导致子目录列表挂到旧节点、目录树展开后看不到内容
      t.sftpPath = path;
    }
    this.sftpLoading = true;
    const req = testNapi.quickSftpList(t.sessionId, path);
    // rc<=0 表示内核未受理（会话刚建立时 SFTP 后端仍在探测，或会话正在销毁）。
    // 这种情况不会有任何事件回来，必须立刻自行复位，否则 sftpLoading 永久为 true，
    // 之后所有列目录（cwd 跟随、树节点点击、cd 补全）都只会排队且无人补发。
    if (req <= 0) {
      hilog.warn(DOMAIN, 'quickcore', 'sftpList rejected: %{public}s rc=%{public}d', path, req);
      this.sftpLoading = false;
      return;
    }
    this.armSftpListWatchdog();
  }

  // 列目录看门狗：兜底复位 loading 并补发排队请求，保证一次异常请求不会永久卡死面板
  private armSftpListWatchdog(): void {
    if (this.sftpListTimer !== -1) {
      clearTimeout(this.sftpListTimer);
    }
    this.sftpListTimer = setTimeout((): void => {
      this.sftpListTimer = -1;
      if (!this.sftpLoading) {
        return;
      }
      hilog.warn(DOMAIN, 'quickcore', 'sftpList watchdog fired: force resume queue');
      // 复位 loading 并补发排队请求；若队列为空，说明在途请求的响应已彻底丢失，
      // 没有任何事件会再复位 loading，这里必须主动重拉一次当前目录（重拉会重新挂看门狗）
      this.resumeSftpQueue();
      if (this.pendingListPath.length === 0 && !this.sftpLoading) {
        this.sftpListPath(this.sftpPath);
      }
    }, 10000);
  }

  // SFTP 操作完成后复位 loading 并补发排队请求
  resumeSftpQueue(): void {
    if (this.sftpListTimer !== -1) {
      clearTimeout(this.sftpListTimer);
      this.sftpListTimer = -1;
    }
    this.sftpLoading = false;
    if (this.pendingListPath.length > 0) {
      const next = this.pendingListPath;
      const forCd = this.pendingForCd;
      this.pendingListPath = '';
      this.pendingForCd = false;
      this.sftpListPath(next, forCd);
    }
  }

  sftpEnterDir(name: string): void {
    this.sftpPath = this.joinPath(this.sftpPath, name);
    this.sftpList();
  }

  sftpGoUp(): void {
    if (this.sftpPath === '/' || this.sftpPath === '') {
      return;
    }
    const idx = this.sftpPath.lastIndexOf('/');
    this.sftpPath = idx <= 0 ? '/' : this.sftpPath.substring(0, idx);
    this.sftpList();
  }

  // 双击进入：目录进目录；文件按类型分发——图片进查看器，文本/脚本进编辑器，
  // 明确的二进制归档类直接下载。大小保护与非文本回退下载仍在 sftpViewEntry 内。
  sftpOpenEntry(e: SftpEntry): void {
    if (e.isDir) {
      this.sftpEnterDir(e.name);
      return;
    }
    const lower = e.name.toLowerCase();
    // 无扩展名的常见文本文件名（Makefile / Dockerfile / .bashrc …）优先按文本处理
    if (SFTP_TEXT_BASENAMES.includes(lower)) {
      this.sftpViewEntry(e, false, true);
      return;
    }
    const ext = sftpExtOf(e.name);
    if (SFTP_IMAGE_EXTS.includes(ext)) {
      this.openImageEntry(e);
      return;
    }
    if (SFTP_TEXT_EXTS.includes(ext)) {
      this.sftpViewEntry(e, false, true);
      return;
    }
    if (SFTP_BINARY_EXTS.includes(ext)) {
      // 归档/媒体/办公文档等：不去白试一次文本读取，直接转下载
      this.downloadEntry(e);
      return;
    }
    // 扩展名缺失或不在白名单：读头部按魔数判定后再决定打开方式
    this.sniffAndOpen(e);
  }

  // 双击扩展名未知的文件：先取头部 512 字节嗅探类型。
  // 请求发不出去（未连接等）时直接退回原行为（按文本打开，失败自动转下载）。
  private sniffAndOpen(e: SftpEntry): void {
    const t = this.activeTab;
    if (t.kind !== 'terminal' || !t.connected) {
      this.getUIContext().getPromptAction().showToast({ message: '请先连接会话' });
      return;
    }
    const rc = testNapi.quickSftpReadHead(t.sessionId, this.joinPath(this.sftpPath, e.name), 512);
    if (rc < 0) {
      this.sftpViewEntry(e, false, true);
      return;
    }
    this.sniffReqId = rc;
    this.sniffTarget = e;
  }

  // 手动双击检测：onClick 与 TapGesture(count:2) 同绑会互斥（多击手势永不
  // 触发），parallelGesture 实测也不可靠，改为在 onClick 内按 400ms 窗口计数
  private lastTapEntry: string = '';
  private lastTapAt: number = 0;

  entryTap(e: SftpEntry): void {
    const now = Date.now();
    if (this.lastTapEntry === e.name && now - this.lastTapAt < 400) {
      // 双击：先抵消两次单击造成的选中态，再执行打开/下载
      this.lastTapEntry = '';
      if (this.isSelected(e.name)) {
        this.selectedNames = this.selectedNames.filter((n: string): boolean => n !== e.name);
      }
      this.sftpOpenEntry(e);
      return;
    }
    this.lastTapEntry = e.name;
    this.lastTapAt = now;
    this.toggleSelect(e.name);
  }

  // ── 下载状态 ────────────────────────────────────────────────────────────
  // downloading=true 时 SFTP 面板显示下载进度条（文件名 + 百分比 + 取消按钮）
  @State downloading: boolean = false;
  @State downloadName: string = '';
  @State downloadDone: number = 0;
  @State downloadTotal: number = 0;
  @State downloadAcc: number = 0;
  private downloadTmpPath: string = '';  // 后端直写临时路径，完成后复制到用户所选 uri
  private downloadSaveUri: string = '';
  private downloadCanceled: boolean = false;
  private downloadReqId: number = -1;    // quickSftpDownload 返回的 requestId，用于匹配完成事件
  // 传输控制：transferId 取自 transfer-event 的 id 字段，作为暂停/恢复/取消的目标
  private downloadTransferId: string = '';
  @State downloadPaused: boolean = false;
  // 目录下载：顶层目录事件带子项计数，进度改以"文件个数"呈现（字节数仍照常累加）
  private downloadIsDir: boolean = false;
  @State downloadDirTotal: number = 0;
  @State downloadDirDone: number = 0;

  // ── 会话录制（内核读取循环实时写盘，前端按沙箱目录指定落盘路径）──────────
  // recordingSids 记录正在录制的会话 id（可同时录制多个后台会话）；
  // termRecording 为当前活动会话的录制状态，驱动终端右键菜单的"开始/停止录制"。
  private recordingSids: Set<string> = new Set();
  // 会话最近一次录制的沙箱文件路径（sessionId → 绝对路径），供停止后自动导出与手动导出使用
  private recordingPaths: Map<string, string> = new Map();
  // 用户主动点"停止录制"时记录会话 id：停止回调到达后自动弹出系统保存选择器
  private pendingRecExportSid: string = '';
  @State termRecording: boolean = false;
  // 录制配置（设置面板「录制」分类，键名与持久化字段一致）
  @State recAutoStart: boolean = false;      // 会话连接成功后自动开始录制
  @State recRawMode: boolean = false;        // 原始字节流（保留转义序列）；false = 文本 transcript
  @State recTimestamps: boolean = true;      // 文本模式：每行带时间戳
  @State recIoLabels: boolean = true;        // 文本模式：标注输入/输出方向
  @State recSessionMeta: boolean = false;    // 文件头写入会话元信息（主机/协议/用户）
  @State recRotation: string = 'session';    // 轮转策略：session | daily | size
  @State recRotationMb: number = 8;          // 按大小轮转时的单文件上限（MB）
  @State recPathTemplate: string = '';       // 路径模板，留空则用内核内置模板
  // 录制文件管理面板
  @State showRecManager: boolean = false;
  // 录制集合（recordingSids）变化的刷新信号：Set 内容变更不会自动触发 Re-render
  @State recVersion: number = 0;
  // 录制计时：顶部录制条显示已录时长（每秒刷新）
  @State recElapsed: string = '00:00:00';
  private recStartedAt: Map<string, number> = new Map();
  private recTickTimer: number = -1;
  // 录制目录递归扫描的中间结果（用实例字段承载，避免 ArkTS 对自引用闭包的限制）
  private recScanBest: string = '';
  private recScanBestTs: number = -1;
  private recScanFallback: string = '';
  private recScanFallbackTs: number = -1;

  // ── 传输管理弹窗（下载/上传时自动弹出：当前任务进度 + 网速 + 记录）──────
  @State showTransferManager: boolean = false;
  @State transferSpeed: string = '';
  private speedLastTick: number = 0;
  private speedLastBytes: number = 0;

  // ── 命令片段库（常用命令收藏，点击发送到当前终端执行）──────────────────
  @State snippets: Snippet[] = [];
  @State showSnippets: boolean = false;
  @State snippetName: string = '';
  @State snippetCmd: string = '';
  @State snippetEditId: string = '';  // 非空 = 编辑模式（保存时更新该条目）

  // ── 长命令完成通知（应用后台时命令输出停止 → 系统通知）──────────────────
  @State notifyOnDone: boolean = true;
  // ── 监控阈值告警（设置 → 通知）：指标连续两次采样超阈值时推送系统通知 ──
  @State alertEnabled: boolean = false;
  @State alertCpu: number = 90;
  @State alertMem: number = 90;
  @State alertDisk: number = 90;
  // 阈值告警的连续超限计数与最近推送时刻（key = tabId|指标），仅运行时内存
  private alertStreak: Map<string, number> = new Map<string, number>();
  private alertLastPush: Map<string, number> = new Map<string, number>();

  // ── 进程操作弹窗（监控栏点进程行唤起：终止 / 降优先级 / 查端口）──────────
  @State showProcAction: boolean = false;
  @State procActionRow: ProcRow = new ProcRow();

  // 终端顶部环境横幅的数据源：显式落一份 @State。
  // 不直接读 tab.session.envTag —— 那是 @Observed 的嵌套属性，中途改标记不保证触发刷新
  //（表现就是「保存了环境标记，要重启应用才变」），统一由 refreshEnvBanner() 刷新。
  @State activeEnvTag: string = '';
  @State activeEnvName: string = '';
  private lastTermOutputTick: number = 0;   // 最近一次终端输出时刻
  private bgHadOutput: boolean = false;     // 本次后台期间是否出现过输出
  private bgNotified: boolean = false;      // 本次后台已通知过（通知一次）

  // ── 连接状态弹窗（连接中 Spinner / 连接失败提示，均带转场动画）──────────
  @State showConnecting: boolean = false;
  @State connectingName: string = '';
  @State showConnectFail: boolean = false;
  @State connectFailMsg: string = '';

  // ── quickterm 真机验证状态 ───────────────────────────────────────────────
  @State quickSid: string = '';
  @State quickStatus: string = '未连接';
  @State quickLastOutput: string = '';
  // quickterm 流式输出 → VT100/ANSI 解析（验证用终端模拟器）
  quickTerm: VtTerminal | null = null;
  @State quickScreenText: string = '';

  // ── quickterm 认证弹窗状态（真机验证）──────────────────────────────────────
  @State showQuickHostKey: boolean = false;
  @State quickHostKey: QuickHostKeyInfo = {
    request_id: '',
    host: '',
    port: 22,
    key_type: '',
    fingerprint: '',
    is_key_changed: false,
  };
  @State showQuickAuth: boolean = false;
  @State quickAuth: QuickSshAuthPrompt = {
    request_id: '',
    connection_name: '',
    host: '',
    username: '',
    reason: '',
    prompt_kind: 'password',
    available_methods: [],
    current_auth_mode: '',
    attempt: 0,
    can_save: false,
    password_id: null,
  };
  @State quickAuthInput: string = '';
  @State showQuickOtp: boolean = false;
  @State quickOtp: QuickOtpPrompt = {
    requestId: '',
    connectionName: '',
    name: null,
    instructions: null,
    prompts: [],
  };
  @State quickOtpInput: string = '';

  // ── keyboard-interactive MFA 弹窗（Rust EVT_MFA_PROMPT 驱动）────────────
  @State showMfaPrompt: boolean = false;
  @State mfaSid: number = -1;
  @State mfaHost: string = '';
  @State mfaPrompt: string = '';
  @State mfaEcho: boolean = false;
  @State mfaInput: string = '';

  // ── 批量命令执行（多选服务器并行执行同一命令）──────────────────────────
  @State showBatchExec: boolean = false;
  @State batchSelected: string[] = [];      // 选中的会话 id
  @State batchCmd: string = '';
  @State batchRunning: boolean = false;
  @State batchResults: BatchResult[] = [];  // {sid, name, state: connecting|ok|fail|skip}
  private batchSidSet: Set<string> = new Set();

  // ── 资产大盘（聚合所有会话的资产 / 登录 / 命令统计）────────────────────
  @State showDashboard: boolean = false;
  // 区间筛选：'session' 本次 | '3d' | '7d' | '15d' | '30d' | 'all'
  @State assetRange: string = RANGE_ALL;
  // 当前区间下的登录 / 命令计数快照（打开大盘或切换区间时重算）
  @State assetStats: AssetStatCounts = { login: 0, loginFail: 0, cmd: 0, risk: 0 };
  // 录像文件的修改时间（ms）列表：打开大盘时扫一次，切换区间只做本地过滤
  private assetRecFiles: number[] = [];
  // 本次进程启动时刻：「本次」区间下录像统计的起点（登录 / 命令由 AssetStats 内存计数）
  private assetLaunchTs: number = Date.now();
  // 终端命令行跟踪：把字节流还原成"用户提交了哪些命令"（统计用）
  private cmdTracker: CmdLineTracker = new CmdLineTracker();

  // ── 文本高亮规则（预设 + 自定义，渲染时按正则着色）──────────────────────
  @State highlightRules: HighlightRule[] = [];
  @State showHlDialog: boolean = false;
  @State hlEditId: string = '';
  @State hlName: string = '';
  @State hlPattern: string = '';
  @State hlColor: string = '#FF5555';
  @State hlIgnoreCase: boolean = true;
  // 每行高亮区间缓存（parseScreen 时计算，draw 直接消费）
  private hlCache: HlSpan[][] = [];

  // ── 传输记录（preferences 持久化）──────────
  @State transfers: TransferItem[] = [];
  private prefStore: dataPreferences.Preferences | null = null;

  // ── 详细系统信息（手动触发一次性采集）──────
  @State showSysInfo: boolean = false;
  // 系统信息状态集合：kv 是 Record 类型，@Link 无法可靠观察，故整体封装为
  // @Observed 类，以 @ObjectLink 传给 SysInfoDialog。
  // Overview/CPU/GPU 表格数据在 SysInfoState 内预构建：ArkUI 不追踪方法内部
  // 的状态依赖，用方法读会导致数据到达后不刷新。
  @State sysInfo: SysInfoState = new SysInfoState();

  // 下载：DocumentSavePicker 选保存位置 → 流式分块落盘（EVT_SFTP_FILE 逐块到达）
  async downloadEntry(e: SftpEntry): Promise<void> {
    const t = this.activeTab;
    if (t.kind !== 'terminal' || !t.connected) {
      this.getUIContext().getPromptAction().showToast({ message: '请先连接会话' });
      return;
    }
    if (this.downloading) {
      this.getUIContext().getPromptAction().showToast({ message: '已有下载进行中' });
      return;
    }
    this.loadTransfers();
    // 先选保存位置（默认文件名为远端文件名，重名由系统选择器确认覆盖）
    let uri = '';
    try {
      const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const savePicker = new picker.DocumentViewPicker(ctx);
      const opts = new picker.DocumentSaveOptions();
      opts.newFileNames = [e.name];
      const uris = await savePicker.save(opts);
      if (uris.length === 0) {
        return; // 用户取消选择保存位置
      }
      uri = uris[0];
    } catch (err) {
      this.getUIContext().getPromptAction().showToast({ message: '保存位置选择不可用' });
      return;
    }
    // quickterm 整文件下载：后端直写缓存临时文件，完成后复制到用户所选 uri
    const ctx2 = this.getUIContext().getHostContext() as common.UIAbilityContext;
    const tmpPath = ctx2.cacheDir + '/dl_' + Date.now() + '_' + e.name;
    this.downloadTmpPath = tmpPath;
    this.downloadSaveUri = uri;
    this.downloadName = e.name;
    this.downloadDone = 0;
    this.downloadAcc = 0;
    this.downloadTotal = 0;
    this.downloadCanceled = false;
    this.downloadTransferId = '';
    this.resetDownloadDirState();
    this.downloading = true;
    this.sftpLoading = true;
    this.resetTransferSpeed();
    this.showTransferManager = true; // 自动弹出传输管理
    // 进度经 transfer-event 持续回报，结果经 quick-sftp-done 回报
    const rc = testNapi.quickSftpDownload(t.sessionId, this.joinPath(this.sftpPath, e.name), tmpPath);
    if (rc < 0) {
      this.downloading = false;
      this.sftpLoading = false;
      this.downloadTmpPath = '';
      this.downloadSaveUri = '';
      this.downloadReqId = -1;
      this.getUIContext().getPromptAction().showToast({ message: '下载启动失败(' + rc + ')' });
    } else {
      this.downloadReqId = rc;
    }
  }

  // 目录下载：选保存位置 → 取其父目录作为落地目录 → 后端递归下载到缓存目录 →
  // 完成后整目录复制到落地目录（见 finishDownload 的 downloadIsDir 分支）。
  async downloadDirEntry(e: SftpEntry): Promise<void> {
    const t = this.activeTab;
    if (t.kind !== 'terminal' || !t.connected) {
      this.getUIContext().getPromptAction().showToast({ message: '请先连接会话' });
      return;
    }
    if (this.downloading) {
      this.getUIContext().getPromptAction().showToast({ message: '已有下载进行中' });
      return;
    }
    this.loadTransfers();
    // 借用文件保存选择器定位目标目录：用户所选文件的父目录即下载落地目录
    let uri = '';
    try {
      const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const savePicker = new picker.DocumentViewPicker(ctx);
      const opts = new picker.DocumentSaveOptions();
      opts.newFileNames = [e.name];
      const uris = await savePicker.save(opts);
      if (uris.length === 0) {
        return; // 用户取消选择保存位置
      }
      uri = uris[0];
    } catch (err) {
      this.getUIContext().getPromptAction().showToast({ message: '保存位置选择不可用' });
      return;
    }
    const ctx2 = this.getUIContext().getHostContext() as common.UIAbilityContext;
    const tmpDir = ctx2.cacheDir + '/dldir_' + Date.now();
    this.downloadTmpPath = tmpDir;
    this.downloadSaveUri = uri;
    this.downloadName = e.name;
    this.downloadDone = 0;
    this.downloadAcc = 0;
    this.downloadTotal = 0;
    this.downloadCanceled = false;
    this.downloadTransferId = '';
    this.resetDownloadDirState();
    this.downloadIsDir = true;
    this.downloading = true;
    this.sftpLoading = true;
    this.resetTransferSpeed();
    this.showTransferManager = true; // 自动弹出传输管理
    // 进度经 transfer-event（kind=directory + 子项计数）持续回报
    const rc = testNapi.quickSftpDownloadDir(t.sessionId, this.joinPath(this.sftpPath, e.name), tmpDir);
    if (rc < 0) {
      this.downloading = false;
      this.sftpLoading = false;
      this.downloadTmpPath = '';
      this.downloadSaveUri = '';
      this.downloadReqId = -1;
      this.resetDownloadDirState();
      this.getUIContext().getPromptAction().showToast({ message: '目录下载启动失败(' + rc + ')' });
    } else {
      this.downloadReqId = rc;
    }
  }

  // 递归删除目录（fileIo 无 rmSync，需自行遍历文件与子目录）
  private removeDirRecursive(dir: string): void {
    let names: string[] = [];
    try {
      names = fs.listFileSync(dir);
    } catch (e) {
      return;
    }
    for (let i = 0; i < names.length; i++) {
      const full = dir + '/' + names[i];
      try {
        if (fs.statSync(full).isDirectory()) {
          this.removeDirRecursive(full);
        } else {
          fs.unlinkSync(full);
        }
      } catch (e) {
      }
    }
    try {
      fs.rmdirSync(dir);
    } catch (e) {
    }
  }

  // 删除下载临时缓存文件（成功/失败/取消后统一清理）
  private cleanupDownloadTmp(): void {
    if (this.downloadTmpPath.length > 0) {
      try {
        if (this.downloadIsDir) {
          this.removeDirRecursive(this.downloadTmpPath);
        } else {
          fs.unlinkSync(this.downloadTmpPath);
        }
      } catch (e) {
      }
      this.downloadTmpPath = '';
    }
  }

  // 下载完成：临时文件复制到用户所选位置 + 清理临时文件 + 记历史 + 复位状态
  private finishDownload(): void {
    let saved = false;
    if (this.downloadTmpPath.length > 0 && this.downloadSaveUri.length > 0) {
      if (this.downloadIsDir) {
        // 目录：落地到用户所选位置所在目录，子目录名沿用远端目录名
        try {
          const userPath = new fileUri.FileUri(this.downloadSaveUri).path;
          const parent = userPath.substring(0, userPath.lastIndexOf('/'));
          const dest = parent + '/' + this.downloadName;
          if (fs.accessSync(dest)) {
            this.removeDirRecursive(dest);
          }
          fs.copyDirSync(this.downloadTmpPath, dest, 0);
          saved = true;
        } catch (e) {
          hilog.error(DOMAIN, 'quickcore', 'download dir save err: %{public}s', JSON.stringify(e));
        }
      } else {
        try {
          const src = fs.openSync(this.downloadTmpPath, fs.OpenMode.READ_ONLY);
          const dst = fs.openSync(this.downloadSaveUri,
            fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
          fs.copyFileSync(src.fd, dst.fd);
          fs.closeSync(src.fd);
          fs.closeSync(dst.fd);
          saved = true;
        } catch (e) {
          hilog.error(DOMAIN, 'quickcore', 'download save err: %{public}s', JSON.stringify(e));
        }
      }
    }
    this.cleanupDownloadTmp();
    this.downloading = false;
    this.resetTransferSpeed();
    if (saved) {
      this.addTransfer(this.downloadName, this.downloadAcc, '已完成');
      this.getUIContext().getPromptAction().showToast({ message: '下载完成: ' + this.downloadName });
    } else {
      // 写入用户所选位置失败：清理可能残留的半成品
      if (this.downloadSaveUri.length > 0) {
        try {
          fs.unlinkSync(this.downloadSaveUri);
        } catch (e) {
        }
      }
      this.addTransfer(this.downloadName, this.downloadAcc, '失败');
      this.getUIContext().getPromptAction().showToast({ message: '下载保存失败: ' + this.downloadName });
    }
    this.downloadSaveUri = '';
    this.downloadReqId = -1;
    this.resumeSftpQueue();
  }

  // 下载失败/取消：删除临时文件、记历史、复位状态（用户所选 uri 未被写入，无需清理）
  private failDownload(): void {
    this.cleanupDownloadTmp();
    this.downloading = false;
    this.resetTransferSpeed();
    this.addTransfer(this.downloadName, this.downloadAcc, this.downloadCanceled ? '已取消' : '失败');
    this.downloadSaveUri = '';
    this.downloadReqId = -1;
    this.downloadTransferId = '';
    this.resetDownloadDirState();
    this.resumeSftpQueue();
  }

  // 追加一条传输记录并持久化（最多保留 50 条）
  private addTransfer(name: string, size: number, status: string, dir: string = '下载'): void {
    const now = new Date();
    const pad = (n: number): string => (n < 10 ? '0' + n : '' + n);
    const disp = dir === '上传'
      ? this.joinPath(this.sftpPath, name)
      : this.downloadSaveUri.replace('file://docs/storage/Users/currentUser', '');
    const item: TransferItem = {
      name: name,
      size: size,
      time: pad(now.getHours()) + ':' + pad(now.getMinutes()),
      status: status,
      path: disp,
      dir: dir
    };
    this.transfers = [item, ...this.transfers].slice(0, 50);
    this.saveTransfers();
  }

  // 从 preferences 加载传输记录（懒加载，仅首次）
  private async loadTransfers(): Promise<void> {
    if (this.prefStore) {
      return;
    }
    try {
      const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const store = await dataPreferences.getPreferences(ctx, 'transfers');
      this.prefStore = store;
      const raw = (await store.get('list', '')) as string;
      if (raw.length > 0) {
        const arr = JSON.parse(raw) as TransferItem[];
        // 兼容旧版本记录：补默认方向为「下载」
        arr.forEach((t: TransferItem): void => {
          if (!t.dir) {
            t.dir = '下载';
            }
        });
        this.transfers = arr;
      }
    } catch (e) {
    }
  }

  private saveTransfers(): void {
    const write = (): void => {
      if (this.prefStore) {
        this.prefStore.put('list', JSON.stringify(this.transfers)).then((): void => {
          this.prefStore?.flush();
        });
      }
    };
    if (!this.prefStore) {
      this.loadTransfers().then((): void => {
        write();
      });
      return;
    }
    write();
  }

  clearTransfers(): void {
    this.transfers = [];
    this.saveTransfers();
  }

  openTransfers(): void {
    this.loadTransfers();
    this.showTransferManager = true;
  }

  // ── 命令片段库 ─────────────────────────────────────────────────────────
  // 从偏好存储加载（uiPrefStore 在 loadTermPrefs 初始化）
  private loadSnippets(): void {
    if (!this.uiPrefStore) {
      return;
    }
    try {
      const raw = this.uiPrefStore.getSync('snippetList', '') as string;
      if (raw.length > 0) {
        this.snippets = JSON.parse(raw) as Snippet[];
      }
    } catch (e) {
      hilog.error(DOMAIN, 'quickcore', 'loadSnippets err');
    }
  }

  private saveSnippets(): void {
    if (!this.uiPrefStore) {
      return;
    }
    try {
      this.uiPrefStore.putSync('snippetList', JSON.stringify(this.snippets));
      this.uiPrefStore.flush();
    } catch (e) {
      hilog.error(DOMAIN, 'quickcore', 'saveSnippets err');
    }
  }

  // 新增片段：名称留空时自动取命令前 16 字符
  addSnippet(): void {
    const cmd = this.snippetCmd.trim();
    if (cmd.length === 0) {
      this.getUIContext().getPromptAction().showToast({ message: '请输入命令内容' });
      return;
    }
    const name = this.snippetName.trim().length > 0
      ? this.snippetName.trim()
      : (cmd.length > 16 ? cmd.substring(0, 16) + '…' : cmd);
    const item: Snippet = { id: Date.now().toString(), name: name, command: cmd };
    this.snippets = [item, ...this.snippets].slice(0, 100);
    this.snippetName = '';
    this.snippetCmd = '';
    this.saveSnippets();
  }

  removeSnippet(id: string): void {
    this.snippets = this.snippets.filter((s: Snippet): boolean => s.id !== id);
    this.saveSnippets();
  }

  // 发起批量执行：已连接的立即发送；未连接的连接成功后自动执行（pendingCmd）
  execBatch(): void {
    const cmd = this.batchCmd.trim();
    if (cmd.length === 0) {
      this.getUIContext().getPromptAction().showToast({ message: '请输入要执行的命令' });
      return;
    }
    if (this.batchSelected.length === 0) {
      this.getUIContext().getPromptAction().showToast({ message: '请至少选择一台服务器' });
      return;
    }
    this.batchRunning = true;
    this.batchResults = [];
    this.batchSidSet = new Set<string>();
    for (const sid of this.batchSelected) {
      const s = this.sessions.find((x: Session): boolean => x.id === sid);
      if (!s) {
        continue;
      }
      const existTab = this.tabs.find((t: TermTab): boolean => t.session !== null &&
        t.session.id === s.id);
      if (existTab && existTab.connected) {
        // 已连接：直接发送
        setTimeout((): void => {
          testNapi.quickWrite(existTab.sessionId, this.strBytes(cmd + '\r'));
        }, 200);
        this.batchResults = this.batchResults.concat(
          { tabId: existTab.id, sid: existTab.sessionId, name: s.displayName(), state: 'ok' });
        this.batchSidSet.add(existTab.sessionId);
      } else {
        const tab = this.connectSession(s, cmd);
        this.batchResults = this.batchResults.concat(
          { tabId: tab.id, sid: '', name: s.displayName(), state: 'connecting' });
        this.batchSidSet.add(tab.sessionId);
      }
    }
    // 全部结束后自动收尾（约 30s：等待慢速连接）
    setTimeout((): void => {
      this.batchRunning = false;
    }, 30000);
  }

  // 批量结果状态更新（EVT_CONNECTED / EVT_ERROR / EVT_DISCONNECTED 回调）
  private updateBatchResult(tabId: string, sid: string, state: string): void {
    if (!this.batchRunning) {
      return;
    }
    this.batchResults = this.batchResults.map((r: BatchResult): BatchResult =>
      r.tabId === tabId && r.state === 'connecting' ?
        { tabId: r.tabId, sid: sid, name: r.name, state: state } : r);
  }

  // 开始编辑片段：表单填充内容，保存时更新原条目
  editSnippet(id: string): void {
    const s = this.snippets.find((x: Snippet): boolean => x.id === id);
    if (!s) {
      return;
    }
    this.snippetEditId = id;
    this.snippetName = s.name;
    this.snippetCmd = s.command;
  }

  // 保存编辑中的片段（updateSnippetEdit 由面板「保存修改」按钮调用）
  updateSnippetEdit(): void {
    if (this.snippetEditId.length === 0) {
      return;
    }
    const cmd = this.snippetCmd.trim();
    if (cmd.length === 0) {
      this.getUIContext().getPromptAction().showToast({ message: '请输入命令内容' });
      return;
    }
    const name = this.snippetName.trim().length > 0
      ? this.snippetName.trim()
      : (cmd.length > 16 ? cmd.substring(0, 16) + '…' : cmd);
    this.snippets = this.snippets.map((s: Snippet): Snippet =>
      s.id === this.snippetEditId ? { id: s.id, name: name, command: cmd } : s);
    this.snippetEditId = '';
    this.snippetName = '';
    this.snippetCmd = '';
    this.saveSnippets();
  }

  // 片段排序：dir=-1 上移 / 1 下移
  moveSnippet(id: string, dir: number): void {
    const idx = this.snippets.findIndex((s: Snippet): boolean => s.id === id);
    const next = idx + dir;
    if (idx < 0 || next < 0 || next >= this.snippets.length) {
      return;
    }
    const arr = this.snippets.slice();
    const tmp = arr[idx];
    arr[idx] = arr[next];
    arr[next] = tmp;
    this.snippets = arr;
    this.saveSnippets();
  }

  // 导出片段到 JSON 文件（系统保存选择器）
  exportSnippets(): void {
    if (this.snippets.length === 0) {
      this.getUIContext().getPromptAction().showToast({ message: '暂无片段可导出' });
      return;
    }
    try {
      const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const savePicker = new picker.DocumentViewPicker(ctx);
      const opts = new picker.DocumentSaveOptions();
      opts.newFileNames = ['github-dark_snippets.json'];
      savePicker.save(opts).then((uris: Array<string>): void => {
        if (uris.length === 0) {
          return;
          }
        const file = fs.openSync(uris[0], fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
        fs.writeSync(file.fd, JSON.stringify(this.snippets));
        fs.closeSync(file.fd);
        this.getUIContext().getPromptAction().showToast({ message: '片段已导出' });
      }).catch((_e: BusinessError): void => {
      });
    } catch (e) {
      this.getUIContext().getPromptAction().showToast({ message: '导出失败' });
    }
  }

  // 导入片段（JSON 文件，与导出格式一致；按 id 去重合并）
  importSnippets(): void {
    try {
      const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const pk = new picker.DocumentViewPicker(ctx);
      const opts = new picker.DocumentSelectOptions();
      opts.fileSuffixFilters = ['.json'];
      pk.select(opts).then((uris: Array<string>): void => {
        if (uris.length === 0) {
          return;
          }
        const file = fs.openSync(uris[0], fs.OpenMode.READ_ONLY);
        const stat = fs.statSync(file.fd);
        const buf = new ArrayBuffer(stat.size);
        fs.readSync(file.fd, buf);
        fs.closeSync(file.fd);
        const arr = JSON.parse(this.decoder.decodeToString(new Uint8Array(buf))) as Snippet[];
        if (!Array.isArray(arr)) {
          this.getUIContext().getPromptAction().showToast({ message: '文件格式不正确' });
          return;
          }
        const ids = new Set(this.snippets.map((s: Snippet): string => s.id));
        const merged = this.snippets.slice();
        arr.forEach((s: Snippet): void => {
          if (s.id && s.command) {
            const item: Snippet = { id: ids.has(s.id) ? Date.now().toString() + Math.random() : s.id,
              name: s.name || s.command, command: s.command };
            ids.add(item.id);
            merged.push(item);
            }
        });
        this.snippets = merged.slice(0, 100);
        this.saveSnippets();
        this.getUIContext().getPromptAction().showToast({ message: '已导入片段' });
      }).catch((_e: BusinessError): void => {
      });
    } catch (e) {
      this.getUIContext().getPromptAction().showToast({ message: '导入失败' });
    }
  }

  // 发送片段到当前终端并执行（追加回车）
  sendSnippet(command: string): void {
    if (!this.isTerminalActive() || !this.activeTab.connected) {
      this.getUIContext().getPromptAction().showToast({ message: '请先连接会话' });
      return;
    }
    this.showSnippets = false;
    this.sendTermBytes(this.strBytes(command + '\r'));
  }

  // ── 标签页切换：镜像状态双向同步 ────────────────────────────────────────

  // 取消当前下载：先通知后端置位取消标志（停止传输并清理半成品），前端立即复位 UI；
  // 后端随后回传的 quick-sftp-done 由 downloadCanceled 标记忽略。
  cancelDownload(): void {
    const tid = this.resolveTransferId(this.downloadTransferId, this.downloadReqId);
    if (tid.length > 0) {
      testNapi.quickSftpCancel(tid);
    }
    this.downloadCanceled = true;
    this.downloading = false;
    this.sftpLoading = false;
    this.cleanupDownloadTmp();
    this.resetTransferSpeed();
    this.addTransfer(this.downloadName, this.downloadAcc, '已取消');
    this.downloadSaveUri = '';
    this.downloadReqId = -1;
    this.downloadTransferId = '';
    this.resetDownloadDirState();
    this.resumeSftpQueue();
  }

  // 暂停 / 恢复当前下载：后端挂起在途传输（不断开连接），进度停在当前位置
  togglePauseDownload(): void {
    const tid = this.resolveTransferId(this.downloadTransferId, this.downloadReqId);
    if (tid.length === 0) {
      return;
    }
    if (this.downloadPaused) {
      testNapi.quickSftpResume(tid);
    } else {
      testNapi.quickSftpPause(tid);
    }
  }

  // transferId 解析：优先用 transfer-event 回传的 id；事件未到达时按 requestId 推算
  // （后端约定 transfer_id = "t" + requestId，见 ffi.rs 各传输导出函数）
  private resolveTransferId(transferId: string, reqId: number): string {
    if (transferId.length > 0) {
      return transferId;
    }
    return reqId > 0 ? 't' + reqId : '';
  }

  private resetDownloadDirState(): void {
    this.downloadIsDir = false;
    this.downloadDirTotal = 0;
    this.downloadDirDone = 0;
    this.downloadPaused = false;
  }

  // ── 上传状态 ────────────────────────────────────────────────────────────
  // uploading=true 时 SFTP 面板显示进度条（文件名 + 百分比 + 取消按钮）
  @State uploading: boolean = false;
  @State uploadName: string = '';
  // 节流渲染：uploadDone 每累计 ~512KB 或最后一块才更新一次（避免每 64KB 触发重绘）
  @State uploadDone: number = 0;
  @State uploadTotal: number = 0;
  @State uploadAcc: number = 0;
  private uploadQueue: string[] = [];
  private uploadReqId: number = -1;   // 当前文件 quickSftpUpload 的 requestId
  private uploadTmpPath: string = ''; // 当前文件复制到缓存的临时路径（上传完删除）
  private uploadTransferId: string = '';
  @State uploadPaused: boolean = false;

  uploadAction(): void {
    const t = this.activeTab;
    if (t.kind !== 'terminal' || !t.connected) {
      this.getUIContext().getPromptAction().showToast({ message: '请先连接会话' });
      return;
    }
    if (this.uploading) {
      this.getUIContext().getPromptAction().showToast({ message: '已有上传进行中' });
      return;
    }
    try {
      const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const docPicker = new picker.DocumentViewPicker(ctx);
      docPicker.select({ maxSelectNumber: 5 }).then((uris: string[]): void => {
        if (uris.length === 0) {
          return;
          }
        this.uploadQueue = uris.slice();
        this.uploading = true;
        this.uploadTransferId = '';
        this.uploadPaused = false;
        this.resetTransferSpeed();
        this.showTransferManager = true; // 自动弹出传输管理
        this.uploadStartNext();
      }).catch((e: BusinessError): void => {
        hilog.info(DOMAIN, 'quickcore', 'picker select err %{public}d', e.code);
      });
    } catch (e) {
      this.getUIContext().getPromptAction().showToast({ message: '文件选择器不可用' });
    }
  }

  // 启动队列中下一个文件的上传（事件驱动：完成事件到达后再次调用本方法）
  private uploadStartNext(): void {
    if (this.uploadQueue.length === 0 || !this.uploading) {
      // 队列耗尽或已取消：复位上传状态
      this.uploading = false;
      this.uploadName = '';
      this.uploadReqId = -1;
      this.resetTransferSpeed();
      return;
    }
    const uri = this.uploadQueue.shift() as string;
    let name = '';
    let size = 0;
    let tmpPath = '';
    try {
      const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const src = fs.openSync(uri, fs.OpenMode.READ_ONLY);
      name = src.name;
      try {
        size = fs.statSync(uri).size;
      } catch (e) {
        size = 0;
      }
      // 复制到缓存：后端 Rust 用标准文件路径读取，无法直接识别 file:// 等 uri
      tmpPath = ctx.cacheDir + '/ul_' + Date.now() + '_' + name;
      const dst = fs.openSync(tmpPath, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
      fs.copyFileSync(src.fd, dst.fd);
      fs.closeSync(src.fd);
      fs.closeSync(dst.fd);
    } catch (e) {
      hilog.error(DOMAIN, 'quickcore', 'upload prepare err: %{public}s', JSON.stringify(e));
      this.addTransfer(name.length > 0 ? name : uri, 0, '失败', '上传');
      this.uploadStartNext();
      return;
    }
    this.uploadTmpPath = tmpPath;
    this.uploadName = name;
    this.uploadDone = 0;
    this.uploadAcc = 0;
    this.uploadTotal = size;
    // 整文件上传：后端直读 tmpPath，进度经 transfer-event，结果经 quick-sftp-done
    const rc = testNapi.quickSftpUpload(this.activeTab.sessionId, tmpPath,
      this.joinPath(this.sftpPath, name));
    if (rc < 0) {
      this.cleanupUploadTmp();
      this.addTransfer(name, size, '失败', '上传');
      this.uploadStartNext();
      return;
    }
    this.uploadReqId = rc;
    this.uploadTransferId = ''; // 新文件的 transferId 待首个事件回传
    this.uploadPaused = false;
  }

  // 删除上传临时缓存文件
  private cleanupUploadTmp(): void {
    if (this.uploadTmpPath.length > 0) {
      try {
        fs.unlinkSync(this.uploadTmpPath);
      } catch (e) {
      }
      this.uploadTmpPath = '';
    }
  }

  // 取消当前上传：通知后端取消 + 清理临时文件 + 清空剩余队列
  cancelUpload(): void {
    const tid = this.resolveTransferId(this.uploadTransferId, this.uploadReqId);
    if (tid.length > 0) {
      testNapi.quickSftpCancel(tid);
    }
    this.uploading = false;
    this.uploadQueue = [];
    if (this.uploadName.length > 0) {
      this.addTransfer(this.uploadName, this.uploadAcc, '已取消', '上传');
    }
    this.cleanupUploadTmp();
    this.uploadName = '';
    this.uploadReqId = -1;
    this.uploadTransferId = '';
    this.uploadPaused = false;
    this.resetTransferSpeed();
  }

  // 暂停 / 恢复当前上传
  togglePauseUpload(): void {
    const tid = this.resolveTransferId(this.uploadTransferId, this.uploadReqId);
    if (tid.length === 0) {
      return;
    }
    if (this.uploadPaused) {
      testNapi.quickSftpResume(tid);
    } else {
      testNapi.quickSftpPause(tid);
    }
  }

  // 查看/编辑：文本方式打开（readonly=true 只读高亮预览）。
  // 大文件保护（双击与右键菜单共用）：
  //   >10MB 超出编辑器上限（后端 read_remote_file_text 同样拒绝），不再尝试打开；
  //   >1MB  先弹窗确认，大文件拉取 + 高亮渲染会明显卡顿甚至卡死。
  // autoFallback=true（双击入口）：不能编辑时自动转为下载。
  sftpViewEntry(e: SftpEntry, readonly: boolean, autoFallback: boolean = false): void {
    const editLimit = 10 * 1024 * 1024;
    const warnLimit = 1024 * 1024;
    if (e.size > editLimit) {
      if (autoFallback) {
        this.getUIContext().getPromptAction().showToast({ message: e.name + ' 超过 10 MB，已转为下载' });
        this.downloadEntry(e);
      } else {
        this.getUIContext().getPromptAction().showToast({ message: '文件超过 10 MB，无法用内置编辑器打开' });
      }
      return;
    }
    if (e.size > warnLimit) {
      this.getUIContext().getPromptAction().showDialog({
        title: '文件较大',
        message: e.name + '\n大小 ' + this.sftpFmtSize(e.size)
          + '，用内置编辑器打开可能卡顿甚至卡死。\n是否仍然打开？',
        buttons: [
          { text: '取消', color: COL_FG_DIM },
          { text: '仍然打开', color: COL_ACCENT },
        ],
      }).then((res: promptAction.ShowDialogSuccessResponse): void => {
        if (res.index === 1) {
          this.doOpenTextEntry(e, readonly, autoFallback);
        }
      }).catch((_e: BusinessError): void => {});
      return;
    }
    this.doOpenTextEntry(e, readonly, autoFallback);
  }

  // 实际发起远端读取并进入编辑器（前置的大小确认已在 sftpViewEntry 完成）
  private doOpenTextEntry(e: SftpEntry, readonly: boolean, autoFallback: boolean): void {
    this.editorTargetName = e.name;
    this.sftpTextReadonly = readonly;
    this.editorAutoFallback = autoFallback;
    this.sftpLoading = true;
    testNapi.quickSftpReadText(this.activeTab.sessionId, this.joinPath(this.sftpPath, e.name));
  }

  // ── 远端图片查看器 ─────────────────────────────────────────────────────
  // 打开图片查看器：先把远端文件落到沙箱缓存，再由 ImageKit 从缓存文件解码。
  // 刻意不复用下载状态机（downloading / downloadReqId），只用独立的 sftpImageReqId
  // 匹配结果，因此不会弹下载进度条，也不会与用户自己的下载互相踩。
  private openImageEntry(e: SftpEntry): void {
    const t = this.activeTab;
    if (t.kind !== 'terminal' || !t.connected) {
      this.getUIContext().getPromptAction().showToast({ message: '请先连接会话' });
      return;
    }
    if (this.sftpImageReqId >= 0) {
      this.getUIContext().getPromptAction().showToast({ message: '上一张图片还在加载中' });
      return;
    }
    if (e.size > SFTP_IMAGE_MAX_BYTES) {
      this.getUIContext().getPromptAction().showToast({
        message: `图片过大（${this.sftpFmtSize(e.size)}），暂不支持预览`,
      });
      return;
    }

    this.releaseSftpImage();
    this.deleteSftpImageCache();
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    const safeName = e.name.replace(/[\\/:*?"<>|]/g, '_');
    this.sftpImageCachePath = `${ctx.cacheDir}/qtimg_${Date.now()}_${safeName}`;
    this.sftpImageName = e.name;
    this.sftpImagePath = this.joinPath(this.sftpPath, e.name);
    this.sftpImageSize = e.size;
    this.sftpImageMtime = e.mtime;
    this.sftpImageError = '';
    this.sftpImageLoading = true;
    this.sftpImageZoom = 1;
    this.showSftpImageViewer = true;

    const rc = testNapi.quickSftpDownload(t.sessionId, this.sftpImagePath, this.sftpImageCachePath);
    if (rc < 0) {
      this.sftpImageLoading = false;
      this.sftpImageError = '无法发起下载';
      return;
    }
    this.sftpImageReqId = rc;
  }

  // 图片落地完成（onQuickSftpDone 中按 sftpImageReqId 分流过来）
  private onSftpImageDone(ok: boolean, p: Record<string, Object>): void {
    this.sftpImageReqId = -1;
    if (!this.showSftpImageViewer) {
      // 下载途中用户已关闭查看器：丢弃落地文件
      this.deleteSftpImageCache();
      return;
    }
    if (!ok) {
      this.sftpImageLoading = false;
      this.sftpImageError = `加载失败：${String(p['error'] ?? '未知错误')}`;
      return;
    }
    this.decodeSftpImage();
  }

  // 从沙箱缓存解码位图。超过 SFTP_IMAGE_MAX_SIDE 的图按比例降采样，
  // 否则 8000×6000 这类原图解码后能占上百 MB 直接 OOM。
  private decodeSftpImage(): void {
    const cachePath = this.sftpImageCachePath;
    if (cachePath === '') {
      this.sftpImageLoading = false;
      this.sftpImageError = '缓存文件缺失';
      return;
    }
    try {
      const src = image.createImageSource(cachePath);
      src.getImageInfo()
        .then((info: image.ImageInfo): Promise<image.PixelMap> => {
          const longSide = Math.max(info.size.width, info.size.height);
          if (longSide > SFTP_IMAGE_MAX_SIDE) {
            const scale = longSide / SFTP_IMAGE_MAX_SIDE;
            const desired: image.Size = {
              width: Math.max(1, Math.floor(info.size.width / scale)),
              height: Math.max(1, Math.floor(info.size.height / scale)),
            };
            const opt: image.DecodingOptions = { desiredSize: desired };
            return src.createPixelMap(opt);
          }
          return src.createPixelMap();
        })
        .then((pm: image.PixelMap): void => {
          src.release();
          // 解码是异步的，期间用户可能已关闭查看器、或改看另一张图。此时这份结果已
          // 过期：只释放位图，绝不能写状态（会覆盖新图），也不能删缓存文件
          // （新图已占用新路径，旧文件分别由 closeSftpImageViewer / openImageEntry 清掉）
          if (this.sftpImageCachePath !== cachePath || !this.showSftpImageViewer) {
            pm.release().catch((_e: BusinessError): void => {});
            return;
          }
          this.sftpImagePixmap = pm;
          this.sftpImageLoading = false;
        })
        .catch((err: BusinessError): void => {
          src.release();
          if (this.sftpImageCachePath !== cachePath) {
            return; // 同上：过期结果不覆盖当前状态
          }
          this.sftpImageLoading = false;
          // 嗅探/扩展名说它是图片，但解码器不认：如实提示，避免界面一片空白
          this.sftpImageError = `无法解码该图片：${err.message}`;
          hilog.info(DOMAIN, 'quickcore', 'decode image err: %{public}s', JSON.stringify(err));
        });
    } catch (e) {
      this.sftpImageLoading = false;
      this.sftpImageError = '无法打开缓存文件';
      hilog.info(DOMAIN, 'quickcore', 'createImageSource err: %{public}s', JSON.stringify(e));
    }
  }

  private closeSftpImageViewer(): void {
    this.showSftpImageViewer = false;
    this.sftpImageLoading = false;
    this.sftpImageError = '';
    this.sftpImageZoom = 1;
    this.releaseSftpImage();
    // 下载还在途中时不删文件，交给 onSftpImageDone 收尾
    if (this.sftpImageReqId < 0) {
      this.deleteSftpImageCache();
    }
  }

  private releaseSftpImage(): void {
    const pm = this.sftpImagePixmap;
    this.sftpImagePixmap = null;
    if (pm !== null) {
      pm.release().catch((_e: BusinessError): void => {});
    }
  }

  private deleteSftpImageCache(): void {
    const path = this.sftpImageCachePath;
    this.sftpImageCachePath = '';
    if (path === '') {
      return;
    }
    try {
      fs.unlinkSync(path);
    } catch (e) {
      // 缓存文件可能已不存在，忽略
    }
  }

  private sftpImageZoomStep(delta: number): void {
    const next = Math.round((this.sftpImageZoom + delta) * 100) / 100;
    this.sftpImageZoom = Math.min(4, Math.max(0.25, next));
  }

  // 右键/长按菜单目标（null = 关闭）
  @State fileMenuEntry: SftpEntry | null = null;
  // 空白处菜单（文件栏空白右键/长按 → 新建/刷新）
  @State blankMenuOpen: boolean = false;
  // 右键菜单弹出位置（窗口坐标 vp，跟随鼠标/长按点）
  @State menuX: number = 0;
  @State menuY: number = 0;
  @State menuAreaW: number = 0;
  @State menuAreaH: number = 0;
  // 菜单打开时刻：用于遮罩防误关（右键 Press 打开后同一次操作的合成事件不关闭菜单）
  private menuOpenedAt: number = 0;
  // 重命名等跨弹窗引用
  sftpMenuTarget: SftpEntry | null = null;
  // 收藏夹（远程绝对路径，全局持久化）
  @State favorites: string[] = [];
  // 文件/目录属性弹窗
  @State showFileProps: boolean = false;
  @State propsEntry: SftpEntry | null = null;
  // 目录树宽度（可拖动分隔条调整，160~420px）
  @State sftpTreeWidth: number = 240;
  @State treeDragHover: boolean = false;
  private treeWidthStart: number = 240;
  // 左侧快速连接栏宽度（可拖动分隔条调整，180~480px）
  @State sidebarWidth: number = 236;
  @State sidebarDragHover: boolean = false;
  private sidebarWidthStart: number = 236;
  // 右侧运行状态栏宽度（左缘可拖动分隔条调整，180~480px，对齐左侧栏交互）
  @State monitorWidth: number = 228;
  @State monitorDragHover: boolean = false;
  private monitorWidthStart: number = 228;
  // 终端区高度占主区百分比（与 SFTP 区之间水平分隔条可拖，15~90%）；默认命令行区域最大
  @State terminalHeightPct: number = 60;
  @State termVDragHover: boolean = false;
  private termHStart: number = 36;
  private mainAreaH: number = 0;

  openFileMenu(e: SftpEntry, x: number, y: number): void {
    this.fileMenuEntry = e;
    this.sftpMenuTarget = e;
    this.blankMenuOpen = false;
    this.menuOpenedAt = Date.now();
    this.menuMode = 'file';
    this.setMenuPos(x, y);
  }

  // 文件栏空白处右键/长按：仅目录级操作（新建文件夹/新建文件/刷新）
  openBlankMenu(x: number, y: number): void {
    this.fileMenuEntry = null;
    this.blankMenuOpen = true;
    this.menuOpenedAt = Date.now();
    this.menuMode = 'file';
    this.setMenuPos(x, y);
  }

  // 手势触发点 → 窗口 vp 坐标（globalDisplayX/Y 即全局显示 vp 坐标，全屏窗口与窗口坐标一致）
  private gestureWindowPos(g: GestureEvent): number[] {
    const f = g.fingerList.length > 0 ? g.fingerList[0] : null;
    if (f && f.globalDisplayX !== undefined && f.globalDisplayY !== undefined) {
      return [f.globalDisplayX, f.globalDisplayY];
    }
    return [0, 0];
  }

  // 菜单弹出位置：跟随触发点，并钳制在窗口内（预留菜单尺寸）
  private menuRawX: number = -1;
  private menuRawY: number = -1;
  // 当前菜单类型：'file' 为文件/空白右键菜单，'term' 为终端/标签菜单
  private menuMode: string = 'term';

  private setMenuPos(x: number, y: number): void {
    this.menuRawX = Number.isFinite(x) ? x : -1;
    this.menuRawY = Number.isFinite(y) ? y : -1;
    this.clampMenuPos();
  }

  // 依据原始触发点与窗口尺寸计算菜单位置（遮罩 onAreaChange 后会重算一次）
  private clampMenuPos(): void {
    if (this.menuRawX < 0 || this.menuRawY < 0 || (this.menuRawX === 0 && this.menuRawY === 0)) {
      // 触摸长按无窗口坐标时回退居中
      this.menuX = Math.max(0, this.menuAreaW / 2 - 100);
      this.menuY = Math.max(0, this.menuAreaH / 2 - 160);
      return;
    }
    if (this.menuMode === 'file') {
      // 文件菜单：项多较长，向上展开（底部贴近触发点），避免“属性”等末尾项贴屏底
      this.menuX = Math.min(Math.max(0, this.menuRawX), Math.max(0, this.menuAreaW - 222));
      this.menuY = Math.max(0, this.menuRawY - 480);
    } else {
      // 终端/标签菜单：短菜单，向下展开并钳制在窗口内
      this.menuX = Math.min(Math.max(0, this.menuRawX), Math.max(0, this.menuAreaW - 212));
      this.menuY = Math.min(Math.max(0, this.menuRawY), Math.max(0, this.menuAreaH - 300));
    }
  }

  sftpCopyPath(e: SftpEntry): void {
    const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, this.joinPath(this.sftpPath, e.name));
    pasteboard.getSystemPasteboard().setData(data);
    this.getUIContext().getPromptAction().showToast({ message: '路径已复制' });
  }

  // 复制名称（不含路径）
  sftpCopyName(e: SftpEntry): void {
    const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, e.name);
    pasteboard.getSystemPasteboard().setData(data);
    this.getUIContext().getPromptAction().showToast({ message: '名称已复制' });
  }

  // 复制当前目录路径
  sftpCopyDirPath(): void {
    const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, this.sftpPath);
    pasteboard.getSystemPasteboard().setData(data);
    this.getUIContext().getPromptAction().showToast({ message: '目录路径已复制' });
  }

  // 将文本（路径/名称/目录路径）发送到终端输入行（不追加回车，由用户决定执行）
  sftpSendText(text: string): void {
    if (!this.isTerminalActive() || !this.activeTab.connected) {
      this.getUIContext().getPromptAction().showToast({ message: '请先连接会话' });
      return;
    }
    this.sendTermBytes(this.strBytes(text));
  }

  // 添加到收藏夹（记录完整远程路径）
  sftpAddFavorite(e: SftpEntry): void {
    const p = this.joinPath(this.sftpPath, e.name);
    if (this.favorites.indexOf(p) >= 0) {
      this.getUIContext().getPromptAction().showToast({ message: '已在收藏夹' });
      return;
    }
    this.favorites = [p, ...this.favorites];
    this.saveFavorites();
    this.getUIContext().getPromptAction().showToast({ message: '已添加到收藏夹' });
  }

  // 移除收藏
  sftpRemoveFavorite(path: string): void {
    this.favorites = this.favorites.filter((p: string): boolean => p !== path);
    this.saveFavorites();
  }

  // 收藏夹跳转
  sftpOpenFavorite(path: string): void {
    this.fileTab = 0;
    this.sftpPath = path;
    this.sftpList();
  }

  // 移动到：rename 到目标目录下（保持原名）
  sftpMoveEntry(e: SftpEntry, targetDir: string): void {
    const dest = this.normalizeRemote(targetDir);
    if (dest === this.sftpPath) {
      this.getUIContext().getPromptAction().showToast({ message: '目标目录与当前相同' });
      return;
    }
    testNapi.quickSftpRename(this.activeTab.sessionId,
      this.joinPath(this.sftpPath, e.name), this.joinPath(dest, e.name));
  }

  // 显示属性弹窗
  sftpShowProps(e: SftpEntry): void {
    this.propsEntry = e;
    this.showFileProps = true;
  }

  // ── 收藏夹持久化 ──────────────────────────────────────────────────────
  private loadFavorites(): void {
    if (!this.uiPrefStore) {
      return;
    }
    try {
      const raw = this.uiPrefStore.getSync('sftpFavorites', '') as string;
      if (raw.length > 0) {
        this.favorites = JSON.parse(raw) as string[];
      }
    } catch (e) {
      hilog.error(DOMAIN, 'quickcore', 'loadFavorites err');
    }
  }

  private saveFavorites(): void {
    if (!this.uiPrefStore) {
      return;
    }
    try {
      this.uiPrefStore.putSync('sftpFavorites', JSON.stringify(this.favorites));
      this.uiPrefStore.flush();
    } catch (e) {
      hilog.error(DOMAIN, 'quickcore', 'saveFavorites err');
    }
  }

  sftpRenameEntry(e: SftpEntry, newName: string): void {
    if (newName.length === 0 || newName === e.name) {
      return;
    }
    testNapi.quickSftpRename(this.activeTab.sessionId,
      this.joinPath(this.sftpPath, e.name), this.joinPath(this.sftpPath, newName));
  }

  sftpNewFile(name: string): void {
    testNapi.quickSftpWriteText(this.activeTab.sessionId, this.joinPath(this.sftpPath, name), '');
  }

  private editorTargetName: string = '';

  joinPath(dir: string, name: string): string {
    return FormatUtil.joinPath(dir, name);
  }

  sftpDelete(e: SftpEntry): void {
    testNapi.quickSftpRm(this.activeTab.sessionId, this.joinPath(this.sftpPath, e.name));
  }

  sftpMkdirAction(): void {
    testNapi.quickSftpMkdir(this.activeTab.sessionId, this.joinPath(this.sftpPath, '新建文件夹'));
  }

  sftpSaveText(): void {
    if (this.sftpTextSaving) {
      return;
    }
    this.sftpTextSaving = true;
    // 首次保存前，先把「本次编辑开始时的内容」备份到远端 <文件名>.bak；
    // 备份完成后再由 onQuickSftpDone 发起正文写（串行，避免并发写同一 SFTP 会话）。
    // 同一编辑会话只备份一次，保证 .bak 始终是这次编辑之前的原文件。
    if (!this.sftpBackupDone && this.sftpTextPath.length > 0) {
      this.sftpBackupReqId = testNapi.quickSftpWriteText(this.activeTab.sessionId,
        this.sftpTextPath + '.bak', this.sftpTextBaseContent);
      return;
    }
    this.sftpWriteTextBody(this.activeTab.sessionId);
  }

  // 发起正文写入：带上打开文件时的 mtime / size / hash 做冲突检测（force=0）。
  // 远端在这期间被他人改动时，后端返回 status=conflict 而不是直接覆盖，
  // 由 onQuickSftpDone 弹出「重新加载 / 继续覆盖」交由用户决定。
  // sessionId 必须由调用方传入：保存结果事件可能在用户切走标签后才到达，
  // 此时 activeTab 已不是目标会话，用 this.activeTab.sessionId 会写错会话。
  private sftpWriteTextBody(sessionId: string): void {
    // 基线不可信时（例如旧字节流加载路径 mtime=0 且无 hash）不参与校验，
    // 否则会把「没有基线」误判成「远端被改动」而弹冲突框
    const hasBaseline = this.sftpTextHash.length > 0 && this.sftpTextMtime > 0;
    this.sftpSaveReqId = testNapi.quickSftpWriteTextChecked(sessionId,
      this.sftpTextPath, this.sftpTextContent,
      hasBaseline ? this.sftpTextMtime : -1,
      hasBaseline ? this.sftpTextSize : -1,
      hasBaseline ? this.sftpTextHash : '', 0);
  }

  // 保存冲突（远端已被他人修改）：不静默覆盖，让用户先看清楚再决定
  private handleSftpSaveConflict(sessionId: string): void {
    this.getUIContext().getPromptAction().showDialog({
      title: '文件已被远端修改',
      message: this.sftpTextPath + '\n\n远端内容在你编辑期间发生了变化。\n'
        + '「重新加载」会放弃你的修改并拉取远端最新内容；\n'
        + '「继续覆盖」会用你的修改覆盖远端。',
      buttons: [
        { text: '取消', color: COL_FG_DIM },
        { text: '重新加载', color: COL_ACCENT },
        { text: '继续覆盖', color: COL_RED },
      ],
    }).then((res: promptAction.ShowDialogSuccessResponse): void => {
      if (res.index === 1) {
        this.sftpTextDirty = false;
        this.sftpReloadText();
      } else if (res.index === 2) {
        this.sftpForceSaveText(sessionId);
      }
    }).catch((_e: BusinessError): void => {});
  }

  // 用户确认覆盖：跳过冲突检测直接强制写入（后端仍走原子写）
  private sftpForceSaveText(sessionId: string): void {
    this.sftpTextSaving = true;
    this.sftpSaveReqId = testNapi.quickSftpWriteTextChecked(sessionId,
      this.sftpTextPath, this.sftpTextContent, -1, -1, '', 1);
  }

  // 重新从远端读取当前文件（刷新）
  sftpReloadText(): void {
    if (this.sftpTextPath.length === 0) {
      return;
    }
    this.sftpLoading = true;
    testNapi.quickSftpReadText(this.activeTab.sessionId, this.sftpTextPath);
  }

  // 关闭编辑器：有未保存修改时二次确认
  sftpCloseEditor(): void {
    if (this.sftpTextDirty) {
      this.getUIContext().getPromptAction().showDialog({
        title: '未保存的修改',
        message: '当前文件有未保存的修改，确定放弃并关闭吗？',
        buttons: [
          { text: '取消', color: COL_FG_DIM },
          { text: '放弃修改', color: COL_RED },
        ],
      }).then((res: promptAction.ShowDialogSuccessResponse): void => {
        if (res.index === 1) {
          this.showSftpTextEditor = false;
          this.sftpTextDirty = false;
        }
      }).catch((_e: Object): void => {});
    } else {
      this.showSftpTextEditor = false;
    }
  }

  // ── 远端文本编辑器：查找替换 / 行定位 ──────────────────────────────────
  // 为什么不做左侧行号 gutter：ArkUI 的 TextArea 无法关闭自动换行（见 sftpEditorH 注释），
  // 长行折行后「逻辑行号」与视觉行必然错位，逐行行号反而会误导。
  // 这里改用「状态栏显示 行/列/总行数 + 跳转到行 + 查找替换」，定位能力等价且不会错位。

  // 重建行索引（记录每行起始 offset）
  private sftpRebuildLineIndex(): void {
    const text = this.sftpTextContent;
    const starts: number[] = [0];
    for (let i = 0; i < text.length; i++) {
      if (text.charCodeAt(i) === 10) {
        starts.push(i + 1);
      }
    }
    this.sftpLineStarts = starts;
    this.sftpLineCount = starts.length;
    this.sftpLineIndexDirty = false;
  }

  // 按光标 offset 更新「行:列」（二分查找，移动光标不再整文遍历）
  private sftpUpdateCaret(pos: number): void {
    if (this.sftpLineIndexDirty) {
      this.sftpRebuildLineIndex();
    }
    const text = this.sftpTextContent;
    const clamped = Math.max(0, Math.min(pos, text.length));
    const starts = this.sftpLineStarts;
    let lo = 0;
    let hi = starts.length - 1;
    while (lo < hi) {
      const mid = Math.floor((lo + hi + 1) / 2);
      if (starts[mid] <= clamped) {
        lo = mid;
      } else {
        hi = mid - 1;
      }
    }
    this.sftpCaretLine = lo + 1;
    this.sftpCaretCol = clamped - starts[lo] + 1;
  }

  // 重建查找匹配表（大小写不敏感）
  private sftpRebuildMatches(): void {
    const query = this.sftpSearchQuery;
    this.sftpMatches = [];
    if (query.length === 0) {
      this.sftpMatchCount = 0;
      this.sftpMatchIndex = 0;
      return;
    }
    const haystack = this.sftpTextContent.toLowerCase();
    const needle = query.toLowerCase();
    let from = 0;
    while (this.sftpMatches.length < SFTP_MATCH_LIMIT) {
      const idx = haystack.indexOf(needle, from);
      if (idx < 0) {
        break;
      }
      this.sftpMatches.push(idx);
      from = idx + needle.length;
    }
    this.sftpMatchCount = this.sftpMatches.length;
    this.sftpMatchIndex = this.sftpMatches.length > 0 ? 1 : 0;
  }

  // 选中指定范围并同步状态栏行列。
  // 查看模式下 TextArea 尚未挂载，需要先切到编辑模式并等一帧再设置选区，
  // 否则 setTextSelection 作用在还没创建的组件上会静默失效。
  private sftpSelectRange(start: number, end: number): void {
    if (this.sftpTextReadonly) {
      this.sftpTextReadonly = false;
      setTimeout((): void => {
        this.sftpEditorCtrl.setTextSelection(start, end);
        this.sftpUpdateCaret(start);
      }, 60);
    } else {
      this.sftpEditorCtrl.setTextSelection(start, end);
      this.sftpUpdateCaret(start);
    }
  }

  // 跳转到第 index 个匹配（0-based，越界自动循环）
  private sftpGotoMatch(index: number): void {
    const total = this.sftpMatches.length;
    if (total === 0) {
      return;
    }
    let i = index % total;
    if (i < 0) {
      i += total;
    }
    this.sftpMatchIndex = i + 1;
    const start = this.sftpMatches[i];
    this.sftpSelectRange(start, start + this.sftpSearchQuery.length);
  }

  // 查找框输入变化：重建匹配并跳到第一处
  sftpOnSearchChange(v: string): void {
    this.sftpSearchQuery = v;
    this.sftpRebuildMatches();
    if (this.sftpMatches.length > 0) {
      this.sftpGotoMatch(0);
    }
  }

  // 上一个 / 下一个匹配（delta = -1 / 1）
  sftpStepMatch(delta: number): void {
    if (this.sftpMatches.length === 0) {
      return;
    }
    this.sftpGotoMatch(this.sftpMatchIndex - 1 + delta);
  }

  // 替换当前选中的这一处
  sftpReplaceCurrent(): void {
    const total = this.sftpMatches.length;
    if (total === 0) {
      return;
    }
    const at = Math.min(Math.max(this.sftpMatchIndex - 1, 0), total - 1);
    const start = this.sftpMatches[at];
    const end = start + this.sftpSearchQuery.length;
    const text = this.sftpTextContent;
    this.sftpTextContent = text.substring(0, start) + this.sftpReplaceQuery + text.substring(end);
    this.sftpAfterContentEdit();
    this.sftpRebuildMatches();
    if (this.sftpMatches.length > 0) {
      this.sftpGotoMatch(Math.min(at, this.sftpMatches.length - 1));
    }
  }

  // 全部替换
  sftpReplaceAll(): void {
    const query = this.sftpSearchQuery;
    const total = this.sftpMatches.length;
    if (query.length === 0 || total === 0) {
      return;
    }
    const text = this.sftpTextContent;
    let out = '';
    let last = 0;
    for (let i = 0; i < total; i++) {
      out += text.substring(last, this.sftpMatches[i]) + this.sftpReplaceQuery;
      last = this.sftpMatches[i] + query.length;
    }
    out += text.substring(last);
    this.sftpTextContent = out;
    this.sftpAfterContentEdit();
    this.sftpRebuildMatches();
    this.getUIContext().getPromptAction().showToast({ message: `已替换 ${total} 处` });
  }

  // 代码内改内容后的统一收尾：脏标记 / 行索引 / 高亮
  private sftpAfterContentEdit(): void {
    this.sftpTextDirty = (this.sftpTextContent !== this.sftpTextBaseContent);
    this.sftpLineIndexDirty = true;
    this.refreshHlLines();
  }

  // 跳转到行：读取输入框后清空
  sftpGotoLineInput(): void {
    const raw = this.sftpGotoLineText.trim();
    this.sftpGotoLineText = '';
    if (raw.length === 0) {
      return;
    }
    const line = Number.parseInt(raw, 10);
    if (Number.isNaN(line)) {
      return;
    }
    this.sftpGotoLine(line);
  }

  private sftpGotoLine(line: number): void {
    if (this.sftpLineIndexDirty) {
      this.sftpRebuildLineIndex();
    }
    const starts = this.sftpLineStarts;
    if (line < 1 || line > starts.length) {
      this.getUIContext().getPromptAction()
        .showToast({ message: `行号超出范围（共 ${starts.length} 行）` });
      return;
    }
    const start = starts[line - 1];
    let end = line < starts.length ? starts[line] : this.sftpTextContent.length;
    // 选中范围不包含行尾换行符，避免替换时把下一行拼上来
    if (end > start && this.sftpTextContent.charCodeAt(end - 1) === 10) {
      end--;
    }
    this.sftpSelectRange(start, end);
  }

  // 展开 / 收起查找替换条（查看模式下自动切到编辑，否则无法选中文本）
  sftpToggleSearch(): void {
    this.sftpSearchOpen = !this.sftpSearchOpen;
    if (this.sftpSearchOpen) {
      this.sftpTextReadonly = false;
    } else {
      this.sftpSearchQuery = '';
      this.sftpReplaceQuery = '';
      this.sftpMatches = [];
      this.sftpMatchCount = 0;
      this.sftpMatchIndex = 0;
    }
  }

  // 从文件路径提取语言标签（扩展名大写，无扩展名返回 TXT）
  sftpLangLabel(): string {
    return SyntaxHighlighter.langLabel(this.sftpTextPath);
  }


  // 保留空白：空格/制表符替换为非断行空格，避免 Text 组件折叠缩进
  preserveSpaces(s: string): string {
    return SyntaxHighlighter.preserveSpaces(s);
  }

  // 重算高亮行：加载文件、编辑输入后都必须调用（见 hlLines 注释——
  // @Builder 内通过方法读 @State 不会被追踪，故结果必须显式存进 @State）
  refreshHlLines(): void {
    this.hlLines = this.highlighter.lines(this.sftpTextContent, this.sftpTextPath);
  }

  // 高亮行 / token 的 ForEach 键值。必须把内容拼进键里：键值不变时 ForEach 会
  // 直接复用旧节点，只按行号做键在「行数不变、内容变了」时会停留在旧文本上。
  // 行号仍要保留——相邻的重复行（空格行、空行）内容相同，只靠内容无法保证键唯一。
  private hlLineKey(line: HlToken[], li: number): string {
    let text: string = '';
    for (let k = 0; k < line.length; k++) {
      text += line[k].text;
    }
    return li.toString() + '|' + text;
  }

  private hlTokenKey(tok: HlToken, ti: number): string {
    return ti.toString() + '|' + tok.color + '|' + tok.text;
  }

  // 内容区最大高度（vp）：弹窗最高 88% 屏高，减去标题栏/状态栏/边框/边距。
  // 具体高度交给框架按实际内容自适应（constraintSize），不按行数估算——
  // 长行自动换行会占多行，估算值偏小会导致内容溢出弹窗。
  // 屏高只取一次：本方法会在 build 中随每次输入被调用，而这里取的是「屏幕」高度
  // （非窗口高度），拖拽/缩放窗口不会让它失效。
  private screenHeightPx: number = -1;

  sftpContentMaxH(): number {
    if (this.screenHeightPx < 0) {
      try {
        this.screenHeightPx = display.getDefaultDisplaySync().height;
      } catch (e) {
        this.screenHeightPx = 0;
      }
    }
    if (this.screenHeightPx <= 0) {
      return 480;
    }
    return Math.max(Math.floor(this.screenHeightPx * 0.88) - 120, 120);
  }

  // 编辑区 TextArea 的高度（vp）：必须显式给出受限高度，TextArea 才会产生
  // 可滚动区域、拖动才会被解释为滚动。按逻辑行数估算（不含自动换行，通常偏小）。
  // 行数直接取自 @State hlLines：build 每次重绘都会调用本方法，
  // 再走一遍 highlighter.lines() 会以「全文」为缓存键做一次 O(文件大小) 的拼接。
  sftpEditorH(): number {
    const lines = this.hlLines.length;
    const est = (lines > 0 ? lines : 1) * 20 + 16;
    return Math.min(est, this.sftpContentMaxH());
  }

  // 以下格式化实现均在 model/FormatUtil.ets
  sftpFmtSize(size: number): string {
    return FormatUtil.fmtSize(size);
  }

  fmtSize(bytes: number): string {
    return FormatUtil.fmtSize(bytes);
  }

  fmtRate(bps: number): string {
    return FormatUtil.fmtRate(bps);
  }

  fmtFullTime(t: number): string {
    return FormatUtil.fmtFullTime(t);
  }

  // ── 布局交互（选择 / 剪贴板）────────────────────────────────────────────
  // selectedNames 的 @Watch 回调：所有对选中集合的写入口都是整体赋值，
  // 因此在这里重建 Set 就能覆盖全部变动，无需在每个写入口手动同步。
  onSelectedNamesChanged(): void {
    this.selectedSet = new Set<string>(this.selectedNames);
  }

  isSelected(name: string): boolean {
    return this.selectedSet.has(name);
  }

  toggleSelect(name: string): void {
    if (this.isSelected(name)) {
      this.selectedNames = this.selectedNames.filter((n: string): boolean => n !== name);
    } else {
      this.selectedNames = this.selectedNames.concat(name);
    }
  }

  toggleSelectAll(): void {
    if (this.selectedNames.length === this.sftpEntries.length && this.sftpEntries.length > 0) {
      this.selectedNames = [];
    } else {
      this.selectedNames = this.sftpEntries.map((e: SftpEntry): string => e.name);
    }
  }

  copySelected(): void {
    if (!this.isTerminalActive() || !this.activeTab.connected) {
      return;
    }
    const paths = this.selectedNames.length > 0
      ? this.selectedNames.map((n: string): string => this.joinPath(this.sftpPath, n))
      : [this.sftpPath];
    try {
      const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, paths.join('\n'));
      pasteboard.getSystemPasteboard().setData(data).then((): void => {
        this.getUIContext().getPromptAction().showToast({ message: '已复制 ' + paths.length + ' 个路径' });
      }).catch((): void => {
      });
    } catch (e) {
      this.getUIContext().getPromptAction().showToast({ message: '复制失败' });
    }
  }

  pasteAction(): void {
    try {
      pasteboard.getSystemPasteboard().getData().then((data: pasteboard.PasteData): void => {
        const text = data.getPrimaryText();
        this.getUIContext().getPromptAction().showToast({
          message: text && text.length > 0 ? '剪贴板: ' + text.substring(0, 30) : '剪贴板为空'
        });
      }).catch((): void => {
      });
    } catch (e) {
    }
  }

  deleteSelected(): void {
    if (this.selectedNames.length === 0) {
      return;
    }
    for (const n of this.selectedNames) {
      const e = this.sftpEntries.find((x: SftpEntry): boolean => x.name === n);
      if (e) {
        testNapi.quickSftpRm(this.activeTab.sessionId, this.joinPath(this.sftpPath, n));
      }
    }
    this.selectedNames = [];
  }

  // ── 终端屏幕解析 / 绘制 ────────────────────────────────────────────────
  parseScreen(data: Uint8Array): ScreenFrame {
    const f = new ScreenFrame();
    const dv = new DataView(data.buffer, data.byteOffset, data.byteLength);
    let off = 0;
    f.rows = dv.getUint32(off, true);
    off += 4;
    f.cols = dv.getUint32(off, true);
    off += 4;
    f.cursorRow = dv.getUint32(off, true);
    off += 4;
    f.cursorCol = dv.getUint32(off, true);
    off += 4;
    f.isAlt = data[off];
    off += 1;
    f.scrollMax = dv.getUint32(off, true);
    off += 4;
    f.viewOffset = dv.getUint32(off, true);
    off += 4;
    for (let r = 0; r < f.rows; r++) {
      const lineLen = dv.getUint16(off, true);
      off += 2;
      const lineEnd = off + lineLen;
      const segCount = data[off];
      off += 1;
      const segs: ScreenSegment[] = [];
      let lineText = '';
      for (let i = 0; i < segCount && off < lineEnd; i++) {
        const fgCode = dv.getUint16(off, true);
        const bgCode = dv.getUint16(off + 2, true);
        const flags = data[off + 4];
        const col = dv.getUint16(off + 5, true);
        const cells = dv.getUint16(off + 7, true);
        const textLen = dv.getUint16(off + 9, true);
        off += 11;
        let fg = '';
        let bg = '';
        if (fgCode === 257) {
          const r0 = data[off];
          const g0 = data[off + 1];
          const b0 = data[off + 2];
          off += 3;
          fg = '#' + [r0, g0, b0].map((x: number): string => x.toString(16).padStart(2, '0')).join('');
        } else if (fgCode > 0) {
          fg = idxToColor(fgCode - 1);
          }
        if (bgCode === 257) {
          const r0 = data[off];
          const g0 = data[off + 1];
          const b0 = data[off + 2];
          off += 3;
          bg = '#' + [r0, g0, b0].map((x: number): string => x.toString(16).padStart(2, '0')).join('');
        } else if (bgCode > 0) {
          bg = idxToColor(bgCode - 1);
          }
        const sub = data.subarray(off, off + textLen);
        off += textLen;
        const text = this.decoder.decodeToString(sub);
        segs.push(new ScreenSegment(fg, bg, (flags & 1) !== 0, (flags & 2) !== 0, col, cells, text));
        lineText += text;
      }
      off = lineEnd;
      f.segs.push(segs);
      f.lines.push(lineText);
    }
    return f;
  }

  // 解析历史行段数据（EVT_TERM_LINES payload）：每行 = lineLen(u16) + segCount(u8) + 段序列，
  // 段格式与 parseScreen 完全一致，返回每行一段数组。
  parseSegLines(data: Uint8Array): ScreenSegment[][] {
    const dv = new DataView(data.buffer, data.byteOffset, data.byteLength);
    const rows: ScreenSegment[][] = [];
    const end = data.byteLength;
    let off = 0;
    while (off + 3 <= end) {
      const lineLen = dv.getUint16(off, true);
      off += 2;
      const lineEnd = off + lineLen;
      const segCount = data[off];
      off += 1;
      const segs: ScreenSegment[] = [];
      for (let i = 0; i < segCount && off < lineEnd; i++) {
        const fgCode = dv.getUint16(off, true);
        const bgCode = dv.getUint16(off + 2, true);
        const flags = data[off + 4];
        const col = dv.getUint16(off + 5, true);
        const cells = dv.getUint16(off + 7, true);
        const textLen = dv.getUint16(off + 9, true);
        off += 11;
        let fg = '';
        let bg = '';
        if (fgCode === 257) {
          const r0 = data[off];
          const g0 = data[off + 1];
          const b0 = data[off + 2];
          off += 3;
          fg = '#' + [r0, g0, b0].map((x: number): string => x.toString(16).padStart(2, '0')).join('');
        } else if (fgCode > 0) {
          fg = idxToColor(fgCode - 1);
          }
        if (bgCode === 257) {
          const r0 = data[off];
          const g0 = data[off + 1];
          const b0 = data[off + 2];
          off += 3;
          bg = '#' + [r0, g0, b0].map((x: number): string => x.toString(16).padStart(2, '0')).join('');
        } else if (bgCode > 0) {
          bg = idxToColor(bgCode - 1);
          }
        const sub = data.subarray(off, off + textLen);
        off += textLen;
        const text = this.decoder.decodeToString(sub);
        segs.push(new ScreenSegment(fg, bg, (flags & 1) !== 0, (flags & 2) !== 0, col, cells, text));
      }
      off = lineEnd;
      rows.push(segs);
    }
    return rows;
  }

  // 回看视图：用本地历史段缓冲绘制（与实时屏一致带彩色，底部实时屏行也走段渲染）
  drawHistoryView(): void {
    const ctx = this.context;
    const hist = this.activeTab.vt ? this.activeTab.vt.getScrollback() : [];
    const sb = hist.length;
    // 防御性 clamp：本地缓存不足时（大量输出省略/裁剪）不越界画空白
    const back = Math.min(this.frame.viewOffset, sb);
    const rows = this.frame.rows;
    ctx.clearRect(0, 0, this.canvasW, this.canvasH);
    ctx.font = this.termFontPx + 'px monospace';
    ctx.textBaseline = 'middle';
    ctx.save();
    ctx.translate(0, this.overscrollY);
    for (let r = 0; r < rows; r++) {
      const gi = sb - back + r; // 视口行 r ↔ 全局行
      let segs: ScreenSegment[] = [];
      if (gi >= 0) {
        if (gi < sb) {
          segs = hist[gi] ?? [];
        } else {
          segs = this.frame.segs[gi - sb] ?? [];
          }
      }
      const y = r * this.cellH + TERM_PAD_T;
      for (const seg of segs) {
        const x = TERM_PAD_L + seg.col * this.cellW;
        const effFg = seg.inverse ? (seg.bg.length > 0 ? seg.bg : COL_BG)
          : (seg.fg.length > 0 ? seg.fg : termFgColor());
        const effBg = seg.inverse ? (seg.fg.length > 0 ? seg.fg : termFgColor()) : seg.bg;
        if (effBg.length > 0) {
          ctx.fillStyle = effBg;
          ctx.fillRect(x, y, Math.max(1, seg.cells) * this.cellW, this.cellH);
          }
        ctx.fillStyle = effFg;
        ctx.font = (seg.bold || this.termBoldNormal ? 'bold ' : '') + this.termFontPx + 'px monospace';
        ctx.fillText(seg.text, x, y + this.cellH / 2 - 1);
      }
    }
    // 滚动条（与实时屏共用样式，历史范围以本地缓存行数为准）
    if (sb > 0) {
      const trackX = this.canvasW - 9;
      const trackTop = TERM_PAD_T + 4;
      const trackH = this.canvasH - TERM_PAD_T * 2 - 8;
      const total = sb + this.frame.rows;
      const thumbH = Math.max(28, Math.floor(trackH * this.frame.rows / total));
      const maxScroll = Math.max(1, sb);
      const thumbY = trackTop + (trackH - thumbH) * (1 - back / maxScroll);
      ctx.fillStyle = T_ACCENT;
      ctx.fillRect(trackX, trackTop, 6, trackH);
      ctx.fillStyle = '#b4b9c4';
      ctx.fillRect(trackX, thumbY, 6, thumbH);
    }
    ctx.restore();
    // 回看角标（提示处于历史视图）
    ctx.fillStyle = '#5A5A6A';
    ctx.fillText('-- 历史回看（新输出到达时保持位置，输入可返回实时） --',
      TERM_PAD_L, this.canvasH - 20);
  }

  // 合并式重绘：同一事件批次内多次请求只画一次（find / 等高频输出防卡死）；
  // 渲染帧率限制（设置-渲染）：0=自动（每事件批立即重绘），30/60 = 按帧间隔合流
  scheduleDraw(): void {
    if (this.drawPending) {
      return;
    }
    this.drawPending = true;
    const interval = this.rendererFps > 0 ? Math.round(1000 / this.rendererFps) : 0;
    setTimeout((): void => {
      this.drawPending = false;
      this.draw();
    }, interval);
  }

  // 终端绘制：
  // 所有 span 按 (row, col) × cell 网格绝对定位（CJK 宽字符不错位）；
  // 空白 cell 由 Rust 侧按 " " 归并下发（htop/btop 彩色面板背景完整）；
  // inverse 反显交换 fg/bg；默认前景 term-fg(#d4d4d4)；左 10px / 顶 8px 内边距
  draw(): void {
    const drawT0 = Date.now();
    const ctx = this.context;
    ctx.clearRect(0, 0, this.canvasW, this.canvasH); // 画布为纯内容层（背景由壁纸/蒙层提供）
    ctx.font = this.termFontPx + 'px monospace';
    ctx.textBaseline = 'middle'; // 字形在行格内垂直居中，消除行底大块空隙

    // 本地回看视图：历史行纯文本绘制（实时屏恢复后回到彩色渲染）
    if (this.frame.viewOffset > 0) {
      this.drawHistoryView();
      return;
    }

    const segsAll = this.frame.segs;
    // 文件模块折叠：终端网格贴画布底部绘制（提示符落在命令行区域底部）
    const padTop = TERM_PAD_T;
    ctx.save();
    ctx.translate(0, this.overscrollY);
    // 搜索命中行高亮（视口行 r ↔ 全局行 scrollMax-viewOffset+r）
    if (this.searchHitRows.length > 0 && this.searchTerm.length > 0) {
      const base = this.frame.scrollMax - this.frame.viewOffset;
      ctx.fillStyle = '#54e8e85a';
      for (let r = 0; r < this.frame.rows; r++) {
        if (this.searchHitRows.includes(base + r)) {
          ctx.fillRect(TERM_PAD_L, r * this.cellH + padTop,
            this.canvasW - TERM_PAD_L - 12, this.cellH);
          }
      }
    }
    // 划选高亮（画在背景之上、文字之下；accent 40%）
    if (this.hasActiveSelection()) {
      const box = this.selNormalized();
      for (let r = box[0]; r <= box[2] && r < this.frame.rows; r++) {
        const from = r === box[0] ? box[1] : 0;
        const to = r === box[2] ? box[3] : (this.frame.cols - 1);
        if (to < from) {
          continue;
          }
        ctx.fillStyle = '#664a90e2';
        ctx.fillRect(TERM_PAD_L + from * this.cellW, r * this.cellH + padTop,
          (to - from + 1) * this.cellW, this.cellH);
      }
    }
    for (let r = 0; r < segsAll.length; r++) {
      const segs = segsAll[r];
      const y = r * this.cellH + padTop;
      const rowHl = this.hlCache[r] ?? [];
      for (const seg of segs) {
        const x = TERM_PAD_L + seg.col * this.cellW;
        // inverse：交换前景/背景。默认色互换规则：
        // 文字 = 原bg（默认→term-bg 深色），底色 = 原fg（默认→term-fg 亮色）
        const effFg = seg.inverse ? (seg.bg.length > 0 ? seg.bg : COL_BG)
          : (seg.fg.length > 0 ? seg.fg : termFgColor());
        const effBg = seg.inverse ? (seg.fg.length > 0 ? seg.fg : termFgColor()) : seg.bg;
        if (effBg.length > 0) {
          ctx.fillStyle = effBg;
          ctx.fillRect(x, y, Math.max(1, seg.cells) * this.cellW, this.cellH);
          }
        ctx.font = (seg.bold || this.termBoldNormal ? 'bold ' : '') + this.termFontPx + 'px monospace';
        // 文本高亮：seg 字符范围与匹配区间求交，命中段用规则色绘制
        const segStart = seg.col;
        const segEnd = segStart + seg.text.length;
        if (rowHl.length > 0 && segEnd > segStart) {
          const chunks: HlSpan[] = [];
          for (const h of rowHl) {
            const s = Math.max(h.s, segStart);
            const e = Math.min(h.e, segEnd);
            if (e > s) {
              chunks.push({ s: s, e: e, color: h.color });
              }
            }
          if (chunks.length > 0) {
            chunks.sort((a: HlSpan, b: HlSpan): number => a.s - b.s);
            let cursor = segStart;
            for (const c of chunks) {
              if (c.s > cursor) {
                ctx.fillStyle = effFg;
                ctx.fillText(seg.text.substring(cursor - segStart, c.s - segStart),
                  TERM_PAD_L + cursor * this.cellW, y + this.cellH / 2 - 1);
                }
              ctx.fillStyle = c.color;
              ctx.fillText(seg.text.substring(c.s - segStart, c.e - segStart),
                TERM_PAD_L + c.s * this.cellW, y + this.cellH / 2 - 1);
              cursor = c.e;
              }
            if (cursor < segEnd) {
              ctx.fillStyle = effFg;
              ctx.fillText(seg.text.substring(cursor - segStart),
                TERM_PAD_L + cursor * this.cellW, y + this.cellH / 2 - 1);
              }
            continue;
            }
          }
        ctx.fillStyle = effFg;
        ctx.fillText(seg.text, x, y + this.cellH / 2 - 1);
      }
    }

    // 光标：三种样式（块状覆盖+反色字符 / 竖线 / 下划线），颜色可自定义
    if (this.isTerminalActive() && this.activeTab.connected && this.cursorVisible
      && this.frame.cursorRow < this.frame.segs.length) {
      const cx = TERM_PAD_L + this.frame.cursorCol * this.cellW;
      const cy = this.frame.cursorRow * this.cellH + padTop;
      ctx.fillStyle = this.cursorColorHex;
      if (this.cursorStyle === 'bar') {
        ctx.fillRect(cx, cy, 2, this.cellH);
      } else if (this.cursorStyle === 'underline') {
        ctx.fillRect(cx, cy + this.cellH - 3, this.cellW, 3);
      } else {
        ctx.fillRect(cx, cy, this.cellW, this.cellH);
        ctx.fillStyle = COL_BG;
        const curLine = this.frame.lines[this.frame.cursorRow];
        if (this.frame.cursorCol < curLine.length) {
          ctx.fillText(curLine.charAt(this.frame.cursorCol), cx, cy + this.cellH / 2 - 1);
          }
      }
    }

    if (!this.isTerminalActive() || !this.activeTab.connected) {
      const empty = this.frame.lines.every((l: string): boolean => l.trim().length === 0);
      if (empty) {
        ctx.fillStyle = '#5A5A6A';
        const hint = this.activeTab.status === '连接中...' ? '连接中...' : '未连接';
        ctx.fillText(hint, TERM_PAD_L, this.canvasH / 2 - 8);
      }
    }

    // 滚动条（右缘细条，有历史时显示；回看中高亮）
    if (this.isTerminalActive() && this.frame.scrollMax > 0) {
      const trackX = this.canvasW - 9;
      const trackTop = TERM_PAD_T + 4;
      const trackH = this.canvasH - TERM_PAD_T * 2 - 8;
      const total = this.frame.scrollMax + this.frame.rows;
      const thumbH = Math.max(28, Math.floor(trackH * this.frame.rows / total));
      const maxScroll = Math.max(1, this.frame.scrollMax);
      const thumbY = trackTop + (trackH - thumbH)
        * (1 - this.frame.viewOffset / maxScroll);
      ctx.fillStyle = this.frame.viewOffset > 0 ? T_ACCENT : '#4a4e59';
      ctx.fillRect(trackX, trackTop, 6, trackH);
      ctx.fillStyle = '#b4b9c4';
      ctx.fillRect(trackX, thumbY, 6, thumbH);
    }
    ctx.restore();
    const drawMs = Date.now() - drawT0;
    if (drawMs > 16) {
      hilog.info(DOMAIN, 'quickcore', 'draw slow %{public}dms rows=%{public}d cols=%{public}d segs=%{public}d',
        drawMs, this.frame.rows, this.frame.cols, this.frame.segs.length);
    }
  }

  // ── 划选复制（拖拽高亮 → 松手复制；双击选词；按键清除）──
  private selNormalized(): number[] {
    let r1 = this.selStartRow;
    let c1 = this.selStartCol;
    let r2 = this.selEndRow;
    let c2 = this.selEndCol;
    if (r1 > r2 || (r1 === r2 && c1 > c2)) {
      const tr = r1; const tc = c1;
      r1 = r2; c1 = c2; r2 = tr; c2 = tc;
    }
    return [r1, c1, r2, c2];
  }

  private hasActiveSelection(): boolean {
    return this.selStartRow >= 0 && this.selEndRow >= 0
      && (this.selStartRow !== this.selEndRow || this.selStartCol !== this.selEndCol);
  }

  clearSelection(): void {
    if (this.selStartRow < 0 && this.selEndRow < 0) {
      return;
    }
    this.selStartRow = -1;
    this.selStartCol = -1;
    this.selEndRow = -1;
    this.selEndCol = -1;
    this.selMoved = false;
    this.draw();
  }

  // 取当前选区文本（无选区返回空串）。AI 动作与复制共用。
  selectedText(): string {
    if (!this.hasActiveSelection()) {
      return '';
    }
    const box = this.selNormalized();
    const r1 = box[0]; const c1 = box[1]; const r2 = box[2]; const c2 = box[3];
    const lines: string[] = [];
    for (let r = r1; r <= r2 && r < this.frame.lines.length; r++) {
      const line = this.frame.lines[r] ?? '';
      const from = r === r1 ? Math.min(c1, line.length) : 0;
      const to = r === r2 ? Math.min(c2 + 1, line.length) : line.length;
      if (to > from) {
        lines.push(line.substring(from, to).trimEnd());
      }
    }
    return lines.join('\n');
  }

  copySelection(): void {
    const text = this.selectedText();
    if (text.length === 0) {
      return;
    }
    const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, text);
    this.lastCopied = text;
    pasteboard.getSystemPasteboard().setData(data).then((): void => {
      hilog.info(DOMAIN, 'quickcore', 'copy ok len=%{public}d', text.length);
      this.getUIContext().getPromptAction().showToast({ message: '已复制到剪贴板' });
    }).catch((e: BusinessError): void => {
      hilog.error(DOMAIN, 'quickcore', 'copy err %{public}d %{public}s', e.code, e.message);
      this.getUIContext().getPromptAction().showToast({ message: '复制失败' });
    });
  }

  // ── AI 助手（终端选中内容 → 大模型）──────────────────────
  // 配置来自 设置 → AI 助手；动作列表在启用时缓存，供右键菜单渲染。
  // ── 系统返回键（P2）────────────────────────────────────────────────────────
  // P2 之前全项目没有任何 onBackPress 实现。本应用是单页结构，没有二级路由，
  // 因此「弹窗 / 菜单开着时按返回键」会直接退出应用 —— 用户以为在关弹窗，实际丢了整个会话。
  // 这里按「浮层从最上层往下」的顺序逐层关闭。
  // 关闭动作一律复用各浮层自身的 onClose / onCancel，不另写一套，避免两处逻辑分叉。
  onBackPress(): boolean {
    return this.closeTopOverlay();
  }

  private closeTopOverlay(): boolean {
    // 顺序 = build() 中浮层挂载顺序取反（后挂载者在上层，先关）
    if (this.showTunnelDialog) {
      this.showTunnelDialog = false;
      return true;
    }
    if (this.showBatchExec) {
      // 批量执行进行中不关面板：面板只是结果视图，收起后任务仍在后台跑，
      // 用返回键收起容易被误解为「已中止」
      if (this.batchRunning) {
        return true;
      }
      this.showBatchExec = false;
      return true;
    }
    if (this.showDashboard) {
      this.showDashboard = false;
      return true;
    }
    if (this.showHlDialog) {
      this.showHlDialog = false;
      return true;
    }
    if (this.showSnippets) {
      this.showSnippets = false;
      return true;
    }
    if (this.showRdpCert) {
      // 证书校验提示：返回键等同「拒绝」，取安全侧
      this.rdpRespondCert(false);
      return true;
    }
    if (this.showQuickOtp) {
      this.cancelQuickOtp();
      return true;
    }
    if (this.showQuickAuth) {
      this.cancelQuickAuth();
      return true;
    }
    if (this.showQuickHostKey) {
      // 主机密钥未知：返回键等同「不接受」
      this.submitQuickHostKey(false);
      return true;
    }
    if (this.showMfaPrompt) {
      testNapi.mfaCancel(this.mfaSid);
      this.showMfaPrompt = false;
      return true;
    }
    if (this.showConnecting) {
      // 与连接中弹窗的「取消」按钮一致：断开握手并把标签标记为已取消
      testNapi.quickDisconnect(this.activeTab.sessionId);
      this.showConnecting = false;
      if (this.activeTab.kind === 'terminal') {
        this.activeTab.status = '已取消';
        this.status = '已取消';
      }
      this.tabs = this.tabs.slice();
      return true;
    }
    if (this.showConnectFail) {
      this.showConnectFail = false;
      return true;
    }
    if (this.showTransferManager) {
      this.showTransferManager = false;
      return true;
    }
    if (this.pasteConfirmText !== '') {
      this.pasteConfirmText = '';
      return true;
    }
    if (this.showUIPrefs) {
      this.showUIPrefs = false;
      this.uiPrefSel = -1;
      this.reloadAiSettings();
      this.aiModelLabel = AiClient.describeTarget(this.aiSettings);
      return true;
    }
    if (this.showRecManager) {
      this.showRecManager = false;
      return true;
    }
    if (this.showKeys) {
      this.showKeys = false;
      return true;
    }
    if (this.showAbout) {
      this.showAbout = false;
      return true;
    }
    if (this.showFileProps) {
      this.showFileProps = false;
      return true;
    }
    if (this.showSysInfo) {
      this.showSysInfo = false;
      return true;
    }
    if (this.showSftpImageViewer) {
      this.closeSftpImageViewer();
      return true;
    }
    if (this.showSftpTextEditor) {
      // 走编辑器自身的关闭流程，保留「有改动未保存」的确认
      this.sftpCloseEditor();
      return true;
    }
    if (this.showDocker) {
      this.showDocker = false;
      this.activeTab.dockerInspectId = '';
      return true;
    }
    if (this.showProcAction) {
      this.showProcAction = false;
      return true;
    }
    if (this.showMonitor) {
      this.showMonitor = false;
      return true;
    }
    if (this.fileMenuEntry !== null || this.blankMenuOpen) {
      this.fileMenuEntry = null;
      this.blankMenuOpen = false;
      return true;
    }
    if (this.showAiResult) {
      // 关闭结果面板即中断流式请求，与弹窗自身 onClose 一致
      this.cancelAiRequest(true);
      this.showAiResult = false;
      return true;
    }
    if (this.showTermMenu) {
      this.showTermMenu = false;
      return true;
    }
    if (this.ctxTabId !== '') {
      this.ctxTabId = '';
      return true;
    }
    if (this.showTextInput) {
      this.showTextInput = false;
      return true;
    }
    if (this.showSessionDialog) {
      this.showSessionDialog = false;
      this.editingSession = null;
      return true;
    }

    // ── 终端区内的浮层：z 序低于上面的根浮层，故排在后面判定 ──
    if (this.rdpPopup) {
      // RDP/VNC 沉浸全屏：先收工具条，再退会话，避免一次返回就把活动会话断掉
      if (this.rdpSideOpen) {
        this.rdpSideOpen = false;
        return true;
      }
      this.disconnectRdp();
      return true;
    }
    if (this.cdPopupOpen) {
      this.closeCdPopup();
      return true;
    }
    if (this.showSearchBar) {
      this.closeSearchBar();
      return true;
    }

    // 无浮层可关：返回 false，交回系统默认行为（退出应用）
    return false;
  }

  reloadAiSettings(): void {
    const ctx = this.getUIContext().getHostContext();
    if (!ctx) {
      return;
    }
    this.aiSettings = AiStore.loadSettings(ctx);
    this.aiMenuActions = this.aiSettings.enabled ? enabledAiActions(this.aiSettings) : [];
    // 同步一份可观测的就绪状态：设置面板改完 Key / 模型后由这里驱动界面刷新，
    // 否则侧栏 AI 页会一直停留在「未配置」的提示上
    this.aiReady = this.aiChatReady();
    this.aiHint = this.aiChatHint();
  }

  // 选区文本；超过上下文行数上限时只保留末尾（报错多出现在末尾）
  private aiContextText(): string {
    const text = this.selectedText();
    const limit = this.aiSettings.contextLineLimit;
    if (limit <= 0) {
      return text;
    }
    const lines = text.split('\n');
    if (lines.length <= limit) {
      return text;
    }
    return lines.slice(lines.length - limit).join('\n');
  }

  runAiAction(actionId: string): void {
    if (!this.aiSettings.enabled) {
      this.getUIContext().getPromptAction().showToast({ message: 'AI 助手未启用，请在设置中开启' });
      return;
    }
    const action = findAiAction(this.aiSettings, actionId);
    if (action === null) {
      return;
    }
    const context = this.aiContextText();
    if (context.length === 0) {
      this.getUIContext().getPromptAction().showToast({ message: '请先选中要处理的文本' });
      return;
    }
    const targetErr = AiClient.targetError(this.aiSettings);
    if (targetErr.length > 0) {
      this.getUIContext().getPromptAction().showToast({ message: targetErr });
      return;
    }
    this.cancelAiRequest(true);
    this.aiActionName = action.name;
    // 预设动作把选中内容同时作为「展示的提问」和「发送内容的一部分」；
    // 自由问答则只把选中内容附在首轮后面，展示的仍是用户自己写的问题。
    this.aiQuestion = context;
    this.aiCurPrompt = action.prompt + '\n\n---\n' + context;
    this.aiTurns = [];
    this.aiAttachedContext = '';
    this.aiAnswer = '';
    this.aiReasoning = '';
    this.aiError = '';
    this.aiModelLabel = AiClient.describeTarget(this.aiSettings);
    this.aiBusy = true;
    this.showAiResult = true;
    this.requestAi();
  }

  private aiToast(msg: string): void {
    this.getUIContext().getPromptAction().showToast({ message: msg });
  }

  // 打开自由问答面板：不依赖终端选区，也没有预设动作，由用户在面板里直接提问。
  // 若此刻恰好有划选内容，则作为首轮上下文附上（不改变用户看到的问题文本）。
  openAiChat(): void {
    if (!this.aiSettings.enabled) {
      this.aiToast('AI 助手未启用，请在设置中开启');
      return;
    }
    const targetErr = AiClient.targetError(this.aiSettings);
    if (targetErr.length > 0) {
      this.aiToast(targetErr);
      return;
    }
    this.cancelAiRequest(true);
    this.aiActionName = 'AI 问答';
    this.aiTurns = [];
    this.aiQuestion = '';
    this.aiCurPrompt = '';
    this.aiAnswer = '';
    this.aiReasoning = '';
    this.aiError = '';
    this.aiAttachedContext = this.aiContextText();
    this.aiModelLabel = AiClient.describeTarget(this.aiSettings);
    this.aiBusy = false;
    // 左侧功能栏正停在「AI」页时，会话就在侧栏里就地继续，不再叠一个弹窗盖住终端
    if (this.activityTab === ACT_AI && !this.sidebarCollapsed) {
      this.showAiResult = false;
      return;
    }
    this.showAiResult = true;
  }

  // ── 左侧功能栏「AI」页：侧栏内直接对话 ────────────────────────────────
  // 与终端右键的「AI 问答」共用同一份会话状态（aiTurns / aiQuestion / aiAnswer …），
  // 因此两处看到的是同一段对话，切换侧栏分页再回来也不会丢。
  // 是否具备对话条件：已启用 + 服务商 / 模型 / Key 配全（本机端点免 Key）
  private aiChatReady(): boolean {
    return this.aiSettings.enabled && AiClient.targetError(this.aiSettings).length === 0;
  }

  // 不具备条件时的原因（面板里原样展示，替代「点了没反应」）
  private aiChatHint(): string {
    if (!this.aiSettings.enabled) {
      return 'AI 助手未启用，请先在设置中开启并填写 API Key。';
    }
    return AiClient.targetError(this.aiSettings);
  }

  // 清空当前会话（保留面板）：中断流式请求并复位多轮上下文
  private clearAiChat(): void {
    this.cancelAiRequest(true);
    this.aiTurns = [];
    this.aiQuestion = '';
    this.aiAnswer = '';
    this.aiReasoning = '';
    this.aiError = '';
    this.aiCurPrompt = '';
    this.aiAttachedContext = '';
    this.aiInterrupted = false;
    this.aiActionName = 'AI 问答';
  }

  // 打开设置并直接定位到「AI 助手」分类（省去用户在分类列表里翻找）
  private openAiSettings(): void {
    this.uiPrefSel = 10;
    this.showUIPrefs = true;
  }

  // 把当前轮归档进 aiTurns（无内容时跳过），此后它只作为历史展示与上下文存在
  private archiveAiTurn(): void {
    if (this.aiQuestion.length === 0 && this.aiAnswer.length === 0) {
      return;
    }
    const t: AiTurn = {
      question: this.aiQuestion,
      prompt: this.aiCurPrompt,
      answer: this.aiAnswer,
      reasoning: this.aiReasoning,
      error: this.aiError,
      incomplete: this.aiInterrupted,
    };
    this.aiTurns = this.aiTurns.concat([t]);
  }

  // 自由提问 / 追问：归档上一轮后开启新一轮，面板不解散，历史保留在上下文里。
  private askAi(text: string): void {
    hilog.info(DOMAIN, 'quickcore', '[AIQ] ask enter busy=%{public}s len=%{public}d turns=%{public}d qLen=%{public}d',
      this.aiBusy, text.length, this.aiTurns.length, this.aiQuestion.length);
    if (this.aiBusy) {
      hilog.info(DOMAIN, 'quickcore', '[AIQ] ask DROP because aiBusy=true');
      return;
    }
    const q = text.trim();
    if (q.length === 0) {
      hilog.info(DOMAIN, 'quickcore', '[AIQ] ask DROP because empty');
      return;
    }
    if (!this.aiSettings.enabled) {
      this.aiToast('AI 助手未启用，请在设置中开启');
      return;
    }
    const targetErr = AiClient.targetError(this.aiSettings);
    if (targetErr.length > 0) {
      this.aiToast(targetErr);
      return;
    }
    const isFirst = this.aiTurns.length === 0 && this.aiQuestion.length === 0;
    this.archiveAiTurn();
    // 终端上下文只挂在首轮：后续追问再重复带一遍，模型会当成新的现场信息反复解读
    this.aiCurPrompt = isFirst && this.aiAttachedContext.length > 0
      ? q + '\n\n---\n' + this.aiAttachedContext
      : q;
    this.aiQuestion = q;
    this.aiAnswer = '';
    this.aiReasoning = '';
    this.aiError = '';
    this.aiBusy = true;
    this.requestAi();
  }

  // 中断当前流式请求；clearBusy=true 时同时复位「生成中」状态
  private cancelAiRequest(clearBusy: boolean): void {
    // 先把已收到但还没刷进界面的增量落下来，再作废后续回调
    this.flushAiPending(this.aiReqSeq);
    this.aiReqSeq++;
    this.aiPending = '';
    this.aiReasoningPending = '';
    if (this.aiStream !== null) {
      this.aiStream.cancel();
      this.aiStream = null;
    }
    if (clearBusy) {
      // 只有真正打断了一个进行中的请求才算「半截回答」；正常运行结束不置位
      if (this.aiBusy) {
        this.aiInterrupted = true;
      }
      this.aiBusy = false;
    }
  }

  // 把节流缓冲里的增量刷进界面（正文与思考过程各刷各的）
  private flushAiPending(seq: number): void {
    // 先判序号再动定时器：过期回调不能把新请求的定时器误清掉
    if (seq !== this.aiReqSeq) {
      return;
    }
    if (this.aiFlushTimer !== -1) {
      clearTimeout(this.aiFlushTimer);
      this.aiFlushTimer = -1;
    }
    if (this.aiReasoningPending.length > 0) {
      this.aiReasoning += this.aiReasoningPending;
      this.aiReasoningPending = '';
    }
    if (this.aiPending.length > 0) {
      this.aiAnswer += this.aiPending;
      this.aiPending = '';
    }
  }

  // 合并刷新：窗口内的多次增量只触发一次 UI 更新。
  // Text 的重排成本随内容增长，逐 token 刷新会把主线程占满——现象就是整个弹窗
  // 彻底点不动（连关闭、X 都没反应），所以必须节流。
  private scheduleAiFlush(seq: number): void {
    if (this.aiFlushTimer !== -1) {
      return;
    }
    this.aiFlushTimer = setTimeout((): void => {
      this.aiFlushTimer = -1;
      this.flushAiPending(seq);
    }, AI_FLUSH_MS);
  }

  // 依据「已完成轮次 + 当前轮」重建对话消息。
  // 每次都从状态重建而不是增量维护一个消息数组：「重新生成」只需丢掉当前轮的
  // 旧回答，历史自然是对的；失败或中断的轮次（没有回答）直接跳过——缺了
  // assistant 的连续两条 user 消息会被部分服务端判为非法请求。
  private buildAiMessages(): AiChatMessage[] {
    const messages: AiChatMessage[] = [];
    if (this.aiSettings.systemPrompt.length > 0) {
      messages.push({ role: 'system', content: this.aiSettings.systemPrompt });
    }
    const turns = this.aiTurns;
    const from = turns.length > AI_MAX_CTX_TURNS ? turns.length - AI_MAX_CTX_TURNS : 0;
    for (let i = from; i < turns.length; i++) {
      const t = turns[i];
      // 失败/未产出内容的轮次，以及被中断的半截回答，都不作为上下文回灌
      if (t.answer.length === 0 || t.incomplete) {
        continue;
      }
      messages.push({ role: 'user', content: t.prompt });
      messages.push({ role: 'assistant', content: t.answer });
    }
    messages.push({ role: 'user', content: this.aiCurPrompt });
    return messages;
  }

  // 流式请求：增量文本节流后刷到 aiAnswer，界面边收边显示。
  // seq 用于丢弃过期回调——用户点「重新生成」或关闭面板后，旧请求的结果不再回写。
  private async requestAi(): Promise<void> {
    // stream / seq 提到 try 外面，好让 finally 判断「这一轮还是不是我」
    const stream = new HttpStream();
    let seq: number = 0;
    try {
      this.cancelAiRequest(false);
      this.aiInterrupted = false;
      this.aiStream = stream;
      seq = ++this.aiReqSeq;
      const messages: AiChatMessage[] = this.buildAiMessages();

      const onDelta = (delta: string): void => {
        if (seq !== this.aiReqSeq) {
          return;
        }
        this.aiPending += delta;
        // 只按时间节流：任何「攒够多少字符就立即刷」的旁路都会让高频推流下
        // 的刷新频率失控，进而占满主线程（见 AI_FLUSH_MS 注释）。
        this.scheduleAiFlush(seq);
      };

      // 推理模型的思考过程单独走一条流，界面上折叠展示
      const onReasoning = (delta: string): void => {
        if (seq !== this.aiReqSeq) {
          return;
        }
        this.aiReasoningPending += delta;
        this.scheduleAiFlush(seq);
      };

      const r = await AiClient.chatStream(this.aiSettings, messages, onDelta, stream, onReasoning);
      if (seq !== this.aiReqSeq) {
        return;
      }
      this.flushAiPending(seq);
      if (this.aiStream === stream) {
        this.aiStream = null;
      }
      hilog.info(DOMAIN, 'quickcore', '[AIQ] req done seq=%{public}d reqSeq=%{public}d textLen=%{public}d errLen=%{public}d',
        seq, this.aiReqSeq, r.text.length, r.error.length);
      this.aiBusy = false;
      if (r.text.length > 0) {
        this.aiAnswer = r.text;
      }
      this.aiError = r.error;
      const ctx = this.getUIContext().getHostContext();
      if (ctx) {
        const entry: AiHistoryEntry = {
          timestampMs: Date.now(),
          actionName: this.aiActionName,
          model: r.model.length > 0 ? r.model : this.aiModelLabel,
          question: this.aiQuestion,
          answer: r.text.length > 0 ? r.text : this.aiAnswer,
          ok: r.ok,
        };
        AiStore.appendHistory(ctx, entry);
      }
    } catch (e) {
      hilog.error(DOMAIN, 'quickcore', '[AIQ] req exception');
    } finally {
      // 兜底：无论正常结束、异常还是被取消，都要把 busy 收回去。
      // 漏掉任何一条路径，界面上「仍在生成…」就会一直转圈。
      // 只有本轮仍是归属方（没被新请求接管、也没被取消）时才清，
      // 否则会把正在跑的新请求的 busy 误清掉。
      if (seq !== 0 && (seq === this.aiReqSeq || this.aiStream === stream)) {
        this.aiBusy = false;
      }
    }
  }

  // 重发当前轮。上下文由 buildAiMessages 重建，已完成的轮次原样保留，
  // 因此预设动作与自由问答走的是同一条路径。
  private regenerateAi(): void {
    if (this.aiBusy || this.aiCurPrompt.length === 0) {
      return;
    }
    this.aiAnswer = '';
    this.aiReasoning = '';
    this.aiError = '';
    this.aiBusy = true;
    this.requestAi();
  }

  private copyAiAnswer(text: string): void {
    if (text.length === 0) {
      return;
    }
    const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, text);
    pasteboard.getSystemPasteboard().setData(data).then((): void => {
      this.getUIContext().getPromptAction().showToast({ message: '已复制到剪贴板' });
    }).catch((e: BusinessError): void => {
      hilog.error(DOMAIN, 'quickcore', 'ai copy err %{public}d %{public}s', e.code, e.message);
    });
  }

  // 把 AI 结果写入终端：不追加回车，由用户确认后手动执行
  private insertAiText(text: string): void {
    if (!this.isTerminalActive() || !this.activeTab.connected) {
      this.getUIContext().getPromptAction().showToast({ message: '未连接，无法写入终端' });
      return;
    }
    const clean = text.replace(/\r/g, '').trim();
    if (clean.length === 0) {
      return;
    }
    this.sendTermBytes(this.strBytes(clean.replace(/\n/g, '\r')));
    this.showAiResult = false;
    this.getUIContext().getPromptAction().showToast({ message: '已写入终端，确认后按回车执行' });
  }

  // 双击选词：从命中格向两侧扩展单词字符
  selectWord(row: number, col: number): void {
    if (row < 0 || row >= this.frame.lines.length) {
      return;
    }
    const line = this.frame.lines[row];
    if (col >= line.length) {
      return;
    }
    const isWord = (ch: string): boolean =>
      /[A-Za-z0-9_.\-/@:~]/.test(ch);
    if (!isWord(line.charAt(col))) {
      return;
    }
    let from = col;
    let to = col;
    while (from > 0 && isWord(line.charAt(from - 1))) {
      from--;
    }
    while (to < line.length - 1 && isWord(line.charAt(to + 1))) {
      to++;
    }
    this.selStartRow = row;
    this.selStartCol = from;
    this.selEndRow = row;
    this.selEndCol = to;
    this.selMoved = true;
    this.draw();
    this.copySelection();
  }

  // ── 终端粘贴（paste-from-clipboard）──────────────────────
  pasteToTerminal(): void {
    if (!this.isTerminalActive() || !this.activeTab.connected) {
      this.getUIContext().getPromptAction().showToast({ message: '未连接，无法粘贴' });
      return;
    }
    pasteboard.getSystemPasteboard().getData((err: BusinessError, data: pasteboard.PasteData) => {
      if (err) {
        hilog.error(DOMAIN, 'quickcore', 'paste getData err %{public}d %{public}s', err.code, err.message);
        this.getUIContext().getPromptAction().showToast({ message: '读取剪贴板失败' });
        return;
      }
      const text = data?.getPrimaryText() ?? '';
      if (text.length === 0 && this.lastCopied.length > 0) {
        // 模拟器剪贴板不落盘的回退：用应用内最近复制内容
        this.writePaste(this.lastCopied);
        return;
      }
      if (text.length === 0) {
        this.getUIContext().getPromptAction().showToast({ message: '剪贴板为空' });
        return;
      }
      this.writePaste(text);
    });
  }

  private writePaste(text: string): void {
    // 终端粘贴约定：换行统一为 \r（readline 视为回车）
    const payload = text.replace(/\r\n/g, '\r').replace(/\n/g, '\r');
    // 确认多行粘贴（设置-输入）：含换行时先弹确认窗口
    if (this.pasteConfirmMulti && payload.indexOf('\r') >= 0) {
      this.pasteConfirmText = payload;
      return;
    }
    this.sendTermBytes(this.strBytes(payload));
    this.getUIContext().getPromptAction().showToast({ message: '已粘贴' });
  }

  confirmPaste(): void {
    const payload = this.pasteConfirmText;
    this.pasteConfirmText = '';
    this.sendTermBytes(this.strBytes(payload));
    this.getUIContext().getPromptAction().showToast({ message: '已粘贴' });
  }

  // 统一的终端发送入口：cd 补全弹窗打开时拦截导航键操作弹窗，其余跟踪缓冲后写入 PTY
  private sendTermBytes(bytes: Uint8Array): void {
    if (this.cdPopupOpen && this.activeTab.connected) {
      // 单字节导航键：Enter 确认 / Esc 关闭（Esc 仍发往 shell）。
      // Tab 不在此拦截：必须透传给 shell 走 bash readline 原生补全。
      // 旧实现把 Tab 交给 confirmCdEntry——堡垒机会话 SFTP 被禁、本地列表
      // 永远为空，confirmCdEntry(-1) 会直接发送回车，把用户输入的命令
      // （如 `cd /h`）原样执行（-bash: No such file or directory）。
      if (bytes.length === 1) {
        const b = bytes[0];
        if (b === 13) {
          // 回车被补全弹窗接管：先把缓冲区结算掉，否则残留内容会和下一条命令粘连
          this.cmdTracker.commit(this.activeTab.sessionId);
          this.confirmCdEntry(this.cdSelIndex);
          return;
          }
        if (b === 27) {
          this.closeCdPopup();
          testNapi.quickWrite(this.activeTab.sessionId, bytes);
          return;
          }
      }
      // 箭头为 ESC[A/B/C/D 三字节序列：↑↓ 选择、→ 确认、← 关闭
      if (bytes.length === 3 && bytes[0] === 0x1b && bytes[1] === 0x5b) {
        const c = bytes[2];
        if (c === 65) {
          this.moveCdSel(-1);
          return;
          }
        if (c === 66) {
          this.moveCdSel(1);
          return;
          }
        if (c === 67) {
          // 同上：→ 确认补全同样绕过了正常回车路径
          this.cmdTracker.commit(this.activeTab.sessionId);
          this.confirmCdEntry(Math.max(0, this.cdSelIndex));
          return;
          }
        if (c === 68) {
          this.closeCdPopup();
          return;
          }
      }
    }
    this.trackCdInput(bytes);
    // 资产大盘：从统一入口还原「用户敲了哪些命令」（回车结算一条，见 CmdLineTracker）
    this.cmdTracker.feed(this.activeTab.sessionId, bytes);
    testNapi.quickWrite(this.activeTab.sessionId, bytes);
  }

  private moveCdSel(d: number): void {
    const n = this.cdEntries.length;
    if (n === 0) {
      this.cdSelIndex = -1;
      return;
    }
    let i = this.cdSelIndex + d;
    if (i < -1) {
      i = n - 1;
    }
    if (i >= n) {
      i = -1;
    }
    this.cdSelIndex = i;
    if (i >= 0) {
      this.cdScroller.scrollToIndex(i, true);
    }
  }

  // 确认补全：i>=0 补全对应子目录（tail = 去掉已输入前缀后的剩余部分）；
  // i<0（头行）= 执行当前输入（发送回车）
  private confirmCdEntry(i: number): void {
    if (i >= 0 && i < this.cdEntries.length) {
      const tail = this.cdEntries[i].name.substring(this.cdPrefix.length) + '/';
      this.cdBuf += tail;
      this.cdSelIndex = -1;
      this.cdPrefix = '';
      testNapi.quickWrite(this.activeTab.sessionId, this.strBytes(tail));
      this.maybeCdComplete(); // 自动列出下一级
    } else {
      this.closeCdPopup();
      this.cdBuf = '';
      testNapi.quickWrite(this.activeTab.sessionId, Uint8Array.of(13));
    }
  }

  private closeCdPopup(): void {
    if (this.cdPopupOpen) {
      this.cdPopupOpen = false;
      this.cdEntries = [];
      this.cdSelIndex = -1;
      this.cdFromTab = false;
      this.cdReqPath = '';
    }
  }

  // 跟踪终端输入：近似维护当前命令行缓冲（可打印字符 / 退格 / 回车 / Ctrl+C）
  private trackCdInput(bytes: Uint8Array): void {
    for (const b of bytes) {
      if (b === 13) {
        this.cdBuf = '';
        this.closeCdPopup();
      } else if (b === 127 || b === 8) {
        this.cdBuf = this.cdBuf.substring(0, Math.max(0, this.cdBuf.length - 1));
        this.closeCdPopup();
      } else if (b === 3) {
        this.cdBuf = '';
        this.closeCdPopup();
      } else if (b >= 32 && b < 127) {
        this.cdBuf += String.fromCharCode(b);
      } else {
        // 箭头 / Tab / 其他控制序列无法跟踪，清空缓冲
        this.cdBuf = '';
        this.closeCdPopup();
      }
    }
    this.maybeCdComplete();
  }

  // 远端路径归一化（/ 与 .. 处理），返回以 / 开头的绝对路径
  private normalizeRemote(p: string): string {
    const parts: string[] = [];
    for (const seg of p.split('/')) {
      if (seg === '' || seg === '.') {
        continue;
      }
      if (seg === '..') {
        parts.pop();
        continue;
      }
      parts.push(seg);
    }
    return '/' + parts.join('/');
  }


  // 渐变预设：线性渐变停靠点 / 弥散光晕（@Builder 内不可声明局部变量，故抽成方法）
  private presetStops(wpId: string): Array<[ResourceColor, number]> {
    const p = wallpaperPresetOf(wpId);
    return p !== null ? p.stops : [];
  }

  private presetGlows(wpId: string): WallpaperGlow[] {
    const p = wallpaperPresetOf(wpId);
    return p !== null ? p.glows : [];
  }

  // 光晕色带 alpha（ArkUI 8 位为 #AARRGGBB）
  private glowHex(g: WallpaperGlow, alpha: string): string {
    return '#' + alpha + g.color.substring(1);
  }

  // 终端画布背景：有壁纸时半透明（遮罩滑条控制透过程度），否则不透明。
  // 注意 ArkUI 8 位颜色为 #AARRGGBB（alpha 在前）
  private termBgWithAlpha(): string {
    if (this.wallpaper === 'none') {
      return COL_BG;
    }
    const a = Math.round(Math.min(100, Math.max(0, this.wallpaperOpacity)) * 2.55)
      .toString(16).padStart(2, '0');
    // 渐变预设：终端底色跟随预设基色，与壁纸同色系
    const preset = wallpaperPresetOf(this.wallpaper);
    return '#' + a + (preset !== null ? preset.base : COL_BG).substring(1);
  }

  // 自定义壁纸：文件选择器选图 → 复制进应用沙箱 → 解码为 PixelMap → 设为 custom
  pickWallpaper(): void {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    const pk = new picker.DocumentViewPicker(ctx);
    const opts = new picker.DocumentSelectOptions();
    pk.select(opts).then((uris: Array<string>): void => {
      if (uris.length === 0) {
        return;
      }
      const dstPath = ctx.filesDir + '/wallpaper_img';
      const src = fs.openSync(uris[0], fs.OpenMode.READ_ONLY);
      const dst = fs.openSync(dstPath, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
      fs.copyFileSync(src.fd, dst.fd);
      fs.closeSync(src.fd);
      fs.closeSync(dst.fd);
      this.customWallpaperPath = dstPath;
      this.wallpaper = 'custom';
      // 自定义图片壁纸：默认遮罩与内置图片壁纸一致（50%）
      this.wallpaperOpacity = WALLPAPER_MASK_IMAGE;
      this.saveTermPrefs();
      this.loadWallpaperPixelMap();
      this.draw();
    }).catch((_e: BusinessError): void => {
      this.getUIContext().getPromptAction().showToast({ message: '壁纸导入失败' });
    });
  }

  // 沙箱图片 → PixelMap（绕开 Image file:// 首帧加载时序问题），
  // 并采样提取壁纸平均主色（沉浸式蒙层基色："适配壁纸颜色"）
  loadWallpaperPixelMap(): void {
    if (this.customWallpaperPath === '') {
      this.wallpaperPixelMap = null;
      return;
    }
    const src = image.createImageSource(this.customWallpaperPath);
    src.createPixelMap().then((pm: image.PixelMap): void => {
      this.wallpaperPixelMap = pm;
      this.extractDominantFrom(pm);
      this.draw();
    }).catch((_e: BusinessError): void => {
      this.wallpaperPixelMap = null;
    });
  }

  // 从 PixelMap 缩略采样求平均 RGB（PixelMap 像素序为 BGRA），得出主色 hex
  private extractDominantFrom(pm: image.PixelMap): void {
    pm.getImageInfo().then((info: image.ImageInfo): Promise<ArrayBuffer> => {
      const buf = new ArrayBuffer(info.size.width * info.size.height * 4);
      return pm.readPixelsToBuffer(buf).then((): ArrayBuffer => buf);
    }).then((buf: ArrayBuffer): void => {
      const u8 = new Uint8Array(buf);
      let r = 0;
      let g = 0;
      let b = 0;
      let n = 0;
      for (let i = 0; i + 3 < u8.length; i += 4) {
        b += u8[i];
        g += u8[i + 1];
        r += u8[i + 2];
        n++; // BGRA 序
      }
      if (n === 0) {
        return;
      }
      const hex = (v: number): string => Math.round(v / n).toString(16).padStart(2, '0');
      this.wallpaperDominant = '#' + hex(r) + hex(g) + hex(b);
      this.syncWallpaperTint();
    }).catch((_e: BusinessError): void => {
    });
  }

  // 输入缓冲跟踪补全：
  //   `cd <路径>/`（以 / 结尾）→ 列该目录全部子目录
  //   `cd <路径><段>`（部分段）→ 沿用当前列表按前缀过滤
  private maybeCdComplete(): void {
    const t = this.activeTab;
    if (!this.isTerminalActive() || !t.connected) {
      this.closeCdPopup();
      return;
    }
    const buf = this.cdBuf;
    const mAll = /^cd\s+(\S*\/)$/.exec(buf);
    const mPart = /^cd\s+(\S+)$/.exec(buf);
    if (mAll) {
      const target = mAll[1];
      const abs = target.startsWith('/') ? this.normalizeRemote(target)
        : this.normalizeRemote(this.joinPath(t.sftpPath, target));
      if (this.cdPopupOpen && abs === this.cdBaseDir) {
        return; // 同目录不重复请求
      }
      this.cdBaseDir = abs;
      this.cdPrefix = '';
      this.cdAllDirs = [];
      this.cdEntries = [];
      this.cdSelIndex = -1;
      this.cdFromTab = false;
      this.cdPopupOpen = true;
      this.sftpListPath(abs, true);
      return;
    }
    if (mPart) {
      const full = mPart[1];
      const cut = full.lastIndexOf('/');
      const seg = cut >= 0 ? full.substring(cut + 1) : full;
      const base = cut >= 0 ? this.normalizeRemote(full.substring(0, cut + 1))
        : this.normalizeRemote(t.sftpPath);
      if (this.cdBaseDir !== base) {
        // 基目录变化：请求父目录列表（按已输入段过滤）
        this.cdBaseDir = base;
        this.cdPrefix = seg;
        this.cdAllDirs = [];
        this.cdEntries = [];
        this.cdSelIndex = -1;
        this.cdFromTab = false;
        this.cdPopupOpen = true;
        this.sftpListPath(base, true);
        return;
      }
      // 基目录不变：仅按新前缀过滤当前列表（弹窗保持打开）
      this.cdPrefix = seg;
      this.cdSelIndex = -1;
      this.cdFromTab = false; // 用户手动输入，退出 Tab 自动补全模式
      this.cdEntries = this.cdAllDirs.filter((e: SftpEntry): boolean => e.name.startsWith(seg));
      return;
    }
    this.closeCdPopup();
  }

  // ── 多行粘贴确认弹窗（设置-输入：确认多行粘贴）────────────────────────

  // ── cd 目录补全弹窗（输入 cd <路径>/ 时贴着光标弹出）────────────────────
  @Builder
  cdPopup() {
    Column() {
      // 进入当前目录（执行当前已输入的 cd 命令；↑↓ 选择时此行高亮）
      Row() {
        SymbolGlyph($r('sys.symbol.chevron_right'))
          .fontSize(14)
          .fontColor([COL_ACCENT])
          .width(22)
        Text('进入当前目录')
          .fontSize(FONT_XS)
          .fontColor(T_TEXT_SECONDARY)
          .layoutWeight(1)
      }
      .width('100%')
      .height(34)
      .padding({ left: SP_S, right: SP_S })
      .borderRadius(RAD_XS)
      .backgroundColor(this.cdSelIndex < 0 ? '#4a90e255' : COL_PANEL)
      .alignItems(VerticalAlign.Center)
      .onClick((): void => {
        this.confirmCdEntry(-1);
      })
      List({ space: 0, scroller: this.cdScroller }) {
        ForEach(this.cdEntries, (e: SftpEntry, i: number) => {
          ListItem() {
            Row() {
              SymbolGlyph($r('sys.symbol.folder'))
                .fontSize(13)
                .fontColor(['#5b9bd5'])
                .width(22)
              Text(e.name + '/')
                .fontSize(FONT_XS)
                .fontColor(COL_FG)
                .layoutWeight(1)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
              }
            .width('100%')
            .height(30)
            .padding({ left: SP_S, right: SP_S })
            .borderRadius(RAD_XS)
            .backgroundColor(this.cdSelIndex === i ? '#4a90e255' : Color.Transparent)
            .onClick((): void => {
              this.confirmCdEntry(i);
            })
            }
        }, (e: SftpEntry): string => e.name)
      }
      .width('100%')
      .constraintSize({ maxHeight: 176 })
      .scrollBar(BarState.Off)
      .margin({ top: SP_XS })
    }
    .width(260)
    .padding(SP_S)
    .backgroundColor(COL_SIDEBAR)
    .borderRadius(RAD_XS)
    .border({ width: 1, color: T_BORDER_STRONG })
    .shadow({ radius: 12, color: '#000000a0' })
    .position({
      x: TERM_PAD_L + this.frame.cursorCol * this.cellW,
      y: Math.min(
        TERM_PAD_T + (this.frame.cursorRow + 1) * this.cellH + 2,
        Math.max(TERM_PAD_T, this.canvasH - 260)
      ),
    })
  }

  // ── 终端清空 / 搜索 ────────────────────────────────────────────────────
  // 清空：发送 Ctrl+L（0x0C）触发 shell 清屏，不污染当前输入行（vi/less 下为重绘，同样安全）
  clearTerminal(): void {
    if (!this.isTerminalActive() || !this.activeTab.connected) {
      return;
    }
    this.sendTermBytes(Uint8Array.of(0x0c));
    this.getUIContext().getPromptAction().showToast({ message: '已清屏' });
  }

  // 全部清除：本地清空屏幕 + 回看历史（scrollback），不通知远端 shell
  clearAllTerminal(): void {
    if (!this.isTerminalActive() || !this.activeTab.connected) {
      return;
    }
    const tab = this.activeTab;
    if (tab.vt) {
      tab.vt.reset();
      const frame = tab.vt.getFrame();
      tab.frame = frame;
      if (tab.id === this.activeTabId) {
        this.frame = frame;
        // 清空搜索命中，避免旧行号在清空后的空屏上误高亮
        this.searchHitRows = [];
        this.searchCur = -1;
        this.hlCache = [];
        this.draw();
      }
    }
    this.getUIContext().getPromptAction().showToast({ message: '已全部清除' });
  }

  // 终端搜索状态（命中行号由 Rust 在同一锁定内扫描并定位，坐标自洽）
  @State searchTerm: string = '';
  @State searchHitRows: number[] = [];   // 命中行（全局行号，0=最老）
  private termHitSm: number = 0;          // 快照时刻的 scrollMax（跳转基准，避免漂移）
  @State searchCur: number = -1;         // 当前命中索引
  @State showSearchBar: boolean = false; // 顶部内联搜索栏可见
  private searchDebounce: number = -1;    // 搜索输入防抖定时器

  // ── cd 目录补全弹窗（输入 cd <路径>/ 时列出下一级子目录）───────────────
  @State cdPopupOpen: boolean = false;
  @State cdEntries: SftpEntry[] = [];     // 补全列表（按已输入段过滤后）
  @State cdSelIndex: number = -1;         // 键盘选中项（-1 = 头行「进入当前目录」）
  private cdScroller: Scroller = new Scroller();
  private cdAllDirs: SftpEntry[] = [];    // 父目录全部子目录（未过滤，供前缀过滤）
  private cdPrefix: string = '';          // 已输入的未完成段（tail 替换基准）
  private cdFromTab: boolean = false;     // Tab 触发：唯一匹配时自动直接补全（shell 语义）
  private cdBuf: string = '';             // 当前命令行输入缓冲（可打印字符近似跟踪）
  private cdBaseDir: string = '';         // 当前补全目录（去重请求）
  private cdReqPath: string = '';         // 补全列目录请求路径（响应只喂补全，不动文件面板）

  // 搜索：本地扫描 VtTerminal 的 scrollback + 实时屏（数据全在本地，无需后端）
  startTermSearch(q: string): void {
    q = q.trim();
    if (!this.isTerminalActive() || !this.activeTab.connected) {
      return;
    }
    this.searchTerm = q;
    this.searchHitRows = [];
    this.searchCur = -1;
    if (q.length === 0) {
      this.draw();
      return;
    }
    const vt = this.activeTab.vt;
    if (vt === null) {
      return;
    }
    const hits: number[] = [];
    // 历史行（scrollback）：全局行号 0..sm-1（0=最老）
    const sb = vt.getScrollback();
    const sm = sb.length;
    for (let i = 0; i < sm; i++) {
      if (this.segsToLine(sb[i]).includes(q)) {
        hits.push(i);
      }
    }
    // 实时屏：全局行号 sm..sm+rows-1
    const lines = this.activeTab.frame.lines;
    for (let j = 0; j < lines.length; j++) {
      if (lines[j].includes(q)) {
        hits.push(sm + j);
      }
    }
    this.searchHitRows = hits;
    this.searchCur = hits.length > 0 ? 0 : -1;
    if (hits.length > 0) {
      this.jumpToSearchHit();
    } else {
      this.draw();
    }
  }

  // 段式行 → 纯文本（拼接各段 text，忽略颜色/列号）
  private segsToLine(segs: ScreenSegment[]): string {
    let s = '';
    for (let k = 0; k < segs.length; k++) {
      s += segs[k].text;
    }
    return s;
  }

  // 打开顶部搜索栏（Ctrl+F）
  openSearchBar(): void {
    if (!this.isTerminalActive() || !this.activeTab.connected) {
      return;
    }
    this.showSearchBar = true;
    this.searchTerm = '';
    this.searchHitRows = [];
    this.searchCur = -1;
    this.draw();
    // 延迟聚焦：等搜索栏挂载完成后再把焦点移到输入框
    const ctx: UIContext = this.getUIContext();
    setTimeout((): void => {
      try {
        ctx.getFocusController().requestFocus('term_search_input');
      } catch (e) {
        // 搜索栏尚未挂载完成时忽略，避免未捕获异常崩溃
      }
    }, 60);
  }

  // 关闭搜索栏：清除命中与高亮
  closeSearchBar(): void {
    this.showSearchBar = false;
    this.searchTerm = '';
    this.searchHitRows = [];
    this.searchCur = -1;
    if (this.searchDebounce >= 0) {
      clearTimeout(this.searchDebounce);
      this.searchDebounce = -1;
    }
    this.draw();
    // 焦点还给终端键盘接收层
    const ctx: UIContext = this.getUIContext();
    setTimeout((): void => {
      try {
        ctx.getFocusController().requestFocus('terminal_area');
      } catch (e) {
        // 组件尚未挂载完成时忽略，避免未捕获异常崩溃
      }
    }, 60);
  }

  // 搜索框输入变化：防抖 250ms 触发扫描（每次跳到第一个匹配）
  onSearchInput(v: string): void {
    this.searchTerm = v;
    if (this.searchDebounce >= 0) {
      clearTimeout(this.searchDebounce);
    }
    this.searchDebounce = setTimeout((): void => {
      this.searchDebounce = -1;
      this.startTermSearch(this.searchTerm);
    }, 250);
  }

  // 回车 → 下一个命中；Shift+回车 → 上一个
  searchNext(): void {
    if (this.searchHitRows.length === 0) {
      return;
    }
    this.searchCur = (this.searchCur + 1) % this.searchHitRows.length;
    this.jumpToSearchHit();
  }

  searchPrev(): void {
    if (this.searchHitRows.length === 0) {
      return;
    }
    this.searchCur = (this.searchCur - 1 + this.searchHitRows.length) % this.searchHitRows.length;
    this.jumpToSearchHit();
  }

  private jumpToSearchHit(): void {
    if (this.searchCur < 0 || this.searchCur >= this.searchHitRows.length) {
      return;
    }
    const gi = this.searchHitRows[this.searchCur];
    // 用「当前」scrollMax 计算偏移（而非搜索快照 termHitSm），避免终端持续输出导致坐标系漂移；
    // 居中偏移 rows/2 让命中行落在视口中间，确保肉眼可见。
    const half = Math.floor(this.frame.rows / 2);
    const off = Math.max(0, Math.min(this.frame.scrollMax, this.frame.scrollMax - gi + half));
    if (off !== this.frame.viewOffset) {
      this.frame.viewOffset = off;
      this.draw();
    } else {
      this.draw();
    }
  }

  // 保存高亮规则并重算当前帧
  private saveHighlightRules(): void {
    if (!this.uiPrefStore) {
      return;
    }
    try {
      this.uiPrefStore.putSync('highlightRules', JSON.stringify(this.highlightRules));
      this.uiPrefStore.flush();
    } catch (e) {
    }
    this.recomputeHl();
  }

  // 对当前帧逐行计算高亮区间（规则启用数 > 0 时才跑正则）
  private recomputeHl(): void {
    this.hlCache = [];
    if (this.highlightRules.length === 0) {
      return;
    }
    const lines = this.frame.lines;
    for (let r = 0; r < lines.length; r++) {
      this.hlCache.push(lines[r].length > 0 ? computeHighlights(lines[r], this.highlightRules) : []);
    }
    this.draw();
  }

  // ── 滚轮回看 ───────────────────────────────────────────────────────────
  // 按像素滚动：dyPx>0 向下（向实时屏），<0 向上（向历史）
  // 本地设置回看视口（无远端往返，即时重绘）
  setViewOffset(off: number): void {
    const sm = this.frame.scrollMax;
    const target = Math.max(0, Math.min(sm, Math.round(off)));
    if (target === this.frame.viewOffset) {
      this.draw();
      return;
    }
    this.frame.viewOffset = target;
    this.draw();
  }

  // 滚动条拖动/点击跳转：触点 y → 视口 offset（几何与 draw 的滚动条一致：
  // track 顶部 p=0 = 看最旧历史，track 底部 p=1 = 回到实时屏）
  private dragScrollbarTo(y: number): void {
    if (this.frame.scrollMax <= 0 || this.canvasH <= 0) {
      return;
    }
    const trackTop = TERM_PAD_T + 4;
    const trackH = this.canvasH - TERM_PAD_T * 2 - 8;
    if (trackH <= 0) {
      return;
    }
    const thumbH = Math.max(28, Math.floor(
      trackH * this.frame.rows / (this.frame.scrollMax + this.frame.rows)));
    const range = Math.max(1, trackH - thumbH);
    const p = Math.max(0, Math.min(1, (y - trackTop - thumbH / 2) / range));
    this.setViewOffset(Math.round(this.frame.scrollMax * (1 - p)));
  }

  scrollByPixel(dyPx: number): void {
    if (!this.isTerminalActive() || !this.activeTab.connected) {
      return;
    }
    const sm = this.frame.scrollMax;
    hilog.info(DOMAIN, 'quickcore', 'scrollByPixel dy=%{public}f sm=%{public}d vo=%{public}d',
      dyPx, sm, this.frame.viewOffset);
    if (sm <= 0) {
      return;
    }
    // 像素位移折算行数；超出边界（顶部/底部）时转为回弹偏移，触发弹性衰减动画
    const cur = this.frame.viewOffset;
    const raw = cur - dyPx / this.cellH;
    const clamped = Math.max(0, Math.min(sm, raw));
    if (raw !== clamped) {
      // 一次连续滚动只在首次跨过边界时回弹一次；继续同向拉不再回弹，
      // 滑回界内后重置，再次跨边界才重新触发（否则反复重设偏移会抽动）
      if (!this.overscrollFired) {
        this.overscrollFired = true;
        this.overscrollY = Math.max(-60, Math.min(60, (raw - clamped) * this.cellH * 0.35));
        this.startOverscrollAnim();
      }
    } else {
      // 回到界内：清空回弹残影并重新允许回弹
      this.overscrollY = 0;
      this.overscrollFired = false;
    }
    this.setViewOffset(clamped);
  }

  // 启动回弹衰减动画（16ms/帧，指数衰减到 0）
  private startOverscrollAnim(): void {
    if (this.overscrollAnim >= 0) {
      return;
    }
    this.overscrollAnim = setInterval((): void => {
      this.overscrollY *= 0.82;
      if (Math.abs(this.overscrollY) < 0.5) {
        this.overscrollY = 0;
        clearInterval(this.overscrollAnim);
        this.overscrollAnim = -1;
      }
      this.draw();
    }, 16);
  }

  // 定位到指定回看 offset（键盘滚动等，clamp 到合法范围）
  private scrollToOffset(off: number): void {
    this.setViewOffset(off);
  }

  // 轴事件（鼠标滚轮 / 触摸板）→ 本地回看，方向对齐目录树 List：
  // 滚轮向后 / 触摸板下滑 → 看新输出（viewOffset 减小）；向前 / 上滑 → 看旧历史（增大）。
  // 滚轮按"格数 × 3 行"折算（终端惯例），触摸板 1:1 跟手，保证丝滑。
  onTermAxisEvent(event: AxisEvent): void {
    if (!this.isTerminalActive() || !this.activeTab.connected) {
      return;
    }
    const sm = this.frame.scrollMax;
    if (sm <= 0) {
      return;
    }
    const axis = event.getVerticalAxisValue();
    const step = event.scrollStep;
    let dyPx: number;
    if (step !== undefined && step !== null && step > 0) {
      // 鼠标滚轮：axis 为像素位移，step 为每格像素。一格滚 1 行（系统常把 1 格
      // 上报为多个 step，×1 后一格约 3 行，手感适中，避免过快冲顶/冲底）
      dyPx = (axis / step) * this.cellH;
    } else {
      // 触摸板：axis 即像素位移，1:1 跟手
      dyPx = axis;
    }
    this.scrollByPixel(dyPx);
  }

  termTouch(e: TouchEvent): void {
    if (!this.isTerminalActive() || !this.activeTab.connected || e.touches.length === 0) {
      return;
    }
    if (e.touches.length > 1) {
      // 双指滚动中：不参与划选
      return;
    }
    const t = e.touches[0];
    const x = t.x;
    const y = t.y;
    const col = Math.max(0, Math.min(this.frame.cols - 1,
      Math.floor((x - TERM_PAD_L) / this.cellW)));
    const row = Math.max(0, Math.min(this.frame.rows - 1,
      Math.floor((y - TERM_PAD_T) / this.cellH)));
    if (e.type === TouchType.Down) {
      this.getUIContext().getFocusController().requestFocus('terminal_area');
      // 滚动条拖动/点击跳转：命中右缘 track 区域（26px 容差）直接进入拖动
      if (this.frame.scrollMax > 0 && x >= this.canvasW - 26) {
        this.scrollbarDragging = true;
        this.dragScrollbarTo(y);
        return;
      }
      // 双击选词（350ms 内、命中格相邻）
      const now = Date.now();
      if (now - this.lastTapTime < 350
        && Math.abs(row - this.lastTapRow) <= 1 && Math.abs(col - this.lastTapCol) <= 2) {
        this.lastTapTime = 0;
        this.selStartRow = -1;
        this.selEndRow = -1;
        this.selectWord(row, col);
        return;
      }
      this.lastTapTime = now;
      this.lastTapRow = row;
      this.lastTapCol = col;
      // 单击：清除旧选区并开始新的潜在划选
      this.selStartRow = row;
      this.selStartCol = col;
      this.selEndRow = row;
      this.selEndCol = col;
      this.selMoved = false;
      this.draw();
    } else if (e.type === TouchType.Move) {
      // 滚动条拖动中：触点 y 直接映射视口 offset
      if (this.scrollbarDragging) {
        this.dragScrollbarTo(y);
        return;
      }
      if (this.selStartRow < 0) {
        return;
      }
      if (row !== this.selEndRow || col !== this.selEndCol) {
        if (row !== this.selStartRow || col !== this.selStartCol) {
          this.selMoved = true;
          }
        this.selEndRow = row;
        this.selEndCol = col;
        this.draw();
      }
    } else if (e.type === TouchType.Up || e.type === TouchType.Cancel) {
      if (this.scrollbarDragging) {
        this.scrollbarDragging = false;
        return;
      }
      if (this.selMoved && this.hasActiveSelection()) {
        this.copySelection();
      } else if (!this.selMoved) {
        // 纯单击：清除选区
        this.selStartRow = -1;
        this.selStartCol = -1;
        this.selEndRow = -1;
        this.selEndCol = -1;
        this.draw();
      }
      this.selMoved = false;
    }
  }

  strBytes(s: string): Uint8Array {
    return KeyEncoder.strBytes(s);
  }

  encodeKey(e: KeyEvent): Uint8Array {
    return KeyEncoder.encode(e, this.ctrlDown, this.shiftDown);
  }


  onKey(e: KeyEvent): void {
    if (e.type === KeyType.Down && this.hasActiveSelection()) {
      // 任意按键清除划选
      this.clearSelection();
    }
    if (e.keyCode === KeyCode.KEYCODE_CTRL_LEFT || e.keyCode === KeyCode.KEYCODE_CTRL_RIGHT) {
      this.ctrlDown = (e.type === KeyType.Down);
      this.lastCtrlTime = Date.now();
      return;
    }
    if (e.type === KeyType.Down && this.isTerminalActive() && this.activeTab.connected) {
      // Ctrl+F → 打开顶部搜索栏（搜索已打印日志）
      if (this.ctrlDown && e.keyCode === KeyCode.KEYCODE_F) {
        this.openSearchBar();
        return;
      }
      // Ctrl+V → 粘贴剪贴板到终端
      if (this.ctrlDown && e.keyCode === KeyCode.KEYCODE_V) {
        this.pasteToTerminal();
        return;
      }
      // 额外粘贴快捷键（设置-输入）：Ctrl+Alt+V / Shift+Insert
      if (this.pasteExtraShortcuts && this.ctrlDown && this.altDown
        && e.keyCode === KeyCode.KEYCODE_V) {
        this.pasteToTerminal();
        return;
      }
      if (this.pasteExtraShortcuts && this.shiftDown && e.keyCode === KeyCode.KEYCODE_INSERT) {
        this.pasteToTerminal();
        return;
      }
    }
    if (e.keyCode === KeyCode.KEYCODE_ALT_LEFT || e.keyCode === KeyCode.KEYCODE_ALT_RIGHT) {
      this.altDown = (e.type === KeyType.Down);
      this.lastAltTime = Date.now();
      return;
    }
    if (e.keyCode === KeyCode.KEYCODE_SHIFT_LEFT || e.keyCode === KeyCode.KEYCODE_SHIFT_RIGHT) {
      this.shiftDown = (e.type === KeyType.Down);
      this.lastShiftTime = Date.now();
      return;
    }
    // Shift+PageUp/PageDown 翻页、Shift+↑/↓ 按行 → 终端回看滚动（不发往 shell）。
    // 触摸板轴事件无方向信息（scrollStep 恒正）时的键盘回看通道
    if (e.type === KeyType.Down && this.shiftDown && this.isTerminalActive()
      && this.activeTab.connected && this.frame.scrollMax > 0) {
      if (e.keyCode === KeyCode.KEYCODE_PAGE_UP) {
        this.scrollToOffset(this.frame.viewOffset + this.frame.rows);
        return;
      }
      if (e.keyCode === KeyCode.KEYCODE_PAGE_DOWN) {
        this.scrollToOffset(this.frame.viewOffset - this.frame.rows);
        return;
      }
      if (e.keyCode === KeyCode.KEYCODE_DPAD_UP) {
        this.scrollToOffset(this.frame.viewOffset + 3);
        return;
      }
      if (e.keyCode === KeyCode.KEYCODE_DPAD_DOWN) {
        this.scrollToOffset(this.frame.viewOffset - 3);
        return;
      }
    }
    if (e.type !== KeyType.Down || !this.isTerminalActive() || !this.activeTab.connected) {
      return;
    }
    const bytes = this.encodeKey(e);
    if (bytes.length > 0) {
      this.sendTermBytes(bytes);
    }
  }

  onTerminalResize(): void {
    if (!this.isTerminalActive() || !this.activeTab.connected) {
      return;
    }
    // Canvas 尚未完成首次布局/字体测量（仍为声明默认值）：跳过本次。
    // 快速连接时 session-created 可能早于 Canvas onAreaChange/onReady，
    // 若此时按 canvasW=800 计算，cols 会偏小约一半，导致内容「到中间就换行」。
    if (this.canvasW === 800 && this.cellW === 9.6) {
      hilog.info(DOMAIN, 'quickcore', 'resize skip: canvas not ready cw=%{public}d cellW=%{public}f',
        Math.round(this.canvasW), this.cellW);
      return;
    }
    const cols = Math.max(20, Math.floor((this.canvasW - TERM_PAD_L * 2) / this.cellW));
    const rows = Math.max(8, Math.floor((this.canvasH - TERM_PAD_T) / this.cellH));
    hilog.info(DOMAIN, 'quickcore', 'resize cw=%{public}d ch=%{public}d cellW=%{public}f cellH=%{public}f cols=%{public}d rows=%{public}d last=%{public}d,%{public}d',
      Math.round(this.canvasW), Math.round(this.canvasH), this.cellW, this.cellH, cols, rows, this.lastSentCols, this.lastSentRows);
    // 尺寸与已发送值相同：跳过（折叠/展开各触发两次 onAreaChange，
    // 若仅靠 300ms 时间节流，真正的高度变化帧会被第一次抢跑吞掉）
    if (cols === this.lastSentCols && rows === this.lastSentRows) {
      return;
    }
    const now = Date.now();
    if (now - this.lastResize < 300) {
      // 节流窗口内：安排补发，保证最终尺寸一定同步到 PTY
      if (this.pendingResizeTimer >= 0) {
        clearTimeout(this.pendingResizeTimer);
      }
      this.pendingResizeTimer = setTimeout((): void => {
        this.pendingResizeTimer = -1;
        this.onTerminalResize();
      }, 320);
      return;
    }
    this.lastResize = now;
    this.lastSentCols = cols;
    this.lastSentRows = rows;
    testNapi.quickResize(this.activeTab.sessionId, cols, rows);
    // 同步前端模拟器网格尺寸：否则 VtTerminal 恒为初始 80x24，
    // 后端 PTY 已是 canvas 实际列数，超 80 列内容被模拟器在 80 列处
    // 硬换行，视觉上「只显示左半边、右侧空白」。
    if (this.activeTab.vt) {
      this.activeTab.vt.resize(cols, rows);
    }
  }

  // ── UI Builders：RDP 右侧工具条（可滑动显隐，承载断开/刷新/统计/静音等操作）──
  @Builder
  rdpSideBar() {
    Row() {
      // 把手：点击切换显隐；横向拖动跟手滑动（向左滑出、向右滑回）
      Column() {
        SymbolGlyph(this.rdpSideOpen ? $r('sys.symbol.chevron_right')
          : $r('sys.symbol.chevron_left'))
          .fontSize(14)
          .fontColor([T_TEXT_SECONDARY])
      }
      .width(18)
      // 固定 112：面板由内容撑高（远超 112），所以展开后把手上下会各空出
      // 一块 18 宽的区域，与面板拼成「凹」字形轮廓。这两块空窗由外层 Row
      // 的展开态底色补齐，见 rdpSideBar 末尾。
      .height(112)
      .justifyContent(FlexAlign.Center)
      // 展开时把手并入面板：底色对齐面板、描边转透明，与面板拼成一块完整表面。
      .backgroundColor(this.rdpSideOpen ? '#F01C1E24' : '#CC1C1E24')
      .borderRadius({ topLeft: RAD_XS, bottomLeft: RAD_XS })
      .border({ width: 1, color: this.rdpSideOpen ? Color.Transparent : T_BORDER_STRONG })
      // 阴影挂在把手自身而不是外层 Row：展开时工具条贴屏幕右缘，不需要浮起感；
      // 收起时只有把手露在屏幕边，轻阴影刚好勾出它的轮廓。
      .shadow(this.rdpSideOpen ? { radius: 0, color: '#00000000' }
        : { radius: 12, color: '#40000000' })
      .onClick((): void => {
        this.rdpSideOpen = !this.rdpSideOpen;
        if (this.rdpSideOpen) {
          this.refreshVncDisplayInfo();
        }
      })
      .gesture(PanGesture({ direction: PanDirection.Horizontal, fingers: 1, distance: 4 })
        .onActionStart((_e: GestureEvent): void => {
          this.rdpSideDragging = true;
          this.rdpSideDragDx = this.rdpSideOpen ? 0 : RDP_SIDE_W;
        })
        .onActionUpdate((e: GestureEvent): void => {
          const base: number = this.rdpSideOpen ? 0 : RDP_SIDE_W;
          let dx: number = base + e.offsetX;
          if (dx < 0) {
            dx = 0;
          }
          if (dx > RDP_SIDE_W) {
            dx = RDP_SIDE_W;
          }
          this.rdpSideDragDx = dx;
        })
        .onActionEnd((_e: GestureEvent): void => {
          // 拖动位移超过面板半宽即切换显隐，否则回弹到原状态
          this.rdpSideOpen = this.rdpSideDragDx <= RDP_SIDE_W / 2;
          this.rdpSideDragging = false;
          if (this.rdpSideOpen) {
            this.refreshVncDisplayInfo();
          }
        })
        .onActionCancel((): void => {
          this.rdpSideDragging = false;
        }))

      // 工具条面板：会话信息 + 全部操作
      Column({ space: SP_S }) {
        // 会话名 + 连接状态
        Column({ space: SP_XS }) {
          Text(this.rdpSession !== null ? this.rdpSession.displayName() : '远程桌面')
            .fontSize(FONT_XS)
            .fontColor(T_TEXT_PRIMARY)
            .fontWeight(FontWeight.Medium)
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')
          Row({ space: 5 }) {
            Text('')
              .width(6)
              .height(6)
              .borderRadius(3)
              .backgroundColor(this.rdpConnected ? '#3FB950' : '#E5A50A')
            Text(this.rdpStatus)
              .fontSize(FONT_XS)
              .fontColor(T_TEXT_MUTED)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .layoutWeight(1)
          }
          .width('100%')
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)

        Divider()
          .color(T_BORDER_STRONG)

        // 刷新画面（请求原生重发关键帧）
        Text('刷新画面')
          .fontSize(FONT_XS)
          .fontColor(T_TEXT_PRIMARY)
          .width('100%')
          .height(32)
          .textAlign(TextAlign.Center)
          .backgroundColor('#26FFFFFF')
          .borderRadius(RAD_XS)
          .border({ width: 1, color: T_BORDER_STRONG })
          .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
          .onClick((): void => {
            this.rdpToolbarRefresh();
          })

        // ── VNC 多显示器切换 ──────────────────────────────────────────
        // 服务端上报 ExtendedDesktopSize 时列出真实屏幕；否则退化为比例切分。
        if (this.isVncSession()) {
          Divider()
            .color(T_BORDER_STRONG)

          Text(this.vncDisplay.layoutReported
            ? ('显示器（' + this.vncDisplay.screens.length.toString() + ' 块）')
            : '显示器（未上报布局）')
            .fontSize(FONT_XS)
            .fontColor(T_TEXT_MUTED)
            .width('100%')
            .textAlign(TextAlign.Start)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })

          if (this.vncDisplay.layoutReported && this.vncDisplay.screens.length > 0) {
            ForEach(this.vncDisplay.screens, (s: VncScreenItem, index: number): void => {
              Text('屏幕 ' + (index + 1).toString() + ' · ' +
                s.width.toString() + 'x' + s.height.toString())
                .fontSize(FONT_XS)
                .fontColor(this.vncScreenSelected(s) ? Color.White : T_TEXT_PRIMARY)
                .width('100%')
                .height(32)
                .textAlign(TextAlign.Center)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .backgroundColor(this.vncScreenSelected(s) ? T_ACCENT : '#26FFFFFF')
                .borderRadius(RAD_XS)
                .border({ width: 1, color: T_BORDER_STRONG })
                .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
                .onClick((): void => {
                  this.selectVncRegion(s.x, s.y, s.width, s.height);
                })
            }, (s: VncScreenItem): string => 'vnc_screen_' + s.id.toString())

            Text('全部桌面')
              .fontSize(FONT_XS)
              .fontColor(this.vncIsFullDesktop() ? Color.White : T_TEXT_PRIMARY)
              .width('100%')
              .height(32)
              .textAlign(TextAlign.Center)
              .backgroundColor(this.vncIsFullDesktop() ? T_ACCENT : '#26FFFFFF')
              .borderRadius(RAD_XS)
              .border({ width: 1, color: T_BORDER_STRONG })
              .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
              .onClick((): void => {
                this.selectVncRatio('full');
              })
          } else {
            Text('全屏')
              .fontSize(FONT_XS)
              .fontColor(this.vncRatioSelected('full') ? Color.White : T_TEXT_PRIMARY)
              .width('100%')
              .height(32)
              .textAlign(TextAlign.Center)
              .backgroundColor(this.vncRatioSelected('full') ? T_ACCENT : '#26FFFFFF')
              .borderRadius(RAD_XS)
              .border({ width: 1, color: T_BORDER_STRONG })
              .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
              .onClick((): void => {
                this.selectVncRatio('full');
              })

            Row({ space: SP_S }) {
              Text('左半')
                .fontSize(FONT_XS)
                .fontColor(this.vncRatioSelected('left') ? Color.White : T_TEXT_PRIMARY)
                .layoutWeight(1)
                .height(32)
                .textAlign(TextAlign.Center)
                .backgroundColor(this.vncRatioSelected('left') ? T_ACCENT : '#26FFFFFF')
                .borderRadius(RAD_XS)
                .border({ width: 1, color: T_BORDER_STRONG })
                .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
                .onClick((): void => {
                  this.selectVncRatio('left');
                })
              Text('右半')
                .fontSize(FONT_XS)
                .fontColor(this.vncRatioSelected('right') ? Color.White : T_TEXT_PRIMARY)
                .layoutWeight(1)
                .height(32)
                .textAlign(TextAlign.Center)
                .backgroundColor(this.vncRatioSelected('right') ? T_ACCENT : '#26FFFFFF')
                .borderRadius(RAD_XS)
                .border({ width: 1, color: T_BORDER_STRONG })
                .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
                .onClick((): void => {
                  this.selectVncRatio('right');
                })
            }
            .width('100%')

            Row({ space: SP_S }) {
              Text('上半')
                .fontSize(FONT_XS)
                .fontColor(this.vncRatioSelected('top') ? Color.White : T_TEXT_PRIMARY)
                .layoutWeight(1)
                .height(32)
                .textAlign(TextAlign.Center)
                .backgroundColor(this.vncRatioSelected('top') ? T_ACCENT : '#26FFFFFF')
                .borderRadius(RAD_XS)
                .border({ width: 1, color: T_BORDER_STRONG })
                .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
                .onClick((): void => {
                  this.selectVncRatio('top');
                })
              Text('下半')
                .fontSize(FONT_XS)
                .fontColor(this.vncRatioSelected('bottom') ? Color.White : T_TEXT_PRIMARY)
                .layoutWeight(1)
                .height(32)
                .textAlign(TextAlign.Center)
                .backgroundColor(this.vncRatioSelected('bottom') ? T_ACCENT : '#26FFFFFF')
                .borderRadius(RAD_XS)
                .border({ width: 1, color: T_BORDER_STRONG })
                .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
                .onClick((): void => {
                  this.selectVncRatio('bottom');
                })
            }
            .width('100%')
          }
        }

        // 性能监视悬浮面板开关
        Text('性能监视')
          .fontSize(FONT_XS)
          .fontColor(this.rdpShowStats ? Color.White : T_TEXT_PRIMARY)
          .width('100%')
          .height(32)
          .textAlign(TextAlign.Center)
          .backgroundColor(this.rdpShowStats ? T_ACCENT : '#26FFFFFF')
          .borderRadius(RAD_XS)
          .border({ width: 1, color: T_BORDER_STRONG })
          .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
          .onClick((): void => {
            this.rdpToolbarStats();
          })

        // 静音 / 取消静音
        Text(this.rdpMuted ? '取消静音' : '静音')
          .fontSize(FONT_XS)
          .fontColor(this.rdpMuted ? Color.White : T_TEXT_PRIMARY)
          .width('100%')
          .height(32)
          .textAlign(TextAlign.Center)
          .backgroundColor(this.rdpMuted ? T_ACCENT : '#26FFFFFF')
          .borderRadius(RAD_XS)
          .border({ width: 1, color: T_BORDER_STRONG })
          .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
          .onClick((): void => {
            this.rdpToolbarMute();
          })

        // Ctrl+Alt+Del 组合键
        Text('Ctrl+Alt+Del')
          .fontSize(FONT_XS)
          .fontColor(T_TEXT_PRIMARY)
          .width('100%')
          .height(32)
          .textAlign(TextAlign.Center)
          .backgroundColor('#26FFFFFF')
          .borderRadius(RAD_XS)
          .border({ width: 1, color: T_BORDER_STRONG })
          .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
          .onClick((): void => {
            this.rdpToolbarCtrlAltDel();
          })

        // 断开连接
        Text('断开连接')
          .fontSize(FONT_XS)
          .fontColor(Color.White)
          .width('100%')
          .height(32)
          .textAlign(TextAlign.Center)
          .backgroundColor('#E5484D')
          .borderRadius(RAD_XS)
          .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
          .onClick((): void => {
            this.disconnectRdp();
          })
      }
      .width(RDP_SIDE_W)
      .padding(SP_S)
      .justifyContent(FlexAlign.Center)
      .backgroundColor('#F01C1E24')
      // 展开时与把手合并为同一表面：左侧圆角归零、描边整体转透明。
      // 留着左侧描边会在接缝处出现一条与面板等高的竖线；
      // 留着左侧圆角会在接缝处留下两个缺口；外侧描边就是那圈「淡淡黑边」。
      .borderRadius({ topLeft: this.rdpSideOpen ? 0 : RAD_XS,
        bottomLeft: this.rdpSideOpen ? 0 : RAD_XS })
      .border({ width: 1, color: this.rdpSideOpen ? Color.Transparent : T_BORDER_STRONG })
    }
    .translate({ x: this.rdpSideDragging ? this.rdpSideDragDx
      : (this.rdpSideOpen ? 0 : RDP_SIDE_W) })
    .animation(this.rdpSideDragging ? { duration: 0 } : { duration: DUR_PANEL, curve: CURVE_STD })
    // 展开时由 Row 自己补底色，把把手上下那两块 18 宽的空窗填成面板色，
    // 工具条才是一整块；收起时置空，只留把手那 18×112 露在屏幕边缘。
    .backgroundColor(this.rdpSideOpen ? '#F01C1E24' : '#00000000')
    .borderRadius({ topLeft: RAD_XS, bottomLeft: RAD_XS })
    // 注意：阴影不要再挂回 Row。Row 的高度由面板决定（远高于把手），
    // 阴影会沿整个 Row 轮廓铺设，在把手上下方的空窗位置画出暗色带。
  }

  // ── UI Builders：RDP 远程桌面画布（XComponent + GL 原生渲染 + 透明输入层）──
  @Builder
  rdpPanel() {
    Stack() {
      // 原生 GL 渲染画布：FreeRDP 解码帧经共享接收器直出 Surface，零 JS 拷贝
      XComponent({
        id: 'rdp_canvas',
        type: XComponentType.SURFACE,
        libraryname: 'quick',
        controller: this.rdpXc,
      })
        .width('100%')
        .height('100%')
        .onLoad((): void => {
          // 框架已注入 OH_NATIVE_XCOMPONENT_OBJ；注册绑定并初始化渲染器 + 绑定会话
          this.setupRdpSurface();
        })
        .onDestroy((): void => {
          this.releaseRdpRenderer();
        })
      // 输入接收层：触摸→左键、鼠标→移动/按键、键盘→键码、滚轮→轴事件
      Text('')
        .width('100%')
        .height('100%')
        .focusable(true)
        .defaultFocus(true)
        .id('rdp_area')
        .hitTestBehavior(HitTestMode.Block) // 明确独占命中，避免被上层兄弟节点抢占
        .onTouch((e: TouchEvent): void => {
          this.rdpTouch(e);
        })
        .onMouse((e: MouseEvent): void => {
          this.rdpMouse(e);
        })
        .onKeyPreIme((e: KeyEvent): boolean => {
          return this.rdpKey(e);
        })
        .onAxisEvent((e: AxisEvent): void => {
          this.rdpAxis(e);
        })
    }
    .width('100%')
    .layoutWeight(1)
    .backgroundColor('#000000')
    .onAreaChange((_o: Area, n: Area): void => {
      const w = n.width as number;
      const h = n.height as number;
      if (w > 0 && h > 0) {
        this.rdpOnViewResize(w, h);
      }
    })
  }

  // RDP 桌面全屏视图（连接即全屏覆盖系统栏 + 右侧可滑动隐藏的工具条）
  @Builder
  rdpPopupDialog() {
    Stack({ alignContent: Alignment.End }) {
      // 全屏桌面画面（沉浸式布局下覆盖状态栏区域）
      Column() {
        this.rdpPanel()
      }
      .width('100%')
      .height('100%')
      .backgroundColor('#000000')
      .onAreaChange((_o: Area, n: Area): void => {
        const w = n.width as number;
        const h = n.height as number;
        this.rdpOnViewResize(w, h);
        // 性能监视面板的可用区域（与画布同尺寸，用于钳制拖动范围）
        if (w > 0 && h > 0 && (w !== this.rdpHudW || h !== this.rdpHudH)) {
          this.rdpHudW = w;
          this.rdpHudH = h;
        }
      })

      // 性能监视悬浮面板：只占自身矩形，不做全屏拦截，不影响远端输入
      if (this.rdpShowStats && this.rdpHudW > 0 && this.rdpHudH > 0) {
        RdpDiagnosticsHud({
          stats: this.rdpStatsData,
          vncMode: this.isVncSession(),
          availableWidth: this.rdpHudW,
          availableHeight: this.rdpHudH,
          topInset: 0
        })
      }

      // 右侧工具条：把手 + 滑出面板（收起时面板滑出屏幕外，把手贴屏幕右缘）
      // 注意：这里绝不能加全屏透明拦截层——ArkUI 命中测试默认会阻塞兄弟节点，
      // 覆盖在输入层之上会让鼠标/触摸事件全部被吞掉，远端点击随即失效。
      // 「点击画面收起工具条」改在 rdpTouch / rdpMouse 的按下分支顺带处理。
      this.rdpSideBar()
    }
    .width('100%')
    .height('100%')
    .zIndex(999)
  }

  // RDP 证书预检确认弹窗（对齐主机密钥弹窗样式）
  // P2 起外壳统一走 DialogShell：原先自带蒙层 / panelBlur 副本 / 0.96 缩放进场，且点蒙层不可关。
  @Builder
  rdpCertDialog() {
    DialogShell({
      panelWidth: DIALOG_W_S,
      dialogOpacity: this.dialogOpacity,
      // 原实现蒙层无 onClick（必须显式点「拒绝 / 接受」），保持一致
      maskClosable: false,
      title: '',
      showClose: false,
      onClose: (): void => {
        this.rdpRespondCert(false);
      },
      content: (): void => {
        this.rdpCertBody();
      },
    })
  }

  @Builder
  rdpCertBody() {
    Column({ space: SP_L }) {
        Text('远程桌面证书验证')
          .fontSize(FONT_S)
          .fontWeight(FontWeight.Medium)
          .fontColor(COL_FG)
        Text(this.rdpProbe !== null ? (this.rdpProbe.host + ':' + this.rdpProbe.port) : '')
          .fontSize(FONT_XS)
          .fontColor(T_TEXT_SECONDARY)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        if (this.rdpProbe !== null && this.rdpProbe.riskFlags.length > 0) {
          Text('风险: ' + this.rdpProbe.riskFlags.join(' / '))
            .fontSize(FONT_XS)
            .fontColor('#E5A50A')
            .width('100%')
            .textAlign(TextAlign.Center)
            .maxLines(3)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        Text('SHA256 指纹\n' + (this.rdpProbe !== null ? this.rdpProbe.fingerprintSha256 : ''))
          .fontSize(FONT_XS)
          .fontColor(T_TEXT_MUTED)
          .maxLines(8)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
          .textAlign(TextAlign.Center)
        if (this.rdpProbe !== null && this.rdpProbe.subject.length > 0) {
          Text('证书主体: ' + this.rdpProbe.subject)
            .fontSize(FONT_XS)
            .fontColor(T_TEXT_MUTED)
            .width('100%')
            .textAlign(TextAlign.Center)
            .maxLines(3)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        Row({ space: SP_S }) {
          Button('拒绝')
            .layoutWeight(1)
            .height(34)
            .fontSize(FONT_XS)
            .backgroundColor(T_BTN_SECONDARY)
            .fontColor(COL_FG)
            .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
            .onClick((): void => {
              this.rdpRespondCert(false);
            })
          Button('接受')
            .layoutWeight(1)
            .height(34)
            .fontSize(FONT_XS)
            .backgroundColor(T_ACCENT)
            .fontColor(Color.White)
            .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
            .onClick((): void => {
              this.rdpRespondCert(true);
            })
        }
        .width('100%')
      }
    .width('100%')
    .padding(SP_XL)
    .alignItems(HorizontalAlign.Center)
  }

  // ── UI Builders：录制状态条 ─────────────────────────────────────────────
  // 有会话在录制时常驻于标签栏下方：当前会话显示已录时长与停止按钮，
  // 后台会话录制时也给出计数提示（否则切走标签后录制状态不可见）。
  @Builder
  recBar() {
    Row() {
      Circle({ width: 8, height: 8 })
        .fill(T_DANGER)
        .margin({ right: SP_S })
      Text(this.termRecording
        ? ('录制中 ' + this.recElapsed)
        : ('后台录制中 · ' + this.recordingTabIds().length + ' 个会话'))
        .fontSize(FONT_XS)
        .fontColor(T_TEXT_PRIMARY)
        .layoutWeight(1)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
      if (this.termRecording) {
        Text('停止')
          .fontSize(FONT_XS)
          .fontColor(T_DANGER)
          .padding({ left: SP_M, right: SP_M, top: 2, bottom: 2 })
          .borderRadius(RAD_XS)
          .border({ width: 1, color: T_DANGER })
          .onClick((): void => {
            // 走既有流程：停止后自动弹出系统保存选择器
            this.toggleRecording();
          })
      }
      Text('录制文件')
        .fontSize(FONT_XS)
        .fontColor(T_TEXT_SECONDARY)
        .padding({ left: SP_M, right: SP_M, top: 2, bottom: 2 })
        .margin({ left: SP_S })
        .borderRadius(RAD_XS)
        .border({ width: 1, color: T_BORDER_SUBTLE })
        .onClick((): void => {
          this.showRecManager = true;
        })
    }
    .width('100%')
    .height(26)
    .padding({ left: SP_M, right: SP_S })
    .backgroundColor(T_BG_ELEVATED)
    .borderRadius(RAD_XS)
    .margin({ bottom: 2 })
    .alignItems(VerticalAlign.Center)
  }

  // 刷新环境横幅（连接成功 / 切换标签 / 保存会话后调用）。
  // 改动点集中在这一处，横幅只认 @State，绕开嵌套属性的观察不确定性。
  private refreshEnvBanner(): void {
    const s = this.activeTab.session;
    this.activeEnvTag = s === null ? '' : s.envTag;
    this.activeEnvName = s === null ? this.activeTab.title : s.displayName();
  }

  // ── UI Builders：终端工作区（终端 + SFTP 双栏）──────────────────────────
  @Builder
  terminalPanel() {
    Column() {
      // 环境标记横幅（防手抖）：连上生产/预发机时在终端顶部压一条底色带，
      // 敲危险命令前先愣一下。未标记环境的会话不显示。
      if (this.activeEnvTag.length > 0) {
        Row() {
          Text(envLabel(this.activeEnvTag))
            .fontSize(FONT_XS)
            .fontWeight(FontWeight.Bold)
            .fontColor('#FFFFFF')
            .margin({ right: SP_S })
          Text(this.activeEnvName)
            .fontSize(FONT_XS)
            .fontColor('#E6FFFFFF')
            .layoutWeight(1)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Text('环境标记')
            .fontSize(FONT_XS)
            .fontColor('#B3FFFFFF')
        }
        .width('100%')
        .height(24)
        .padding({ left: SP_M, right: SP_M })
        .backgroundColor(envTint(this.activeEnvTag, 'AA'))
        .borderRadius(RAD_XS)
        .margin({ bottom: 2 })
        .alignItems(VerticalAlign.Center)
      }
      Stack() {
        Canvas(this.context)
          .width('100%')
          .height('100%')
          .onReady((): void => {
            this.applyTermPrefs();
          })
          .onAreaChange((_o: Area, n: Area): void => {
            this.canvasW = n.width as number;
            this.canvasH = n.height as number;
            hilog.info(DOMAIN, 'quickcore', 'canvas area w=%{public}d h=%{public}d collapsed=%{public}s',
              Math.round(this.canvasW), Math.round(this.canvasH), String(this.sftpCollapsed));
            this.draw();
            this.onTerminalResize();
          })
        // 透明键盘接收层 + 划选手势层
        Text('')
          .width('100%')
          .height('100%')
          .focusable(true)
          .defaultFocus(true)
          .id('terminal_area')
          .onTouch((e: TouchEvent): void => {
            this.termTouch(e);
          })
          .onMouse((e: MouseEvent): void => {
            // 鼠标右键 → 终端上下文菜单（复制选区/粘贴）
            if (e.button === MouseButton.Right && e.action === MouseAction.Press) {
              this.menuOpenedAt = Date.now();
              this.menuMode = 'term';
              this.setMenuPos(e.windowX, e.windowY);
              this.reloadAiSettings();
              this.showTermMenu = true;
              }
            // 鼠标中键粘贴（设置-输入：额外粘贴快捷键，X11 惯例）
            if (e.button === MouseButton.Middle && e.action === MouseAction.Press
              && this.pasteExtraShortcuts) {
              this.pasteToTerminal();
              }
          })
          .gesture(LongPressGesture({ duration: 400 })
            .onAction((g: GestureEvent): void => {
              // 滚动条拖动中不触发长按菜单（拖动时长按计时可能先到）
              if (this.scrollbarDragging) {
                return;
                }
              // 长按终端 → 上下文菜单（复制/粘贴）
              this.menuOpenedAt = Date.now();
              const p = this.gestureWindowPos(g);
              this.menuMode = 'term';
              this.setMenuPos(p[0], p[1]);
              this.reloadAiSettings();
              this.showTermMenu = true;
            }))
          .gesture(PanGesture({ fingers: 2, direction: PanDirection.Vertical, distance: 8 })
            .onActionStart((_e: GestureEvent): void => {
              this.scrollPanLast = 0;
            })
            .onActionUpdate((e: GestureEvent): void => {
              // 双指上滑 → 翻看历史；下滑 → 回到新输出
              this.scrollByPixel(-(e.offsetY - this.scrollPanLast));
              this.scrollPanLast = e.offsetY;
            }))
          .onKeyPreIme((e: KeyEvent): boolean => {
            this.onKey(e);
            return true;
          })
          .onAxisEvent((event: AxisEvent): void => {
            // 鼠标滚轮 / 触摸板轴事件 → 本地回看（对齐目录树 List 滚动手感）
            this.onTermAxisEvent(event);
          })
        // 顶部内联搜索栏（Ctrl+F 弹出）：搜索已打印日志，回车跳下一个
        if (this.showSearchBar) {
          Row({ space: SP_S }) {
            TextInput({ text: this.searchTerm, placeholder: '搜索已打印日志' })
              .id('term_search_input')
              .layoutWeight(1)
              .height(34)
              .fontSize(14)
              .fontColor(COL_FG)
              .backgroundColor(withAlpha(T_INPUT_BG, this.dialogOpacity))
              .placeholderColor(COL_FG_DIM)
              .defaultFocus(true)
              .onChange((v: string): void => {
                this.onSearchInput(v);
              })
              .onSubmit((_k: EnterKeyType, _e: SubmitEvent): void => {
                this.searchNext();
              })
              .onKeyEvent((e: KeyEvent): void => {
                if (e.type === KeyType.Down && e.keyCode === KeyCode.KEYCODE_ESCAPE) {
                  this.closeSearchBar();
                  }
              })
            Text(this.searchHitRows.length > 0
              ? (this.searchCur + 1) + '/' + this.searchHitRows.length
              : (this.searchTerm.length > 0 ? '0/0' : ''))
              .fontSize(13)
              .fontColor(COL_FG_DIM)
            Text('↑')
              .fontSize(16)
              .fontColor(COL_FG)
              .width(28)
              .height(28)
              .textAlign(TextAlign.Center)
              .borderRadius(4)
              .backgroundColor(withAlpha(T_BTN_NEUTRAL, this.dialogOpacity))
              .onClick((): void => {
                this.searchPrev();
              })
            Text('↓')
              .fontSize(16)
              .fontColor(COL_FG)
              .width(28)
              .height(28)
              .textAlign(TextAlign.Center)
              .borderRadius(4)
              .backgroundColor(withAlpha(T_BTN_NEUTRAL, this.dialogOpacity))
              .onClick((): void => {
                this.searchNext();
              })
            Text('×')
              .fontSize(16)
              .fontColor(COL_FG)
              .width(28)
              .height(28)
              .textAlign(TextAlign.Center)
              .borderRadius(4)
              .backgroundColor(withAlpha(T_BTN_NEUTRAL, this.dialogOpacity))
              .onClick((): void => {
                this.closeSearchBar();
              })
            }
          .width('100%')
          .padding({ left: SP_M, right: SP_M, top: SP_S, bottom: SP_S })
          .backgroundColor(withAlpha('#1e2026', this.dialogOpacity))
          .backdropBlur(24)
          .border({ width: { bottom: 1 }, color: COL_BORDER })
          .position({ x: 0, y: 0 })
          }
        // cd 目录补全弹窗（跟随终端光标位置）
        if (this.cdPopupOpen) {
          this.cdPopup()
          }
      }
      .width('100%')
      .layoutWeight(1)
    }
    .width('100%')
    // 文件模块折叠时终端画布向下扩展占满：内容保持顶部对齐，新日志继续向下滚动
    .height((this.sftpCollapsed ? 100 : this.terminalHeightPct) + '%')
    // 高度变化（折叠/展开/分隔条拖动收尾）平滑过渡
    .animation({ duration: DUR_PANEL, curve: CURVE_SCROLL })
    .backgroundColor(Color.Transparent) // 壁纸模式下透出蒙层与壁纸（画布自绘半透明背景）
    .border({ width: { bottom: 1 }, color: COL_BORDER })
  }

  @Builder
  pathToolbar() {
    Row() {
      Text('Files')
        .fontSize(FONT_S)
        .fontColor(this.fileTab === 0 ? Color.White : COL_FG_DIM)
        .padding({ left: SP_M, right: SP_M, top: 5, bottom: 5 })
        .borderRadius(RAD_XS)
        .backgroundColor(this.fileTab === 0 ? COL_ACCENT : Color.Transparent)
        .hoverEffect(HoverEffect.None)
        .onClick((): void => {
          this.fileTab = 0;
        })
      Text('收藏')
        .fontSize(FONT_S)
        .fontColor(this.fileTab === 1 ? Color.White : COL_FG_DIM)
        .padding({ left: SP_M, right: SP_M, top: 5, bottom: 5 })
        .borderRadius(RAD_XS)
        .backgroundColor(this.fileTab === 1 ? COL_ACCENT : Color.Transparent)
        .margin({ left: SP_S })
        .hoverEffect(HoverEffect.None)
        .onClick((): void => {
          this.fileTab = 1;
        })
      Text('Tunnels')
        .fontSize(FONT_S)
        .fontColor(this.fileTab === 2 ? Color.White : COL_FG_DIM)
        .padding({ left: SP_M, right: SP_M, top: 5, bottom: 5 })
        .borderRadius(RAD_XS)
        .backgroundColor(this.fileTab === 2 ? COL_ACCENT : Color.Transparent)
        .margin({ left: SP_S })
        .hoverEffect(HoverEffect.None)
        .onClick((): void => {
          this.fileTab = 2;
        })
      Text(this.sftpPath)
        .fontSize(FONT_XS)
        .fontColor(COL_FG)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .layoutWeight(1)
        .margin({ left: SP_M })
      SymbolGlyph($r('sys.symbol.plus_square_on_square'))
        .fontSize(15)
        .fontColor([COL_FG_DIM])
        .width(30)
        .hoverEffect(HoverEffect.None)
        .onClick((): void => {
          this.copySelected();
        })
      Text('📋')
        .fontSize(14)
        .fontColor(COL_FG_DIM)
        .width(30)
        .textAlign(TextAlign.Center)
        .hoverEffect(HoverEffect.None)
        .onClick((): void => {
          this.pasteAction();
        })
      Text('↑')
        .fontSize(15)
        .fontColor(COL_FG_DIM)
        .width(30)
        .textAlign(TextAlign.Center)
        .hoverEffect(HoverEffect.None)
        .onClick((): void => {
          this.sftpGoUp();
        })
      Button('上传')
        .height(28)
        .fontSize(FONT_XS)
        .backgroundColor(COL_ACCENT)
        .fontColor(Color.White)
        .margin({ left: 2 })
        .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
        .onClick((): void => {
          this.uploadAction();
        })
      Button('记录')
        .height(28)
        .fontSize(FONT_XS)
        .backgroundColor(T_BTN_SECONDARY)
        .fontColor(COL_FG)
        .border({ width: 1, color: COL_BORDER })
        .margin({ left: SP_XS })
        .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
        .onClick((): void => {
          this.openTransfers();
        })
      Button('刷新')
        .height(28)
        .fontSize(FONT_XS)
        .backgroundColor(T_BTN_SECONDARY)
        .fontColor(COL_FG)
        .border({ width: 1, color: COL_BORDER })
        .margin({ left: SP_XS })
        .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
        .onClick((): void => {
          this.sftpList();
        })
      // 文件模块向下折叠（对齐快速连接/运行状态的折叠交互）
      SymbolGlyph($r('sys.symbol.arrow_down_to_line'))
        .fontSize(15)
        .fontColor([COL_FG_DIM])
        .width(28)
        .height(28)
        .borderRadius(RAD_XS)
        .margin({ left: SP_XS })
        .hoverEffect(HoverEffect.None)
        .onClick((): void => {
          this.sftpCollapsed = true;
          hilog.info(DOMAIN, 'quickcore', 'sftp panel collapse clicked');
        })
    }
    .width('100%')
    .height(40)
    .padding({ left: SP_S, right: SP_S })
    .backgroundColor(Color.Transparent) // 壁纸模式下透出蒙层
    .alignItems(VerticalAlign.Center)
    .border({ width: { bottom: 1 }, color: COL_BORDER })
  }

  // full = true：供左侧功能栏「文件」页使用（吃满侧栏宽度，不带右分隔线）；
  // 中部 SFTP 区仍走固定宽度（宽度可拖动，见 sftpTreeWidth 与分隔条）
  @Builder
  treePanel(full: boolean) {
    Column() {
      Text('目录树')
        .fontSize(FONT_XS)
        .fontColor(COL_FG_DIM)
        .width('100%')
        .padding({ left: SP_M, top: SP_S, bottom: SP_S })
      if (this.sftpTreeNodes.length === 0) {
        Text(this.isTerminalActive() && this.activeTab.connected ? '加载中...' : '连接后自动加载')
          .fontSize(FONT_XS)
          .fontColor(COL_FG_DIM)
          .padding({ left: SP_M, top: SP_S })
      } else {
        List({ space: 0 }) {
          ForEach(this.sftpTreeNodes, (node: SftpTreeNode) => {
            ListItem() {
              Row() {
                Row().width(node.depth * 16)
                // 根目录 / 不显示折叠三角（对齐用户要求），有子目录时用原生 chevron
                if (node.path !== '/' && node.hasChildren) {
                  SymbolGlyph(node.expanded ? $r('sys.symbol.chevron_down') : $r('sys.symbol.chevron_right'))
                    .fontSize(11)
                    .fontColor([COL_ACCENT])
                    .width(14)
                } else {
                  Row().width(14)
                  }
                SymbolGlyph($r('sys.symbol.folder'))
                  .fontSize(12)
                  .fontColor(['#e2c08d'])
                  .margin({ left: 2, right: SP_S })
                Text(node.name)
                  .fontSize(FONT_XS)
                  .fontColor(node.path === this.sftpPath ? Color.White : COL_FG)
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .layoutWeight(1)
                }
              .width('100%')
              .height(28)
              .padding({ left: SP_S, right: SP_S })
              .borderRadius(RAD_XS)
              .backgroundColor(node.path === this.sftpPath
                ? '#4a90e233'
                : (this.hoveredTree === node.path ? COL_PANEL : Color.Transparent))
              .hoverEffect(HoverEffect.None)
              .onHover((isHover: boolean): void => {
                this.hoveredTree = isHover ? node.path : '';
              })
              .onClick((): void => {
                this.sftpTreeClick(node);
              })
              }
          }, (node: SftpTreeNode): string => node.path)
          }
        .layoutWeight(1)
        .width('100%')
        .scrollBar(BarState.Off)
      }
      Row() {
        Text(this.sftpPath)
          .fontSize(11)
          .fontColor(COL_FG_DIM)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)
      }
      .width('100%')
      .height(28)
      .padding({ left: SP_M, right: SP_M })
      .backgroundColor(Color.Transparent) // 壁纸模式下透出蒙层
      .border({ width: { top: 1 }, color: COL_BORDER })
      .alignItems(VerticalAlign.Center)
    }
    .width(full ? '100%' : this.sftpTreeWidth)
    .height('100%')
    .backgroundColor(Color.Transparent) // 壁纸模式下透出蒙层
    .border({ width: { right: full ? 0 : 1 }, color: COL_BORDER })
  }

  @Builder
  filePanel() {
    Column() {
      if (this.fileTab === 0) {
        if (this.uploading) {
          // 上传进度条：文件名 + 百分比 + 取消
          Row() {
            Text('⇪')
              .fontSize(14)
              .fontColor(COL_ACCENT)
              .width(26)
            Column() {
              Text(this.uploadName)
                .fontSize(FONT_XS)
                .fontColor(COL_FG)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .width('100%')
              Row() {
                Progress({ value: this.uploadTotal > 0 ? this.uploadDone : 0,
                  total: this.uploadTotal > 0 ? this.uploadTotal : 100,
                  type: ProgressType.Linear })
                  .width('100%')
                  .layoutWeight(1)
                  .color(COL_ACCENT)
                Text(this.uploadTotal > 0
                  ? Math.floor(this.uploadDone * 100 / this.uploadTotal) + '%'
                  : this.sftpFmtSize(this.uploadDone))
                  .fontSize(FONT_XS)
                  .fontColor(COL_FG_DIM)
                  .width(44)
                  .textAlign(TextAlign.End)
                  .margin({ left: SP_S })
                }
              .width('100%')
              .alignItems(VerticalAlign.Center)
              }
            .layoutWeight(1)
            .alignItems(HorizontalAlign.Start)
            Button('取消')
              .height(24)
              .fontSize(FONT_XS)
              .backgroundColor(Color.Transparent)
              .fontColor(COL_RED)
              .border({ width: 1, color: COL_BORDER })
              .margin({ left: SP_S })
              .onClick((): void => {
                this.cancelUpload();
              })
            }
          .width('100%')
          .height(44)
          .padding({ left: SP_S, right: SP_S })
          .backgroundColor(Color.Transparent) // 融入毛玻璃文件面板
          .border({ width: { bottom: 1 }, color: COL_BORDER })
          .alignItems(VerticalAlign.Center)
          }
        if (this.downloading) {
          // 下载进度条：文件名 + 百分比 + 取消
          Row() {
            Text('⇣')
              .fontSize(14)
              .fontColor(COL_GREEN)
              .width(26)
            Column() {
              Text(this.downloadName)
                .fontSize(FONT_XS)
                .fontColor(COL_FG)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .width('100%')
              Row() {
                Progress({ value: this.downloadTotal > 0 ? this.downloadDone : 0,
                  total: this.downloadTotal > 0 ? this.downloadTotal : 100,
                  type: ProgressType.Linear })
                  .width('100%')
                  .layoutWeight(1)
                  .color(COL_GREEN)
                Text(this.downloadTotal > 0
                  ? Math.floor(this.downloadDone * 100 / this.downloadTotal) + '%'
                  : this.sftpFmtSize(this.downloadDone))
                  .fontSize(FONT_XS)
                  .fontColor(COL_FG_DIM)
                  .width(44)
                  .textAlign(TextAlign.End)
                  .margin({ left: SP_S })
                }
              .width('100%')
              .alignItems(VerticalAlign.Center)
              }
            .layoutWeight(1)
            .alignItems(HorizontalAlign.Start)
            Button('取消')
              .height(24)
              .fontSize(FONT_XS)
              .backgroundColor(Color.Transparent)
              .fontColor(COL_RED)
              .border({ width: 1, color: COL_BORDER })
              .margin({ left: SP_S })
              .onClick((): void => {
                this.cancelDownload();
              })
            }
          .width('100%')
          .height(44)
          .padding({ left: SP_S, right: SP_S })
          .backgroundColor(Color.Transparent) // 融入毛玻璃文件面板
          .border({ width: { bottom: 1 }, color: COL_BORDER })
          .alignItems(VerticalAlign.Center)
          }
        Row() {
          Text(this.selectedNames.length === this.sftpEntries.length && this.sftpEntries.length > 0 ? '☑' : '☐')
            .fontSize(14)
            .fontColor(COL_ACCENT)
            .width(26)
            .hoverEffect(HoverEffect.None)
            .onClick((): void => {
              this.toggleSelectAll();
            })
          Text('名称')
            .fontSize(FONT_XS)
            .fontColor(COL_FG_DIM)
            .layoutWeight(1)
          Text('大小')
            .fontSize(FONT_XS)
            .fontColor(COL_FG_DIM)
            .width(70)
            .textAlign(TextAlign.End)
          Text('修改时间')
            .fontSize(FONT_XS)
            .fontColor(COL_FG_DIM)
            .width(130)
            .textAlign(TextAlign.End)
          }
        .width('100%')
        .height(32)
        .padding({ left: SP_M, right: SP_M })
        .backgroundColor(Color.Transparent) // 壁纸模式下透出蒙层
        .alignItems(VerticalAlign.Center)
        .border({ width: { bottom: 1 }, color: COL_BORDER })

        if (this.sftpEntries.length === 0 && !this.sftpLoading) {
          Column() {
            Text(this.isTerminalActive() && this.activeTab.connected ? '目录为空或加载失败' : '连接后自动加载文件')
              .fontSize(FONT_S)
              .fontColor(COL_FG_DIM)
            }
          .layoutWeight(1)
          .width('100%')
          .justifyContent(FlexAlign.Center)
        } else {
          List() {
            // 懒加载：只创建视口（含 cachedCount 缓冲）内的行。
            // 目录动辄上千条目，ForEach 会在一次渲染里把全部 ListItem 建出来。
            LazyForEach(this.sftpDs, (e: SftpEntry) => {
              ListItem() {
                Row() {
                  Text(this.isSelected(e.name) ? '☑' : '☐')
                    .fontSize(14)
                    .fontColor(COL_ACCENT)
                    .width(26)
                  SymbolGlyph(e.isDir ? $r('sys.symbol.folder') : $r('sys.symbol.doc_text'))
                    .fontSize(FONT_S)
                    .fontColor([this.entryIconColor(e)])
                    .margin({ right: SP_S })
                  Text(e.name)
                    .fontSize(FONT_S)
                    .fontColor(this.isSelected(e.name) || this.fileMenuEntry?.name === e.name
                      ? Color.White
                      : COL_FG)
                    .layoutWeight(1)
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                  Text(e.isDir ? '-' : this.sftpFmtSize(e.size))
                    .fontSize(FONT_XS)
                    .fontColor(COL_FG_DIM)
                    .width(70)
                    .textAlign(TextAlign.End)
                  Text(this.fmtFullTime(e.mtime))
                    .fontSize(FONT_XS)
                    .fontColor(COL_FG_DIM)
                    .width(130)
                    .textAlign(TextAlign.End)
                  }
                .width('100%')
                .height(34)
                .padding({ left: SP_M, right: SP_M })
                .backgroundColor(this.isSelected(e.name) || this.fileMenuEntry?.name === e.name
                  ? '#4a90e22e'
                  : (this.hoveredName === e.name ? COL_PANEL : Color.Transparent))
                .hoverEffect(HoverEffect.None)
                .onHover((isHover: boolean): void => {
                  this.hoveredName = isHover ? e.name : '';
                })
                .onClick((): void => {
                  // 单击选择 + 400ms 内再次点击同一行 = 双击（进入目录/下载文件）
                  this.entryTap(e);
                })
                .onMouse((e2: MouseEvent): void => {
                  // 鼠标右键 → 上下文菜单。兼容不同真机的事件序列差异（有的只在 Release
                  // 上报有效坐标），Press/Release 均处理；重复触发仅重设菜单位置，幂等无害
                  if (e2.button === MouseButton.Right &&
                    (e2.action === MouseAction.Press || e2.action === MouseAction.Release)) {
                    this.openFileMenu(e, e2.windowX, e2.windowY);
                    }
                })
                .gesture(LongPressGesture({ duration: 400 })
                  .onAction((g: GestureEvent): void => {
                    // 触屏长按 = 右键等价 → 上下文菜单（400ms，比默认 500ms 更灵敏）
                    const p = this.gestureWindowPos(g);
                    this.openFileMenu(e, p[0], p[1]);
                  }))
                }
              // 键值带上行内容：懒加载对「键不变」的条目会直接复用旧节点，
              // 只用文件名做键时，同名文件在不同目录间切换会显示上一个目录的大小/时间。
            }, (e: SftpEntry): string =>
              e.name + '|' + (e.isDir ? '1' : '0') + '|' + e.size.toString() + '|' + e.mtime.toString())
            }
          .layoutWeight(1)
          .width('100%')
          .scrollBar(BarState.Off)
          .cachedCount(SFTP_LIST_CACHED)
          }
      } else if (this.fileTab === 1) {
        // 收藏夹面板：点击跳转、右侧移除
        Column() {
          Row() {
            Text('收藏')
              .fontSize(FONT_S)
              .fontColor(COL_FG)
              .fontWeight(FontWeight.Medium)
              .layoutWeight(1)
          }
          .width('100%')
          .height(38)
          .padding({ left: SP_M, right: SP_M })
          .alignItems(VerticalAlign.Center)
          .border({ width: { bottom: 1 }, color: COL_BORDER })

          if (this.favorites.length === 0) {
            Column() {
              Text('暂无收藏')
                .fontSize(FONT_S)
                .fontColor(COL_FG_DIM)
              Text('在文件列表右键选择“添加到收藏夹”')
                .fontSize(FONT_XS)
                .fontColor(COL_FG_DIM)
                .margin({ top: SP_XS })
            }
            .layoutWeight(1)
            .width('100%')
            .justifyContent(FlexAlign.Center)
          } else {
            List() {
              ForEach(this.favorites, (p: string) => {
                ListItem() {
                  Row() {
                    SymbolGlyph($r('sys.symbol.folder'))
                      .fontSize(FONT_S)
                      .fontColor(['#e2c08d'])
                      .margin({ right: SP_S })
                    Text(p)
                      .fontSize(FONT_S)
                      .fontColor(COL_FG)
                      .layoutWeight(1)
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                    SymbolGlyph($r('sys.symbol.xmark'))
                      .fontSize(14)
                      .fontColor([COL_FG_DIM])
                      .width(26)
                      .height(26)
                      .onClick((): void => {
                        this.sftpRemoveFavorite(p);
                      })
                  }
                  .width('100%')
                  .height(34)
                  .padding({ left: SP_M, right: SP_S })
                  .onClick((): void => {
                    this.sftpOpenFavorite(p);
                  })
                }
              }, (p: string): string => p)
            }
            .layoutWeight(1)
            .width('100%')
            .scrollBar(BarState.Off)
          }
        }
        .layoutWeight(1)
        .width('100%')
      } else {
        // Tunnels 面板：隧道列表 + 添加/停止
        Column() {
          Row() {
            Text('隧道')
              .fontSize(FONT_S)
              .fontColor(COL_FG)
              .fontWeight(FontWeight.Medium)
              .layoutWeight(1)
            Button('添加')
              .height(26)
              .fontSize(FONT_XS)
              .backgroundColor(COL_ACCENT)
              .fontColor(Color.White)
              .onClick((): void => {
                this.openTunnelDialog();
              })
            Button('全部停止')
              .height(26)
              .fontSize(FONT_XS)
              .backgroundColor(Color.Transparent)
              .fontColor(COL_FG_DIM)
              .border({ width: 1, color: COL_BORDER })
              .margin({ left: SP_S })
              .onClick((): void => {
                this.stopAllTunnels();
              })
            }
          .width('100%')
          .height(38)
          .padding({ left: SP_M, right: SP_M })
          .alignItems(VerticalAlign.Center)
          .border({ width: { bottom: 1 }, color: COL_BORDER })

          if (this.tunnels.length === 0) {
            Column() {
              Text('暂无隧道')
                .fontSize(FONT_S)
                .fontColor(COL_FG_DIM)
              Text('添加本地(-L)/远程(-R)/动态(-D)端口转发')
                .fontSize(FONT_XS)
                .fontColor(COL_FG_DIM)
                .margin({ top: SP_XS })
              }
            .layoutWeight(1)
            .width('100%')
            .justifyContent(FlexAlign.Center)
          } else {
            List() {
              ForEach(this.tunnels, (tun: TunnelInfo) => {
                ListItem() {
                  this.tunnelRow(tun)
                  }
              }, (tun: TunnelInfo): string => tun.key)
              }
            .layoutWeight(1)
            .width('100%')
            .scrollBar(BarState.Off)
          }
        }
        .layoutWeight(1)
        .width('100%')
      }
    }
    .layoutWeight(1)
    .height('100%')
    .backgroundColor(Color.Transparent) // 壁纸模式下透出蒙层
    .onMouse((e2: MouseEvent): void => {
      // 文件栏空白处右键 → 目录级菜单（条目自身的右键已先设置 fileMenuEntry，此处跳过）
      // 兼容只上报 Click 的真机：Press/Click 任一动作均处理
      if (this.fileTab !== 0 || this.fileMenuEntry !== null) {
        return;
      }
      if (e2.button === MouseButton.Right &&
        (e2.action === MouseAction.Press || e2.action === MouseAction.Release)) {
        this.openBlankMenu(e2.windowX, e2.windowY);
      }
    })
    .gesture(LongPressGesture({ duration: 400 })
      .onAction((g: GestureEvent): void => {
        // 文件栏空白处长按 = 右键等价（条目手势优先，不会误触）
        if (this.fileTab === 0 && this.fileMenuEntry === null) {
          const p = this.gestureWindowPos(g);
          this.openBlankMenu(p[0], p[1]);
          }
      }))
  }

  // 隧道类型徽标配色
  private tunnelKindColor(kind: string): string {
    if (kind === 'R') {
      return COL_GREEN;
    }
    if (kind === 'D') {
      return '#b07ce8';
    }
    return COL_ACCENT;
  }

  private tunnelStateColor(state: string): string {
    if (state === 'listening') {
      return COL_GREEN;
    }
    if (state === 'error') {
      return COL_RED;
    }
    return COL_FG_DIM;
  }

  private tunnelStateText(state: string): string {
    if (state === 'listening') {
      return '运行中';
    }
    if (state === 'error') {
      return '错误';
    }
    if (state === 'closed') {
      return '已关闭';
    }
    return '启动中';
  }

  // 单条隧道行
  @Builder
  tunnelRow(tun: TunnelInfo) {
    Column() {
      Row() {
        Text(tun.kind)
          .fontSize(FONT_XS)
          .fontColor(Color.White)
          .fontWeight(FontWeight.Medium)
          .padding({ left: SP_S, right: SP_S, top: 2, bottom: 2 })
          .borderRadius(4)
          .backgroundColor(this.tunnelKindColor(tun.kind))
        Text(tun.name.length > 0 ? tun.name : `${tun.listen}:${tun.actualPort > 0 ? tun.actualPort : tun.listenPort}`)
          .fontSize(FONT_S)
          .fontColor(COL_FG)
          .margin({ left: SP_S })
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)
        Text(this.tunnelStateText(tun.state))
          .fontSize(FONT_XS)
          .fontColor(this.tunnelStateColor(tun.state))
        }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      Row() {
        Text(`${tun.listen}:${tun.actualPort > 0 ? tun.actualPort : tun.listenPort} → ${tun.target}:${tun.targetPort}`)
          .fontSize(FONT_XS)
          .fontColor(COL_FG_DIM)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
      .width('100%')
      .margin({ top: 2, left: 26 })

      if (tun.msg.length > 0) {
        Text(tun.msg)
          .fontSize(FONT_XS)
          .fontColor(COL_RED)
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .margin({ top: 2, left: 26 })
      }
    }
    .width('100%')
    .padding({ left: SP_M, right: SP_M, top: 7, bottom: 7 })
    .alignItems(HorizontalAlign.Start)
    .border({ width: { bottom: 1 }, color: COL_BORDER })
  }

  @Builder
  mainArea() {
    Stack({ alignContent: Alignment.BottomEnd }) {
      Column() {
      if (this.showTerminal) {
        this.terminalPanel()
        // 终端与 SFTP 区之间的水平可拖分隔条（上下箭头光标）；文件模块折叠时隐藏
        if (!this.sftpCollapsed) {
        Row()
          .width('100%')
          .height(6)
          .hoverEffect(HoverEffect.None)
          .backgroundColor(this.termVDragHover ? '#4a90e255' : Color.Transparent)
          .onHover((isHover: boolean): void => {
            this.termVDragHover = isHover;
            if (isHover) {
              cursorControl.setCursor(pointer.PointerStyle.RESIZE_UP_DOWN);
            } else {
              cursorControl.restoreDefault();
              }
          })
          .gesture(PanGesture({ direction: PanDirection.Vertical, distance: 4 })
            .onActionStart((_e: GestureEvent): void => {
              this.termHStart = this.terminalHeightPct;
              cursorControl.setCursor(pointer.PointerStyle.RESIZE_UP_DOWN);
            })
            .onActionUpdate((e: GestureEvent): void => {
              if (this.mainAreaH <= 0) {
                return;
                }
              const pct = this.termHStart + e.offsetY / this.mainAreaH * 100;
              this.terminalHeightPct = Math.min(75, Math.max(15, pct));
            })
            .onActionEnd((_e: GestureEvent): void => {
              cursorControl.restoreDefault();
            })
            .onActionCancel((): void => {
              cursorControl.restoreDefault();
            }))
          }
      }
      if (!this.sftpCollapsed) {
        Column() {
          this.pathToolbar()
          Row() {
          this.treePanel(false)
          // 可拖动分隔条：横向拖动调整目录树宽度
          Row()
            .width(6)
            .height('100%')
            .hoverEffect(HoverEffect.None)
            .backgroundColor(this.treeDragHover ? '#4a90e255' : Color.Transparent)
            .onHover((isHover: boolean): void => {
              this.treeDragHover = isHover;
              // 鼠标悬停显示 Windows 风格左右箭头拖动光标
              if (isHover) {
                cursorControl.setCursor(pointer.PointerStyle.RESIZE_LEFT_RIGHT);
              } else {
                cursorControl.restoreDefault();
                }
            })
            .gesture(PanGesture({ direction: PanDirection.Horizontal, distance: 4 })
              .onActionStart((_e: GestureEvent): void => {
                this.treeWidthStart = this.sftpTreeWidth;
                cursorControl.setCursor(pointer.PointerStyle.RESIZE_LEFT_RIGHT);
              })
              .onActionUpdate((e: GestureEvent): void => {
                this.sftpTreeWidth = Math.min(420, Math.max(160, this.treeWidthStart + e.offsetX));
              })
              .onActionEnd((_e: GestureEvent): void => {
                cursorControl.restoreDefault();
              })
              .onActionCancel((): void => {
                cursorControl.restoreDefault();
              }))
          this.filePanel()
          }
        .width('100%')
        .layoutWeight(1)
          }
        .layoutWeight(1)
        .width('100%')
        // 显隐转场：向下滑出 / 从下方滑入
        .transition(TransitionEffect.translate({ y: 420 })
          .combine(TransitionEffect.OPACITY)
          .animation({ duration: DUR_PANEL, curve: CURVE_SCROLL }))
      }
      }
      .width('100%')
      .height('100%')
      // 文件模块折叠：命令行右下角悬浮恢复图标（Stack 层 BottomEnd 对齐）
      Row() {
        SymbolGlyph($r('sys.symbol.arrow_up_to_line'))
          .fontSize(16)
          .fontColor([T_TEXT_SECONDARY])
      }
      .width(36)
      .height(36)
      .borderRadius(RAD_XS)
      .backgroundColor('#66000000')
      .margin(SP_M)
      .justifyContent(FlexAlign.Center)
      .alignItems(VerticalAlign.Center)
      .visibility(this.sftpCollapsed ? Visibility.Visible : Visibility.None)
      // 出现/消失淡入淡出
      .transition(TransitionEffect.OPACITY
        .animation({ duration: DUR_BASE, curve: CURVE_STD }))
      .onClick((): void => {
        this.sftpCollapsed = false;
      })
    }
    .layoutWeight(1)
    .height('100%')
    .backgroundColor(Color.Transparent) // 壁纸模式下透出蒙层与壁纸
    .onAreaChange((_o: Area, n: Area): void => {
      // 记录主区高度（vp），用于水平分隔条拖动的百分比换算
      this.mainAreaH = n.height as number;
    })
  }

  // 状态行已删除（合并进标签栏状态灯：连接=绿 / 断开=黄），腾出高度给命令行区域

  // ── 导出/导入连接（JSON 文件，随会话持久化字段全量携带）────────────────
  exportSessions(): void {
    if (this.sessions.length === 0) {
      this.getUIContext().getPromptAction().showToast({ message: '没有可导出的会话' });
      return;
    }
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    const savePicker = new picker.DocumentViewPicker(ctx);
    const opts = new picker.DocumentSaveOptions();
    opts.newFileNames = ['quickterm_sessions.json'];
    savePicker.save(opts).then((uris: Array<string>): void => {
      if (uris.length === 0) {
        return; // 用户取消
      }
      const payload = JSON.stringify({
        version: 1,
        exportedAt: new Date().toISOString(),
        extraGroups: this.extraGroups,
        sessions: this.sessions,
      });
      const file = fs.openSync(uris[0], fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
      fs.writeSync(file.fd, payload);
      fs.closeSync(file.fd);
      this.getUIContext().getPromptAction().showToast({ message: '已导出 ' + this.sessions.length + ' 个会话' });
    }).catch((_e: BusinessError): void => {
      this.getUIContext().getPromptAction().showToast({ message: '导出失败' });
    });
  }

  importSessions(): void {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    const pk = new picker.DocumentViewPicker(ctx);
    const opts = new picker.DocumentSelectOptions();
    opts.fileSuffixFilters = ['.json'];
    pk.select(opts).then((uris: Array<string>): void => {
      if (uris.length === 0) {
        return; // 用户取消
      }
      const file = fs.openSync(uris[0], fs.OpenMode.READ_ONLY);
      const stat = fs.statSync(file.fd);
      const buf = new ArrayBuffer(stat.size);
      fs.readSync(file.fd, buf);
      fs.closeSync(file.fd);
      const text = this.decoder.decodeToString(new Uint8Array(buf));
      let parsed: Record<string, Object>;
      try {
        parsed = JSON.parse(text) as Record<string, Object>;
      } catch (e) {
        this.getUIContext().getPromptAction().showToast({ message: '文件不是有效的 JSON' });
        return;
      }
      // 兼容两种格式：{sessions:[...]} 或纯数组
      const rawList = Array.isArray(parsed)
        ? parsed as object[]
        : parsed['sessions'] as object[];
      if (!Array.isArray(rawList)) {
        this.getUIContext().getPromptAction().showToast({ message: '文件中没有会话数据' });
        return;
      }
      const incoming: Session[] = [];
      for (const item of rawList) {
        incoming.push(Session.fromObject(item as Record<string, Object>));
      }
      if (incoming.length === 0) {
        this.getUIContext().getPromptAction().showToast({ message: '文件中没有会话数据' });
        return;
      }
      // 合并：同 id 覆盖、新 id 追加；空分组（extraGroups）一并合并
      const merged = this.sessions.slice();
      let added = 0;
      let updated = 0;
      for (const s of incoming) {
        const idx = merged.findIndex((x: Session): boolean => x.id === s.id);
        if (idx >= 0) {
          merged[idx] = s;
          updated++;
        } else {
          merged.push(s);
          added++;
          }
        if (s.group !== '' && !this.extraGroups.includes(s.group)
          && !merged.some((x: Session): boolean => x.group === s.group)) {
          this.extraGroups.push(s.group);
          }
      }
      this.sessions = merged;
      // 导入会整对象覆盖同 id 会话，已打开标签页要跟着换到新实例
      this.syncTabsSession();
      this.saveAll();
      this.getUIContext().getPromptAction().showToast({ message: '导入完成：新增 ' + added + '，更新 ' + updated });
    }).catch((_e: BusinessError): void => {
      this.getUIContext().getPromptAction().showToast({ message: '导入失败' });
    });
  }


  // 右栏：运行状态监控（220px；折叠后完全隐藏，恢复入口在标签栏齿轮右侧）
  @Builder
  monitorRail() {
    if (!this.monitorCollapsed) {
      Row() {
        // 左缘拖拽手柄（与左侧快速连接栏分隔条同款交互）
        Row()
          .width(6)
          .height('100%')
          .hoverEffect(HoverEffect.None)
          .backgroundColor(this.monitorDragHover ? '#4a90e255' : Color.Transparent)
          .onHover((isHover: boolean): void => {
            this.monitorDragHover = isHover;
            if (isHover) {
              cursorControl.setCursor(pointer.PointerStyle.RESIZE_LEFT_RIGHT);
            } else {
              cursorControl.restoreDefault();
              }
          })
          .gesture(PanGesture({ direction: PanDirection.Horizontal, distance: 4 })
            .onActionStart((_e: GestureEvent): void => {
              this.monitorWidthStart = this.monitorWidth;
              cursorControl.setCursor(pointer.PointerStyle.RESIZE_LEFT_RIGHT);
            })
            .onActionUpdate((e: GestureEvent): void => {
              // 右栏向左拖 = 变宽
              this.monitorWidth = Math.min(480, Math.max(180, this.monitorWidthStart - e.offsetX));
            })
            .onActionEnd((_e: GestureEvent): void => {
              cursorControl.restoreDefault();
            })
            .onActionCancel((): void => {
              cursorControl.restoreDefault();
            }))
        Column() {
          MonitorPanel({
            tab: this.activeTab,
            showAccel: this.accelCardsVisible(),
            showDocker: this.dockerSectionVisible(),
            // 右栏看板上点进程行 → 弹操作菜单（终止 / 降优先级 / 查端口）。
            // 这里原先漏传回调，所以点了没反应（弹窗那条路径有，右栏这条没有）。
            onProcTap: (p: ProcRow): void => {
              this.openProcAction(p);
            },
            onCollapse: (): void => {
              this.monitorCollapsed = true;
            },
            onSysInfo: (): void => {
              this.openSysInfo();
            },
            onAbout: (): void => {
              this.showAbout = true;
            },
            onDocker: (): void => {
              this.openDocker();
            },
          })
          }
        .layoutWeight(1)
        .height('100%')
        .padding(2)
      }
      .width(this.monitorWidth)
      .height('100%')
      // 显隐转场：向右滑出 / 从右滑入
      .transition(TransitionEffect.translate({ x: this.monitorWidth })
        .combine(TransitionEffect.OPACITY)
        .animation({ duration: DUR_PANEL, curve: CURVE_SCROLL }))
    }
  }

  // ── 左侧功能栏（Activity Bar）切换 ────────────────────────────────────────
  // 点其它功能 = 切页并确保侧栏展开（折叠态下点图标视为「我要看这页」）；
  // 再点当前功能 = 折叠侧栏（对齐 VS Code 活动栏的点按语义）。
  selectActivity(key: string): void {
    // 进入 AI 页前重读一次配置：设置面板可能刚改过服务商 / 模型 / Key
    if (key === ACT_AI) {
      this.reloadAiSettings();
      this.aiModelLabel = AiClient.describeTarget(this.aiSettings);
    }
    if (this.activityTab === key && !this.sidebarCollapsed) {
      this.sidebarCollapsed = true;
    } else {
      this.activityTab = key;
      this.sidebarCollapsed = false;
    }
    // 进入容器页时按需取一次数：容器监控默认关闭、不轮询，这一页不能因此空着。
    // 折叠态下点它只是收起侧栏（上面刚把 sidebarCollapsed 置 true），不需要取数。
    if (key === ACT_DOCKER && !this.sidebarCollapsed && !this.containerMonitorEnabled) {
      this.probeDockerOnce();
    }
    // 与三栏折叠状态同一条持久化路径（重启后回到上次停留的功能页）
    this.saveTermPrefs();
  }

  // 文件/目录右键菜单（下载/查看/编辑/重命名/复制路径/删除 + 新建/刷新）
  @Builder
  MenuRow(label: string, color: ResourceColor, action: () => void) {
    Row() {
      Text(label)
        .fontSize(FONT_S)
        .fontColor(color)
        .width('100%')
        .height(34)
        .padding({ left: SP_M })
        .borderRadius(RAD_XS)
        .onClick(() => {
          this.blankMenuOpen = false;
          action();
        })
    }
  }

  // 传输记录单行（名称/状态/大小/时间/保存位置）

  // 高亮规则卡片：名称 + 色点 | 正则 | 开关 | （自定义）删除
  @Builder
  hlRuleCard(r: HighlightRule) {
    Row() {
      Circle({ width: 8, height: 8 })
        .fill(r.color)
        .margin({ right: SP_S })
      Column() {
        Row({ space: SP_S }) {
          Text(r.name)
            .fontSize(FONT_XS)
            .fontColor(COL_FG)
          if (r.ignoreCase) {
            Text('忽略大小写')
              .fontSize(FONT_XS)
              .fontColor(COL_FG_DIM)
            }
          }
        .alignItems(VerticalAlign.Center)
        Text(r.pattern)
          .fontSize(FONT_XS)
          .fontColor(COL_FG_DIM)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
          .margin({ top: 2 })
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
      .onClick((): void => {
        // 点击卡片：编辑该规则（预设也可改色/正则）
        this.hlEditId = r.id;
        this.hlName = r.name;
        this.hlPattern = r.pattern;
        this.hlColor = r.color;
        this.hlIgnoreCase = r.ignoreCase;
        this.showHlDialog = true;
      })
      Toggle({ type: ToggleType.Switch, isOn: r.enabled })
        .selectedColor(COL_ACCENT)
        .onChange((isOn: boolean): void => {
          this.highlightRules = this.highlightRules.map((x: HighlightRule): HighlightRule =>
            x.id === r.id ? { id: x.id, name: x.name, pattern: x.pattern, color: x.color,
              ignoreCase: x.ignoreCase, enabled: isOn, builtin: x.builtin } : x);
          this.saveHighlightRules();
        })
      if (!r.builtin) {
        Text('✕')
          .fontSize(13)
          .fontColor(COL_FG_DIM)
          .width(24)
          .height(28)
          .textAlign(TextAlign.Center)
          .onClick((): void => {
            this.highlightRules = this.highlightRules.filter((x: HighlightRule): boolean => x.id !== r.id);
            this.saveHighlightRules();
          })
      }
    }
    .width('100%')
    .padding({ top: SP_M, bottom: SP_M, left: SP_M, right: SP_S })
    .borderRadius(RAD_XS)
    .backgroundColor('#26FFFFFF')
    .alignItems(VerticalAlign.Center)
  }

  // 确定保存高亮规则（新增或更新）
  saveHlDialog(): void {
    if (this.hlPattern.trim().length === 0) {
      this.getUIContext().getPromptAction().showToast({ message: '请输入正则表达式' });
      return;
    }
    try {
      // 校验正则合法性
      new RegExp(this.hlPattern, this.hlIgnoreCase ? 'i' : '');
    } catch (e) {
      this.getUIContext().getPromptAction().showToast({ message: '正则表达式无效' });
      return;
    }
    const name = this.hlName.trim().length > 0 ? this.hlName.trim() : this.hlPattern;
    if (this.hlEditId.length > 0) {
      this.highlightRules = this.highlightRules.map((x: HighlightRule): HighlightRule =>
        x.id === this.hlEditId ? { id: x.id, name: name, pattern: this.hlPattern,
          color: this.hlColor, ignoreCase: this.hlIgnoreCase, enabled: true, builtin: x.builtin } : x);
    } else {
      this.highlightRules = this.highlightRules.concat({ id: 'hl-' + Date.now().toString(),
        name: name, pattern: this.hlPattern, color: this.hlColor,
        ignoreCase: this.hlIgnoreCase, enabled: true, builtin: false });
    }
    this.showHlDialog = false;
    this.saveHighlightRules();
  }

  // 批量执行弹窗：服务器列表（预计算 displayName 的纯数据快照）
  private batchServers(): BatchServerItem[] {
    const list: BatchServerItem[] = [];
    for (const s of this.sessions) {
      list.push({
        id: s.id,
        name: s.displayName(),
        online: s.online,
        group: this.groupDisplayName(s.group),
      });
    }
    return list;
  }

  // ── 资产大盘：数据聚合 ───────────────────────────────────────────────────
  // 打开大盘时调用：重算区间快照 + 扫一次录像目录。录像条数只能靠文件系统
  // 得到（内核不维护跨进程的历史记录），所以缓存 mtime 列表，切区间时只做
  // 本地过滤，避免每次点击筛选器都重扫一遍沙箱目录。
  private assetRefresh(): void {
    this.assetStats = AssetStats.snapshot(this.assetRange);
    this.assetRecFiles = this.scanRecordingTimes();
  }

  // 切换区间：复用已扫到的录像时间列表，只重算登录 / 命令计数
  private assetSwitchRange(key: string): void {
    this.assetRange = key;
    this.assetStats = AssetStats.snapshot(key);
  }

  // 递归收集录制目录下所有文件的 mtime（ms）
  private scanRecordingTimes(): number[] {
    const out: number[] = [];
    this.collectRecTimes(this.recordingDir(), out, 0);
    return out;
  }

  private collectRecTimes(dir: string, out: number[], depth: number): void {
    if (depth > 4) {
      // 层级意外变深（如模板里带了多级子目录）时兜底，别把 UI 线程拖住
      return;
    }
    let names: string[] = [];
    try {
      names = fs.listFileSync(dir);
    } catch (e) {
      // 目录不存在＝从未录制过，属正常情况
      return;
    }
    for (const n of names) {
      const p = dir + '/' + n;
      try {
        const st = fs.statSync(p);
        if (st.isDirectory()) {
          this.collectRecTimes(p, out, depth + 1);
        } else {
          // statSync().mtime 单位是秒，统一换算成毫秒与事件时间戳对齐
          out.push(st.mtime * 1000);
        }
      } catch (e) {
        // 单条目读不到就跳过，不影响整体统计
      }
    }
  }

  // 当天 0 点往前推 daysAgo 天的毫秒时间戳（区间起点）
  private dayStartMs(daysAgo: number): number {
    const d = new Date();
    d.setHours(0, 0, 0, 0);
    return d.getTime() - daysAgo * 86400000;
  }

  // 当前区间内的录像条数
  private assetRecCount(): number {
    if (this.assetRange === RANGE_SESSION) {
      // 本次运行：取上次启动之后落盘的文件
      let n = 0;
      for (const t of this.assetRecFiles) {
        if (t >= this.assetLaunchTs) {
          n++;
        }
      }
      return n;
    }
    const days = rangeToDays(this.assetRange);
    if (days === 0) {
      return this.assetRecFiles.length;
    }
    // 与统计口径一致：「最近 N 天」含今天，起点为 (N-1) 天前的 0 点
    const since = this.dayStartMs(days - 1);
    let n = 0;
    for (const t of this.assetRecFiles) {
      if (t >= since) {
        n++;
      }
    }
    return n;
  }

  // 在线会话数：当前真正处于连接态的标签（不是资产的"最近一次连接成功"标记）
  private assetOnlineCount(): number {
    let n = 0;
    for (const t of this.tabs) {
      if (t.connected) {
        n++;
      }
    }
    return n;
  }

  // 资产协议分布（环形图）。段数太多会把环切碎，故超出 5 种后合并为「其他」
  private assetProtoDist(): DistItem[] {
    const order: string[] = [];
    const counts: Map<string, number> = new Map();
    for (const s of this.sessions) {
      const p = s.proto === '' ? '其他' : s.proto.toLowerCase();
      if (!counts.has(p)) {
        order.push(p);
        counts.set(p, 0);
      }
      counts.set(p, (counts.get(p) ?? 0) + 1);
    }
    // 按数量降序，保证环形图的颜色顺序稳定
    order.sort((a: string, b: string): number => (counts.get(b) ?? 0) - (counts.get(a) ?? 0));
    const out: DistItem[] = [];
    let otherSum = 0;
    for (let i = 0; i < order.length; i++) {
      const v = counts.get(order[i]) ?? 0;
      if (i < 5) {
        out.push({ name: protoLabel(order[i]), value: v, color: protoColor(order[i]) });
      } else {
        otherSum += v;
      }
    }
    if (otherSum > 0) {
      out.push({ name: '其他', value: otherSum, color: '#9E9E9E' });
    }
    return out;
  }

  // 资产健康状态（横向条形）。按资产的"最近一次连接结果"分三档：
  //   可用   = 上次连接成功（online === 1）
  //   不可用 = 上次连接失败（online === 0）
  //   未知   = 从未探测过（online === -1）
  private assetHealthBars(): BarItem[] {
    let ok = 0;
    let bad = 0;
    let unknown = 0;
    for (const s of this.sessions) {
      if (s.online === 1) {
        ok++;
      } else if (s.online === 0) {
        bad++;
      } else {
        unknown++;
      }
    }
    const out: BarItem[] = [];
    out.push({ name: '可用', value: ok, color: '#00B96B' });
    out.push({ name: '不可用', value: bad, color: '#FF4D4F' });
    out.push({ name: '未知', value: unknown, color: '#FAAD14' });
    return out;
  }

  // 活跃度热力图：固定 30 周窗口（展示几列由大盘按宽度决定）
  private assetHeat(): number[] {
    return AssetStats.heatmap();
  }

  // 资产大盘「分享」：大盘已经把面板截成一张圆角位图，这里负责编码、落盘、
  // 调起系统分享面板。
  // 落盘放 cacheDir 而不是 filesDir：分享图是一次性产物，用完即弃，
  // 没必要占用户可观的数据空间。
  private shareAssetImage(pm: image.PixelMap): void {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    const path = ctx.cacheDir + '/assets_' + Date.now().toString() + '.png';
    try {
      const file = fs.openSync(path, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
      // 必须 PNG：JPEG 没有 alpha 通道，圆角会被编码器填成黑角
      image.createImagePacker().packToFile(pm, file.fd, { format: 'image/png', quality: 100 })
        .then((): void => {
          fs.closeSync(file);
          pm.release();
          this.openSharePanel(ctx, path);
        })
        .catch((_e: BusinessError): void => {
          try {
            fs.closeSync(file);
          } catch (err) {
          }
          pm.release();
          this.getUIContext().getPromptAction().showToast({ message: '分享图生成失败' });
        });
    } catch (e) {
      pm.release();
      this.getUIContext().getPromptAction().showToast({ message: '分享图生成失败' });
    }
  }

  // 调起系统分享面板。锚点传按钮 id（平板 / PC 上面板是弹窗式，没有锚点会飘），
  // 面板本身是当前 UIAbility 的上下文，不需要额外权限。
  private openSharePanel(ctx: common.UIAbilityContext, path: string): void {
    try {
      const record: systemShare.SharedRecord = {
        utd: 'general.png',
        uri: fileUri.getUriFromPath(path),
      };
      const opts: systemShare.ShareControllerOptions = {
        selectionMode: systemShare.SelectionMode.SINGLE,
        anchor: SHARE_BTN_ID,
      };
      new systemShare.ShareController(new systemShare.SharedData(record)).show(ctx, opts)
        .catch((_e: BusinessError): void => {
          this.getUIContext().getPromptAction().showToast({ message: '调起分享面板失败' });
        });
    } catch (e) {
      this.getUIContext().getPromptAction().showToast({ message: '调起分享面板失败' });
    }
  }

  // 会话状态分布（环形图）：以已打开的标签为分母
  private assetSessionState(): DistItem[] {
    let live = 0;
    let fail = 0;
    for (const t of this.tabs) {
      if (t.connected) {
        live++;
      } else if (t.status === '连接失败') {
        fail++;
      }
    }
    const total = this.tabs.length;
    const idle = total - live - fail;
    const out: DistItem[] = [];
    out.push({ name: '在线', value: live, color: '#00B96B' });
    out.push({ name: '已断开', value: idle, color: '#5B8FF9' });
    out.push({ name: '失败', value: fail, color: '#FF4D4F' });
    return out;
  }

  // 大盘辅助：分组显示名（default/空 → 默认）
  private groupDisplayName(g: string): string {
    return (g === '' || g === 'default') ? '默认' : g;
  }

  // 大盘辅助：会话对应标签（连接状态 / 监控指标）
  private tabOfSession(s: Session): TermTab | null {
    const t = this.tabs.find((t: TermTab): boolean =>
      t.session !== null && t.session.id === s.id);
    return t ?? null;
  }

  // 提交 MFA 应答给 Rust 认证协程
  submitMfa(): void {
    testNapi.mfaResponse(this.mfaSid, this.mfaInput);
    this.showMfaPrompt = false;
  }

  // ── quickterm 认证应答（真机验证）────────────────────────────────────────
  submitQuickHostKey(accepted: boolean): void {
    testNapi.quickRespondHostKey(this.quickHostKey.request_id, accepted ? 1 : 0);
    this.showQuickHostKey = false;
  }

  submitQuickAuth(): void {
    const kind = this.quickAuth.prompt_kind;
    let resp: string;
    if (kind === 'passphrase' || kind === 'publickey') {
      resp = JSON.stringify({ method: 'key', secret: this.quickAuthInput });
    } else {
      resp = JSON.stringify({ method: 'password', secret: this.quickAuthInput });
    }
    testNapi.quickRespondSshAuth(this.quickAuth.request_id, resp);
    this.showQuickAuth = false;
  }

  cancelQuickAuth(): void {
    testNapi.quickRespondSshAuth(this.quickAuth.request_id, 'null');
    this.showQuickAuth = false;
  }

  submitQuickOtp(): void {
    testNapi.quickRespondOtp(this.quickOtp.requestId, JSON.stringify([this.quickOtpInput]));
    this.showQuickOtp = false;
  }

  cancelQuickOtp(): void {
    testNapi.quickRespondOtp(this.quickOtp.requestId, 'null');
    this.showQuickOtp = false;
  }

  // quickterm 主机密钥确认弹窗（首次连接 / 密钥变更）

  // quickterm keyboard-interactive OTP 弹窗（2FA）

  // 传输管理弹窗（下载/上传时自动弹出，当前任务进度 + 网速 + 记录）

  // 传输记录内容（标题 + 清空 + 记录列表）：文件模块传输面板与设置-下载分类共用
  @Builder
  transferHistoryBody() {
    TransferHistoryBody({
      transfers: this.transfers,
      onClear: (): void => {
        this.clearTransfers();
      },
    })
  }

  // ── 详细系统信息（Overview/CPU/GPU 三卡）────

  // 由 KEY=VALUE 构建弹窗表格数据（缺失/空一律 "-"）
  private buildSysInfoViews(kv: Record<string, string>): void {
    const v = (k: string): string => {
      const x = kv[k];
      return (x === undefined || x === '') ? '-' : x;
    };
    this.sysInfo.overviewRows = [
      ['操作系统', v('OS'), '内核版本', v('KERNEL_RELEASE')],
      ['主机名称', v('HOSTNAME'), 'IP', v('IPS')],
      ['负载', v('LOAD'), '内核', v('KERNEL')],
      ['硬件架构', v('ARCH'), '连接', v('IPS')],
      ['运行', v('UPTIME'), '', ''],
    ];
    this.sysInfo.cpuCells = Object.keys(kv).length > 0
      ? [v('CPU_MODEL'), v('CPU_CORES'), '-', v('CPU_CACHE'), v('CPU_BOGO')]
      : [];
    this.sysInfo.gpuCells = (kv['GPU'] !== undefined && kv['GPU'] !== '')
      ? [kv['GPU'], '-', '-', '-']
      : [];
  }

  // 打开弹窗：优先用已缓存详情，否则触发一次性采集
  openSysInfo(): void {
    const t = this.activeTab;
    if (t.kind !== 'terminal' || !t.connected) {
      return;
    }
    this.showSysInfo = true;
    if (Object.keys(t.sysKv).length > 0) {
      this.syncSysInfo(t);
      return;
    }
    this.sysInfo.reset();
    // 一次性远端采集：结果经 quick-sysinfo 事件回传 → onQuickSysinfo → syncSysInfo
    if (t.sessionId !== '') {
      testNapi.quickSysinfoQuery(t.sessionId);
    }
  }

  // 标签缓存 → 弹窗 @State（整体重赋值触发刷新）
  private syncSysInfo(t: TermTab): void {
    this.sysInfo.kv = t.sysKv;
    this.buildSysInfoViews(t.sysKv);
    this.sysInfo.cpu = t.sysCpu;
    this.sysInfo.mem = t.sysMem;
    this.sysInfo.swap = t.sysSwap;
    this.sysInfo.nets = t.sysNets;
    this.sysInfo.fss = t.sysFss;
    this.sysInfo.loading = false;
  }

  // 解析 EVT_SYSINFO 全量输出（分节）：
  // __SYS__ 之前为轻量样本（cpu/meminfo/net/dev/df），之后为 KEY=VALUE 详情。
  private parseSysInfo(tab: TermTab, text: string): void {
    const sysIdx = text.indexOf('__SYS__');
    const topText = sysIdx >= 0 ? text.substring(0, sysIdx) : text;
    const sysText = sysIdx >= 0 ? text.substring(sysIdx + 7) : '';

    let cpu: number[] = [];
    const mem: Map<string, number> = new Map();
    const nets: SysNetRow[] = [];
    const fss: SysFsRow[] = [];
    let inDf = false;
    for (const raw of topText.split('\n')) {
      const line = raw.trim();
      if (line.length === 0) {
        continue;
      }
      if (line === '__DF__') {
        inDf = true;
        continue;
      }
      if (line.startsWith('cpu ') || line.startsWith('cpu\t')) {
        cpu = line.split(/\s+/).slice(1).map((s: string): number => parseInt(s) || 0);
        continue;
      }
      if (inDf) {
        const parts = line.split(/\s+/);
        if (parts.length >= 6 && /^\d+$/.test(parts[1])) {
          fss.push({
            name: parts[0],
            size: this.fmtSize((parseInt(parts[1]) || 0) * 1024),
            used: this.fmtSize((parseInt(parts[2]) || 0) * 1024),
            avail: this.fmtSize((parseInt(parts[3]) || 0) * 1024),
            mount: parts[parts.length - 1],
          });
          }
        continue;
      }
      const colon = line.indexOf(':');
      if (colon <= 0) {
        continue;
      }
      const key = line.substring(0, colon).trim();
      const rest = line.substring(colon + 1).trim();
      if (key.startsWith('Mem') || key.startsWith('Swap') || key === 'Buffers' || key === 'Cached') {
        mem.set(key, parseInt(rest.split(/\s+/)[0]) || 0);
      } else {
        // /proc/net/dev 数据行（header 行无冒号不会进来）
        const kv = rest.split(/\s+/).map((s: string): number => parseInt(s) || 0);
        if (kv.length >= 9) {
          nets.push({
            name: key,
            sent: this.fmtSize(kv[8]),
            recv: this.fmtSize(kv[0]),
            sentRate: '-',
            recvRate: '-',
          });
          }
      }
    }

    // CPU 占用：一次性 jiffies 快照各分项占比
    if (cpu.length >= 5) {
      const total = cpu.reduce((a: number, b: number): number => a + b, 0);
      const pct = (i: number): string =>
        total > 0 ? (cpu[i] / total * 100).toFixed(1) + '%' : '-';
      tab.sysCpu = {
        user: pct(0),
        nice: pct(1),
        system: pct(2),
        idle: pct(3),
        other: 'IO ' + pct(4) + ' / 硬件中断 ' + pct(5) + ' / 软件中断 ' + pct(6) +
          ' / 实时 ' + (cpu.length > 7 ? pct(7) : '-'),
      };
    }
    const memTotal = mem.get('MemTotal') || 0;
    const memAvail = mem.get('MemAvailable') || mem.get('MemFree') || 0;
    if (memTotal > 0) {
      tab.sysMem = {
        total: this.fmtSize(memTotal * 1024),
        used: this.fmtSize((memTotal - memAvail) * 1024),
        free: this.fmtSize((mem.get('MemFree') || 0) * 1024),
        usage: Math.round((memTotal - memAvail) / memTotal * 1000) / 10 + '%',
        cache: this.fmtSize(((mem.get('Buffers') || 0) + (mem.get('Cached') || 0)) * 1024),
      };
    }
    const swapTotal = mem.get('SwapTotal') || 0;
    const swapFree = mem.get('SwapFree') || 0;
    if (swapTotal > 0) {
      tab.sysSwap = {
        total: this.fmtSize(swapTotal * 1024),
        used: this.fmtSize((swapTotal - swapFree) * 1024),
        free: this.fmtSize(swapFree * 1024),
        usage: Math.round((swapTotal - swapFree) / swapTotal * 1000) / 10 + '%',
      };
    }
    tab.sysNets = nets;
    tab.sysFss = fss;

    // KEY=VALUE 详情（同 KEY 后值覆盖前值）
    const kv: Record<string, string> = {};
    sysText.split('\n').forEach((line: string): void => {
      const l = line.trim();
      const eq = l.indexOf('=');
      if (eq > 0) {
        kv[l.substring(0, eq)] = l.substring(eq + 1).trim();
      }
    });
    tab.sysKv = kv;
  }


  @Builder
  fileCtxMenu() {
    Stack({ alignContent: Alignment.TopStart }) {
      Column()
        .width('100%')
        .height('100%')
        .onClick((): void => {
          // 防误关：右键 Press 打开菜单后，同一次操作的抬起/合成事件可能落到遮罩上
          // （ClickEvent 无按键信息无法区分），350ms 内的点击视为同一次操作直接忽略
          if (Date.now() - this.menuOpenedAt < 350) {
            return;
            }
          this.fileMenuEntry = null;
          this.blankMenuOpen = false;
        })
        .onAreaChange((_o: Area, n: Area): void => {
          // 全屏遮罩尺寸 ≈ 窗口尺寸（vp）；首次记录后按原始触发点重新钳制菜单位置
          this.menuAreaW = n.width as number;
          this.menuAreaH = n.height as number;
          this.clampMenuPos();
        })
      Column() {
        Scroll() {
          Column() {
            if (this.fileMenuEntry !== null) {
              if (this.fileMenuEntry?.isDir) {
                this.MenuRow('打开', T_TEXT_PRIMARY, (): void => {
                  const e = this.fileMenuEntry;
                  this.fileMenuEntry = null;
                  if (e) {
                    this.sftpEnterDir(e.name);
                  }
                })
                this.MenuRow('下载此目录...', T_TEXT_PRIMARY, (): void => {
                  const e = this.fileMenuEntry;
                  this.fileMenuEntry = null;
                  if (e) {
                    this.downloadDirEntry(e);
                  }
                })
              } else {
                this.MenuRow('下载...', T_TEXT_PRIMARY, (): void => {
                  const e = this.fileMenuEntry;
                  this.fileMenuEntry = null;
                  if (e) {
                    this.downloadEntry(e);
                  }
                })
                this.MenuRow('查看', T_TEXT_PRIMARY, (): void => {
                  const e = this.fileMenuEntry;
                  this.fileMenuEntry = null;
                  if (e) {
                    this.sftpViewEntry(e, true);
                  }
                })
                this.MenuRow('编辑', T_TEXT_PRIMARY, (): void => {
                  const e = this.fileMenuEntry;
                  this.fileMenuEntry = null;
                  if (e) {
                    this.sftpViewEntry(e, false);
                  }
                })
              }
              this.MenuRow('新建文件夹', T_TEXT_PRIMARY, (): void => {
                this.fileMenuEntry = null;
                this.openTextInput('新建文件夹', '', 'new_sftp_dir', '');
              })
              this.MenuRow('新建文件', T_TEXT_PRIMARY, (): void => {
                this.fileMenuEntry = null;
                this.openTextInput('新建文件', '', 'new_sftp_file', '');
              })
              this.MenuRow('刷新', T_TEXT_PRIMARY, (): void => {
                this.fileMenuEntry = null;
                this.sftpList();
              })
              this.MenuRow('上传到当前文件夹...', T_TEXT_PRIMARY, (): void => {
                this.fileMenuEntry = null;
                this.uploadAction();
              })
              Divider().color(T_BORDER_SUBTLE).margin({ top: 3, bottom: 3 })
              this.MenuRow('重命名...', T_TEXT_PRIMARY, (): void => {
                const e = this.fileMenuEntry;
                this.fileMenuEntry = null;
                if (e) {
                  this.openTextInput('重命名', e.name, 'rename_sftp', e.name);
                }
              })
              this.MenuRow('移动到...', T_TEXT_PRIMARY, (): void => {
                const e = this.fileMenuEntry;
                this.fileMenuEntry = null;
                if (e) {
                  this.openTextInput('移动到', this.sftpPath, 'move_sftp', e.name);
                }
              })
              this.MenuRow('删除', T_DANGER, (): void => {
                const e = this.fileMenuEntry;
                this.fileMenuEntry = null;
                if (e) {
                  this.sftpDelete(e);
                }
              })
              Divider().color(T_BORDER_SUBTLE).margin({ top: 3, bottom: 3 })
              this.MenuRow('复制路径', T_TEXT_PRIMARY, (): void => {
                const e = this.fileMenuEntry;
                this.fileMenuEntry = null;
                if (e) {
                  this.sftpCopyPath(e);
                }
              })
              this.MenuRow('复制名称', T_TEXT_PRIMARY, (): void => {
                const e = this.fileMenuEntry;
                this.fileMenuEntry = null;
                if (e) {
                  this.sftpCopyName(e);
                }
              })
              this.MenuRow('复制目录路径', T_TEXT_PRIMARY, (): void => {
                this.fileMenuEntry = null;
                this.sftpCopyDirPath();
              })
              Divider().color(T_BORDER_SUBTLE).margin({ top: 3, bottom: 3 })
              this.MenuRow('将路径发送到终端', T_TEXT_PRIMARY, (): void => {
                const e = this.fileMenuEntry;
                this.fileMenuEntry = null;
                if (e) {
                  this.sftpSendText(this.joinPath(this.sftpPath, e.name));
                }
              })
              this.MenuRow('将名称发送到终端', T_TEXT_PRIMARY, (): void => {
                const e = this.fileMenuEntry;
                this.fileMenuEntry = null;
                if (e) {
                  this.sftpSendText(e.name);
                }
              })
              this.MenuRow('将目录路径发送到终端', T_TEXT_PRIMARY, (): void => {
                this.fileMenuEntry = null;
                this.sftpSendText(this.sftpPath);
              })
              Divider().color(T_BORDER_SUBTLE).margin({ top: 3, bottom: 3 })
              this.MenuRow('属性', T_TEXT_PRIMARY, (): void => {
                const e = this.fileMenuEntry;
                this.fileMenuEntry = null;
                if (e) {
                  this.sftpShowProps(e);
                }
              })
            }
            if (this.blankMenuOpen && this.selectedNames.length > 0) {
              this.MenuRow('删除选中 (' + this.selectedNames.length + ')', T_DANGER, (): void => {
                this.blankMenuOpen = false;
                this.deleteSelected();
              })
              Divider().color(T_BORDER_SUBTLE).margin({ top: 3, bottom: 3 })
            }
          }
          .width('100%')
        }
        .scrollBar(BarState.Off)
        .constraintSize({ maxHeight: 480 })
      }
      .width(210)
      .padding(SP_S)
      .backgroundColor(withAlpha(COL_PANEL, this.dialogOpacity))
      .backdropBlur(24)
      .borderRadius(RAD_XS)
      .border({ width: 1, color: T_BORDER_STRONG })
      .alignItems(HorizontalAlign.Start)
      .position({ x: this.menuX, y: this.menuY })
    }
    .width('100%')
    .height('100%')
    .backgroundColor(DIALOG_MASK)
  }

  // 终端长按菜单（粘贴 / 查找 / 清屏 / 全部清除，有选区时另显复制选区）


  // 高亮内容渲染（查看/编辑共用）：按行 Text + Span 着色，顶部对齐。
  // fill=true：撑满父容器（查看模式需要，规避 Scroll 子组件默认居中）；
  // fill=false：高度跟随内容（编辑模式，使 TextArea 与其等高、自身不滚动）。
  @Builder
  sftpHlBody(fill: boolean = true) {
    Column() {
      if (this.hlLines.length === 0 && this.sftpTextContent.length > 0) {
        // token 超限退化：纯文本
        Text(this.preserveSpaces(this.sftpTextContent))
          .width('100%')
          .textAlign(TextAlign.Start)
          .fontSize(FONT_S)
          .fontColor(COL_FG)
          .fontFamily('monospace')
          .lineHeight(20)
      } else {
        ForEach(this.hlLines, (line: HlToken[], li: number) => {
          Text() {
            ForEach(line, (tok: HlToken, ti: number) => {
              Span(tok.text)
                .fontColor(tok.color)
            }, (tok: HlToken, ti: number): string => this.hlTokenKey(tok, ti))
          }
          .width('100%')
          .textAlign(TextAlign.Start)
          .fontSize(FONT_S)
          .fontFamily('monospace')
          .lineHeight(20)
          .constraintSize({ minHeight: 20 })
        }, (line: HlToken[], li: number): string => this.hlLineKey(line, li))
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .justifyContent(FlexAlign.Start)
    // 内边距与上层 TextArea 完全一致，保证高亮文字与输入光标同行同位
    .padding({ left: SP_M, right: SP_M, top: SP_S, bottom: SP_S })
    .constraintSize({ minHeight: fill ? '100%' : 0 })
  }

  // 编辑 / 查看弹窗：外壳走 DialogShell。
  // 标题栏形态是「标签 + 路径 + 未保存态 + 操作组」，与外壳的标准标题栏不同，
  // 故传 title: '' 关掉外壳标题栏，标题行仍在 content 内自行渲染。
  @Builder
  sftpTextEditorDialog() {
    DialogShell({
      widthRatio: '94%',
      dialogOpacity: this.dialogOpacity,
      title: '',
      showClose: false,
      // 关闭按钮画在内容标题行里（外壳无标题栏）：拖面板任意未滚动处
      panelDraggable: true,
      onClose: (): void => {
        this.sftpCloseEditor();
      },
      content: (): void => {
        this.sftpTextEditorBody();
      },
    })
  }

  @Builder
  sftpTextEditorBody() {
    Column() {
        // 标题栏
        Row({ space: SP_S }) {
          Text(this.sftpTextReadonly ? '查看' : '编辑')
            .fontSize(11)
            .fontColor(COL_ACCENT)
            .padding({ left: SP_S, right: SP_S, top: 3, bottom: 3 })
            .borderRadius(4)
            .border({ width: 1, color: COL_ACCENT })
          Text(this.sftpTextPath)
            .fontSize(13)
            .fontColor(COL_FG)
            .layoutWeight(1)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          if (this.sftpTextDirty) {
            Text('未保存')
              .fontSize(11)
              .fontColor('#d29922')
          }
          if (this.sftpTextSaving) {
            Text('保存中')
              .fontSize(11)
              .fontColor(COL_FG_DIM)
          }
          if (this.sftpBackupDone) {
            Text('.bak 已备份')
              .fontSize(11)
              .fontColor(COL_ACCENT)
          }
          // 查找替换 / 跳转到行
          Row() {
            SymbolGlyph($r('sys.symbol.magnifyingglass'))
              .fontSize(16)
              .fontColor([this.sftpSearchOpen ? COL_ACCENT : COL_FG_DIM])
          }
          .width(28)
          .height(28)
          .justifyContent(FlexAlign.Center)
          .borderRadius(6)
          .onClick((): void => {
            this.sftpToggleSearch();
          })
          // 刷新
          Row() {
            SymbolGlyph($r('sys.symbol.arrow_clockwise'))
              .fontSize(16)
              .fontColor([COL_FG_DIM])
          }
          .width(28)
          .height(28)
          .justifyContent(FlexAlign.Center)
          .borderRadius(6)
          .onClick((): void => {
            if (this.sftpTextDirty) {
              this.getUIContext().getPromptAction().showDialog({
                title: '放弃未保存修改',
                message: '重新读取会丢弃当前的修改，确定继续吗？',
                buttons: [
                  { text: '取消', color: COL_FG_DIM },
                  { text: '重新读取', color: COL_RED },
                ],
              }).then((res: promptAction.ShowDialogSuccessResponse): void => {
                if (res.index === 1) {
                  this.sftpReloadText();
                }
              }).catch((_e: BusinessError): void => {});
            } else {
              this.sftpReloadText();
            }
          })
          // 只读：切换到编辑；编辑：保存
          if (this.sftpTextReadonly) {
            Button('编辑')
              .fontSize(12)
              .height(28)
              .padding({ left: SP_L, right: SP_L })
              .backgroundColor(COL_ACCENT)
              .fontColor('#FFFFFF')
              .onClick((): void => {
                this.sftpTextReadonly = false;
              })
          } else {
            // 切回查看：编辑态无高亮，切回去才能看到彩色渲染结果
            Button('查看')
              .fontSize(12)
              .height(28)
              .padding({ left: SP_L, right: SP_L })
              .backgroundColor(COL_BORDER)
              .fontColor(COL_FG)
              .onClick((): void => {
                this.refreshHlLines();
                this.sftpTextReadonly = true;
              })
            Button('保存')
              .fontSize(12)
              .height(28)
              .padding({ left: SP_L, right: SP_L })
              .backgroundColor(this.sftpTextDirty ? COL_ACCENT : COL_BORDER)
              .fontColor(this.sftpTextDirty ? '#FFFFFF' : COL_FG_DIM)
              .onClick((): void => {
                this.sftpSaveText();
              })
          }
          // 关闭
          Row() {
            SymbolGlyph($r('sys.symbol.xmark'))
              .fontSize(16)
              .fontColor([COL_FG_DIM])
          }
          .width(28)
          .height(28)
          .justifyContent(FlexAlign.Center)
          .borderRadius(6)
          .onClick((): void => {
            this.sftpCloseEditor();
          })
        }
        .width('100%')
        .padding({ left: SP_L, right: SP_M, top: SP_M, bottom: SP_M })

        // 查找 / 替换 / 跳转到行（大小写不敏感，命中数上限 SFTP_MATCH_LIMIT）
        if (this.sftpSearchOpen) {
          Column({ space: SP_S }) {
            Row({ space: SP_S }) {
              TextInput({ text: this.sftpSearchQuery, placeholder: '查找' })
                .layoutWeight(1)
                .height(30)
                .fontSize(12)
                .backgroundColor(COL_BG)
                .fontColor(COL_FG)
                .placeholderColor(COL_FG_DIM)
                .onChange((v: string): void => {
                  this.sftpOnSearchChange(v);
                })
              Text(this.sftpMatchCount > 0 ? `${this.sftpMatchIndex}/${this.sftpMatchCount}` : '0')
                .fontSize(11)
                .fontColor(COL_FG_DIM)
              // 上一个匹配
              Row() {
                SymbolGlyph($r('sys.symbol.chevron_up'))
                  .fontSize(14)
                  .fontColor([COL_FG_DIM])
              }
              .width(26)
              .height(26)
              .justifyContent(FlexAlign.Center)
              .borderRadius(6)
              .onClick((): void => {
                this.sftpStepMatch(-1);
              })
              // 下一个匹配
              Row() {
                SymbolGlyph($r('sys.symbol.chevron_down'))
                  .fontSize(14)
                  .fontColor([COL_FG_DIM])
              }
              .width(26)
              .height(26)
              .justifyContent(FlexAlign.Center)
              .borderRadius(6)
              .onClick((): void => {
                this.sftpStepMatch(1);
              })
              // 跳转到行：回车即跳，选中该行便于直接编辑
              TextInput({ text: this.sftpGotoLineText, placeholder: '行号' })
                .width(58)
                .height(30)
                .fontSize(12)
                .type(InputType.Number)
                .backgroundColor(COL_BG)
                .fontColor(COL_FG)
                .placeholderColor(COL_FG_DIM)
                .onChange((v: string): void => {
                  this.sftpGotoLineText = v;
                })
                .onSubmit((_k: EnterKeyType, _e: SubmitEvent): void => {
                  this.sftpGotoLineInput();
                })
            }
            .width('100%')

            Row({ space: SP_S }) {
              TextInput({ text: this.sftpReplaceQuery, placeholder: '替换为' })
                .layoutWeight(1)
                .height(30)
                .fontSize(12)
                .backgroundColor(COL_BG)
                .fontColor(COL_FG)
                .placeholderColor(COL_FG_DIM)
                .onChange((v: string): void => {
                  this.sftpReplaceQuery = v;
                })
              Button('替换')
                .fontSize(11)
                .height(28)
                .padding({ left: SP_M, right: SP_M })
                .backgroundColor(COL_BORDER)
                .fontColor(COL_FG)
                .enabled(this.sftpMatchCount > 0)
                .onClick((): void => {
                  this.sftpReplaceCurrent();
                })
              Button('全部替换')
                .fontSize(11)
                .height(28)
                .padding({ left: SP_M, right: SP_M })
                .backgroundColor(COL_BORDER)
                .fontColor(COL_FG)
                .enabled(this.sftpMatchCount > 0)
                .onClick((): void => {
                  this.sftpReplaceAll();
                })
            }
            .width('100%')
          }
          .width('100%')
          .padding({ left: SP_L, right: SP_L, bottom: SP_M })
        }

        // 内容区：查看 → 语法高亮；编辑 → 可输入的 TextArea（二选一，不叠加）。
        // 叠加方案在 ArkUI 下走不通：TextArea 会遮住下层高亮（只剩光标可见），
        // 且它吃掉拖动手势导致无法滑动。故编辑模式直接由 TextArea 呈现文字，
        // 代价是编辑时不带高亮，保存后切回「查看」即可看到彩色渲染结果。
        Scroll(this.sftpHlScroll) {
          Stack({ alignContent: Alignment.TopStart }) {
            if (this.sftpTextReadonly) {
              this.sftpHlBody(false)
            } else {
              TextArea({ text: this.sftpTextContent, controller: this.sftpEditorCtrl })
                .width('100%')
                .height(this.sftpEditorH())
                .backgroundColor(Color.Transparent)
                .fontColor(COL_FG)
                .caretColor(COL_ACCENT)
                .selectedBackgroundColor('#3DFFFFFF')
                .fontSize(FONT_S)
                .fontFamily('monospace')
                .lineHeight(20)
                .padding({ left: SP_M, right: SP_M, top: SP_S, bottom: SP_S })
                .barState(BarState.Auto)
                .focusable(true)
                .onChange((v: string): void => {
                  this.sftpTextContent = v;
                  this.sftpTextDirty = (v !== this.sftpTextBaseContent);
                  // 内容变化后行索引与匹配表失效，下次用到时再重建
                  this.sftpLineIndexDirty = true;
                  if (this.sftpSearchOpen) {
                    this.sftpRebuildMatches();
                  }
                })
                // 光标移动 → 更新状态栏「行:列」
                .onTextSelectionChange((selectionStart: number, _selectionEnd: number): void => {
                  this.sftpUpdateCaret(selectionStart);
                })
                .onKeyEvent((e: KeyEvent): void => {
                  const kc = e.keyCode;
                  if (kc === KeyCode.KEYCODE_CTRL_LEFT || kc === KeyCode.KEYCODE_CTRL_RIGHT) {
                    this.ctrlDown = (e.type === KeyType.Down);
                    return;
                  }
                  if (e.type === KeyType.Down && kc === KeyCode.KEYCODE_S) {
                    const ctrl = e.getModifierKeyState ? e.getModifierKeyState(['ctrl']) : this.ctrlDown;
                    if (ctrl) {
                      this.sftpSaveText();
                    }
                  }
                })
            }
          }
          .width('100%')
          // 至少撑满视口：内容不足一屏时不会被 Scroll 居中（Scroll 子组件默认居中）
          .constraintSize({ minHeight: '100%' })
          // 查看模式下点击即进入编辑：两边共用同一个 Scroll，切换后停在原处，
          // 再点一下即可把光标落在要改的位置（编辑模式由 TextArea 消费点击）
          .onClick((): void => {
            if (this.sftpTextReadonly) {
              this.sftpTextReadonly = false;
            }
          })
        }
        .width('100%')
        // 高度按实际内容自适应（长行自动换行会占多行，不能按行数×行高估算），
        // 超过上限则限高并滚动；clip 保证内容只在弹窗范围内出现
        .constraintSize({ maxHeight: this.sftpContentMaxH(), minHeight: 40 })
        .clip(true)
        .scrollBar(BarState.Auto)
        .edgeEffect(EdgeEffect.Spring)
        .backgroundColor(Color.Transparent)

        // 状态栏
        Row({ space: SP_M }) {
          Text(this.sftpLangLabel())
            .fontSize(11)
            .fontColor(COL_FG_DIM)
          Text(this.sftpFmtSize(this.sftpTextSize))
            .fontSize(11)
            .fontColor(COL_FG_DIM)
          Text('UTF-8')
            .fontSize(11)
            .fontColor(COL_FG_DIM)
          // 光标位置 + 总行数（替代行号 gutter：TextArea 自动换行会让 gutter 错位）
          Text(`行 ${this.sftpCaretLine}/${this.sftpLineCount} 列 ${this.sftpCaretCol}`)
            .fontSize(11)
            .fontColor(COL_FG_DIM)
          Text(this.fmtFullTime(this.sftpTextMtime))
            .fontSize(11)
            .fontColor(COL_FG_DIM)
            .layoutWeight(1)
          if (this.sftpTextSaved) {
            Text('已保存')
              .fontSize(11)
              .fontColor(T_SUCCESS)
          }
        }
        .width('100%')
        .padding({ left: SP_L, right: SP_L, top: 7, bottom: 7 })
        .border({ width: { top: 1 }, color: COL_BORDER })
      }
      .width('100%')
      // 原卡片 minHeight 120：外壳只封顶（88%）不猜内容高度，由内容区自己兜底
      .constraintSize({ minHeight: 120 })
  }

  // 远端图片查看器：外壳走 DialogShell（标题栏 / 位图区 / 状态栏）。
  // 标题栏同样自定义（标签 + 路径 + 关闭），故 title: '' 关掉外壳标题栏。
  // 缩放用「把图片尺寸按倍率撑开 + 外层可滚动」实现，而不是 scale 变换——
  // 变换放大的部分无法拖动查看，撑开尺寸则天然获得双向滚动。
  @Builder
  sftpImageViewerDialog() {
    DialogShell({
      widthRatio: '94%',
      panelFixedHeight: '80%',
      dialogOpacity: this.dialogOpacity,
      title: '',
      showClose: false,
      // 关闭入口画在内容标题行里（外壳无标题栏）：拖面板任意未滚动处
      panelDraggable: true,
      onClose: (): void => {
        this.closeSftpImageViewer();
      },
      content: (): void => {
        this.sftpImageViewerBody();
      },
    })
  }

  @Builder
  sftpImageViewerBody() {
    Column() {
        // 标题栏
        Row({ space: SP_S }) {
          Text('图片')
            .fontSize(11)
            .fontColor('#d2a8ff')
            .padding({ left: SP_S, right: SP_S, top: 3, bottom: 3 })
            .borderRadius(4)
            .border({ width: 1, color: '#d2a8ff' })
          Text(this.sftpImagePath)
            .fontSize(13)
            .fontColor(COL_FG)
            .layoutWeight(1)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Text('关闭')
            .fontSize(12)
            .fontColor(COL_FG_DIM)
            .padding({ left: SP_S, right: SP_S, top: SP_XS, bottom: SP_XS })
            .onClick((): void => {
              this.closeSftpImageViewer();
            })
        }
        .width('100%')
        .padding({ left: SP_L, right: SP_M, top: SP_M, bottom: SP_M })
        .border({ width: { bottom: 1 }, color: COL_BORDER })

        // 位图区：加载中 / 解码失败 / 正常三态互斥
        Stack({ alignContent: Alignment.Center }) {
          if (this.sftpImagePixmap !== null) {
            Scroll() {
              Image(this.sftpImagePixmap)
                .width(`${this.sftpImageZoom * 100}%`)
                .height(`${this.sftpImageZoom * 100}%`)
                .objectFit(ImageFit.Contain)
            }
            .scrollable(ScrollDirection.FREE)
            .width('100%')
            .height('100%')
            .scrollBar(BarState.Auto)
          }
          if (this.sftpImageLoading) {
            Column({ space: SP_M }) {
              LoadingProgress()
                .width(36)
                .height(36)
                .color(COL_ACCENT)
              Text('正在加载远端图片…')
                .fontSize(FONT_XS)
                .fontColor(COL_FG_DIM)
            }
          } else if (this.sftpImageError !== '') {
            Column({ space: SP_S }) {
              Text('⚠')
                .fontSize(28)
                .fontColor(T_WARNING)
              Text(this.sftpImageError)
                .fontSize(FONT_XS)
                .fontColor(COL_FG_DIM)
                .textAlign(TextAlign.Center)
                .padding({ left: SP_XL, right: SP_XL })
            }
          }
        }
        .width('100%')
        .layoutWeight(1)
        .clip(true)
        .backgroundColor(T_TERM_BG)

        // 状态栏 + 缩放控制
        Row({ space: SP_S }) {
          Text(this.sftpFmtSize(this.sftpImageSize))
            .fontSize(11)
            .fontColor(COL_FG_DIM)
          Text(this.fmtFullTime(this.sftpImageMtime))
            .fontSize(11)
            .fontColor(COL_FG_DIM)
            .layoutWeight(1)
          Text('缩小')
            .fontSize(11)
            .fontColor(COL_FG)
            .padding({ left: SP_S, right: SP_S, top: SP_XS, bottom: SP_XS })
            .backgroundColor(COL_BORDER)
            .borderRadius(4)
            .onClick((): void => {
              this.sftpImageZoomStep(-0.25);
            })
          Text(`${Math.round(this.sftpImageZoom * 100)}%`)
            .fontSize(11)
            .fontColor(COL_FG_DIM)
            .width(52)
            .textAlign(TextAlign.Center)
          Text('放大')
            .fontSize(11)
            .fontColor(COL_FG)
            .padding({ left: SP_S, right: SP_S, top: SP_XS, bottom: SP_XS })
            .backgroundColor(COL_BORDER)
            .borderRadius(4)
            .onClick((): void => {
              this.sftpImageZoomStep(0.25);
            })
          Text('适应窗口')
            .fontSize(11)
            .fontColor(COL_FG)
            .padding({ left: SP_S, right: SP_S, top: SP_XS, bottom: SP_XS })
            .backgroundColor(COL_BORDER)
            .borderRadius(4)
            .onClick((): void => {
              this.sftpImageZoom = 1;
            })
        }
        .width('100%')
        .padding({ left: SP_L, right: SP_M, top: 7, bottom: 7 })
        .border({ width: { top: 1 }, color: COL_BORDER })
      }
      // 撑满外壳的 80% 固定高：位图区靠 layoutWeight(1) 吃掉中间剩余空间
      .width('100%')
      .height('100%')
  }

  // 渐变壁纸层：基础线性渐变 + 弥散光晕。
  // 刻意不带参数、内部直接读 this.wallpaper：@Builder 的参数是按值传递的，
  // 值参数变化不会刷新 UI。带参时的表现就是「渐变切渐变不生效，只有先进一次
  // 图片壁纸把 if 分支换掉、节点重建后才生效」。
  @Builder
  gradientWallpaperLayer() {
    Stack() {
      Column()
        .width('100%')
        .height('100%')
        .linearGradient({ angle: 160, colors: this.presetStops(this.wallpaper) })
      // key 带上当前预设 id：不同预设可能存在 color+x 相同的光晕，
      // key 相同 ForEach 会直接复用旧节点，光晕就跟着不换了
      ForEach(this.presetGlows(this.wallpaper), (g: WallpaperGlow) => {
        Column()
          .width(g.size + '%')
          .height(g.size + '%')
          .borderRadius('50%')
          .radialGradient({
            center: ['50%', '50%'],
            radius: '50%',
            colors: [[this.glowHex(g, '33'), 0], [this.glowHex(g, '14'), 0.55],
              [this.glowHex(g, '00'), 1]]
          })
          .position({ x: (g.x - g.size / 2) + '%', y: (g.y - g.size / 2) + '%' })
      }, (g: WallpaperGlow): string => this.wallpaper + g.color + g.x)
    }
    .width('100%')
    .height('100%')
  }

  build() {
    Stack() {
      // 壁纸层（全窗口底层：内置图片 / 自定义图片）。根 Stack 无 padding，
      // 壁纸天然覆盖含状态栏的全窗口；内容区自带状态栏避让
      if (this.wallpaper === 'img:ms') {
        Image($r('app.media.wallpaper_ms'))
          .width('100%')
          .height('100%')
          .objectFit(ImageFit.Cover)
      } else if (this.wallpaper === 'img:miku') {
        Image($r('app.media.wallpaper_miku'))
          .width('100%')
          .height('100%')
          .objectFit(ImageFit.Cover)
      } else if (this.wallpaper === 'img:miku_cp') {
        Image($r('app.media.wallpaper_miku_cyberpunk'))
          .width('100%')
          .height('100%')
          .objectFit(ImageFit.Cover)
      } else if (this.wallpaper === 'img:ms_cyan') {
        Image($r('app.media.wallpaper_ms_cyan'))
          .width('100%')
          .height('100%')
          .objectFit(ImageFit.Cover)
      } else if (this.wallpaper === 'img:ms_purple') {
        Image($r('app.media.wallpaper_ms_purple'))
          .width('100%')
          .height('100%')
          .objectFit(ImageFit.Cover)
      } else if (this.wallpaper === 'img:win') {
        Image($r('app.media.wallpaper_windows'))
          .width('100%')
          .height('100%')
          .objectFit(ImageFit.Cover)
      } else if (this.wallpaper === 'custom' && this.wallpaperPixelMap !== null) {
        Image(this.wallpaperPixelMap)
          .width('100%')
          .height('100%')
          .objectFit(ImageFit.Cover)
      } else if (this.wallpaper === 'custom' && this.customWallpaperPath !== '') {
        Image('file://' + this.customWallpaperPath)
          .width('100%')
          .height('100%')
          .objectFit(ImageFit.Cover)
      } else if (wallpaperPresetOf(this.wallpaper) !== null) {
        this.gradientWallpaperLayer()
      }
      // 全屏沉浸后内容整体避开状态栏；蒙层色 = 根色+alpha(遮罩%)，壁纸从其下透出
      // 三栏布局（对应桌面版 app.slint）：左快速连接侧栏 / 中标签+终端+SFTP / 右运行状态
      Row() {
        // ── 最左：功能栏（窄图标条，常驻；侧栏折叠后它也是唯一恢复入口）────────
        ActivityBar({
          active: this.activityTab,
          collapsed: this.sidebarCollapsed,
          onSelect: (k: string): void => {
            this.selectActivity(k);
          },
          onToggleSidebar: (): void => {
            this.sidebarCollapsed = !this.sidebarCollapsed;
          },
        })

        // ── 左：功能面板（会话 / 文件 / 监控 / AI，由最左功能栏切换）──────────
        if (!this.sidebarCollapsed) {
          Column() {
            if (this.activityTab === ACT_FILES) {
              this.treePanel(true)
            } else if (this.activityTab === ACT_MONITOR) {
              // 与右栏同一份进程/资源数据：左栏占用大屏空白，右栏保持原样
              MonitorPanel({
                tab: this.activeTab,
                showAccel: this.accelCardsVisible(),
                showDocker: this.dockerSectionVisible(),
                onProcTap: (p: ProcRow): void => {
                  this.openProcAction(p);
                },
                onCollapse: (): void => {
                  this.sidebarCollapsed = true;
                },
                onSysInfo: (): void => {
                  this.openSysInfo();
                },
                onAbout: (): void => {
                  this.showAbout = true;
                },
                onDocker: (): void => {
                  this.openDocker();
                },
              })
            } else if (this.activityTab === ACT_DOCKER) {
              // 容器一级入口：无论远端有没有 docker 都在（没有则显示引导页），
              // 不再像原先那样挂在监控栏的显隐判定里、没装 docker 就连入口都没有
              DockerPanel({
                tab: this.activeTab,
                monitorEnabled: this.containerMonitorEnabled,
                pageIndex: $dockerTab,
                onEnable: (): void => {
                  this.setContainerMonitor(true);
                },
                onRedetect: (): void => {
                  this.redetectContainer();
                },
                onRefresh: (): void => {
                  // 手点刷新同样走按需取数：关掉容器监控时这是这一页唯一的刷新途径
                  this.probeDockerOnce();
                },
                onLoadResources: (): void => {
                  this.requestDockerResources();
                },
                onOpenFull: (): void => {
                  this.openDocker(true);
                },
                onInspect: (containerId: string): void => {
                  this.openDockerInspect(containerId);
                },
              })
            } else if (this.activityTab === ACT_AI) {
              // 侧栏内直接对话（与终端右键「AI 问答」共用同一份会话状态）
              AiChatPanel({
                turns: this.aiTurns,
                question: this.aiQuestion,
                answer: this.aiAnswer,
                reasoning: this.aiReasoning,
                error: this.aiError,
                busy: this.aiBusy,
                modelLabel: this.aiModelLabel,
                ready: this.aiReady,
                hint: this.aiHint,
                contextLines: this.aiAttachedContext.length > 0
                  ? this.aiAttachedContext.split('\n').length : 0,
                onAsk: (q: string): void => {
                  this.askAi(q);
                },
                onStop: (): void => {
                  this.cancelAiRequest(true);
                },
                onRegenerate: (): void => {
                  this.regenerateAi();
                },
                onClear: (): void => {
                  this.clearAiChat();
                },
                onSettings: (): void => {
                  this.openAiSettings();
                },
              })
            } else {
            WelcomeView({
              sessions: $sessions,
              extraGroups: $extraGroups,
              collapsedGroups: $collapsedGroups,
              compact: true,
              onCollapse: (): void => {
                this.sidebarCollapsed = true;
              },
              onNewSession: (): void => {
                this.editingSession = null;
                this.showSessionDialog = true;
              },
              onImportSessions: (): void => {
                this.importSessions();
              },
              onExportSessions: (): void => {
                this.exportSessions();
              },
              onConnectSession: (s: Session): void => {
                this.connectSession(this.currentSession(s));
              },
              onEditSession: (s: Session): void => {
                this.editingSession = this.currentSession(s);
                this.showSessionDialog = true;
              },
              onDuplicateSession: (s: Session): void => {
                this.duplicateSession(this.currentSession(s));
              },
              onRemoveSession: (s: Session): void => {
                this.removeSession(s);
              },
              onMoveSession: (s: Session, g: string): void => {
                this.moveSession(this.currentSession(s), g);
              },
              onReorder: (id: string, dir: number): boolean => this.reorderSession(id, dir),
              onReorderEnd: (): void => {
                this.saveAll();
              },
              onToggleGroup: (g: string): void => {
                this.toggleGroup(g);
              },
              onNewGroup: (): void => {
                this.openTextInput('新建分组', '', 'new_group', '');
              },
              onEditGroup: (g: string): void => {
                this.openTextInput('重命名分组', g, 'rename_group', g);
              },
              onDeleteGroup: (g: string): void => {
                this.deleteGroup(g);
              },
            })
            }
            }
          .width(this.sidebarWidth)
          .height('100%')
          // 显隐转场：向左滑出 / 从左滑入
          .transition(TransitionEffect.translate({ x: -this.sidebarWidth })
            .combine(TransitionEffect.OPACITY)
            .animation({ duration: DUR_PANEL, curve: CURVE_SCROLL }))
          }

        // ── 左侧栏可拖动分隔条（仅展开时显示）─────────────────────────────
        if (!this.sidebarCollapsed) {
          Row()
            .width(6)
            .height('100%')
            .hoverEffect(HoverEffect.None)
            .backgroundColor(this.sidebarDragHover ? '#4a90e255' : Color.Transparent)
            .onHover((isHover: boolean): void => {
              this.sidebarDragHover = isHover;
              if (isHover) {
                cursorControl.setCursor(pointer.PointerStyle.RESIZE_LEFT_RIGHT);
              } else {
                cursorControl.restoreDefault();
                }
            })
            .gesture(PanGesture({ direction: PanDirection.Horizontal, distance: 4 })
              .onActionStart((_e: GestureEvent): void => {
                this.sidebarWidthStart = this.sidebarWidth;
                cursorControl.setCursor(pointer.PointerStyle.RESIZE_LEFT_RIGHT);
              })
              .onActionUpdate((e: GestureEvent): void => {
                this.sidebarWidth = Math.min(480, Math.max(180, this.sidebarWidthStart + e.offsetX));
              })
              .onActionEnd((_e: GestureEvent): void => {
                cursorControl.restoreDefault();
              })
              .onActionCancel((): void => {
                cursorControl.restoreDefault();
              }))
          }

        // ── 中：标签栏 + 状态行 + 主区 ─────────────────────────────────────
        Column() {
          TabBarView({
            tabs: $tabs,
            activeId: $activeTabId,
            recordingIds: this.recordingTabIds(),
            onSelect: (id: string): void => {
              this.switchTab(id);
            },
            onClose: (id: string): void => {
              this.closeTab(id);
            },
            onSettings: (): void => {
              // 齿轮直接打开设置弹窗（下拉菜单已移除；快捷键并入设置页分类）
              // 拖动偏移不再由 Index 持有：弹窗拖动已收进 DialogShell 内部状态
              // 走默认分类：清掉侧栏 AI 面板可能留下的定位值
              this.uiPrefSel = -1;
              this.showUIPrefs = true;
            },
            // 坐标已是标签下沿的窗口 vp 值（覆盖层与窗口同原点，不再做顶部避让补偿）
            onContextMenu: (id: string, x: number, y: number): void => {
              this.menuOpenedAt = Date.now();
              this.menuMode = 'term';
              this.setMenuPos(x, y);
              this.ctxTabId = id;
            },
            onReorder: (id: string, dir: number): boolean => this.reorderTab(id, dir),
            sidebarCollapsed: this.sidebarCollapsed,
            monitorCollapsed: this.monitorCollapsed,
            onShowSidebar: (): void => {
              this.sidebarCollapsed = false;
            },
            onShowMonitor: (): void => {
              this.monitorCollapsed = false;
            },
            onSnippets: (): void => {
              this.showSnippets = true;
            },
            onKeys: (): void => {
              this.showKeys = true;
            },
            onDashboard: (): void => {
              // 打开前重算快照并扫一次录像目录，保证看到的是当前数据；
              // 顺带把挂起的计数落一次盘（写盘是 5 秒合并的，见 AssetStats）
              AssetStats.flushNow();
              this.assetRefresh();
              this.showDashboard = true;
            },
            onBatchExec: (): void => {
              // 打开弹窗时主动重探测一次，确保离线标红状态最新
              if (this.sessions.length > 0) {
                const list = this.sessions.map((s: Session): string => s.host + ':' + s.port).join(',');
                testNapi.probeHosts(list);
              }
              this.showBatchExec = true;
            },
          })
          // 录制状态条：任一会话在录制时常驻显示（当前会话给出时长与停止入口）
          if (this.recordingTabIds().length > 0) {
            this.recBar()
          }
          if (this.isTerminalActive()) {
            this.mainArea()
          } else {
            // 空窗格：无标签时仅透出壁纸蒙层（提示文字已移除）
            Column() {
              }
            .layoutWeight(1)
            .width('100%')
            .backgroundColor(Color.Transparent) // 壁纸模式下透出蒙层
            }
          }
        .layoutWeight(1)
        .height('100%')
        .margin({ top: 2, bottom: 2, left: 2, right: 2 })
        .borderRadius(RAD_S)
        .border({ width: 1, color: T_BORDER_SUBTLE })
        .clip(true)
        .backgroundColor(Color.Transparent) // SFTP 主区：壁纸模式下透出蒙层

        // ── 右：运行状态 ───────────────────────────────────────────────────
        this.monitorRail()
      }
      .width('100%')
      .height('100%')
      // 壁纸蒙层：有壁纸时为半透明根色（壁纸从其下透出），无壁纸时不透明
      .backgroundColor(this.wallpaperTint)
      .padding({ top: this.topAvoidVp })

      if (this.showSessionDialog) {
        SessionDialogView({
          editing: this.editingSession,
          groups: this.dialogGroups(),
          sessions: this.sessions,
          connectedTargets: this.keyTargets(),
          onSubmit: (s: Session): void => {
            this.submitSession(s);
          },
          onTest: (s: Session): Promise<string> => this.testSession(s),
          onCancel: (): void => {
            this.showSessionDialog = false;
            this.editingSession = null;
          },
        })
      }
      if (this.showTextInput) {
        TextInputDialog({
          title: this.textInputTitle,
          initial: this.textInputInitial,
          dialogOpacity: this.dialogOpacity,
          placeholder: this.textInputMode === 'new_group' ? '分组名称'
            : (this.textInputMode === 'move_sftp' ? '目标目录路径' : '名称'),
          onOk: (v: string): void => {
            this.onTextInputOk(v);
          },
          onCancel: (): void => {
            this.showTextInput = false;
          },
        })
      }
      if (this.ctxTabId !== '') {
        TabCtxMenu({
          menuX: this.menuX,
          menuY: this.menuY,
          openedAt: this.menuOpenedAt,
          panelBg: withAlpha(COL_PANEL, this.dialogOpacity),
          tabId: this.ctxTabId,
          onClose: (): void => {
            this.ctxTabId = '';
          },
          onCloseTab: (id: string): void => {
            this.closeTab(id);
          },
          onDuplicateTab: (id: string): void => {
            this.duplicateTab(id);
          },
          onCloseOthers: (id: string): void => {
            this.closeOtherTabs(id);
          },
          onCloseRight: (id: string): void => {
            this.closeRightTabs(id);
          },
          onCloseAll: (): void => {
            this.closeAllTabs();
          },
        })
      }
      if (this.showTermMenu) {
        TermCtxMenu({
          menuX: this.menuX,
          menuY: this.menuY,
          openedAt: this.menuOpenedAt,
          panelBg: withAlpha(COL_PANEL, this.dialogOpacity),
          hasSelection: this.hasActiveSelection(),
          onClose: (): void => {
            this.showTermMenu = false;
          },
          onPaste: (): void => {
            this.pasteToTerminal();
          },
          onCopy: (): void => {
            this.copySelection();
          },
          onSearch: (): void => {
            this.openSearchBar();
          },
          onClear: (): void => {
            this.clearTerminal();
          },
          onClearAll: (): void => {
            this.clearAllTerminal();
          },
          recording: this.termRecording,
          onToggleRecord: (): void => {
            this.toggleRecording();
          },
          onExportRecord: (): void => {
            this.exportRecording();
          },
          onOpenRecManager: (): void => {
            this.showRecManager = true;
          },
          onExportLog: (): void => {
            this.exportTerminalLog();
          },
          aiActions: this.aiMenuActions,
          aiEnabled: this.aiSettings.enabled,
          onAiAction: (id: string): void => {
            this.runAiAction(id);
          },
          onAiChat: (): void => {
            this.openAiChat();
          },
        })
      }
      if (this.showAiResult) {
        AiResultDialog({
          title: this.aiActionName,
          turns: this.aiTurns,
          question: this.aiQuestion,
          answer: this.aiAnswer,
          error: this.aiError,
          reasoning: this.aiReasoning,
          modelLabel: this.aiModelLabel,
          busy: this.aiBusy,
          contextLines: this.aiAttachedContext.length > 0
            ? this.aiAttachedContext.split('\n').length : 0,
          dialogOpacity: $dialogOpacity,
          onAsk: (q: string): void => {
            this.askAi(q);
          },
          onClose: (): void => {
            // 关闭面板即中断流式请求，避免后台继续跑
            this.cancelAiRequest(true);
            this.showAiResult = false;
          },
          onInsert: (t: string): void => {
            this.insertAiText(t);
          },
          onRegenerate: (): void => {
            this.regenerateAi();
          },
          onStop: (): void => {
            this.cancelAiRequest(true);
            // 中断后给个明确反馈：此时按钮已切回「重新生成」，
            // 没有任何提示的话用户会以为还在生成，再点一下就等于又开了一轮。
            this.getUIContext().getPromptAction().showToast({ message: '已停止生成' });
          },
          onCopy: (t: string): void => {
            this.copyAiAnswer(t);
          },
        })
      }
      if (this.fileMenuEntry !== null || this.blankMenuOpen) {
        this.fileCtxMenu()
      }
      if (this.showMonitor) {
        MonitorDialog({
          tab: this.activeTab,
          dialogOpacity: this.dialogOpacity,
          showAccel: this.accelCardsVisible(),
          showDocker: this.dockerSectionVisible(),
          onProcTap: (p: ProcRow): void => {
            this.openProcAction(p);
          },
          onClose: (): void => {
            this.showMonitor = false;
          },
          onSysInfo: (): void => {
            this.openSysInfo();
          },
          onAbout: (): void => {
            this.showAbout = true;
          },
          onDocker: (): void => {
            this.openDocker();
          },
        })
      }
      // 进程操作浮层：挂在页面浮层（根 Stack）上，与监控列表的 3s 刷新解耦，
      // 避免菜单/弹窗刚展开就被重绘抹掉。
      if (this.showProcAction) {
        ProcActionDialog({
          row: this.procActionRow,
          tab: this.activeTab,
          host: this.activeTab.session ? ' - ' + this.activeTab.session.displayHost() : '',
          dialogOpacity: this.dialogOpacity,
          onClose: (): void => {
            this.showProcAction = false;
          },
        })
      }
      if (this.showDocker) {
        DockerDialog({
          tab: this.activeTab,
          dialogOpacity: $dialogOpacity,
          // 页签状态由弹窗自己持有（写自己的 @Link 不会刷新自己，见 DockerDialog 注释）；
          // 这里只负责「打开时定位」和「切换后回写」，两侧始终停在同一页
          initialTab: this.dockerTab,
          onTabChange: (i: number): void => {
            this.dockerTab = i;
          },
          onClose: (): void => {
            this.showDocker = false;
            this.activeTab.dockerInspectId = '';
          },
          onRefreshContainers: (): void => {
            if (this.activeTab.sessionId !== '') {
              testNapi.quickDockerQuery(this.activeTab.sessionId, true);
            }
          },
          onLoadResources: (): void => {
            this.requestDockerResources();
          },
          onInspect: (containerId: string): void => {
            if (containerId === '') {
              this.activeTab.dockerInspect = null;
              this.activeTab.dockerInspectId = '';
              this.activeTab.dockerInspectQuerying = false;
              return;
            }
            this.requestDockerInspect(containerId);
          },
        })
      }
      if (this.showSftpTextEditor) {
        this.sftpTextEditorDialog()
      }
      if (this.showSftpImageViewer) {
        this.sftpImageViewerDialog()
      }
      if (this.showSysInfo) {
        SysInfoDialog({
          info: this.sysInfo,
          host: this.activeTab.session ? ' - ' + this.activeTab.session.displayHost() : '',
          dialogOpacity: this.dialogOpacity,
          onClose: (): void => {
            this.showSysInfo = false;
          },
        })
      }
      if (this.showFileProps) {
        FilePropsDialog({
          entry: this.propsEntry,
          path: this.sftpPath,
          dialogOpacity: this.dialogOpacity,
          onClose: (): void => {
            this.showFileProps = false;
          },
        })
      }
      if (this.showAbout) {
        AboutDialog({
          dialogOpacity: this.dialogOpacity,
          onClose: (): void => {
            this.showAbout = false;
          },
        })
      }
      if (this.showKeys) {
        KeyManagerDialog({
          allowPick: false,
          connected: this.keyTargets(),
          onClose: (): void => {
            this.showKeys = false;
          },
        })
      }
      if (this.showRecManager) {
        RecordingDialog({
          recDir: this.recordingDir(),
          dialogOpacity: this.dialogOpacity,
          onClose: (): void => {
            this.showRecManager = false;
          },
        })
      }
      if (this.showUIPrefs) {
        UIPrefsDialog({
          // 侧栏 AI 面板的「设置」入口会把它置为 AI 分类；关闭时复位，从别处打开仍走默认
          initialPrefSel: this.uiPrefSel,
          termFontPx: $termFontPx,
          termLineSpacing: $termLineSpacing,
          termBoldNormal: $termBoldNormal,
          cursorStyle: $cursorStyle,
          cursorColorHex: $cursorColorHex,
          rendererFps: $rendererFps,
          pasteConfirmMulti: $pasteConfirmMulti,
          pasteExtraShortcuts: $pasteExtraShortcuts,
          notifyOnDone: $notifyOnDone,
          alertEnabled: $alertEnabled,
          alertCpu: $alertCpu,
          alertMem: $alertMem,
          alertDisk: $alertDisk,
          dialogOpacity: $dialogOpacity,
          dockOpacity: $dockOpacity,
          wallpaper: $wallpaper,
          wallpaperOpacity: $wallpaperOpacity,
          termThemeKey: $termThemeKey,
          monitorCollapsed: $monitorCollapsed,
          accelMonitorEnabled: $accelMonitorEnabled,
          containerMonitorEnabled: $containerMonitorEnabled,
          onSetAccelMonitor: (on: boolean): void => {
            this.setAccelMonitor(on);
          },
          onSetContainerMonitor: (on: boolean): void => {
            this.setContainerMonitor(on);
          },
          sftpCollapsed: $sftpCollapsed,
          sidebarCollapsed: $sidebarCollapsed,
          highlightRules: $highlightRules,
          showHlDialog: $showHlDialog,
          hlName: $hlName,
          hlPattern: $hlPattern,
          hlColor: $hlColor,
          hlIgnoreCase: $hlIgnoreCase,
          hlEditId: $hlEditId,
          recAutoStart: $recAutoStart,
          recRawMode: $recRawMode,
          recTimestamps: $recTimestamps,
          recIoLabels: $recIoLabels,
          recSessionMeta: $recSessionMeta,
          recRotation: $recRotation,
          recRotationMb: $recRotationMb,
          recPathTemplate: $recPathTemplate,
          onOpenRecManager: (): void => {
            // 先收起设置面板，避免两个弹窗叠在一起
            this.showUIPrefs = false;
            this.uiPrefSel = -1;
            // 这条路径同样会关掉设置面板：AI 配置可能刚被改过，一并刷新，
            // 否则侧栏 AI 页会停留在旧的「未配置」状态
            this.reloadAiSettings();
            this.aiModelLabel = AiClient.describeTarget(this.aiSettings);
            this.showRecManager = true;
          },
          onClose: (): void => {
            this.showUIPrefs = false;
            this.uiPrefSel = -1;
            // 设置面板可能刚改过 AI 配置，回到终端后刷新右键菜单动作
            this.reloadAiSettings();
            this.aiModelLabel = AiClient.describeTarget(this.aiSettings);
          },
          onSaveTermPrefs: (): void => {
            this.saveTermPrefs();
          },
          onApplyTermPrefs: (): void => {
            this.applyTermPrefs();
          },
          onDraw: (): void => {
            this.draw();
          },
          onPickWallpaper: (): void => {
            this.pickWallpaper();
          },
          onSaveHlRules: (): void => {
            this.saveHighlightRules();
          },
          onSyncWallpaperTint: (): void => {
            this.syncWallpaperTint();
          },
          provideSyncPayload: this.provideSyncPayload,
          onApplySyncedSessions: this.applySyncedSessions,
          onSyncUnlocked: (): void => {
            this.checkCloudRemote();
          },
          transferBody: (): void => {
            this.transferHistoryBody();
          },
          hlRuleCardBuilder: (r: HighlightRule): void => {
            this.hlRuleCard(r);
          },
        })
      }
      if (this.pasteConfirmText !== '') {
        PasteConfirmDialog({
          text: this.pasteConfirmText,
          dialogOpacity: this.dialogOpacity,
          onConfirm: (): void => {
            this.confirmPaste();
          },
          onCancel: (): void => {
            this.pasteConfirmText = '';
          },
        })
      }
      if (this.showTransferManager) {
        TransferManagerDialog({
          downloading: this.downloading,
          downloadName: this.downloadName,
          downloadDone: this.downloadDone,
          downloadTotal: this.downloadTotal,
          downloadAcc: this.downloadAcc,
          downloadPaused: this.downloadPaused,
          downloadDirTotal: this.downloadDirTotal,
          downloadDirDone: this.downloadDirDone,
          uploading: this.uploading,
          uploadName: this.uploadName,
          uploadDone: this.uploadDone,
          uploadTotal: this.uploadTotal,
          uploadAcc: this.uploadAcc,
          uploadPaused: this.uploadPaused,
          transferSpeed: this.transferSpeed,
          transfers: this.transfers,
          dialogOpacity: $dialogOpacity,
          onClose: (): void => {
            this.showTransferManager = false;
          },
          onCancelDownload: (): void => {
            this.cancelDownload();
          },
          onCancelUpload: (): void => {
            this.cancelUpload();
          },
          onTogglePauseDownload: (): void => {
            this.togglePauseDownload();
          },
          onTogglePauseUpload: (): void => {
            this.togglePauseUpload();
          },
        })
      }
      if (this.showConnecting || this.showConnectFail) {
        ConnectingDialog({
          connecting: this.showConnecting,
          connectingName: this.connectingName,
          failMsg: this.connectFailMsg,
          dialogOpacity: $dialogOpacity,
          onCancelConnect: (): void => {
            testNapi.quickDisconnect(this.activeTab.sessionId);
            this.showConnecting = false;
            if (this.activeTab.kind === 'terminal') {
              this.activeTab.status = '已取消';
              this.status = '已取消';
            }
            this.tabs = this.tabs.slice();
          },
          onDismissFail: (): void => {
            this.showConnectFail = false;
          },
        })
      }
      if (this.showMfaPrompt) {
        MfaDialog({
          mfaHost: this.mfaHost,
          mfaPrompt: this.mfaPrompt,
          input: $mfaInput,
          mfaEcho: this.mfaEcho,
          dialogOpacity: $dialogOpacity,
          onSubmit: (): void => {
            this.submitMfa();
          },
          onCancel: (): void => {
            testNapi.mfaCancel(this.mfaSid);
            this.showMfaPrompt = false;
          },
        })
      }
      if (this.showQuickHostKey) {
        QuickHostKeyDialog({
          info: this.quickHostKey,
          dialogOpacity: $dialogOpacity,
          onSubmit: (trust: boolean): void => {
            this.submitQuickHostKey(trust);
          },
        })
      }
      if (this.showQuickAuth) {
        QuickAuthDialog({
          prompt: this.quickAuth,
          input: $quickAuthInput,
          dialogOpacity: $dialogOpacity,
          onSubmit: (): void => {
            this.submitQuickAuth();
          },
          onCancel: (): void => {
            this.cancelQuickAuth();
          },
        })
      }
      if (this.showQuickOtp) {
        QuickOtpDialog({
          prompt: this.quickOtp,
          input: $quickOtpInput,
          dialogOpacity: $dialogOpacity,
          onSubmit: (): void => {
            this.submitQuickOtp();
          },
          onCancel: (): void => {
            this.cancelQuickOtp();
          },
        })
      }
      if (this.showRdpCert) {
        this.rdpCertDialog()
      }
      if (this.showSnippets) {
        SnippetsDialog({
          name: $snippetName,
          cmd: $snippetCmd,
          editId: $snippetEditId,
          dialogOpacity: $dialogOpacity,
          snippets: this.snippets,
          onAdd: (): void => {
            this.addSnippet();
          },
          onUpdateEdit: (): void => {
            this.updateSnippetEdit();
          },
          onSend: (command: string): void => {
            this.sendSnippet(command);
          },
          onEdit: (id: string): void => {
            this.editSnippet(id);
          },
          onMove: (id: string, dir: number): void => {
            this.moveSnippet(id, dir);
          },
          onRemove: (id: string): void => {
            this.removeSnippet(id);
          },
          onExport: (): void => {
            this.exportSnippets();
          },
          onImport: (): void => {
            this.importSnippets();
          },
          onClose: (): void => {
            this.showSnippets = false;
          },
        })
      }
      if (this.showHlDialog) {
        HlRuleDialog({
          editId: this.hlEditId,
          name: $hlName,
          pattern: $hlPattern,
          color: $hlColor,
          ignoreCase: $hlIgnoreCase,
          dialogOpacity: $dialogOpacity,
          onSubmit: (): void => {
            this.saveHlDialog();
          },
          onClose: (): void => {
            this.showHlDialog = false;
          },
        })
      }
      if (this.showDashboard) {
        DashboardDialog({
          stats: this.assetStats,
          wallpaperBase: this.wallpaperBaseColor(),
          assets: this.sessions.length,
          online: this.assetOnlineCount(),
          recordings: this.assetRecCount(),
          protoDist: this.assetProtoDist(),
          healthBars: this.assetHealthBars(),
          sessionState: this.assetSessionState(),
          heat: this.assetHeat(),
          range: this.assetRange,
          dialogOpacity: $dialogOpacity,
          onRange: (key: string): void => {
            this.assetSwitchRange(key);
          },
          onReset: (): void => {
            AssetStats.clearHistory();
            this.assetRefresh();
          },
          onShare: (pm: image.PixelMap): void => {
            this.shareAssetImage(pm);
          },
          onClose: (): void => {
            this.showDashboard = false;
          },
        })
      }
      if (this.showBatchExec) {
        BatchExecDialog({
          servers: this.batchServers(),
          selected: $batchSelected,
          cmd: $batchCmd,
          running: this.batchRunning,
          results: this.batchResults,
          dialogOpacity: $dialogOpacity,
          onExec: (): void => {
            this.execBatch();
          },
          onClose: (): void => {
            this.showBatchExec = false;
          },
          onDone: (): void => {
            this.batchRunning = false;
            this.showBatchExec = false;
          },
        })
      }
      if (this.showTunnelDialog) {
        TunnelDialog({
          tunnelKind: $tunnelKind,
          tunnelListen: $tunnelListen,
          tunnelTarget: $tunnelTarget,
          tunnelName: $tunnelName,
          dialogOpacity: $dialogOpacity,
          onClose: (): void => {
            this.showTunnelDialog = false;
          },
          onSubmit: (): void => {
            this.submitTunnel();
          },
        })
      }
      if (this.rdpPopup && this.isRdpActive()) {
        this.rdpPopupDialog()
      }
    }
    .width('100%')
    .height('100%')
    // 有壁纸时根背景透明（壁纸层铺在 Stack 最底），蒙层色由内容 Row 提供
    .backgroundColor(this.wallpaper === 'none' ? T_BG_ROOT : Color.Transparent)
    .onAreaChange((_o: Area, n: Area): void => {
      // 常驻记录窗口 vp 尺寸：右键菜单位置钳制与手势坐标换算（首开即可用）
      this.menuAreaW = n.width as number;
      this.menuAreaH = n.height as number;
    })
  }
}
