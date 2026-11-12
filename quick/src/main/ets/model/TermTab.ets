// 终端标签运行时状态：每个标签页独立的连接 / 屏幕 / SFTP / 监控数据
// @Observed 供 @ObjectLink 组件（MonitorPanel）监听一级属性变化
import { ScreenFrame, SftpEntry, DiskInfo, NetCounter, ScreenSegment } from './Types';
import { Session } from './Session';
import { VtTerminal } from './VtTerminal';
import { RedisInfo, RedisClientRow } from './remote/RedisProtocolParser';
import { RedisClient } from './RedisClient';

// 详细系统信息各区块行模型（EVT_SYSINFO 解析结果）
export interface SysCpuUsage {
  user: string;   // 用户
  nice: string;   // Nice
  system: string; // 系统
  idle: string;   // 空闲
  other: string;  // IO / 硬件中断 / 软件中断 / 实时 组合列
}

export interface SysMemRow {
  total: string;
  used: string;
  free: string;
  usage: string; // 百分比
  cache: string; // Buffers + Cached
}

export interface SysSwapRow {
  total: string;
  used: string;
  free: string;
  usage: string;
}

export interface SysNetRow {
  name: string;
  sent: string;     // tx 累计
  recv: string;     // rx 累计
  sentRate: string; // 一次性快照无速率，固定 '-'
  recvRate: string;
}

export interface SysFsRow {
  name: string;
  size: string;
  used: string;
  avail: string;
  mount: string;
}

// 进程行（ps top-12 by CPU）
// 用 @Observed 类而非 interface：轮询回包就地改写字段，行组件以 pid 为键复用，
// 只有数值文本会重绘，12 行不必每 3s 整体重建一次。
// 行上不挂任何浮层（点击只上报，操作在 ProcActionDialog 里做）：浮层挂在行上就会
// 被每轮刷新重挂而消失，这也是它被改成独立弹窗的原因。
@Observed
export class ProcRow {
  pid: string = '';
  user: string = '';
  cpu: string = '';   // 百分比，1 位小数
  mem: string = '';   // 百分比，1 位小数
  command: string = '';
  cpuV: number = 0;   // 数值（0-100，行底负载色块 / 高亮配色）
}

// 隧道状态（Rust EVT_TUNNEL JSON 解析结果）
export interface TunnelInfo {
  key: string;       // Rust 内部索引（重建时的键）
  kind: string;      // 'L' | 'R' | 'D'
  name: string;
  state: string;     // 'starting' | 'listening' | 'error' | 'closed'
  listen: string;
  listenPort: number;
  actualPort: number;
  target: string;
  targetPort: number;
  msg: string;
}

// ── 加速卡 / 容器模型（quick-gpu / quick-npu / quick-docker 系列事件）──
// 字段名与 Rust 侧 serde 输出保持一致（snake_case），不做二次映射。

export interface GpuRow {
  index: number;
  uuid: string;
  name: string;
  // 厂商展示名（NVIDIA / Intel / AMD / ARM / Qualcomm / Rockchip …）
  vendor: string;
  // 核显：显存与系统内存共享（UMA），卡片上把显存栏标注成「共享内存」
  integrated: boolean;
  temperature_c: number | null;
  utilization_gpu_percent: number | null;
  utilization_memory_percent: number | null;
  memory_total_mb: number;
  memory_used_mb: number;
  memory_free_mb: number;
  power_draw_w: number | null;
  power_limit_w: number | null;
  fan_speed_percent: number | null;
  pstate: string;
}

export interface GpuProcessRow {
  gpu_uuid: string;
  gpu_index: number | null;
  pid: number;
  process_name: string;
  used_memory_mb: number;
}

export interface GpuOverview {
  available: boolean;
  driver_version: string;
  cuda_version: string;
  // 远端内核架构（uname -m，如 aarch64 / x86_64）
  arch: string;
  // ARM 平台上远端是否装有 inxi：没装时监控面板提示可安装以补齐核显数据
  inxi_available: boolean;
  gpus: GpuRow[];
  processes: GpuProcessRow[];
}

export interface NpuRow {
  index: number;
  chip_id: number;
  physical_id: number | null;
  device_key: string;
  name: string;
  health: string;
  bus_id: string;
  temperature_c: number | null;
  utilization_aicore_percent: number | null;
  utilization_memory_percent: number | null;
  memory_total_mb: number;
  memory_used_mb: number;
  memory_free_mb: number;
  memory_kind: string;
  hbm_total_mb: number | null;
  hbm_used_mb: number | null;
  power_draw_w: number | null;
}

