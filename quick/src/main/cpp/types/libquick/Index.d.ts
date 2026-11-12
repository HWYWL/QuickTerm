export const add: (a: number, b: number) => number;
export const version: () => string;

export const enum QcEvent {
  CONNECTED = 1,
  OUTPUT = 2,
  ERROR = 3,
  DISCONNECTED = 4,
  SCREEN = 5,
  MONITOR = 6,
  SFTP_LIST = 7,
  SFTP_TEXT = 8,
  SFTP_DONE = 9,
  SFTP_FILE = 10,
  MFA_PROMPT = 20,
}

export type QcEventCallback = (sessionId: number, type: number, data: Uint8Array) => void;

export const setEventCallback: (cb: QcEventCallback) => void;
export const mfaResponse: (sessionId: number, response: string) => number;
export const mfaCancel: (sessionId: number) => number;
export const probeHosts: (list: string) => void;

// 凭据加密存储（AES-256-GCM）
export const credentialInit: (keyDir: string) => number;
export const credentialEncrypt: (plaintext: string) => string | null;
export const credentialDecrypt: (ciphertext: string) => string | null;

// SSH 密钥管理（OpenSSH 格式）— 返回 JSON：
//   { ok: boolean, public_key: string, private_key: string,
//     fingerprint: string, encrypted: boolean, error: string }
// 失败时 ok=false 且 error 有原因，不返回 null（null 仅表示原生层分配失败）
export const sshKeyGenerate: (comment: string, passphrase: string) => string | null;
export const sshKeyInspect: (privateKey: string, passphrase: string) => string | null;

// ── quickterm（QuickTerm 后端桥接层）───────────────────────────────────────────
// 事件回调签名：cb(event: string, payload: string)
export const quickInit: (configDir: string, logDir: string) => number;
export const quickSetEventCallback: (cb: (event: string, payload: string) => void) => void;
export const quickCreateSession: (configJson: string) => number;
export const quickCreateTelnetSession: (configJson: string) => number;
export const quickCreateSerialSession: (configJson: string) => number;
export const quickListSerialPorts: () => string;
// 把 USB 串口 / 蓝牙 SPP 收到的字节喂进外部传输串口会话（0 成功，-1 会话不存在）
export const quickSerialFeed: (sessionId: string, data: Uint8Array) => number;

// 解析第三方终端工具的会话导出，供导入面板预览与合并。
// `dir` 是 ArkTS 铺好的临时目录**真实路径**（picker 给的是 URI，Rust 读不到）；
// `kind` 决定分派到哪个解析器：xshell | mobaxterm | securecrt | windterm | finalshell | electerm；
// `masterPassword` 仅 WindTerm 用得上，其它来源传空串。
// 返回 JSON 字符串（同步，纯本地读文件）：
//   { sessions: ImportedRow[], warnings: string[], skipped: number, error?: string }
// `sessions` 的字段与 model/Session.ets 对应（name/proto/host/port/user/auth/group/note）。
// **只解析、不落库**：合并进 SessionStore 由 ArkTS 负责。失败也返回 JSON（看 error 字段）。
export const quickImportScan: (dir: string, kind: string, masterPassword: string) => string;
export const quickWrite: (sessionId: string, data: Uint8Array) => number;
export const quickResize: (sessionId: string, cols: number, rows: number) => number;
export const quickAckOutput: (sessionId: string, bytes: number) => number;
export const quickDisconnect: (sessionId: string) => number;

// 认证交互应答
export const quickRespondHostKey: (requestId: string, accepted: number) => number;
// known_hosts 管理：导出全文 / 用文本整体覆盖（0 = 成功）。删除单条 = 改文本 + 写回
export const quickKnownHostsExport: () => string;
export const quickKnownHostsReplace: (content: string) => number;
// ZMODEM（终端内 rz/sz）：接受下载 / 接受上传 / 取消。
// 返回 0 只表示「命令已投递」——进度与结果经 zmodem-event-{sessionId} 事件回报
export const quickZmodemAcceptDownload: (sessionId: string, saveDir: string) => number;
export const quickZmodemAcceptUpload: (sessionId: string, filesJson: string,
  conflictMode: string, preserveTimestamps: number) => number;
