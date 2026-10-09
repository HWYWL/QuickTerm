/**
 * 连接配置与证书预检的数据契约：与 Rust 原生层（ssh/telnet/serial/rdp/vnc）一一对应。
 * 由 pages/Index.ets 抽出（MVVM 整改 P0）。
 */

/* ── SSH / Telnet / Serial ────────────────────────────────────────────────── */

/** quickterm 认证信息（QuickTerm SshAuth JSON，内部 tag=type） */
export interface QuickAuth {
  type: string;            // 'password' | 'key' | 'none' | 'agent'
  password?: string;
  key_data?: string;       // 私钥内容（PEM 明文）
  passphrase?: string;
}

/** quickterm 登录后自动执行（SshConfig.post_login，snake_case） */
export interface QuickPostLogin {
  command: string;
  delay_ms: number;
}

/**
 * agent 转发的密钥来源（SshConfig.agent_forwarding_config.sources）。
 * 本应用没有"外部 agent"可转发，所以固定：只用**本机保存的密钥**（stored_keys=true）。
 */
export interface QuickAgentSources {
  external_agent: boolean;
  external_agent_endpoints?: string[];
  stored_keys: boolean;
}

/**
 * agent 转发的密钥筛选策略（policy）。
 *
 * 注意默认值陷阱：Rust 侧 `SshAgentForwardingPolicy` 的默认是 **Allowlist 且指纹列表为空**
 * —— 也就是"允许转发零个密钥"。所以开关打开时必须显式下发 `mode: 'all'`，
 * 否则会出现「开关开了但远端一个 key 都拿不到」这种极难排查的现象。
 */
export interface QuickAgentPolicy {
  mode: string;                 // 'all' = 转发全部本机保存的密钥 | 'allowlist' = 仅 fingerprints 列表
  fingerprints?: string[];
}

/** agent 转发配置（SshConfig.agent_forwarding_config，Rust 侧字段为 snake_case） */
export interface QuickAgentForwarding {
  enabled: boolean;
  sources: QuickAgentSources;
  policy: QuickAgentPolicy;
}

/** quickterm SSH 配置（QuickTerm SshConfig JSON，snake_case 字段） */
export interface QuickSshConfig {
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
  // 跳板机（ProxyJump）：嵌套同构配置，对应原生 SshConfig.proxy_jump。
  // 目标机不可直连、只能经跳板机访问时必须下发，否则会退化成直连并一直超时。
  proxy_jump?: QuickSshConfig;
  // agent 转发（对应原生 SshConfig.agent_forwarding_config）
  agent_forwarding_config?: QuickAgentForwarding;
}

/** quickterm Telnet 配置（QuickTerm TelnetSessionConfig JSON，snake_case 字段） */
export interface QuickTelnetConfig {
  name: string;
  host: string;
  port: number;
  username: string;
  password?: string;
  encoding: string;
  connection_id?: string;
}

/** quickterm Serial 配置（QuickTerm SerialSessionConfig JSON，snake_case 字段） */
export interface QuickSerialConfig {
  name: string;
  /** 'local' = 本机 /dev 设备节点；'usb' / 'bt' = 由 ArkTS 侧泵入字节的外部传输 */
  transport: string;
  port_path: string;
  baud_rate: number;
  data_bits: number;
  stop_bits: number;
  parity: string;
  flow_control: string;
  encoding: string;
  connection_id?: string;
}

/* ── RDP ─────────────────────────────────────────────────────────────────── */

/** RDP 原生枚举镜像（避免依赖 .d.ts 的 const enum 导出） */
export const RDP_STATE_DISCONNECTED: number = 0;
export const RDP_STATE_CONNECTING: number = 1;
export const RDP_STATE_CONNECTED: number = 2;
export const RDP_STATE_RECONNECTING: number = 3;
export const RDP_STATE_ERROR: number = 4;
export const RDP_STATE_AUTHENTICATING: number = 5;
export const RDP_MOUSE_LEFT: number = 0;
export const RDP_MOUSE_MIDDLE: number = 1;
export const RDP_MOUSE_RIGHT: number = 2;
export const RDP_MOUSE_MOVE: number = -1; // rdpSendMouse 传 -1：仅移动指针
/** RDP 滚轮：原生把每格幅度固定为 0x78(120)，只用 delta 的正负决定滚动方向 */
export const RDP_WHEEL_DELTA: number = 120;
/** 触摸板累计多少像素位移折算一格滚轮 */
export const RDP_WHEEL_ACCUM_PX: number = 40;

/** RDP 连接参数（对齐原生 RdpConnectConfig，camelCase 直接传对象给 rdpConnect） */
export interface RdpConnectCfg {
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

/** RDP 证书预检结果（对齐原生 RdpCertificateInfo，rdpProbeCertificate 返回值） */
export interface RdpCertProbe {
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

/* ── VNC ─────────────────────────────────────────────────────────────────── */

/** VNC 连接参数（对齐原生 VncConnectConfig，camelCase 直接传对象给 vncConnect） */
export interface VncConnectCfg {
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

/** VNC 证书预检结果（对齐原生 VncCertificateInfo，vncProbeCertificate 返回值） */
export interface VncCertProbe {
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

/** VNC 服务端上报的单块显示器矩形（对齐原生 VncDisplayScreen，桌面坐标系） */
export interface VncScreenItem {
  id: number;
  x: number;
  y: number;
  width: number;
  height: number;
  active: boolean;
}

/**
 * VNC 多显示器布局与当前显示区域（对齐原生 VncDisplayInfo）。
 * layoutReported 为 false 时 screens 为空，UI 退化为按比例切分。
 */
export interface VncDisplaySnapshot {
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

export const EMPTY_VNC_DISPLAY: VncDisplaySnapshot = {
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