export interface NpuProcessRow {
  npu_index: number;
  chip_id: number;
  device_key: string;
  pid: number;
  process_name: string;
  used_memory_mb: number;
}

export interface NpuOverview {
  available: boolean;
  driver_version: string;
  cann_version: string;
  npus: NpuRow[];
  processes: NpuProcessRow[];
}

export interface DockerContainerStatsRow {
  cpu_percent: number;
  memory_percent: number;
  memory_usage: string;
  net_io: string;
  block_io: string;
  pids: string;
}

export interface DockerContainerRow {
  id: string;
  name: string;
  image: string;
  status: string;
  state: string;
  ports: string;
  created_at: string;
  size: string;
  stats: DockerContainerStatsRow | null;
}

export interface DockerOverview {
  available: boolean;
  version: string;
  compose_available: boolean;
  containers: DockerContainerRow[];
}

export interface DockerImageRow {
  id: string;
  repository: string;
  tag: string;
  size: string;
  created_since: string;
}

export interface DockerVolumeRow {
  driver: string;
  name: string;
}

export interface DockerNetworkRow {
  id: string;
  name: string;
  driver: string;
  scope: string;
}

export interface DockerComposeProjectRow {
  name: string;
  status: string;
  config_files: string;
}

// Compose 项目的两层展开：服务 → 该服务实际跑的容器。
// 服务清单来自 `compose config --services`（含尚未起过容器的服务），
// 容器来自 `compose ps -a`，两者在 Rust 侧合并后回传。
export interface DockerComposeServiceContainerRow {
  id: string;
  name: string;
  state: string;
  status: string;
}

export interface DockerComposeServiceRow {
  name: string;
  status: string;
  containers: DockerComposeServiceContainerRow[];
}

export interface DockerResources {
  images: DockerImageRow[];
  volumes: DockerVolumeRow[];
  networks: DockerNetworkRow[];
  compose_projects: DockerComposeProjectRow[];
}

export interface DockerMountRow {
  kind: string;
  source: string;
  destination: string;
  mode: string;
  rw: boolean;
}

export interface DockerContainerNetworkRow {
  name: string;
  ip_address: string;
}

// 环境变量 / Labels 共用的键值对
export interface DockerKeyValueRow {
  key: string;
  value: string;
}

// host_port 为空表示该端口只在容器内暴露，未发布到宿主机
export interface DockerPortRow {
  container_port: string;
  host_ip: string;
  host_port: string;
}

export interface DockerContainerDetails {
  stats: DockerContainerStatsRow | null;
  started_at: string;
  finished_at: string;
  restart_count: number;
  // healthy / unhealthy / starting；未配置健康检查时为空串
  health: string;
  // always / unless-stopped / on-failure:3；`no` 已在 Rust 侧归一化为空串
  restart_policy: string;
  entrypoint: string;
  command: string;
  env: DockerKeyValueRow[];
  labels: DockerKeyValueRow[];
  ports: DockerPortRow[];
  mounts: DockerMountRow[];
  networks: DockerContainerNetworkRow[];
}

// 进程因果链（溯源）：由远端 /proc 采集原始事实，Rust 侧释义后按「根 -> 目标」回传
export interface CausalityNode {
  pid: number;
  ppid: number;
  user: string;
  state: string;       // 原始 stat 字符：R / S / D / Z / T…
  state_text: string;  // 中文释义
  age_seconds: number;
  age_text: string;
  rss_kb: number;
  rss_text: string;
  // init / ssh / cron / container / multiplexer / shell / orphan / proc
  kind: string;
  kind_text: string;
  command: string;
  is_target: boolean;
}

export interface CausalityWarning {
  level: string;       // danger / warn / info
  text: string;
}

export interface CausalityReport {
  found: boolean;
  degraded: boolean;
  pid: number;
  nodes: CausalityNode[];
  warnings: CausalityWarning[];
  cwd: string;
  exe: string;
  reason: string;      // found = false 时的原因
}

// RDP 远程桌面运行时状态（独立弹窗，随会话存续；画面由原生 GL 渲染器直出，
// ArkTS 侧不再持有帧数据）
@Observed
export class RdpState {
  sessionId: number = 0;   // 原生会话 id（>0 有效）
  // RdpConnectionState：0 断开 / 1 连接中 / 2 已连接 / 3 重连中 / 4 错误 / 5 认证中
  state: number = 0;
  message: string = '';
}

@Observed
export class TermTab {
  id: string;
  kind: string; // 'welcome' | 'terminal' | 'none'
  title: string;
  sessionId: string = ''; // quickterm 会话 id（UUID，session-created 事件回填）
  connected: boolean = false;
  status: string = '未连接';
  session: Session | null = null;
  // 批量执行：连接成功后自动执行的命令（session-created 时消费）
  pendingCmd: string = '';