export const quickZmodemCancel: (sessionId: string) => number;
export const quickRespondSshAuth: (requestId: string, responseJson: string) => number;
export const quickRespondOtp: (requestId: string, responsesJson: string) => number;

// SFTP（结果通过 quick-sftp-* 事件返回，payload 含 requestId 用于匹配）
export const quickSftpHome: (sessionId: string) => number;
export const quickSftpList: (sessionId: string, path: string) => number;
export const quickSftpReadText: (sessionId: string, path: string) => number;
// 只读远端文件头部 maxBytes 字节（省略或 <=0 时取 512，内部上限 64 KiB），
// 大文件同样允许。结果经 quick-sftp-head 事件返回（负载含 headHex），用于按魔数识别类型。
export const quickSftpReadHead: (sessionId: string, path: string, maxBytes?: number) => number;
export const quickSftpWriteText: (sessionId: string, path: string, content: string) => number;
// 带冲突检测的文本写入：expectedMtime / expectedSize 传 -1 表示不校验，expectedHash 传空串表示不校验；
// force 传 0 时若远端已被改动，后端返回 status=conflict 而不覆盖。参数可省略（等价于强制覆盖）。
export const quickSftpWriteTextChecked: (sessionId: string, path: string, content: string,
  expectedMtime?: number, expectedSize?: number, expectedHash?: string, force?: number) => number;
export const quickSftpMkdir: (sessionId: string, path: string) => number;
export const quickSftpRm: (sessionId: string, path: string) => number;
export const quickSftpRename: (sessionId: string, from: string, to: string) => number;
export const quickSftpDownload: (sessionId: string, remotePath: string, localPath: string) => number;
export const quickSftpUpload: (sessionId: string, localPath: string, remotePath: string) => number;
// 递归目录传输（进度经 transfer-event，结果经 quick-sftp-done）
export const quickSftpDownloadDir: (sessionId: string, remotePath: string, localPath: string) => number;
// 传输控制：transferId 取自 transfer-event 负载的 id 字段
export const quickSftpPause: (transferId: string) => number;
export const quickSftpResume: (transferId: string) => number;
export const quickSftpCancel: (transferId: string) => number;
// 会话录制（完整配置）：requestJson 字段 snake_case，均可省略 ——
// base_path / path_template / mode / include_timestamps / include_io_labels /
// include_session_metadata / include_binary_transfer_payloads / rotation / existing_file_behavior / context。
// rotation: {"type":"session"} | {"type":"daily"} | {"type":"size","max_bytes":N}；
// context: { session_name, connection_id, connection_name, group_path, protocol, host, port, username }。
// 文件路径由 Rust 依 base_path + path_template 生成，轮转策略据此生效；结果同样经事件回传。
export const quickRecStartProfile: (sessionId: string, requestJson: string) => number;
export const quickRecStop: (sessionId: string) => number;
// 录制状态（JSON RecordingStatus，未在录制回空串）：录制条显示实时大小要用它 ——
// 已录字节 = writtenBytes + queuedBytes（queuedBytes 是还在内核内存缓冲里、尚未落盘的部分，
// 所以 stat 录制文件会长时间读到 0）。纯内存读，可每秒调用。
export const quickRecStatus: (sessionId: string) => string;

// 隧道（端口转发）—— tunnelJson 为 TunnelConfig JSON，结果经 tunnel-runtime 事件
export const quickTunnelStart: (tunnelJson: string) => number;
export const quickTunnelStop: (tunnelId: string) => number;

