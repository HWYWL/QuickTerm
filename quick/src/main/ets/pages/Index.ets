import { hilog } from '@kit.PerformanceAnalysisKit';
import { util } from '@kit.ArkTS';
import { KeyCode, pointer } from '@kit.InputKit';
import { inputMethod } from '@kit.IMEKit';
import { BusinessError, deviceInfo, pasteboard, zlib } from '@kit.BasicServicesKit';
import { promptAction, display, window } from '@kit.ArkUI';
import { abilityAccessCtrl, common, PermissionRequestResult } from '@kit.AbilityKit';
import { fileIo as fs, fileUri, picker } from '@kit.CoreFileKit';
import { image } from '@kit.ImageKit';
import { systemShare, harmonyShare } from '@kit.ShareKit';
import { MigrationCrypto, MigrationPayload, MergeOutcome, MIGRATION_KIND, MIGRATION_SUFFIX,
  MIGRATION_VERSION, DEFAULT_MIGRATION_PASS, mergeSessions, mergeSnippets, mergeFavorites,
  mergeHighlightRules, mergeGroups } from '../model/migration/MigrationBundle';
import { MigrationPanel } from '../view/MigrationPanel';
import { notificationManager } from '@kit.NotificationKit';
import { statistics, socket } from '@kit.NetworkKit';
import { BackgroundKeepAlive } from '../model/BackgroundKeepAlive';

import testNapi from 'libquick.so';

import { RdpDiagnosticsHud, RdpRenderStats, EMPTY_RDP_RENDER_STATS } from '../view/RdpDiagnosticsHud';
import { INPUT_EDGE } from '../view/InputEdge';

import { Session, envLabel, envTint } from '../model/Session';
import { SessionStore } from '../model/SessionStore';
import { AssetStats, CmdLineTracker, AssetStatCounts, rangeToDays,
  RANGE_SESSION, RANGE_ALL } from '../model/AssetStats';
import { CloudSyncStore } from '../model/cloud/CloudSyncStore';
import { CloudSyncEngine, SyncPayload } from '../model/cloud/CloudSyncEngine';
import { CloudCrypto } from '../model/cloud/CloudCrypto';
import { TermTab, RdpState, SysNetRow, SysFsRow, ProcRow, TunnelInfo,
  GpuOverview, NpuOverview, DockerOverview, DockerResources, DockerContainerDetails,
  DockerContainerRow, DockerComposeProjectRow, DockerComposeServiceRow,
  CausalityReport } from '../model/TermTab';
import { ScreenSegment, ScreenFrame, SftpEntry, SftpTreeNode, DiskInfo, NetCounter, idxToColor,
  setTermThemeByKey, hasTermTheme, termFgColor, HighlightRule, HlSpan,
  defaultHighlightRules, migrateHighlightRules, HL_RULES_REV, computeHighlights,
  DangerRule, defaultDangerRules, migrateDangerRules, DG_RULES_REV,
  ShortcutRowData, ShortcutGroup, UIPrefItem,
  QuickHostKeyInfo, QuickSshAuthPrompt, QuickOtpItem, QuickOtpPrompt, TransferItem, Snippet,
  DownloadJob } from '../model/Types';
import { VtTerminal } from '../model/VtTerminal';
import { SyntaxHighlighter, HlToken } from '../model/SyntaxHighlighter';
import { FormatUtil } from '../model/FormatUtil';
import { KeyEncoder } from '../model/KeyEncoder';
import { KeyBarKey, KEYBAR_DEFAULT, parseKeyBarKeys } from '../model/KeyBar';
import { T_TERM_BG, T_TERM_FG, T_BG_ROOT, T_BG_PANEL, T_BG_PANEL_ALT, T_BG_ELEVATED,
  T_BORDER_SUBTLE, T_BORDER_STRONG, T_TEXT_PRIMARY, T_TEXT_SECONDARY, T_TEXT_MUTED,
  T_ACCENT, T_SUCCESS, T_WARNING, T_DANGER, FONT_XS, FONT_S, FONT_M, RAD_XS, RAD_S,
  T_BTN_SECONDARY, T_INPUT_BG, T_BTN_NEUTRAL, BTN_TYPE, DIALOG_W_S, DIALOG_MASK,
  withAlpha, blendHex,
  DUR_BASE, DUR_PANEL, CURVE_STD, CURVE_SCROLL, SP_S, SP_XS, SP_M, SP_XL, SP_L,
  applyUiPalette, applyWallpaperSurfaceTone, isLightTone, DIALOG_MASK_LIGHT } from '../model/Theme';
import { WallpaperGlow, WallpaperPreset, wallpaperPresetOf, migrateWallpaperId,
  WALLPAPER_PRESETS, WALLPAPER_MASK_IMAGE, WALLPAPER_DEFAULT } from '../model/Wallpaper';
import { APP_THEME_DEFAULT, appThemeOf } from '../model/AppTheme';
import { APP_VERSION } from '../model/Version';
import { DialogShell } from '../view/DialogShell';
import { RedisClientDialog } from '../view/RedisClientDialog';
import { KeyBarDialog } from '../view/KeyBarDialog';
import { WelcomeView } from '../view/WelcomeView';
import { ActivityBar, ACT_SESSION, ACT_FILES, ACT_MONITOR, ACT_DOCKER,
  ACT_AI } from '../view/ActivityBar';
import { SessionDialogView } from '../view/SessionDialogView';
import { SerialLink, SerialLinkOptions, createSerialLink, isExternalSerialTransport,
  ensureBtPermission, SERIAL_TRANSPORT_BT } from '../model/serial/SerialLink';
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
import { DockerActionDialog } from '../view/DockerActionDialog';
import { DockerLogsDialog } from '../view/DockerLogsDialog';
import { DockerPanel } from '../view/DockerPanel';
import { HlRuleDialog } from '../view/HlRuleDialog';
import { SnippetsDialog } from '../view/SnippetsDialog';
import { RecordingDialog } from '../view/RecordingDialog';
import { RecStartReq, RecRotationReq, RecContextReq, RecFileEntry, REC_ROT_SIZE, REC_MODE_RAW,
  REC_MODE_TRANSCRIPT } from '../model/RecConfig';
import { AiResultDialog } from '../view/AiResultDialog';
import { AiChatPanel } from '../view/AiChatPanel';
import { PluginCenterDialog } from '../view/PluginCenterDialog';
import { AiStore } from '../model/ai/AiStore';
import { PluginStore, PLUGIN_PREF_KEY, PLUGIN_DASHBOARD, PLUGIN_DOCKER, PLUGIN_MINIMAP,
  PLUGIN_KEYBAR, PLUGIN_BATCH_EXEC, PLUGIN_SNIPPETS, PLUGIN_SSH_KEYS, PLUGIN_HOST_KEYS,
  PLUGIN_DANGER_RULES, PLUGIN_OPS_REPORT, PLUGIN_MACHINE_RECORD,
  PLUGIN_PERF_PANEL, PLUGIN_STORAGE_CLEAN, PLUGIN_PORT_USAGE,
  defaultEnabledIds, defaultPinnedIds } from '../model/Plugin';
import { KnownHostsDialog } from '../view/KnownHostsDialog';
import { ZmodemDialog } from '../view/ZmodemDialog';
import { minimapGrid, minimapLineAt, minimapLineOf, MinimapGrid } from '../model/LogMinimap';
import { AiCustomAction, AiHistoryEntry, AiSettings, AiTurn, AI_MAX_CTX_TURNS,
  AI_TOOL_MAX_ROUNDS, aiToolDefs, AI_MONITOR_TOOL_NAME, AI_CONTAINERS_TOOL_NAME,
  AI_REMOTE_DIR_TOOL_NAME, enabledAiActions, findAiAction } from '../model/ai/AiTypes';
import { AiClient, AiChatMessage, AiToolCall } from '../model/ai/AiClient';
import { HttpStream } from '../model/cloud/HttpUtil';

// ── 协议类型 / 常量 / 列表数据源（MVVM 整改 P0 从本文件抽出）────────────────
import { DOMAIN, RDP_SIDE_W, AI_FLUSH_MS,
  CONNECT_TIMEOUT_MS, CONNECT_TIMEOUT_MSG, CONNECT_CONFIG_INVALID_MSG,
  MAX_PROXY_JUMP_DEPTH } from '../common/AppConstants';
import { SftpEntryDataSource, SFTP_LIST_CACHED, SFTP_MATCH_LIMIT,
  SFTP_IMAGE_EXTS, SFTP_TEXT_EXTS, SFTP_BINARY_EXTS, SFTP_TEXT_BASENAMES,
  SFTP_IMAGE_MAX_BYTES, SFTP_IMAGE_MAX_SIDE,
  sftpExtOf, imageKindFromHead } from '../model/remote/SftpFileTypes';
import { TREND_POINTS, TREND_INTERVAL_MS, ALERT_STREAK, ALERT_DEDUP_MS, ALERT_NOTIFY_ID,
  MONITOR_INFLIGHT_MS, PROC_INFLIGHT_MS, ACCEL_INFLIGHT_MS,
  ACCEL_SEC_GPU, ACCEL_SEC_NPU, ACCEL_SEC_DOCKER, ACCEL_SEC_ACCEL, ACCEL_SNIFF_MAX_TRIES,
  RemoteSystemStats, RemoteLoadStats, RemoteCpuCoreStats, RemoteCpuStats, RemoteMemoryStats,
  RemoteNetworkStats, RemoteNetworkSummaryStats, RemoteDiskStats,
  RemoteMonitorStats } from '../model/remote/MonitorStatsTypes';
import { RedisInfo, RedisClientRow, parseRedisStatus, parseRedisClients,
  redisFailReason } from '../model/remote/RedisProtocolParser';
import { RedisClient, RedisConnOpts } from '../model/RedisClient';
import { QuickAuth, QuickPostLogin, QuickSshConfig, QuickTelnetConfig, QuickSerialConfig,
  RdpConnectCfg, RdpCertProbe, VncConnectCfg, VncCertProbe, VncScreenItem, VncDisplaySnapshot,
  EMPTY_VNC_DISPLAY, RDP_STATE_DISCONNECTED, RDP_STATE_CONNECTING, RDP_STATE_CONNECTED,
  RDP_STATE_RECONNECTING, RDP_STATE_ERROR, RDP_STATE_AUTHENTICATING,
  RDP_MOUSE_LEFT, RDP_MOUSE_MIDDLE, RDP_MOUSE_RIGHT, RDP_MOUSE_MOVE,
  RDP_WHEEL_DELTA, RDP_WHEEL_ACCUM_PX } from '../model/remote/ConnectConfigTypes';
import { EVT_CONNECTED, EVT_OUTPUT, EVT_ERROR, EVT_DISCONNECTED, EVT_SCREEN, EVT_MONITOR,
  EVT_SFTP_LIST, EVT_SFTP_TEXT, EVT_SFTP_DONE, EVT_SFTP_FILE, EVT_SFTP_DL_START,
  EVT_TERM_TEXT, EVT_TERM_LINES, EVT_SYSINFO, EVT_PROC, EVT_CWD, EVT_PROBE, EVT_TUNNEL,
  EVT_MFA_PROMPT, EVT_SFTP_HEAD,
  QuickExecResult, QuickCausalityResult, QuickTerminalOutput, QuickTransferEvent,
  QuickTunnelState, QuickTunnelConfig, DlStartInfo, TermSearchResult,
  ProbeResult, TunnelAddr, MfaPromptInfo } from '../model/remote/QuickEventTypes';
import { COL_BG, COL_SIDEBAR, COL_PANEL, COL_BORDER, COL_FG, COL_FG_DIM, COL_ACCENT,
  COL_GREEN, COL_RED, COL_TERM_FG, TERM_PAD_L, TERM_PAD_T } from '../model/remote/TerminalColors';

// ── 协议解析器（MVVM 整改 P1 从本文件抽出）─────────────────────────────────
import { parseMonitorText, parseMonitorStats, parseProcsText } from '../model/remote/MonitorProtocolParser';
import { parseSysInfoText } from '../model/remote/SysInfoProtocolParser';
import { mapTunnelRuntimeState, parseTunnelAddr, mergeTunnelEvent } from '../model/remote/TunnelProtocol';
import { parseScreenFrame, parseSegLines, segsToLine } from '../model/remote/ScreenProtocol';
import { detectOutputTable, OutputTable } from '../model/remote/OutputTableParser';
import { OpsStore, OpsDailyReport, MachineRow, TimelineDay, emptyOpsReport } from '../model/ops/OpsStore';
import { scanStorage, emptyStorageReport, StorageReport, CleanResult, cleanRecordings,
  cleanLogs, cleanRedbBackups, cleanCacheTemp, SK_REDB_BAK, SK_RECORDINGS, SK_LOGS,
  SK_CACHE, CACHE_MIN_AGE_MS } from '../model/StorageUsage';
import { samplePerfMem, emptyPerfMem, PerfMemInfo } from '../model/PerfMemory';
import { perfSnapshot, clearPerfRecords, PerfSnapshot } from '../common/Observability';
import { PortProbeRow, DnsRow, MtrHop, TlsInfoView, emptyTlsInfo, DIAG_PORTS, portService,
  parseHops, parseHostLookup, summarizePorts, fmtCertDate } from '../model/remote/NetDiagParser';
import { decodeSftpList } from '../model/remote/SftpProtocolParser';

// ── 持久化仓储（MVVM 整改 P2 从本文件抽出）────────────────────────────────
import { UiPrefsRepository } from '../model/repository/UiPrefsRepository';
import { TransferHistoryRepository } from '../model/repository/TransferHistoryRepository';

// ── 视图组件（MVVM 整改 P3 从本文件 @Builder 抽出）─────────────────────────
import { TunnelRowView } from '../view/TunnelRowView';
import { RecBarView } from '../view/RecBarView';
import { RdpCertBodyView } from '../view/RdpCertBodyView';
import { SftpHlBody } from '../view/SftpHlBody';
import { SftpPathToolbar } from '../view/SftpPathToolbar';
import { ConnDiagnosticsDialog } from '../view/ConnDiagnosticsDialog';
import { SftpLogDialog } from '../view/SftpLogDialog';
import { DangerGuardDialog } from '../view/DangerGuardDialog';
import { ImportSessionsDialog, ImportedRow } from '../view/ImportSessionsDialog';
import { DangerRulesDialog } from '../view/DangerRulesDialog';
import { OutputTableDialog } from '../view/OutputTableDialog';
import { OpsReportDialog, OPS_REPORT_SHARE_ID } from '../view/OpsReportDialog';
import { MachineRecordDialog } from '../view/MachineRecordDialog';
import { PerfPanelDialog } from '../view/PerfPanelDialog';
import { StoragePanelDialog } from '../view/StoragePanelDialog';
import { PortUsageDialog } from '../view/PortUsageDialog';
import { PortRow, PortHostOption, parsePortList, buildPortListCmd, buildPortKillCmd,
  takePortExec, newPortToken, PORT_NO_TOOL } from '../model/PortUsage';
import { DangerGuard } from '../model/DangerGuard';
import { SessionReplayDialog } from '../view/SessionReplayDialog';
import { parseReplay, ReplayTimeline } from '../model/SessionReplay';
import { SftpTreePanel } from '../view/SftpTreePanel';
import { MonitorRail, MONITOR_RAIL_W } from '../view/MonitorRail';
import { SftpFilePanel } from '../view/SftpFilePanel';

// 快捷键弹窗行/分组
// ShortcutRowData / ShortcutGroup / UIPrefItem 已移至 model/Types.ets（设置弹窗组件共用）

// Docker 命令队列里的一件工作。quick-exec 的回执不带 requestId，只能靠「单条在途」保证归属，
// 所以所有 Docker 命令都排进同一个队列串行执行；队列的存在是为了让「日志跟随轮询」
// 这类后台任务与用户点击的操作能安全共存，而不会互相抢走对方在等的回执。
interface DockerJob {
  cmd: string;
  timeoutMs: number;
  resolve: (r: QuickExecResult) => void;
}

// docker --format 模板：值里有空格/花括号，统一用单引号包住再拼进命令
const DOCKER_FMT_NAMES: string = "--format '{{.Names}}'";
const DOCKER_FMT_NET_CONTAINERS: string = "--format '{{range .Containers}}{{.Name}} {{end}}'";

// 日志跟随首次回补的行数（等价 --tail）：与一次性拉取保持一致，切到跟随时不会突然变短
const DOCKER_LOGS_TAIL: number = 200;

// 连接诊断面板里诊断日志显示的最后几行（tail 视角：看的是「刚刚发生了什么」，不是全文）
const CONN_DIAG_TAIL_LINES: number = 80;
// 端口矩阵单个端口的 TCP 握手超时：1.2 秒是「同一机房/内网足够、跨公网也可能不够」的折中；
// 再放长会让一个被丢包的地址把整轮探测拖到分钟级（串行探测，9 个端口）
const PORT_PROBE_TIMEOUT_MS: number = 1200;

// SFTP 操作日志保留的行数（环形缓冲上限；面板本身只看尾部）
const SFTP_LOG_MAX: number = 400;
// 日志正文的字符上限：Text 每帧重排整段，不封顶时跟随时长越长越卡。
// 256K 字符已远超「翻回去排查」的实际需要，只保留末尾部分。
const DOCKER_LOGS_MAX_CHARS: number = 262144;

// 把值安全地拼进远端 shell 命令：整体单引号包裹，内部的单引号按 POSIX 规则断开转义。
// 镜像名/卷名/网络名都可能带特殊字符，直拼等于把远端 shell 交给它们。
function shQuoteLocal(value: string): string {
  return "'" + value.replace(/'/g, "'\\''") + "'";
}

@Entry
@Component
struct Index {
  // 主题重绘触发：颜色 token 是 export let（见 model/Theme.ets 头部），
  // 必须靠这个观察值变化才能重建本组件、从而重新读到新色值
  @StorageProp('themeVer') themeVer: number = 0;
  private settings: RenderingContextSettings = new RenderingContextSettings(true);
  private context: CanvasRenderingContext2D = new CanvasRenderingContext2D(this.settings);
  // 分屏时右窗格的画布：分屏下两块画布各持一个上下文，绘制逻辑完全共用（见 paintPane）
  private context2: CanvasRenderingContext2D = new CanvasRenderingContext2D(this.settings);
  private decoder: util.TextDecoder = util.TextDecoder.create('utf-8');
  private encoder: util.TextEncoder = new util.TextEncoder();

  // ── 标签页 ─────────────────────────────────────────────────────────────
  // 标签仅为会话（对齐桌面版）；无标签时中栏显示空提示，从左侧选择连接
  @State tabs: TermTab[] = [];
  @State activeTabId: string = '';
  @State activeTab: TermTab = new TermTab('', 'none', '');

  // ── 分屏（左右双窗格）────────────────────────────────────────────────────
  // 两个窗格各自持有标签 id，而不是只存「活动标签 + 另一个」：窗格位置是固定的，
  // 若只记一个副标签，点右窗格时就只能把两边内容对调 —— 手感是「点哪边哪边就跳到左边」。
  // 活动标签始终是两个之一（它决定键盘输入、选区、左侧 SFTP / 监控面板），
  // 另一个窗格只做展示与点击（点它即把活动标签切过去）。
  @State splitOn: boolean = false;
  @State splitLeftId: string = '';
  @State splitRightId: string = '';
  @State splitRatio: number = 50;          // 左窗格宽度占比（%），拖动时钳制在 20–80
  @State splitDividerHover: boolean = false;
  private splitW: number[] = [0, 0];       // 两窗格画布宽（vp）
  private splitH: number[] = [0, 0];       // 两窗格画布高（vp）
  private splitDragStart: number = 50;     // 分隔条拖动起点占比
  private splitAreaW: number = 0;          // 分屏区总宽（vp），拖动换算用
  // paintFrame 的渲染目标。镜像字段（context / canvasW / canvasH / frame）在 paintPane
  // 里临时切过去再还原 —— 绘制代码一行都不用改就能同时服务两块画布。
  private drawTab: TermTab | null = null;
  private renderIdle: boolean = false;     // 正在画非活动窗格（不画选区/搜索/迷你地图）

  // ── 演示增强：按键浮层 / 输入脉冲 / 专注模式 / 主题过渡 ────────────────────
  // 按键浮层只显示**功能键与修饰键组合**，普通字符不进浮层 ——
  // 屏幕录制（教学、演示）时如果把正文也打上去，输密码的过程会被一起播出去。
  @State keyCastText: string = '';
  @State keyCastAlpha: number = 0;
  @State focusMode: boolean = false;
  @State themeVeil: number = 0;
  private keyCastTimer: number = -1;
  private themeApplyCount: number = 0;     // 首次 applyAppTheme 是启动，不该闪屏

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
  // 从其他终端工具导入（Xshell / MobaXterm / SecureCRT / WindTerm / FinalShell / Electerm）
  @State showImportSessions: boolean = false;
  // 已存在会话的 host|user|port 键，导入面板据此在预览里标出「将覆盖」
  @State importExistingKeys: string[] = [];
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
  // 主机密钥管理弹窗（known_hosts：查看 / 删除已信任的服务器主机密钥）
  @State showKnownHosts: boolean = false;
  // 插件中心弹窗（顶部工具栏 puzzle 图标入口，占原「批量命令执行」图标的位置）
  @State showPluginCenter: boolean = false;
  // 启用中的插件 id。真值是 pluginStore（默认值 + 覆盖项），这里只是给 UI 用的镜像 ——
  // @State 数组整体重新赋值才会触发刷新，写法与其余集合类状态一致。
  // 初值取「全默认」而不是空数组：留空会让首帧与存储层的判断不一致（工具栏图标先按
  // 全停用渲染），且一旦读回失败就永久停在「全停用」，用户拨一下开关三个会一起亮
  @State pluginEnabledIds: string[] = defaultEnabledIds();
  // 已固定到标题栏那一排的插件 id（真值同样在 pluginStore：已固定 + 已启用 + 可打开）。
  // 初值取「全默认的固定项」而不是空数组，理由与 pluginEnabledIds 相同：留空会让首帧
  // 少画图标、等读回存储后再补上，看起来就是一次闪动
  @State pluginPinnedIds: string[] = defaultPinnedIds();
  // 设置弹窗打开时定位到的分类（-1 = 默认「字体」；侧栏 AI 面板的「设置」置为 11 = AI 助手）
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
  // ── AI 工具调用（exec_command：AI 在当前 SSH 会话执行命令）──────────────
  // 工具循环中追加的 assistant(tool_calls) / tool 结果消息：每轮请求附在
  // buildAiMessages() 产物之后。提问入口处清空，工具循环内逐轮追加。
  private aiExtraMessages: AiChatMessage[] = [];
  // 本次提问已进行的工具轮数（防模型无限自我调用，上限 AI_TOOL_MAX_ROUNDS）
  private aiToolRounds: number = 0;
  // 正在等待 quick-exec 回执的 AI 调用（单在途：工具循环内命令串行执行）
  private aiExecWaiter: ((r: QuickExecResult) => void) | null = null;
  // 正在等待 quick-exec 回执的 Docker 写操作（单在途：用户动作天然串行）。
  // quick-exec 负载里没有 requestId，只能靠「同时只有一条命令在途」保证归属正确，
  // 所以这里与 aiExecWaiter 用同一套约定，互斥条件见 onQuickExec 的认领顺序。
  private dockerExecWaiter: ((r: QuickExecResult) => void) | null = null;
  // 正在等待 quick-exec 回执的「端口占用」命令。与上面几路不同：本插件的命令尾巴
  // 自带一枚一次性 token（见 model/PortUsage 的文件头），认领时要求回执里出现该 token ——
  // 于是它与 probe / AI / Docker 同时在途也不会互相抢走对方的回执
  //（quick-exec 的负载里没有 requestId，token 是唯一可靠的归属凭据）。
  private portExecWaiter: ((r: QuickExecResult) => void) | null = null;
  private portExecToken: string = '';
  // 正在等待 quick-exec 回执的 Docker 写操作（见上）之外，Redis 直连不走这条通道：
  // 它有自己的 RESP 客户端，回执按命令顺序认领（见 model/RedisClient.ets 的 waiters 队列）。
  // Docker 命令队列（见 DockerJob）：串行泵出，保证同一时刻只有一条在途
  private dockerQueue: DockerJob[] = [];
  private dockerJobRunning: boolean = false;
  // 正在执行写操作的 Docker 对象 id（'' = 空闲）：供列表按行显示「执行中」
  @State dockerBusyId: string = '';
  // 正在执行生命周期动作的 Compose 项目名（'' = 空闲）：与 dockerBusyId 同理，
  // 但 Compose 动作耗时更长（up -d 可能拉起镜像），需要独立的一份忙态。
  @State dockerComposeBusy: string = '';
  // AI 命令执行确认弹窗（execConfirm 开启时每条命令先经用户放行）
  @State showAiExecConfirm: boolean = false;
  @State aiExecConfirmCmd: string = '';
  private aiExecConfirmResolver: ((ok: boolean) => void) | null = null;
  @State cursorPickerOpen: boolean = false; // 光标颜色选择面板

  // ── 布局状态 ───────────────────────────────────────────────────────────
  @State showTerminal: boolean = true;
  @State fileTab: number = 0; // 0=Files 1=收藏 2=Tunnels
  @State showMonitor: boolean = false;
  // Docker 容器管理弹窗（由监控面板或右键菜单打开）
  @State showDocker: boolean = false;
  @State dockerTab: number = DockerTab.CONTAINERS;
  // 容器动作面板的目标（null = 未打开）
  @State dockerActionTarget: DockerContainerRow | null = null;
  // 容器日志弹窗：目标 + 正文 + 加载态
  @State dockerLogsTarget: DockerContainerRow | null = null;
  @State dockerLogsText: string = '';
  @State dockerLogsLoading: boolean = false;
  // 日志是否带时间戳（等价 docker logs -t）：切换后需要重开流 / 重取一次
  @State dockerLogsTimestamps: boolean = false;
  // 是否正在跟随（docker logs -f 长连接，输出分片增量追加进 dockerLogsText）
  @State dockerLogsFollow: boolean = false;
  // 跟随流所属会话：开弹窗时锁定，之后用户切了标签也只认这一条
  private dockerLogsSid: string = '';
  // 本端是否已下发 quickDockerLogsFollowStart（事件归属与「停止」都靠它判断）
  private dockerLogsStreaming: boolean = false;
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
  // 自动收起标记：串口（无远端 shell、无文件通道）/ Redis 直连（无 SFTP 通道）这类标签切过来时
  // 会自动收起右栏与文件区。切回有对应面板的协议时靠它还原，否则访问过一次后就永久收起了。
  private autoCollapsedSftp: boolean = false;
  private autoCollapsedMonitor: boolean = false;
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
  /**
   * 每个会话**各自**最后一次下发过的网格尺寸（'cols x rows'）。
   *
   * 早先这里是两个全局字段（lastSentCols/lastSentRows），它带来一个真机上撞到过的 bug：
   * 隐藏文件区（终端画布满高）后再开一条 SSH，画布几何与上一条完全相同 → 去重命中、
   * resize 被整个跳过 → 新标签的 VtTerminal 停在 80x24 默认值，而画布是满高 ——
   * 表现就是「日志只往上顶、全挤在上半部」，把文件区展开再折叠才恢复（那次高度变了，绕过了去重）。
   * 改成按会话记，新建/切换会话天然没有记录，必然下发一次。
   * 条目数受会话数约束（每条几个字节），不清理也不影响。
   */
  private lastSizeBySid: Map<string, string> = new Map();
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
  // 外部串口（USB / 蓝牙）的物理链路：key = tab.id
  private serialLinks: Map<string, SerialLink> = new Map<string, SerialLink>();
  // sessionId → tab.id 反查，用于把终端要发送的字节写回链路
  private serialTabBySid: Map<string, string> = new Map<string, string>();
  // 「测试连接」用的临时外部串口链路与待测配置（测试结束后立即释放，不挂到标签上）
  private testSerialLink: SerialLink | null = null;
  private testSerialSession: Session | null = null;

  // 终端连接看门狗（按标签 id 存，避免连点多个会话时互相覆盖）。
  // 与 ConnectingDialog 承诺的 CONNECT_TIMEOUT_MS 一致。
  private connectTimers: Map<string, number> = new Map<string, number>();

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
  // 触屏虚拟按键栏：**开关在插件中心**（PLUGIN_KEYBAR，可打开的插件，默认关闭），
  // 「显示哪些键」由该插件条目的「打开」进 KeyBarDialog 逐个勾选，结果存在这里
  @State keyBarKeys: string = KEYBAR_DEFAULT;
  @State showKeyBar: boolean = false;

  // ── 配置迁移（设置 →「配置迁移」；隔空传送「一抓一放」）──────────────────
  // 口令两端各输一次：迁移包用它派生密钥加密，所以不需要搬运本机的 .credkey
  // （那个是随机的 32 字节、只在本机，搬过去也解不开）
  @State migrationPass: string = DEFAULT_MIGRATION_PASS;
  @State migrationStatus: string = '';
  @State migrationReport: string = '';
  @State migrationBusy: boolean = false;
  @State migrationPackPath: string = '';     // 已生成的配置包（沙箱路径）
  @State migrationPackInfo: string = '';     // 包内条数摘要（界面展示）
  @State migrationSendActive: boolean = false; // 手势发送监听已注册
  @State migrationRecvActive: boolean = false; // 沙箱接收监听已注册
  @State migrationCanGesture: boolean = false; // 本机是否支持隔空传送（能力探测）
  // 常驻抓取：打开后监听常驻、配置包随配置变更自动刷新，
  // 于是**主界面直接抓放**即可，不必停在「配置迁移」页
  @State migrationGrabGlobal: boolean = true;
  private migrationRefreshTimer: number = -1;  // 配置变更后刷新配置包的防抖
  // 配置包是否已落后于当前配置：抓取那一刻据此决定要不要当场重建
  private migrationPackDirty: boolean = true;
  private migrationWindowId: number = -1;      // 注册 Share Kit 事件要的 windowId
  private migrationLastFile: string = '';      // 最近收到的包：口令补上后可再导一次
  // 注册时用的 capability 必须留着：off 时要原样传回（dataReceive 只有「带 capability」
  // 一个重载，不传 capability 的 off 根本编译不过）
  private migrationSendCap: harmonyShare.SendCapabilityRegistry = { windowId: -1 };
  private migrationRecvCap: harmonyShare.RecvCapabilityRegistry = { windowId: -1, capabilities: [] };
  // 粘滞修饰键：点按键栏上的 Ctrl/Alt 后，让**下一个键**带上修饰。
  // 不能只靠 ctrlDown：那是物理键盘的「按住」状态，软键盘没有 up 事件来复位它，
  // 一旦置上就会一直挂着。粘滞标记负责「用完即撤」
  private ctrlSticky: boolean = false;
  private altSticky: boolean = false;
  @State pasteConfirmText: string = '';        // 非空 = 多行粘贴确认弹窗待确认内容
  @State rendererFps: number = 0;              // 终端重绘帧率限制（0=自动，30/60 限帧省电）
  @State wallpaper: string = WALLPAPER_DEFAULT;  // none | 渐变预设 id（见 model/Wallpaper.ets）| color:#hex | img:* | custom
  @State wallpaperOpacity: number = 90;        // 壁纸遮罩透明度%（壁纸透过终端背景的程度）
  @State dialogOpacity: number = 30;           // 弹窗面板不透明度%（底色 alpha，叠加背景模糊）
  @State dockOpacity: number = 65;             // dock 活动栏不透明度%（独立设置）
  @State termThemeKey: string = 'github-dark';  // 终端配色主题（ANSI 16 色 + 默认前景）
  @State customWallpaperPath: string = '';     // 自定义壁纸（应用沙箱路径）
  @State wallpaperDominant: string = '#1b1d23'; // 壁纸平均主色（沉浸式蒙层基色）
  // 当前壁纸是否属于「浅色档」。表面色阶按它二选一（见 Theme.applyWallpaperSurfaceTone）：
  // 浅色壁纸得把整套表面 token 换成「浅底 + 深字」，否则插件卡片、输入框、设置里的
  // 按钮会成坨压在淡背景上。只用来判断档位有没有变，不参与渲染，故为普通成员。
  private wpLightTone: boolean = false;
  @State wallpaperPixelMap: image.PixelMap | null = null; // 自定义壁纸像素图（重启后异步加载）
  // 外观主题（设置 → 主题）：决定根背景 / 内容区 / 弹窗面板 / 侧栏的表面色。
  // 只有「百搭」主题（key: quickterm-original，即 APP_THEME_VERSATILE）使用壁纸体系
  // 与遮罩/透明度设置 —— 注意它与 APP_THEME_DEFAULT（应用默认主题）不是一个东西；
  // 其余主题固定不透明表面，壁纸不渲染、设置页也不展示那几项。
  @State appThemeKey: string = APP_THEME_DEFAULT;
  // 用户真实的面板/活动栏透明度偏好：非壁纸主题下界面强制不透明（100），
  // 偏好值暂存在这里并照常落盘，切回「百搭」主题时原样恢复。
  private dialogOpacityPref: number = 30;
  private dockOpacityPref: number = 65;
  // 壁纸蒙层色：内容三栏的半透明底色（有壁纸时壁纸从其下透出）
  @StorageProp('wallpaperTint') wallpaperTint: string = T_BG_ROOT;
  // 弹窗面板/侧栏色（跟随壁纸主色派生；由 syncWallpaperTint 写入）
  @StorageProp('dialogPanel') dialogPanel: string = COL_PANEL;
  @StorageProp('dialogSidebar') dialogSidebar: string = COL_SIDEBAR;
  // 根背景色（百搭主题 = T_BG_ROOT；其余主题 = 该主题的 canvas）
  @StorageProp('themeRootBg') themeRootBg: string = T_BG_ROOT;
  private uiPrefs: UiPrefsRepository = new UiPrefsRepository();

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
    // 纯色壁纸：它自己就是主色 —— 面板/侧栏按它派生，弹窗才不会与背景撞成两块死色
    if (this.wallpaper.startsWith('color:')) {
      return this.wallpaper.substring(6);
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

  // 壁纸体系是否生效：仅「百搭」主题支持（其余主题不使用壁纸/遮罩/透明度）
  themeHasWallpaper(): boolean {
    return appThemeOf(this.appThemeKey).supportsWallpaper;
  }

  // 磨砂主题：表面半透明 + backdrop-blur（DESIGN.md 的 backdrop-filter 规则）
  themeFrosted(): boolean {
    return appThemeOf(this.appThemeKey).frosted;
  }

  // 液态玻璃主题：在磨砂基础上再叠镜面高光（更透的表面 + 半透明白描边 + 冷色柔光）
  themeLiquidGlass(): boolean {
    return appThemeOf(this.appThemeKey).liquidGlass;
  }

  // 终端画布是否自铺不透明底色。默认 false（画布透明，背景由内容区的 wallpaperTint
  // 透出，壁纸与磨砂都依赖这一点）；置 true 的主题其终端配色是为 T_TERM_BG 设计的，
  // 不能再叠在主题表面上 —— 详见 AppTheme 接口里 solidTerminal 的说明。
  themeSolidTerm(): boolean {
    return appThemeOf(this.appThemeKey).solidTerminal;
  }

  // 主题自带的氛围背景层；无则 null（磨砂必须靠它才看得见效果）
  themeBackdrop(): WallpaperPreset | null {
    return appThemeOf(this.appThemeKey).backdrop;
  }

  private themeBackdropStops(): Array<[ResourceColor, number]> {
    const p = this.themeBackdrop();
    return p !== null ? p.stops : [['#f5f5f7', 0], ['#ffffff', 1]];
  }

  private themeBackdropGlows(): WallpaperGlow[] {
    const p = this.themeBackdrop();
    return p !== null ? p.glows : [];
  }

  /**
   * 应用外观主题：处理透明度与终端配色，再刷新表面阶梯色。
   *
   * 不支持壁纸的主题（Apple / 鸿蒙 / Win98）：透明度由主题特性决定 —— 磨砂与玻璃主题
   * 留在半透明档（见上方分支），其余强制 100（那类主题把层级建立在「表面阶梯」而非
   * 阴影/透明上）；用户原有的透明度偏好保留在 dialogOpacityPref / dockOpacityPref，
   * 切回「百搭」主题时原样恢复。
   */
  applyAppTheme(syncTermPalette: boolean = true): void {
    const theme = appThemeOf(this.appThemeKey);
    // 1) 重设颜色 token（model/Theme.ets 的 export let，实时绑定生效）
    // 2) 递增 themeVer → 所有声明了该观察值的组件重建，从而重新读到新色值
    applyUiPalette(this.appThemeKey);
    if (theme.supportsWallpaper) {
      this.dialogOpacity = this.dialogOpacityPref;
      this.dockOpacity = this.dockOpacityPref;
    } else if (theme.liquidGlass) {
      // 液态玻璃：表面比磨砂更透（磨砂 82，玻璃 68），让背后的彩色氛围底
      // 可感地透上来 —— 这正是「液态」与「磨砂」观感上的分水岭。
      this.dialogOpacity = 68;
      this.dockOpacity = 68;
    } else if (theme.frosted) {
      // 磨砂主题：面板留在 DESIGN.md 的「80% 半透明 + backdrop-blur」上
      this.dialogOpacity = 82;
      this.dockOpacity = 82;
    } else {
      this.dialogOpacity = 100;
      this.dockOpacity = 100;
    }
    AppStorage.setOrCreate('themeVer', this.themeVer + 1);
    // 主题自带终端配色：一并切换（之后仍可在「渲染 → 配色方案」里单独改）。
    // 启动恢复时不覆盖：用户可能已经把终端配色单独调过，落盘的 termThemeKey 更权威。
    if (syncTermPalette && theme.termThemeKey.length > 0) {
      this.termThemeKey = theme.termThemeKey;
      setTermThemeByKey(theme.termThemeKey);
    }
    this.syncWallpaperTint();
  }

  private syncWallpaperTint(): void {
    const theme = appThemeOf(this.appThemeKey);
    // 非壁纸主题：表面色直接取主题的表面阶梯，不透明、不参与遮罩/透明度
    if (!theme.supportsWallpaper) {
      // 磨砂 / 液态玻璃主题：内容层/面板保持半透明（背后氛围层透出 + backdrop-blur
      // 成玻璃）；其余主题固定不透明表面。液态玻璃的 alpha 再低一档，透出更多氛围色。
      const surfaceA = theme.liquidGlass ? 62 : (theme.frosted ? 78 : 100);
      const panelA = theme.liquidGlass ? 68 : (theme.frosted ? 82 : 100);
      AppStorage.setOrCreate('wallpaperTint', withAlpha(theme.surface, surfaceA));
      AppStorage.setOrCreate('dialogPanel', theme.panel);
      AppStorage.setOrCreate('dialogSidebar', theme.sidebar);
      AppStorage.setOrCreate('dialogOpacity', panelA);
      AppStorage.setOrCreate('dockOpacity', panelA);
      AppStorage.setOrCreate('themeRootBg', theme.canvas);
      // 活动栏底座色 + 「主题接管表面」标记：前者让 dock 跟着换色，
      // 后者让 DialogShell 忽略各弹窗传进来的固定面板色（那批弹窗传的是内置常数）
      AppStorage.setOrCreate('themeDockBase', theme.sidebar);
      AppStorage.setOrCreate('themeOwnsSurfaces', 1);
      // 磨砂开关：活动栏需要它决定要不要做背景模糊
      AppStorage.setOrCreate('themeFrosted', theme.frosted ? 1 : 0);
      // 液态玻璃开关：Index / DialogShell / ActivityBar 三处表面据此叠加镜面高光
      AppStorage.setOrCreate('themeLiquidGlass', theme.liquidGlass ? 1 : 0);
      // 窗口装饰风格：DialogShell / ActivityBar 据此画标题栏与描边（'' / 'win98' / 'xp' / 'hc'）
      // 全应用圆角与按钮形状在 applyUiPalette 里，不经这里
      AppStorage.setOrCreate('themeChrome', theme.chrome);
      // 弹窗蒙层：主题未指定则用默认的九成黑。玻璃主题必须换成淡蒙层 ——
      // 弹窗面板的 backdropBlur 采样的是蒙层这一层，九成黑会让玻璃采到黑、
      // 面板退化成灰卡片（详见 AppTheme.mask）
      AppStorage.setOrCreate('themeMask',
        theme.mask !== undefined && theme.mask.length > 0 ? theme.mask : DIALOG_MASK);
      return;
    }

    // ── 先定表面色阶：深色壁纸还是浅色壁纸 ────────────────────────────────
    // 淡色壁纸下若还沿用百搭那套深色表面 token，插件卡片、各弹窗的输入框、
    // 设置里的按钮与分段控件、活动栏底座会成坨压在浅底上（实测就是几块死黑）。
    // 这一步必须排在所有派生之前：下面的 tint 与面板色都以新的 token 为基准。
    const wpBase = this.wallpaperBaseColor();
    const lightTone = wpBase.length >= 7 && isLightTone(wpBase);
    applyWallpaperSurfaceTone(lightTone ? wpBase : '');
    if (lightTone !== this.wpLightTone) {
      // token 换了必须让整树重建，否则界面停在旧色（与 applyUiPalette 同一个约束）
      this.wpLightTone = lightTone;
      AppStorage.setOrCreate('themeVer', this.themeVer + 1);
    }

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
    // 弹窗面板/侧栏色：深色壁纸沿用「按主色压暗派生」（历史观感）；浅色壁纸直接取
    // 浅色档的浮层色 —— derivePanel 是 v*k+add 的恒压暗公式，用它派浅色底会得到
    // 一块深灰，在淡背景上同样是死黑。
    const panel = (wpBase.length > 0 && !lightTone)
      ? this.derivePanel(wpBase, 0.22, 14) : COL_PANEL;
    const sidebar = (wpBase.length > 0 && !lightTone)
      ? this.derivePanel(wpBase, 0.16, 10) : COL_SIDEBAR;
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
    // 根背景：百搭主题固定用根色（壁纸透出由内容区蒙层负责）
    AppStorage.setOrCreate('themeRootBg', T_BG_ROOT);
    // 活动栏底座色：百搭主题保持历史值；主题接管标记清零（弹窗仍用各自传入的面板色）
    AppStorage.setOrCreate('themeDockBase', T_BG_PANEL);
    AppStorage.setOrCreate('themeOwnsSurfaces', 0);
    AppStorage.setOrCreate('themeFrosted', 0);
    AppStorage.setOrCreate('themeLiquidGlass', 0);
    AppStorage.setOrCreate('themeChrome', '');
    // 百搭主题走壁纸，不用主题蒙层 —— 复位成历史值，免得从玻璃主题切回来时
    // 残留那层淡蒙层（弹窗会显得「不遮不挡」）。
    // 浅色档换成 35% 黑：九成黑是给深色表面配的，压在浅色面板外会黑得突兀。
    AppStorage.setOrCreate('themeMask', lightTone ? DIALOG_MASK_LIGHT : DIALOG_MASK);
    // 颜色 token 没有可插值的中间态，切主题必然是一次硬切换；
    // 用一层等于新底色的薄幕淡出把它包起来（见 flashThemeVeil）
    this.flashThemeVeil();
  }

  // 当前壁纸是否为图片类（遮罩滑条仅图片壁纸时生效；纯色壁纸无需遮罩）
  isWallpaperImage(): boolean {
    return this.wallpaper.startsWith('img:') || this.wallpaper === 'custom';
  }

  // ── 插件中心（启停 + 打开）────────────────────────────────────────────
  // 清单与默认值在 model/Plugin.ets；这里只管「读状态、落盘、按 id 分派打开」
  private pluginStore: PluginStore = new PluginStore();

  pluginOn(id: string): boolean {
    return this.pluginEnabledIds.includes(id);
  }

  private setPluginEnabled(id: string, on: boolean): void {
    if (id === PLUGIN_DANGER_RULES) {
      // 这一项就是「危险命令防护」的总开关本身，不能只改插件体系的状态：拦截逻辑
      // （guardIntercept）只认 guardEnabled，若只改了插件那一侧，就成了「插件中心显示
      // 已停用、命令却照样被拦」的假开关。下面这个函数把两侧与落盘一次做完
      this.setDangerGuardEnabled(on);
    }
    this.pluginStore.setOn(id, on);
    this.pluginEnabledIds = this.pluginStore.enabledIds();
    // 固定状态跟着重算：停用一个已固定的插件时，它必须立刻从图标栏上消失
    // （过滤规则在 PluginStore.pinnedIds 里，这里只把结果镜像到 @State 触发重绘）
    this.pluginPinnedIds = this.pluginStore.pinnedIds();
    if (this.uiPrefs.isReady()) {
      try {
        this.uiPrefs.put(PLUGIN_PREF_KEY, this.pluginStore.toJson());
        this.uiPrefs.flush();
      } catch (e) {
        hilog.error(DOMAIN, 'quickcore', 'save plugins err');
      }
    }
    // 停用某个插件时，若它对应的窗口正开着，一并收起 —— 否则界面上会留一个
    // 「已停用却还能用」的窗口，开关就显得自相矛盾
    if (!on) {
      this.closePluginSurfaces(id);
    }
  }

  /**
   * 危险命令防护的**总开关只有一个**（@State guardEnabled，落盘键 'dangerGuard'），
   * 但界面上有两个入口：插件中心那一拨、终端右键菜单那一项。两处必须写同一个值 ——
   * 否则会出现「插件中心显示已停用、右键菜单显示已开启」这种自相矛盾的状态（拦截行为
   * 只认 guardEnabled，用户按哪个为准都说不清）。
   *
   * 这里把插件体系的覆盖项对齐到 guardEnabled 并落盘（插件开关与固定共用 'plugins' 键）。
   */
  private syncGuardPluginTag(): void {
    this.pluginStore.setOn(PLUGIN_DANGER_RULES, this.guardEnabled);
    this.pluginEnabledIds = this.pluginStore.enabledIds();
    this.pluginPinnedIds = this.pluginStore.pinnedIds();
    if (this.uiPrefs.isReady()) {
      try {
        this.uiPrefs.put(PLUGIN_PREF_KEY, this.pluginStore.toJson());
        this.uiPrefs.flush();
      } catch (e) {
        hilog.error(DOMAIN, 'quickcore', 'save guard plugin tag err');
      }
    }
  }

  /** 设置危险命令防护总开关：两个入口都走这里，落盘 + 插件项对齐一处做完 */
  private setDangerGuardEnabled(on: boolean): void {
    this.guardEnabled = on;
    if (!on && this.guardCmd.length > 0) {
      // 关掉时把待确认的那条按取消处理，不留半截状态（与右键菜单入口同一约定）
      this.guardReject();
    }
    this.saveTermPrefs();
    this.syncGuardPluginTag();
  }

  /**
   * 固定 / 取消固定到左侧图标栏（插件中心方块上那颗按钮）。
   *
   * 与开关共用同一个持久化键、同一次 flush：固定与开关是同一件事的两面（未启用不能固定），
   * 拆成两个键会出现「一个写了、另一个没落盘」的半截状态。
   */
  private setPluginPin(id: string, on: boolean): void {
    this.pluginStore.setPinned(id, on);
    this.pluginPinnedIds = this.pluginStore.pinnedIds();
    // 诊断日志：插件中心那颗按钮是否真的走到了这里、以及算出的固定列表是什么。
    // 排查「点了没反应」时先看这行 —— 没有它 = 点击回调没通；有它 = 问题在界面刷新
    hilog.info(DOMAIN, 'quickcore', 'plugin pin %{public}s=%{public}s list=[%{public}s]',
      id, on ? '1' : '0', this.pluginPinnedIds.join(','));
    if (this.uiPrefs.isReady()) {
      try {
        this.uiPrefs.put(PLUGIN_PREF_KEY, this.pluginStore.toJson());
        this.uiPrefs.flush();
      } catch (e) {
        hilog.error(DOMAIN, 'quickcore', 'save plugin pins err');
      }
    }
  }

  // ── 触屏虚拟按键栏 ─────────────────────────────────────────────────────
  // 发一个键位：修饰键只置粘滞标记，其余按 bytes 直接写进 PTY。
  // 粘滞状态对**下一个按键栏按键**与**软键盘敲的键**同时生效 —— 后者走
  // onKey → encodeKey，那里读的是 this.ctrlDown/altDown，所以置标记时要一并置上
  private keyBarSend(k: KeyBarKey): void {
    if (!this.isTerminalActive() || !this.activeTab.connected) {
      this.getUIContext().getPromptAction().showToast({ message: '请先连接会话' });
      return;
    }
    if (k.modifier === true) {
      if (k.id === 'ctrl') {
        this.ctrlSticky = !this.ctrlSticky;
        this.ctrlDown = this.ctrlSticky;
      } else {
        this.altSticky = !this.altSticky;
        this.altDown = this.altSticky;
      }
      return;
    }
    if (k.bytes.length === 0) {
      return;
    }
    this.sendTermBytes(this.strBytes(k.bytes));
    this.clearStickyModifiers();
  }

  /** 粘滞修饰键用完即撤（物理键盘那侧的 3 秒超时复位仍是兜底） */
  private clearStickyModifiers(): void {
    if (this.ctrlSticky) {
      this.ctrlSticky = false;
      this.ctrlDown = false;
    }
    if (this.altSticky) {
      this.altSticky = false;
      this.altDown = false;
    }
  }

  /**
   * 危险规则落盘（每次改动即时调，见 DangerRulesDialog.onSave）。
   *
   * 存整表 JSON 而不是「只存被关掉的那些 id」：自定义规则本身也要存，两者共用一个键更简单，
   * 且与文本高亮规则（highlightRules）保持同一形状 —— 将来给规则加字段（例如「只对某类
   * 会话生效」）不用换格式，也不用写迁移。
   */
  private saveDangerRules(): void {
    if (!this.uiPrefs.isReady()) {
      return;
    }
    try {
      this.uiPrefs.put('dangerRules', JSON.stringify(this.dangerRules));
      this.uiPrefs.flush();
    } catch (e) {
    }
  }

  // 键位选择落盘（关弹窗时调一次）。与插件开关分开存：键位是「这个插件自己的配置」，
  // 而开关是插件体系的状态，两者的生命周期不一样
  private saveKeyBarKeys(): void {
    if (!this.uiPrefs.isReady()) {
      return;
    }
    try {
      this.uiPrefs.put('keyBarKeys', this.keyBarKeys);
      this.uiPrefs.flush();
    } catch (e) {
      hilog.error(DOMAIN, 'quickcore', 'save keybar keys err');
    }
  }

  // 开关与落盘都归插件体系（PLUGIN_KEYBAR）：插件中心里一个开关就够，
  // 不再有独立的偏好读写（早先那套 keyBarOn/keyBarKeys 已随设置项一起撤掉）

  // 收起某插件已经打开的窗口。只关它自己那一项，不碰其它窗口 ——
  // 批量命令执行在跑任务时故意不关（与 onBackPress 同一条约定：
  // 面板只是结果视图，收起容易被误解为「已中止」）
  private closePluginSurfaces(id: string): void {
    if (id === PLUGIN_SNIPPETS) {
      this.showSnippets = false;
    } else if (id === PLUGIN_DASHBOARD) {
      this.showDashboard = false;
    } else if (id === PLUGIN_DOCKER) {
      this.showDocker = false;
      this.activeTab.dockerInspectId = '';
    } else if (id === PLUGIN_SSH_KEYS) {
      this.showKeys = false;
    } else if (id === PLUGIN_HOST_KEYS) {
      this.showKnownHosts = false;
    } else if (id === PLUGIN_KEYBAR) {
      // 停用按键栏时把它自己的键位弹窗一并收起（与其它插件同一条约定）
      this.showKeyBar = false;
    } else if (id === PLUGIN_DANGER_RULES) {
      // 停用危险规则（= 关掉危险命令防护）时把它自己的规则弹窗一并收起
      this.showDangerRules = false;
    } else if (id === PLUGIN_OPS_REPORT) {
      // 停用战报 / 病历本时把它们的弹窗一并收起（与其它插件同一条约定）
      this.showOpsReport = false;
    } else if (id === PLUGIN_MACHINE_RECORD) {
      this.showMachineRecord = false;
    } else if (id === PLUGIN_PERF_PANEL) {
      this.showPerfPanel = false;
    } else if (id === PLUGIN_STORAGE_CLEAN) {
      this.showStoragePanel = false;
    } else if (id === PLUGIN_PORT_USAGE) {
      this.showPortUsage = false;
    }
  }

  // 打开某个插件。分派集中在这一处，插件中心只负责把 id 递过来 ——
  // 这样新增 open 类插件只需改这里，不必碰 UI
  private openPlugin(id: string): void {
    if (id === PLUGIN_BATCH_EXEC) {
      // 打开前主动重探测一次，确保离线标红状态最新（原 onBatchExec 的行为）
      const probeList = this.probeTargetList();
      if (probeList.length > 0) {
        testNapi.probeHosts(probeList);
      }
      this.showPluginCenter = false;
      this.showBatchExec = true;
    } else if (id === PLUGIN_SNIPPETS) {
      this.showPluginCenter = false;
      this.showSnippets = true;
    } else if (id === PLUGIN_DASHBOARD) {
      // 与原工具栏入口同一套动作：打开前重算快照并扫一次录像目录，保证看到的是当前数据；
      // 顺带把挂起的计数落一次盘（写盘是 5 秒合并的，见 AssetStats）
      AssetStats.flushNow();
      this.assetRefresh();
      this.showPluginCenter = false;
      this.showDashboard = true;
    } else if (id === PLUGIN_DOCKER) {
      // openDocker 自己会置 showDocker 并触发一次完整采集（面板要显示容器尺寸）
      this.showPluginCenter = false;
      this.openDocker();
    } else if (id === PLUGIN_SSH_KEYS) {
      this.showPluginCenter = false;
      this.showKeys = true;
    } else if (id === PLUGIN_HOST_KEYS) {
      this.showPluginCenter = false;
      this.showKnownHosts = true;
    } else if (id === PLUGIN_KEYBAR) {
      // 按键栏的「打开」= 键位选择弹窗（开关本身在插件中心那一拨，不在这里）
      this.showPluginCenter = false;
      this.showKeyBar = true;
    } else if (id === PLUGIN_DANGER_RULES) {
      // 危险规则的「打开」= 规则弹窗；插件开关拨的就是危险命令防护总开关（见
      // setPluginEnabled 里对 GUARD 的特殊处理），所以这里只管开弹窗
      this.showPluginCenter = false;
      this.showDangerRules = true;
    } else if (id === PLUGIN_OPS_REPORT) {
      // 战报：打开前现算一份今日快照（数据层是节流写盘的，先 flush 保证看到的是最新）
      this.showPluginCenter = false;
      this.openOpsReport();
    } else if (id === PLUGIN_MACHINE_RECORD) {
      this.showPluginCenter = false;
      this.openMachineRecord();
    } else if (id === PLUGIN_PERF_PANEL) {
      this.showPluginCenter = false;
      this.openPerfPanel();
    } else if (id === PLUGIN_STORAGE_CLEAN) {
      this.showPluginCenter = false;
      this.openStoragePanel();
    } else if (id === PLUGIN_PORT_USAGE) {
      // 打开时现算可选主机（会话可能刚连上或刚断开，不能沿用上一次的列表）
      this.showPluginCenter = false;
      this.openPortUsage();
    }
  }

  loadTermPrefs(): void {
    try {
      const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
      this.uiPrefs.open(ctx);
      this.termFontPx = this.uiPrefs.getNumber('termFontPx', 20);
      this.termLineSpacing = this.uiPrefs.getNumber('termLineSpacing', 100);
      this.termBoldNormal = this.uiPrefs.getBool('termBoldNormal', false);
      this.cursorStyle = this.uiPrefs.getString('cursorStyle', 'block');
      this.cursorColorHex = this.uiPrefs.getString('cursorColorHex', '#D4D4D4');
      this.pasteConfirmMulti = this.uiPrefs.getBool('pasteConfirmMulti', true);
      this.pasteExtraShortcuts = this.uiPrefs.getBool('pasteExtraShortcuts', true);
      // 触屏按键栏：开关走插件存储（PLUGIN_KEYBAR），键位选择另存一份 csv
      this.keyBarKeys = this.uiPrefs.getString('keyBarKeys', KEYBAR_DEFAULT);
      // 隔空传送：常驻抓取开关（默认开）。口令是内置常量，不需要用户输入，
      // 因此也没有「记住口令」这件事 —— 两端同版本即同一把密钥。
      this.migrationGrabGlobal = this.uiPrefs.getBool('migrationGrab', true);
      this.migrationPass = DEFAULT_MIGRATION_PASS;
      this.rendererFps = this.uiPrefs.getNumber('rendererFps', 0);
      const savedWallpaper = this.uiPrefs.getString('wallpaper', WALLPAPER_DEFAULT);
      // 旧纯色预设 id（light/dark/fantasy/ms）迁移为新的渐变预设
      this.wallpaper = migrateWallpaperId(savedWallpaper);
      this.wallpaperOpacity = this.uiPrefs.getNumber('wallpaperOpacity', 48);
      // 面板/活动栏透明度：先落到「用户偏好」字段，实际生效值由 applyAppTheme 决定
      // （非壁纸主题下会被强制为 100）
      this.dialogOpacityPref = this.uiPrefs.getNumber('dialogOpacity', 30);
      this.dockOpacityPref = this.uiPrefs.getNumber('dockOpacity', 65);
      this.dialogOpacity = this.dialogOpacityPref;
      this.dockOpacity = this.dockOpacityPref;
      this.appThemeKey = this.uiPrefs.getString('appThemeKey', APP_THEME_DEFAULT);
      this.termThemeKey = this.uiPrefs.getString('termThemeKey', 'github-dark');
      // 落盘的终端配色 key 可能已失效 —— 外观主题被移除时，它的配套终端配色会一起删掉。
      // 此时**不能**让 setTermThemeByKey 退回 TERM_THEMES[0]：那一套（GitHub Dark，
      // 浅灰前景）是为深色终端选的，而 appThemeKey 失效后会落到默认主题（鸿蒙浅色玻璃），
      // 结果是「浅灰字压在浅色底上」看不清。改由当前外观主题自带的终端配色决定。
      if (!hasTermTheme(this.termThemeKey)) {
        const themeTerm = appThemeOf(this.appThemeKey).termThemeKey;
        if (hasTermTheme(themeTerm)) {
          this.termThemeKey = themeTerm;
        }
      }
      setTermThemeByKey(this.termThemeKey);
      this.notifyOnDone = this.uiPrefs.getBool('notifyOnDone', true);
      // 监控阈值告警（设置面板「通知」分类）：三项默认都是 90%
      this.alertEnabled = this.uiPrefs.getBool('alertEnabled', false);
      // 早期版本 CPU 默认 85%，把「还是旧默认值」的一次性抬到 90；手调过的原样保留
      const savedAlertCpu = this.uiPrefs.getNumber('alertCpu', 90);
      this.alertCpu = savedAlertCpu === 85 ? 90 : savedAlertCpu;
      if (savedAlertCpu === 85) {
        this.uiPrefs.put('alertCpu', 90);
      }
      this.alertMem = this.uiPrefs.getNumber('alertMem', 90);
      this.alertDisk = this.uiPrefs.getNumber('alertDisk', 90);
      // 录制偏好（设置面板「录制」分类）
      this.recAutoStart = this.uiPrefs.getBool('recAutoStart', false);
      this.recRawMode = this.uiPrefs.getBool('recRawMode', false);
      this.recTimestamps = this.uiPrefs.getBool('recTimestamps', true);
      this.recIoLabels = this.uiPrefs.getBool('recIoLabels', true);
      this.recSessionMeta = this.uiPrefs.getBool('recSessionMeta', false);
      this.recRotation = this.uiPrefs.getString('recRotation', 'session');
      this.recRotationMb = this.uiPrefs.getNumber('recRotationMb', 8);
      this.recPathTemplate = this.uiPrefs.getString('recPathTemplate', '');
      // 危险命令防火墙：默认开。它只多问一次，误报的代价远小于数据被清掉
      this.guardEnabled = this.uiPrefs.getBool('dangerGuard', true);
      // 危险规则：整表落盘（含每条开关与自定义规则），首次无数据时用内置表。
      // 与文本高亮规则同一套路：rev 落后就按**新内置表**重建、但保留用户的开关状态，
      // 然后**必须 flush** —— 否则 dgRulesRev 不落盘，每次启动都重来一遍迁移，
      // 会把用户对内置规则的开关一次次抹掉。
      const savedDg = this.uiPrefs.getString('dangerRules', '');
      if (savedDg.length > 0) {
        try {
          const parsed = JSON.parse(savedDg) as DangerRule[];
          // 空表只可能是配置损坏（内置规则在界面上删不掉）：落回内置表。
          // 这条不是洁癖 —— 防火墙读配置失败若变成「规则表为空」，拦截会**静默失效**，
          // 而用户以为自己还开着防护，那是最坏的失败方式（宁可多问一次，也不能不拦）
          this.dangerRules = parsed.length > 0 ? parsed : defaultDangerRules();
        } catch (e) {
          this.dangerRules = defaultDangerRules();
        }
      } else {
        this.dangerRules = defaultDangerRules();
      }
      try {
        if (this.uiPrefs.getNumber('dgRulesRev', 1) < DG_RULES_REV) {
          this.dangerRules = migrateDangerRules(this.dangerRules);
        }
        this.uiPrefs.put('dangerRules', JSON.stringify(this.dangerRules));
        this.uiPrefs.put('dgRulesRev', DG_RULES_REV);
        this.uiPrefs.flush();
      } catch (e) {
      }
      // 文本高亮规则：首次无数据时写入预设
      const savedHl = this.uiPrefs.getString('highlightRules', '');
      if (savedHl.length > 0) {
        try {
          this.highlightRules = JSON.parse(savedHl) as HighlightRule[];
        } catch (e) {
          this.highlightRules = defaultHighlightRules();
          }
      } else {
        this.highlightRules = defaultHighlightRules();
      }
      // 预设规则改版迁移：规则是持久化的，只改 Types.defaultHighlightRules 对老用户
      // 不生效（上面优先读的就是落盘那份）。rev 落后时按新预设表重建内置规则，同时保留
      // 用户对各条的开关状态与全部自定义规则（见 migrateHighlightRules）。
      // 迁移后**必须 flush**：否则 hlRulesRev 不落盘，每次启动都重来一遍，
      // 会把用户对内置规则的改名/改色/改正则一次次抹掉。
      try {
        if (this.uiPrefs.getNumber('hlRulesRev', 1) < HL_RULES_REV) {
          this.highlightRules = migrateHighlightRules(this.highlightRules);
        }
        this.uiPrefs.put('highlightRules', JSON.stringify(this.highlightRules));
        this.uiPrefs.put('hlRulesRev', HL_RULES_REV);
        this.uiPrefs.flush();
      } catch (e) {
      }
      // 插件开关：存的是「与默认值不同的项」，key 不存在 = 全部走清单默认值。
      // 这两行是「重启后恢复插件状态」的唯一入口，必须在 loadTermPrefs 里 ——
      // 缺了它 enabledIds() 就只能按默认值重算，表现为「拨一下开关三个插件一起亮」
      this.pluginStore.load(this.uiPrefs.getString(PLUGIN_PREF_KEY, ''));
      this.pluginEnabledIds = this.pluginStore.enabledIds();
      // 图标栏上的固定项：同一份存储，读回时一并还原（少了这行，重启后固定全丢）
      this.pluginPinnedIds = this.pluginStore.pinnedIds();
      // 「危险规则」插件的开关就是危险命令防护的总开关，两个入口写同一个值。这里按刚读出的
      // guardEnabled 对齐一次插件标签：老用户可能只用过终端右键菜单关掉防护，那样插件
      // 存储里没有任何覆盖项、插件中心会按 defaultOn 显示成「已启用」，与右键菜单矛盾。
      this.syncGuardPluginTag();
      // 诊断日志：规则表读出来几条、总开关是开是关。排查「规则改了没生效 / 防护像没开」
      // 时先看这行 —— 没有它 = loadTermPrefs 没跑到这里
      hilog.info(DOMAIN, 'quickcore', 'danger rules: %{public}d enabled=%{public}d guard=%{public}s',
        this.dangerRules.length,
        this.dangerRules.filter((r: DangerRule): boolean => r.enabled).length,
        this.guardEnabled ? 'on' : 'off');
      // 三栏折叠状态持久化（默认都展开显示）
      this.sidebarCollapsed = this.uiPrefs.getBool('sidebarCollapsed', false);
      // 左侧功能栏停留页（默认「会话」）
      this.activityTab = this.uiPrefs.getString('activityTab', ACT_SESSION);
      // 迁移：容器页已从左侧功能栏移到工具栏（见 TabBarView.onDocker）。历史偏好里
      // 可能还存着 'docker'，不回退的话侧栏会落进没有匹配分支的空白态。
      if (this.activityTab === ACT_DOCKER) {
        this.activityTab = ACT_SESSION;
      }
      this.monitorCollapsed = this.uiPrefs.getBool('monitorCollapsed', false);
      // 加速卡 / 容器监控开关（默认关：要用的用户在设置里自行打开，打开后首轮自动探测）
      this.accelMonitorEnabled = this.uiPrefs.getBool('accelMonitor', false);
      this.containerMonitorEnabled = this.uiPrefs.getBool('containerMonitor', false);
      this.sftpCollapsed = this.uiPrefs.getBool('sftpCollapsed', false);
      this.customWallpaperPath = this.uiPrefs.getString('customWallpaperPath', '');
      // 外观偏好恢复完成后再应用主题（内部会刷新蒙层/弹窗派生色，否则启动时
      // 蒙层为不透明根色，壁纸被盖住）。不覆盖已落盘的终端配色。
      this.applyAppTheme(false);
    } catch (e) {
      hilog.error(DOMAIN, 'quickcore', 'loadTermPrefs err: %{public}s', JSON.stringify(e));
    }
  }

  saveTermPrefs(): void {
    if (!this.uiPrefs.isReady()) {
      return;
    }
    try {
      this.uiPrefs.put('termFontPx', this.termFontPx);
      this.uiPrefs.put('termLineSpacing', this.termLineSpacing);
      this.uiPrefs.put('termBoldNormal', this.termBoldNormal);
      this.uiPrefs.put('cursorStyle', this.cursorStyle);
      this.uiPrefs.put('cursorColorHex', this.cursorColorHex);
      this.uiPrefs.put('pasteConfirmMulti', this.pasteConfirmMulti);
      this.uiPrefs.put('pasteExtraShortcuts', this.pasteExtraShortcuts);
      this.uiPrefs.put('rendererFps', this.rendererFps);
      this.uiPrefs.put('wallpaper', this.wallpaper);
      this.uiPrefs.put('wallpaperOpacity', this.wallpaperOpacity);
      // 透明度落盘的是「用户偏好」而非当前生效值：非壁纸主题下生效值被强制为
      // 100（设置页也不展示该项），把 100 写回去会让用户切回百搭主题时丢掉原偏好。
      if (this.themeHasWallpaper()) {
        this.dialogOpacityPref = this.dialogOpacity;
        this.dockOpacityPref = this.dockOpacity;
      }
      this.uiPrefs.put('dialogOpacity', this.dialogOpacityPref);
      this.uiPrefs.put('dockOpacity', this.dockOpacityPref);
      this.uiPrefs.put('appThemeKey', this.appThemeKey);
      this.uiPrefs.put('termThemeKey', this.termThemeKey);
      this.uiPrefs.put('notifyOnDone', this.notifyOnDone);
      this.uiPrefs.put('alertEnabled', this.alertEnabled);
      this.uiPrefs.put('alertCpu', this.alertCpu);
      this.uiPrefs.put('alertMem', this.alertMem);
      this.uiPrefs.put('alertDisk', this.alertDisk);
      this.uiPrefs.put('recAutoStart', this.recAutoStart);
      this.uiPrefs.put('recRawMode', this.recRawMode);
      this.uiPrefs.put('recTimestamps', this.recTimestamps);
      this.uiPrefs.put('recIoLabels', this.recIoLabels);
      this.uiPrefs.put('recSessionMeta', this.recSessionMeta);
      this.uiPrefs.put('recRotation', this.recRotation);
      this.uiPrefs.put('recRotationMb', this.recRotationMb);
      this.uiPrefs.put('recPathTemplate', this.recPathTemplate);
      this.uiPrefs.put('dangerGuard', this.guardEnabled);
      this.uiPrefs.put('sidebarCollapsed', this.sidebarCollapsed);
      this.uiPrefs.put('activityTab', this.activityTab);
      // 串口 / Redis 直连这类「没有对应面板」的标签会自动收起右栏与文件区，但那是跟着标签走的
      // 临时布局、不是用户意图，落盘时按「展开」存：否则下次启动打开 SSH，文件区会莫名处于
      // 收起状态（用户上一次不过是访问过一个串口标签）。
      this.uiPrefs.put('monitorCollapsed', this.autoCollapsedMonitor ? false : this.monitorCollapsed);
      this.uiPrefs.put('accelMonitor', this.accelMonitorEnabled);
      this.uiPrefs.put('containerMonitor', this.containerMonitorEnabled);
      this.uiPrefs.put('sftpCollapsed', this.autoCollapsedSftp ? false : this.sftpCollapsed);
      this.uiPrefs.put('customWallpaperPath', this.customWallpaperPath);
      // 隔空传送：常驻抓取开关（口令是内置常量，无需落盘）
      this.uiPrefs.put('migrationGrab', this.migrationGrabGlobal);
      this.syncWallpaperTint();
      this.uiPrefs.flush();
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
    // 日志跟随是一条常驻远端通道，销毁后不关会一直挂在服务端
    this.stopDockerLogsFollow();
    // 连接看门狗同样不能留：销毁后回调里访问组件状态已无意义
    this.clearConnectWatchdog();
    if (this.diagDumpTimer !== -1) {
      clearTimeout(this.diagDumpTimer);
      this.diagDumpTimer = -1;
    }
    // 资产统计是 5 秒合并写盘的，退出前强制落一次，避免丢掉最后一小段计数
    AssetStats.flushNow();
    // 运维事件/战报同样是节流写盘：退出前落一次，否则最后几分钟的连接与命令会丢
    OpsStore.flushNow();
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
      // SSH 断线诊断日志的沙盒路径（hdc 读不到，断线时由 dumpDiagLogOnce 转写进 hilog）
      this.diagLogPath = ctx.filesDir + '/logs/ssh-diag.log';
      // ── quickterm 真机验证：填入真实主机信息后取消注释即可测试 SSH 闭环 ──
      // this.quickTest('192.168.1.10', 22, 'root', 'your-password');
      this.sessions = SessionStore.load(ctx);
      // 资产大盘统计：装载历史分桶（登录 / 命令），供「资产」弹窗按区间聚合
      AssetStats.init(ctx);
      // 运维事件与战报：装载 30 天内的事件明细与按天聚合（病历本 / 每日战报两个插件用）。
      // 与 AssetStats 分两个键：那一层刻意只存计数、不存主机维度（见其文件头的隐私边界）
      OpsStore.init(ctx);
      this.extraGroups = SessionStore.loadExtraGroups(ctx);
      this.collapsedGroups = SessionStore.loadCollapsed(ctx);
      this.loadTermPrefs();
      if (this.wallpaper === 'custom') {
        this.loadWallpaperPixelMap(); // 重启后异步恢复自定义壁纸
      }
      // 主机在线探测：侧栏红绿点（超时 3s，逐条 EVT_PROBE 回报）
      // 跳板机会话不可直连，不参与探测（其状态由连接结果驱动）
      const probeList = this.probeTargetList();
      if (probeList.length > 0) {
        testNapi.probeHosts(probeList);
      }
      // 传输记录启动即加载：设置-下载分类无需先点文件模块「记录」
      this.loadTransfers();
      this.loadSnippets();
      this.loadFavorites();
      // 隔空传送：能力探测只做一次（本机能力集在运行期不会变）
      this.migrationCanGesture = this.detectMigrationCapability();
      // 默认开启「主界面直接抓放」：启动就把配置包备好、监听挂上，
      // 于是主界面随手一抓就能发，不必先去设置页
      if (this.migrationGrabGlobal) {
        this.buildMigrationPack();
        this.armMigration();
      }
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
    // 启动自检：已信任的主机密钥条数。低噪声一条 —— 连接卡在「主机密钥已变更」时，
    // 先看这行就知道是不是本机存着旧记录（要清理去插件中心的「主机密钥」）
    try {
      const khText = testNapi.quickKnownHostsExport();
      let khCount = 0;
      for (const line of khText.split('\n')) {
        if (line.trim().length > 0) {
          khCount++;
        }
      }
      hilog.info(DOMAIN, 'quickcore', 'known_hosts loaded: %{public}d', khCount);
    } catch (e) {
      hilog.error(DOMAIN, 'quickcore', 'known_hosts export err: %{public}s', JSON.stringify(e));
    }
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
        this.getUIContext().getFocusController().requestFocus(this.termAreaId());
      }
    }, 2000);
    setTimeout((): void => {
      if (this.isTerminalActive()) {
        this.getUIContext().getFocusController().requestFocus(this.termAreaId());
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
            active.localHistoryUp = active.localHistoryUp.concat(Math.min(1e6, upRate)).slice(-60);
            }
          this.statPrev = [rx, tx];
          this.statPrevTick = now;
        });
      });
    }, 5000);
    // 远端运行状态轮询：活动标签每 2s 采监控、每 3s 采进程（监控栏展开时）。
    // 数据直接写入 tab 的一级属性，MonitorPanel 经 @ObjectLink 直读自动刷新。
    this.monitorTimer = setInterval((): void => {
      // 长时任务兜底对齐（幂等，状态最多 2s 收敛）。必须放在下面所有早退守卫**之前**：
      // 监控栏折叠、传输进行中、非终端标签都会让守卫直接 return，保活就跟着漏掉了
      this.syncKeepAlive();
      const t = this.activeTab;
      // Redis 直连会话必须在这道守卫**之前**处理：它没有 native session（sessionId 恒为空），
      // 会被下面那句直接挡掉。它也不参与监控/进程/加速卡那几路采集，只需一次 RESP 查询。
      if (t.redis !== null) {
        const nowR = Date.now();
        const busy = t.redisQuerying && nowR - t.lastRedisQuery < 10000;
        if (t.connected && !busy && nowR - t.lastRedisQuery >= 5000) {
          t.redisQuerying = true;
          t.lastRedisQuery = nowR;
          t.redis.queryInfo();
          // 客户端列表与 INFO 同轮发出：同一条连接、FIFO 回执，不额外开通道也不加频率
          t.redis.queryClients();
        }
        return;
      }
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

  // 本会话是不是 Redis 直连会话：决定右栏那张卡显不显示
  private redisSectionVisible(): boolean {
    const s = this.activeTab.session;
    return s !== null && s.proto === 'redis';
  }

  // 右栏点了哪个客户端连接（'' = 没打开详情弹窗）。
  // 走 AppStorage 广播而不是逐层传回调：详情弹窗必须挂在**页面**层（侧栏只有 200 多宽，
  // 弹窗放进去会被裁掉），而页面与面板之间隔着 MonitorRail / MonitorDialog 两层 ——
  // 广播少改三处，也不会出现「漏传一处就整条链路静默失效」。
  @StorageLink('redisClientSel') redisClientSel: string = '';
  // 上一次拿到的那行：按 id 找不到时（连接刚断开、刚好错过一轮轮询）退回它，
  // 免得详情弹窗内容突然空掉
  private redisClientLast: RedisClientRow | null = null;

  private redisClientRow(): RedisClientRow {
    for (const c of this.activeTab.redisClients) {
      if (c.id === this.redisClientSel) {
        this.redisClientLast = c;
        return c;
      }
    }
    const last = this.redisClientLast;
    return last === null ? new RedisClientRow() : last;
  }

  /**
   * 发起 Redis 连接。
   *
   * **不走 native**：没有 native session、没有 sessionId，连接与 RESP 协议都在
   * model/RedisClient.ets 里，输出喂给 VtTerminal（终端只是渲染面）。
   * 因此这里要自己把「连上之后」该做的事做全：撤看门狗、置状态、收起连接中弹窗。
   *
   * 两条路：直连，或经跳板机（先在那台 SSH 会话上开一条本地转发，再连 127.0.0.1）。
   */
  private startRedisConnect(tab: TermTab): void {
    const s = tab.session;
    if (s === null) {
      return;
    }
    const port = parseInt(s.port);
    const target = isNaN(port) || port <= 0 ? 6379 : port;
    if (s.redisJumpSessionId !== '') {
      this.startRedisViaJump(tab, s, target);
      return;
    }
    this.redisConnectDirect(tab, s, s.host, target);
  }

  /**
   * 经跳板机：借 native 现成的**本地转发（-L）**把「目标 host:port」转到本机，再照常连
   * 127.0.0.1 —— Redis 侧完全不碰 SSH，跳板链由那台 SSH 会话自己承担
   * （它的 proxy_jump 在 native 是递归串联的，所以「跳板机的跳板机」也自动成立）。
   *
   * 这是选择「不把 Redis 做进 native」之后，经跳板机仍然可行的那条路：
   * 转发是 native 早已实现的能力，这里只负责「起转发 → 等就绪 → 连本机」。
   */
  private startRedisViaJump(tab: TermTab, s: Session, target: number): void {
    const jump = this.sessions.find((x: Session): boolean => x.id === s.redisJumpSessionId);
    if (jump === undefined) {
      this.redisFail(tab, '跳板机会话不存在（可能已被删除）');
      return;
    }
    const cfg = this.buildSshConfig(jump, tab.id);
    if (cfg === null) {
      this.redisFail(tab, '跳板机配置无效（私钥读取失败，或跳板机成环）');
      return;
    }
    // 本地监听端口取随机高位端口：被占的话 native 会回隧道错误，提示里能带出来
    // （比钉一个固定端口、撞车后静默失败要好）
    const listenPort = 20000 + Math.floor(Math.random() * 20000);
    const tunnelId = 'redis-jump-' + tab.id;
    tab.redisTunnelId = tunnelId;
    tab.redisTunnelPort = listenPort;
    tab.redisTunnelState = 'starting';
    const tunnelCfg: QuickTunnelConfig = {
      id: tunnelId,
      name: 'Redis ' + s.host + ':' + target,
      tunnel_type: 'local',
      connection_id: tab.id,
      listen_port: listenPort,
      target_host: s.host,
      target_port: target,
      bind_localhost: true
    };
    try {
      testNapi.quickTunnelStart(JSON.stringify({ ssh: cfg, tunnel: tunnelCfg }));
    } catch (e) {
      hilog.error(DOMAIN, 'quickcore', 'redis tunnel start threw: %{public}s', JSON.stringify(e));
      this.redisFail(tab, '跳板机转发启动失败');
      return;
    }
    // 兜底：隧道迟迟不就绪不能让「连接中」一直转下去（正常 1 秒内就回 running）
    setTimeout((): void => {
      if (tab.redisTunnelState === 'starting' && tab.redis === null) {
        this.stopRedisTunnel(tab);
        this.redisFail(tab, '经跳板机转发超时（12 秒内未就绪）');
      }
    }, 12000);
  }

  /** 直连（或经已就绪的本地转发）：建 RESP 客户端并装配回调 */
  private redisConnectDirect(tab: TermTab, s: Session, host: string, port: number): void {
    const opts: RedisConnOpts = {
      host: host,
      port: port,
      username: s.user.trim(),
      password: s.password,
      mode: s.redisMode === 'cluster' ? 'cluster' : 'standalone'
    };
    const c = new RedisClient(opts);
    tab.redis = c;
    c.onText = (t: string): void => {
      this.redisAppend(tab, t);
    };
    c.onInfo = (text: string, err: string): void => {
      this.applyRedisInfo(tab, text, err);
    };
    c.onClients = (text: string, err: string): void => {
      this.applyRedisClients(tab, text, err);
    };
    c.onReady = (): void => {
      this.clearConnectWatchdog(tab.id);
      tab.connected = true;
      tab.status = '已连接';
      // Redis 不产生 native 的 EVT_CONNECTED，所以「经跳板机的会话」在这里自己标绿 ——
      // 漏掉这句，选了跳板机的 Redis 就永远没有绿点（它也不参与直连探测）。
      // 直连会话此调用为空操作（红绿点仍由探测决定）。
      this.markJumpSessionOnline(tab.session, true);
      if (tab.id === this.activeTabId) {
        this.status = tab.status;
      }
      this.showConnecting = false;
      this.tabs = this.tabs.slice();
    };
    c.onFail = (msg: string): void => {
      this.redisFail(tab, msg);
    };
    c.onClosed = (reason: string): void => {
      this.redisClosed(tab, reason);
    };
    c.connect();
  }

  /** Redis 连接失败：撤看门狗、写终端、必要时弹失败框（直连与经跳板机共用一条） */
  private redisFail(tab: TermTab, msg: string): void {
    this.clearConnectWatchdog(tab.id);
    tab.connected = false;
    tab.status = '连接失败';
    // 与 SSH 侧同规矩：经跳板机的会话由连接结果标点（直连会话为空操作）
    this.markJumpSessionOnline(tab.session, false);
    // 失败原因同时写进终端与失败弹窗：终端里那份不会消失，便于回看
    this.redisAppend(tab, msg + '\r\n');
    if (tab.id === this.activeTabId) {
      this.status = tab.status;
    }
    if (this.showConnecting) {
      this.showConnecting = false;
      this.connectFailMsg = msg;
      this.showConnectFail = true;
    }
    this.tabs = this.tabs.slice();
  }

  private redisClosed(tab: TermTab, reason: string): void {
    tab.connected = false;
    tab.status = '已断开';
    this.redisAppend(tab, '\r\n' + reason + '\r\n');
    if (tab.id === this.activeTabId) {
      this.status = tab.status;
    }
    this.tabs = this.tabs.slice();
  }

  /** 停掉经跳板机的那条本地转发（断开 / 关标签都要调，否则会一直挂在跳板机会话上） */
  private stopRedisTunnel(tab: TermTab): void {
    if (tab.redisTunnelId === '') {
      return;
    }
    const id = tab.redisTunnelId;
    tab.redisTunnelId = '';
    tab.redisTunnelState = '';
    try {
      testNapi.quickTunnelStop(id);
    } catch (e) {
      hilog.error(DOMAIN, 'quickcore', 'stopRedisTunnel threw: %{public}s', JSON.stringify(e));
    }
  }

  // ── 「测试连接」用的临时转发 ────────────────────────────────────────────────
  // 测试没有标签页可挂，所以转发单独登记回调。同一时刻只允许一个测试在跑
  // （testSession 里挡着），因此一个字段就够。
  private redisTestTunnelId: string = '';
  private redisTestTunnelCb: ((ready: boolean, msg: string) => void) | null = null;

  /**
   * 探一条 Redis 连接（直连的地址，或经转发后的本机端口）：建客户端 → 握手 → 立刻关掉。
   * 与正式连接用**同一个** RedisClient，所以「测通了」就等于正式连接能通。
   */
  private redisProbe(host: string, port: number, s: Session, viaJump: boolean,
    resolve: (v: string) => void): void {
    const probe = new RedisClient({
      host: host,
      port: port,
      username: s.user.trim(),
      password: s.password,
      mode: s.redisMode === 'cluster' ? 'cluster' : 'standalone'
    });
    let settled = false;
    probe.onReady = (): void => {
      if (!settled) {
        settled = true;
        probe.close();
        resolve(viaJump ? '连接成功（经跳板机）' : '连接成功');
      }
    };
    probe.onFail = (msg: string): void => {
      if (!settled) {
        settled = true;
        probe.close();
        resolve('连接失败：' + msg);
      }
    };
    probe.onClosed = (): void => {
      if (!settled) {
        settled = true;
        resolve('连接失败：已被对端关闭');
      }
    };
    probe.connect();
  }

  /**
   * 经跳板机的「测试连接」：与正式连接**同一条路** —— 先起临时转发，转发就绪后再探
   * 本机端口，探完立刻撤掉转发。
   *
   * 为什么必须这么做：测试若只走直连分支，而目标只有经跳板机才可达，就会得出
   * 「测试说连不上、保存后却能连上」这种自相矛盾的结论。探针与正式路径不一致，
   * 比没有探针更糟 —— 它会把人引向错误的排查方向（去查密码、查实例）。
   */
  private redisTestViaJump(s: Session, target: number, resolve: (v: string) => void): void {
    const jump = this.sessions.find((x: Session): boolean => x.id === s.redisJumpSessionId);
    if (jump === undefined) {
      resolve('连接失败：跳板机会话不存在（可能已被删除）');
      return;
    }
    // 占位 connection_id：这条转发只服务于本次测试，不需要与任何标签关联
    const cfg = this.buildSshConfig(jump, 'redis-probe');
    if (cfg === null) {
      resolve('连接失败：跳板机配置无效（私钥读取失败，或跳板机成环）');
      return;
    }
    const listenPort = 20000 + Math.floor(Math.random() * 20000);
    const tunnelId = 'redis-probe-' + Date.now();
    this.redisTestTunnelId = tunnelId;
    let settled = false;
    const finish = (msg: string): void => {
      if (settled) {
        return;
      }
      settled = true;
      this.redisTestTunnelId = '';
      this.redisTestTunnelCb = null;
      try {
        testNapi.quickTunnelStop(tunnelId);
      } catch (e) {
        hilog.info(DOMAIN, 'quickcore', 'probe tunnel stop err');
      }
      resolve(msg);
    };
    this.redisTestTunnelCb = (ready: boolean, msg: string): void => {
      if (!ready) {
        finish('连接失败：经跳板机转发失败（' + msg + '）');
        return;
      }
      this.redisProbe('127.0.0.1', listenPort, s, true, (m: string): void => {
        finish(m);
      });
    };
    const tunnelCfg: QuickTunnelConfig = {
      id: tunnelId,
      name: 'Redis 测试 ' + s.host + ':' + target,
      tunnel_type: 'local',
      connection_id: 'redis-probe',
      listen_port: listenPort,
      target_host: s.host,
      target_port: target,
      bind_localhost: true
    };
    try {
      testNapi.quickTunnelStart(JSON.stringify({ ssh: cfg, tunnel: tunnelCfg }));
    } catch (e) {
      hilog.error(DOMAIN, 'quickcore', 'probe tunnel start threw: %{public}s', JSON.stringify(e));
      finish('连接失败：跳板机转发启动失败');
      return;
    }
    // 兜底：转发迟迟不就绪不能让测试一直转下去（正式连接里有同样的 12 秒兜底）
    setTimeout((): void => {
      finish('连接失败：经跳板机转发超时（12 秒内未就绪）');
    }, 12000);
  }

  /**
   * 往终端写文本：与 native 输出事件（terminal-output-{sid}）落地的是同一套三步 ——
   * 写 VT、取帧、仅活动标签重绘。**三步都不能省**：屏幕内容完全由 VtTerminal 决定。
   */
  private redisAppend(tab: TermTab, text: string): void {
    if (tab.vt === null || text.length === 0) {
      return;
    }
    tab.vt.write(text);
    const frame = tab.vt.getFrame();
    tab.frame = frame;
    if (tab.id === this.activeTabId) {
      this.frame = frame;
    }
    // 分屏时非活动窗格就在屏幕上，它的输出同样要重绘
    if (this.isVisibleTab(tab.id)) {
      this.scheduleDraw();
    }
  }

  /** 右栏指标落地：解析成功则刷新数值，失败则记住人话原因 */
  private applyRedisInfo(tab: TermTab, text: string, err: string): void {
    const s = tab.session;
    tab.redisQuerying = false;
    if (text.length === 0) {
      tab.redisInfo = null;
      tab.redisErr = redisFailReason(err, '');
      this.tabs = this.tabs.slice();
      return;
    }
    const info: RedisInfo | null = parseRedisStatus(text, s === null ? 'standalone' : s.redisMode);
    if (info === null) {
      tab.redisInfo = null;
      tab.redisErr = err.length > 0 ? redisFailReason(err, '') : '未取到数据';
    } else {
      tab.redisInfo = info;
      tab.redisErr = '';
      this.updateRedisCpu(tab, info);
    }
    this.tabs = this.tabs.slice();
  }

  /**
   * Redis 的 CPU 占用率。
   *
   * INFO 只给**累计** CPU 秒（used_cpu_sys + used_cpu_user），单次采样算不出占用率 ——
   * 必须用两次采样之间的增量除以真实间隔。首次采样没有基准，按「未知」(-1) 显示，
   * 而不是显示 0：0 会被读成「不占 CPU」，与「还没测出来」是两件事。
   * 结果按「占满一个核」为 100% 折算并封顶（Redis 主线程模型下通常远低于 100）。
   */
  private updateRedisCpu(tab: TermTab, info: RedisInfo): void {
    const now = Date.now();
    if (tab.redisCpuPrevAt > 0 && info.cpuSec >= 0 && tab.redisCpuPrevSec >= 0) {
      const dtSec = (now - tab.redisCpuPrevAt) / 1000;
      if (dtSec > 0.5) {
        const usedSec = info.cpuSec - tab.redisCpuPrevSec;
        tab.redisCpuPct = usedSec <= 0 ? 0 : Math.min(100, Math.round(usedSec / dtSec * 100));
      }
    } else {
      tab.redisCpuPct = -1;
    }
    if (info.cpuSec >= 0) {
      tab.redisCpuPrevSec = info.cpuSec;
      tab.redisCpuPrevAt = now;
    }
  }

  /**
   * 右栏「客户端」一块落地（CLIENT LIST）—— 它是 Redis 会话下「进程」那一块的替代物。
   *
   * 排序与截断照进程区的取舍：连接数可能上千，整屏铺没有意义。按 omem（输出缓冲占用）
   * 降序、同值再按 idle 升序，只留前 18 行 —— omem 大的那几条才是要看的问题连接
   * （客户端不读数据、把 Redis 内存吃爆，就是从这个数字开始的）。
   * 我们自己那条采集连接也照实留着（cmd=client|list），不做过滤。
   */
  private applyRedisClients(tab: TermTab, text: string, err: string): void {
    if (text.length === 0) {
      tab.redisClients = [];
      tab.redisClientsErr = redisFailReason(err, '');
      this.tabs = this.tabs.slice();
      return;
    }
    const limit = 18;
    const rows: RedisClientRow[] = parseRedisClients(text);
    rows.sort((a: RedisClientRow, b: RedisClientRow): number => {
      if (a.omem !== b.omem) {
        return b.omem - a.omem;
      }
      return a.idle - b.idle;
    });
    tab.redisClients = rows.slice(0, limit);
    tab.redisClientsErr = '';
    this.tabs = this.tabs.slice();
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
    // 侧栏 AI 对话页也是输入层：连上 SSH 后定时器会把 AI 输入框的焦点每 2s 抢走
    return this.activityTab === ACT_AI && !this.sidebarCollapsed
      || this.showAiExecConfirm
      || this.showSessionDialog || this.showMonitor
      || this.showSftpTextEditor || this.showTextInput || this.showSearchBar
      || this.showSnippets || this.showTransferManager || this.showUIPrefs
      || this.showAiResult || this.showHlDialog || this.showTunnelDialog
      || this.showBatchExec || this.showMfaPrompt || this.showQuickAuth
      || this.showQuickOtp || this.showKeys
      || this.showPluginCenter;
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
    const prevActive = this.activeTabId; // 分屏里用它判断「刚才是哪一格」
    this.flushActive();
    // 无活动标签（''）：清空中栏镜像状态
    if (id === '') {
      // 没有标签就没有分屏可言，先把两格收掉（否则分屏画布会继续画已销毁的标签）
      this.splitOn = false;
      this.splitLeftId = '';
      this.splitRightId = '';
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
    // 按协议决定三栏面板的默认展开状态：
    //   · 串口：没有远端 shell（运行状态采不到任何指标），也没有文件通道（SFTP 树永远是空的），
    //     切过去时两块都默认收起，把整块版面让给终端；
    //   · Redis 直连：有指标但同样没有 SFTP 通道，只收起文件区。
    // 用户仍可手动展开。「这次收起是自动的」记在标记里，切回 SSH 等有对应面板的协议时再还原，
    // 否则访问过一次串口后，文件区与右栏就会永久消失。
    const ases = tab.session;
    const proto = ases === null ? '' : ases.proto;
    const noSftpPanel = proto === 'serial' || proto === 'redis';
    const noMonitorPanel = proto === 'serial';
    if (noSftpPanel) {
      this.sftpCollapsed = true;
      this.autoCollapsedSftp = true;
    } else if (this.autoCollapsedSftp) {
      this.sftpCollapsed = false;
      this.autoCollapsedSftp = false;
    }
    if (noMonitorPanel) {
      this.monitorCollapsed = true;
      this.autoCollapsedMonitor = true;
    } else if (this.autoCollapsedMonitor) {
      this.monitorCollapsed = false;
      this.autoCollapsedMonitor = false;
    }
    this.loadActive();
    this.syncRecordingState();
    this.refreshEnvBanner();
    // 分屏中切到「不在任一窗格」的标签：让它顶替刚才活动的那一格。
    // 否则那个标签既不在屏幕上、又在接收键盘输入 —— 用户会觉得按键丢了。
    if (this.splitOn && id !== this.splitLeftId && id !== this.splitRightId) {
      if (prevActive === this.splitRightId) {
        this.splitRightId = id;
      } else {
        this.splitLeftId = id;
      }
      setTimeout((): void => {
        this.scheduleSplitResize();
      }, 40);
    }
  }

  // ── 分屏 ─────────────────────────────────────────────────────────────────
  private tabById(id: string): TermTab | null {
    if (id === '') {
      return null;
    }
    const t = this.tabs.find((x: TermTab): boolean => x.id === id);
    return t === undefined ? null : t;
  }

  /** 该标签当前是否出现在屏幕上（活动标签，或分屏中的任一窗格） */
  private isVisibleTab(id: string): boolean {
    if (id === this.activeTabId) {
      return true;
    }
    return this.splitOn && (id === this.splitLeftId || id === this.splitRightId);
  }

  /** 键盘焦点所在的接收层 id：分屏时两块各有一个，否则只有主画布那个 */
  private termAreaId(): string {
    if (!this.splitOn) {
      return 'terminal_area';
    }
    return this.activeTabId === this.splitLeftId ? 'terminal_area' : 'terminal_area_2';
  }

  private focusTermArea(): void {
    try {
      this.getUIContext().getFocusController().requestFocus(this.termAreaId());
    } catch (e) {
      // 焦点控制器在页面销毁后调用会抛，忽略即可
    }
  }

  /**
   * 开/关分屏。
   *
   * 开启条件刻意定为「两个已连接的终端标签」：分屏里没连上的窗格既不能输入也不会出字，
   * 占着一半版面毫无意义。RDP/VNC 走独立弹窗、不占标签页，天然不参与分屏。
   */
  toggleSplit(): void {
    if (this.splitOn) {
      this.exitSplit();
      return;
    }
    if (this.activeTab.kind !== 'terminal' || !this.activeTab.connected) {
      this.getUIContext().getPromptAction().showToast({ message: '请先连接一个终端会话' });
      return;
    }
    const idx = this.tabs.findIndex((t: TermTab): boolean => t.id === this.activeTabId);
    let pick: TermTab | null = null;
    // 优先取标签栏里紧邻的（后面的先看），没有再看前面，最后兜底任意一个
    for (let i = idx + 1; i < this.tabs.length && pick === null; i++) {
      const t = this.tabs[i];
      if (t.kind === 'terminal' && t.connected && t.id !== this.activeTabId) {
        pick = t;
      }
    }
    for (let i = idx - 1; i >= 0 && pick === null; i--) {
      const t = this.tabs[i];
      if (t.kind === 'terminal' && t.connected && t.id !== this.activeTabId) {
        pick = t;
      }
    }
    if (pick === null) {
      this.getUIContext().getPromptAction().showToast({ message: '分屏需要至少两个已连接的终端标签' });
      return;
    }
    this.splitLeftId = this.activeTabId;
    this.splitRightId = pick.id;
    this.splitRatio = 50;
    this.splitOn = true;
    // 两格宽度要等布局跑完 onAreaChange 才知道，按各自宽度同步 PTY 得等一帧
    setTimeout((): void => {
      this.syncSplitSize();
      this.draw();
      this.focusTermArea();
    }, 80);
  }

  exitSplit(): void {
    if (!this.splitOn) {
      return;
    }
    this.splitOn = false;
    this.splitLeftId = '';
    this.splitRightId = '';
    // 主画布重新挂载后由自己的 onAreaChange 写回 canvasW/H 并重算 PTY。
    // 这里不主动 resize：此刻镜像尺寸还是半屏宽，先发一次只会把远端 PTY
    // 按错误列数改一遍，再被 onAreaChange 改回来。
    setTimeout((): void => {
      this.draw();
      this.focusTermArea();
    }, 80);
  }

  /** 切换活动窗格：点哪格，键盘输入、选区、左侧面板就归哪格 */
  focusPane(idx: number): void {
    if (!this.splitOn) {
      return;
    }
    const id = idx === 0 ? this.splitLeftId : this.splitRightId;
    if (id === '' || id === this.activeTabId) {
      return;
    }
    this.switchTab(id);
    // 输入坐标换算与滚动条命中都读镜像尺寸，切过去后必须立刻指向新窗格
    if (this.splitW[idx] > 0) {
      this.canvasW = this.splitW[idx];
      this.canvasH = this.splitH[idx];
    }
    this.onTerminalResize();
    this.draw();
    this.focusTermArea();
  }

  private splitResizePending: boolean = false;

  /**
   * 合并到下一帧再同步尺寸与重绘。
   *
   * 拖动分隔条时每帧都会变宽 → onAreaChange 会对两格各触发一次，逐次直接下发
   * 会把一串 resize 叠到远端；这里只保证「停下来时一定是最终尺寸」。
   */
  private scheduleSplitResize(): void {
    if (this.splitResizePending) {
      return;
    }
    this.splitResizePending = true;
    setTimeout((): void => {
      this.splitResizePending = false;
      if (!this.splitOn) {
        return;
      }
      this.syncSplitSize();
      this.draw();
    }, 60);
  }

  /** 两格各自按自己的画布尺寸同步远端 PTY（分屏后每格的列数都只有原来一半） */
  private syncSplitSize(): void {
    const left = this.tabById(this.splitLeftId);
    if (left !== null) {
      this.resizePaneTo(left, this.splitW[0], this.splitH[0]);
    }
    const right = this.tabById(this.splitRightId);
    if (right !== null) {
      this.resizePaneTo(right, this.splitW[1], this.splitH[1]);
    }
  }

  /**
   * 按指定尺寸同步一个标签的 PTY 与前端网格。
   *
   * 与 onTerminalResize 是同一套算法，但**不复用**它：那边带 300ms 节流与「补发」逻辑，
   * 是为单窗格反复 onAreaChange 设计的；分屏拖动分隔条时两格都要立即跟上，
   * 走节流会出现「拖完了列数还是旧的」。
   */
  private resizePaneTo(tab: TermTab, w: number, h: number): void {
    if (tab.kind !== 'terminal' || !tab.connected || tab.sessionId === '' || w <= 0 || h <= 0) {
      return;
    }
    const cols = Math.max(20, Math.floor((w - TERM_PAD_L * 2) / this.cellW));
    const rows = Math.max(8, Math.floor((h - TERM_PAD_T) / this.cellH));
    const key = cols.toString() + 'x' + rows.toString();
    const vt = tab.vt;
    const vtStale = vt !== null && (vt.getCols() !== cols || vt.getRows() !== rows);
    if (this.lastSizeBySid.get(tab.sessionId) === key && !vtStale) {
      return;
    }
    try {
      testNapi.quickResize(tab.sessionId, cols, rows);
    } catch (e) {
      hilog.warn(DOMAIN, 'quickcore', 'split resize failed: %{public}s', JSON.stringify(e));
      return;
    }
    if (vt !== null) {
      vt.resize(cols, rows);
    }
    this.lastSizeBySid.set(tab.sessionId, key);
  }

  // ── 演示增强：按键浮层 / 输入脉冲 / 主题过渡 ─────────────────────────────
  /** 特殊键的可读名；普通可见字符返回空串（原因见 keyCastText 字段注释） */
  private specialKeyName(code: number): string {
    switch (code) {
      case KeyCode.KEYCODE_ENTER:
        return 'Enter';
      case KeyCode.KEYCODE_ESCAPE:
        return 'Esc';
      case KeyCode.KEYCODE_TAB:
        return 'Tab';
      case KeyCode.KEYCODE_SPACE:
        return 'Space';
      case KeyCode.KEYCODE_DEL:
        return '⌫';
      case KeyCode.KEYCODE_FORWARD_DEL:
        return 'Del';
      case KeyCode.KEYCODE_INSERT:
        return 'Ins';
      case KeyCode.KEYCODE_MOVE_HOME:
        return 'Home';
      case KeyCode.KEYCODE_MOVE_END:
        return 'End';
      case KeyCode.KEYCODE_PAGE_UP:
        return 'PgUp';
      case KeyCode.KEYCODE_PAGE_DOWN:
        return 'PgDn';
      case KeyCode.KEYCODE_DPAD_UP:
        return '↑';
      case KeyCode.KEYCODE_DPAD_DOWN:
        return '↓';
      case KeyCode.KEYCODE_DPAD_LEFT:
        return '←';
      case KeyCode.KEYCODE_DPAD_RIGHT:
        return '→';
      case KeyCode.KEYCODE_F1:
        return 'F1';
      case KeyCode.KEYCODE_F2:
        return 'F2';
      case KeyCode.KEYCODE_F3:
        return 'F3';
      case KeyCode.KEYCODE_F4:
        return 'F4';
      case KeyCode.KEYCODE_F5:
        return 'F5';
      case KeyCode.KEYCODE_F6:
        return 'F6';
      case KeyCode.KEYCODE_F7:
        return 'F7';
      case KeyCode.KEYCODE_F8:
        return 'F8';
      case KeyCode.KEYCODE_F9:
        return 'F9';
      case KeyCode.KEYCODE_F10:
        return 'F10';
      case KeyCode.KEYCODE_F11:
        return 'F11';
      case KeyCode.KEYCODE_F12:
        return 'F12';
      default:
        return '';
    }
  }

  /** 字母 / 数字键位 → 字符。以 KeyCode 常量为基准，不硬编码键值 */
  private alphaNumOf(code: number): string {
    const letters: string[] = ['A', 'B', 'C', 'D', 'E', 'F', 'G', 'H', 'I', 'J', 'K', 'L', 'M',
      'N', 'O', 'P', 'Q', 'R', 'S', 'T', 'U', 'V', 'W', 'X', 'Y', 'Z'];
    const li = code - KeyCode.KEYCODE_A;
    if (li >= 0 && li < letters.length) {
      return letters[li];
    }
    const digits: string[] = ['0', '1', '2', '3', '4', '5', '6', '7', '8', '9'];
    const di = code - KeyCode.KEYCODE_0;
    if (di >= 0 && di < digits.length) {
      return digits[di];
    }
    return '';
  }

  /** 组合键标签；普通打字返回空串（不显示） */
  private keyCastLabel(e: KeyEvent): string {
    const special = this.specialKeyName(e.keyCode);
    let base = special;
    if (base === '') {
      // 普通字符只在被 Ctrl / Alt 组合时出现：那是快捷键，不是正文
      const ch = this.alphaNumOf(e.keyCode);
      if (ch === '' || (!this.ctrlDown && !this.altDown)) {
        return '';
      }
      base = ch;
    }
    let out = '';
    if (this.ctrlDown) {
      out += 'Ctrl+';
    }
    if (this.altDown) {
      out += 'Alt+';
    }
    // 字母的 Shift 已体现在大小写上，不再重复标注
    if (this.shiftDown && special !== '') {
      out += 'Shift+';
    }
    return out + base;
  }

  private flashKeyCast(label: string): void {
    if (label === '') {
      return;
    }
    this.keyCastText = label;
    this.keyCastAlpha = 1;
    if (this.keyCastTimer >= 0) {
      clearTimeout(this.keyCastTimer);
    }
    this.keyCastTimer = setTimeout((): void => {
      this.keyCastTimer = -1;
      animateTo({ duration: 280, curve: Curve.EaseOut }, (): void => {
        this.keyCastAlpha = 0;
      });
    }, 520);
  }

  /**
   * 主题切换过渡。
   *
   * 颜色 token 是 export let + 整树重建（见 Theme.ets 头部），没有可插值的中间态，
   * 真做「颜色渐变」在这个架构里做不到。这里换一种诚实的做法：切换瞬间盖一层等于
   * 新底色的薄幕再淡出，让硬切换读起来像一次转场。
   */
  private flashThemeVeil(): void {
    this.themeApplyCount++;
    if (this.themeApplyCount <= 1) {
      return;   // 启动时那次应用不闪
    }
    this.themeVeil = 0.7;
    setTimeout((): void => {
      animateTo({ duration: 260, curve: Curve.EaseOut }, (): void => {
        this.themeVeil = 0;
      });
    }, 16);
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
      // 按弹窗承诺的 20 秒兜底（原生层在不可达地址上可能拖到 75s+ 才回报）
      this.armConnectWatchdog(tab);
    }
    if (tab.id === this.activeTabId) {
      this.frame = tab.frame;
      this.status = tab.status;
      this.draw();
    }
    if (proto === 'ssh') {
      const cfg = this.buildSshConfig(s, tab.id);
      if (cfg === null) {
        // 私钥读取失败 / 跳板机配置无效：立即失败并撤掉看门狗。
        // 否则 20 秒后会被看门狗翻成含糊的「连接超时」，掩盖真实原因。
        this.clearConnectWatchdog(tab.id);
        tab.status = '连接失败';
        if (tab.id === this.activeTabId) {
          this.status = tab.status;
        }
        this.tabs = this.tabs.slice();
        if (this.showConnecting) {
          this.showConnecting = false;
          this.connectFailMsg = CONNECT_CONFIG_INVALID_MSG;
          this.showConnectFail = true;
        }
        this.getUIContext().getPromptAction().showToast({ message: CONNECT_CONFIG_INVALID_MSG });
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
    } else if (proto === 'redis') {
      // Redis 直连：不走 native（没有 native session），见 startRedisConnect 的说明
      this.startRedisConnect(tab);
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

  // 连接超时兜底：ConnectingDialog 向用户承诺「最长等待 20 秒，超时将提示失败」，
  // 但原生层在不可达地址上会受 TCP 重传超时影响（常见 75s+），期间用户只能看着转圈。
  // 这里按承诺计时，超时则主动断开并翻成失败弹窗。
  // 按标签 id 存定时器：连点多个会话时各自的看门狗互不干扰。
  private armConnectWatchdog(tab: TermTab): void {
    this.clearConnectWatchdog(tab.id);
    const timer: number = setTimeout((): void => {
      this.connectTimers.delete(tab.id);
      if (tab.connected) {
        return; // 已连接（正常路径下 EVT_CONNECTED 已清掉定时器，这里是防御）
      }
      // 主动掐掉在途连接：否则原生侧稍后仍可能回 EVT_CONNECTED，
      // 与已经翻成「失败」的弹窗状态自相矛盾
      if (tab.sessionId !== '') {
        try {
          testNapi.quickDisconnect(tab.sessionId);
        } catch (e) {
          hilog.info(DOMAIN, 'quickcore', 'connect watchdog disconnect err');
        }
      }
      tab.status = '连接失败';
      // 跳板机会话：超时即视为不可用（它们没有别的探测途径）
      this.markJumpSessionOnline(tab.session, false);
      if (tab.id === this.activeTabId) {
        this.status = tab.status;
      }
      this.tabs = this.tabs.slice();
      if (this.showConnecting) {
        this.showConnecting = false;
        this.connectFailMsg = CONNECT_TIMEOUT_MSG;
        this.showConnectFail = true;
      }
    }, CONNECT_TIMEOUT_MS);
    this.connectTimers.set(tab.id, timer);
  }

  /** 清除指定标签的连接看门狗；不传 tabId 则清除全部 */
  private clearConnectWatchdog(tabId?: string): void {
    if (tabId === undefined) {
      this.connectTimers.forEach((t: number): void => {
        clearTimeout(t);
      });
      this.connectTimers.clear();
      return;
    }
    const t: number | undefined = this.connectTimers.get(tabId);
    if (t !== undefined) {
      clearTimeout(t);
      this.connectTimers.delete(tabId);
    }
  }

  /**
   * 该会话是否经跳板机接入。SSH 用 jumpSessionId、Redis 用 redisJumpSessionId ——
   * 两套字段是各自协议的独立配置，但「本机不可直连、只能经跳板到达」这一点完全相同，
   * 所以探测范围与红绿点必须**一视同仁**。
   *
   * 历史坑：这三处（探测范围 / 探测结果落账 / 连接结果标点）原先只认 jumpSessionId，
   * 于是「选了跳板机的 Redis 会话」被当成直连会话：直连探测必然失败 → 永久小红点；
   * 且连接成功也标不上绿（标点函数认不出它的跳板机字段）。新增跳板机字段时务必同步这里。
   */
  private usesJumpHost(s: Session): boolean {
    return s.jumpSessionId.length > 0 || s.redisJumpSessionId.length > 0;
  }

  /**
   * 需要 TCP 直连探测的会话（"host:port,..."）。跳板机会话必须排除：
   * 目标机本身就不可直连（只能在跳板机上访问），直连探测必然失败，
   * 会把「能连上」的会话错标成离线小红点。
   */
  private probeTargetList(): string {
    const skipped = this.sessions.filter((s: Session): boolean => this.usesJumpHost(s));
    if (skipped.length > 0) {
      // 留痕：本会话不参与探测，红绿点由连接结果驱动。「为什么这台一直不刷新」
      // 只看 probe raw 是查不出来的（它根本不出现），必须在这里说明
      hilog.info(DOMAIN, 'quickcore', 'probe skip (jump): %{public}s',
        skipped.map((s: Session): string => s.displayName() + ' ' + s.host + ':' + s.port).join(' | '));
    }
    return this.sessions
      .filter((s: Session): boolean => !this.usesJumpHost(s))
      .map((s: Session): string => s.host + ':' + s.port)
      .join(',');
  }

  /**
   * 跳板机会话的在线状态改由「最近一次连接结果」驱动（没有可用的探测路径）。
   * 非跳板机会话不做处理：它们的红绿点仍由 TCP 探测决定，避免登录密码错等
   * 「主机在线但认证失败」的情况把点误染成红色。
   *
   * 判据必须走 usesJumpHost（含 Redis 的 redisJumpSessionId）：只认 jumpSessionId 时，
   * 选了跳板机的 Redis 会话永远标不上绿点。
   */
  private markJumpSessionOnline(session: Session | null, ok: boolean): void {
    if (!session || !this.usesJumpHost(session)) {
      return;
    }
    const next = ok ? 1 : 0;
    if (session.online === next) {
      return;
    }
    session.online = next;
    hilog.info(DOMAIN, 'quickcore', 'jump online %{public}s -> %{public}d',
      session.displayName(), next);
    this.sessions = this.sessions.slice();
    this.saveAll();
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

  // 构造 quickterm SshConfig（含认证信息与跳板机链）；key 认证读私钥失败、
  // 或跳板机配置不可用（缺失 / 非 SSH / 成环 / 超深）返回 null（调用方负责提示）
  //
  // forTest：供「测试连接」使用（见下方 buildSshConfigBase 的说明）。正式连接一律不传。
  buildSshConfig(s: Session, connectionId: string, forTest: boolean = false): QuickSshConfig | null {
    const cfg = this.buildSshConfigBase(s, connectionId, forTest);
    if (cfg === null) {
      return null;
    }
    if (!this.attachProxyJump(cfg, s, new Set<string>(), 0)) {
      return null;
    }
    return cfg;
  }

  // 会话自身字段（不含跳板机）；key 认证读私钥失败返回 null
  //
  // forTest 存在的理由：测试连接与正式连接必须**共用这份构造**，否则会出现
  // 「测试说连不上、正式却能连上」这类自相矛盾的结论（私钥认证就踩过：测试里曾
  // 手搓一份只带密码的配置，于是密钥登录的会话永远测不通）。测试只是同一份配置的
  // 两种**副作用开关**：不下发 post_login、不启用断线重连。
  private buildSshConfigBase(s: Session, connectionId: string, forTest: boolean = false): QuickSshConfig | null {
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
      // 测试不启用断线重连：开着它，认证失败会被原生侧按重试策略反复重连，
      // 15 秒测试窗口耗尽后只会报「连接超时」，把真正的原因（认证失败 / 主机不可达）盖掉
      reconnect_enabled: forTest ? false : s.sshReconnect,
      reconnect_max_attempts: s.sshReconnectMaxAttempts > 0 ? s.sshReconnectMaxAttempts : 5,
      reconnect_tmux: forTest ? false : s.sshTmuxAttach,
      reconnect_tmux_session: s.sshTmuxSession,
    };
    // 登录后自动执行：命令非空才下发，否则不带该字段（Rust 侧即不执行）
    // 测试不下发它：post_login 通常是「进容器 / 起日志 / 切目录」这类**有副作用**的命令，
    // 点一下「测试连接」不应该真的把它们跑一遍
    // agent 转发：把本机保存的密钥转发到远端，使远端能直接 git push / scp 到别的机器
  // （凭据不出本机：转发的是 agent 通道，私钥本身不落到远端）。
  // 必须显式给 policy.mode='all' —— Rust 侧 policy 默认是「Allowlist 空列表」＝允许零个密钥。
  // 测试也一并带上：本规则就是「测试与正式走同一条路」，漏掉它就会出现"正式能用、测试说不行"
  // 这类自相矛盾的结论（agent 通道建不起来时也应该在测试阶段暴露）。
  if (s.sshAgentForward) {
    cfg.agent_forwarding_config = {
      enabled: true,
      sources: { external_agent: false, external_agent_endpoints: [], stored_keys: true },
      policy: { mode: 'all', fingerprints: [] },
    };
  }
  if (!forTest && s.postLoginEnabled && s.postLoginCommand.trim().length > 0) {
      cfg.post_login = {
        command: s.postLoginCommand,
        delay_ms: s.postLoginDelayMs > 0 ? s.postLoginDelayMs : 1000,
      };
    }
    return cfg;
  }

  /**
   * 把会话配置的跳板机（jumpSessionId）展开为嵌套 proxy_jump 下发原生层。
   *
   * 历史遗留：jumpSessionId 一直只做 UI 与持久化，从未随连接配置下发，原生层收到的
   * 永远是「直连目标机」的配置。目标机不可直连、只能经跳板机访问时，TCP 连接会一直
   * 卡到前端 20 秒看门狗超时，表现为「连接失败」且没有任何有用的错误。
   *
   * visited + 深度双保险兜住环路（A→B→A）与超长链，避免无限递归；
   * 原生层只接受 SSH 跳板机，非 SSH / 找不到会话一律视为配置错误返回 false，
   * 宁可明确报错也不静默直连（静默直连既连不上，还绕过了堡垒机，是安全隐患）。
   */
  private attachProxyJump(cfg: QuickSshConfig, s: Session,
    visited: Set<string>, depth: number): boolean {
    if (s.jumpSessionId.length === 0) {
      return true;
    }
    if (depth >= MAX_PROXY_JUMP_DEPTH || visited.has(s.id)) {
      return false;
    }
    const jump = this.sessions.find((c: Session): boolean => c.id === s.jumpSessionId);
    if (jump === undefined || (jump.proto || 'ssh') !== 'ssh') {
      return false;
    }
    const jumpCfg = this.buildSshConfigBase(jump, jump.id);
    if (jumpCfg === null) {
      return false;
    }
    visited.add(s.id);
    const nestedOk = this.attachProxyJump(jumpCfg, jump, visited, depth + 1);
    visited.delete(s.id);
    if (!nestedOk) {
      return false;
    }
    cfg.proxy_jump = jumpCfg;
    return true;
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

  // ── 外部串口（USB / 蓝牙）链路 ────────────────────────────────────────
  // HarmonyOS 沙箱内应用访问不到 /dev/tty*，这两类串口的物理链路由 ArkTS 持有：
  // 设备 → 终端 用 quickSerialFeed 回灌；终端 → 设备 走 serial-tx-{sid} 事件。

  /** 建立物理链路（USB 串口 / 蓝牙 SPP）并把收到的字节喂进 quickterm 会话 */
  private attachExternalSerialLink(tab: TermTab): void {
    const s = tab.session;
    if (!s) {
      return;
    }
    const sid = tab.sessionId;
    const opts = new SerialLinkOptions();
    opts.deviceId = s.serialDeviceId;
    opts.deviceName = s.serialDeviceName;
    opts.baudRate = s.baudRate > 0 ? s.baudRate : 115200;
    opts.dataBits = s.dataBits > 0 ? s.dataBits : 8;
    opts.stopBits = s.stopBits > 0 ? s.stopBits : 1;
    opts.parity = s.parity.length > 0 ? s.parity : 'none';

    const link = createSerialLink(opts, s.serialTransport,
      (data: Uint8Array): void => {
        // 设备 → 终端。quickSerialFeed 返回 -1 表示会话已不存在（已断开 / 已销毁），
        // 此时继续泵数据毫无意义，直接释放链路。
        try {
          const rc = testNapi.quickSerialFeed(sid, data);
          if (rc < 0) {
            hilog.warn(DOMAIN, 'serial', 'feed rc=%{public}d，会话已不存在，释放链路', rc);
            this.detachExternalSerialLink(tab.id);
          }
        } catch (e) {
          hilog.error(DOMAIN, 'serial', 'quickSerialFeed threw: %{public}s', JSON.stringify(e));
        }
      },
      (reason: string): void => {
        // 物理链路自查发现故障（USB 设备拔出 / 端口被回收）：会话也要一并断开，
        // 否则标签会一直停在「已连接」而实际已无数据流动。
        hilog.warn(DOMAIN, 'serial', 'serial link closed: %{public}s', reason);
        this.detachExternalSerialLink(tab.id);
        if (tab.connected && tab.sessionId === sid) {
          tab.connected = false;
          tab.status = '已断开';
          this.tabs = this.tabs.slice();
          this.getUIContext().getPromptAction().showToast({ message: reason });
          try {
            testNapi.quickDisconnect(sid);
          } catch (e) {
            hilog.error(DOMAIN, 'serial', 'quickDisconnect threw: %{public}s', JSON.stringify(e));
          }
        }
      });
    if (!link) {
      return;
    }
    this.serialLinks.set(tab.id, link);
    this.serialTabBySid.set(sid, tab.id);
    // 蓝牙串口是 user_grant 权限，建链前先申请；USB 串口的授权由系统弹框处理
    this.ensureSerialPermission(s.serialTransport).then((): Promise<void> => {
      return link.open();
    }).then((): void => {
      hilog.info(DOMAIN, 'serial', 'serial link opened tab=%{public}s target=%{public}s',
        tab.id, s.serialDeviceId);
    }).catch((err: Error): void => {
      // 打不开就主动断开会话，让用户看到失败原因
      const msg = `串口链路打开失败：${err.message ?? JSON.stringify(err)}`;
      hilog.error(DOMAIN, 'serial', '%{public}s', msg);
      this.detachExternalSerialLink(tab.id);
      tab.status = '连接失败';
      this.tabs = this.tabs.slice();
      this.getUIContext().getPromptAction().showToast({ message: msg });
      try {
        testNapi.quickDisconnect(sid);
      } catch (e) {
        hilog.error(DOMAIN, 'serial', 'quickDisconnect threw: %{public}s', JSON.stringify(e));
      }
    });
  }

  /** 终端 → 设备：把 quickterm 要发送的字节写到物理链路 */
  private onSerialUplink(sid: string, payload: string): void {
    const tabId = this.serialTabBySid.get(sid);
    if (!tabId) {
      // 会话没挂链路（本地串口 / 已断开）或 sid 对不上：静默丢弃会让人以为「按键没反应」，
      // 这里留一条 warn，排查时能一眼分清是事件没到还是路由没命中。
      hilog.warn(DOMAIN, 'serial', 'uplink sid=%{public}s 无对应链路标签（已知 %{public}d 条）',
        sid, this.serialTabBySid.size);
      return;
    }
    const link = this.serialLinks.get(tabId);
    if (!link) {
      hilog.warn(DOMAIN, 'serial', 'uplink tab=%{public}s 无链路对象', tabId);
      return;
    }
    let bytes: Uint8Array;
    try {
      const info = JSON.parse(payload) as Record<string, string>;
      const b64 = (info['data'] ?? '') as string;
      if (b64 === '') {
        hilog.warn(DOMAIN, 'serial', 'uplink payload 缺少 data 字段');
        return;
      }
      bytes = new util.Base64Helper().decodeSync(b64);
    } catch (e) {
      hilog.error(DOMAIN, 'serial', 'decode uplink failed: %{public}s', JSON.stringify(e));
      return;
    }
    hilog.info(DOMAIN, 'serial', 'uplink dispatch tab=%{public}s n=%{public}d', tabId, bytes.length);
    link.write(bytes).then((n: number): void => {
      hilog.info(DOMAIN, 'serial', 'uplink wrote n=%{public}d', n);
    }).catch((err: BusinessError): void => {
      hilog.warn(DOMAIN, 'serial', 'serial link write failed: %{public}s', JSON.stringify(err));
    });
  }

  /** 释放某个标签的外部串口链路 */
  private detachExternalSerialLink(tabId: string): void {
    const link = this.serialLinks.get(tabId);
    if (link) {
      link.close();
      this.serialLinks.delete(tabId);
    }
    const stale: string[] = [];
    this.serialTabBySid.forEach((tab: string, sid: string): void => {
      if (tab === tabId) {
        stale.push(sid);
      }
    });
    for (let i = 0; i < stale.length; i++) {
      this.serialTabBySid.delete(stale[i]);
    }
  }

  /** 蓝牙串口需要动态申请 ACCESS_BLUETOOTH（user_grant）；USB 串口走系统授权框，无需申请 */
  private ensureSerialPermission(transport: string): Promise<void> {
    if (transport !== SERIAL_TRANSPORT_BT) {
      return Promise.resolve();
    }
    try {
      const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
      return ensureBtPermission(ctx).then((ok: boolean): void => {
        if (!ok) {
          throw new Error('未授权蓝牙权限，无法连接蓝牙串口');
        }
      });
    } catch (e) {
      const err = e as BusinessError;
      return Promise.reject(new Error(`申请蓝牙权限失败：${err.message ?? JSON.stringify(err)}`));
    }
  }

  buildSerialConfig(s: Session, connectionId: string): QuickSerialConfig {
    const external = isExternalSerialTransport(s.serialTransport);
    const cfg: QuickSerialConfig = {
      name: s.displayName(),
      // 'external' 让 Rust 侧不碰 /dev，字节全由 ArkTS（USB / 蓝牙）泵入
      transport: external ? 'external' : 'local',
      // 外部链路没有设备节点，port_path 只作显示；用设备名兜底设备地址
      port_path: external
        ? (s.serialDeviceName.length > 0 ? s.serialDeviceName : s.serialDeviceId)
        : s.portPath,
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
    // Redis 直连：关掉 socket 即可（没有 native session 要断）。
    // 经跳板机时那条本地转发要一并撤掉（非 Redis 会话时是 no-op）
    this.stopRedisTunnel(this.activeTab);
    const rt = this.activeTab.redis;
    if (rt !== null) {
      rt.close();
      this.activeTab.redis = null;
      this.activeTab.connected = false;
      this.activeTab.status = '未连接';
      this.activeTab.redisInfo = null;
      this.activeTab.redisErr = '';
      if (this.activeTab.id === this.activeTabId) {
        this.status = this.activeTab.status;
      }
      this.tabs = this.tabs.slice();
      return;
    }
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
    this.clearConnectWatchdog(id);
    // 外部串口（USB / 蓝牙）：先释放物理链路，避免读循环在会话关掉后继续空转
    this.detachExternalSerialLink(id);
    // Redis 直连：没有 native session，必须自己关 socket，否则连接会一直挂着。
    // 转发（经跳板机时）也要撤 —— 放在 if 之外：转发已起但客户端还没建立的中间态
    // 同样要收掉，否则它会一直挂在跳板机会话上
    this.stopRedisTunnel(tab);
    const rc = tab.redis;
    if (rc !== null) {
      rc.close();
      tab.redis = null;
    }
    if (tab.connected || tab.sessionId !== '') {
      testNapi.quickDisconnect(tab.sessionId);
    }
    const arr = this.tabs.filter((t: TermTab): boolean => t.id !== id);
    this.tabs = arr;
    // 关掉的标签若在分屏里，直接退出分屏：只剩一格还占着半个版面没有意义，
    // 而且分屏画布不能继续引用已销毁的标签对象
    if (this.splitOn && (id === this.splitLeftId || id === this.splitRightId)) {
      this.splitOn = false;
      this.splitLeftId = '';
      this.splitRightId = '';
    }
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
    // Redis 直连的 socket 同样要在这里收掉（本函数是「关掉全部」那条路），
    // 经跳板机时那条转发也要撤
    this.stopRedisTunnel(tab);
    const rall = tab.redis;
    if (rall !== null) {
      rall.close();
      tab.redis = null;
    }
    if (tab.connected || tab.sessionId !== '') {
      testNapi.quickDisconnect(tab.sessionId);
    }
  }

  // ── SSH 断线诊断转写（按需触发，非轮询）─────────────────────────────────
  // Rust 侧把每次断线/重连的 close reason、transport_lost、exit_status 写进沙盒
  // logs/ssh-diag.log，而沙盒路径 hdc 取不到，只能由应用自己转写到 hilog 导出。
  //
  // 原实现挂在 2 秒 setInterval 上，有三个持续代价：常驻定时器、每轮一次主线程
  // 全量 readTextSync（文件越长越慢）、以及不断以 hilog.info 刷屏把环形缓冲里
  // 其他日志冲掉（排查别的故障时被它误导过）。现改为「断线 / 连接失败时按需转写
  // 一次」：正好覆盖它本来要解决的场景，平时零开销、零日志污染。
  private diagLogPath: string = '';
  private diagLogLength: number = 0;
  private diagDumpTimer: number = -1;

  /** 断线/连接失败后安排一次转写；延后 1.5s 是为了等 Rust 侧把 reconnect 决策写完 */
  private scheduleDiagDump(): void {
    if (this.diagLogPath.length === 0 || this.diagDumpTimer !== -1) {
      return;
    }
    this.diagDumpTimer = setTimeout((): void => {
      this.diagDumpTimer = -1;
      this.dumpDiagLogOnce();
    }, 1500);
  }

  /** 只输出自上次转写以来的新增内容（diagLogLength 为已输出长度游标） */
  private dumpDiagLogOnce(): void {
    try {
      if (!fs.accessSync(this.diagLogPath)) {
        return;
      }
      const text = fs.readTextSync(this.diagLogPath);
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
  }

  // ── 连接诊断面板（连接信息 + 延迟实测 + 诊断日志 tail）──────────────────
  // 三块数据各有出处：会话本身（主机/端口/用户/协议）、一次远端往返（延迟）、
  // Rust 侧写的 logs/ssh-diag.log（握手阶段 / 断开原因 / 重连决策）。
  // 最后一项过去只能靠 hdc 倒出来看，现在设备上直接可读。
  @State showConnDiag: boolean = false;
  @State connDiagRtt: number = -1;         // 最近一次往返毫秒；-1 = 未测（或探测失败）
  @State connDiagRttHist: number[] = [];   // 最近几次，用于看抖动
  @State connDiagRttBusy: boolean = false;
  @State connDiagLog: string = '';
  private connDiagProbeAt: number = 0;
  private connDiagProbeSid: string = '';
  // quick-exec 载荷里没有 requestId，只能靠「单在途」保证回执归属（与 AI / Docker 同一约定，
  // 见 onQuickExec 的认领顺序）。探针命令只是 echo，但认领必须排在业务链路之前并把回执吃掉。
  // 回执里带 stdout/stderr：DNS 与逐跳探针要用输出，因此 waiter 收下整个回执
  // （延迟探针只关心「到达时刻」，忽略参数即可）
  private probeExecWaiter: ((r: QuickExecResult) => void) | null = null;

  openConnDiag(): void {
    const tab = this.activeTab;
    if (tab.kind !== 'terminal' || !tab.connected) {
      this.getUIContext().getPromptAction().showToast({ message: '请先连接会话' });
      return;
    }
    this.connDiagRtt = -1;
    this.connDiagRttHist = [];
    this.refreshConnDiagLog();
    this.showConnDiag = true;
    this.probeConnLatency(); // 打开即测一次：点开面板的人想知道的就是「现在通不通、快不快」
  }

  closeConnDiag(): void {
    this.showConnDiag = false;
  }

  // ── 连接诊断：四类探针（端口矩阵 / TLS 证书 / 远端 DNS / 远端逐跳）────────────
  // 分工的依据是「本机能做什么」：
  //   · 端口矩阵：本机 TCP 握手（socket.TCPSocket）—— 不依赖远端装工具，测的就是设备→对端这条路
  //   · TLS 证书：复用原生 rdpProbeCertificate（工程里唯一能做真实 TLS 握手的通道）
  //   · DNS / 逐跳：本机没有 DNS 与 ICMP 能力，只能在**远端**跑命令，面板上标明「远端视角」
  @State connDiagPortRows: PortProbeRow[] = [];
  @State connDiagPortBusy: boolean = false;
  @State connDiagPortSummary: string = '';
  @State connDiagTlsPort: string = '443';
  @State connDiagTlsBusy: boolean = false;
  @State connDiagTlsInfo: TlsInfoView = emptyTlsInfo();
  @State connDiagDnsRows: DnsRow[] = [];
  @State connDiagDnsBusy: boolean = false;
  @State connDiagDnsNote: string = '';
  @State connDiagHopsTarget: string = '1.1.1.1';
  @State connDiagHops: MtrHop[] = [];
  @State connDiagHopsBusy: boolean = false;
  @State connDiagHopsNote: string = '';
  /** 一键全检：DNS 跑完后自动接着跑逐跳（远端通道单在途，只能串行） */
  private diagChain: boolean = false;

  /**
   * 下发远端命令前的**注入防护**：主机名与逐跳目标来自会话配置/输入框，会被拼进 shell 命令。
   * 只放行「主机名 / IP / IPv6」允许的字符集，其余一律拒绝 —— 诊断面板不该成为能执行任意
   * 命令的入口（远端是别人的机器，这条比在本机重要得多）。
   */
  private isSafeHostToken(s: string): boolean {
    if (s.length === 0 || s.length > 255) {
      return false;
    }
    return /^[A-Za-z0-9._:-]+$/.test(s);
  }

  /** 单个端口的 TCP 握手探测（1.2s 超时；connect 成功即握手完成） */
  private async probeOnePort(host: string, port: number): Promise<PortProbeRow> {
    const tcp = socket.constructTCPSocketInstance();
    const started = Date.now();
    try {
      await tcp.connect({
        address: { address: host, port: port },
        timeout: PORT_PROBE_TIMEOUT_MS,
      });
      const ms = Date.now() - started;
      try {
        tcp.close();
      } catch (e) {
      }
      return {
        port: port, service: portService(port), ok: true, ms: ms, note: '',
      };
    } catch (e) {
      try {
        tcp.close();
      } catch (err) {
      }
      return {
        port: port, service: portService(port), ok: false, ms: -1, note: '不可达 / 被拒',
      };
    }
  }

  /**
   * 端口矩阵。**串行**逐条探测并逐条刷新界面：并发虽然快，但设备侧同时开好几个 socket
   * 反而更容易触发栈上的连接数限制，而串行时用户能一路看着结果出来（不是干等）。
   */
  private async probeConnPorts(): Promise<void> {
    const host = this.connDiagField('host');
    if (host.length === 0 || !this.isSafeHostToken(host)) {
      this.getUIContext().getPromptAction().showToast({ message: '会话地址不可用' });
      return;
    }
    const sessionPort = parseInt(this.connDiagField('port'), 10);
    this.connDiagPortBusy = true;
    this.connDiagPortRows = [];
    this.connDiagPortSummary = '';
    const rows: PortProbeRow[] = [];
    for (const p of DIAG_PORTS) {
      const row = await this.probeOnePort(host, p);
      if (!isNaN(sessionPort) && p === sessionPort) {
        row.note = '本会话端口';
      }
      rows.push(row);
      this.connDiagPortRows = rows.slice();
      this.connDiagPortSummary = summarizePorts(this.connDiagPortRows, sessionPort);
    }
    this.connDiagPortBusy = false;
  }

  /**
   * TLS 证书探测。
   *
   * 注意原生调用是**同步**的（内部自带超时），直接调用会卡住界面 —— 先用 setTimeout 让
   * 「检测中…」画出来再跑。另外只在你已经确认该端口在监听时用（先用端口矩阵看一眼），
   * 否则一个黑洞地址会在这里等满超时。
   */
  probeTlsCert(): void {
    const host = this.connDiagField('host');
    const port = parseInt(this.connDiagTlsPort, 10);
    if (host.length === 0) {
      this.getUIContext().getPromptAction().showToast({ message: '请先连接会话' });
      return;
    }
    if (isNaN(port) || port <= 0 || port > 65535) {
      this.getUIContext().getPromptAction().showToast({ message: '请填写证书端口（通常是 443）' });
      return;
    }
    this.connDiagTlsBusy = true;
    this.connDiagTlsInfo = emptyTlsInfo();
    setTimeout((): void => {
      let view = emptyTlsInfo();
      try {
        const probe = testNapi.rdpProbeCertificate(host, port, host) as RdpCertProbe;
        view.ok = probe.ok && probe.fingerprintSha256.length > 0;
        view.subject = probe.subject;
        view.issuer = probe.issuer;
        view.commonName = probe.commonName;
        view.notBeforeMs = probe.notBeforeMs;
        view.notAfterMs = probe.notAfterMs;
        view.fingerprint = probe.fingerprintSha256;
        view.rootTrusted = probe.rootTrusted;
        view.hostMismatch = probe.hostMismatch;
        if (!view.ok) {
          view.errorText = probe.riskFlags.length > 0
            ? probe.riskFlags.join('、')
            : 'TLS 握手或证书读取失败（端口不是 TLS？）';
        }
      } catch (e) {
        hilog.error(DOMAIN, 'quickcore', 'tls cert probe err: %{public}s', JSON.stringify(e));
        view.errorText = '原生证书探测异常';
      }
      this.connDiagTlsInfo = view;
      this.connDiagTlsBusy = false;
    }, 0);
  }

  /** 远端 DNS 解析：按可用性依次试 getent / nslookup / host（远端未必都装了） */
  probeDnsRemote(): void {
    const host = this.connDiagField('host');
    if (!this.isSafeHostToken(host)) {
      this.getUIContext().getPromptAction().showToast({ message: '会话地址不可用' });
      return;
    }
    if (this.probeExecWaiter !== null) {
      this.getUIContext().getPromptAction().showToast({ message: '上一个探测还没回来，稍后再试' });
      return;
    }
    this.connDiagDnsBusy = true;
    this.connDiagDnsRows = [];
    this.connDiagDnsNote = '正在远端解析…';
    const cmd = 'getent hosts ' + host + ' 2>/dev/null || nslookup ' + host
      + ' 2>/dev/null || host ' + host + ' 2>/dev/null || echo __NO_DNS__';
    this.probeExecWaiter = (r: QuickExecResult): void => {
      this.connDiagDnsBusy = false;
      const out = r.stdout.length > 0 ? r.stdout : r.stderr;
      if (out.indexOf('__NO_DNS__') >= 0 || out.trim().length === 0) {
        this.connDiagDnsRows = [];
        this.connDiagDnsNote = '远端没有 getent / nslookup / host，或该名字解析不出结果';
      } else {
        this.connDiagDnsRows = parseHostLookup(out);
        this.connDiagDnsNote = '远端看到的解析结果（与本机不一致时多半是内网 DNS / split-horizon）';
      }
      // 一键全检：DNS 回来后接着跑逐跳（远端通道单在途，必须串行）
      if (this.diagChain) {
        setTimeout((): void => {
          this.probeHopsRemote();
        }, 300);
      }
    };
    const rc = testNapi.quickExecCommand(this.activeTab.sessionId, cmd);
    if (rc < 0) {
      this.probeExecWaiter = null;
      this.connDiagDnsBusy = false;
      this.connDiagDnsNote = '探测下发失败';
      this.getUIContext().getPromptAction().showToast({ message: 'DNS 探测下发失败' });
      return;
    }
    setTimeout((): void => {
      if (this.probeExecWaiter !== null && this.connDiagDnsBusy) {
        this.probeExecWaiter = null;
        this.connDiagDnsBusy = false;
        this.connDiagDnsNote = '远端解析超时（命令通道 10 秒上限）';
      }
    }, 11000);
  }

  /**
   * 远端逐跳：优先 mtr（report 模式、2 轮），没有就 traceroute。
   * 目标默认 1.1.1.1 —— 这是**远端出口路径**，不是设备到对端的路径（本机无 ICMP 权限，
   * 那段测不了，面板上也这么写着）。
   */
  probeHopsRemote(): void {
    const target = this.connDiagHopsTarget.trim();
    if (!this.isSafeHostToken(target)) {
      this.getUIContext().getPromptAction().showToast({ message: '目标地址含非法字符' });
      return;
    }
    if (this.probeExecWaiter !== null) {
      this.getUIContext().getPromptAction().showToast({ message: '上一个探测还没回来，稍后再试' });
      return;
    }
    this.connDiagHopsBusy = true;
    this.connDiagHops = [];
    this.connDiagHopsNote = '正在远端逐跳探测…';
    // mtr 用 -c 2 控制轮数；traceroute 用 -q 1 -w 1 压时间，避免撑爆命令通道的 10 秒上限
    const cmd = 'command -v mtr >/dev/null 2>&1 && mtr -r -n -c 2 -m 15 ' + target
      + ' || (command -v traceroute >/dev/null 2>&1 && traceroute -n -m 12 -q 1 -w 1 ' + target
      + ' || echo __NO_MTR__)';
    this.probeExecWaiter = (r: QuickExecResult): void => {
      this.connDiagHopsBusy = false;
      const out = r.stdout.length > 0 ? r.stdout : r.stderr;
      if (out.indexOf('__NO_MTR__') >= 0 || out.trim().length === 0) {
        this.connDiagHops = [];
        this.connDiagHopsNote = '远端没有 mtr 也没有 traceroute';
      } else {
        const hops = parseHops(out);
        this.connDiagHops = hops;
        this.connDiagHopsNote = hops.length === 0
          ? '输出无法解析（可能是被裁剪的半个报文）'
          : '远端视角 · ' + hops.length.toString() + ' 跳（到 ' + target + '）';
      }
      this.diagChain = false;
    };
    const rc = testNapi.quickExecCommand(this.activeTab.sessionId, cmd);
    if (rc < 0) {
      this.probeExecWaiter = null;
      this.connDiagHopsBusy = false;
      this.connDiagHopsNote = '探测下发失败';
      this.getUIContext().getPromptAction().showToast({ message: '逐跳探测下发失败' });
      return;
    }
    // mtr 2 轮通常几秒，黑洞路径会被命令通道 10s 截断（那时 stdout 里是半截报文，
    // 解析器容忍脏行，能出几跳算几跳）
    setTimeout((): void => {
      if (this.probeExecWaiter !== null && this.connDiagHopsBusy) {
        this.probeExecWaiter = null;
        this.connDiagHopsBusy = false;
        this.connDiagHopsNote = '超时（命令通道 10 秒上限）—— 路径可能有黑洞';
      }
    }, 11000);
  }

  /** 一键全检：端口（本机）→ 证书 → 远端 DNS → 远端逐跳，按排查顺序串起来 */
  probeAllDiag(): void {
    this.diagChain = true;
    this.probeConnPorts().then((): void => {
      this.probeTlsCert();
      // 证书是同步原生调用（内部 setTimeout 排队），隔一点时间再下发远端命令，
      // 避免和它的握手抢同一帧
      setTimeout((): void => {
        this.probeDnsRemote();
      }, 600);
    }).catch((_e: BusinessError): void => {
      this.diagChain = false;
    });
  }

  // ── 输出表格化（ls -l / df -h / docker ps / kubectl get → 可排序可导 CSV 的表）──────
  // 识别规则在 model/remote/OutputTableParser.ets（纯函数、可离线验证），这里只负责取行与弹窗。
  @State showOutputTable: boolean = false;
  @State outputTable: OutputTable | null = null;

  /**
   * 「表格视图」入口：把终端里**已经打印出来的**输出扫一遍，识别最后一段可表格化的块。
   *
   * 数据来源 = 回滚缓冲 + 当前屏（VtTerminal 暴露的两段），顺序与用户看到的完全一致
   *（回滚行在前、当前屏在后）。
   *
   * 为什么不用「命令 → 输出行范围」定位：远端 OSC 只上报命令文本（无退出码、无行号），
   * 本地也没有把标记锚到行上的机制（见 OutputTableParser 头部的说明）。所以只能靠
   * 输出自身的形状识别 —— 这也正是既有 MonitorProtocolParser 那套范式能直接照抄的原因。
   */
  openOutputTable(): void {
    const tab = this.activeTab;
    const vt = tab.vt;
    if (tab.kind !== 'terminal' || !tab.connected || vt === null) {
      this.getUIContext().getPromptAction().showToast({ message: '请先连接会话' });
      return;
    }
    const lines: string[] = [];
    const sb = vt.getScrollback();
    // 只看末尾若干行：一张表不会长到几千行，全量扫描白费（SCROLLBACK_MAX 是 2 万行）
    const from = sb.length > 400 ? sb.length - 400 : 0;
    for (let i = from; i < sb.length; i++) {
      lines.push(segsToLine(sb[i]));
    }
    const frame = vt.getFrame();
    for (const l of frame.lines) {
      lines.push(l);
    }
    const t = detectOutputTable(lines);
    if (t === null) {
      this.getUIContext().getPromptAction().showToast({
        message: '没识别到可表格化的输出（支持 ls -l / df -h / docker ps / kubectl get）',
      });
      return;
    }
    this.outputTable = t;
    this.showOutputTable = true;
    hilog.info(DOMAIN, 'quickcore', 'output table: %{public}s rows=%{public}d cols=%{public}d',
      t.id, t.rows.length, t.headers.length);
  }

  // ── 服务器病历本 / 每日运维战报（数据层 model/ops/OpsStore.ets）──────────────
  // 两个插件共用一个事件与计数存储：病历本读「事件明细」（谁连过/断开/告警/拦截/部署重启），
  // 战报读「当天聚合」（连接台数/命令数/最常用命令/拦截次数）。落盘与 30 天保留都在数据层里。
  @State showOpsReport: boolean = false;
  @State opsReport: OpsDailyReport = emptyOpsReport();
  @State showMachineRecord: boolean = false;
  @State machineRows: MachineRow[] = [];

  /**
   * 病历本/战报里标识「一台机器」。与告警通知里的取法保持一致（会话显示名 → host:port），
   * 会话对象缺失时退回标签标题 —— 至少还能看出是哪个标签。
   */
  private opsHostOf(tab: TermTab): string {
    return tab.session ? tab.session.displayHost() : tab.title;
  }

  /** 「每日运维战报」：现算一份今日快照再弹窗（顺带把挂起的写入落一次盘） */
  openOpsReport(): void {
    OpsStore.flushNow();
    this.opsReport = OpsStore.report();
    this.showOpsReport = true;
    hilog.info(DOMAIN, 'ops', 'report host=%{public}d cmd=%{public}d guard=%{public}d',
      this.opsReport.hostCount, this.opsReport.cmd, this.opsReport.guard);
  }

  /** 「服务器病历本」：现取机器列表再弹窗；时间线在点机器时按需取（见弹窗的 load 回调） */
  openMachineRecord(): void {
    OpsStore.flushNow();
    this.machineRows = OpsStore.machines();
    this.showMachineRecord = true;
  }

  /** 分享战报图：与资产大盘共用同一条链路（落盘 PNG → 系统分享面板），只是锚点不同 */
  private shareOpsReport(pm: image.PixelMap): void {
    this.shareAssetImage(pm, 'ops', OPS_REPORT_SHARE_ID);
  }

  // ── 性能面板 / 存储清理（插件中心 → 运维效率）──────────────────────────────
  // 数据来源分别是 common/Observability.ets（内存计数 + 自采样）与 model/StorageUsage.ets
  //（扫描 + 清理）；页面只做三件事：取样 → 交给弹窗 → 把动作转回数据层。
  @State showPerfPanel: boolean = false;
  @State perfSnap: PerfSnapshot = perfSnapshot();
  @State perfMem: PerfMemInfo = emptyPerfMem();
  @State showStoragePanel: boolean = false;
  @State storageReport: StorageReport = emptyStorageReport();
  @State storageBusy: boolean = false;
  @State storageLastClean: string = '';

  // ── 端口占用（插件中心 →「端口占用」→「打开」）────────────────────────────
  // 采集只能落在 SSH 会话上：Rust 侧的 exec 通道显式要求 ssh_handle（见
  // core/remote_exec.rs 的 ensure_remote_exec_enabled），RDP/VNC 走独立原生引擎、
  // 根本不在 quickterm 的会话表里，Telnet/Serial 没有远端 shell。
  // 所以这里只把「已连接的 SSH 标签页」列为可选主机；一台都没有时如实说明原因。
  @State showPortUsage: boolean = false;
  @State portBusy: boolean = false;
  @State portRows: PortRow[] = [];
  @State portHosts: PortHostOption[] = [];
  @State portHostSel: string = '';
  @State portLabel: string = '';
  @State portErr: string = '';
  @State portOpMsg: string = '';
  @State portAt: number = 0;

  /** 可采集的主机：已连接的 SSH 标签页（判据见上面的注释） */
  private portConnectedHosts(): PortHostOption[] {
    const out: PortHostOption[] = [];
    for (const t of this.tabs) {
      if (t.kind !== 'terminal' || !t.connected || t.sessionId.length === 0) {
        continue;
      }
      const proto = t.session === null ? '' : t.session.proto;
      if (proto !== 'ssh') {
        continue;
      }
      out.push({ sid: t.sessionId, label: this.portHostLabelOf(t) });
    }
    return out;
  }

  private portHostLabelOf(t: TermTab): string {
    if (t.session !== null) {
      return t.session.user + '@' + t.session.host;
    }
    return t.title;
  }

  private portTabOf(sid: string): TermTab | null {
    for (const t of this.tabs) {
      if (t.sessionId === sid) {
        return t;
      }
    }
    return null;
  }

  /** 打开端口占用面板：先算可选主机，再采默认那一台 */
  openPortUsage(): void {
    const hosts = this.portConnectedHosts();
    this.portHosts = hosts;
    this.portOpMsg = '';
    this.showPortUsage = true;
    if (hosts.length === 0) {
      this.portHostSel = '';
      this.portLabel = '';
      this.portRows = [];
      this.portAt = 0;
      this.portErr = '当前没有已连接的 SSH 会话 —— 端口采集要在 SSH 会话上执行命令。'
        + '请先连上一台服务器再打开本插件。';
      return;
    }
    // 默认跟着当前标签页走：用户多半想看的正是眼前这台
    let pick = hosts[0].sid;
    for (const h of hosts) {
      if (h.sid === this.activeTab.sessionId) {
        pick = h.sid;
        break;
      }
    }
    this.queryPortUsage(pick);
  }

  /** 采集一台主机的端口表（结果写回 @State，弹窗只读不请求） */
  queryPortUsage(sid: string): void {
    if (sid.length === 0) {
      this.portErr = '未选择主机';
      return;
    }
    this.portHostSel = sid;
    this.portErr = '';
    const t = this.portTabOf(sid);
    this.portLabel = t === null ? '' : this.portHostLabelOf(t);
    this.portBusy = true;
    const token = newPortToken();
    this.runPortCmd(sid, buildPortListCmd(token), token, 20000)
      .then((r: QuickExecResult): void => {
        this.portBusy = false;
        this.portAt = Date.now();
        const s = r.stdout === null || r.stdout === undefined ? '' : r.stdout;
        const e = r.stderr === null || r.stderr === undefined ? '' : r.stderr.trim();
        const body = takePortExec(s, token);
        if (!body.hit) {
          // 没拿到带 token 的回执：会话断开、命令被后续请求顶掉，或超时兜底先到
          this.portRows = [];
          this.portErr = '没有收到远端回执（' + (e.length > 0 ? e : '会话可能已断开')
            + '）。可点「刷新」重试。';
          return;
        }
        if (body.text.indexOf(PORT_NO_TOOL) >= 0) {
          this.portRows = [];
          this.portErr = PORT_NO_TOOL + ' —— 可先在终端里执行 `ss -tulpn` 确认，'
            + '或为远端安装 iproute2 / net-tools。';
          return;
        }
        this.portRows = parsePortList(body.text);
        if (this.portRows.length === 0 && e.length > 0) {
          this.portErr = '远端返回：' + e;
        }
      });
  }

  /**
   * 在指定会话上执行一条命令并等回执。
   *
   * 与 Index 里其它 quick-exec 消费者不同，这里**不依赖「单在途」的口头约定**：
   * 命令尾巴带着一次性 token，回执里必须出现该 token 才被认领（见 onQuickExec），
   * 所以即便 probe / AI / Docker 同时也有命令在途，也不会互相抢走对方的回执。
   * 本插件内部仍是串行的：同一时刻只留一枚 waiter，后到的会先把前一枚作废。
   */
  private runPortCmd(sid: string, cmd: string, token: string,
    timeoutMs: number): Promise<QuickExecResult> {
    return new Promise<QuickExecResult>((resolve: (r: QuickExecResult) => void): void => {
      const prev = this.portExecWaiter;
      if (prev !== null) {
        this.portExecWaiter = null;
        this.portExecToken = '';
        // 作废上一枚：让它的 Promise 立刻结束，否则那个调用方会一直挂到超时
        prev({ session_id: sid, ok: false, exit_status: null, stdout: '', stderr: 'superseded' });
      }
      let settled: boolean = false;
      let timer: number = -1;
      const done = (r: QuickExecResult): void => {
        if (settled) {
          return;
        }
        settled = true;
        if (timer >= 0) {
          clearTimeout(timer);
        }
        resolve(r);
      };
      timer = setTimeout((): void => {
        // 兜底：远端掉线时可能永远收不到 quick-exec（与 ProcActionDialog 同一条防线）
        if (this.portExecWaiter === done) {
          this.portExecWaiter = null;
          this.portExecToken = '';
        }
        done({ session_id: sid, ok: false, exit_status: null, stdout: '', stderr: 'timeout' });
      }, timeoutMs);
      this.portExecToken = token;
      this.portExecWaiter = done;
      testNapi.quickExecCommand(sid, cmd);
    });
  }

  /** 终止占用某端口的进程；不论成败都回采一次（成功要看到端口已释放） */
  killPortHolder(pid: string, force: boolean): void {
    const sid = this.portHostSel;
    if (pid.length === 0 || sid.length === 0) {
      return;
    }
    const sig = force ? 'SIGKILL' : 'SIGTERM';
    this.portBusy = true;
    this.portOpMsg = '正在向 PID ' + pid + ' 发送 ' + sig + '…';
    const token = newPortToken();
    this.runPortCmd(sid, buildPortKillCmd(pid, force, token), token, 15000)
      .then((r: QuickExecResult): void => {
        const s = r.stdout === null || r.stdout === undefined ? '' : r.stdout;
        const e = r.stderr === null || r.stderr === undefined ? '' : r.stderr.trim();
        const body = takePortExec(s, token);
        if (body.hit && body.rc === 0) {
          this.portOpMsg = '已向 PID ' + pid + ' 发送 ' + sig + '，正在重新采集端口表…';
          hilog.info(DOMAIN, 'quickcore', 'port kill ok pid=%{public}s', pid);
        } else if (body.hit) {
          this.portOpMsg = '终止失败（远端退出码 ' + body.rc.toString() + '）'
            + (e.length > 0 ? '：' + e : '') + ' —— 常见原因是权限不足或进程已不存在。';
        } else {
          this.portOpMsg = '终止命令没有收到回执（会话可能已断开）。';
        }
        // 一律回采：成功要确认端口已释放，失败也要看清单是否已被别人改动
        this.queryPortUsage(sid);
      });
  }

  /** 打开性能面板：取一次快照 + 一次**完整**内存采样（含昂贵的 PSS/原生堆） */
  openPerfPanel(): void {
    this.perfSnap = perfSnapshot();
    this.perfMem = samplePerfMem(true);
    this.showPerfPanel = true;
    hilog.info(DOMAIN, 'quickcore',
      'perf panel: loop=%{public}d jank=%{public}d js=%{public}d rej=%{public}d native=%{public}d',
      this.perfSnap.loopCount, this.perfSnap.jankCount, this.perfSnap.jsErrorCount,
      this.perfSnap.rejectCount, this.perfSnap.nativeFaultCount);
  }

  /** 面板内「刷新采样」：只取便宜档（PSS/原生堆要读 /proc，SDK 明确提示别频繁取） */
  refreshPerfPanel(): void {
    this.perfSnap = perfSnapshot();
    this.perfMem = samplePerfMem(false);
  }

  /** 复制性能诊断（贴给同事时比口述「有点卡」有用得多） */
  copyPerfDiag(): void {
    const s = this.perfSnap;
    const m = this.perfMem;
    const lines: string[] = [];
    lines.push('【性能诊断】' + new Date().toString());
    lines.push('运行时长 ' + Math.floor((Date.now() - s.installedAt) / 60000).toString()
      + ' 分钟；自采样 ' + s.sampleCount.toString() + ' 拍'
      + (s.sampling ? '' : '（未在采样）'));
    lines.push('主线程阻塞 ' + s.loopCount.toString() + ' 次（最差 ' + s.loopWorstMs.toString()
      + ' ms；日志节流 ' + s.loopThrottled.toString() + ' 次）');
    lines.push('界面顿挫 ' + s.jankCount.toString() + ' 次（最差 ' + s.jankWorstMs.toString() + ' ms）');
    lines.push('异常：JS ' + s.jsErrorCount.toString() + '，未捕获 rejection '
      + s.rejectCount.toString() + '，线程 ' + s.globalErrCount.toString());
    lines.push('冻屏 ' + s.freezeCount.toString() + ' 次；原生/系统故障 '
      + s.nativeFaultCount.toString() + ' 次');
    if (m.ok) {
      lines.push('内存 PSS ' + FormatUtil.fmtSize(m.pssKb * 1024)
        + '；ArkTS 堆 ' + FormatUtil.fmtSize(m.heapUsedKb * 1024) + '/'
        + FormatUtil.fmtSize(m.heapTotalKb * 1024)
        + '；原生堆 ' + FormatUtil.fmtSize(m.nativeAllocKb * 1024));
      lines.push('GC ' + m.gcCount.toString() + ' 次 / ' + m.gcTimeMs.toString()
        + ' ms；应用 CPU ' + Math.round(m.cpuUsage * 100).toString() + '%');
    }
    lines.push('---- 最近事件 ----');
    for (const e of s.events.slice(-20)) {
      lines.push('  ' + new Date(e.t).toTimeString().substring(0, 8) + ' [' + e.kind + '] ' + e.detail);
    }
    try {
      const paste = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, lines.join('\n'));
      pasteboard.getSystemPasteboard().setDataSync(paste);
      this.getUIContext().getPromptAction().showToast({ message: '性能诊断已复制' });
    } catch (e) {
    }
  }

  /** 打开存储面板并扫一次 */
  openStoragePanel(): void {
    this.showStoragePanel = true;
    this.storageLastClean = '';
    this.rescanStorage();
  }

  /**
   * 重扫。清理之后也走这里 —— 面板上的「清理前后对比」就是靠重扫后的数字说话，
   * 而不是靠清理函数自报的数字（那样两个数打架时无从判断）。
   */
  rescanStorage(): void {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    this.storageBusy = true;
    // 扫描是同步递归列目录（录像多时有几百毫秒），先让「处理中…」画出来再跑
    setTimeout((): void => {
      this.storageReport = scanStorage(ctx.filesDir, ctx.cacheDir);
      this.storageBusy = false;
      hilog.info(DOMAIN, 'quickcore', 'storage scan: sandbox=%{public}d cleanable=%{public}d',
        this.storageReport.totalBytes, this.storageReport.cleanableBytes);
    }, 0);
  }

  /** 按分类清理一行（key 见 StorageUsage 的 SK_*） */
  cleanStorageItem(key: string): void {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    let res: CleanResult = { files: 0, bytes: 0 };
    if (key === SK_REDB_BAK) {
      res = cleanRedbBackups(ctx.filesDir);
    } else if (key === SK_RECORDINGS) {
      // 行内的「清理…」= 保守默认保留最近 30 天；要更彻底用面板下方的按钮
      res = cleanRecordings(ctx.filesDir + '/recordings', 30);
    } else if (key === SK_LOGS) {
      res = cleanLogs(ctx.filesDir + '/logs');
    } else if (key === SK_CACHE) {
      res = cleanCacheTemp(ctx.cacheDir, CACHE_MIN_AGE_MS);
    }
    this.storageLastClean = '已清理 ' + res.files.toString() + ' 个文件，释放 '
      + FormatUtil.fmtSize(res.bytes);
    this.rescanStorage();
  }

  /** 清录像：keepDays <= 0 = 全部清空 */
  cleanRecordingsAction(keepDays: number): void {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    const res = cleanRecordings(ctx.filesDir + '/recordings', keepDays);
    this.storageLastClean = (keepDays > 0
      ? '录像已保留最近 ' + keepDays.toString() + ' 天：'
      : '录像已全部清空：') + '清理 ' + res.files.toString() + ' 个文件，释放 '
      + FormatUtil.fmtSize(res.bytes);
    this.rescanStorage();
  }

  /**
   * 清理全部可清理项。
   *
   * **录像不在其中**：那是用户自己录下来的内容，删多少必须由人明确选择保留期，
   * 不能混进「全部清理」里被顺手抹掉。面板上也是这么写的。
   */
  cleanAllStorage(): void {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    const bak = cleanRedbBackups(ctx.filesDir);
    const logs = cleanLogs(ctx.filesDir + '/logs');
    const cache = cleanCacheTemp(ctx.cacheDir, CACHE_MIN_AGE_MS);
    const files = bak.files + logs.files + cache.files;
    const bytes = bak.bytes + logs.bytes + cache.bytes;
    this.storageLastClean = '已清理 ' + files.toString() + ' 个文件，释放 '
      + FormatUtil.fmtSize(bytes) + '（未动录像 —— 录像请用下面的保留天数按钮）';
    this.rescanStorage();
  }

  /** 读诊断日志尾部（面板是 tail 视角，不是全文阅读器） */
  refreshConnDiagLog(): void {
    try {
      if (this.diagLogPath.length === 0 || !fs.accessSync(this.diagLogPath)) {
        this.connDiagLog = '（暂无诊断日志：它在连接断开 / 失败时才会写入）';
        return;
      }
      const text = fs.readTextSync(this.diagLogPath);
      const lines = text.split('\n').filter((l: string): boolean => l.trim().length > 0);
      const tail = lines.slice(Math.max(0, lines.length - CONN_DIAG_TAIL_LINES));
      this.connDiagLog = tail.length > 0 ? tail.join('\n') : '（诊断日志为空）';
    } catch (e) {
      this.connDiagLog = '（读取诊断日志失败）';
    }
  }

  /**
   * 测一次远端往返：下发一条极轻的 echo，量到回执为止。
   *
   * 注意口径：命令走的是与应用其它「一次性命令」共用的通道（远端通道数上限 1），
   * 所以数值里可能含排队时间 —— 对「敲下去多久有反应」这个问题来说，这个口径正好。
   */
  probeConnLatency(): void {
    const tab = this.activeTab;
    if (tab.sessionId === '' || !tab.connected) {
      return;
    }
    if (this.probeExecWaiter !== null) {
      return; // 单在途：上一发还没回来
    }
    this.connDiagRttBusy = true;
    this.connDiagProbeAt = Date.now();
    this.connDiagProbeSid = tab.sessionId;
    this.probeExecWaiter = (_r: QuickExecResult): void => {
      const ms = Math.max(0, Date.now() - this.connDiagProbeAt);
      this.connDiagRttBusy = false;
      this.connDiagRtt = ms;
      const h = this.connDiagRttHist.slice();
      h.push(ms);
      this.connDiagRttHist = h.slice(Math.max(0, h.length - 6));
    };
    const rc = testNapi.quickExecCommand(tab.sessionId, 'echo -n q');
    if (rc < 0) {
      this.probeExecWaiter = null;
      this.connDiagRttBusy = false;
      this.getUIContext().getPromptAction().showToast({ message: '延迟探测下发失败' });
      return;
    }
    // 兜底解锁：远端不回（掉线/卡死）时别让按钮永远停在「测量中」
    setTimeout((): void => {
      if (this.probeExecWaiter !== null) {
        this.probeExecWaiter = null;
        this.connDiagRttBusy = false;
        this.connDiagRtt = -1;
      }
    }, 8000);
  }

  /** 面板里的连接字段：session 可能为空（标签刚建/已断开），统一在这里兜底 */
  private connDiagField(which: string): string {
    const s = this.activeTab.session;
    if (s === null || s === undefined) {
      return which === 'name' ? this.activeTab.title : '';
    }
    if (which === 'name') {
      return s.displayName();
    }
    if (which === 'proto') {
      return s.proto;
    }
    if (which === 'host') {
      return s.host;
    }
    if (which === 'port') {
      // Session.port 是字符串（默认 '22'），串口会话为设备节点，这里只管非空
      return s.port;
    }
    if (which === 'user') {
      return s.user;
    }
    return '';
  }

  /** 复制一份诊断摘要（贴给同事排查，比口述「什么现象」有效） */
  copyConnDiag(): void {
    const lines: string[] = [];
    lines.push('会话: ' + this.connDiagField('name'));
    lines.push('协议: ' + this.connDiagField('proto').toUpperCase());
    lines.push('地址: ' + this.connDiagField('host') + ':' + this.connDiagField('port'));
    lines.push('用户: ' + this.connDiagField('user'));
    lines.push('状态: ' + this.status);
    lines.push('延迟: ' + (this.connDiagRtt < 0 ? '未测' : this.connDiagRtt.toString() + ' ms'));
    // 四类探针的结果也一起复制：贴给同事时「端口通不通 / 证书到期没 / 解析到哪台 / 路径长什么样」
    // 比只有延迟有用得多（每一项都带上「谁测的」，避免把远端视角当成设备视角）
    if (this.connDiagPortRows.length > 0) {
      lines.push('---- 端口连通（本机 TCP）: '
        + summarizePorts(this.connDiagPortRows, parseInt(this.connDiagField('port'), 10)) + ' ----');
      for (const r of this.connDiagPortRows) {
        lines.push('  ' + r.port.toString() + (r.service.length > 0 ? ' ' + r.service : '')
          + ' ' + (r.ok ? '通 ' + r.ms.toString() + 'ms' : '不通')
          + (r.note.length > 0 ? ' [' + r.note + ']' : ''));
      }
    }
    if (this.connDiagTlsInfo.ok || this.connDiagTlsInfo.errorText.length > 0) {
      lines.push('---- TLS 证书（本机握手，端口 ' + this.connDiagTlsPort + '）----');
      lines.push('  主体: ' + this.connDiagTlsInfo.subject);
      lines.push('  签发者: ' + this.connDiagTlsInfo.issuer);
      lines.push('  有效期: ' + fmtCertDate(this.connDiagTlsInfo.notBeforeMs) + ' → '
        + fmtCertDate(this.connDiagTlsInfo.notAfterMs));
      lines.push('  信任: ' + (this.connDiagTlsInfo.rootTrusted ? '受信任根' : '未通过信任校验')
        + (this.connDiagTlsInfo.hostMismatch ? '（主机名不匹配）' : ''));
      if (this.connDiagTlsInfo.fingerprint.length > 0) {
        lines.push('  SHA-256: ' + this.connDiagTlsInfo.fingerprint);
      }
      if (this.connDiagTlsInfo.errorText.length > 0) {
        lines.push('  错误: ' + this.connDiagTlsInfo.errorText);
      }
    }
    if (this.connDiagDnsRows.length > 0) {
      lines.push('---- DNS 解析（远端视角）----');
      for (const d of this.connDiagDnsRows) {
        lines.push('  ' + d.kind + ': ' + d.value);
      }
    }
    if (this.connDiagHops.length > 0) {
      lines.push('---- 逐跳（远端视角 → ' + this.connDiagHopsTarget + '）----');
      for (const h of this.connDiagHops) {
        lines.push('  ' + h.idx.toString() + '  ' + h.host + '  '
          + (h.ms >= 0 ? h.ms.toString() + ' ms' : '*')
          + (h.loss >= 0 ? '  丢包 ' + h.loss.toString() + '%' : ''));
      }
    }
    lines.push('---- ssh-diag.log 尾部 ----');
    lines.push(this.connDiagLog);
    const text = lines.join('\n');
    try {
      const paste = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, text);
      pasteboard.getSystemPasteboard().setDataSync(paste);
      this.getUIContext().getPromptAction().showToast({ message: '诊断信息已复制' });
    } catch (e) {
      hilog.error(DOMAIN, 'quickcore', 'conn diag copy err: %{public}s', JSON.stringify(e));
    }
  }

  // ── 连续任务（长时任务）────────────────────────────────────────────────
  // 退到后台后系统会**冻结**应用：传输停在中途、录制断掉；更隐蔽的是监控阈值告警
  // 也不会再判定（告警通知只在应用处于后台时推送，冻结后就永远推不出来）。
  // 这里把「当前有哪些长活儿在跑」报给系统换一次连续任务，让它们在后台真的能跑完。
  private keepAlive: BackgroundKeepAlive = new BackgroundKeepAlive();

  /**
   * 重算保活理由并同步给系统。**幂等，且不依赖调用时机** —— 因此由监控定时器每 2 秒
   * 兜底调用一次（见 aboutToAppear）：各长活儿的启停点无需逐一接线，状态最多 2 秒后收敛，
   * 漏接一处也不会漏保活；而一旦所有长活儿结束，理由集合为空即刻释放，不白占系统名额。
   */
  private syncKeepAlive(): void {
    const reasons: string[] = [];
    if (this.downloading || this.uploading || this.uploadQueue.length > 0) {
      reasons.push('transfer');
    }
    if (this.recordingSids.size > 0) {
      reasons.push('record');
    }
    if (this.batchRunning) {
      reasons.push('batch');
    }
    if (this.dockerBusyId.length > 0 || this.dockerComposeBusy.length > 0) {
      reasons.push('docker');
    }
    try {
      this.keepAlive.sync(this.getUIContext().getHostContext() as common.UIAbilityContext, reasons);
    } catch (e) {
      hilog.error(DOMAIN, 'quickcore', 'keepAlive sync err: %{public}s', JSON.stringify(e));
    }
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
      // 活动标签没在录：录制条走「后台录制中 · N 个会话」分支，给它所有在录文件的总大小
      this.recSizeText = this.recSizeTextAll();
      return;
    }
    const total = Math.max(0, Math.floor((Date.now() - started) / 1000));
    this.recElapsed = this.pad2(Math.floor(total / 3600)) + ':'
      + this.pad2(Math.floor((total % 3600) / 60)) + ':' + this.pad2(total % 60);
    const bytes = this.recBytesOf(tab.sessionId);
    this.recSizeText = bytes > 0 ? FormatUtil.fmtSize(bytes) : '';
  }

  /**
   * 已录字节数 = 内核的 written_bytes + queued_bytes。
   *
   * 为什么不 stat 录制文件：内核为省写盘开销把待写数据先排进**内存缓冲**，会话安静时
   * 可以长时间不落盘 —— 文件大小会一直读到 0（真机现象就是「实时大小一直是 0B」）。
   * 这两个计数内核自己就有（RecordingStatus），直接问它才是真话。
   * 拿不到状态时（极少：sink 还没建起来）退回按文件大小算，至少不是永远空白。
   */
  private recBytesOf(sid: string): number {
    if (sid.length === 0) {
      return 0;
    }
    try {
      const raw = testNapi.quickRecStatus(sid);
      if (raw.length > 0) {
        const st = JSON.parse(raw) as Record<string, Object>;
        const written = (st['writtenBytes'] as number) ?? 0;
        const queued = (st['queuedBytes'] as number) ?? 0;
        return written + queued;
      }
    } catch (e) {
      hilog.warn(DOMAIN, 'quickcore', 'rec status err: %{public}s', JSON.stringify(e));
    }
    const p = this.recordingPaths.get(sid);
    return p !== undefined && p.length > 0 ? this.recFileBytes(p) : 0;
  }

  /** 单个录制文件的当前大小；raw 模式的 .raw.log 伴侣文件一并算上（同模板生成） */
  private recFileBytes(path: string): number {
    let total = 0;
    try {
      total += fs.statSync(path).size;
    } catch (e) {
      // 文件还没落盘：0
    }
    if (path.endsWith('.log') && !path.endsWith('.raw.log')) {
      const raw = path.substring(0, path.length - 4) + '.raw.log';
      try {
        total += fs.statSync(raw).size;
      } catch (e) {
        // 非 raw 模式没有这个文件：忽略
      }
    }
    return total;
  }

  /** 所有「正在录制」会话的已录总字节（只算在录的：已停止的路径留在 Map 里是为了导出） */
  private recSizeTextAll(): string {
    let total = 0;
    this.recordingSids.forEach((sid: string): void => {
      total += this.recBytesOf(sid);
    });
    return total > 0 ? FormatUtil.fmtSize(total) : '';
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
    // 录制的启停在这里收敛，顺手对齐长时任务：录制是后台最容易被冻断的长活儿
    this.syncKeepAlive();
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

  // ── 会话回放（时间机器）───────────────────────────────────────────────────
  // 把录制文件还原成可按时间播放的「录像」：解析与时间轴在 model/SessionReplay.ets，
  // 播放与画面重建在 view/SessionReplayDialog.ets（复用终端自己的 VtTerminal）。
  @State showReplay: boolean = false;
  @State replayName: string = '';
  private replayTimeline: ReplayTimeline | null = null;
  private replayPath: string = '';

  /**
   * 打开回放。只读文件**末尾** 2MB：回放关心的是「最后那几分钟」，
   * 而几 MB 的 transcript 全量解析会让开窗明显卡顿。
   */
  openReplay(path: string, name: string): void {
    try {
      const size = fs.statSync(path).size;
      const cap = 2 * 1024 * 1024;
      const offset = size > cap ? size - cap : 0;
      const text = fs.readTextSync(path,
        { offset: offset, length: size - offset, encoding: 'utf-8' });
      const timeline = parseReplay(text, true);
      if (timeline.records.length === 0) {
        this.getUIContext().getPromptAction().showToast({ message: '该录制没有可回放的内容' });
        return;
      }
      this.replayTimeline = timeline;
      this.replayName = name;
      this.replayPath = path;
      this.showReplay = true;
      this.sftpLog('▶ 回放 ' + name + '（' + timeline.records.length.toString() + ' 条记录）');
    } catch (e) {
      hilog.error(DOMAIN, 'quickcore', 'replay read err: %{public}s', JSON.stringify(e));
      this.getUIContext().getPromptAction().showToast({ message: '无法读取该录制文件' });
    }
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
      lines.push(segsToLine(sb[i]).replace(/\s+$/, ''));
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
          const ts = this.testSerialSession;
          // 外部串口（USB / 蓝牙）：会话建好不等于链路能开，必须真的打开一次再判定成败
          if (ts !== null && isExternalSerialTransport(ts.serialTransport)) {
            this.testSerialSession = null;
            this.openTestSerialLink(ts, sid);
            return;
          }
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
        // 外部串口（USB / 蓝牙）：此刻才拿到 sessionId，建立物理链路并开始双向泵数据
        if (tab.session && isExternalSerialTransport(tab.session.serialTransport)) {
          this.attachExternalSerialLink(tab);
        }
        this.showConnecting = false;
        this.showConnectFail = false;
        // 资产大盘：记一次登录成功（「测试连接」在上面已提前 return，不计入）
        AssetStats.addLogin(true);
        // 病历本：记一次「谁连过」（主机 + 账号）—— 这是它最核心的一类事件
        OpsStore.recordConnect(this.opsHostOf(tab), tab.session ? tab.session.user : '');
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
              this.getUIContext().getFocusController().requestFocus(this.termAreaId());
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
      // ZMODEM（终端内 rz/sz）：事件名同样带 sessionId，与 terminal-output-* 一套写法
      if (event.startsWith('zmodem-event-')) {
        this.onZmodemEvent(event.substring('zmodem-event-'.length), payload);
        return;
      }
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
        }
        // 分屏下两格都要刷新：非活动窗格虽然不接收输入，但它在屏幕上是活的
        if (this.isVisibleTab(tab.id)) {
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
      // 3.5 外部串口上行：终端要发给设备（USB / 蓝牙）的字节
      if (event.startsWith('serial-tx-')) {
        const txSid = event.substring('serial-tx-'.length);
        hilog.info(DOMAIN, 'serial', 'uplink event sid=%{public}s payloadLen=%{public}d',
          txSid, payload.length);
        this.onSerialUplink(txSid, payload);
        return;
      }
      // 3.45 会话级错误：native 按会话 ID 上报（串口 / Telnet 走这条）。
      //      紧随其后还会发 session-closed-<sid> 负责断开并改状态，这里只让用户看见失败原因，
      //      否则链路断了界面上只会「悄悄变灰」，排查时无从下手。
      if (event.startsWith('session-error-')) {
        const errSid = event.substring('session-error-'.length);
        let errMsg = payload;
        try {
          // native 侧传的是 String，emit 后会二次 JSON 编码成 "\"...\""，这里还原成原文
          const parsed = JSON.parse(payload) as string;
          if (typeof parsed === 'string') {
            errMsg = parsed;
          }
        } catch (e) {
          // payload 本就是普通文本，直接用原文
        }
        hilog.warn(DOMAIN, 'quickcore', '会话错误 sid=%{public}s: %{public}s', errSid, errMsg);
        this.getUIContext().getPromptAction().showToast({ message: errMsg });
        return;
      }
      // 4. 会话关闭
      if (event.startsWith('session-closed-')) {
        const sid = event.substring('session-closed-'.length);
        const tab = this.tabs.find((t: TermTab): boolean => t.sessionId === sid);
        if (!tab) {
          return;
        }
        // 释放外部串口链路，避免读写循环悬留
        this.detachExternalSerialLink(tab.id);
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
      if (event === 'quick-docker-compose') {
        this.onQuickDockerCompose(payload);
        return;
      }
      // 日志跟随是高频事件，不并入上面的 probe 摘要打印，否则一行日志刷一次 hilog
      if (event === 'quick-docker-logs') {
        this.onQuickDockerLogs(payload);
        return;
      }
      if (event === 'quick-docker-logs-end') {
        this.onQuickDockerLogsEnd(payload);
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

  // RDP 文件剪贴板：把本地文件「报价」到远端剪贴板（cliprdr 文件流通道，原生桥已备）。
  // 之后在远程电脑的资源管理器里直接 Ctrl+V，服务端通过 FileContentsRequest 拉取文件内容。
  private rdpSendFiles(): void {
    const sid = this.rdpState.sessionId;
    if (!this.isRdpActive() || sid <= 0) {
      this.getUIContext().getPromptAction().showToast({ message: 'RDP 未连接' });
      return;
    }
    try {
      const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const docPicker = new picker.DocumentViewPicker(ctx);
      docPicker.select({ maxSelectNumber: 5 }).then((uris: string[]): void => {
        if (uris.length === 0) {
          return;
        }
        // picker 返回的是 file://media/... uri，原生桥只认真实绝对路径：先拷到沙盒缓存
        const paths: string[] = [];
        for (const uri of uris) {
          try {
            const src = fs.openSync(uri, fs.OpenMode.READ_ONLY);
            const tmp = ctx.cacheDir + '/clip_' + Date.now() + '_' + src.name;
            const dst = fs.openSync(tmp, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
            fs.copyFileSync(src.fd, dst.fd);
            fs.closeSync(src.fd);
            fs.closeSync(dst.fd);
            paths.push(tmp);
          } catch (e) {
            hilog.error(DOMAIN, 'quickcore', 'rdp file clip copy err: %{public}s', JSON.stringify(e));
          }
        }
        if (paths.length === 0) {
          this.getUIContext().getPromptAction().showToast({ message: '文件读取失败' });
          return;
        }
        const okFlag = testNapi.rdpSetClipboardFiles(sid, paths);
        hilog.info(DOMAIN, 'quickcore', 'rdpSetClipboardFiles ok=%{public}s n=%{public}d',
          String(okFlag), paths.length);
        this.getUIContext().getPromptAction().showToast({ message: okFlag
          ? '已放入远端剪贴板，到远程电脑上粘贴即可'
          : '发送失败（远端不支持文件剪贴板或通道未就绪）' });
      }).catch((e: BusinessError): void => {
        hilog.info(DOMAIN, 'quickcore', 'rdp file picker err %{public}d', e.code);
      });
    } catch (e) {
      this.getUIContext().getPromptAction().showToast({ message: '文件选择器不可用' });
    }
  }

  // RDP 剪贴板粘贴：读取系统剪贴板文本，经剪贴板重定向推送到远端剪贴板
  private rdpPasteClipboard(): void {    const sid = this.rdpState.sessionId;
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
        parseMonitorStats(tab, p['data'] as string);
        // 阈值告警（CPU/内存/磁盘均已更新完毕）
        this.checkAlerts(tab);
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
        parseSysInfoText(tab, p['data'] as string);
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
        parseProcsText(tab, p['data'] as string);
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
    // 端口占用插件在途：命令尾巴自带一次性 token，只有回执里带着这枚 token 才认领 ——
    // 这是本插件与 probe / AI / Docker 同时有命令在途时仍能各拿各的回执的依据
    //（quick-exec 的负载里没有 requestId）。
    // 位置刻意排在最前：① token 是唯一严格判据，谁的回执都不会被它误抢；
    // ② 它不依赖 tab 还在不在 —— 会话刚断开时回执同样要认领，好让面板立刻给出
    //    准确提示，而不是干等到兜底超时。
    if (this.portExecWaiter !== null) {
      const ps = r.stdout === null || r.stdout === undefined ? '' : r.stdout;
      if (takePortExec(ps, this.portExecToken).hit) {
        const pw = this.portExecWaiter;
        this.portExecWaiter = null;
        this.portExecToken = '';
        pw(r);
        return;
      }
    }
    const tab = this.tabs.find((t: TermTab): boolean => t.sessionId === r.session_id);
    if (!tab) {
      return;
    }
    // 连接诊断的延迟探针在途：先认领（那是我们自己发的 echo，认领顺序放在业务链路之前，
    // 避免它的回执被下面任一条链路误当成自己的结果）
    if (this.probeExecWaiter !== null && r.session_id === this.connDiagProbeSid) {
      const pw = this.probeExecWaiter;
      this.probeExecWaiter = null;
      this.connDiagProbeSid = '';
      pw(r);
      return;
    }
    // AI 工具调用正在等待本会话的执行回执：优先交给 AI 链路认领（AI 在途且
    // 命令发往当前标签会话时才认领，避免误抢进程操作等其他调用方的回执）。
    if (this.aiExecWaiter !== null && this.aiBusy && r.session_id === this.activeTab.sessionId) {
      const w = this.aiExecWaiter;
      this.aiExecWaiter = null;
      w(r);
    }
    // Docker 写操作在途：交还给它的 Promise 后直接返回。Docker 命令的结果由发起方
    // 自己提示（toast）并刷新列表，不参与下面「进程操作」那套 execOut / 摘除进程行的回写。
    if (this.dockerExecWaiter !== null) {
      const dw = this.dockerExecWaiter;
      this.dockerExecWaiter = null;
      dw(r);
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

  // ══════════════════════════════════════════════════════════════════════════
  // Docker 写操作通道
  //
  // 远端 Docker 的读写能力不对称：读走专用采集通道（quickDockerQuery /
  // quickDockerResourcesQuery / quickDockerInspectQuery），写则统一经通用的一次性
  // 命令通道 quickExecCommand 下发 —— 启停/删除/日志/pull 都是普通 shell 命令，
  // 不必为它们再在 native 层开接口。回执同样走 quick-exec 事件，由 onQuickExec
  // 按「单在途」约定交还到这里的 Promise。
  // ══════════════════════════════════════════════════════════════════════════

  /**
   * 在当前会话上执行一条 Docker 命令并等待 quick-exec 回执。
   *
   * 单在途：同一时刻只允许一条 Docker 命令在途。串行是刻意的 —— quick-exec
   * 负载里没有 requestId，只能靠「同时只有一条在途」保证回执归属正确；顺带也让
   * 「执行中」的 UI 状态简单可靠（一个 dockerBusyId 就够）。
   *
   * 入队而不是直接下发：日志「跟随」会定期自动重取，如果它和用户点下的删除并发，
   * 两条命令同时在途就会让回执串台（先回来的那条会被错误地交给后一条的等待者）。
   * 排队后所有调用方共享同一份串行保证，互不干扰。
   */
  private dockerExec(cmd: string, timeoutMs: number = 20000): Promise<QuickExecResult> {
    return new Promise<QuickExecResult>((resolve: (r: QuickExecResult) => void): void => {
      this.dockerQueue.push({ cmd, timeoutMs, resolve });
      this.pumpDockerQueue();
    });
  }

  /** 从队列取下一件工作下发；已在途则直接返回，由完成回调驱动下一件 */
  private pumpDockerQueue(): void {
    if (this.dockerJobRunning) {
      return;
    }
    const job = this.dockerQueue.shift();
    if (job === undefined) {
      return;
    }
    const tab = this.activeTab;
    if (!tab.connected || tab.sessionId.length === 0) {
      job.resolve({ session_id: '', ok: false, exit_status: null, stdout: '', stderr: '当前会话未连接' });
      this.pumpDockerQueue();
      return;
    }

    this.dockerJobRunning = true;
    let settled = false;
    const finish = (r: QuickExecResult): void => {
      if (settled) {
        return;
      }
      settled = true;
      this.dockerExecWaiter = null;
      this.dockerJobRunning = false;
      job.resolve(r);
      this.pumpDockerQueue();
    };
    this.dockerExecWaiter = finish;
    // 兜底解锁：远端掉线 / 命令卡住时收不到 quick-exec，别让队列永远卡在「执行中」
    setTimeout((): void => {
      finish({
        session_id: tab.sessionId, ok: false, exit_status: null, stdout: '',
        stderr: '命令执行超时（' + Math.round(job.timeoutMs / 1000) + ' 秒无回执）',
      });
    }, job.timeoutMs);
    testNapi.quickExecCommand(tab.sessionId, job.cmd);
  }

  /** 回执里的失败原因：优先 stderr，其次退出码 */
  private execFailText(r: QuickExecResult): string {
    if (r.stderr.trim().length > 0) {
      // 远端报错可能很长，只取首行够用
      const first = r.stderr.trim().split('\n')[0];
      return first.length > 120 ? first.substring(0, 120) + '…' : first;
    }
    return r.exit_status === null ? '未知错误' : ('退出码 ' + String(r.exit_status));
  }

  /**
   * 执行一条针对某个 Docker 对象的写命令：置忙 → 执行 → 提示 → 回拉列表。
   *
   * 成功后立刻重拉一次容器列表：等下一轮 10s 轮询会让用户以为操作没生效
   * （与进程操作里 kill 后立即回拉列表是同一个理由）。
   * useSessionId 供调用方锁定发起时的那条会话，避免 await 期间用户切了标签。
   */
  private async runDockerAction(cmd: string, busyId: string, okText: string,
    refresh: () => void): Promise<void> {
    this.dockerBusyId = busyId;
    const r = await this.dockerExec(cmd);
    this.dockerBusyId = '';
    if (r.ok) {
      this.getUIContext().getPromptAction().showToast({ message: okText, duration: 1500 });
      refresh();
    } else {
      this.getUIContext().getPromptAction().showToast({
        message: '操作失败：' + this.execFailText(r), duration: 3000,
      });
    }
  }

  /** 容器生命周期：start / stop / restart / pause / unpause / rm */
  runContainerAction(op: string, containerId: string, verb: string): void {
    // rm 需要额外 -f：容器仍在运行时直接删会失败，而用户点「删除」就是要它走
    const cmd = op === 'rm'
      ? ('docker rm -f ' + containerId)
      : ('docker ' + op + ' ' + containerId);
    this.runDockerAction(cmd, containerId, '已' + verb,
      (): void => {
        this.probeDockerOnce();
      });
  }

  /** 打开容器动作面板（卡片上的「⋯」入口） */
  openContainerAction(c: DockerContainerRow): void {
    this.dockerActionTarget = c;
  }

  /** 动作面板回调：按 key 分发。所有命令都在 Index 拼装，面板本身不接触命令串 */
  onContainerActionKey(key: string): void {
    const c = this.dockerActionTarget;
    if (c === null) {
      return;
    }
    this.dockerActionTarget = null;
    if (key === 'logs') {
      this.openDockerLogs(c);
      return;
    }
    if (key === 'shell') {
      // 进入容器会新开一个终端标签：容器弹窗留在前台只会挡住刚打开的那个会话，
      // 所以这里直接收起弹窗（并清掉详情选中态，与外壳的 onClose 保持一致）。
      this.showDocker = false;
      this.activeTab.dockerInspectId = '';
      this.openContainerShell(c);
      return;
    }
    const verb: string = key === 'rm' ? '删除' : key === 'unpause' ? '恢复'
      : key === 'stop' ? '停止' : key === 'restart' ? '重启'
        : key === 'pause' ? '暂停' : '启动';
    this.runContainerAction(key, c.id, verb);
  }

  /**
   * 进入容器 shell：以当前会话为模板开一个新标签，连上后自动执行 docker exec。
   *
   * 走「复用交互式 shell + pendingCmd」而不是 SSH 的 exec channel：前者天然有 TTY
   * （docker exec -it 需要），退出容器后还会回到原来的 shell，不会把标签一起关掉。
   * 新标签用的是会话副本（新 id，不落库），所以不会污染用户的会话列表。
   */
  openContainerShell(c: DockerContainerRow): void {
    const base = this.activeTab;
    const s = base.session;
    if (!s || !base.connected || base.sessionId.length === 0) {
      this.getUIContext().getPromptAction().showToast({ message: '当前会话未连接' });
      return;
    }
    const copy = s.copy();
    copy.name = s.name + ' · ' + c.name;
    this.connectSession(copy, 'docker exec -it ' + c.id + ' sh');
    this.getUIContext().getPromptAction().showToast({ message: '正在打开容器 shell：' + c.name });
  }

  /**
   * 查看容器日志：先一次性拉最近 200 行塞进弹窗，立刻有内容可看。
   * `2>&1` 是刻意的 —— 容器可能已退出（docker logs 会往 stderr 写报错），
   * 合并后用户至少能在同一个框里看到原因，而不是面对一个空白面板。
   * 打开新目标时顺手停掉上一轮跟随：那条 `-f` 长连接属于上一个容器，留着只会空跑。
   */
  async openDockerLogs(c: DockerContainerRow): Promise<void> {
    this.stopDockerLogsFollow();
    this.dockerLogsTarget = c;
    this.dockerLogsText = '';
    this.dockerLogsLoading = true;
    // 跟随流跟着会话走：在这里锁定，避免用户切了标签后 `-f` 挂到别的会话上
    this.dockerLogsSid = this.activeTab.sessionId;
    const r = await this.dockerExec(this.dockerLogsCmd(c));
    this.dockerLogsLoading = false;
    this.applyDockerLogsResult(r);
  }

  /** 一次性拉取命令：时间戳开关只影响 -t 这一个标志位 */
  private dockerLogsCmd(c: DockerContainerRow): string {
    const stamps: string = this.dockerLogsTimestamps ? ' --timestamps' : '';
    return 'docker logs --tail ' + String(DOCKER_LOGS_TAIL) + stamps + ' ' + c.id + ' 2>&1';
  }

  private applyDockerLogsResult(r: QuickExecResult): void {
    // 跟随中不做一次性覆盖：流式分片可能已经追加了新行，覆盖回去等于把它们抹掉
    if (this.dockerLogsStreaming) {
      return;
    }
    if (r.ok || r.stdout.trim().length > 0) {
      this.dockerLogsText = r.stdout.trim().length > 0 ? r.stdout : '（该容器暂无日志输出）';
    } else {
      this.dockerLogsText = '读取日志失败：' + this.execFailText(r);
    }
  }

  /** 手动刷新（弹窗标题栏）：跟随中即「重开一次流」，否则做一次性拉取 */
  async refreshDockerLogs(): Promise<void> {
    const c = this.dockerLogsTarget;
    if (c === null) {
      return;
    }
    if (this.dockerLogsStreaming) {
      this.startDockerLogsFollow();
      return;
    }
    if (this.dockerLogsLoading) {
      return;
    }
    this.dockerLogsLoading = true;
    const r = await this.dockerExec(this.dockerLogsCmd(c));
    this.dockerLogsLoading = false;
    // await 期间用户可能关了弹窗或换了目标：结果只认当前这个目标
    const now = this.dockerLogsTarget;
    if (now !== null && now.id === c.id) {
      this.applyDockerLogsResult(r);
    }
  }

  /** 切换时间戳显示：跟随中重开流，否则重新取一次，否则开关看起来没反应 */
  toggleDockerLogsTimestamps(): void {
    this.dockerLogsTimestamps = !this.dockerLogsTimestamps;
    this.refreshDockerLogs();
  }

  /** 切换跟随：开启走 `docker logs -f` 长连接（流式追加），关闭就停掉那条流 */
  toggleDockerLogsFollow(): void {
    if (this.dockerLogsFollow) {
      this.stopDockerLogsFollow();
      return;
    }
    this.startDockerLogsFollow();
  }

  /**
   * 开启日志跟随：native 侧挂一条常驻通道跑 `docker logs -f`，输出分片经
   * `quick-docker-logs` 事件上行，这里只负责把分片追加到正文。
   *
   * 重开（切换时间戳 / 手动刷新）时先停旧的：native 层同 key 会互相顶掉，
   * 但不显式停会白等一次收尾，界面也会短暂停在旧流上。
   */
  private startDockerLogsFollow(): void {
    const c = this.dockerLogsTarget;
    if (c === null) {
      return;
    }
    const sid = this.dockerLogsSid;
    if (sid.length === 0) {
      this.getUIContext().getPromptAction().showToast({ message: '当前会话未连接，无法跟随日志' });
      return;
    }
    this.stopDockerLogsFollow();
    const rc = testNapi.quickDockerLogsFollowStart(sid, c.id, DOCKER_LOGS_TAIL, this.dockerLogsTimestamps);
    if (rc < 0) {
      this.getUIContext().getPromptAction().showToast({ message: '跟随日志失败' });
      return;
    }
    this.dockerLogsStreaming = true;
    this.dockerLogsFollow = true;
    // `-f` 会先把 --tail 行补回来：清空，避免和先前那次一次性结果叠成双份
    this.dockerLogsText = '';
    this.dockerLogsLoading = false;
  }

  /**
   * 停止跟随 / 关弹窗 / 换目标都走这里。
   * 主动停会被 native 侧标记为 cancelled，对应的结束事件到达时前端直接忽略。
   */
  private stopDockerLogsFollow(): void {
    if (this.dockerLogsStreaming) {
      const sid = this.dockerLogsSid;
      if (sid.length > 0) {
        try {
          testNapi.quickDockerLogsFollowStop(sid);
        } catch (e) {
          hilog.error(DOMAIN, 'quickcore', 'docker logs follow stop err: %{public}s', JSON.stringify(e));
        }
      }
    }
    this.dockerLogsStreaming = false;
    this.dockerLogsFollow = false;
  }

  /**
   * 日志流分片：只认「当前正在跟随的那条会话」，其余一律丢弃 ——
   * 换目标 / 停止之后，旧流的尾包仍可能在路上。
   */
  private onQuickDockerLogs(payload: string): void {
    try {
      const p = JSON.parse(payload) as Record<string, Object>;
      const sid = p['session_id'] as string;
      const chunk = p['chunk'] as string;
      if (!this.dockerLogsStreaming || sid !== this.dockerLogsSid
        || chunk === undefined || chunk.length === 0) {
        return;
      }
      // 首片到达即结束「正在读取…」，否则一直挂着看起来像卡死
      this.dockerLogsLoading = false;
      this.appendDockerLogs(chunk);
    } catch (e) {
      hilog.error(DOMAIN, 'quickcore', 'docker logs chunk parse err');
    }
  }

  /**
   * 日志流结束：cancelled=true 是本端主动停的（含重开时的旧流），忽略即可；
   * 否则是远端自己断了（容器退出 / 连接掉线），要把「跟随中」熄掉并说明原因。
   */
  private onQuickDockerLogsEnd(payload: string): void {
    try {
      const p = JSON.parse(payload) as Record<string, Object>;
      const sid = p['session_id'] as string;
      if (sid !== this.dockerLogsSid) {
        return;
      }
      if (p['cancelled'] as boolean) {
        return;
      }
      this.dockerLogsStreaming = false;
      this.dockerLogsFollow = false;
      this.dockerLogsLoading = false;
      if (!(p['ok'] as boolean)) {
        const err = p['error'] as string;
        const reason = err === undefined || err.length === 0 ? '未知错误' : err;
        this.getUIContext().getPromptAction().showToast({
          message: '日志跟随已中断：' + reason, duration: 3000,
        });
      }
    } catch (e) {
      hilog.error(DOMAIN, 'quickcore', 'docker logs end parse err');
    }
  }

  /**
   * 追加一片日志并做体量封顶。
   *
   * ArkUI 的 Text 每帧都要重排整段文本，不停追加会让长会话越来越卡；超限时只保留
   * 末尾一段，并从行首截断 —— 半行日志比少几行更难看，也没法排查。
   */
  private appendDockerLogs(chunk: string): void {
    let next = this.dockerLogsText + chunk;
    if (next.length > DOCKER_LOGS_MAX_CHARS) {
      next = next.substring(next.length - DOCKER_LOGS_MAX_CHARS);
      const nl = next.indexOf('\n');
      if (nl >= 0) {
        next = next.substring(nl + 1);
      }
    }
    this.dockerLogsText = next;
  }

  // ── Docker 资源写操作（镜像 / 卷 / 网络）──────────────────────────────

  /**
   * 查某个镜像 / 卷 / 网络被哪些容器占用。
   *
   * 按需下发，不进监控轮询 —— 只有在用户真的点了删除时才值得多跑一次命令。
   * 检查失败（命令不支持、无权限等）一律当作「查不到占用」返回空数组：
   * 这只是给确认框补充信息，不能因为查不到就挡住删除，最终仍由 docker 自己兜底报错。
   */
  private async dockerResUsers(kind: string, id: string, label: string): Promise<string[]> {
    let cmd: string = '';
    if (kind === 'image') {
      // 悬空镜像（<none>:<none>）没有可用引用，退回用镜像 id 匹配
      const ref: string = label.indexOf('<none>') >= 0 ? id : label;
      cmd = 'docker ps -a --filter ancestor=' + shQuoteLocal(ref) + ' ' + DOCKER_FMT_NAMES;
    } else if (kind === 'volume') {
      cmd = 'docker ps -a --filter volume=' + shQuoteLocal(label) + ' ' + DOCKER_FMT_NAMES;
    } else {
      cmd = 'docker network inspect ' + shQuoteLocal(label) + ' ' + DOCKER_FMT_NET_CONTAINERS;
    }

    const r: QuickExecResult = await this.dockerExec(cmd, 8000);
    if (r.stdout.trim().length === 0) {
      return [];
    }
    const names: string[] = [];
    for (const line of r.stdout.split('\n')) {
      for (const token of line.split(' ')) {
        const name = token.trim();
        if (name.length > 0 && names.indexOf(name) < 0) {
          names.push(name);
        }
      }
    }
    return names;
  }

  /** 占用者名单缩写：确认框放不下太多，超过 5 个就截断 */
  private userListText(users: string[]): string {
    const shown: string[] = users.length > 5 ? users.slice(0, 5) : users;
    return shown.join('、') + (users.length > 5 ? ' 等' : '');
  }

  /**
   * 删除镜像 / 卷 / 网络：先查依赖占用，再二次确认。
   *
   * 三种资源的删除代价差别很大（镜像删了要重新拉、卷删了数据就没了），所以确认
   * 文案必须点名删的是什么，不能笼统问「确定删除？」—— 那是这类工具最常见的误操作来源。
   * 再补一层「谁在用它」：被占用的卷/网络删除必然失败，镜像则会被强制解除引用，
   * 与其让用户对着一句英文 docker 报错发愣，不如在点下确认之前就说清楚。
   */
  async confirmRemoveDockerRes(kind: string, id: string, label: string): Promise<void> {
    const what: string = kind === 'image' ? '镜像' : kind === 'volume' ? '数据卷' : '网络';
    // 依赖检查期间置忙：既是反馈，也顺手挡掉连点（查完再弹框）
    this.dockerBusyId = id;
    const users: string[] = await this.dockerResUsers(kind, id, label);
    this.dockerBusyId = '';

    const risk: string = kind === 'volume' ? '卷里的数据会一并丢失，' : '';
    let usedBy: string = '';
    if (users.length > 0) {
      usedBy = '\n\n当前有 ' + users.length.toString() + ' 个容器在使用它：'
        + this.userListText(users)
        + (kind === 'image' ? '。删除会解除这些容器的镜像引用。'
          : '。需先删除或断开这些容器，否则删除会失败。');
    }

    this.getUIContext().getPromptAction().showDialog({
      title: '删除' + what,
      message: risk + '确定删除「' + label + '」？此操作不可恢复。' + usedBy,
      buttons: [
        { text: '取消', color: T_TEXT_SECONDARY },
        { text: '删除', color: T_DANGER },
      ],
    }).then((res: promptAction.ShowDialogSuccessResponse): void => {
      if (res.index === 1) {
        this.runDockerResAction(kind, id, '已删除' + what);
      }
    }).catch((): void => {
      // 用户取消：部分版本上 showDialog 以 reject 结束，静默即可
    });
  }

  /** 资源删除：拼命令 → 执行 → 回拉资源列表 */
  private runDockerResAction(kind: string, id: string, okText: string): void {
    const cmd: string = kind === 'image' ? ('docker rmi -f ' + id)
      : kind === 'volume' ? ('docker volume rm ' + id)
        : ('docker network rm ' + id);
    this.runDockerAction(cmd, id, okText, (): void => {
      this.requestDockerResources();
    });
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
    // 病历本：资源告警是「这台机器当时怎么了」的关键一笔（与系统通知同一触发条件，
    // 因此病历本里的告警与用户收到的通知条数是严格对齐的）
    OpsStore.recordAlert(host, label + ' ' + value.toString() + '%，超过阈值 ' + limit.toString() + '%');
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

  // Compose 项目展开：服务清单 + 每个服务的容器。
  // 回执里带 project，用它丢弃「用户已切到别的项目 / 已收起」的迟到响应。
  private onQuickDockerCompose(payload: string): void {
    try {
      const p = JSON.parse(payload) as Record<string, Object>;
      const sid = p['session_id'] as string;
      const tab = this.tabs.find((t: TermTab): boolean => t.sessionId === sid);
      if (!tab) {
        return;
      }
      if (p['ok'] !== true) {
        tab.dockerComposeQuerying = false;
        if (tab.dockerComposeProject !== '') {
          this.getUIContext().getPromptAction().showToast({
            message: '读取 Compose 服务失败: ' + (p['error'] as string).substring(0, 80)
          });
        }
        return;
      }
      const data = JSON.parse(p['data'] as string) as Record<string, Object>;
      // 迟到的响应：期间用户展开了别的项目或收起了面板，直接丢弃
      if ((data['project'] as string) !== tab.dockerComposeProject) {
        return;
      }
      tab.dockerComposeQuerying = false;
      tab.dockerComposeServices = data['services'] as DockerComposeServiceRow[];
    } catch (e) {
      hilog.error(DOMAIN, 'quickcore', 'quick docker compose parse err');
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
      // Docker 全部数据都取自远端会话，没有连接就无从取数 ——
      // 提示里带上「Docker」以区别于其他入口的「当前会话未连接」
      this.getUIContext().getPromptAction().showToast({ message: '当前会话未连接，无法使用 Docker' });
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

  /**
   * 展开 / 收起 Compose 项目（Compose 页的一个项目被点击时调用）。
   *
   * 同一时刻只展开一个：再点同一个项目即收起。展开前先清空上一个项目的数据，
   * 否则新项目回执到达前会先闪一帧旧项目的服务列表。
   *
   * config_files 必须一起带上：服务清单由 `compose config --services` 推导，
   * 而一个项目可能来自多个 -f（override 文件里新增的服务只传项目名是看不到的）。
   */
  private toggleComposeProject(p: DockerComposeProjectRow): void {
    const tab = this.activeTab;
    if (tab.dockerComposeProject === p.name) {
      tab.dockerComposeProject = '';
      tab.dockerComposeServices = null;
      tab.dockerComposeQuerying = false;
      return;
    }
    tab.dockerComposeProject = p.name;
    tab.dockerComposeServices = null;
    tab.dockerComposeQuerying = false;
    if (tab.sessionId === '') {
      return;
    }
    tab.dockerComposeQuerying = true;
    testNapi.quickDockerComposeServicesQuery(tab.sessionId, p.name, p.config_files);
  }

  // ── Compose 项目生命周期 ───────────────────────────────────────────────────

  /**
   * Compose 项目生命周期：up -d / stop / restart / down。
   *
   * 与容器动作共用 exec 通道与「单在途」队列，命令拼装只在这里做（弹窗不接触命令串）。
   * 成功后立刻回拉资源列表与容器列表：up/down 会连带增删容器与网络，等下一轮轮询
   * 会让用户以为没生效。
   *
   * `down` 会停止并删除该项目的容器与网络（不带 -v，数据卷保留），属不可逆操作，
   * 先确认再执行；其余三个动作幂等或可逆，直接下发。
   */
  onComposeAction(p: DockerComposeProjectRow, key: string): void {
    // 一个项目一次只允许一个动作在跑：同一项目的 up/down 并发只会互相打架
    if (this.dockerComposeBusy !== '') {
      return;
    }
    if (key === 'down') {
      this.getUIContext().getPromptAction().showDialog({
        title: '删除 Compose 项目',
        message: '确定对「' + p.name + '」执行 down？\n\n'
          + '会停止并删除该项目的容器与网络。未加 -v，数据卷会保留，'
          + '但容器内未挂卷的数据会一并丢失。',
        buttons: [
          { text: '取消', color: T_TEXT_SECONDARY },
          { text: '删除', color: T_DANGER },
        ],
      }).then((res: promptAction.ShowDialogSuccessResponse): void => {
        if (res.index === 1) {
          this.runComposeAction(p, 'down', '项目已删除');
        }
      }).catch((): void => {
        // 用户取消：部分版本上 showDialog 以 reject 结束，静默即可
      });
      return;
    }
    const okText: string = key === 'up' ? '项目已启动'
      : key === 'stop' ? '项目已停止' : '项目已重启';
    this.runComposeAction(p, key, okText);
  }

  /** 拼一条 compose 命令：-p / -f 一律按字面量引用（项目名与路径都来自远端输出） */
  private composeCmd(p: DockerComposeProjectRow, key: string): string {
    let files = '';
    for (const file of p.config_files.split(',')) {
      const f = file.trim();
      if (f.length > 0) {
        files += ' -f ' + shQuoteLocal(f);
      }
    }
    // up 固定带 -d：这个界面没有前台交互终端，不加 -d 会把命令一直挂在那里
    const action: string = key === 'up' ? 'up -d' : key;
    return 'docker compose -p ' + shQuoteLocal(p.name) + files + ' ' + action;
  }

  /**
   * 执行 Compose 动作：置忙 → 执行 → 提示 → 回拉列表。
   *
   * 超时给到 180s，远高于容器动作的 20s：`up -d` 可能要先拉镜像，几十秒很正常。
   * 超时只是让界面解锁 —— 远端命令仍在跑，而队列的下一条命令存在回执被顶替的
   * 风险（quick-exec 载荷没有 requestId，见 dockerExec 注释），所以宁可给足时间。
   */
  private runComposeAction(p: DockerComposeProjectRow, key: string, okText: string): void {
    // 锁定发起时的会话：await 期间用户可能已经切了标签
    const tab = this.activeTab;
    this.dockerComposeBusy = p.name;
    this.dockerExec(this.composeCmd(p, key), 180000).then((r: QuickExecResult): void => {
      this.dockerComposeBusy = '';
      if (r.ok) {
        this.getUIContext().getPromptAction().showToast({ message: okText, duration: 1500 });
        if (tab.sessionId !== '') {
          // 项目状态连带影响容器与网络：两份都重取
          if (!tab.dockerResQuerying) {
            tab.dockerResQuerying = true;
            testNapi.quickDockerResourcesQuery(tab.sessionId);
          }
          testNapi.quickDockerQuery(tab.sessionId, true);
        }
      } else {
        this.getUIContext().getPromptAction().showToast({
          message: '操作失败：' + this.execFailText(r), duration: 3000,
        });
      }
    });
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
          const why = String(p['error'] ?? '');
          this.failDownload();
          // 失败原因进操作日志：目录下载的失败点（远端拒绝 / 递归中断）在界面上只是一句 toast
          this.sftpLog('✗ 下载失败 ' + this.downloadName + (why.length > 0 ? '：' + why : ''));
          this.getUIContext().getPromptAction().showToast({ message: '下载失败: ' + why });
        }
        return;
      }
      // 上传完成事件（按 requestId 精确匹配）
      if (this.uploading && reqId === this.uploadReqId) {
        this.cleanupUploadTmp();
        if (ok) {
          this.addTransfer(this.uploadName, this.uploadTotal, '已完成', '上传',
            this.uploadSrcUri, this.joinPath(this.sftpPath, this.uploadName));
          this.getUIContext().getPromptAction().showToast({ message: '上传完成: ' + this.uploadName });
        } else {
          this.addTransfer(this.uploadName, this.uploadAcc, '失败', '上传',
            this.uploadSrcUri, this.joinPath(this.sftpPath, this.uploadName));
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
    // 「测试连接」起的临时转发先认领：它没有标签，靠 redisTestTunnelId 单点登记。
    // 认领后交给测试流程（就绪 → 探本机端口；失败 → 结束测试）
    if (s.tunnelId === this.redisTestTunnelId && this.redisTestTunnelCb !== null) {
      const cb = this.redisTestTunnelCb;
      if (s.status === 'running') {
        cb(true, '');
      } else if (s.status === 'error' || s.status === 'stopped' || s.status === 'closed') {
        const why = s.error !== undefined && s.error !== null && s.error.length > 0
          ? s.error : s.status;
        cb(false, why);
      }
      return;
    }
    // Redis 经跳板机的那条转发先认领：它是 Redis 连接的内部实现，不进 tab.tunnels
    // 那份「用户管理的隧道」列表，否则会在隧道 UI 里凭空多出一条且用户不知道该不该关
    const rtab = this.tabs.find((t: TermTab): boolean => t.redisTunnelId === s.tunnelId);
    if (rtab !== undefined) {
      rtab.redisTunnelState = s.status;
      if (s.status === 'running') {
        // 转发就绪 —— 现在才连（连的是本机端口，与直连是同一段代码）
        if (rtab.redis === null && rtab.redisTunnelPort > 0) {
          const rs = rtab.session;
          if (rs !== null) {
            this.redisConnectDirect(rtab, rs, '127.0.0.1', rtab.redisTunnelPort);
          }
        }
      } else if (s.status === 'error' || s.status === 'stopped' || s.status === 'closed') {
        const why = s.error !== undefined && s.error !== null && s.error.length > 0
          ? s.error : s.status;
        const rc = rtab.redis;
        if (rc === null) {
          this.stopRedisTunnel(rtab);
          this.redisFail(rtab, '经跳板机连接失败：' + why);
        } else {
          // 已连上之后转发才断：客户端留着也发不出数据，直接收掉并说明原因
          rtab.redis = null;
          rc.close();
          this.stopRedisTunnel(rtab);
          this.redisClosed(rtab, '跳板机转发已断开：' + why);
        }
      }
      return;
    }
    const state = mapTunnelRuntimeState(s.status);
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
          // 跳板机会话不参与直连探测（见 probeTargetList），探测结果也不能落到它们头上。
          // 判据走 usesJumpHost：Redis 的跳板机字段是 redisJumpSessionId，漏掉它就会把
          // 一台「经跳板才能到达」的 Redis 按直连探测结果标成离线
          if (this.usesJumpHost(s)) {
            return;
          }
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
        const newSegs = parseSegLines(data, this.decoder);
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
      const newFrame = parseScreenFrame(data, this.decoder);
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
      }
      if (this.isVisibleTab(tab.id)) {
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
      this.clearConnectWatchdog(tab.id);
      this.showConnecting = false;
      this.showConnectFail = false;
      // 连接成功即视为在线：跳板机会话无法直连探测，这是它唯一的绿点来源
      this.markJumpSessionOnline(tab.session, true);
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
            this.getUIContext().getFocusController().requestFocus(this.termAreaId());
            }
        }, 300);
      }
    } else if (type === EVT_ERROR) {
      tab.status = '错误';
      // 连接期收到错误说明本次连接已终结，撤掉看门狗（已连接后的 SFTP/监控错误无副作用）
      this.clearConnectWatchdog(tab.id);
      if (!tab.connected) {
        // 连接失败：Rust 侧通常已写下失败原因，按需转写一次诊断日志
        this.scheduleDiagDump();
        // 跳板机会话：连接失败即标记为不可用（它们没有别的探测途径）
        this.markJumpSessionOnline(tab.session, false);
      }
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
      // 病历本：连接错误（认证失败 / 主机不可达 / 传输中断）。带上原因 ——
      // 病历本最常见的用途就是回看「这台机器昨晚到底怎么了」
      OpsStore.recordDisconnect(this.opsHostOf(tab),
        '连接错误：' + (msg.length > 0 ? msg : '未提供原因'));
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
      // 病历本：正常断开。这里拿不到原因文本（Rust 侧写在 ssh-diag.log，本分支不解析 data），
      // 与「连接错误」用不同措辞区分开，避免把正常断开误读成故障
      OpsStore.recordDisconnect(this.opsHostOf(tab), '连接已断开');
      // 连接期断开 = 本次连接终结，撤掉看门狗
      this.clearConnectWatchdog(tab.id);
      // 断线是 ssh-diag.log 的主要产出场景（close reason / transport_lost / 重连决策），
      // 在这里按需转写一次即可，无需常驻轮询
      this.scheduleDiagDump();
      tab.monitoring = false;
      // 连接中收到断开（服务器拒绝/断开）→ 连接失败弹窗；批量中更新结果
      if (this.showConnecting) {
        this.showConnecting = false;
        this.connectFailMsg = '连接被远端关闭';
        this.showConnectFail = true;
        // 连接期断开 = 本次连接失败（跳板机会话据此标红）
        this.markJumpSessionOnline(tab.session, false);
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
      parseMonitorText(tab, this.decoder.decodeToString(data));
    } else if (type === EVT_SYSINFO) {
      parseSysInfoText(tab, this.decoder.decodeToString(data));
      this.tabs = this.tabs.slice();
      if (isActive && this.showSysInfo) {
        this.syncSysInfo(tab);
      }
    } else if (type === EVT_PROC) {
      parseProcsText(tab, this.decoder.decodeToString(data));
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
      const merged = mergeTunnelEvent(tab, this.decoder.decodeToString(data));
      if (merged !== null) {
        tab.tunnels = merged;
        if (tab.id === this.activeTabId) {
          this.tunnels = merged;
        }
      }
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
    const listen = parseTunnelAddr(this.tunnelListen);
    const target: TunnelAddr | null = this.tunnelKind === 'D'
      ? { host: '0.0.0.0', port: 0 }
      : parseTunnelAddr(this.tunnelTarget);
    if (!listen || !target) {
      this.getUIContext().getPromptAction().showToast({ message: '请输入有效的监听地址与目标地址（host:port）' });
      return;
    }
    const cfg = this.buildSshConfig(s, t.id);
    if (cfg === null) {
      this.getUIContext().getPromptAction().showToast({ message: CONNECT_CONFIG_INVALID_MSG });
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
      // Redis：测试必须与正式连接走**同一条路** —— 选了跳板机就先起临时转发再探本机端口。
      // 只走直连分支的话，目标只有经跳板机可达时会得出「测试说连不上、保存后却能连上」
      // 这种自相矛盾的结论（用户踩到过），比没有探针更糟。
      if (proto === 'redis') {
        if (this.redisTestTunnelCb !== null) {
          resolve('已有测试进行中');
          return;
        }
        const rport = parseInt(s.port);
        const target = isNaN(rport) || rport <= 0 ? 6379 : rport;
        if (s.redisJumpSessionId !== '') {
          this.redisTestViaJump(s, target, resolve);
        } else {
          this.redisProbe(s.host, target, s, false, resolve);
        }
        return;
      }
      // RDP：复用正式连接在连之前必做的那次证书预检（见 startConnectFlow 里同一调用）。
      // 走同一条路才不会出现「测试说连不上、保存后却能连上」——能过这一关就说明
      // DNS / TCP / TLS 全部正常，剩下的只有账号密码，那必须建完整会话才能验。
      if (proto === 'rdp') {
        const p = parseInt(s.port || '3389');
        const port = isNaN(p) || p <= 0 || p > 65535 ? 3389 : p;
        // 原生探测同步执行（内部 TCP 5s + 协商 8s 超时），直接调用会把「测试中…」冻住
        // 而不刷新，先让出一帧再跑 —— 与「连接诊断」的证书探测同一处理。
        setTimeout((): void => {
          let result = '';
          try {
            const probe = testNapi.rdpProbeCertificate(s.host, port, s.host) as RdpCertProbe;
            result = this.rdpTestResult(probe);
          } catch (e) {
            hilog.error(DOMAIN, 'quickcore', 'rdpProbeCertificate threw: %{public}s', JSON.stringify(e));
            result = '连接失败：证书探测异常';
          }
          resolve(result);
        }, 0);
        return;
      }
      if (proto !== 'ssh' && proto !== 'telnet' && proto !== 'serial') {
        resolve(proto.toUpperCase() + ' 连接暂未支持');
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
        // 与正式连接共用同一份构造（私钥 / passphrase / .enc 解密 / 跳板机链全都在里面）——
        // 测试另手搓一份配置必然会与正式连接漂移，「密钥登录能连、测试却说暂不支持」就是这么来的。
        // forTest 只关掉两件不该在测试里发生的事：post_login 与断线重连
        const cfg = this.buildSshConfig(s, 'test:' + Date.now(), true);
        if (cfg === null) {
          this.finishTest('配置无效：私钥读取失败，或跳板机不可用（须为 SSH，且不可成环）', false);
          return;
        }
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
        const external = isExternalSerialTransport(s.serialTransport);
        if (external) {
          // 外部串口：会话只负责搬运字节，真正决定成败的是物理链路能否打开，
          // 所以记下待测配置，等 session-created 拿到 sessionId 后再开链路验证。
          if (s.serialDeviceId === '') {
            this.finishTest('请先选择串口设备', false);
            return;
          }
          this.testSerialSession = s;
        } else {
          this.testSerialSession = null;
        }
        const cfg: QuickSerialConfig = {
          name: s.displayName(),
          transport: external ? 'external' : 'local',
          port_path: external
            ? (s.serialDeviceName.length > 0 ? s.serialDeviceName : s.serialDeviceId)
            : s.portPath,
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

  /**
   * 把 RDP 证书预检结果翻成「测试连接」的结论。
   *
   * 判定口径与正式连接一致：真连之前跑的就是同一次预检，所以「预检通过」等价于
   * 「真连时至少能走到认证那一步」。ok=false 时 errorCode 能区分**根本没连上**
   * （-11 解析失败 / -12 端口不通）与**连上了但握手失败**（-17 / -22），两者对用户
   * 的含义完全不同 —— 后者往往说明端口上根本不是 RDP 服务，不能说成网络不通。
   */
  private rdpTestResult(probe: RdpCertProbe): string {
    if (probe === null) {
      return '连接失败：证书探测无返回';
    }
    if (probe.ok && probe.fingerprintSha256.length > 0) {
      return probe.riskFlags.length > 0 ? '连接成功（证书存在风险）' : '连接成功';
    }
    switch (probe.errorCode) {
      case -11:
        return '连接失败：无法解析主机名 ' + probe.host;
      case -12:
        return '连接失败：无法连接 ' + probe.host + ':' + probe.port + '（端口未开放或被拦截）';
      case -13:
        return '连接失败：已建立连接，但协商请求发送失败';
      case -17:
        return '连接失败：端口可达，但服务端未提供 TLS 证书（该端口可能不是 RDP 服务）';
      case -22:
        return '连接失败：端口可达，但 TLS 握手失败（该端口可能不是 RDP 服务）';
      case 0:
        // 握手成功但拿不到指纹：正式连接同样会拒绝（它要用指纹做 pin），这里如实报出来
        return '连接失败：服务端证书信息不完整（未能读取指纹）';
      default:
        return '连接失败：' + (probe.errorMessage.length > 0
          ? probe.errorMessage : ('错误码 ' + probe.errorCode));
    }
  }

  finishTest(msg: string, doDisconnect: boolean): void {
    if (this.testTimer !== -1) {
      clearTimeout(this.testTimer);
      this.testTimer = -1;
    }
    // 测试结束：外部串口的临时链路一律释放，待测配置也清掉
    this.closeTestSerialLink();
    this.testSerialSession = null;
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

  /**
   * 「测试连接」：为外部串口（USB / 蓝牙）打开一次物理链路，按结果判定成败。
   *
   * 外部串口的会话只是字节搬运工 —— 配置合法就一定会创建成功，因此只看 session-created
   * 会把「设备没插 / 端口被占用 / 未授权」这类真实故障报成「连接成功」。
   */
  private openTestSerialLink(s: Session, sid: string): void {
    const opts = new SerialLinkOptions();
    opts.deviceId = s.serialDeviceId;
    opts.deviceName = s.serialDeviceName;
    opts.baudRate = s.baudRate > 0 ? s.baudRate : 115200;
    opts.dataBits = s.dataBits > 0 ? s.dataBits : 8;
    opts.stopBits = s.stopBits > 0 ? s.stopBits : 1;
    opts.parity = s.parity.length > 0 ? s.parity : 'none';
    const link = createSerialLink(opts, s.serialTransport,
      (data: Uint8Array): void => {
        try {
          testNapi.quickSerialFeed(sid, data);
        } catch (e) {
          hilog.error(DOMAIN, 'serial', 'test feed threw: %{public}s', JSON.stringify(e));
        }
      },
      (reason: string): void => {
        hilog.warn(DOMAIN, 'serial', 'test serial link closed: %{public}s', reason);
      });
    if (!link) {
      this.finishTest('不支持的串口传输方式', true);
      return;
    }
    this.testSerialLink = link;
    this.ensureSerialPermission(s.serialTransport).then((): Promise<void> => {
      return link.open();
    }).then((): void => {
      this.closeTestSerialLink();
      this.finishTest('连接成功', true);
    }).catch((err: Error): void => {
      this.closeTestSerialLink();
      this.finishTest(`串口链路打开失败：${err.message ?? JSON.stringify(err)}`, true);
    });
  }

  /** 释放「测试连接」的临时串口链路（无则空操作） */
  private closeTestSerialLink(): void {
    const link = this.testSerialLink;
    if (link !== null) {
      link.close();
      this.testSerialLink = null;
    }
  }

  // ── 会话 CRUD（欢迎页回调）─────────────────────────────────────────────
  saveAll(): void {
    this.saveAllSilent();
    this.scheduleAutoSync();
    // 常驻抓取：配置变了就把配置包刷新，否则主界面抓走的是「上次生成那一刻」的旧配置
    this.scheduleMigrationPackRefresh();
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
    const probeList = this.probeTargetList();
    if (probeList.length > 0) {
      testNapi.probeHosts(probeList);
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
      this.sftpOp('新建目录 ' + this.joinPath(this.sftpPath, v),
        testNapi.quickSftpMkdir(this.activeTab.sessionId, this.joinPath(this.sftpPath, v)));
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

  // ── 系统监控 / 进程 / 系统信息数据解析已抽出（MVVM 整改 P1）──────────────
  //   model/remote/MonitorProtocolParser.ets  parseMonitorText / parseMonitorStats / parseProcsText
  //   model/remote/SysInfoProtocolParser.ets  parseSysInfoText

  // ── SFTP 文件管理（按标签操作）─────────────────────────────────────────
  parseSftpList(tab: TermTab, txt: string): void {
    // 解码与排序在 model 层完成（纯函数，便于单测）
    const decoded = decodeSftpList(txt);
    if (decoded === null) {
      hilog.info(DOMAIN, 'quickcore', 'parseSftpList err: %{public}s', txt.substring(0, 100));
      tab.sftpEntries = [];
      if (tab.id === this.activeTabId) {
        this.setSftpEntries([]);
      }
      return;
    }
    const dirPath = decoded.dirPath;
    const list = decoded.list;
    const dirsOnly = decoded.dirsOnly;
    try {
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

  // 按文件类型着色的图标颜色已下沉为纯函数（MVVM 整改）：
  //   model/remote/SftpFileTypes.ets  entryIconColorOf(e)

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
    // 操作日志：列目录是最频繁的 SFTP 动作，也是「面板一片空白」类问题的第一落点
    // （forCd 的补全列目录也记，但标注出来，免得跟面板请求混淆）
    this.sftpLog('→ 列目录 ' + path + (forCd ? '（cd 补全）' : ''));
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
  // 本次下载的远端路径：失败/取消要写进传输记录，重试时按它原样再下一次
  // （不能等失败时再用 sftpPath 现算：传输期间用户可能已经切了目录）
  private downloadRemote: string = '';
  private downloadCanceled: boolean = false;
  private downloadReqId: number = -1;    // quickSftpDownload 返回的 requestId，用于匹配完成事件
  // 传输控制：transferId 取自 transfer-event 的 id 字段，作为暂停/恢复/取消的目标
  private downloadTransferId: string = '';
  @State downloadPaused: boolean = false;
  // 待下载队列（见 model/Types.ets 的 DownloadJob）：前一个结束后自动开始下一个，
  // 队列长度在传输管理窗里展示。@State 是为了让「队列 N 个」跟着增减排版刷新。
  @State downloadQueue: DownloadJob[] = [];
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
  // 录制文件的**实时大小**（每秒随 recTick 刷新）：录制条上显示「录制中 00:01:23 · 1.2 MB」。
  // 以前只有时长，用户想知道「录了多少」只能停止录制再去看文件列表。
  @State recSizeText: string = '';
  private recStartedAt: Map<string, number> = new Map();
  private recTickTimer: number = -1;
  // 录制目录递归扫描的中间结果（用实例字段承载，避免 ArkTS 对自引用闭包的限制）
  private recScanBest: string = '';
  private recScanBestTs: number = -1;
  private recScanFallback: string = '';
  private recScanFallbackTs: number = -1;

  // ── 传输管理弹窗（**上传**开始时自动弹出：当前任务进度 + 网速 + 记录）。
  // 下载不自动弹：进度本就在文件面板顶部，弹窗会在每次下载时盖住终端（见 startDownloadTo）。
  // ──────────────────────────────────────────────────────────────────────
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
  // 迷你地图专用：行文本 → 高亮区间（含历史行，见 hlSpansOfLine）。
  // 与 hlCache 分开是因为后者按实时屏行号索引，而条带画的是整个回滚缓冲
  private minimapHlCache: Map<string, HlSpan[]> = new Map<string, HlSpan[]>();

  // ── 传输记录（preferences 持久化）──────────
  @State transfers: TransferItem[] = [];
  private transfersRepo: TransferHistoryRepository = new TransferHistoryRepository();

  // ── 详细系统信息（手动触发一次性采集）──────
  @State showSysInfo: boolean = false;
  // 系统信息状态集合：kv 是 Record 类型，@Link 无法可靠观察，故整体封装为
  // @Observed 类，以 @ObjectLink 传给 SysInfoDialog。
  // Overview/CPU/GPU 表格数据在 SysInfoState 内预构建：ArkUI 不追踪方法内部
  // 的状态依赖，用方法读会导致数据到达后不刷新。
  @State sysInfo: SysInfoState = new SysInfoState();

  // 下载入口（文件）：只入队，由队列串行推进（见 enqueueDownloads）。
  // 保存位置在「轮到自己」时才问：连点几个文件不该连弹几个选择器，
  // 更不该像以前那样用「已有下载进行中」把用户的意图挡回去。
  downloadEntry(e: SftpEntry): void {
    this.enqueueDownloads([new DownloadJob(this.joinPath(this.sftpPath, e.name), e.name,
      e.isDir, '')]);
  }

  /**
   * 单文件下载的启动段（保存位置已确定）。拆出来是为了让「重试」复用 ——
   * 重试不该再让用户选一次保存位置（位置就记在那条传输记录里）。
   *
   * 进度经 transfer-event 持续回报、结果经 quick-sftp-done 回报；不自动弹传输管理窗
   * （进度本就在文件面板顶部，弹窗会在每次下载时盖住终端）。
   */
  private startDownloadTo(remotePath: string, name: string, saveUri: string): boolean {
    const t = this.activeTab;
    if (t.kind !== 'terminal' || !t.connected) {
      this.getUIContext().getPromptAction().showToast({ message: '请先连接会话' });
      return false;
    }
    if (this.downloading) {
      // 正常路径不会走到这里（队列保证一次只跑一个，见 downloadStartNext）；
      // 留着是为了别把「互斥」这个前提打破时静默串了两个传输
      this.getUIContext().getPromptAction().showToast({ message: '已有下载进行中' });
      return false;
    }
    // quickterm 整文件下载：后端直写缓存临时文件，完成后复制到用户所选 uri
    const ctx2 = this.getUIContext().getHostContext() as common.UIAbilityContext;
    const tmpPath = ctx2.cacheDir + '/dl_' + Date.now() + '_' + name;
    this.downloadTmpPath = tmpPath;
    this.downloadSaveUri = saveUri;
    this.downloadRemote = remotePath;
    this.downloadName = name;
    this.downloadDone = 0;
    this.downloadAcc = 0;
    this.downloadTotal = 0;
    this.downloadCanceled = false;
    this.downloadTransferId = '';
    this.resetDownloadDirState();
    this.downloading = true;
    this.sftpLoading = true;
    this.resetTransferSpeed();
    const rc = testNapi.quickSftpDownload(t.sessionId, remotePath, tmpPath);
    if (rc < 0) {
      this.downloading = false;
      this.sftpLoading = false;
      this.downloadTmpPath = '';
      this.downloadSaveUri = '';
      this.downloadRemote = '';
      this.downloadReqId = -1;
      this.getUIContext().getPromptAction().showToast({ message: '下载启动失败(' + rc + ')' });
      return false;
    }
    this.downloadReqId = rc;
    return true;
  }

  // 目录下载入口：同样只入队（说明见 downloadEntry）。
  // 保存位置走「另存为」（预填 name.zip，队列轮到本项时才问，见 askSaveUri）；下载完在沙箱内打包成
  // zip 再写入该位置 —— 为什么不能落地成真文件夹，见 saveDownloadedDir 里记录的两次真机失败。
  downloadDirEntry(e: SftpEntry): void {
    this.enqueueDownloads([new DownloadJob(this.joinPath(this.sftpPath, e.name), e.name, true, '')]);
  }

  /** 目录下载的启动段（保存目录已确定）：与单文件版同理，供「重试」与队列复用 */
  private startDownloadDirTo(remotePath: string, name: string, saveUri: string): boolean {
    const t = this.activeTab;
    if (t.kind !== 'terminal' || !t.connected) {
      this.getUIContext().getPromptAction().showToast({ message: '请先连接会话' });
      return false;
    }
    if (this.downloading) {
      this.getUIContext().getPromptAction().showToast({ message: '已有下载进行中' });
      return false;
    }
    const ctx2 = this.getUIContext().getHostContext() as common.UIAbilityContext;
    const tmpDir = ctx2.cacheDir + '/dldir_' + Date.now();
    this.downloadTmpPath = tmpDir;
    this.downloadSaveUri = saveUri;
    this.downloadRemote = remotePath;
    this.downloadName = name;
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
    this.sftpLog('→ 下载目录 ' + remotePath);
    // 同单文件下载：不自动弹传输管理窗
    // 进度经 transfer-event（kind=directory + 子项计数）持续回报
    const rc = testNapi.quickSftpDownloadDir(t.sessionId, remotePath, tmpDir);
    if (rc < 0) {
      this.downloading = false;
      this.sftpLoading = false;
      this.downloadTmpPath = '';
      this.downloadSaveUri = '';
      this.downloadRemote = '';
      this.downloadReqId = -1;
      this.resetDownloadDirState();
      this.sftpLog('✗ 目录下载启动失败(' + rc.toString() + ') ' + remotePath);
      this.getUIContext().getPromptAction().showToast({ message: '目录下载启动失败(' + rc + ')' });
      return false;
    }
    this.downloadReqId = rc;
    return true;
  }

  // ── 下载队列（串行推进）─────────────────────────────────────────────────
  // 与上传队列同一套语义：一次只跑一个，前一个的 finish/fail 事件里续下一个。
  // 区别只有一个：下载要选**本地保存位置**，所以位置在「轮到自己」时才问
  //（见 DownloadJob.saveUri 的说明）。

  /**
   * 入队并尽快开始。已有下载在跑时只排队、不打断、也不再报「已有下载进行中」——
   * 用户在文件面板连点几个文件，意图是「都下下来」。
   */
  private enqueueDownloads(jobs: DownloadJob[]): void {
    if (jobs.length === 0) {
      return;
    }
    const t = this.activeTab;
    if (t.kind !== 'terminal' || !t.connected) {
      this.getUIContext().getPromptAction().showToast({ message: '请先连接会话' });
      return;
    }
    this.loadTransfers();
    for (const j of jobs) {
      this.downloadQueue.push(j);
    }
    if (this.downloading) {
      // 已有任务在跑：只入队。告知队列长度，避免用户以为没反应又点一次
      this.downloadQueue = this.downloadQueue.slice();
      this.getUIContext().getPromptAction().showToast({
        message: '已加入下载队列（前面还有 ' + this.downloadQueue.length.toString() + ' 个）',
      });
      return;
    }
    this.downloadStartNext();
  }

  /** 推进队列：有空闲就取下一项；保存位置未定的先问用户 */
  private downloadStartNext(): void {
    if (this.downloadQueue.length === 0 || this.downloading) {
      if (this.downloadQueue.length === 0) {
        this.downloadQueue = [];
      }
      return;
    }
    const job = this.downloadQueue.shift() as DownloadJob;
    this.downloadQueue = this.downloadQueue.slice(); // 触发「队列 N 个」刷新
    if (job.saveUri.length > 0) {
      // 已有保存位置（重试项直接带着原位置）
      this.startDownloadJob(job);
      return;
    }
    this.askSaveUri(job).then((uri: string): void => {
      if (uri.length === 0) {
        // 用户取消了这一项的保存位置：跳过它继续后面的，而不是整队作废
        this.downloadStartNext();
        return;
      }
      job.saveUri = uri;
      this.startDownloadJob(job);
    }).catch((_e: BusinessError): void => {
      this.downloadStartNext();
    });
  }

  /** 按类型启动一项下载；启动失败（后端拒绝）就把队列往后推，不让它卡住 */
  private startDownloadJob(job: DownloadJob): void {
    const started = job.isDir
      ? this.startDownloadDirTo(job.remote, job.name, job.saveUri)
      : this.startDownloadTo(job.remote, job.name, job.saveUri);
    if (!started) {
      this.downloadStartNext();
    }
  }

  /**
   * 问用户保存位置：统一走「另存为」。
   *
   * 文件预填远端文件名；**目录预填 `name.zip`** —— 目录下载的最终产物就是一个 zip，
   * 让用户在保存对话框里直接看到这一点，比事后弹提示更清楚（见 saveDownloadedDir）。
   *
   * 取消或选择器不可用返回 ''。
   */
  private async askSaveUri(job: DownloadJob): Promise<string> {
    try {
      const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const savePicker = new picker.DocumentViewPicker(ctx);
      const opts = new picker.DocumentSaveOptions();
      opts.newFileNames = [job.isDir ? job.name + '.zip' : job.name];
      const uris = await savePicker.save(opts);
      if (uris.length === 0) {
        return '';
      }
      return uris[0];
    } catch (err) {
      this.getUIContext().getPromptAction().showToast({ message: '保存位置选择不可用' });
      return '';
    }
  }

  /** 「下载所选」：把文件面板当前选中的条目（文件 + 目录）整体入队 */
  downloadSelected(): void {
    const jobs: DownloadJob[] = [];
    for (const n of this.selectedNames) {
      const e = this.sftpEntries.find((x: SftpEntry): boolean => x.name === n);
      if (e !== undefined) {
        jobs.push(new DownloadJob(this.joinPath(this.sftpPath, e.name), e.name, e.isDir, ''));
      }
    }
    if (jobs.length === 0) {
      this.getUIContext().getPromptAction().showToast({ message: '请先勾选要下载的文件' });
      return;
    }
    this.enqueueDownloads(jobs);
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

  // 下载完成：把临时产物存到用户所选位置（目录统一打包为 zip，见 saveDownloadedDir），再统一收尾
  private finishDownload(): void {
    if (this.downloadIsDir) {
      this.saveDownloadedDir();
      return;
    }
    let saved = false;
    if (this.downloadTmpPath.length > 0 && this.downloadSaveUri.length > 0) {
      try {
        // 单文件：选择器预建的占位文件用 TRUNC 覆盖写即可，不涉及目录语义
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
    this.completeDownload(saved);
  }

  /**
   * 目录落地：**打包为 zip** 保存。这是目录下载的唯一通路。
   *
   * 为什么不做「落地成真文件夹」——两条路都在真机上验证过，都堵死：
   *   1. 文件夹选择器（`DocumentSelectMode.FOLDER`）选得到文件夹、选择器也确实弹出来了，
   *      但 `copyDirSync` 往「选中文件夹 + 同名子目录」写报 `13900020`（Invalid argument，
   *      与文件夹 uri 转出的路径形态有关）；
   *   2. 退回「另存为」定位父目录时，选择器授权的是**那个文件**而不是目录，父目录的路径写
   *      直接 `13900001`（Operation not permitted）。
   * 而「沙箱内压缩 → 按 uri 写入单个文件」是单文件下载一直在用、已被验证的通路 ——
   * 所以目录统一走它：稳、且结果对任何保存位置都一致。
   */
  private saveDownloadedDir(): void {
    const tmp = this.downloadTmpPath;
    const name = this.downloadName;
    const uri = this.downloadSaveUri;
    if (tmp.length === 0 || uri.length === 0) {
      this.completeDownload(false);
      return;
    }
    this.zipDownloadedDir(tmp, name, uri);
  }

  /** 目录打包：沙箱内压成 zip → 按 uri 写入用户所选位置（占位文件用 TRUNC 覆盖写） */
  private zipDownloadedDir(tmp: string, name: string, uri: string): void {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    // zlib 要求入参、出参都是**沙箱路径**，所以先在缓存里压好再写出去
    const zipTmp = ctx.cacheDir + '/dlzip_' + Date.now() + '.zip';
    const opts: zlib.Options = {
      level: zlib.CompressLevel.COMPRESS_LEVEL_DEFAULT_COMPRESSION,
    };
    zlib.compressFile(tmp, zipTmp, opts).then((): void => {
      try {
        const src = fs.openSync(zipTmp, fs.OpenMode.READ_ONLY);
        const dst = fs.openSync(uri,
          fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
        fs.copyFileSync(src.fd, dst.fd);
        fs.closeSync(src.fd);
        fs.closeSync(dst.fd);
        this.sftpLog('✓ 目录已打包保存 ' + name + '.zip');
        this.getUIContext().getPromptAction().showToast({ message: '已保存 ' + name + '.zip' });
        this.completeDownload(true);
      } catch (e) {
        hilog.error(DOMAIN, 'quickcore', 'dir zip write err: %{public}s', JSON.stringify(e));
        this.sftpLog('✗ 目录打包写入失败：' + JSON.stringify(e));
        this.completeDownload(false);
      }
      this.cleanupZipTmp(zipTmp);
    }).catch((e: BusinessError): void => {
      hilog.error(DOMAIN, 'quickcore', 'dir zip err: %{public}d', e.code);
      this.sftpLog('✗ 目录打包失败（code ' + e.code.toString() + '）');
      this.completeDownload(false);
      this.cleanupZipTmp(zipTmp);
    });
  }

  private cleanupZipTmp(path: string): void {
    try {
      fs.unlinkSync(path);
    } catch (e) {
      // 已不在：忽略
    }
  }

  /**
   * 下载收尾（成功与失败共用一个出口）：清理临时文件 → 复位 → 记历史 → 推进队列。
   * isDir 必须**先取**：cleanupDownloadTmp 依赖它决定删文件还是删目录，而收尾会复位它。
   */
  private completeDownload(saved: boolean): void {
    const isDir = this.downloadIsDir;
    this.cleanupDownloadTmp();
    this.downloading = false;
    this.resetTransferSpeed();
    if (saved) {
      this.addTransfer(this.downloadName, this.downloadAcc, '已完成', '下载',
        this.downloadRemote, this.downloadSaveUri, isDir ? 'dir' : 'file');
      this.getUIContext().getPromptAction().showToast({ message: '下载完成: ' + this.downloadName });
    } else {
      // 写入用户所选位置失败：清理可能残留的半成品
      if (this.downloadSaveUri.length > 0) {
        try {
          fs.unlinkSync(this.downloadSaveUri);
        } catch (e) {
        }
      }
      this.addTransfer(this.downloadName, this.downloadAcc, '失败', '下载',
        this.downloadRemote, this.downloadSaveUri, isDir ? 'dir' : 'file');
      this.getUIContext().getPromptAction().showToast({ message: '下载保存失败: ' + this.downloadName });
    }
    this.downloadSaveUri = '';
    this.downloadReqId = -1;
    this.resetDownloadDirState();
    this.resumeSftpQueue();
    this.downloadStartNext(); // 队列里还有就接着跑下一个（下载与上传都只允许一个在途）
  }

  // 下载失败/取消：删除临时文件、记历史、复位状态（用户所选 uri 未被写入，无需清理）
  private failDownload(): void {
    this.cleanupDownloadTmp();
    this.downloading = false;
    this.resetTransferSpeed();
    this.addTransfer(this.downloadName, this.downloadAcc, this.downloadCanceled ? '已取消' : '失败', '下载',
      this.downloadRemote, this.downloadSaveUri, this.downloadIsDir ? 'dir' : 'file');
    this.downloadSaveUri = '';
    this.downloadReqId = -1;
    this.downloadTransferId = '';
    this.resetDownloadDirState();
    this.resumeSftpQueue();
    this.downloadStartNext(); // 单文件失败不该拖住后面的：队列照常推进
  }

  // 追加一条传输记录并持久化（最多保留 50 条）
  // src / dst / kind：两端原始信息与类型，供「重试」用（见 retryTransfer）。
  // 不传则为空 = 这条记录不可重试（老记录、或路径已无从确定的场景）
  // ── SFTP 操作日志（tail 面板）────────────────────────────────────────────
  // 记录 SFTP 通道上发生的事：列目录、新建/重命名/移动/删除、写文件、传输收尾。
  // 为什么需要：出问题时（「点了没反应」「文件没删掉」）用户能看到的信息只有一句 toast，
  // 细节全在 hilog 里而设备上取不到。这里留一条带时间戳的流水，面板按 tail 展示。
  // 纯内存环形缓冲（最多 SFTP_LOG_MAX 行）：它是排查「当前这几分钟」用的，不是审计日志，
  // 因此不落盘、不清理历史。
  @State sftpLogLines: string[] = [];
  @State showSftpLog: boolean = false;
  // 写操作回执配对：requestId → 操作描述（回执经 quick-sftp-done 回来，只带 reqId）
  private sftpOpPending: Map<number, string> = new Map();

  private sftpLogClock(): string {
    const d = new Date();
    return this.pad2(d.getHours()) + ':' + this.pad2(d.getMinutes()) + ':' + this.pad2(d.getSeconds());
  }

  private sftpLog(line: string): void {
    const next = this.sftpLogLines.concat([this.sftpLogClock() + '  ' + line]);
    this.sftpLogLines = next.slice(Math.max(0, next.length - SFTP_LOG_MAX));
  }

  /**
   * SFTP 写操作的统一下发口：下发 + 记流水 + 记下 reqId 以便回执配对。
   * 各调用点只需把原本的 `testNapi.quickSftpXxx(...)` 换成 `this.sftpOp('描述', testNapi...)`，
   * 描述与回执就在日志里成对出现（→ 做了什么 / ✓ 成了 或 ✗ 失败原因）。
   */
  private sftpOp(label: string, rc: number): number {
    if (rc < 0) {
      this.sftpLog('✗ ' + label + '（下发失败 ' + rc.toString() + '）');
      return rc;
    }
    this.sftpOpPending.set(rc, label);
    this.sftpLog('→ ' + label);
    return rc;
  }

  openSftpLog(): void {
    this.showSftpLog = true;
  }

  clearSftpLog(): void {
    this.sftpLogLines = [];
    this.sftpOpPending.clear();
  }

  copySftpLog(): void {
    try {
      const paste = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, this.sftpLogLines.join('\n'));
      pasteboard.getSystemPasteboard().setDataSync(paste);
      this.getUIContext().getPromptAction().showToast({ message: 'SFTP 日志已复制' });
    } catch (e) {
      hilog.error(DOMAIN, 'quickcore', 'sftp log copy err: %{public}s', JSON.stringify(e));
    }
  }

  private addTransfer(name: string, size: number, status: string, dir: string = '下载',
    src: string = '', dst: string = '', kind: string = 'file'): void {
    // 传输的每一次收尾（成功/失败/取消）都汇到这里 → 一行流水：
    // 与传输记录的区别是它带时间戳，且和列目录/删除等操作排在同一条时间线上
    this.sftpLog(dir + ' ' + status + ' ' + name + ' (' + FormatUtil.fmtSize(size) + ')');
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
      dir: dir,
      src: src,
      dst: dst,
      kind: kind
    };
    this.transfers = [item, ...this.transfers].slice(0, 50);
    this.saveTransfers();
  }

  // 从 preferences 加载传输记录（懒加载，仅首次）
  private async loadTransfers(): Promise<void> {
    const list = await this.transfersRepo.load(this.getUIContext().getHostContext() as common.UIAbilityContext);
    if (list !== null) {
      this.transfers = list;
    }
  }

  // ── ZMODEM（终端内 rz / sz）──────────────────────────────────────────
  // 原生侧只做两件事：在原始字节流里**检测** ZMODEM 头、按协议驱动状态机；
  // 「收不收 / 发什么」必须由用户在这里决定（原生为此留了三个命令，此前没有生产者，
  // 这三个 FFI 就是补上它）。方向语义：
  //   download —— 远端 `sz` 发文件过来 → 本机收；落盘目录只能是**沙箱路径**（用户选的位置是
  //               uri，Rust 用标准文件路径写盘识别不了），收完再由导出流程搬到用户选的位置
  //   upload   —— 远端 `rz` 要文件 → 本机发；先把选择器挑的文件复制进缓存，把**缓存路径**
  //               交给原生（与 SFTP 上传同一条经验），结束后清理
  @State zmodemBusy: boolean = false;
  @State zmodemText: string = '';
  @State zmodemDirection: string = 'download';
  private zmodemSid: string = '';
  private zmodemUploadTmp: string[] = [];
  private zmodemRecvFiles: string[] = [];

  /** 沙箱 zmodem 目录（不存在就建）：下载方向的落点 */
  private zmodemDirPath(): string {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    const dir = ctx.filesDir + '/zmodem';
    try {
      fs.mkdirSync(dir, true);
    } catch (e) {
      // 已存在会抛：忽略
    }
    return dir;
  }

  private onZmodemEvent(sid: string, payload: string): void {
    let msg: Record<string, Object>;
    try {
      msg = JSON.parse(payload) as Record<string, Object>;
    } catch (e) {
      hilog.error(DOMAIN, 'quickcore', 'zmodem payload parse err');
      return;
    }
    const type = (msg['type'] as string) ?? '';
    const direction = (msg['direction'] as string) ?? 'download';
    if (type === 'detected') {
      this.onZmodemDetected(sid, direction);
      return;
    }
    if (type === 'progress') {
      const name = (msg['fileName'] as string) ?? '';
      const done = (msg['bytesTransferred'] as number) ?? 0;
      const total = (msg['totalSize'] as number) ?? 0;
      const pct = total > 0 ? Math.floor(done * 100 / total) : 0;
      this.zmodemText = (direction === 'upload' ? '发送 ' : '接收 ') + name + '  ' + pct + '%';
      if (direction === 'download') {
        const lp = msg['localPath'];
        if (typeof lp === 'string' && lp.length > 0 && this.zmodemRecvFiles.indexOf(lp) < 0) {
          this.zmodemRecvFiles.push(lp);
        }
      }
      return;
    }
    if (type === 'complete') {
      // 被远端拒收（rz 默认 protect：同名已存在就不写）的文件名单；为空时字段根本不出现
      const rawSkipped = msg['skippedFiles'];
      const skipped: string[] = Array.isArray(rawSkipped) ? rawSkipped as string[] : [];
      this.finishZmodem(true, direction, (msg['fileCount'] as number) ?? 0, '', skipped);
      return;
    }
    if (type === 'failed') {
      this.finishZmodem(false, direction, 0, (msg['reason'] as string) ?? '');
    }
  }

  /** 检测到 ZMODEM：先把「收不收 / 发什么」问清楚，再回原生 —— 不回的话远端会一直等 */
  private onZmodemDetected(sid: string, direction: string): void {
    this.zmodemSid = sid;
    this.zmodemDirection = direction;
    this.zmodemRecvFiles = [];
    if (direction === 'download') {
      this.getUIContext().getPromptAction().showDialog({
        title: '远端要发送文件',
        message: '对方执行了 sz。接收后文件先落在应用沙箱，可再导出到本地或上传到当前会话。',
        buttons: [
          { text: '拒绝', color: COL_FG_DIM },
          { text: '接收', color: COL_ACCENT },
        ],
      }).then((res: promptAction.ShowDialogSuccessResponse): void => {
        if (res.index === 1) {
          this.zmodemAcceptDownload(sid);
        } else {
          this.zmodemCancel(sid);
        }
      }).catch((_e: BusinessError): void => {
        // 弹窗都弹不出来时也必须给原生一个交代，否则远端一直挂着等协议应答
        this.zmodemCancel(sid);
      });
      return;
    }
    // 上传：先挑文件再接受。原生支持「检测之后再传文件」（accept_upload 不依赖预置上传），
    // 所以这里可以等用户选完再回命令
    try {
      const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const pk = new picker.DocumentViewPicker(ctx);
      const opts = new picker.DocumentSelectOptions();
      opts.maxSelectNumber = 10;
      pk.select(opts).then((uris: string[]): void => {
        if (uris.length === 0) {
          this.zmodemCancel(sid);
          return;
        }
        const copies: string[] = [];
        const stamp = Date.now();
        try {
          for (const uri of uris) {
            const src = fs.openSync(uri, fs.OpenMode.READ_ONLY);
            const name = src.name;
            // 临时副本必须**放进独立子目录、文件名保持原样**：原生发送时用的就是本地路径的
            // 文件名（见 core/zmodem/filename.rs 的 sanitize_filename），临时名上带什么前缀，
            // 远端收到的文件就叫什么 —— 真机上收到的是 `zm_1758…_原文件名`。
            // 重名用「一个文件一个子目录」隔开，而不是给文件改名。
            const dir = ctx.cacheDir + '/zm_' + stamp + '_' + copies.length.toString();
            try {
              fs.mkdirSync(dir, true);
            } catch (e) {
              // 已存在：忽略
            }
            const dstPath = dir + '/' + name;
            const dst = fs.openSync(dstPath,
              fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
            fs.copyFileSync(src.fd, dst.fd);
            fs.closeSync(src.fd);
            fs.closeSync(dst.fd);
            copies.push(dstPath);
          }
        } catch (e) {
          hilog.error(DOMAIN, 'quickcore', 'zmodem prepare err: %{public}s', JSON.stringify(e));
          this.getUIContext().getPromptAction().showToast({ message: '读取所选文件失败' });
          this.zmodemCancel(sid);
          return;
        }
        this.zmodemUploadTmp = copies;
        const rc = testNapi.quickZmodemAcceptUpload(sid, JSON.stringify(copies), 'overwrite', 1);
        if (rc !== 0) {
          // 同上：失败要收尾（zmodemCancel 内含清理缓存副本），不能让远端 rz 干等而用户无中止入口
          this.getUIContext().getPromptAction().showToast({ message: '发送失败(' + rc + ')' });
          this.zmodemCancel(sid);
          return;
        }
        this.zmodemText = '正在发送 ' + copies.length + ' 个文件…';
        this.zmodemBusy = true;
      }).catch((_e: BusinessError): void => {
        this.zmodemCancel(sid);
      });
    } catch (e) {
      this.zmodemCancel(sid);
    }
  }

  private zmodemAcceptDownload(sid: string): void {
    const rc = testNapi.quickZmodemAcceptDownload(sid, this.zmodemDirPath());
    if (rc !== 0) {
      // 接受失败也必须给原生一个交代：否则远端 sz 一直等协议应答，而此刻**弹窗还没出现**
      // （zmodemBusy 仍为 false），用户连中止的入口都没有 —— 与「窗口先消失、传输还活着」同一类坑
      this.getUIContext().getPromptAction().showToast({ message: '接收失败(' + rc + ')' });
      this.zmodemCancel(sid);
      return;
    }
    this.zmodemText = '等待远端开始发送…';
    this.zmodemBusy = true;
  }

  private zmodemCancel(sid: string): void {
    try {
      testNapi.quickZmodemCancel(sid);
    } catch (e) {
      // 取消失败不影响前端收尾
    }
    this.zmodemRescue(sid);
    this.cleanupZmodemTmp();
    this.zmodemBusy = false;
    this.zmodemText = '';
    this.zmodemSid = '';
  }

  /**
   * 中止 ZMODEM 之后的「远端终端复位」—— 不是锦上添花，是必需的收尾。
   *
   * rz / sz 会把远端 tty 切进 raw 模式：中止时它若没来得及自己改回来，用户接下来撞到的就是
   * 「敲什么屏幕都不动、Ctrl+C 也没反应」—— 那是**远端终端被协议占着**，不是应用卡了。
   * 而且此时 Ctrl+C 不会产生 SIGINT：raw 模式关掉了 ISIG，那个字节只是协议流里的垃圾，
   * 所以「按 Ctrl+C 退出」对卡住的 rz 本来就不成立。
   *
   * 于是中止后补两件事：
   *   1. 重发协议中止序列（8×CAN + 8×BS），且**打三轮**（0 / 300 / 600ms）。原生取消时已发过
   *      一次，这里兜住「取消命令没赶上 / 被丢」。为什么要多轮：中止序列要求 CAN **连续**才计数，
   *      而远端 sz 只在写数据的间隙读输入，混进别的字节就要重新计数；一轮没赶上还有下一轮。
   *      rz/sz 若已退出，这串字节只是终端上的垃圾输入，无害。
   *   2. 隔一拍发 ` stty sane`，把 tty 从 raw 拉回来。前置空格是为了让开了
   *      HISTCONTROL=ignorespace 的 shell 不把它记进历史。必须延后：rz 还在读 tty 时
   *      这些字符会被它吞掉，等它退出后才轮到 shell 读到。前面先补一个 \r 清掉可能的半行。
   *      下载方向还要更晚（1200ms，而不是上传的 400ms）并先补一个 Ctrl+C：`sz` 是发送方，
   *      得先把在途数据吐完、下一次读输入才看到我们发的 CAN，此时 shell 还没拿回控制权。
   */
  private zmodemRescue(sid: string): void {
    if (sid.length === 0) {
      return;
    }
    // 8×CAN + 8×BS：ZMODEM 规定的中止序列是 8 个连续 CAN。比 5 个多给的代价是 16 字节，
    // 换来对「远端只在写数据间隙读输入」的容错。BS 是顺手擦掉 rz/sz 留在屏幕上的字符。
    const abort = new Uint8Array(16);
    for (let i = 0; i < 8; i++) {
      abort[i] = 0x18;      // CAN
      abort[i + 8] = 0x08;  // BS
    }
    const burst = (): void => {
      try {
        testNapi.quickWrite(sid, abort);
      } catch (e) {
        // 会话已断：没有可复位的终端
      }
    };
    // 打三轮（0 / 300 / 600ms）：中止序列要求**连续** CAN 才计数，中间混进别的字节就重新计数；
    // 而远端 sz 只在写数据的间隙里读输入，一次没赶上就靠下一轮。真机反馈过「点 × 后对端不退、
    // 终端再也敲不动」，多打两轮是最便宜的兜底。
    burst();
    setTimeout(burst, 300);
    setTimeout(burst, 600);

    // 复位远端终端。下载方向要多等：远端 `sz` 是发送方，得先把在途数据吐完、下一次读输入才看到
    // 我们发去的 CAN；这段时间 shell 还没拿回控制权（tty 也还是 raw），此时发的复位字符只会被
    // sz 当协议输入吞掉，等于白发。上传方向的 `rz` 是接收方，收 CAN 即退，400ms 足够。
    const download = this.zmodemDirection === 'download';
    setTimeout((): void => {
      try {
        // 下载方向先补一个 Ctrl+C：sz 若已退出、tty 还留在 raw 模式，readline 收到 C-c 会丢弃
        // 当前半行，让随后的 stty sane 落在一个干净的提示符上（raw 模式下 C-c 不产生 SIGINT，
        // 所以它不会误杀什么，只是让行编辑状态归位）
        testNapi.quickWrite(sid, this.strBytes(download ? '\u0003\r stty sane\r' : '\r stty sane\r'));
      } catch (e) {
        // 会话已断：忽略
      }
    }, download ? 1200 : 400);
  }

  /** 清理上传方向复制到缓存的源文件（沙箱副本，传完/失败/取消都要删） */
  private cleanupZmodemTmp(): void {
    for (const p of this.zmodemUploadTmp) {
      try {
        fs.unlinkSync(p);
      } catch (e) {
        // 已不在：忽略
      }
      // 顺带删掉文件所在的临时子目录（本轮新建、里面只有这一个文件的副本），
      // 否则 cacheDir 下会留下一堆空目录
      const cut = p.lastIndexOf('/');
      if (cut > 0) {
        try {
          fs.rmdirSync(p.substring(0, cut));
        } catch (e) {
          // 目录不空或已不在：忽略
        }
      }
    }
    this.zmodemUploadTmp = [];
  }

  private finishZmodem(ok: boolean, direction: string, count: number, reason: string,
    skipped: string[] = []): void {
    this.zmodemBusy = false;
    this.zmodemText = '';
    this.zmodemSid = '';
    this.cleanupZmodemTmp();
    if (!ok) {
      // 用户主动中止不算「失败」：报失败会让人以为出了问题，实际是收尾成功
      if (reason === 'cancelled') {
        this.getUIContext().getPromptAction().showToast({ message: '已中止 ZMODEM 传输' });
        return;
      }
      const who = direction === 'upload' ? '发送' : '接收';
      this.getUIContext().getPromptAction().showToast({
        message: 'ZMODEM ' + who + '失败：' + (reason.length > 0 ? reason : '未知原因'),
      });
      return;
    }
    if (direction === 'upload') {
      if (skipped.length > 0) {
        // 远端拒收不是失败、也不能当没发生：lrzsz 的 rz 默认 protect（目标已存在就不写），
        // 所以必须说清「哪些没传过去」和「怎么才能真正覆盖」——只报「已发送 N 个」会让人
        // 以为覆盖成功了。（按需覆盖：远端用 rz -y 启动，或直接用 SFTP 面板上传）
        this.getUIContext().getPromptAction().showDialog({
          title: '部分文件未发送',
          message: '已发送 ' + count.toString() + ' 个；以下 ' + skipped.length.toString() +
            ' 个被远端拒绝（同名文件已存在），未覆盖：\n' + skipped.join('、') +
            '\n\n远端 rz 默认保护已存在文件，需在远端以 rz -y 启动才允许覆盖；' +
            '也可以直接用 SFTP 面板上传（SFTP 会覆盖）。',
          buttons: [{ text: '知道了', color: COL_ACCENT }],
        }).catch((_e: BusinessError): void => {
        });
        this.sftpList(); // 远端目录多了文件，刷新列表
        return;
      }
      this.getUIContext().getPromptAction().showToast({ message: '已发送 ' + count + ' 个文件到远端' });
      this.sftpList(); // 远端目录多了文件，刷新列表
      return;
    }
    const files = this.zmodemRecvFiles.slice();
    this.zmodemRecvFiles = [];
    this.getUIContext().getPromptAction().showToast({ message: '已接收 ' + count + ' 个文件' });
    if (files.length > 0) {
      this.askExportZmodem(files);
    }
  }

  private askExportZmodem(files: string[]): void {
    this.getUIContext().getPromptAction().showDialog({
      title: '接收完成',
      message: '共 ' + files.length + ' 个文件已存进应用沙箱。现在导出到本地？',
      buttons: [
        { text: '稍后', color: COL_FG_DIM },
        { text: '导出', color: COL_ACCENT },
      ],
    }).then((res: promptAction.ShowDialogSuccessResponse): void => {
      if (res.index === 1) {
        this.exportZmodemAt(files, 0);
      }
    }).catch((_e: BusinessError): void => {
    });
  }

  /** 逐个导出：每个文件弹一次系统保存选择器（用户取消即停在这里，已导出的保留） */
  private exportZmodemAt(files: string[], i: number): void {
    if (i >= files.length) {
      this.getUIContext().getPromptAction().showToast({ message: '导出完成' });
      return;
    }
    const path = files[i];
    const name = path.substring(path.lastIndexOf('/') + 1);
    try {
      const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const savePicker = new picker.DocumentViewPicker(ctx);
      const opts = new picker.DocumentSaveOptions();
      opts.newFileNames = [name];
      savePicker.save(opts).then((uris: string[]): void => {
        if (uris.length === 0) {
          return;
        }
        try {
          const src = fs.openSync(path, fs.OpenMode.READ_ONLY);
          const dst = fs.openSync(uris[0],
            fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
          fs.copyFileSync(src.fd, dst.fd);
          fs.closeSync(src.fd);
          fs.closeSync(dst.fd);
        } catch (e) {
          this.getUIContext().getPromptAction().showToast({ message: '导出失败: ' + name });
        }
        this.exportZmodemAt(files, i + 1);
      }).catch((_e: BusinessError): void => {
      });
    } catch (e) {
      this.getUIContext().getPromptAction().showToast({ message: '保存选择器不可用' });
    }
  }

  /**
   * 重试一条传输记录（失败 / 已取消）。
   *
   * 只认记录里存下来的两端原始路径（src/dst）；找不到就明确回「不可重试」，**不去猜**：
   * 猜出来的路径可能把文件下到/传到错误的位置，那比不给重试更糟。
   * 老记录天然没有这两个字段 —— 界面上连重试按钮都不会出现（见 transferRetryable）。
   */
  retryTransfer(item: TransferItem): void {
    if (item.status === '已完成') {
      return;
    }
    const src = item.src ?? '';
    const dst = item.dst ?? '';
    if (src.length === 0 || dst.length === 0) {
      this.getUIContext().getPromptAction().showToast({ message: '这条记录没有可重试的路径信息' });
      return;
    }
    if (item.dir === '上传') {
      // 复用「上传」那条队列：正在传就排队，传完自动续上
      if (this.activeTab.kind !== 'terminal' || !this.activeTab.connected) {
        this.getUIContext().getPromptAction().showToast({ message: '请先连接会话' });
        return;
      }
      const queued = this.uploading;
      this.uploadQueue.push(src);
      if (!queued) {
        this.uploading = true;
        this.uploadTransferId = '';
        this.uploadPaused = false;
        this.resetTransferSpeed();
        this.uploadStartNext();
      }
      this.getUIContext().getPromptAction().showToast({
        message: (queued ? '已加入上传队列: ' : '重新上传: ') + item.name,
      });
      return;
    }
    // 下载：按记录里的远端路径与保存位置原样重来（位置就记在这条记录里，不再问用户）；
    // 目录记录走目录接口。走队列而不是直接启动：已有下载在跑时，重试应当是「排到后面」，
    // 而不是被「已有下载进行中」挡回去
    this.enqueueDownloads([new DownloadJob(src, item.name, item.kind === 'dir', dst)]);
  }

  private saveTransfers(): void {
    this.transfersRepo.save(this.getUIContext().getHostContext() as common.UIAbilityContext, this.transfers);
  }

  clearTransfers(): void {
    this.transfers = [];
    this.saveTransfers();
  }

  // ── SFTP 条目拖到终端（拖拽桥）────────────────────────────────────────
  // 拖拽源在 view/SftpFilePanel 与 view/SftpTreePanel 的文件/文件夹图标上（PanGesture），
  // 这里只做三件事：接住分段回调、判定落点、执行动作。
  // 落点判定用**窗口坐标**与终端区的渲染树矩形比对（getRectangleById），不自己算布局 ——
  // 终端区的位置受侧栏宽度、分隔条、折叠状态共同影响，算出来的迟早会错位。
  @State sftpDragName: string = '';
  @State sftpDragIsDir: boolean = false;
  @State sftpDragPath: string = '';
  @State sftpDragActive: boolean = false;
  // 指针是否落在终端上（落点高亮）与指针的窗口坐标（跟手残影）
  @State sftpDropHot: boolean = false;
  @State sftpDragX: number = 0;
  @State sftpDragY: number = 0;

  /** phase：0=按下 / 1=移动 / 2=放下。path 只有树面板会带（完整路径），文件列表传空串 */
  private onSftpDrag(phase: number, name: string, isDir: boolean, path: string,
    x: number, y: number): void {
    if (phase === 0) {
      this.sftpDragName = name;
      this.sftpDragIsDir = isDir;
      // 文件列表只知道条目名（完整路径在页面手里的当前目录），树给的是完整路径
      this.sftpDragPath = path.length > 0 ? path : this.joinPath(this.sftpPath, name);
      this.sftpDragActive = true;
    }
    if (!this.sftpDragActive) {
      return;
    }
    // 指针位置与落点状态都要存下来：残影要跟手，落点高亮要实时
    this.sftpDragX = x;
    this.sftpDragY = y;
    const hot = this.overTerminal(x, y);
    if (hot !== this.sftpDropHot) {
      this.sftpDropHot = hot;
    }
    if (phase !== 2) {
      return;
    }
    this.sftpDragActive = false;
    this.sftpDropHot = false;
    if (hot) {
      this.dropSftpOnTerminal();
    } else if (!isDir && path.length === 0) {
      // 拖出（没落在终端上）= 直接下载。只对文件列表成立：它手里有完整的 SftpEntry
      // 语义（下载流程按「当前目录 + 名字」定位远端路径）。树节点只有路径，硬造一个
      // 条目会让下载跑到错误目录，宁可不做 —— 树里全是目录，拖出去的本意是 cd
      // SftpEntry 的构造器需要四个参数（name / isDir / size / mtime），
      // size 与 mtime 下载流程用不到（它只按「当前目录 + 名字」定位远端路径），给 0
      this.downloadEntry(new SftpEntry(name, false, 0, 0));
    }
  }

  /** 指针（窗口 vp 坐标）是否落在终端区上 */
  private overTerminal(x: number, y: number): boolean {
    try {
      const ui = this.getUIContext();
      const r = ui.getComponentUtils().getRectangleById('terminal_area');
      const left = ui.px2vp(r.windowOffset.x);
      const top = ui.px2vp(r.windowOffset.y);
      return x >= left && x <= left + ui.px2vp(r.size.width)
        && y >= top && y <= top + ui.px2vp(r.size.height);
    } catch (err) {
      return false;
    }
  }

  /** 落到终端上的动作：目录 → cd 过去；文件 → 只插入路径、不回车（让用户接着拼参数） */
  private dropSftpOnTerminal(): void {
    if (this.sftpDragIsDir) {
      // 路径整体引号包住：带空格的目录不引号会被 shell 拆成多个参数
      this.sendSnippet('cd ' + shQuoteLocal(this.sftpDragPath));
    } else {
      this.sftpSendText(this.sftpDragPath);
    }
  }

  openTransfers(): void {
    this.loadTransfers();
    this.showTransferManager = true;
  }

  // ── 命令片段库 ─────────────────────────────────────────────────────────
  // 从偏好存储加载（uiPrefStore 在 loadTermPrefs 初始化）
  private loadSnippets(): void {
    if (!this.uiPrefs.isReady()) {
      return;
    }
    try {
      const raw = this.uiPrefs.getString('snippetList', '');
      if (raw.length > 0) {
        this.snippets = JSON.parse(raw) as Snippet[];
      }
    } catch (e) {
      hilog.error(DOMAIN, 'quickcore', 'loadSnippets err');
    }
  }

  private saveSnippets(): void {
    if (!this.uiPrefs.isReady()) {
      return;
    }
    try {
      this.uiPrefs.put('snippetList', JSON.stringify(this.snippets));
      this.uiPrefs.flush();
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
    this.addTransfer(this.downloadName, this.downloadAcc, '已取消', '下载',
      this.downloadRemote, this.downloadSaveUri, this.downloadIsDir ? 'dir' : 'file');
    this.downloadSaveUri = '';
    this.downloadReqId = -1;
    this.downloadTransferId = '';
    this.resetDownloadDirState();
    // 取消 = 中止这一整批（与上传的取消同语义）：队列也清掉，否则用户点了取消、
    // 队列却继续自动开下一个，看起来像「取消没生效」
    this.downloadQueue = [];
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
  // 节流渲染：uploadDone 每累计 256KB 或到达末尾才更新一次（与下载侧同一阈值，见 uploadProgress 分支）
  @State uploadDone: number = 0;
  @State uploadTotal: number = 0;
  @State uploadAcc: number = 0;
  private uploadQueue: string[] = [];
  private uploadReqId: number = -1;   // 当前文件 quickSftpUpload 的 requestId
  private uploadTmpPath: string = ''; // 当前文件复制到缓存的临时路径（上传完删除）
  // 本批上传的**源 uri**：失败/取消要写进传输记录，重试时按它重新排队
  private uploadSrcUri: string = '';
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
    // 记下本项的源 uri：失败/取消要写进传输记录，重试时按它重新排队
    this.uploadSrcUri = uri;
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
      this.addTransfer(name.length > 0 ? name : uri, 0, '失败', '上传',
        uri, name.length > 0 ? this.joinPath(this.sftpPath, name) : '');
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
      this.addTransfer(name, size, '失败', '上传',
        uri, this.joinPath(this.sftpPath, name));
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
      this.addTransfer(this.uploadName, this.uploadAcc, '已取消', '上传',
        this.uploadSrcUri, this.joinPath(this.sftpPath, this.uploadName));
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
  // 右侧运行状态栏「已定宽度」（左缘可拖动分隔条调整，180~480px，对齐左侧栏交互）。
  // 刻意不用 @State：拖动中的瞬时宽度由 MonitorRail 自己持有（每帧只重绘该组件），
  // 只有拖动结束才回写到这里；这里只需在折叠后重建 MonitorRail 时提供恢复值。
  private monitorRailWidth: number = MONITOR_RAIL_W;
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

  // AI 答案里的路径点击：切到文件（SFTP）页并定位到该路径
  private aiOpenSftpPath(p: string): void {
    if (!this.activeTab.connected) {
      this.getUIContext().getPromptAction().showToast({ message: '当前未连接，无法打开 SFTP' });
      return;
    }
    this.sidebarCollapsed = false;
    this.activityTab = ACT_FILES;
    this.sftpOpenFavorite(p);
  }

  // 移动到：rename 到目标目录下（保持原名）
  sftpMoveEntry(e: SftpEntry, targetDir: string): void {
    const dest = this.normalizeRemote(targetDir);
    if (dest === this.sftpPath) {
      this.getUIContext().getPromptAction().showToast({ message: '目标目录与当前相同' });
      return;
    }
    this.sftpOp('移动 ' + this.joinPath(this.sftpPath, e.name) + ' → ' + dest,
      testNapi.quickSftpRename(this.activeTab.sessionId,
        this.joinPath(this.sftpPath, e.name), this.joinPath(dest, e.name)));
  }

  // 显示属性弹窗
  sftpShowProps(e: SftpEntry): void {
    this.propsEntry = e;
    this.showFileProps = true;
  }

  // ── 收藏夹持久化 ──────────────────────────────────────────────────────
  private loadFavorites(): void {
    if (!this.uiPrefs.isReady()) {
      return;
    }
    try {
      const raw = this.uiPrefs.getString('sftpFavorites', '');
      if (raw.length > 0) {
        this.favorites = JSON.parse(raw) as string[];
      }
    } catch (e) {
      hilog.error(DOMAIN, 'quickcore', 'loadFavorites err');
    }
  }

  private saveFavorites(): void {
    if (!this.uiPrefs.isReady()) {
      return;
    }
    try {
      this.uiPrefs.put('sftpFavorites', JSON.stringify(this.favorites));
      this.uiPrefs.flush();
    } catch (e) {
      hilog.error(DOMAIN, 'quickcore', 'saveFavorites err');
    }
  }

  sftpRenameEntry(e: SftpEntry, newName: string): void {
    if (newName.length === 0 || newName === e.name) {
      return;
    }
    this.sftpOp('重命名 ' + e.name + ' → ' + newName,
      testNapi.quickSftpRename(this.activeTab.sessionId,
        this.joinPath(this.sftpPath, e.name), this.joinPath(this.sftpPath, newName)));
  }

  sftpNewFile(name: string): void {
    this.sftpOp('新建文件 ' + this.joinPath(this.sftpPath, name),
      testNapi.quickSftpWriteText(this.activeTab.sessionId, this.joinPath(this.sftpPath, name), ''));
  }

  private editorTargetName: string = '';

  joinPath(dir: string, name: string): string {
    return FormatUtil.joinPath(dir, name);
  }

  sftpDelete(e: SftpEntry): void {
    this.sftpOp('删除 ' + this.joinPath(this.sftpPath, e.name),
      testNapi.quickSftpRm(this.activeTab.sessionId, this.joinPath(this.sftpPath, e.name)));
  }

  sftpMkdirAction(): void {
    this.sftpOp('新建目录 ' + this.joinPath(this.sftpPath, '新建文件夹'),
      testNapi.quickSftpMkdir(this.activeTab.sessionId, this.joinPath(this.sftpPath, '新建文件夹')));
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
    // 操作日志：写入不走 sftpOp（编辑器保存有自己的 reqId 分支，不参与配对），
    // 只留一行流水，方便与「列表里大小没变」这类疑惑对上时间线
    this.sftpLog('→ 保存文件 ' + this.sftpTextPath);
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


  // 保留空白 / 高亮行键值已随高亮内容体移入 view/SftpHlBody.ets（MVVM 整改 P4）：
  //   SyntaxHighlighter.preserveSpaces / SftpHlBody.hlLineKey / SftpHlBody.hlTokenKey

  // 重算高亮行：加载文件、编辑输入后都必须调用（见 hlLines 注释——
  // @Builder 内通过方法读 @State 不会被追踪，故结果必须显式存进 @State）
  refreshHlLines(): void {
    this.hlLines = this.highlighter.lines(this.sftpTextContent, this.sftpTextPath);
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
        this.sftpOp('删除 ' + this.joinPath(this.sftpPath, n),
          testNapi.quickSftpRm(this.activeTab.sessionId, this.joinPath(this.sftpPath, n)));
      }
    }
    // 批量删除的每一项都在日志里单独成行（哪一项没删掉，看行就知道）
    this.selectedNames = [];
  }

  // ── 终端屏幕解析 / 绘制 ────────────────────────────────────────────────
  // 屏幕/历史行段二进制解析已抽出（MVVM 整改 P1）：model/remote/ScreenProtocol.ets
  //   parseScreenFrame(data, decoder) / parseSegLines(data, decoder) / segsToLine(segs)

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
    // 迷你地图画在最后：要盖住上面那条滚动条（开启后由它的视口指示器接管）。
    // 分屏下非活动窗格不画 —— 理由同 paintFrame 里那一处。
    if (!this.renderIdle) {
      this.drawMinimap(ctx);
    }
  }

  // ── 日志迷你地图（插件 LOG_MINIMAP，panel 类，默认关闭）────────────────────
  //
  // 直接画在终端画布右缘的条带里，不另起 Canvas 组件：
  //   1. 右缘本来就被滚动条占着（draw 末尾那 6vp），迷你地图是它的升级版 ——
  //      自带视口指示器，开启后它本身就是滚动条，所以画在最后把它盖住即可；
  //   2. 重绘天然跟随终端：draw() / drawHistoryView() 是仅有的两个出口，
  //      新输出、划选、视口变化都会经过，不必额外订阅；
  //   3. 不改终端布局 —— 把画布切窄会改变 PTY 列数、牵动全部换行，代价高得多。
  //
  // 条带宽度。刻意不按「每字符 1px」去反推（那要 ~80px、会盖掉 9 个字符）：
  // 这款迷你地图要的是**颜色与版式**，不是看清字 —— 32px 下 80 列约 0.33px/字符，
  // 字必然糊掉，但缩进形成的空白带、关键字与报错的颜色分布照样看得出来，
  // 而这正是「一眼扫出哪段是错的、哪段是表格」所需要的信息。
  // 代价：盖住右缘约 3~4 个字符宽（这也是它默认关闭的原因）。
  //
  // 这个数同时就是条带的横向比例尺（一格 = (宽度-6)/列数 px）。46 → 38 → 32 是照实机
  // 观感一路收窄的：手机上 46vp 占屏宽约 13%，像一条粗边。收窄的代价是比例尺变小、
  // 单格色块更细（1 格的色块已经不到 1 个物理像素，只剩一层淡淡的色痕），所以别再无脑
  // 往下压；真要更清楚就得反过来加宽（一格一像素 = 列数 + 边距）。
  private minimapW(): number {
    return 32;
  }

  // 绘制与点击跳转共用的槽位几何。两处必须用同一份 —— 各算一套必然错位
  private miniGrid(stripH: number): MinimapGrid {
    return minimapGrid(this.frame.scrollMax + this.frame.rows, stripH);
  }

  // 一个色段在条带上的填充色；返回空串表示这一段不画。
  //
  // 取色的总原则：**取这一格在屏幕上实际铺出来的颜色**，而不是字形颜色。条带画的是面积，
  // 看的也是面积 —— 这是「方块颜色要和日志颜色对得上」的全部依据。
  private minimapSegFill(seg: ScreenSegment): string {
    if (seg.cells <= 0) {
      return '';
    }
    // 等宽字体在大字号下的墨迹覆盖率（经验值）：一个带底色的格子里，眼睛看到的是
    // 「底色 + 约四成的前景色墨迹」，所以取色要按这个比例合，不能只取其中一层
    const INK = 0.42;
    const blank = seg.text.trim().length === 0;
    // 不画的只有一种：**全空格且无底色的段**。终端上空格显示的是背景色（看不见），
    // 画成色块会让每一行都成一条满宽亮条（行尾空格必然构成一个长段，几乎每行都有），
    // 是假信号。带底色或反显的空格段在终端上确实看得见，照画。
    if (blank && !seg.inverse && seg.bg.length === 0) {
      return '';
    }
    // 反显（选中区域 / TUI 菜单 / vim 状态行）：整格拿前景色铺满，字形是原底色
    if (seg.inverse) {
      const fill = seg.fg.length > 0 ? seg.fg : termFgColor();
      return blank || seg.bg.length === 0 ? fill : blendHex(fill, seg.bg, INK);
    }
    // 有底色的普通段：屏幕上同时有底色（铺满）与字形（叠在上面），按墨迹比例合成。
    // 只取底色会把「深底白字」整行画成一块黑 —— 正文看着明明是白字、方块却黑了，
    // 这是「颜色对不上」里最常见的一种（MOTD / TUI / 彩色标记大量使用显式底色）
    if (seg.bg.length > 0) {
      return blank ? seg.bg : blendHex(seg.bg, seg.fg.length > 0 ? seg.fg : termFgColor(), INK);
    }
    // 无底色：只有字形，取字形色（未上色时回退终端默认前景色）
    return seg.fg.length > 0 ? seg.fg : termFgColor();
  }

  // 迷你地图用：任意一行（含历史行）的高亮区间。
  // hlCache 只覆盖实时屏（frame.lines），而条带要画历史行。历史行只在尾部追加、内容稳定，
  // 所以这里按**行文本**缓存 —— 命中率极高，正则每行只跑一次，刷屏/拖动时不再重跑。
  // 缓存只在规则变化时整体作废（见 recomputeHl）。
  private hlSpansOfLine(text: string): HlSpan[] {
    if (this.highlightRules.length === 0 || text.length === 0) {
      return [];
    }
    const hit: HlSpan[] | undefined = this.minimapHlCache.get(text);
    if (hit !== undefined) {
      return hit;
    }
    const spans: HlSpan[] = computeHighlights(text, this.highlightRules);
    if (this.minimapHlCache.size > 800) {
      this.minimapHlCache.clear();   // 上限兜底：再长的回滚也不会让缓存无限涨
    }
    this.minimapHlCache.set(text, spans);
    return spans;
  }

  // 把一个色段按高亮区间切成若干色块铺进条带 —— 与 draw() 完全同一套规则
  // （段范围与区间求交：交集用规则色，间隔用段自身的颜色）。
  // 必须切：**高亮规则与 ANSI 段是两个互相独立的切分**。一段默认色的
  // "ERROR: open failed" 里只有 "ERROR" 被规则染红，条带上就该是「一小块红 + 一段普通色」。
  // 整段只取一个颜色，正是「方块颜色和日志颜色对不上」。
  private drawMinimapSeg(ctx: CanvasRenderingContext2D, seg: ScreenSegment, spans: HlSpan[],
    x0: number, y: number, kx: number, barH: number, innerW: number): boolean {
    if (seg.cells <= 0) {
      return false;
    }
    const base = this.minimapSegFill(seg);   // 段自身颜色（'' = 该段不画）
    // 与 draw() 同一套偏移约定：段范围按 col 起、按 text.length 止
    const segStart = seg.col;
    const segEnd = segStart + seg.text.length;
    if (spans.length === 0 || segEnd <= segStart) {
      return this.minimapBlock(ctx, segStart, seg.cells, base, x0, y, kx, barH, innerW);
    }
    // 返回值 = 本段是否真落了方块，供调用方判断「整行都空」→ 补一个空行标记
    let drew = false;
    let cursor = segStart;
    for (const h of spans) {
      if (h.s >= segEnd) {
        break;   // spans 已按起点排序，后面都在本段之后
      }
      if (h.e <= cursor) {
        continue;
      }
      if (h.s > cursor) {
        if (this.minimapBlock(ctx, cursor, h.s - cursor, base, x0, y, kx, barH, innerW)) {
          drew = true;
        }
      }
      const hs = Math.max(h.s, cursor);
      const he = Math.min(h.e, segEnd);
      if (he > hs) {
        if (this.minimapBlock(ctx, hs, he - hs, h.color, x0, y, kx, barH, innerW)) {
          drew = true;
        }
        cursor = he;
      }
    }
    if (cursor < segEnd) {
      if (this.minimapBlock(ctx, cursor, segEnd - cursor, base, x0, y, kx, barH, innerW)) {
        drew = true;
      }
    }
    return drew;
  }

  // 铺一个色块：from = 起始网格列，cells = 占几格。color 为空串表示不画。
  // 返回是否真的落笔（供空行判断用）
  private minimapBlock(ctx: CanvasRenderingContext2D, from: number, cells: number, color: string,
    x0: number, y: number, kx: number, barH: number, innerW: number): boolean {
    if (color.length === 0 || cells <= 0) {
      return false;
    }
    const bx = from * kx;
    if (bx > innerW) {
      return false;   // 已经铺出条带，后面的看不见了（被 clip 裁掉）
    }
    ctx.fillStyle = color;
    ctx.fillRect(x0 + 3 + bx, y, cells * kx, barH);
    return true;
  }

  private drawMinimap(ctx: CanvasRenderingContext2D): void {
    if (!this.pluginOn(PLUGIN_MINIMAP)) {
      return;
    }
    const w = this.minimapW();
    const x0 = this.canvasW - w;
    const stripH = this.canvasH - TERM_PAD_T * 2;
    if (x0 <= 0 || stripH <= 8 || this.frame.rows <= 0 || this.frame.cols <= 0) {
      return;
    }
    const grid: MinimapGrid = this.miniGrid(stripH);
    // activeTab.vt 可能为 null（会话尚未就绪）：与 drawHistoryView 用同一种写法
    const vt = this.activeTab.vt;
    const hist = vt !== null ? vt.getScrollback() : [];
    // 底：**半透明**面板色。注意 withAlpha 的第二参是百分比 0~100（见 Theme.ets），
    // 这里先前写的是 165 / 236 这种「0-255 尺度」的值，全被 clamp 成 100 ——
    // 也就是说条带底其实是一块**实心色板**：既盖死右缘的正文，看着又像一根灰柱子。
    // 这才是「丑」的主因，跟透明度调多少无关，是把单位写错了。
    ctx.fillStyle = withAlpha(T_BG_PANEL, 78);
    ctx.fillRect(x0, TERM_PAD_T, w, stripH);
    // 左缘一条极淡的界线：把条带与正文分开，但不是实心硬边
    ctx.fillStyle = withAlpha(T_BORDER_STRONG, 55);
    ctx.fillRect(x0, TERM_PAD_T, 1, stripH);

    // ── 缩略层：只画色块，**不画字** ──
    // 这是本函数最要紧的一条性能约定。条带 38px 宽要装 80 列，每字符约 0.4px：
    // 字形在这个尺度上一是根本认不出，二是 fillText 要在缩放矩阵下做字号光栅化 +
    // 字形缓存查找，是整个迷你地图里最贵的调用（每帧最多几百个槽位 × 每行若干段）。
    // 换成 fillRect 后没有任何字体成本，而真正有用的信息 —— 色段的位置与颜色
    // （缩进版式、哪一段是红的）—— 完整保留。迷你地图看的是结构，不是字。
    const innerW = w - 6;
    // 色块高度：槽位高度的五成，再受三个约束夹住 —— 至少 1px（再细看不出）、
    // 至少留 0.5px 缝（不留缝相邻行糊成一条色带）、**至多 3px**。
    // 封顶那条是关键：缓冲很短时（刚登录，屏上只有 20 行）槽位高 = 条带高/20 ≈ 25px，
    // 按比例就是一根 12px 厚的胖条，看着像断掉的条形码 —— 封顶后才是「一行一小块」
    const barH = Math.max(1, Math.min(grid.linePx * 0.5, grid.linePx - 0.5, 3));
    if (innerW > 4 && this.frame.cols > 0 && grid.total > 0) {
      const kx = innerW / this.frame.cols;   // 网格列 → 条带横坐标
      ctx.save();
      // 裁到条带内：小数值累加可能越界 1px，不裁会溢到正文上
      ctx.beginPath();
      ctx.rect(x0 + 3, TERM_PAD_T, innerW, stripH);
      ctx.clip();
      // 一行的画法：**每个颜色块一个方块，宽度严格正比于它占的格数**
      // （4 格绿 + 1 格红 + 3 格黑 + 2 格黄 → 四个宽度 4:1:3:2 的方块）。
      // 「颜色块」= ANSI 段与高亮区间叠加后的切分（见 drawMinimapSeg）。
      // 刻意不做「给窄块一个宽度下限」那类补偿：一格只有零点几像素，把窄块抬到 1px
      // 就必须从长块身上扣回来（否则整行溢出、右端被裁），比值会被压平 —— 长块被削、
      // 短块被撑，一行看过去每块都差不多宽，「4:1:3:2」就失真了，整条条带也会显得又宽又重。
      // 零点几像素的块在 DPR≥2 的屏上仍有 1 个物理像素：细，但看得见，比例也对。
      for (let s = 0; s < grid.slots; s++) {
        const gi = minimapLineOf(grid, s);
        const segs = minimapLineAt(hist, this.frame.segs, this.frame.scrollMax, gi);
        // 色块上下各留一点缝，相邻行才分得开（不留缝就是一片糊在一起的色带）
        const y = TERM_PAD_T + s * grid.linePx + (grid.linePx - barH) / 2;
        // 这一行的高亮区间。终端上看到的颜色是「ANSI 色 + 高亮规则色」两层的结果，
        // 只按 ANSI 段取色必然对不上 —— IP、日志级别、时间、文件大小这些恰恰都是规则色
        const spans = this.hlSpansOfLine(segsToLine(segs));
        let drew = false;
        for (const seg of segs) {
          if (this.drawMinimapSeg(ctx, seg, spans, x0, y, kx, barH, innerW)) {
            drew = true;
          }
        }
        // 空行也要落一个小方块：条带是「一叠逐行的方块」，中间缺行会让整列的疏密节奏
        // 断掉，看起来像丢了日志。用极淡的一小段 —— 只表示「这一行存在」，不假装有内容
        if (!drew) {
          ctx.fillStyle = withAlpha(termFgColor(), 35);
          ctx.fillRect(x0 + 3, y, 2, barH);
        }
      }
      ctx.restore();
    }

    // ── 视口指示器（滑块）──
    // 固定高度的一小块，**不随视口行数伸缩**：它在这里的角色是「位置指示 + 拖拽把手」，
    // 按比例伸缩的话，行数一多就几乎占满整条，反而看不出位置在哪。
    // 位置按「视口在整个回滚缓冲里的相对比例」算（0 = 最旧，1 = 实时），与条带内容、
    // 拖拽跳转是同一套绝对映射 —— 于是拖动时手指停在哪儿、滑块就落在哪儿，两端自然贴边。
    // 淡灰、无描边：它是滚动条不是按钮 —— 原先的强调色（蓝）在终端配色里太抢眼，
    // 还会和正文的前景色撞色。
    const smRef = this.frame.scrollMax;
    const frac = smRef > 0 ? (smRef - this.frame.viewOffset) / smRef : 1;
    const sliderH = 26;
    const sliderY = Math.round((stripH - sliderH) * Math.max(0, Math.min(1, frac)));
    // 取主题的中性文字色，不再写死 '#59808080'：写死的灰在浅色主题上会糊进底色，
    // 而这一块正是「当前视口在哪」的唯一指示
    ctx.fillStyle = withAlpha(T_TEXT_MUTED, 65);
    ctx.fillRect(x0 + 1, TERM_PAD_T + sliderY, w - 2, sliderH);
  }

  // 迷你地图点/拖 → 视口跳转。
  // 映射照 jumpToSearchHit 那一套（把目标行放到视口中间），而不是照搬 dragScrollbarTo：
  // 后者把点中的行贴到视口底边，细粒度点选时会偏掉半屏，手感不对。
  // 迷你地图点/拖 → 视口跳转。
  //
  // **绝对映射**：条带高度只由 y 决定，与当前视口无关。这是拖动丝滑的关键 ——
  // 早先按「窗口内的位置」算，映射里带着当前 viewOffset，于是每来一个 Move 事件都在
  // 上一次的结果上再位移一次（化简后：新 offset = 旧 offset + lineCount × (0.5 - p)，
  // 单次可达几十上百行），手感就是「一格一格跳」，手指停在端点画面还会自己跑到头。
  // 现在手指停在哪儿视口就落在哪儿，且滑块（同样是整缓冲比例）精确落在手指下。
  private dragMinimapTo(y: number): void {
    const stripH = this.canvasH - TERM_PAD_T * 2;
    if (this.frame.scrollMax <= 0 || stripH <= 0) {
      return;
    }
    const grid: MinimapGrid = this.miniGrid(stripH);
    const p = Math.max(0, Math.min(1, (y - TERM_PAD_T) / stripH));  // 0=顶(最旧) 1=底(实时)
    const gi = p * grid.total;
    this.setViewOffset(this.frame.scrollMax - gi + Math.floor(this.frame.rows / 2));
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
  /**
   * 重绘入口：单窗格画活动标签；分屏时两块画布各画自己那格。
   *
   * 两个窗格共用同一套绘制（paintFrame），非活动窗格只是跳过与焦点相关的东西 ——
   * 选区、搜索高亮、迷你地图都只属于活动标签，画到另一个窗格里是错的。
   */
  draw(): void {
    if (!this.splitOn) {
      this.paintPane(this.activeTab, this.context, this.canvasW, this.canvasH);
      return;
    }
    const left = this.tabById(this.splitLeftId);
    if (left !== null) {
      this.paintPane(left, this.context, this.splitW[0], this.splitH[0]);
    }
    const right = this.tabById(this.splitRightId);
    if (right !== null) {
      this.paintPane(right, this.context2, this.splitW[1], this.splitH[1]);
    }
  }

  /**
   * 把绘制镜像字段切到目标窗格 → 跑一遍原有绘制 → 还原。
   *
   * 为什么不给绘制函数加参数：paintFrame 及它调用的 drawMinimap / drawHistoryView /
   * 滚动条几何一共读了几十处 this.canvasW / this.frame，逐个改成参数既容易漏、
   * 又会让「单窗格」这条主路径跟着一起冒险。这里只在入口处换一次镜像，
   * 且还原放在 finally —— 绘制里抛异常也不能把镜像留在别的窗格上。
   */
  private paintPane(tab: TermTab, ctx: CanvasRenderingContext2D,
                    w: number, h: number): void {
    const prevCtx = this.context;
    const prevW = this.canvasW;
    const prevH = this.canvasH;
    const prevFrame = this.frame;
    const prevTab = this.drawTab;
    const prevIdle = this.renderIdle;
    this.context = ctx;
    this.canvasW = w;
    this.canvasH = h;
    this.frame = tab.frame;
    this.drawTab = tab;
    this.renderIdle = tab.id !== this.activeTabId;
    try {
      this.paintFrame();
    } finally {
      this.context = prevCtx;
      this.canvasW = prevW;
      this.canvasH = prevH;
      this.frame = prevFrame;
      this.drawTab = prevTab;
      this.renderIdle = prevIdle;
    }
  }

  /** 本次绘制对应的标签（绘制期间由 paintPane 指向目标窗格） */
  private paintTab(): TermTab {
    return this.drawTab === null ? this.activeTab : this.drawTab;
  }

  /** 原 draw() 的绘制主体：逐格画文字。只读镜像字段，不关心自己落在哪块画布上。 */
  private paintFrame(): void {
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
    // 越过边界回弹的位移只属于正在被拖动的那一格，不能传染给另一个窗格
    ctx.translate(0, this.renderIdle ? 0 : this.overscrollY);
    // 搜索命中行高亮（视口行 r ↔ 全局行 scrollMax-viewOffset+r）。搜索目标是活动标签，
    // 非活动窗格画上别人的命中行等于撒谎。
    if (!this.renderIdle && this.searchHitRows.length > 0 && this.searchTerm.length > 0) {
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
    if (!this.renderIdle && this.hasActiveSelection()) {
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
      // 高亮缓存是按活动标签那屏算出来的行号，画到非活动窗格会错行：那一格按默认色画
      const rowHl = this.renderIdle ? [] : (this.hlCache[r] ?? []);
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

    // 光标：三种样式（块状覆盖+反色字符 / 竖线 / 下划线），颜色可自定义。
    // 分屏时两个窗格都画各自的光标：它们都是真实 shell 的落点，谁闪谁不闪由 cursorVisible 统一控制。
    if (this.paintTab().kind === 'terminal' && this.paintTab().connected && this.cursorVisible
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

    if (this.paintTab().kind !== 'terminal' || !this.paintTab().connected) {
      const empty = this.frame.lines.every((l: string): boolean => l.trim().length === 0);
      if (empty) {
        ctx.fillStyle = '#5A5A6A';
        const hint = this.paintTab().status === '连接中...' ? '连接中...' : '未连接';
        ctx.fillText(hint, TERM_PAD_L, this.canvasH / 2 - 8);
      }
    }

    // 滚动条（右缘细条，有历史时显示；回看中高亮）
    if (this.paintTab().kind === 'terminal' && this.frame.scrollMax > 0) {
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
    // 迷你地图画在最后：要盖住上面那条滚动条（开启后由它的视口指示器接管）；
    // 放在 restore 之后，且计时包含它 —— 它也是这一帧的成本。
    // 分屏下只画在活动窗格：它同时是拖动条，画两份会出现「拖左边却动了右边」。
    if (!this.renderIdle) {
      this.drawMinimap(ctx);
    }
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
    if (this.showPluginCenter) {
      this.showPluginCenter = false;
      return true;
    }
    if (this.showKeys) {
      this.showKeys = false;
      return true;
    }
    if (this.showKnownHosts) {
      this.showKnownHosts = false;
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
    if (this.showImportSessions) {
      this.showImportSessions = false;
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
    // 12 = AI 助手（分类列表里「隔空传送」插在会话同步之后，整体后移了一位）
    this.uiPrefSel = 12;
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
    // 工具循环被中断：丢弃在途的命令回执等待器（其超时兜底会自行结算 Promise），
    // 若确认框还挂着也一并收掉（选择结果回传给已作废的轮次，无副作用）
    this.aiExecWaiter = null;
    if (this.aiExecConfirmResolver !== null) {
      const r = this.aiExecConfirmResolver;
      this.aiExecConfirmResolver = null;
      this.showAiExecConfirm = false;
      r(false);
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
      messages.push({ role: 'system', content: this.aiSystemPrompt() });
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
    // 工具循环的中间消息（assistant 发起的调用 + tool 回执）按序附在最后
    for (const m of this.aiExtraMessages) {
      messages.push(m);
    }
    return messages;
  }

  // 系统提示词：启用工具时追加当前主机环境说明，引导模型「先取真实信息再回答」；
  // screenContext 开启时附带终端当前屏幕内容（读屏比读滚动缓冲干净，正对「它说的报错是什么」这类问题）
  private aiSystemPrompt(): string {
    let sys = this.aiSettings.systemPrompt;
    if (this.aiToolActive()) {
      const s = this.activeTab.session;
      const host = s !== null ? s.displayHost() : '';
      sys += `\n\n[当前环境] 用户已通过 SSH 连接主机${host.length > 0 ? '「' + host + '」' : ''}。` +
        '你可以调用 exec_command 工具在该主机上执行命令来获取真实信息（系统版本、内核、资源占用等）。' +
        `另有三个只读工具直接读取应用已采集的状态，比下命令更快、也不占用远端 shell：` +
        `${AI_MONITOR_TOOL_NAME}（监控快照：CPU/内存/磁盘/负载/加速卡）、${AI_CONTAINERS_TOOL_NAME}（Docker 容器列表）、` +
        `${AI_REMOTE_DIR_TOOL_NAME}（文件面板当前目录）。凡涉及资源占用、磁盘余量、容器状态的问题优先用它们。` +
        '凡是涉及「当前系统 / 主机是什么」这类事实性问题，必须先调用工具获取输出，再依据输出回答，不要凭空猜测。' +
        '命令在独立通道执行、不会出现在用户终端里。优先使用只读命令，禁止执行删除、格式化等破坏性操作。';
    }
    if (this.aiSettings.screenContext) {
      const screen = this.aiScreenText();
      if (screen.length > 0) {
        sys += '\n\n[终端当前屏幕内容]\n' + screen;
      }
    }
    return sys;
  }

  // 终端当前屏幕文本：去掉空行，按上下文行数上限截尾（报错多出现在末尾）
  private aiScreenText(): string {
    const lines = this.frame.lines.filter((l: string): boolean => l.trim().length > 0);
    const limit = Math.max(1, this.aiSettings.contextLineLimit);
    const tail = lines.length > limit ? lines.slice(lines.length - limit) : lines;
    return tail.join('\n');
  }

  // 工具是否可用：当前标签已建立 SSH 会话，且用户未关闭命令执行开关
  private aiToolActive(): boolean {
    return this.aiSettings.enabled && this.aiSettings.execToolEnabled
      && this.activeTab.connected && this.activeTab.sessionId.length > 0;
  }

  // 流式请求入口：驱动「回答 → 工具调用 → 回执 → 继续回答」循环。
  // 模型发起 exec_command 时自动执行并把输出回传，最多 AI_TOOL_MAX_ROUNDS 轮。
  private async requestAi(): Promise<void> {
    this.aiToolRounds = 0;
    this.aiExtraMessages = [];
    for (let i = 0; i <= AI_TOOL_MAX_ROUNDS; i++) {
      const again = await this.requestAiOnce();
      if (!again) {
        break;
      }
    }
  }

  // 单轮流式请求。返回 true = 模型发起了工具调用且命令已执行完毕，
  // 需要带着工具结果再请求一轮；false = 本轮已最终完成（或已作废）。
  private async requestAiOnce(): Promise<boolean> {
    // 标记本轮是否为工具中间轮：中间轮不打断 busy 状态、不写历史
    let toolRound = false;
    // stream / seq 提到 try 外面，好让 finally 判断「这一轮还是不是我」
    const stream = new HttpStream();
    let seq: number = 0;
    try {
      this.cancelAiRequest(false);
      this.aiInterrupted = false;
      this.aiStream = stream;
      seq = ++this.aiReqSeq;
      const messages: AiChatMessage[] = this.buildAiMessages();
      // 当前标签已连接 SSH 时提供工具（exec_command + 三个只读工具）
      const tools = this.aiToolActive() ? aiToolDefs() : undefined;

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

      const r = await AiClient.chatStream(this.aiSettings, messages, onDelta, stream, onReasoning, tools);
      if (seq !== this.aiReqSeq) {
        return false;
      }
      this.flushAiPending(seq);
      if (this.aiStream === stream) {
        this.aiStream = null;
      }
      hilog.info(DOMAIN, 'quickcore', '[AIQ] req done seq=%{public}d reqSeq=%{public}d textLen=%{public}d errLen=%{public}d tools=%{public}d',
        seq, this.aiReqSeq, r.text.length, r.error.length,
        r.toolCalls === undefined ? 0 : r.toolCalls.length);
      const calls: AiToolCall[] = r.toolCalls === undefined ? [] : r.toolCalls;
      // 工具中间轮：模型发起 exec_command（调用前可能先输出一段说明，已随流式
      // 刷进 aiAnswer）。逐条执行命令、把输出回传给模型，继续下一轮请求。
      if (calls.length > 0 && this.aiToolRounds < AI_TOOL_MAX_ROUNDS) {
        toolRound = true;
        this.aiToolRounds++;
        this.aiExtraMessages.push({ role: 'assistant', content: r.text, tool_calls: calls });
        for (const tc of calls) {
          const name = tc.function.name;
          let out = '';
          if (name === AI_MONITOR_TOOL_NAME) {
            this.aiAnswer += (this.aiAnswer.length > 0 ? '\n\n' : '') + '📊 读取监控快照';
            out = this.aiToolMonitorSnapshot();
          } else if (name === AI_CONTAINERS_TOOL_NAME) {
            this.aiAnswer += (this.aiAnswer.length > 0 ? '\n\n' : '') + '🐳 读取容器列表';
            out = await this.aiToolContainers();
          } else if (name === AI_REMOTE_DIR_TOOL_NAME) {
            this.aiAnswer += (this.aiAnswer.length > 0 ? '\n\n' : '') + '📁 读取远端目录';
            out = await this.aiToolRemoteDir();
          } else {
            // 默认分支 = exec_command。模型若省略/拼错工具名，仍按旧行为当成命令执行，
            // 不至于把一次工具调用变成「无动作」而让模型空转
            const cmd = this.parseAiExecArgs(tc.function.arguments);
            this.aiAnswer += (this.aiAnswer.length > 0 ? '\n\n' : '') + '⚙️ 执行命令：`' + cmd + '`';
            out = await this.aiRunCommand(cmd);
          }
          this.aiAnswer += '\n\n```text\n' + out + '\n```';
          this.aiExtraMessages.push({ role: 'tool', tool_call_id: tc.id, content: out });
          if (seq !== this.aiReqSeq) {
            // 等待工具期间被「停止生成」或新提问接管：这一轮就地作废
            return false;
          }
        }
        return true;
      }
      if (calls.length > 0) {
        // 超出轮数上限：不再自动执行，按普通回答收尾
        this.aiAnswer += '\n\n（已自动执行 ' + AI_TOOL_MAX_ROUNDS + ' 条命令，停止自动执行，可继续追问。）';
      }
      this.aiBusy = false;
      // 工具轮的回答是「追加」而非覆盖：aiAnswer 里已有命令执行轨迹 + 本轮流式正文
      if (r.text.length > 0 && this.aiToolRounds === 0) {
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
      return false;
    } catch (e) {
      hilog.error(DOMAIN, 'quickcore', '[AIQ] req exception');
      return false;
    } finally {
      // 兜底：无论正常结束、异常还是被取消，都要把 busy 收回去。
      // 漏掉任何一条路径，界面上「仍在生成…」就会一直转圈。
      // 只有本轮仍是归属方（没被新请求接管、也没被取消）时才清，
      // 否则会把正在跑的新请求的 busy 误清掉。
      // 工具中间轮例外：循环还在继续，busy 保持到最终轮。
      if (!toolRound && seq !== 0 && (seq === this.aiReqSeq || this.aiStream === stream)) {
        this.aiBusy = false;
      }
    }
  }

  // 解析工具调用参数里的命令（arguments 是 JSON 字符串，容错处理非法 JSON）
  private parseAiExecArgs(args: string): string {
    try {
      const o = JSON.parse(args.trim()) as Record<string, string>;
      const c = o['command'];
      if (typeof c === 'string' && c.trim().length > 0) {
        return c.trim();
      }
    } catch (e) {
      // 非 JSON：按原文当命令用
    }
    return args.trim();
  }

  // AI 工具调用：在当前标签会话上执行一条命令，等待 quick-exec 回执。
  // execConfirm 开启时先弹确认框，用户放行后才真正下发。
  private aiRunCommand(cmd: string): Promise<string> {
    const tab = this.activeTab;
    if (!tab.connected || tab.sessionId.length === 0) {
      return Promise.resolve('错误：当前没有已连接的 SSH 会话，无法执行命令。');
    }
    if (!this.aiSettings.execToolEnabled) {
      return Promise.resolve('错误：AI 命令执行功能已被用户关闭。');
    }
    if (this.aiSettings.execConfirm) {
      return new Promise<string>((resolve: (v: string) => void) => {
        // 单在途：工具循环串行执行，后一条确认到来时前一条必然已结算
        this.aiExecConfirmResolver = (ok: boolean): void => {
          this.aiExecConfirmResolver = null;
          this.showAiExecConfirm = false;
          if (ok) {
            this.aiRunCommandNow(cmd).then((v: string): void => {
              resolve(v);
            });
          } else {
            resolve('用户取消了本条命令的执行。');
          }
        };
        this.aiExecConfirmCmd = cmd;
        this.showAiExecConfirm = true;
      });
    }
    return this.aiRunCommandNow(cmd);
  }

  // 确认放行后的实际执行（走 Rust 侧独立 exec 通道 quick_exec_command，
  // 不污染交互式终端；与进程操作等既有调用方共用同一事件，按会话 + AI 在途状态认领回执）
  private aiRunCommandNow(cmd: string): Promise<string> {
    const tab = this.activeTab;
    if (!tab.connected || tab.sessionId.length === 0) {
      return Promise.resolve('错误：当前没有已连接的 SSH 会话，无法执行命令。');
    }
    return new Promise<string>((resolve: (v: string) => void) => {
      let settled = false;
      // 等待器按引用比对后再摘除：超时/回执到达时若等待器已被新请求换掉，不能误清新等待器
      const waiter = (r: QuickExecResult): void => {
        if (settled) {
          return;
        }
        settled = true;
        if (this.aiExecWaiter === waiter) {
          this.aiExecWaiter = null;
        }
        resolve(this.formatAiExecResult(r));
      };
      this.aiExecWaiter = waiter;
      // Rust 侧 quick_exec_command 自带 10s 超时，这里 15s 兜底保证 Promise 必定结算
      setTimeout((): void => {
        if (settled) {
          return;
        }
        settled = true;
        if (this.aiExecWaiter === waiter) {
          this.aiExecWaiter = null;
        }
        resolve('错误：命令执行超时（15 秒未返回）。');
      }, 15000);
      testNapi.quickExecCommand(tab.sessionId, cmd);
    });
  }

  // 把 exec 回执格式化成给模型看的文本（控制体积，避免撑爆上下文）
  private formatAiExecResult(r: QuickExecResult): string {
    if (!r.ok) {
      const code = r.exit_status === null || r.exit_status === undefined ? '未知' : String(r.exit_status);
      const err = r.stderr === null || r.stderr === undefined ? '' : r.stderr.trim();
      return '命令执行失败（退出码 ' + code + '）' + (err.length > 0 ? '：' + err : '');
    }
    const out = r.stdout === null || r.stdout === undefined ? '' : r.stdout.trim();
    const err = r.stderr === null || r.stderr === undefined ? '' : r.stderr.trim();
    let text = out.length > 0 ? out : (err.length > 0 ? err : '（命令执行成功，无输出）');
    if (text.length > 4000) {
      text = text.substring(0, 4000) + '\n…（输出过长已截断）';
    }
    return text;
  }

  // ── 只读工具：把应用已采集/缓存的状态交给模型 ───────────────────────────────
  // 共同约定：都不经 execConfirm（它们不是模型自由组装的写操作，而是应用本来就在做的
  // 只读采集，逐条弹确认会把「读一下磁盘占用」也变得寸步难行），但都在 aiToolActive()
  // 门禁内 —— 用户关掉「允许 AI 执行命令」时一并停用。输出统一截断到 4000 字。
  private aiClipToolText(text: string): string {
    if (text.length > 4000) {
      return text.substring(0, 4000) + '\n…（内容过长已截断）';
    }
    return text;
  }

  // 等待只读缓存就绪。远端数据都是事件回传（quick-docker / quick-sftp-list），
  // 没有 await 句柄，这里按 200ms 轮询就绪条件、到点或超时即返回，不会挂死工具循环
  // （外层还有 AI_TOOL_MAX_ROUNDS 兜底）。
  private aiWaitReady(ready: () => boolean, timeoutMs: number): Promise<boolean> {
    return new Promise<boolean>((resolve: (v: boolean) => void) => {
      const t0 = Date.now();
      const tick = (): void => {
        if (ready()) {
          resolve(true);
          return;
        }
        if (Date.now() - t0 >= timeoutMs) {
          resolve(false);
          return;
        }
        setTimeout(tick, 200);
      };
      tick();
    });
  }

  // 监控快照：直接读活动标签上的轮询缓存（与 MonitorPanel 读的是同一批字段），
  // 不额外下发命令 —— 监控本来就每 2s 一轮，AI 再查一次纯属浪费通道。
  private aiToolMonitorSnapshot(): string {
    const t = this.activeTab;
    if (t.memTotal === '0M' && t.cpuUsage === 0 && t.diskList.length === 0) {
      return '监控数据尚未采集：应用还没对这台主机完成一次监控轮询。请改用 exec_command（如 top -bn1、df -h、free -m）获取。';
    }
    const lines: string[] = [];
    lines.push(`CPU ${t.cpuUsage.toFixed(1)}%   负载 ${t.loadText}`);
    lines.push(`内存 ${t.memUsage.toFixed(1)}% (${t.memUsed}/${t.memTotal})   ` +
      `交换 ${t.swapUsage.toFixed(1)}% (${t.swapUsed}/${t.swapTotal})   ` +
      `缓存 ${t.cacheUsage.toFixed(1)}% (${t.cacheUsed}/${t.cacheTotal})`);
    lines.push(`网络 ${t.netIface}: ↑${t.netUp} ↓${t.netDown}`);
    if (t.diskList.length > 0) {
      lines.push('磁盘:');
      for (const d of t.diskList) {
        lines.push(`  ${d.path}  已用 ${Math.round(d.percent * 100)}%  可用 ${d.avail} / 共 ${d.size}`);
      }
    }
    const g = t.gpu;
    if (g !== null && g.available && g.gpus.length > 0) {
      const cuda = g.cuda_version.length > 0 ? ', CUDA ' + g.cuda_version : '';
      lines.push(`GPU（驱动 ${g.driver_version}${cuda}）:`);
      for (const card of g.gpus) {
        const util = card.utilization_gpu_percent === null ? '-' : card.utilization_gpu_percent.toString() + '%';
        const mem = card.utilization_memory_percent === null ? '-' : card.utilization_memory_percent.toString() + '%';
        const temp = card.temperature_c === null ? '-' : card.temperature_c.toString() + 'C';
        lines.push(`  #${card.index} ${card.name}  利用率 ${util}  显存 ${mem} ` +
          `(${card.memory_used_mb}/${card.memory_total_mb}MB)  温度 ${temp}`);
      }
    }
    const n = t.npu;
    if (n !== null && n.available && n.npus.length > 0) {
      const cann = n.cann_version.length > 0 ? ', CANN ' + n.cann_version : '';
      lines.push(`NPU（驱动 ${n.driver_version}${cann}）:`);
      for (const chip of n.npus) {
        lines.push(`  #${chip.index} ${chip.name}  健康 ${chip.health}`);
      }
    }
    lines.push('（以上是应用监控轮询的缓存值，可能滞后数秒）');
    return this.aiClipToolText(lines.join('\n'));
  }

  // 容器列表：优先用 Docker 面板已拉到的缓存；为空则触发一次探测并等回执落地
  private async aiToolContainers(): Promise<string> {
    const t = this.activeTab;
    if (t.docker === null && t.sessionId !== '') {
      testNapi.quickDockerQuery(t.sessionId, true);
      const ok = await this.aiWaitReady((): boolean => this.activeTab.docker !== null, 5000);
      if (!ok) {
        return '尚未获取到 Docker 列表（本次探测超时，或该主机不可访问）。可改用 exec_command 执行 docker ps。';
      }
    }
    const d = this.activeTab.docker;
    if (d === null) {
      return '尚未获取到 Docker 列表。可改用 exec_command 执行 docker ps。';
    }
    if (!d.available) {
      return '该主机上没有可用的 Docker（未安装，或当前账号无权访问）。';
    }
    const lines: string[] = [];
    const compose = d.compose_available ? '（compose 可用）' : '';
    lines.push(`Docker ${d.version}${compose}   容器 ${d.containers.length} 个`);
    for (const c of d.containers) {
      let row = `- ${c.name}   ${c.image}   状态 ${c.state}/${c.status}`;
      if (c.ports.length > 0) {
        row += `   端口 ${c.ports}`;
      }
      if (c.stats !== null) {
        row += `   CPU ${c.stats.cpu_percent.toFixed(1)}%   内存 ${c.stats.memory_percent.toFixed(1)}% ` +
          `(${c.stats.memory_usage})   网络 ${c.stats.net_io}   块IO ${c.stats.block_io}   PID ${c.stats.pids}`;
      }
      lines.push(row);
    }
    return this.aiClipToolText(lines.join('\n'));
  }

  // 远端目录：只列文件面板**当前**目录。不接 path 参数是刻意的 —— 换目录要下发
  // quickSftpList 并改写用户正在看的列表，属于可见副作用；任意路径交给 exec_command 的 ls。
  private async aiToolRemoteDir(): Promise<string> {
    if (this.sftpEntries.length === 0 && this.activeTab.sessionId !== '') {
      this.sftpList();
      const ok = await this.aiWaitReady((): boolean => this.sftpEntries.length > 0, 5000);
      if (!ok) {
        return '尚未获取到目录列表（本次列举超时，或当前会话没有文件通道）。可改用 exec_command 执行 ls -la。';
      }
    }
    if (this.sftpEntries.length === 0) {
      return '尚未获取到目录列表。可改用 exec_command 执行 ls -la。';
    }
    const lines: string[] = [`目录 ${this.sftpPath}（共 ${this.sftpEntries.length} 项）`];
    for (const e of this.sftpEntries) {
      const kind = e.isDir ? 'DIR ' : 'FILE';
      lines.push(`${kind}  ${String(e.size)}  ${String(e.mtime)}  ${e.name}`);
    }
    return this.aiClipToolText(lines.join('\n'));
  }

  // AI 命令执行确认弹窗（设置 → AI 助手 →「执行前需确认」开启时）
  @Builder
  aiExecConfirmDialog() {
    DialogShell({
      title: 'AI 请求执行命令',
      panelWidth: 440,
      widthRatio: '90%',
      dialogOpacity: this.dialogOpacity,
      maskClosable: false,
      showClose: false,
      content: (): void => {
        this.aiExecConfirmBody();
      },
    })
  }

  @Builder
  aiExecConfirmBody() {
    Column({ space: SP_M }) {
      Text('AI 想在当前 SSH 主机上执行以下命令，是否允许？')
        .fontSize(FONT_S)
        .fontColor(T_TEXT_PRIMARY)
      Text(this.aiExecConfirmCmd)
        .fontSize(FONT_XS)
        .fontColor(T_ACCENT)
        .fontFamily('monospace')
        .width('100%')
        .padding(SP_M)
        .borderRadius(RAD_XS)
        .backgroundColor(T_INPUT_BG)
        .border({ width: 1, color: T_BORDER_STRONG })
      Row({ space: SP_S }) {
        Text('取消')
          .fontSize(FONT_S)
          .fontColor(T_TEXT_MUTED)
          .height(36)
          .textAlign(TextAlign.Center)
          .layoutWeight(1)
          .borderRadius(RAD_XS)
          .backgroundColor(T_BG_ELEVATED)
          .border({ width: 1, color: T_BORDER_STRONG })
          .onClick((): void => {
            if (this.aiExecConfirmResolver !== null) {
              this.aiExecConfirmResolver(false);
            }
          })
        Text('执行')
          .fontSize(FONT_S)
          .fontColor(Color.White)
          .height(36)
          .textAlign(TextAlign.Center)
          .layoutWeight(1)
          .borderRadius(RAD_XS)
          .backgroundColor(T_ACCENT)
          .onClick((): void => {
            if (this.aiExecConfirmResolver !== null) {
              this.aiExecConfirmResolver(true);
            }
          })
      }
      .width('100%')
      .margin({ top: SP_S })
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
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

  // ── 危险命令防火墙（拦截点：回车）─────────────────────────────────────────
  // 为什么拦「回车」而不是整行输入：终端里命令文本随敲键就发往远端 readline 了，
  // **只有回车会让它执行**。扣住回车 = 拦住执行；取消时再补一个 Ctrl+U 清掉远端那一行
  // （否则用户以为取消了，那行还挂在提示符上，下一次回车就执行了）。
  // 判定对象是本地还原的命令行（CmdLineTracker）；规则表在 model/Types.ets
  // （defaultDangerRules —— 可落盘、可被用户逐条开关与增删，界面见 view/DangerRulesDialog.ets）。
  @State guardEnabled: boolean = true;
  // 规则全表（含每条开关与自定义规则）。这里的初值只是兜底，loadTermPrefs 会用落盘那份覆盖
  @State dangerRules: DangerRule[] = defaultDangerRules();
  @State showDangerRules: boolean = false;   // 「危险规则」弹窗（插件中心 → 打开）
  @State guardCmd: string = '';        // 被拦下的命令（非空 = 有待确认的）
  @State guardLevel: string = 'warn';
  @State guardRule: string = '';
  @State guardWhy: string = '';
  @State guardInexact: boolean = false; // 该行经过行编辑，本地还原不完整
  @State guardCount: number = 0;        // 本次运行累计拦截次数
  private guardHeld: Uint8Array | null = null; // 被扣下的那次回车字节

  /**
   * 判定并（必要时）扣下这一次输入；返回 true 表示已拦下，调用方必须直接 return。
   *
   * 判定对象 = 本地命令行缓冲 + 本次载荷里的可打印字符（粘贴会一次送来整行），
   * 与 trackCdInput 用同一条可打印规则，尽量贴近远端真正会看到的那一行。
   */
  private guardIntercept(bytes: Uint8Array): boolean {
    if (!this.guardEnabled || this.guardCmd.length > 0 || bytes.indexOf(13) < 0) {
      return false;
    }
    const sid = this.activeTab.sessionId;
    if (sid.length === 0) {
      return false;
    }
    let line = this.cmdTracker.peek(sid);
    for (const b of bytes) {
      if (b >= 32 && b < 127) {
        line += String.fromCharCode(b);
      }
    }
    const edited = this.cmdTracker.edited(sid);
    // 规则表由页面持有（含用户逐条开关与自定义规则），引擎只负责按表判定
    const hit = DangerGuard.evaluate(line, edited, this.dangerRules);
    if (hit === null) {
      return false;
    }
    this.guardHeld = bytes;
    this.guardCmd = line;
    this.guardLevel = hit.level;
    this.guardRule = hit.rule;
    this.guardWhy = hit.why;
    this.guardInexact = edited;
    this.guardCount++;
    // 病历本 + 战报：记一次危险拦截（战报的「触发几次危险拦截」与病历本的拦截事件都靠它）
    OpsStore.recordGuard(this.opsHostOf(this.activeTab), hit.rule);
    // 拦截记入日志（与 SFTP 操作同一条时间线）＋ hilog 便于 hdc 侧追溯
    this.sftpLog('⛔ 拦截 [' + hit.rule + '] ' + line);
    hilog.warn(DOMAIN, 'guard', 'blocked rule=%{public}s cmd=%{public}s', hit.rule, line);
    return true;
  }

  private guardReset(): void {
    this.guardHeld = null;
    this.guardCmd = '';
    this.guardLevel = 'warn';
    this.guardRule = '';
    this.guardWhy = '';
    this.guardInexact = false;
  }

  /** 用户确认执行：把扣下的回车补发出去（统计也照常结算这一条） */
  private guardApprove(): void {
    const held = this.guardHeld;
    const cmd = this.guardCmd;
    this.guardReset();
    if (held === null) {
      return;
    }
    const sid = this.activeTab.sessionId;
    this.sftpLog('⚠ 已放行执行：' + cmd);
    hilog.warn(DOMAIN, 'guard', 'approved: %{public}s', cmd);
    this.cmdTracker.feed(sid, held);
    testNapi.quickWrite(sid, held);
  }

  /** 取消：清掉远端那一行，什么都不执行 */
  private guardReject(): void {
    const cmd = this.guardCmd;
    this.guardReset();
    const sid = this.activeTab.sessionId;
    this.sftpLog('✔ 已取消：' + cmd);
    try {
      // Ctrl+U（0x15）：kill line。远端那一行还挂在提示符上，必须清掉
      testNapi.quickWrite(sid, Uint8Array.of(21));
    } catch (e) {
      // 会话已断：远端那行也随之消失，无需处理
    }
    // 本地缓冲一并清掉：drop 只清状态、不把这条命令计入统计（它并没有执行）
    this.cmdTracker.drop(sid);
    this.cdBuf = '';
  }

  // 危险命令防护的开关现在只有插件中心「危险规则」一个入口（终端右键菜单那一项已撤），
  // 因此这里不再有「切换 + 提示」的包装函数：插件中心那一拨直接落到
  // setDangerGuardEnabled（见 Index.setPluginEnabled 里对 PLUGIN_DANGER_RULES 的分支）。

  // 统一的终端发送入口：cd 补全弹窗打开时拦截导航键操作弹窗，其余跟踪缓冲后写入 PTY
  private sendTermBytes(bytes: Uint8Array): void {
    // 回看中一有输入就回到实时区。放在最前面（含被 cd 补全弹窗拦截的按键）：
    // 任何按键都意味着「用户要操作当前提示符」，此时还停在历史视图里，
    // 新输出（包括刚敲的这条命令的回显与结果）会落在视口下方，既看不到也接着敲不了。
    // 终端底部角标那句「输入可返回实时」原先只是文案 —— 全项目搜不到任何
    // setViewOffset(0)，等于从没实现过，这里补上。
    if (this.frame.viewOffset > 0) {
      this.setViewOffset(0);
    }
    // Redis 直连：输入不进 native（没有远端 shell 做回显），
    // 交给 RESP 客户端自己行编辑并回显。位置在 cd 补全拦截之前 —— 那套是 shell 语义。
    const rtab = this.activeTab.redis;
    if (rtab !== null) {
      rtab.feedKeys(bytes);
      return;
    }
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
    // 诊断：提交一行时记下**应用实际送出的那一行**（JSON 转义 → 控制字符、全角空格、
    // 多余参数一眼可见）。为什么值得常驻：远端报「命令行上有垃圾」「参数不对」这类怪象时，
    // 第一件事就是确认应用到底送了什么 —— 有这行日志，一次复现就能分清是应用多发字节，
    // 还是远端自己的问题（例如 lrzsz 收到位置参数会直接报 garbage on commandline）。
    // 必须在 trackCdInput 之前取：它遇到回车就把缓冲清空。
    if (bytes.indexOf(13) >= 0 && this.cdBuf.length > 0) {
      // 拼出「这一行送出去的完整内容」：已缓冲的部分 + 本次载荷里的可打印字节
      // （与 trackCdInput 用同一条可打印规则，所以它与远端 shell 看到的行一致）
      let shown = this.cdBuf;
      for (const b of bytes) {
        if (b >= 32 && b < 127) {
          shown += String.fromCharCode(b);
        }
      }
      hilog.info(DOMAIN, 'quickcore', 'term line submit: %{public}s', JSON.stringify(shown));
      // 战报/病历本：这是**唯一**能拿到「整行命令」的地方（cd 补全等旁路不经这里）。
      // 数据层只落命令名（不含参数），并据此推断部署/重启事件 —— 隐私边界见 OpsStore 头注释
      OpsStore.recordCommand(this.opsHostOf(this.activeTab), shown);
    }
    // 危险命令防火墙：在回车生效前判定，命中就把这次输入扣下（见 guardIntercept）
    if (this.guardIntercept(bytes)) {
      return;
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
      if (segsToLine(sb[i]).includes(q)) {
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
        ctx.getFocusController().requestFocus(this.termAreaId());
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
    if (!this.uiPrefs.isReady()) {
      return;
    }
    try {
      this.uiPrefs.put('highlightRules', JSON.stringify(this.highlightRules));
      this.uiPrefs.flush();
    } catch (e) {
    }
    this.recomputeHl();
  }

  // 对当前帧逐行计算高亮区间（规则启用数 > 0 时才跑正则）
  private recomputeHl(): void {
    this.hlCache = [];
    // 迷你地图那份按文本缓存的区间也要一起作废：规则（含开关、改名改色）变了，
    // 旧区间不再成立，不清会拿旧颜色画条带
    this.minimapHlCache.clear();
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
    // 迷你地图开启时右缘那条带归它：条带更宽、映射方式也不同（居中而非贴底），
    // 这里直接转发 —— 触摸链路「按下 → 拖动 → 抬起」三处因此一行都不用改
    if (this.pluginOn(PLUGIN_MINIMAP)) {
      this.dragMinimapTo(y);
      return;
    }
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
      this.getUIContext().getFocusController().requestFocus(this.termAreaId());
      // 右缘条带（滚动条 / 迷你地图）：命中即进入拖动跳转。
      // 迷你地图开启时整条归它（46 宽 > 老的 26 容差），但走的仍是同一条
      // scrollbarDragging 通路 —— dragScrollbarTo 内部会转发到迷你地图的几何，
      // 于是 Move / Up 两个分支一行都不用改
      const edgeTol = this.pluginOn(PLUGIN_MINIMAP) ? this.minimapW() : 26;
      if (this.frame.scrollMax > 0 && x >= this.canvasW - edgeTol) {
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
    // 修饰键状态要在 clearStickyModifiers 之前取：粘滞 Ctrl 用完即撤，
    // 撤完再读就只剩 "C"，浮层会显示成「C」而不是「Ctrl+C」
    const castLabel = this.keyCastLabel(e);
    if (bytes.length > 0) {
      this.sendTermBytes(bytes);
      // 粘滞修饰键（按键栏上的 Ctrl/Alt）只作用一个键：软键盘这一下敲完就撤掉，
      // 否则它会一直挂着 —— 软键盘没有 up 事件来复位 ctrlDown
      this.clearStickyModifiers();
    }
    this.flashKeyCast(castLabel);
  }

  onTerminalResize(): void {
    if (!this.isTerminalActive() || !this.activeTab.connected) {
      return;
    }
    // Canvas 尚未完成首次布局/字体测量（仍为声明默认值）：跳过本次。
    // 快速连接时 session-created 可能早于 Canvas onAreaChange/onReady，
    // 若此时按 canvasW=800 计算，cols 会偏小约一半，导致内容「到中间就换行」。
    if (this.canvasW === 800 && this.cellW === 9.6) {
      // cellW 走 %{public}s：hilog 的 %f 会把参数挤错位（见下方 resize 日志的说明）
      hilog.info(DOMAIN, 'quickcore', 'resize skip: canvas not ready cw=%{public}d cellW=%{public}s',
        Math.round(this.canvasW), this.cellW.toFixed(2));
      return;
    }
    const cols = Math.max(20, Math.floor((this.canvasW - TERM_PAD_L * 2) / this.cellW));
    const rows = Math.max(8, Math.floor((this.canvasH - TERM_PAD_T) / this.cellH));
    const sid = this.activeTab.sessionId;
    const sizeKey = cols.toString() + 'x' + rows.toString();
    const sentKey = this.lastSizeBySid.get(sid);
    const vt = this.activeTab.vt;
    // 「前端网格仍与画布不一致」是必须下发的第二判据：新标签的 VtTerminal 恒为 80x24，
    // 若只按会话记去重，会话重连（PTY 回到默认尺寸、记录还在）也会被误判成「不用发」。
    const vtStale = vt !== null && (vt.getCols() !== cols || vt.getRows() !== rows);
    // 注意：字面量一律走 %{public}s 而不是 %{public}f —— 实测 hilog 的 %f 会被渲染成
    // 半个说明符（打出「}f」）并把后面的参数**整体错位**，那样的日志比没有还坏。
    hilog.info(DOMAIN, 'quickcore', 'resize cw=%{public}d ch=%{public}d cell=%{public}s cols=%{public}d rows=%{public}d sent=%{public}s vtStale=%{public}s',
      Math.round(this.canvasW), Math.round(this.canvasH),
      this.cellW.toFixed(2) + 'x' + this.cellH.toFixed(2), cols, rows,
      sentKey ?? '-', vtStale ? '1' : '0');
    // 本会话已按这个几何下发过、且网格也不落后：跳过（折叠/展开各触发两次 onAreaChange，
    // 若仅靠 300ms 时间节流，真正的高度变化帧会被第一次抢跑吞掉）
    if (sentKey === sizeKey && !vtStale) {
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
    testNapi.quickResize(sid, cols, rows);
    // 同步前端模拟器网格尺寸：否则 VtTerminal 恒为初始 80x24，
    // 后端 PTY 已是 canvas 实际列数，超 80 列内容被模拟器在 80 列处
    // 硬换行，视觉上「只显示左半边、右侧空白」。
    if (vt !== null) {
      vt.resize(cols, rows);
    }
    // 记录放在**真正下发之后**：被节流拦下的那次不算数，否则补发会被去重吃掉
    this.lastSizeBySid.set(sid, sizeKey);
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

        // 发送文件到远程：本地文件经 cliprdr 文件剪贴板推给远端（远端直接粘贴）
        Text('发送文件')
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
            this.rdpSendFiles();
          })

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

  // 证书内容体（实现见 view/RdpCertBodyView.ets）。
  // 必须经 @Builder 中转：DialogShell 的 content 是普通闭包，不是声明式构建上下文，
  // 在其中直接实例化自定义组件会抛 "class constructor cannot called without 'new'"，
  // 表现为弹窗渲染失败且点击「没有任何反应」。
  @Builder
  rdpCertBody() {
    RdpCertBodyView({
      hostPort: this.rdpProbe !== null ? (this.rdpProbe.host + ':' + this.rdpProbe.port) : '',
      riskText: (this.rdpProbe !== null && this.rdpProbe.riskFlags.length > 0)
        ? this.rdpProbe.riskFlags.join(' / ') : '',
      fingerprint: this.rdpProbe !== null ? this.rdpProbe.fingerprintSha256 : '',
      subject: (this.rdpProbe !== null && this.rdpProbe.subject.length > 0) ? this.rdpProbe.subject : '',
      onRespond: (accept: boolean): void => {
        this.rdpRespondCert(accept);
      },
    })
  }

  // 录制状态条已抽出（MVVM 整改 P3）：view/RecBarView.ets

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
      if (this.splitOn) {
        this.splitPanes()
      } else {
      Stack() {
        Canvas(this.context)
          .width('100%')
          .height('100%')
          // 画布默认透明（背景由内容区的 wallpaperTint 提供，壁纸/磨砂都靠它透出）；
          // 少数主题（Win98）的终端配色是为黑底设计的，而它的主题表面也是浅色，
          // 叠加后会「浅灰字画在浅灰底上」，故由该主题自己铺 T_TERM_BG
          .backgroundColor(this.themeSolidTerm() ? T_TERM_BG : Color.Transparent)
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
        // 拖拽落点提示：SFTP 条目拖到终端上方时给一圈强调色描边。
        // 触屏时手指会挡住落点，这圈边是唯一可靠的位置反馈；hitTestBehavior(None)
        // 保证它不吃任何触摸事件（否则会挡掉终端本身的划选与点击）
        if (this.sftpDropHot) {
          Column()
            .width('100%')
            .height('100%')
            .border({ width: 2, color: COL_ACCENT })
            .hitTestBehavior(HitTestMode.None)
        }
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
              .attributeModifier(INPUT_EDGE)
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
        this.termOverlays()
      }
      .width('100%')
      .layoutWeight(1)
      }

      // ── 触屏虚拟按键栏 ──
      // 放在画布**下方**：贴着软键盘弹出后所在的位置，拇指够得着；横向可滑，
      // 键位多于一屏时不必挤压。只在终端会话可用时出现（按键没有接收方时不显示）。
      // 键位表与默认值在 model/KeyBar.ets，设置页读同一张表
      if (this.pluginOn(PLUGIN_KEYBAR) && this.isTerminalActive() && this.activeTab.connected
        && !this.focusMode) {
        Scroll() {
          Row({ space: SP_XS }) {
            ForEach(parseKeyBarKeys(this.keyBarKeys), (k: KeyBarKey): void => {
              Text(k.label)
                .fontSize(FONT_XS)
                .fontColor(k.modifier === true
                  ? ((k.id === 'ctrl' ? this.ctrlSticky : this.altSticky) ? COL_ACCENT : COL_FG)
                  : COL_FG)
                .textAlign(TextAlign.Center)
                .height(30)
                .padding({ left: SP_M, right: SP_M })
                .borderRadius(RAD_XS)
                .backgroundColor(k.modifier === true
                  && (k.id === 'ctrl' ? this.ctrlSticky : this.altSticky)
                  ? withAlpha(COL_ACCENT, 30)
                  : withAlpha(COL_PANEL, 90))
                .border({ width: 1, color: withAlpha(COL_BORDER, 60) })
                .onClick((): void => {
                  this.keyBarSend(k);
                })
            }, (k: KeyBarKey): string => k.id + (k.modifier === true
              ? ((k.id === 'ctrl' ? this.ctrlSticky : this.altSticky) ? '|1' : '|0') : ''))
          }
          .padding({ left: SP_S, right: SP_S, top: SP_XS, bottom: SP_XS })
        }
        .scrollable(ScrollDirection.Horizontal)
        .scrollBar(BarState.Off)
        .width('100%')
        .height(38)
      }
    }
    .width('100%')
    // 文件模块折叠时终端画布向下扩展占满：内容保持顶部对齐，新日志继续向下滚动
    .height((this.sftpCollapsed ? 100 : this.terminalHeightPct) + '%')
    // 高度变化（折叠/展开/分隔条拖动收尾）平滑过渡
    .animation({ duration: DUR_PANEL, curve: CURVE_SCROLL })
    .backgroundColor(Color.Transparent) // 壁纸模式下透出蒙层与壁纸（画布自绘半透明背景）
    .border({ width: { bottom: 1 }, color: COL_BORDER })
  }

  // 路径工具条 / 目录树面板已抽出（MVVM 整改 P4）：
  //   view/SftpPathToolbar.ets  view/SftpTreePanel.ets

  // SFTP 文件面板已抽出（MVVM 整改 P4）：view/SftpFilePanel.ets
  // 行悬停高亮 hoveredName 随之移入组件（原先写页面 @State，鼠标每划过一行都会整页 diff）

  // 隧道配色与状态文案已抽出（MVVM 整改 P3）：
  //   model/remote/TunnelProtocol.ets  tunnelKindColorOf / tunnelStateColorOf / tunnelStateTextOf

  // ── 终端浮层：按键提示 + 专注模式退出入口 ────────────────────────────────
  // 两块画布各自调用：单窗格一次，分屏时只画在活动那格（见 splitPane 的调用条件）
  @Builder
  termOverlays() {
    // 按键浮层：贴在终端底部居中。用 position 而不是对齐容器，
    // 是因为终端 Stack 里其余浮层（搜索栏 / cd 补全）也是按坐标定位的
    if (this.keyCastAlpha > 0.01) {
      Row() {
        Text(this.keyCastText)
          .fontSize(FONT_M)
          .fontWeight(FontWeight.Medium)
          .fontColor(COL_FG)
          .maxLines(1)
      }
      .width(132)
      .justifyContent(FlexAlign.Center)
      .padding({ top: 6, bottom: 6 })
      .backgroundColor(withAlpha(COL_PANEL, 92))
      .borderRadius(RAD_S)
      .border({ width: 1, color: withAlpha(COL_ACCENT, 120) })
      .shadow({ radius: 12, color: withAlpha('#000000', 60), offsetX: 0, offsetY: 3 })
      .opacity(this.keyCastAlpha)
      .position({
        x: Math.max(8, this.canvasW / 2 - 66),
        y: Math.max(8, this.canvasH - 78)
      })
      .hitTestBehavior(HitTestMode.None)
    }
    // 专注模式的退出入口：标签栏此时已隐藏，没有这个按钮就只能靠杀进程
    if (this.focusMode) {
      Row({ space: SP_XS }) {
        Text('退出专注')
          .fontSize(FONT_XS)
          .fontColor(COL_FG)
      }
      .padding({ left: SP_M, right: SP_M, top: 6, bottom: 6 })
      .backgroundColor(withAlpha(COL_PANEL, 88))
      .borderRadius(RAD_S)
      .border({ width: 1, color: withAlpha(COL_BORDER, 80) })
      .position({ x: Math.max(8, this.canvasW - 104), y: 10 })
      .onClick((): void => {
        this.toggleFocusMode();
      })
    }
  }

  /** 专注模式：隐藏功能栏 / 两侧面板 / 标签栏 / 按键栏，终端铺满 */
  toggleFocusMode(): void {
    if (!this.focusMode && (!this.isTerminalActive() || !this.activeTab.connected)) {
      this.getUIContext().getPromptAction().showToast({ message: '请先连接会话' });
      return;
    }
    this.focusMode = !this.focusMode;
    // 画布尺寸变了：让 PTY 跟随新的行列数，否则铺满后内容仍按旧宽度换行
    setTimeout((): void => {
      this.onTerminalResize();
      this.draw();
      this.focusTermArea();
    }, 120);
  }

  // ── 分屏布局：左右两格 + 可拖动分隔条 ────────────────────────────────────
  @Builder
  splitPanes() {
    Row() {
      this.splitPane(0)
      // 分隔条：拖动改两格宽度占比。与终端/SFTP 之间那条水平条的交互保持一致
      Row()
        .width(8)
        .height('100%')
        .hoverEffect(HoverEffect.None)
        .backgroundColor(this.splitDividerHover ? '#4a90e255' : Color.Transparent)
        .onHover((isHover: boolean): void => {
          this.splitDividerHover = isHover;
          if (isHover) {
            cursorControl.setCursor(pointer.PointerStyle.RESIZE_LEFT_RIGHT);
          } else {
            cursorControl.restoreDefault();
          }
        })
        .gesture(PanGesture({ direction: PanDirection.Horizontal, distance: 4 })
          .onActionStart((_e: GestureEvent): void => {
            this.splitDragStart = this.splitRatio;
            cursorControl.setCursor(pointer.PointerStyle.RESIZE_LEFT_RIGHT);
          })
          .onActionUpdate((e: GestureEvent): void => {
            if (this.splitAreaW <= 0) {
              return;
            }
            const pct = this.splitDragStart + e.offsetX / this.splitAreaW * 100;
            // 20vh 以下会窄到连 20 列都排不下，索性把两端钳住
            this.splitRatio = Math.min(80, Math.max(20, pct));
          })
          .onActionEnd((_e: GestureEvent): void => {
            cursorControl.restoreDefault();
          })
          .onActionCancel((): void => {
            cursorControl.restoreDefault();
          }))
      this.splitPane(1)
    }
    .width('100%')
    .layoutWeight(1)
    .onAreaChange((_o: Area, n: Area): void => {
      this.splitAreaW = n.width as number;
    })
  }

  /**
   * 一格：画布 + 输入层。
   *
   * 两格结构完全一致，只有画布上下文、焦点 id 与归属标签由 idx 决定 ——
   * 分开写两套迟早出现「右边那格少接了一个手势」这种半残状态。
   */
  @Builder
  splitPane(idx: number) {
    Stack() {
      Canvas(idx === 0 ? this.context : this.context2)
        .width('100%')
        .height('100%')
        .backgroundColor(this.themeSolidTerm() ? T_TERM_BG : Color.Transparent)
        .onReady((): void => {
          this.applyTermPrefs();
        })
        .onAreaChange((_o: Area, n: Area): void => {
          this.splitW[idx] = n.width as number;
          this.splitH[idx] = n.height as number;
          const mine = idx === 0 ? this.splitLeftId : this.splitRightId;
          // 输入坐标换算读的是镜像尺寸，只有活动那格需要跟着变
          if (mine === this.activeTabId) {
            this.canvasW = this.splitW[idx];
            this.canvasH = this.splitH[idx];
          }
          this.scheduleSplitResize();
        })
      // 输入层：与单窗格那层同样的职责（划选 / 键盘 / 轴事件 / 上下文菜单），
      // 唯一的差别是每次交互前先把活动窗格切到自己
      Text('')
        .width('100%')
        .height('100%')
        .focusable(true)
        .id(idx === 0 ? 'terminal_area' : 'terminal_area_2')
        .onTouch((e: TouchEvent): void => {
          this.focusPane(idx);
          this.termTouch(e);
        })
        .onMouse((e: MouseEvent): void => {
          if (e.button === MouseButton.Right && e.action === MouseAction.Press) {
            this.focusPane(idx);
            this.menuOpenedAt = Date.now();
            this.menuMode = 'term';
            this.setMenuPos(e.windowX, e.windowY);
            this.reloadAiSettings();
            this.showTermMenu = true;
          }
          if (e.button === MouseButton.Middle && e.action === MouseAction.Press
            && this.pasteExtraShortcuts) {
            this.focusPane(idx);
            this.pasteToTerminal();
          }
        })
        .gesture(LongPressGesture({ duration: 400 })
          .onAction((g: GestureEvent): void => {
            this.focusPane(idx);
            // 滚动条拖动中不触发长按菜单（拖动时长按计时可能先到）
            if (this.scrollbarDragging) {
              return;
            }
            this.menuOpenedAt = Date.now();
            const p = this.gestureWindowPos(g);
            this.menuMode = 'term';
            this.setMenuPos(p[0], p[1]);
            this.reloadAiSettings();
            this.showTermMenu = true;
          }))
        .gesture(PanGesture({ fingers: 2, direction: PanDirection.Vertical, distance: 8 })
          .onActionStart((_e: GestureEvent): void => {
            this.focusPane(idx);
            this.scrollPanLast = 0;
          })
          .onActionUpdate((e: GestureEvent): void => {
            this.scrollByPixel(-(e.offsetY - this.scrollPanLast));
            this.scrollPanLast = e.offsetY;
          }))
        .onKeyPreIme((e: KeyEvent): boolean => {
          this.focusPane(idx);
          this.onKey(e);
          return true;
        })
        .onAxisEvent((event: AxisEvent): void => {
          this.focusPane(idx);
          this.onTermAxisEvent(event);
        })
      // 按键浮层只画在活动窗格：它描述的是「键盘现在发给谁」
      if (this.activeTabId === (idx === 0 ? this.splitLeftId : this.splitRightId)) {
        this.termOverlays()
      }
      // 非活动窗格压一条顶部提示边：两格都是终端时很容易忘了键盘在往哪一边发。
      // 它不接收事件，不会挡掉划选。
      if (this.activeTabId !== (idx === 0 ? this.splitLeftId : this.splitRightId)) {
        Column()
          .width('100%')
          .height('100%')
          .border({ width: { top: 2 }, color: withAlpha(COL_ACCENT, 70) })
          .hitTestBehavior(HitTestMode.None)
      }
    }
    .layoutWeight(idx === 0 ? this.splitRatio : 100 - this.splitRatio)
    .height('100%')
    .clip(true)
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
          SftpPathToolbar({
            fileTab: $fileTab,
            sftpCollapsed: $sftpCollapsed,
            sftpPath: this.sftpPath,
            onCopySelected: (): void => {
              this.copySelected();
            },
            onPaste: (): void => {
              this.pasteAction();
            },
            onGoUp: (): void => {
              this.sftpGoUp();
            },
            onUpload: (): void => {
              this.uploadAction();
            },
            selectedCount: this.selectedNames.length,
            onDownloadSelected: (): void => {
              this.downloadSelected();
            },
            onOpenTransfers: (): void => {
              this.openTransfers();
            },
            onRefresh: (): void => {
              this.sftpList();
            },
          })
          Row() {
          SftpTreePanel({
            nodes: $sftpTreeNodes,
            hoveredPath: $hoveredTree,
            currentPath: this.sftpPath,
            treeWidth: this.sftpTreeWidth,
            full: false,
            emptyHint: this.isTerminalActive() && this.activeTab.connected ? '加载中...' : '连接后自动加载',
            onNodeClick: (node: SftpTreeNode): void => {
              this.sftpTreeClick(node);
            },
            // 拖到终端 = cd 到该目录（树里只有目录）
            onSftpDrag: (phase: number, name: string, isDir: boolean, path: string,
              x: number, y: number): void => {
              this.onSftpDrag(phase, name, isDir, path, x, y);
            },
          })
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
          SftpFilePanel({
            fileTab: this.fileTab,
            // 拖到终端 = 插入远端路径（不回车）/ 拖目录 = cd 过去 / 拖出（没落在终端）= 直接下载
            onSftpDrag: (phase: number, name: string, isDir: boolean, path: string,
              x: number, y: number): void => {
              this.onSftpDrag(phase, name, isDir, path, x, y);
            },
            sftpLoading: this.sftpLoading,
            entryCount: this.sftpEntries.length,
            selectedCount: this.selectedNames.length,
            menuEntryName: this.fileMenuEntry === null ? '' : this.fileMenuEntry.name,
            hasFileMenuEntry: this.fileMenuEntry !== null,
            filesEmptyText: this.isTerminalActive() && this.activeTab.connected
              ? '目录为空或加载失败' : '连接后自动加载文件',
            uploading: this.uploading,
            uploadName: this.uploadName,
            uploadDone: this.uploadDone,
            uploadTotal: this.uploadTotal,
            downloading: this.downloading,
            downloadName: this.downloadName,
            downloadDone: this.downloadDone,
            downloadTotal: this.downloadTotal,
            favorites: this.favorites,
            tunnels: this.tunnels,
            activeTabId: this.activeTabId,
            currentPath: this.sftpPath,
            sftpDs: this.sftpDs,
            isSelected: (name: string): boolean => this.isSelected(name),
            onEntryTap: (e: SftpEntry): void => {
              this.entryTap(e);
            },
            onOpenFileMenu: (e: SftpEntry, x: number, y: number): void => {
              this.openFileMenu(e, x, y);
            },
            onOpenBlankMenu: (x: number, y: number): void => {
              this.openBlankMenu(x, y);
            },
            onToggleSelectAll: (): void => {
              this.toggleSelectAll();
            },
            onCancelUpload: (): void => {
              this.cancelUpload();
            },
            onCancelDownload: (): void => {
              this.cancelDownload();
            },
            onOpenTunnelDialog: (): void => {
              this.openTunnelDialog();
            },
            onStopAllTunnels: (): void => {
              this.stopAllTunnels();
            },
            onOpenFavorite: (p: string): void => {
              this.sftpOpenFavorite(p);
            },
            onRemoveFavorite: (p: string): void => {
              this.sftpRemoveFavorite(p);
            },
          })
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

  // ── 从其他终端工具导入（Rust 只解析，合并落盘在这里）─────────────────
  // 入口：会话栏「导入连接」→ ImportSessionsDialog。解析在 core/importer（Native 侧），
  // 本文件只负责把它交回来的行走进 SessionStore —— Rust 侧的 redb 连接表没有代码读。
  openImportSessions(): void {
    const keys: string[] = [];
    for (const s of this.sessions) {
      keys.push(s.host + '|' + s.user + '|' + s.port);
    }
    this.importExistingKeys = keys;
    this.showImportSessions = true;
  }

  /**
   * 合并导入行：同 host + user + port 的覆盖非敏感字段，敏感字段（密码 / 密钥 / 口令）
   * 一律沿用旧值 —— Xshell / SecureCRT 的加密口令没有解，导入项里这些字段恒为空，
   * 照搬覆盖会让用户下次连接才发现密码没了。
   *
   * 覆盖时**就地改已有对象**而不是 new 一个：Session 有 80+ 字段（字符集、代理、
   * 跳板机、RDP/VNC 参数、隧道…），导入源里没有这些，新建等于把它们全清成默认值。
   */
  applyImportedSessions(rows: ImportedRow[]): void {
    if (rows.length === 0) {
      return;
    }
    const merged = this.sessions.slice();
    let added = 0;
    let updated = 0;
    for (const row of rows) {
      const idx = merged.findIndex((s: Session): boolean => s.host === row.host
        && s.user === row.user && s.port === row.port.toString());
      if (idx >= 0) {
        const target = merged[idx];
        if (row.name !== '') {
          target.name = row.name;
        }
        target.host = row.host;
        target.port = row.port.toString();
        target.user = row.user;
        if (row.auth !== '') {
          target.auth = row.auth;
        }
        // 分组与备注同理：导入项里为空就说明来源文件没有这个信息
        // （FinalShell 的单文件导出只有 parent_id，拿不到文件夹名），
        // 这时保留旧值，别把用户手工归的组清掉
        if (row.group !== '') {
          target.group = row.group;
        }
        if (row.note !== '') {
          target.note = row.note;
        }
        updated++;
      } else {
        const created = new Session();
        created.id = Session.newId();
        created.proto = row.proto !== '' ? row.proto : 'ssh';
        created.name = row.name !== '' ? row.name : row.host;
        created.host = row.host;
        created.port = row.port.toString();
        created.user = row.user;
        created.auth = row.auth !== '' ? row.auth : 'password';
        created.group = row.group;
        created.note = row.note;
        merged.push(created);
        added++;
      }
      // 分组：导入项里的 group 是 group_path 用 '/' 拼成的完整路径，
      // 作为分组名直接展示，避免两个父分组下的同名子分组撞在一起
      if (row.group !== '' && !this.extraGroups.includes(row.group)) {
        this.extraGroups.push(row.group);
      }
    }
    this.sessions = merged;
    // 覆盖会就地改对象，已打开标签页手里的引用仍有效
    this.syncTabsSession();
    this.saveAll();
    this.getUIContext().getPromptAction().showToast({
      message: '导入完成：新增 ' + added + '，覆盖 ' + updated
    });
  }

  // ── 配置迁移（隔空传送「一抓一放」）────────────────────────────────────────
  // 一期只迁「工作配置」：会话 / 分组 / 命令片段 / SFTP 收藏 / 文本高亮规则。
  // 主题、壁纸、插件开关、按键栏、录制与传输记录都是**设备级偏好**，按约定一律不动
  // （换了设备本就该用本机的观感，覆盖过去反而是破坏）。
  //
  // 通道：Share Kit 隔空传送（gesturesShare 发出、dataReceive 沙箱接收），另留一条
  // 「从文件导入」的兜底 —— 对端没装应用、或本机不支持隔空传送时，配置包（一个密文文件）
  // 仍可经任意方式传过来再导入。

  /** 打包版本：与 AppScope/app.json5 的 versionName 一致（单一来源见 model/Version.ets） */
  private migrationAppVersion(): string {
    return APP_VERSION;
  }

  /**
   * ISO 时间 → 本地「YYYY-MM-DD HH:mm」。
   * `toISOString()` 是 UTC，直接截字符串会差一个时区（东八区差 8 小时），
   * 报告里显示成「8 小时前导出」会让人以为配置包不对。
   */
  private migrationLocalTime(iso: string): string {
    const d = new Date(iso);
    if (isNaN(d.getTime())) {
      return iso;
    }
    const p2 = (n: number): string => n < 10 ? '0' + n.toString() : n.toString();
    return d.getFullYear().toString() + '-' + p2(d.getMonth() + 1) + '-' + p2(d.getDate())
      + ' ' + p2(d.getHours()) + ':' + p2(d.getMinutes());
  }

  /** 沙箱目录（不存在就建）：outbox 放生成的包，inbox 是对端投过来的落点 */
  private migrationDir(sub: string): string {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    const dir = ctx.filesDir + '/migration/' + sub;
    try {
      fs.mkdirSync(dir, true);
    } catch (e) {
      // 目录已存在会抛：忽略
    }
    return dir;
  }

  /** 能力探测：不支持时界面只留文件通道 */
  private detectMigrationCapability(): boolean {
    try {
      const ok = canIUse('SystemCapability.Collaboration.HarmonyShare');
      // 留痕：这条决定界面给不给「抓取/接收」两个动作，排障时第一眼要看的就是它
      hilog.info(DOMAIN, 'quickcore', 'migration share kit: %{public}s', String(ok));
      return ok;
    } catch (e) {
      hilog.error(DOMAIN, 'quickcore', 'migration canIUse err');
      return false;
    }
  }

  /**
   * 当前窗口 id。平板 / 2in1 是多窗口形态：Share Kit 的事件注册**必须**带 windowId，
   * 否则回调可能落到非当前窗口（官方在 off 的说明里也建议这类设备一律带 windowId 注册）。
   */
  private async migrationWindow(): Promise<number> {
    if (this.migrationWindowId >= 0) {
      return this.migrationWindowId;
    }
    try {
      const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const win = await window.getLastWindow(ctx);
      this.migrationWindowId = win.getWindowProperties().id;
      return this.migrationWindowId;
    } catch (e) {
      hilog.error(DOMAIN, 'quickcore', 'migration window err');
      return -1;
    }
  }

  /** 本机设备名：包上带来源，对端导入后能看出「这份配置是谁给的」 */
  private migrationDeviceName(): string {
    try {
      const name = deviceInfo.marketName;
      return name.length > 0 ? name : deviceInfo.deviceType;
    } catch (e) {
      return '未知设备';
    }
  }

  /**
   * 生成配置包：收集 → 加密 → 落沙箱。
   *
   * 之所以先「生成」再「发送」，是因为手势回调有 **3 秒铁律**（官方：收到回调后必须尽快
   * 调 share()，超时即失败）。加密是异步的、还要遍历全部会话，绝不能放在回调里 ——
   * 回调只组装 SharedData 直接发。
   */
  async buildMigrationPack(): Promise<void> {
    if (this.migrationBusy) {
      return;
    }
    if (this.migrationPass.length < 6) {
      this.migrationStatus = '口令至少 6 位';
      return;
    }
    this.migrationBusy = true;
    this.migrationStatus = '正在生成配置包...';
    this.migrationReport = '';
    try {
      const payload: MigrationPayload = {
        kind: MIGRATION_KIND,
        version: MIGRATION_VERSION,
        exportedAt: new Date().toISOString(),
        appVersion: this.migrationAppVersion(),
        fromDevice: this.migrationDeviceName(),
        // 会话按持久化形态序列化（与「导出连接」同一套字段），解出后交 Session.fromObject 还原
        sessions: JSON.parse(JSON.stringify(this.sessions)) as object[],
        extraGroups: this.extraGroups,
        snippets: this.snippets,
        favorites: this.favorites,
        highlightRules: this.highlightRules,
      };
      const text = await MigrationCrypto.seal(JSON.stringify(payload), this.migrationPass,
        payload.fromDevice, payload.appVersion);
      // 固定文件名（覆盖写）：常驻抓取会反复刷新，用时间戳命名会让 outbox 越堆越多
      const path = this.migrationDir('outbox') + '/quickterm-config' + MIGRATION_SUFFIX;
      const file = fs.openSync(path, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
      fs.writeSync(file.fd, text);
      fs.closeSync(file);
      this.migrationPackPath = path;
      this.migrationPackDirty = false;
      this.migrationPackInfo = this.sessions.length.toString() + ' 个会话 · '
        + this.snippets.length.toString() + ' 条片段 · '
        + this.favorites.length.toString() + ' 个收藏 · '
        + this.highlightRules.length.toString() + ' 条高亮规则';
      this.migrationStatus = '配置包已就绪：现在做「抓取」手势，再对另一台设备放手';
    } catch (e) {
      hilog.error(DOMAIN, 'quickcore', 'build migration pack err: %{public}s', JSON.stringify(e));
      this.migrationStatus = '生成配置包失败';
      this.migrationPackPath = '';
    }
    this.migrationBusy = false;
  }

  /**
   * 常驻抓取开关（设置 → 隔空传送 →「主界面直接抓放」，默认开）。
   *
   * 开关只决定「监听是否常驻」；配置包不再需要用户操心：口令是内置常量，
   * 抓取那一刻若发现配置变了就当场重建（见 shareMigrationPack）。
   */
  private setMigrationGrabGlobal(on: boolean): void {
    this.migrationGrabGlobal = on;
    this.saveTermPrefs();
    // 留痕：常驻开关决定「离开本页后监听是否保留」，排障时一眼可辨
    hilog.info(DOMAIN, 'quickcore', 'migration grab global=%{public}s', String(on));
    if (on) {
      this.buildMigrationPack();
      this.armMigration();
      this.migrationStatus = '已开启：主界面直接做抓取手势即可（每次抓取都用最新配置）';
    } else {
      this.stopMigrationAll();
      this.migrationStatus = '已关闭常驻抓取：请在本页做抓取手势';
    }
  }

  /**
   * 配置变更后把配置包标记为「待重建」（2 秒防抖）。
   * 但真正保证「每次抓取都是最新配置」的不是这个定时器 —— 抓取那一刻还会再查一次这个
   * 标记（见 shareMigrationPack），标记仍为脏就当场重建。
   */
  private scheduleMigrationPackRefresh(): void {
    if (!this.migrationGrabGlobal) {
      return;
    }
    this.migrationPackDirty = true;
    if (this.migrationRefreshTimer !== -1) {
      clearTimeout(this.migrationRefreshTimer);
    }
    this.migrationRefreshTimer = setTimeout((): void => {
      this.migrationRefreshTimer = -1;
      this.buildMigrationPack();
    }, 2000);
  }

  /**
   * 进入「配置迁移」页就自动挂上监听（面板 aboutToAppear 调）。
   *
   * 为什么必须**自动**注册：隔空传送是系统级手势 —— 抓取时系统向前台窗口要「可分享的内容」，
   * 没人应答就弹「内容不支持分享」。所以「先点按钮再抓」是错的设计（实测踩到：
   * CollaborationFwk 日志报 `focusWin have no publish listener`，随后
   * OneHopNotifyConnectFailed errorCode 1224，用户侧看到的就是那句含糊提示）。
   *
   * 发送侧**即使还没生成配置包也要挂着**：这样抓取时至少能走 reject(NO_CONTENT_ERROR)，
   * 系统会提示「没有可分享的内容」，而不是让人以为这个功能不支持。
   */
  async armMigration(): Promise<void> {
    if (!this.migrationCanGesture) {
      return;
    }
    const winId = await this.migrationWindow();
    if (winId < 0) {
      this.migrationStatus = '取窗口信息失败，无法注册隔空传送';
      return;
    }
    this.registerMigrationSend(winId);
    this.registerMigrationRecv(winId);
  }

  /**
   * 离开「配置迁移」页时撤掉监听。
   * 常驻模式下**不撤** —— 那正是「主界面直接抓放」的前提。
   */
  private disarmMigration(): void {
    if (this.migrationGrabGlobal) {
      return;
    }
    this.stopMigrationAll();
  }

  /** 注册手势发送（幂等：已挂则跳过，否则一次手势会触发两个回调、重复发送） */
  private registerMigrationSend(winId: number): void {
    if (this.migrationSendActive) {
      return;
    }
    // 显式声明配置对象并留档：on 有「带 capability」和「不带」两个重载，传对象字面量
    // ArkTS 推断不出走哪个；且 off 必须传回同一份
    this.migrationSendCap = { windowId: winId };
    try {
      harmonyShare.on('gesturesShare', this.migrationSendCap,
        (target: harmonyShare.SharableTarget): void => {
          this.shareMigrationPack(target);
        });
      this.migrationSendActive = true;
      // 留痕：这里的 windowId 必须与系统查询时用的那个一致（平板 / 2in1 绑错就收不到回调）
      hilog.info(DOMAIN, 'quickcore', 'migration send armed win=%{public}d pid-ok',
        winId);
      this.migrationStatus = this.migrationPackPath === ''
        ? '已就绪：填写传输口令即自动生成配置包，随后做抓取手势'
        : '已就绪：现在做「抓取」手势，再对另一台设备放手';
    } catch (e) {
      hilog.error(DOMAIN, 'quickcore', 'migration send register err: %{public}s', JSON.stringify(e));
      this.migrationStatus = '注册隔空传送失败';
    }
  }

  /** 手动暂停 / 恢复抓取发送（进页面已自动挂上，这里只给用户一个临时开关） */
  async toggleMigrationSend(): Promise<void> {
    if (this.migrationSendActive) {
      this.stopMigrationSend('已暂停抓取发送');
      return;
    }
    const winId = await this.migrationWindow();
    if (winId < 0) {
      this.migrationStatus = '取窗口信息失败，无法注册隔空传送';
      return;
    }
    this.registerMigrationSend(winId);
  }

  private stopMigrationSend(status: string): void {
    try {
      harmonyShare.off('gesturesShare', this.migrationSendCap);
      hilog.info(DOMAIN, 'quickcore', 'migration send disarmed');
    } catch (e) {
      // 未注册时 off 会抛：忽略
    }
    this.migrationSendActive = false;
    if (status.length > 0) {
      this.migrationStatus = status;
    }
  }

  /**
   * 手势回调：**只组装并发送**，不做任何耗时动作（3 秒铁律）。
   * 包还没生成时用 reject 明确告知「当前没有可分享的内容」，而不是静默失败。
   */
  private shareMigrationPack(target: harmonyShare.SharableTarget): void {
    hilog.info(DOMAIN, 'quickcore', 'migration gesture: dirty=%{public}s pack=%{public}s',
      String(this.migrationPackDirty), this.migrationPackPath.length > 0 ? 'ready' : 'none');
    if (this.migrationPackDirty) {
      // 抓取瞬间重建：这样「每次抓取都是最新配置」不依赖任何定时器。
      // 官方要求回调里尽快调 share（3 秒内），而加密 23KB 是毫秒级，这一跳是安全的；
      // 万一重建失败，退回已有的旧包（有包总比没有强）。
      this.buildMigrationPack().then((): void => {
        this.sharePackNow(target);
      }).catch((): void => {
        this.sharePackNow(target);
      });
      return;
    }
    this.sharePackNow(target);
  }

  /** 真正发包（不含重建）：没包时回 NO_CONTENT，让系统给出明确提示而不是含糊的「不支持」 */
  private sharePackNow(target: harmonyShare.SharableTarget): void {
    const path = this.migrationPackPath;
    if (path === '') {
      // 明确回一个「没有内容」让系统提示，别让用户看到那句含糊的「内容不支持分享」
      target.reject(harmonyShare.SharableErrorCode.NO_CONTENT_ERROR).catch((): void => {
      });
      this.migrationStatus = '配置包还没就绪：稍等一两秒后再抓一次即可（会自动生成）';
      return;
    }
    // 先备好卡片图再发：图是按壁纸色现场画的 PNG（毫秒级），失败就不带图发（有降级）
    this.buildMigrationCardImage().then((card: string): void => {
      this.doSharePack(target, path, card);
    }).catch((): void => {
      this.doSharePack(target, path, '');
    });
  }

  /** 组装并发送卡片（不含重建与画图） */
  private doSharePack(target: harmonyShare.SharableTarget, path: string, card: string): void {
    try {
      const record: systemShare.SharedRecord = {
        utd: 'general.file',
        uri: fileUri.getUriFromPath(path),
        // 隔空传送的卡片：系统按 title / description / thumbnailUri 三者的有无套用不同模板
        // （纯图 / 沉浸大卡 / 白卡上下），**布局与配色由系统定**，应用只能给这三样内容。
        // 所以「自定义卡片」实际就是自定义这里：标题写是什么、描述写对端怎么接。
        title: 'QuickTerm 配置',
        // 只报会话数（片段/收藏/高亮规则不进卡片：卡片放不下，也没有决策价值）
        description: this.sessions.length.toString() + ' 个会话（对端只新增，不覆盖）',
      };
      if (card.length > 0) {
        // 有图才走沉浸式大卡模板；无图时系统按文件类型给默认图标（白卡）
        record.thumbnailUri = fileUri.getUriFromPath(card);
      }
      target.share(new systemShare.SharedData(record))
        .then((): void => {
          hilog.info(DOMAIN, 'quickcore', 'migration share requested ok card=%{public}s',
            card.length > 0 ? 'yes' : 'no');
          this.migrationStatus = '配置包已发出，等待对端导入';
        })
        .catch((_e: BusinessError): void => {
          hilog.error(DOMAIN, 'quickcore', 'migration share failed');
          this.migrationStatus = '发送失败';
        });
    } catch (e) {
      hilog.error(DOMAIN, 'quickcore', 'migration share err: %{public}s', JSON.stringify(e));
      target.reject(harmonyShare.SharableErrorCode.DOWNLOAD_ERROR).catch((): void => {
      });
    }
  }

  /**
   * 生成卡片图：**每次抓取随机抽一个壁纸预设**（纯色 / 渐变那批），按它的配色画一张小 PNG。
   *
   * 为什么自己画而不是用现成图片：卡片图要经 thumbnailUri 传沙箱文件 URI，而我们没有随包
   * 预置的品牌图；用壁纸预设现画还有个好处 —— 卡片颜色与用户本机观感同源，且每次抓取都不一样。
   * 画布走 drawing.Canvas（与本项目大盘快照同一套），避免直接写像素时的 BGRA/RGBA 通道歧义。
   */
  private async buildMigrationCardImage(): Promise<string> {
    if (WALLPAPER_PRESETS.length === 0) {
      return '';
    }
    const preset = WALLPAPER_PRESETS[Math.floor(Math.random() * WALLPAPER_PRESETS.length)];
    const w = 360;
    const h = 240;
    const pm = image.createPixelMapSync({
      size: { width: w, height: h },
      pixelFormat: image.PixelMapFormat.RGBA_8888,
      editable: true,
    });
    try {
      const c0 = this.migrationRgbOf(preset.stops.length > 0 ? String(preset.stops[0][0]) : preset.base);
      const c1 = this.migrationRgbOf(preset.stops.length > 0
        ? String(preset.stops[preset.stops.length - 1][0]) : preset.base);
      // 直接写像素（不经画布）：本平台像素序是 **BGRA**，与本项目读像素时的约定一致
      // （见 extractDominantFrom 的注释），而且 image 文档也明确要求写入缓冲必须是 BGRA_8888。
      // 之前用 drawing.Canvas ＋ Brush 画出来是一张灰白图 —— 那条路没生效，别再走。
      const buf = new ArrayBuffer(w * h * 4);
      const u8 = new Uint8Array(buf);
      for (let y = 0; y < h; y++) {
        const t = h > 1 ? y / (h - 1) : 0;
        const r = Math.round(c0[0] + (c1[0] - c0[0]) * t);
        const g = Math.round(c0[1] + (c1[1] - c0[1]) * t);
        const b = Math.round(c0[2] + (c1[2] - c0[2]) * t);
        for (let x = 0; x < w; x++) {
          const i = (y * w + x) * 4;
          u8[i] = b;
          u8[i + 1] = g;
          u8[i + 2] = r;
          u8[i + 3] = 255;
        }
      }
      pm.writeBufferToPixelsSync(buf);
    } catch (e) {
      hilog.error(DOMAIN, 'quickcore', 'migration card fill err');
    }
    const path = this.migrationDir('card') + '/card-' + Date.now().toString() + '.png';
    try {
      const file = fs.openSync(path, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
      await image.createImagePacker().packToFile(pm, file.fd, { format: 'image/png', quality: 90 });
      fs.closeSync(file);
      await pm.release();
      return path;
    } catch (e) {
      hilog.error(DOMAIN, 'quickcore', 'migration card pack err');
      try {
        await pm.release();
      } catch (err) {
      }
      return '';
    }
  }

  /** '#RRGGBB' / '#AARRGGBB' → [r, g, b]（brush 要分开的分量） */
  private migrationRgbOf(hex: string): number[] {
    const s = hex.charAt(0) === '#' ? hex.substring(1) : hex;
    const body = s.length > 6 ? s.substring(s.length - 6) : s;
    if (body.length < 6) {
      return [40, 44, 52];
    }
    return [
      Number.parseInt(body.substring(0, 2), 16),
      Number.parseInt(body.substring(2, 4), 16),
      Number.parseInt(body.substring(4, 6), 16),
    ];
  }

  /** 接收开关：注册沙箱接收（落点固定为 migration/inbox）；幂等 */
  async toggleMigrationRecv(): Promise<void> {
    if (this.migrationRecvActive) {
      this.stopMigrationRecv('已停止接收');
      return;
    }
    const winId = await this.migrationWindow();
    if (winId < 0) {
      this.migrationStatus = '取窗口信息失败，无法注册接收';
      return;
    }
    this.registerMigrationRecv(winId);
  }

  /** 注册沙箱接收（幂等：已挂则跳过） */
  private registerMigrationRecv(winId: number): void {
    if (this.migrationRecvActive) {
      return;
    }
    const inbox = this.migrationDir('inbox');
    this.migrationRecvCap = {
      windowId: winId,
      // 只声明「通用文件 / 1 个」：迁移包就是一个文件，收多了反而要挑
      capabilities: [{ utd: 'general.file', maxSupportedCount: 1 }],
    };
    try {
      harmonyShare.on('dataReceive', this.migrationRecvCap,
        (target: harmonyShare.ReceivableTarget): void => {
          // 这一行能证明「系统的投递确实落到了本应用」——排障时第一眼看它
          hilog.info(DOMAIN, 'quickcore', 'dataReceive callback');
          // 目录必须**已存在**（Share Kit 只负责授权与投递）；结束后它会自动回收该目录授权
          target.receive(inbox, {
            onDataReceived: (_data: systemShare.SharedData): void => {
              // 稍等一下再读：文件按「inbox 里最新的那个」找，不解析对端给的 URI 形态
              setTimeout((): void => {
                this.onMigrationFileArrived();
              }, 500);
            },
            onResult: (code: harmonyShare.ShareResultCode): void => {
              hilog.info(DOMAIN, 'quickcore', 'dataReceive result code=%{public}d', code);
              if (code !== harmonyShare.ShareResultCode.SHARE_SUCCESS) {
                this.migrationStatus = '接收未完成（code ' + code.toString() + '）';
              }
            },
          }).catch((e: BusinessError): void => {
            // 接收本身失败（目录不存在 / 未授权 / 已被对端取消）：把原因留下来
            hilog.error(DOMAIN, 'quickcore', 'receive() failed %{public}d', e.code);
            this.migrationStatus = '接收失败（code ' + e.code.toString() + '）';
          });
        });
      this.migrationRecvActive = true;
      hilog.info(DOMAIN, 'quickcore', 'migration recv armed win=%{public}d', winId);
    } catch (e) {
      hilog.error(DOMAIN, 'quickcore', 'migration recv register err: %{public}s', JSON.stringify(e));
      this.migrationStatus = '注册接收失败';
    }
  }

  private stopMigrationRecv(status: string): void {
    try {
      harmonyShare.off('dataReceive', this.migrationRecvCap);
      hilog.info(DOMAIN, 'quickcore', 'migration recv disarmed');
    } catch (e) {
      // 未注册时 off 会抛：忽略
    }
    this.migrationRecvActive = false;
    if (status.length > 0) {
      this.migrationStatus = status;
    }
  }

  /** 收尾：不留监听（残留监听会与其它应用的碰一碰 / 隔空传送冲突） */
  private stopMigrationAll(): void {
    if (this.migrationSendActive) {
      this.stopMigrationSend('');
    }
    if (this.migrationRecvActive) {
      this.stopMigrationRecv('');
    }
  }

  /** inbox 里最新的文件（刚投过来的那个） */
  private newestInboxFile(): string {
    const dir = this.migrationDir('inbox');
    let best = '';
    let bestTime = -1;
    try {
      const names = fs.listFileSync(dir);
      for (const n of names) {
        const p = dir + '/' + n;
        const st = fs.statSync(p);
        if (st.mtime > bestTime) {
          bestTime = st.mtime;
          best = p;
        }
      }
    } catch (e) {
      return '';
    }
    return best;
  }

  private onMigrationFileArrived(): void {
    const path = this.newestInboxFile();
    if (path.length === 0) {
      this.migrationStatus = '收到投递事件，但沙箱里没有文件';
      return;
    }
    this.migrationLastFile = path;
    if (this.migrationPass.length < 6) {
      this.migrationStatus = '已收到配置包，请填写传输口令后重新导入（从文件导入 → 选最近这个包）';
      return;
    }
    this.importMigrationFile(path);
  }

  /** 选文件导入：对端没装应用 / 本机不支持隔空传送时的兜底通道 */
  private importMigrationFromPicker(): void {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    const pk = new picker.DocumentViewPicker(ctx);
    const opts = new picker.DocumentSelectOptions();
    opts.fileSuffixFilters = [MIGRATION_SUFFIX, '.json'];
    pk.select(opts).then((uris: Array<string>): void => {
      if (uris.length === 0) {
        return; // 用户取消
      }
      this.importMigrationFile(uris[0]);
    }).catch((_e: BusinessError): void => {
      this.migrationStatus = '打开文件选择器失败';
    });
  }

  /**
   * 导入配置包：解密 → **只新增**合并 → 落盘 → 报告。
   * 口令错会在解密时抛（GCM 认证失败），这里统一翻成一句话，不把底层异常抛给用户。
   */
  async importMigrationFile(path: string): Promise<void> {
    if (this.migrationBusy) {
      return;
    }
    if (path.length === 0) {
      this.migrationStatus = '没有可导入的配置包';
      return;
    }
    if (this.migrationPass.length < 6) {
      this.migrationStatus = '请先填写传输口令（至少 6 位）';
      return;
    }
    this.migrationBusy = true;
    this.migrationStatus = '正在解密配置包...';
    try {
      const file = fs.openSync(path, fs.OpenMode.READ_ONLY);
      const stat = fs.statSync(file.fd);
      const buf = new ArrayBuffer(stat.size);
      fs.readSync(file.fd, buf);
      fs.closeSync(file.fd);
      const text = this.decoder.decodeToString(new Uint8Array(buf));
      const payloadJson = await MigrationCrypto.open(text, this.migrationPass);
      const payload = JSON.parse(payloadJson) as MigrationPayload;
      this.migrationReport = this.applyMigrationPayload(payload);
      this.migrationStatus = '导入完成';
    } catch (e) {
      hilog.error(DOMAIN, 'quickcore', 'migration import err: %{public}s', JSON.stringify(e));
      this.migrationStatus = '导入失败：口令不对，或文件不是有效的配置包';
    }
    this.migrationBusy = false;
  }

  /**
   * 应用迁移载荷：**只新增，绝不覆盖**。
   *
   * 判重口径见 model/migration/MigrationBundle：id 相同跳过；id 不同但
   * name+host+port+user 四项全同也跳过。后一条必须有 —— id 是各设备自己生成的 UUID，
   * 同一台服务器在两边是两条不同 id 的记录，只按 id 判等于不判，迁一次就多一份重复。
   */
  private applyMigrationPayload(p: MigrationPayload): string {
    const rawSessions = Array.isArray(p.sessions) ? p.sessions : [];
    const incoming: Session[] = [];
    for (const item of rawSessions) {
      incoming.push(Session.fromObject(item as Record<string, Object>));
    }
    const sm: MergeOutcome<Session> = mergeSessions(this.sessions, incoming);
    const snippetM = mergeSnippets(this.snippets,
      Array.isArray(p.snippets) ? p.snippets : []);
    const favM = mergeFavorites(this.favorites,
      Array.isArray(p.favorites) ? p.favorites : []);
    const ruleM = mergeHighlightRules(this.highlightRules,
      Array.isArray(p.highlightRules) ? p.highlightRules : []);
    const incomingGroups = Array.isArray(p.extraGroups) ? p.extraGroups : [];

    const sessionsBefore = this.sessions.length;
    this.sessions = this.sessions.concat(sm.added);
    this.extraGroups = mergeGroups(this.extraGroups, incomingGroups);
    if (snippetM.added.length > 0) {
      this.snippets = this.snippets.concat(snippetM.added);
      this.saveSnippets();
    }
    if (favM.added.length > 0) {
      this.favorites = this.favorites.concat(favM.added);
      this.saveFavorites();
    }
    if (ruleM.added.length > 0) {
      this.highlightRules = this.highlightRules.concat(ruleM.added);
      this.saveHighlightRules();
    }
    // 会话与分组一起落盘；已打开的标签页要跟着换到新实例
    this.syncTabsSession();
    this.saveAll();

    const from = p.fromDevice.length > 0 ? p.fromDevice : '未知设备';
    const when = this.migrationLocalTime(p.exportedAt);
    let report = '来自 ' + from + '（' + when + ' 导出）\n';
    report += '新增：会话 ' + sm.added.length.toString()
      + ' / 片段 ' + snippetM.added.length.toString()
      + ' / 收藏 ' + favM.added.length.toString()
      + ' / 高亮 ' + ruleM.added.length.toString();
    const skippedTotal = sm.skipped + snippetM.skipped + favM.skipped + ruleM.skipped;
    if (skippedTotal > 0) {
      report += '\n跳过已存在：会话 ' + sm.skipped.toString()
        + ' / 片段 ' + snippetM.skipped.toString()
        + ' / 收藏 ' + favM.skipped.toString()
        + ' / 高亮 ' + ruleM.skipped.toString()
        + '（判重：id，或名称+地址+端口+用户名）';
    }
    if (sm.added.length > 0) {
      report += '\n本机会话数：' + sessionsBefore.toString()
        + ' → ' + this.sessions.length.toString();
    }
    hilog.info(DOMAIN, 'quickcore', 'migration applied: +%{public}d sessions (skip %{public}d)',
      sm.added.length, sm.skipped);
    return report;
  }


  // 右栏「运行状态」监控栏已抽出（MVVM 整改 P4）：view/MonitorRail.ets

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
  private shareAssetImage(pm: image.PixelMap, prefix: string = 'assets',
    anchor: string = SHARE_BTN_ID): void {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    const path = ctx.cacheDir + '/' + prefix + '_' + Date.now().toString() + '.png';
    try {
      const file = fs.openSync(path, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
      // 必须 PNG：JPEG 没有 alpha 通道，圆角会被编码器填成黑角
      image.createImagePacker().packToFile(pm, file.fd, { format: 'image/png', quality: 100 })
        .then((): void => {
          fs.closeSync(file);
          pm.release();
          this.openSharePanel(ctx, path, anchor);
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
  private openSharePanel(ctx: common.UIAbilityContext, path: string,
    anchor: string = SHARE_BTN_ID): void {
    try {
      const record: systemShare.SharedRecord = {
        utd: 'general.png',
        uri: fileUri.getUriFromPath(path),
      };
      const opts: systemShare.ShareControllerOptions = {
        selectionMode: systemShare.SelectionMode.SINGLE,
        anchor: anchor,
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
      onRetry: (t: TransferItem): void => {
        this.retryTransfer(t);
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

  // 解析 EVT_SYSINFO 已抽出（MVVM 整改 P1）：model/remote/SysInfoProtocolParser.ets
  //   parseSysInfoText(tab, text)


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
                this.MenuRow('下载此目录 (zip)...', T_TEXT_PRIMARY, (): void => {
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
            if (this.blankMenuOpen) {
              // SFTP 操作日志（tail）：出问题时「刚才那一下到底发出去了没有」先看这里，
              // 放在空白菜单里与「新建/刷新」并列 —— 这是排查时的自然动作路径
              this.MenuRow('SFTP 日志', T_TEXT_PRIMARY, (): void => {
                // 延迟打开：避开菜单遮罩的合成事件，否则弹窗会被自己的遮罩立刻关掉
                setTimeout((): void => {
                  this.openSftpLog();
                }, 150);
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
  // 高亮内容体已抽出（MVVM 整改 P4）：view/SftpHlBody.ets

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
              .type(BTN_TYPE)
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
              .type(BTN_TYPE)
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
              .type(BTN_TYPE)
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
                .attributeModifier(INPUT_EDGE)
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
                .attributeModifier(INPUT_EDGE)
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
                .attributeModifier(INPUT_EDGE)
                .fontColor(COL_FG)
                .placeholderColor(COL_FG_DIM)
                .onChange((v: string): void => {
                  this.sftpReplaceQuery = v;
                })
              Button('替换')
                .type(BTN_TYPE)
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
                .type(BTN_TYPE)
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
              SftpHlBody({ hlLines: $hlLines, textContent: this.sftpTextContent, fill: false })
            } else {
              TextArea({ text: this.sftpTextContent, controller: this.sftpEditorCtrl })
                .width('100%')
                .height(this.sftpEditorH())
                // 这里刻意不加 INPUT_EDGE：它与只读态的 SftpHlBody 在同一个 Stack 里二选一
                // （见上方「查看 → 语法高亮；编辑 → TextArea」），只给编辑态加框会让切换时
                // 平白冒出一个框；而挂到外层 Scroll 上则会把只读态的高亮视图也框进去，且在
                // 浮雕主题下被刷成白底 —— 那批高亮色是按深底选的，白底上会看不清。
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

  // 主题氛围背景层：与壁纸层同构（线性渐变 + 弥散光晕），但取主题自带的 preset。
  // 同样刻意不接参数、内部直读 this.appThemeKey（@Builder 的值参数不响应式）。
  @Builder
  themeBackdropLayer() {
    Stack() {
      Column()
        .width('100%')
        .height('100%')
        .linearGradient({ angle: 160, colors: this.themeBackdropStops() })
      ForEach(this.themeBackdropGlows(), (g: WallpaperGlow) => {
        Column()
          .width(g.size + '%')
          .height(g.size + '%')
          .borderRadius('50%')
          .radialGradient({
            center: ['50%', '50%'],
            radius: '50%',
            // 液态玻璃把光晕提亮一档：表面更透，背后的彩色要更明显才看得出「液态」
            colors: [[this.glowHex(g, this.themeLiquidGlass() ? '42' : '2E'), 0],
              [this.glowHex(g, this.themeLiquidGlass() ? '18' : '12'), 0.55],
              [this.glowHex(g, '00'), 1]]
          })
          .position({ x: (g.x - g.size / 2) + '%', y: (g.y - g.size / 2) + '%' })
      }, (g: WallpaperGlow): string => this.appThemeKey + g.color + g.x)
    }
    .width('100%')
    .height('100%')
  }

  // 根内容整体抽成 @Builder：build() 需要一个「可整体换分支」的入口，
  // 供主题切换时销毁重建（缘由见 build 的注释）。
  @Builder
  appBody() {
    Stack() {
      // 壁纸层（全窗口底层：内置图片 / 自定义图片）。根 Stack 无 padding，
      // 壁纸天然覆盖含状态栏的全窗口；内容区自带状态栏避让。
      // 仅「百搭」主题渲染该层：其余主题的表面固定不透明，壁纸不得参与渲染
      // （留存的壁纸选择仍保留，切回百搭主题即恢复）。
      if (this.themeHasWallpaper()) {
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
        } else if (this.wallpaper.startsWith('color:')) {
          // 纯色壁纸：铺一层同色底覆盖「含状态栏的全窗口」。内容区蒙层是同一个色，
          // 所以看不出接缝；少了这一层，状态栏那条会透出系统背景。
          Column()
            .width('100%')
            .height('100%')
            .backgroundColor(this.wallpaper.substring(6))
        } else if (wallpaperPresetOf(this.wallpaper) !== null) {
          this.gradientWallpaperLayer()
        }
      } else if (this.themeBackdrop() !== null) {
        // 主题自带氛围层（磨砂主题）：垫在内容之下，供内容层/弹窗的 backdrop-blur 取样
        this.themeBackdropLayer()
      }
      // 全屏沉浸后内容整体避开状态栏；蒙层色 = 根色+alpha(遮罩%)，壁纸从其下透出
      // 三栏布局（对应桌面版 app.slint）：左快速连接侧栏 / 中标签+终端+SFTP / 右运行状态
      Row() {
        // ── 最左：功能栏（窄图标条，常驻；侧栏折叠后它也是唯一恢复入口）────────
        if (!this.focusMode) {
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
        }

        // ── 左：功能面板（会话 / 文件 / 监控 / AI，由最左功能栏切换）──────────
        if (!this.sidebarCollapsed && !this.focusMode) {
          Column() {
            if (this.activityTab === ACT_FILES) {
              SftpTreePanel({
                nodes: $sftpTreeNodes,
                hoveredPath: $hoveredTree,
                currentPath: this.sftpPath,
                treeWidth: this.sftpTreeWidth,
                full: true,
                emptyHint: this.isTerminalActive() && this.activeTab.connected ? '加载中...' : '连接后自动加载',
                onNodeClick: (node: SftpTreeNode): void => {
                  this.sftpTreeClick(node);
                },
                // 左栏这棵树与中部那棵是同一份数据，拖拽行为一致（拖到终端 = cd 过去）
                onSftpDrag: (phase: number, name: string, isDir: boolean, path: string,
                  x: number, y: number): void => {
                  this.onSftpDrag(phase, name, isDir, path, x, y);
                },
              })
            } else if (this.activityTab === ACT_MONITOR) {
              // 与右栏同一份进程/资源数据：左栏占用大屏空白，右栏保持原样
              MonitorPanel({
                tab: this.activeTab,
                showRedis: this.redisSectionVisible(),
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
                onOpenPath: (p: string): void => {
                  this.aiOpenSftpPath(p);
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
                this.openImportSessions();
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
          if (!this.focusMode) {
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
            splitOn: this.splitOn,
            onToggleSplit: (): void => {
              this.toggleSplit();
            },
            focusMode: this.focusMode,
            onToggleFocus: (): void => {
              this.toggleFocusMode();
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
            // 插件中心入口（原「批量命令执行」图标位置）：打开后由用户挑插件
            onPlugins: (): void => {
              this.showPluginCenter = true;
            },
            // 插件图标 → 工具栏这一排：**由「已固定」驱动，不是「已启用」**。
            // 早先是 dashboardEnabled 这类开关直接决定显隐，于是「启用即出现」，
            // 点取消固定也拿不掉（命令片段就是这样），而原先在工具栏没有图标的
            // 批量命令执行固定了却也不出现。现在统一成一份固定列表 + 一个按 id 分派的回调
            // （openPlugin 内部已包含原 onDashboard 的 flushNow/assetRefresh 与 openDocker 等动作）
            pinnedPluginIds: this.pluginPinnedIds,
            onOpenPlugin: (id: string): void => {
              this.openPlugin(id);
            },
          })
          }
          // 录制状态条：任一会话在录制时常驻显示（当前会话给出时长与停止入口）
          if (this.recordingTabIds().length > 0) {
            RecBarView({
              recording: this.termRecording,
              elapsed: this.recElapsed,
              sizeText: this.recSizeText,
              tabCount: this.recordingTabIds().length,
              onStop: (): void => {
                // 走既有流程：停止后自动弹出系统保存选择器
                this.toggleRecording();
              },
              onOpenRecManager: (): void => {
                this.showRecManager = true;
              },
            })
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
        if (!this.monitorCollapsed && !this.focusMode) {
          MonitorRail({
            collapsed: $monitorCollapsed,
            tab: this.activeTab,
            showRedis: this.redisSectionVisible(),
            showAccel: this.accelCardsVisible(),
            showDocker: this.dockerSectionVisible(),
            initialWidth: this.monitorRailWidth,
            onWidthSettled: (w: number): void => {
              this.monitorRailWidth = w;
            },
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
      }
      .width('100%')
      .height('100%')
      // 壁纸蒙层：有壁纸时为半透明根色（壁纸从其下透出），无壁纸时不透明
      .backgroundColor(this.wallpaperTint)
      // 磨砂/液态玻璃主题：内容层对背后的氛围层做背景模糊（DESIGN.md 的 backdrop-filter blur）。
      // 液态玻璃再加大一档半径，表面更透时模糊要更厚才不显脏。
      .backdropBlur(this.themeFrosted() ? (this.themeLiquidGlass() ? 34 : 28) : 0)
      .padding({ top: this.topAvoidVp })

      if (this.showImportSessions) {
        ImportSessionsDialog({
          dialogOpacity: this.dialogOpacity,
          existingKeys: this.importExistingKeys,
          onCancel: (): void => {
            this.showImportSessions = false;
          },
          onConfirm: (rows: ImportedRow[]): void => {
            this.showImportSessions = false;
            this.applyImportedSessions(rows);
          },
          onQuicktermJson: (): void => {
            this.showImportSessions = false;
            this.importSessions();
          },
        })
      }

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
          onOpenDiagnostics: (): void => {
            this.openConnDiag();
          },
          onOpenTable: (): void => {
            this.openOutputTable();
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
      if (this.showAiExecConfirm) {
        this.aiExecConfirmDialog()
      }
      // Redis 客户端详情：由右栏「客户端」点行触发（面板只写 redisClientSel 这个广播值）
      if (this.redisClientSel !== '') {
        RedisClientDialog({
          c: this.redisClientRow(),
          dialogOpacity: this.dialogOpacity,
          onClose: (): void => {
            this.redisClientSel = '';
          },
        })
      }
      if (this.showMonitor) {
        MonitorDialog({
          tab: this.activeTab,
          dialogOpacity: this.dialogOpacity,
          showRedis: this.redisSectionVisible(),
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
          onToggleCompose: (p: DockerComposeProjectRow): void => {
            this.toggleComposeProject(p);
          },
          composeBusy: this.dockerComposeBusy,
          onComposeAction: (p: DockerComposeProjectRow, key: string): void => {
            this.onComposeAction(p, key);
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
          onContainerAction: (c: DockerContainerRow): void => {
            this.openContainerAction(c);
          },
          // 卡片上的内联动作：复用动作面板那套分发，只是省掉了「先点 ⋯」这一步
          onContainerActionKey: (c: DockerContainerRow, key: string): void => {
            this.dockerActionTarget = c;
            this.onContainerActionKey(key);
          },
          // 资源删除：先查依赖占用再确认（命令拼装与检查都在 Index，弹窗只负责触发）
          onRemoveRes: (kind: string, id: string, label: string): void => {
            this.confirmRemoveDockerRes(kind, id, label);
          },
          busyId: this.dockerBusyId,
        })
      }
      // 容器动作面板：卡片上的「⋯」打开，命令分发见 onContainerActionKey
      if (this.dockerActionTarget !== null) {
        DockerActionDialog({
          container: this.dockerActionTarget,
          dialogOpacity: this.dialogOpacity,
          busyId: this.dockerBusyId,
          onAction: (key: string): void => {
            this.onContainerActionKey(key);
          },
          onClose: (): void => {
            this.dockerActionTarget = null;
          },
        })
      }
      // 容器日志：一次性拉取 + 可选「跟随」（docker logs -f 长连接，增量追加）
      if (this.dockerLogsTarget !== null) {
        DockerLogsDialog({
          container: this.dockerLogsTarget,
          text: this.dockerLogsText,
          loading: this.dockerLogsLoading,
          timestamps: this.dockerLogsTimestamps,
          following: this.dockerLogsFollow,
          dialogOpacity: this.dialogOpacity,
          onRefresh: (): void => {
            this.refreshDockerLogs();
          },
          onToggleTimestamps: (): void => {
            this.toggleDockerLogsTimestamps();
          },
          onToggleFollow: (): void => {
            this.toggleDockerLogsFollow();
          },
          onClose: (): void => {
            // 关窗务必停掉跟随流，否则那条常驻通道会一直挂在服务端
            this.stopDockerLogsFollow();
            this.dockerLogsTarget = null;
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
      if (this.showKnownHosts) {
        KnownHostsDialog({
          dialogOpacity: $dialogOpacity,
          onClose: (): void => {
            this.showKnownHosts = false;
          },
        })
      }
      if (this.zmodemBusy) {
        ZmodemDialog({
          dialogOpacity: $dialogOpacity,
          flow: this.zmodemDirection,
          text: this.zmodemText,
          onCancel: (): void => {
            this.zmodemCancel(this.zmodemSid);
          },
        })
      }
      if (this.showPluginCenter) {
        PluginCenterDialog({
          enabledIds: this.pluginEnabledIds,
          pinnedIds: this.pluginPinnedIds,
          dialogOpacity: $dialogOpacity,
          onToggle: (id: string, on: boolean): void => {
            this.setPluginEnabled(id, on);
          },
          onOpen: (id: string): void => {
            this.openPlugin(id);
          },
          onPin: (id: string, on: boolean): void => {
            this.setPluginPin(id, on);
          },
          onClose: (): void => {
            this.showPluginCenter = false;
          },
        })
      }
      // 触屏按键栏的键位选择弹窗（插件中心 →「触屏按键栏」→「打开」）。
      // 勾选即时生效（按键栏与它共用同一份 keyBarKeys），关掉时落盘一次
      if (this.showKeyBar) {
        KeyBarDialog({
          keysCsv: $keyBarKeys,
          dialogOpacity: $dialogOpacity,
          onClose: (): void => {
            this.showKeyBar = false;
            this.saveKeyBarKeys();
          },
        })
      }
      // 危险规则弹窗（插件中心 →「危险规则」→「打开」）。与按键栏「关窗时落一次」不同：
      // 规则改一条就该立刻生效并落盘，不能等到关窗（中途被系统回收就丢了）
      // 每日运维战报（插件中心 →「每日运维战报」→「打开」）。快照在打开时就算好了，
      // 弹窗只渲染；分享走与资产大盘同一条链路（截图 → PNG → 系统分享面板）
      if (this.showOpsReport) {
        OpsReportDialog({
          report: this.opsReport,
          dialogOpacity: $dialogOpacity,
          onShare: (pm: image.PixelMap): void => {
            this.shareOpsReport(pm);
          },
          onClose: (): void => {
            this.showOpsReport = false;
          },
        })
      }
      // 服务器病历本：机器列表由页面持有；时间线在弹窗里点中某台机器时再回调取
      // （30 天事件明细可能上千条，没必要打开弹窗就全算一遍）
      if (this.showMachineRecord) {
        MachineRecordDialog({
          machines: this.machineRows,
          load: (host: string): TimelineDay[] => {
            return OpsStore.timeline(host);
          },
          dialogOpacity: $dialogOpacity,
          onClose: (): void => {
            this.showMachineRecord = false;
          },
        })
      }
      // 性能面板（插件中心 →「性能面板」→「打开」）
      if (this.showPerfPanel) {
        PerfPanelDialog({
          snap: this.perfSnap,
          mem: this.perfMem,
          dialogOpacity: $dialogOpacity,
          onRefresh: (): void => {
            this.refreshPerfPanel();
          },
          onClearRecords: (): void => {
            clearPerfRecords();
            this.refreshPerfPanel();
            this.getUIContext().getPromptAction().showToast({ message: '已清空性能记录' });
          },
          onCopy: (): void => {
            this.copyPerfDiag();
          },
          onClose: (): void => {
            this.showPerfPanel = false;
          },
        })
      }
      // 存储占用与清理（插件中心 →「存储清理」→「打开」）
      if (this.showStoragePanel) {
        StoragePanelDialog({
          report: this.storageReport,
          busy: this.storageBusy,
          lastClean: this.storageLastClean,
          dialogOpacity: $dialogOpacity,
          onRescan: (): void => {
            this.rescanStorage();
          },
          onClean: (key: string): void => {
            this.cleanStorageItem(key);
          },
          onCleanAll: (): void => {
            this.cleanAllStorage();
          },
          onCleanRecordings: (keepDays: number): void => {
            this.cleanRecordingsAction(keepDays);
          },
          onClose: (): void => {
            this.showStoragePanel = false;
          },
        })
      }
      // 端口占用（插件中心 →「端口占用」→「打开」）。数据与会话都留在 Index
      //（它是唯一持有会话、以及 quick-exec 回执认领顺序的地方），弹窗只渲染 + 上抛动作。
      if (this.showPortUsage) {
        PortUsageDialog({
          rows: this.portRows,
          hosts: this.portHosts,
          hostSel: this.portHostSel,
          hostLabel: this.portLabel,
          busy: this.portBusy,
          err: this.portErr,
          opMsg: this.portOpMsg,
          collectedAt: this.portAt,
          dialogOpacity: $dialogOpacity,
          onPickHost: (sid: string): void => {
            this.queryPortUsage(sid);
          },
          onRefresh: (): void => {
            this.portOpMsg = '';
            this.queryPortUsage(this.portHostSel);
          },
          onKill: (pid: string, force: boolean): void => {
            this.killPortHolder(pid, force);
          },
          onClose: (): void => {
            this.showPortUsage = false;
          },
        })
      }
      if (this.showDangerRules) {
        DangerRulesDialog({
          rules: $dangerRules,
          dialogOpacity: $dialogOpacity,
          onSave: (): void => {
            this.saveDangerRules();
          },
          onClose: (): void => {
            this.showDangerRules = false;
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
          onReplay: (file: RecFileEntry): void => {
            this.openReplay(file.path, file.name);
          },
        })
      }
      // 会话回放窗（时间机器）：可拖进度、倍速、跳到某条命令，画面由 VtTerminal 重建
      if (this.showReplay) {
        SessionReplayDialog({
          dialogOpacity: $dialogOpacity,
          name: this.replayName,
          timeline: this.replayTimeline,
          onExport: (): void => {
            if (this.replayPath.length > 0) {
              this.exportRecordingFile(this.replayPath,
                this.replayPath.substring(this.replayPath.lastIndexOf('/') + 1));
            }
          },
          onClose: (): void => {
            this.showReplay = false;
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
          appThemeKey: $appThemeKey,
          onApplyAppTheme: (): void => {
            this.applyAppTheme();
          },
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
            // 配置迁移：不留监听（残留的手势/接收监听会与其它应用的碰一碰、隔空传送冲突）。
            // 注意必须走 disarmMigration 而不是 stopMigrationAll —— 后者是无条件撤销，
            // 会把「主界面直接抓放」的常驻监听一起杀掉：
            // 表现就是「在配置迁移页抓得到、一关设置弹窗就报内容不支持分享」（真机日志实测）
            this.disarmMigration();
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
          // 配置迁移（隔空传送「一抓一放」）：状态在页面侧，面板只按回调驱动
          migrationPass: $migrationPass,
          migrationCanGesture: this.migrationCanGesture,
          migrationPackReady: this.migrationPackPath !== '',
          migrationPackInfo: this.migrationPackInfo,
          migrationSendActive: this.migrationSendActive,
          migrationRecvActive: this.migrationRecvActive,
          migrationBusy: this.migrationBusy,
          migrationStatus: this.migrationStatus,
          migrationReport: this.migrationReport,
          migrationHasLastReceived: this.migrationLastFile !== '',
          migrationGrabGlobal: this.migrationGrabGlobal,
          onToggleMigrationGrab: (on: boolean): void => {
            this.setMigrationGrabGlobal(on);
          },
          onBuildMigrationPack: (): void => {
            this.buildMigrationPack();
          },
          onToggleMigrationSend: (): void => {
            this.toggleMigrationSend();
          },
          onToggleMigrationRecv: (): void => {
            this.toggleMigrationRecv();
          },
          onImportMigrationFile: (): void => {
            this.importMigrationFromPicker();
          },
          onImportLastMigrationFile: (): void => {
            this.importMigrationFile(this.migrationLastFile);
          },
          onArmMigration: (): void => {
            this.armMigration();
          },
          onDisarmMigration: (): void => {
            this.disarmMigration();
          },
          transferBody: (): void => {
            this.transferHistoryBody();
          },
          hlRuleCardBuilder: (r: HighlightRule): void => {
            this.hlRuleCard(r);
          },
        })
      }
      // 危险命令防火墙：有待确认的命令时弹确认窗（block 档要求逐字打出确认词）
      if (this.guardCmd.length > 0) {
        DangerGuardDialog({
          dialogOpacity: $dialogOpacity,
          command: this.guardCmd,
          level: this.guardLevel,
          ruleName: this.guardRule,
          why: this.guardWhy,
          blockedCount: this.guardCount,
          inexact: this.guardInexact,
          onApprove: (): void => {
            this.guardApprove();
          },
          onReject: (): void => {
            this.guardReject();
          },
        })
      }
      if (this.showSftpLog) {
        SftpLogDialog({
          dialogOpacity: $dialogOpacity,
          lines: this.sftpLogLines,
          onClear: (): void => {
            this.clearSftpLog();
          },
          onCopy: (): void => {
            this.copySftpLog();
          },
          onClose: (): void => {
            this.showSftpLog = false;
          },
        })
      }
      // 输出表格化：把最近一段 ls -l / df -h / docker ps / kubectl get 的输出摆成表格
      if (this.showOutputTable && this.outputTable !== null) {
        OutputTableDialog({
          table: this.outputTable,
          dialogOpacity: $dialogOpacity,
          onClose: (): void => {
            this.showOutputTable = false;
          },
        })
      }
      if (this.showConnDiag) {
        ConnDiagnosticsDialog({
          dialogOpacity: $dialogOpacity,
          sessionName: this.connDiagField('name'),
          proto: this.connDiagField('proto'),
          host: this.connDiagField('host'),
          port: this.connDiagField('port'),
          user: this.connDiagField('user'),
          connState: this.status,
          rttMs: this.connDiagRtt,
          rttBusy: this.connDiagRttBusy,
          rttHist: this.connDiagRttHist,
          logTail: this.connDiagLog,
          portRows: this.connDiagPortRows,
          portBusy: this.connDiagPortBusy,
          portSummary: this.connDiagPortSummary,
          tlsPort: $connDiagTlsPort,
          tlsBusy: this.connDiagTlsBusy,
          tlsInfo: this.connDiagTlsInfo,
          dnsRows: this.connDiagDnsRows,
          dnsBusy: this.connDiagDnsBusy,
          dnsNote: this.connDiagDnsNote,
          hopsTarget: $connDiagHopsTarget,
          hops: this.connDiagHops,
          hopsBusy: this.connDiagHopsBusy,
          hopsNote: this.connDiagHopsNote,
          onProbe: (): void => {
            this.probeConnLatency();
          },
          onRefreshLog: (): void => {
            this.refreshConnDiagLog();
          },
          onProbePorts: (): void => {
            this.probeConnPorts();
          },
          onProbeTls: (): void => {
            this.probeTlsCert();
          },
          onProbeDns: (): void => {
            this.probeDnsRemote();
          },
          onProbeHops: (): void => {
            this.probeHopsRemote();
          },
          onProbeAll: (): void => {
            this.probeAllDiag();
          },
          onCopy: (): void => {
            this.copyConnDiag();
          },
          onClose: (): void => {
            this.closeConnDiag();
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
          downloadQueued: this.downloadQueue.length,
          uploadQueued: this.uploadQueue.length,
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
          onRetryItem: (t: TransferItem): void => {
            this.retryTransfer(t);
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
            this.clearConnectWatchdog(this.activeTab.id);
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

      // ── 拖拽跟手残影 ──
      // 挂在根 Stack 的最后一个子节点（与各类浮层同级）：根 Stack 不裁剪，残影能跨
      // 文件面板与终端自由移动。hitTestBehavior(None) 保证它不吃任何触摸/鼠标事件 ——
      // 否则残影会挡住它正下方的落点，拖拽判定反而失效
      if (this.sftpDragActive) {
        Row({ space: SP_XS }) {
          SymbolGlyph(this.sftpDragIsDir ? $r('sys.symbol.folder') : $r('sys.symbol.doc_text'))
            .fontSize(13)
            .fontColor([this.sftpDropHot ? COL_ACCENT : COL_FG])
          Text(this.sftpDragName)
            .fontSize(FONT_XS)
            .fontColor(COL_FG)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .constraintSize({ maxWidth: 180 })
          Text(this.sftpDropHot
            ? (this.sftpDragIsDir ? 'cd 到此处' : '插入路径')
            : (this.sftpDragIsDir ? '拖到终端' : '拖出下载'))
            .fontSize(FONT_XS)
            .fontColor(COL_FG_DIM)
        }
        .padding({ left: SP_S, right: SP_S, top: SP_XS, bottom: SP_XS })
        .backgroundColor(withAlpha(COL_PANEL, 92))
        .borderRadius(RAD_XS)
        .border({ width: 1, color: this.sftpDropHot ? COL_ACCENT : withAlpha(COL_BORDER, 80) })
        .shadow({ radius: 10, color: withAlpha('#000000', 45), offsetX: 0, offsetY: 2 })
        .position({ x: this.sftpDragX + 12, y: this.sftpDragY - 14 })
        .hitTestBehavior(HitTestMode.None)
      }

      // 主题切换薄幕：盖在最上层，切换瞬间铺一层新底色再淡出。
      // 必须在最后：早于任何一个浮层都会被它自己盖住，转场就成了「先亮一下再切」。
      if (this.themeVeil > 0.01) {
        Column()
          .width('100%')
          .height('100%')
          .backgroundColor(this.themeRootBg)
          .opacity(this.themeVeil)
          .hitTestBehavior(HitTestMode.None)
      }
    }
    .width('100%')
    .height('100%')
    // 有壁纸时根背景透明（壁纸层铺在 Stack 最底），蒙层色由内容 Row 提供；
    // 无壁纸 / 非壁纸主题时用主题根背景色（百搭主题 = T_BG_ROOT，其余 = 主题 canvas）
    .backgroundColor(this.themeHasWallpaper() && this.wallpaper !== 'none'
      ? Color.Transparent : this.themeRootBg)
    .onAreaChange((_o: Area, n: Area): void => {
      // 常驻记录窗口 vp 尺寸：右键菜单位置钳制与手势坐标换算（首开即可用）
      this.menuAreaW = n.width as number;
      this.menuAreaH = n.height as number;
    })
  }

  /**
   * 主题切换靠「换分支」把整棵子树销毁重建。
   *
   * 颜色 token 是 export let（见 model/Theme.ets 头部），组件只有在**重新 build** 时
   * 才会读到新值；而 ArkUI 的重绘依赖是「build 里真正读过某个状态」才建立的 ——
   * 只在组件里声明 @StorageProp('themeVer') 却不读它，切主题时该组件根本不会重建，
   * 界面就停在旧色（浅色主题下表现为「有的面板已经是浅色，边框/文字却还是深色旧值」）。
   *
   * 这里让 build 真读一次 themeVer：既让本组件重建，也让下面这个条件翻转。
   * 两个分支内容相同但属于不同分支节点，翻转 = 销毁重建整棵子树，所有组件随之
   * 重新 build，一次性拿到新调色板。切主题是低频操作，重建代价可以接受。
   */
  build() {
    Column() {
      if (this.themeVer % 2 === 0) {
        this.appBody()
      } else {
        this.appBody()
      }
    }
    .width('100%')
    .height('100%')
  }
}