  // 前端终端模拟器（quickterm 流式渲染；替代后端 vt100 屏幕快照）
  vt: VtTerminal | null = null;

  // 终端屏幕（切换标签时由 Canvas 重绘；来自 vt.getFrame()）
  frame: ScreenFrame = new ScreenFrame();

  // RDP 远程桌面运行时状态（proto === 'rdp' 时非空）
  rdp: RdpState | null = null;

  // 监控轮询状态
  monitoring: boolean = false;
  lastMonitorQuery: number = 0;
  // 在途标记：本次采样未回传前不再叠发（慢探测会在远端堆积通道/进程，严重时拖垮连接）
  monitorQuerying: boolean = false;
  cpuPrev: number[] = [];
  netPrev: NetCounter = new NetCounter(0, 0);
  lastMonitorTick: number = 0;

  // 监控数据（MonitorPanel 直接读取）
  cpuUsage: number = 0;
  memUsage: number = 0;
  memUsed: string = '0M';
  memTotal: string = '0M';
  swapUsage: number = 0;
  swapUsed: string = '0M';
  swapTotal: string = '0M';
  // 系统缓存（/proc/meminfo 的 Buffers+Cached+SReclaimable，新监控数据源提供）
  cacheUsage: number = 0;
  cacheUsed: string = '0M';
  cacheTotal: string = '0M';
  // 系统负载（1/5/15 分钟，新监控数据源提供）
  loadText: string = '-';
  // CPU / 内存历史（每次采样追加，最多 TREND_POINTS 个，供面板趋势条使用）
  cpuHistory: number[] = [];
  memHistory: number[] = [];
  // 上一次趋势入栈时刻（ms）：监控 2s 一轮，按 10s 降采样，避免窗口被压短
  trendTick: number = 0;
  netUp: string = '0 KB/s';
  netDown: string = '0 KB/s';
  netIface: string = '-';
  netHistory: number[] = [];
  // 上传方向单独一条：双折线里 RX / TX 是两个独立序列，不能挤进同一个数组
  netHistoryUp: number[] = [];
  // 本机（平板自身）网络——仅占位展示，与桌面版"本机"区块对齐
  localUp: string = '0 KB/s';
  localDown: string = '0 KB/s';
  localHistory: number[] = [];
  localHistoryUp: number[] = [];
  diskList: DiskInfo[] = [];
  // 整盘容量汇总（所有 /dev 文件系统按设备去重后相加）。环形图用它算「整盘」用量：
  // 既不是各分区百分比的算术平均，也不是最满的那个分区。total = Σ(已用 + 可用)，
  // 与 df 的 Use% 同一口径（保留块不算进已用）。
  diskUsage: number = 0;
  diskUsedBytes: number = 0;
  diskTotalBytes: number = 0;
  // 详细系统信息（EVT_SYSINFO 的 KEY=VALUE，手动触发一次性采集）
  sysKv: Record<string, string> = {};
  sysCpu: SysCpuUsage | null = null;
  sysMem: SysMemRow | null = null;
  sysSwap: SysSwapRow | null = null;
  sysNets: SysNetRow[] = [];
  sysFss: SysFsRow[] = [];

  // 进程监控（活动标签每 3s 轮询 EVT_PROC）
  procs: ProcRow[] = [];
  procUser: string = '';
  procQuerying: boolean = false;
  lastProcQuery: number = 0;