// 系统监控 / 系统信息 / 进程采样（结果经 quick-monitor / quick-sysinfo / quick-proc 事件返回）
export const quickMonitorQuery: (sessionId: string) => number;
export const quickSysinfoQuery: (sessionId: string) => number;
export const quickProcQuery: (sessionId: string) => number;

// 一次性命令执行（监控面板的进程操作：kill / renice / 端口查询）
// quick-exec → { session_id, ok, exit_status, stdout, stderr }
export const quickExecCommand: (sessionId: string, command: string) => number;

// 进程因果链（从目标 PID 向上溯源到 init）
// quick-causality → { session_id, ok, data: CausalityReport }
export const quickCausalityQuery: (sessionId: string, pid: number) => number;

// 加速卡 / 容器采集
// quick-gpu            → { session_id, ok, data: GpuOverview }
// quick-npu            → { session_id, ok, data: NpuOverview }
// quick-docker         → { session_id, ok, data: DockerOverview }（容器列表）
// quick-docker-res     → { session_id, ok, data: DockerResources }（镜像/卷/网络/Compose）
// quick-docker-inspect → { session_id, container_id, ok, data: DockerContainerDetails }
// quick-docker-compose → { session_id, ok, data: { project, services: DockerComposeService[] } }
//                        （展开单个 Compose 项目时按需拉取；project 回带用于丢弃过期结果）
// quick-docker-logs     → { session_id, container_id, chunk }（流式跟随的增量输出分片）
// quick-docker-logs-end → { session_id, container_id, ok, cancelled, error? }（流结束）
//   cancelled=true 表示本端主动停止（用户点停止 / 重开），前端应忽略；false 才是远端自己断了。
// withSize=false 走轻量采集（不带 --size，供监控栏轮询）；true 取完整数据（Docker 面板）
export const quickDockerQuery: (sessionId: string, withSize: boolean) => number;
// GPU / NPU / 容器合并为一条 SSH 通道采集（结果仍分 quick-gpu / quick-npu / quick-docker
// 事件回传）。dropbear ≤2024.85 在通道开/关交替频繁时会断言失败并 abort，
// 合并后由三次通道开关降为一次。
// sections 是分段位掩码，调用方按「用户打开了哪些监控」传入：
//   1 = GPU，2 = NPU，4 = 容器（可位或取并集）；传 0 表示三段全采。
// 只有被选中的分段会被拼进脚本执行并回传事件，未选中的分段既不耗远端时间也不产生事件，
// 因此发起方按 sections 的置位数记在途计数。加速卡 = 1|2 = 3。
export const quickAccelQuery: (sessionId: string, withSize: boolean, sections: number) => number;
export const quickDockerResourcesQuery: (sessionId: string) => number;
export const quickDockerInspectQuery: (sessionId: string, containerId: string) => number;
// configFiles：compose ls 回带的 ConfigFiles（逗号分隔的绝对路径），用于按同一份配置推导服务清单
export const quickDockerComposeServicesQuery:
  (sessionId: string, project: string, configFiles: string) => number;

// 容器日志流式跟随（docker logs -f，长连接）。start 之后必须成对调用 stop，
// 否则通道会一直挂在服务端；同一会话重复 start 会先把上一条流停掉。
// tail：首次回补的行数（<=0 时按 200 兜底）；timestamps：是否带 -t 时间戳。
export const quickDockerLogsFollowStart:
  (sessionId: string, containerId: string, tail: number, timestamps: boolean) => number;
export const quickDockerLogsFollowStop: (sessionId: string) => number;

// ─────────────────────────────────────────────────────────────────────────────
// RDP（FreeRDP 3.x 原生后端，实现见 extensions/rdp_napi.cpp）
// 会话身份 = {sessionId, generation, ownerToken}；逐帧数据不经 ArkTS：
// FreeRDP 回调 → 活动渲染器（XComponent Surface + EGL/GLES）。
// ─────────────────────────────────────────────────────────────────────────────

/** 连接状态，与 C++ ConnectionState 枚举一一对应。 */
export const enum RdpConnectionState {
  DISCONNECTED = 0,
  CONNECTING = 1,
  CONNECTED = 2,
  RECONNECTING = 3,
  ERROR = 4,
  AUTHENTICATING = 5,
}

/** 鼠标按键：0=左 1=中 2=右。 */
export const enum RdpMouseButton {
  LEFT = 0,
  MIDDLE = 1,
  RIGHT = 2,
}

/** RDP 连接参数；未提供的字段使用原生默认值。 */
export interface RdpConnectConfig {
  host: string;
  port?: number;
  username?: string;
  password?: string;
  domain?: string;
  width?: number;
  height?: number;
  colorDepth?: number;
  /** "h264" | "h265" | "auto"；默认 h264。 */
  codec?: string;
  targetServerName?: string;
  clientHostname?: string;
  multiMonitor?: boolean;
  monitorCount?: number;
  desktopScaleFactor?: number;
  deviceScaleFactor?: number;
  /** "password" | "blank_password" | "restricted_admin"。 */
  rdpAuthMode?: string;
  rdpRestrictedAdminHash?: string;
  expectedRdpCertificateFingerprintSha256?: string;
  rdpAllowUntrustedRoot?: boolean;
  rdpAllowHostMismatch?: boolean;
  rdpCertificateAllowUnpinnedOnce?: boolean;
  rdAudioEnabled?: boolean;
  rdClipboardEnabled?: boolean;
  rdDriveName?: string;
  rdDrivePath?: string;
  gatewayHost?: string;
  gatewayPort?: number;
}

/**
 * VNC（RFB）连接参数。
 *
 * host / port / width / height / password 等通用字段与 RdpConnectConfig 完全一致，
 * 其余为 VNC 专有项；未提供的字段使用原生默认值。
 */
export interface VncConnectConfig {
  host: string;
  /** 默认 5900。 */
  port?: number;
  password?: string;
  username?: string;
  width?: number;
  height?: number;
  /** "direct_tcp" | "websocket" | "repeater" | "gateway"；默认 direct_tcp。 */
  vncTransport?: string;
  vncGatewayHost?: string;
  vncGatewayPort?: number;
  vncGatewayPath?: string;
  /** TLS SNI / 证书校验名，缺省时回退到 host。 */
  vncServerName?: string;
  /** Repeater 配对模式："listen" | "connect" 等，见引擎实现。 */
  vncRepeaterMode?: string;
  vncRepeaterTarget?: string;
  /** 启用后先升级 TLS 再走 RFB（VeNCrypt / TLS 安全类型）。 */
  vncTls?: boolean;
  /** 只读模式：本机输入不下发。 */
  vncViewOnly?: boolean;
  /** 是否同步剪贴板。 */
  vncClipboardEnabled?: boolean;
  /**
   * 安全策略：
   * - "secure_only"：必须使用 TLS，明文一律拒绝（原生默认值）。
   * - "trusted_network"：可信网络下允许明文，推荐。
   * - "allow_plaintext"：显式允许明文。
   */
  vncSecurityPolicy?: string;
  vncConnectTimeoutMs?: number;
  vncAuthTimeoutMs?: number;
  vncFirstFrameTimeoutMs?: number;
  /** 画质档位："high" | "balanced" | "low" 等。 */
  vncImageQualityPreset?: string;
  /** 首选编码，例如 "zrle" | "hextile" | "raw" | "copyrect" | "auto"。 */
  vncPreferredEncoding?: string;
  /** 色深偏好，例如 "auto" | "24" | "16" | "8"。 */
  vncColorDepth?: string;
  /** 帧率上限；<=0 表示不限制。 */
  vncFrameRateLimit?: number;
  /** 已固定的服务器证书指纹（SHA-256 十六进制）。 */
  vncExpectedCertificateFingerprintSha256?: string;
}