  // 加速卡 / 容器监控（监控栏展开或 Docker 面板打开时每 10s 轮询）
  gpu: GpuOverview | null = null;
  npu: NpuOverview | null = null;
  docker: DockerOverview | null = null;
  lastAccelQuery: number = 0;
  // 在途计数：本轮发出的加速卡/容器分段事件全部回传后才归零，避免慢查询在远端叠加
  accelPending: number = 0;
  // ── 能力嗅探（每个会话首轮做一次）──────────────────────────────────────
  // 目的：让「加速卡 / 容器」只在真有对应硬件时才占版面。没硬件的机器嗅探一轮后
  // 把对应项永久关掉，此后不再发那一段探测，普通 VPS 上等于零成本。
  // 用户在设置里关掉开关时也走同一套判定（见 Index.pollMonitor）。
  accelSniffDone: boolean = false;  // 本轮连接是否已完成嗅探
  accelDetected: boolean = false;   // 嗅探结果：远端有 GPU 或 NPU
  dockerDetected: boolean = false;  // 嗅探结果：远端装了 docker（含无权限但存在的情况）
  accelSniffTries: number = 0;      // 空采重试次数（达到上限即认定「远端没有」，停止再采）
  // ── Redis 会话的运行指标（session.redisEnabled 的会话才采）────────────────
  // 采集走通用一次性命令通道（quickExecCommand 跑 redis-cli INFO），与监控栏其余数据
  // 一样直接写一级属性，MonitorPanel 经 @ObjectLink 直读自动刷新。
  redisInfo: RedisInfo | null = null;  // 解析后的指标；null = 还没采到
  redisErr: string = '';               // 采集失败原因（'' = 正常）
  redisQuerying: boolean = false;      // 在途保护（与监控/进程探测同一套约定）
  lastRedisQuery: number = 0;
  // Redis 直连会话的连接本体（proto === 'redis' 时才非空）。
  // 这类标签**没有 native session**（sessionId 恒为空字符串）：连接、协议、回显都在
  // ArkTS 侧完成，终端只是个渲染面。凡是以 sessionId 非空为前提的逻辑都要避开它。
  redis: RedisClient | null = null;
  // Redis 的 CPU 占用率（%，-1 = 还没有基准）：INFO 只给累计 CPU 秒，单次采样算不出来，
  // 必须用两次 INFO 的增量除以真实间隔 —— 三个字段一起维护（见 Index.updateRedisCpu）
  redisCpuPct: number = -1;
  redisCpuPrevSec: number = -1;
  redisCpuPrevAt: number = 0;
  // 右栏「客户端」一块（CLIENT LIST）：这是 Redis 会话下「进程」那一块的替代物 ——
  // 每个连接就是一个活着的执行体，能看它在干什么、占了多少输出缓冲
  redisClients: RedisClientRow[] = [];
  redisClientsErr: string = '';   // 取不到的原因（托管实例常禁用 CLIENT LIST）
  // 经跳板机连接时那条本地转发（native -L）的状态：断开 / 关标签要按 id 停掉它，
  // 否则转发会一直挂在跳板机会话上
  redisTunnelId: string = '';
  redisTunnelPort: number = 0;
  redisTunnelState: string = '';  // 'starting' | 'running' | 'error' | ''
  // 镜像/卷/网络/Compose：仅在 Docker 面板切页时按需拉取，不参与轮询
  dockerRes: DockerResources | null = null;
  dockerResQuerying: boolean = false;
  // 按需探测容器列表的时间戳。容器监控关着时左栏容器页靠一次性探测取数，
  // 用它做节流：连点刷新 / 反复切进这一页不该把多次采集叠到远端（弱机上会堆通道）
  lastDockerProbe: number = 0;
  // 容器详情（点击容器后拉取，containerId 用于丢弃过期响应）
  dockerInspect: DockerContainerDetails | null = null;
  dockerInspectId: string = '';
  dockerInspectQuerying: boolean = false;
  // Compose 项目展开（点项目时拉取该项目的服务与容器）。
  // dockerComposeProject 记录「当前展开的是哪个项目」：回执里也带同一个名字，
  // 两者不一致说明用户在响应到达前又展开了别的项目，直接丢弃这次结果。
  dockerComposeProject: string = '';
  dockerComposeServices: DockerComposeServiceRow[] | null = null;
  dockerComposeQuerying: boolean = false;

  // 进程操作（杀进程 / 查端口）的一次性命令结果：非空时面板底部展示结果条
  execTitle: string = '';
  execOut: string = '';
  execOk: boolean = true;
  // 命令在途标记：避免连点重复下发
  execBusy: boolean = false;
  // 本次命令针对的进程（成功终止后按它摘除列表行并触发回拉）
  execPid: string = '';

  // 进程因果链（溯源）：用户点进程行时一次性拉取，不随监控轮询刷新
  causalityPid: string = '';                 // 当前链对应的 PID（空 = 未加载）
  causalityQuerying: boolean = false;
  causality: CausalityReport | null = null;

  // 本地终端历史（滚入 scrollback 的行，段式带颜色，仅内存，关标签随对象释放）
  histSegs: ScreenSegment[][] = [];

  // SFTP 状态
  sftpPath: string = '/';
  sftpEntries: SftpEntry[] = [];
  treeDirs: Map<string, SftpEntry[]> = new Map();
  treeExpanded: Set<string> = new Set();
  selectedNames: string[] = [];

  // 隧道（端口转发）状态
  tunnels: TunnelInfo[] = [];

  constructor(id: string, kind: string, title: string) {
    this.id = id;
    this.kind = kind;
    this.title = title;
  }
}