/** VNC TLS 证书探测结果（不建立会话）。 */
export interface VncCertificateInfo {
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

/** 键事件（scancode 为 PS/2 扫描码）。 */
export interface RdpKeyEvent {
  keyCode: number;
  pressed: boolean;
}

export interface RdpRenderStats {
  paintCount: number;
  renderedPaintCount: number;
  firstPaintMs: number;
  lastPaintMs: number;
  // 负值表示该会话尚未产生对应事件
  lastRemoteUpdateAgeMs: number;
  eventLoopAgeMs: number;
  eventLoopBlockMaxUs: number;
  lastInputPostAgeMs: number;
  eventLoopTicks: number;
  networkCheckCount: number;
  networkCheckFailures: number;
  inputPostFailures: number;
  lastRenderResult: number;
  skippedPaintCount: number;
  slowRenderCount: number;
  lastRenderCostUs: number;
  lastRenderBytes: number;
  invalidEvents: number;
  invalidPixels: number;
  copiedBytes: number;
  presentationRejected: number;
  generationRejections: number;
  callbackP95Us: number;
  queueP95Us: number;
  uploadP95Us: number;
  drawP95Us: number;
  swapP95Us: number;
  pumpReplaced: number;
  pumpRejected: number;
  presentationWindowSamples: number;
  desktopWidth: number;
  desktopHeight: number;
  graphicsEpoch: number;
  desktopResizeCount: number;
  desktopResizeInProgress: boolean;
  gfxChannelConnected: boolean;
  displayControlReady: boolean;
  displayControlDisabled: boolean;
  displayRequestedWidth: number;
  displayRequestedHeight: number;
  displayEffectiveWidth: number;
  displayEffectiveHeight: number;
  displayLayoutPending: boolean;
  displayLayoutInFlight: boolean;
  displayLastResult: string;
  inputGeometryReady: boolean;
  inputGeometryAcknowledgedEpoch: number;
  inputQueueDepth: number;
  inputTextUnits: number;
  graphicsMode: string;
  [key: string]: number | boolean | string;
}

export interface RdpDisplayLayoutResult {
  accepted: boolean;
  code: string;
  message: string;
}

export interface RdpCertificateInfo {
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

export interface RdpRemoteCursor {
  sessionId: number;
  generation: number;
  protocol: string;
  shapeId: number;
  shapeSource: string;
  x: number;
  y: number;
  width: number;
  height: number;
  hotX: number;
  hotY: number;
  fallbackShape: boolean;
  protocolShapeAvailable: boolean;
  visible: boolean;
  positionAvailable: boolean;
  shapeRevision: number;
  positionRevision: number;
  visibilityRevision: number;
  rgba: Uint8Array;
}

export type RdpStateCallback = (sessionId: number, state: RdpConnectionState, message: string) => void;

/**
 * 建立 RDP 会话（异步）。host 为空或参数非法时返回负错误码。
 * @returns sessionId（>0）
 */
export const rdpConnect: (config: RdpConnectConfig) => number;

/** 关闭并销毁会话（幂等）。 */
export const rdpDisconnect: (sessionId: number) => void;

/** 查询会话当前连接状态。 */
export const rdpGetState: (sessionId: number) => RdpConnectionState;

/**
 * 把 RendererNapi 创建的渲染器绑定为当前会话的活动渲染器。
 * 必须在 rdpConnect 之后、期望上屏之前调用。
 */
export const rdpBindRenderer: (sessionId: number, rendererHandle: number) => boolean;

export const rdpSendKey: (sessionId: number, scancode: number, pressed: boolean) => void;
export const rdpSendKeyEvents: (sessionId: number, events: RdpKeyEvent[]) => number;
/** button 为 RdpMouseButton；传 -1 表示仅移动指针（hover / 拖拽移动）。 */
export const rdpSendMouse: (sessionId: number, x: number, y: number, button: number, pressed: boolean) => void;
export const rdpSendMouseWheel: (sessionId: number, x: number, y: number, delta: number) => void;
export const rdpSendText: (sessionId: number, text: string) => void;

/** 前台恢复时请求一次关键帧刷新。 */
export const rdpRequestFrameRefresh: (sessionId: number) => void;

/** 向原生确认渲染几何已就绪。 */
export const rdpAckInputGeometry: (sessionId: number, epoch: number, width: number, height: number) => boolean;

export const rdpSetClipboardText: (sessionId: number, text: string) => number;
export const rdpSetClipboardFiles: (sessionId: number, paths: string[]) => boolean;
export const rdpGetClipboardText: (sessionId: number) => string;
/**
 * VNC 专用：以**原始字节**收发远端剪贴板。
 * RFB CutText 的字符集由服务端决定（规范为 ISO-8859-1，中文服务端实际为 GB18030），
 * 走字节通道交给 ArkTS 侧按正确编码转换，避免在 napi 边界被强制按 UTF-8 解析成乱码。
 */
export const rdpSetClipboardBytes: (sessionId: number, bytes: Uint8Array) => number;
export const rdpGetClipboardBytes: (sessionId: number) => Uint8Array;
export const rdpSetClipboardEnabled: (sessionId: number, enabled: boolean) => boolean;

/** 静音/取消静音当前活动会话的远端音频。 */
export const rdpSetAudioMuted: (muted: boolean) => boolean;
export const rdpGetAudioMuted: () => boolean;

/** 连接前证书预检（不建立完整会话）。 */
export const rdpProbeCertificate: (host: string, port: number, serverName?: string) => RdpCertificateInfo;

// ─────────────────────────────────────────────────────────────────────────────
// VNC（原生 RFB 引擎）
//
// vncConnect 返回的 sessionId 与 rdpConnect 属于同一会话表，因此下面这些
// 协议无关的入口对 VNC 会话同样有效：
//   rdpBindRenderer / rdpSendKey / rdpSendMouse / rdpSendText / rdpSendMouseWheel
//   rdpRequestFrameRefresh / rdpGetRemoteCursorSnapshot / rdpSetClipboardText
//   rdpGetClipboardText / rdpGetRenderStats / rdpDisconnect / rdpGetState
//   rdpSetEventCallback / rdpRequestKeyFrame
// 仅 RDP 的显示控制（rdpRequestDisplayLayout）与音频静音在 VNC 会话上会返回
// 不支持/默认值。
// ─────────────────────────────────────────────────────────────────────────────

/**
 * 建立 VNC 会话（同步阻塞直到握手完成或超时）。
 * @returns sessionId（>0）；失败返回负错误码。
 */
export const vncConnect: (config: VncConnectConfig) => number;

/** VNC TLS 证书预检（同步，不建立会话）。 */
export const vncProbeCertificate: (
  host: string,
  port: number,
  serverName?: string,
  timeoutMs?: number
) => VncCertificateInfo;

/** 服务端上报的单台显示器矩形（桌面坐标系）。 */
export interface VncDisplayScreen {
  id: number;
  x: number;
  y: number;
  width: number;
  height: number;
  /** 是否参与当前桌面（ExtendedDesktopSize 的 active 标志）。 */
  active: boolean;
}

/**
 * VNC 多显示器布局与当前显示区域。
 *
 * VNC 服务端会把多块屏幕拼接成一块 framebuffer 推送，协议层没有「切换显示器」
 * 的客户端指令，只能本地裁剪 + 只请求目标显示器的子矩形。
 */
export interface VncDisplayInfo {
  /** 会话存在且为 VNC 会话。 */
  ok: boolean;
  connected: boolean;
  /** 服务端是否上报过 ExtendedDesktopSize（false 时 screens 为空）。 */
  layoutReported: boolean;
  /** 服务端桌面整块尺寸（拼接后的 framebuffer）。 */
  desktopWidth: number;
  desktopHeight: number;
  /** 当前显示区域（桌面坐标）。 */
  viewX: number;
  viewY: number;
  viewWidth: number;
  viewHeight: number;
  screens: VncDisplayScreen[];
}

/** 读取 VNC 会话的显示器布局与当前显示区域。 */
export const vncGetDisplayInfo: (sessionId: number) => VncDisplayInfo;

/**
 * 切换 VNC 显示区域（桌面坐标）；传整块桌面即「显示全部」。
 * 引擎本地裁剪并只向服务端请求该子矩形，切换后传输像素量按区域比例下降。
 */
export const vncSelectDisplayRegion: (
  sessionId: number,
  x: number,
  y: number,
  width: number,
  height: number
) => boolean;

export const rdpGetRenderStats: (sessionId: number) => RdpRenderStats;
export const rdpRequestDisplayLayout: (sessionId: number, width: number, height: number) => RdpDisplayLayoutResult;
export const rdpCancelDisplayLayout: (sessionId: number) => boolean;
export const rdpGetRemoteCursor: (sessionId: number, includePixels: boolean) => RdpRemoteCursor;

/** 注册连接状态事件回调（页面生命周期内只注册一次）。 */
export const rdpSetEventCallback: (cb: RdpStateCallback) => boolean;
export const rdpClearEventCallback: () => void;

// ─────────────────────────────────────────────────────────────────────────────
// XComponent + EGL/GLES 渲染器（实现见 render/gl_renderer.cpp）
// 典型调用顺序：
//   XComponent(libraryname: 'quick') → onLoad: registerNativeXComponent()
//   → onSurfaceCreated: setXComponentSurfaceId(surfaceId, w, h)
//   → initRenderer('rdpSurface', w, h) → rdpBindRenderer(sessionId, handle)
//   → onDestroy: markXComponentSurfaceDestroyed() → destroyRenderer(handle)
// ─────────────────────────────────────────────────────────────────────────────

export interface RendererViewport {
  sourceWidth: number;
  sourceHeight: number;
  surfaceWidth: number;
  surfaceHeight: number;
  viewportX: number;
  viewportY: number;
  viewportW: number;
  viewportH: number;
  transformVersion: number;
}

/**
 * 注册框架注入的 XComponent（XComponent 的 libraryname 为 'quick' 时，
 * 框架会把 OH_NATIVE_XCOMPONENT_OBJ 注入本模块 exports）。须在 XComponent onLoad 中调用。
 */
export const registerNativeXComponent: () => boolean;

/**
 * 由 ArkTS 上报 SurfaceId（XComponentController.getXComponentSurfaceId），
 * 原生据此创建 NativeWindow。这是 Surface 生命周期的唯一可信来源。
 */
export const setXComponentSurfaceId: (surfaceId: string, width: number, height: number) => boolean;

/** Surface 销毁通知，避免原生再释放已 detach 的 window。 */
export const markXComponentSurfaceDestroyed: () => void;

/**
 * 创建 GL 渲染器。
 * @returns rendererHandle（>0），失败返回负错误码
 */
export const initRenderer: (xcomponentId: string, width: number, height: number) => number;

/** 更新渲染器视口尺寸（旋转 / 画中画 / 分屏时调用）。 */
export const resizeRenderer: (handle: number, width: number, height: number) => number;

/** 画布变换（缩放 / 平移，可选）。 */
export const setRendererCanvasTransform: (handle: number, scale: number, offsetX: number, offsetY: number) => boolean;

/** 销毁渲染器并解除 owner 绑定（幂等）。 */
export const destroyRenderer: (handle: number) => void;

/** 读取当前视口元数据，供 ArkTS 坐标映射；渲染器未就绪返回 null。 */
export const getRendererViewport: (handle: number) => RendererViewport | null;
