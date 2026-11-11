/**
 * 远端资源监控的数据契约与采样/告警配置。
 * 对应 core::monitoring::stats 的 RemoteStats JSON（quick-monitor 事件负载）。
 * 由 pages/Index.ets 抽出（MVVM 整改 P0）。
 */

/**
 * 监控趋势条：10s 一点，滚动保留 30 点（=5 分钟窗口）。
 * 监控轮询是 2s 一轮，逐轮入栈会把窗口压成 1 分钟，所以按时间降采样。
 */
export const TREND_POINTS = 30;
export const TREND_INTERVAL_MS = 10000;

/** 阈值告警：指标连续 2 次采样超阈值才提醒；同一指标 15 分钟内不重复推送 */
export const ALERT_STREAK = 2;
export const ALERT_DEDUP_MS = 900000;
/** 阈值告警的通知 id（长命令完成用 9001，区分开避免互相覆盖） */
export const ALERT_NOTIFY_ID = 9002;

/**
 * 监控探测的在途兜底上限（ms）：必须大于 Rust 侧命令超时（monitor/proc 8s、加速卡 15s）。
 * 超过该时限仍未回传即视为响应丢失（例如重连换了 sessionId），允许重新发起，
 * 否则轮询会被永久卡死。
 */
export const MONITOR_INFLIGHT_MS = 12000;
export const PROC_INFLIGHT_MS = 12000;
export const ACCEL_INFLIGHT_MS = 20000;

/**
 * 加速卡 / 容器合并采集的分段位掩码，取值与 Rust 侧 ACCEL_SECTION_* 一一对应
 * （cpp/rust/quickterm/src/ffi.rs）。传给 quickAccelQuery 后，只有被选中的分段会被
 * 拼进远端脚本并回传事件 —— 用户关掉的监控不只是不画，而是连脚本都不执行。
 */
export const ACCEL_SEC_GPU = 1;
export const ACCEL_SEC_NPU = 2;
export const ACCEL_SEC_DOCKER = 4;
/** 加速卡 = GPU + NPU，对应「加速卡监控」一个开关 */
export const ACCEL_SEC_ACCEL = ACCEL_SEC_GPU | ACCEL_SEC_NPU;
/**
 * 空采（一段都没采到东西）时允许的嗅探重试次数：首次探测常撞上刚连上时的通道抖动，
 * 一次失败就断定「远端没这块硬件」会让区块永久消失，因此给几次机会再下结论。
 */
export const ACCEL_SNIFF_MAX_TRIES = 3;

export interface RemoteSystemStats {
  hostname: string;
  uptime_sec: number;
  os: string;
  arch: string;
}

export interface RemoteLoadStats {
  load1: number;
  load5: number;
  load15: number;
}

export interface RemoteCpuCoreStats {
  id: number;
  usage: number;
}

export interface RemoteCpuStats {
  model: string;
  cores: number;
  usage: number | null;
  per_core: RemoteCpuCoreStats[];
  sample_window_ms: number | null;
  usage_source: string;
}

export interface RemoteMemoryStats {
  used: number;
  available: number;
  cached: number;
}

export interface RemoteNetworkStats {
  nic: string;
  state: string;
  rx_bytes_per_sec: number;
  tx_bytes_per_sec: number;
}

export interface RemoteNetworkSummaryStats {
  rx_bytes_per_sec: number;
  tx_bytes_per_sec: number;
}

export interface RemoteDiskStats {
  device: string;
  mount: string;
  total: number;
  /** 已用字节（df / findmnt 的 USED 列，不含文件系统保留块） */
  used: number;
  available: number;
  use_percent: number;
}

export interface RemoteMonitorStats {
  system: RemoteSystemStats;
  load: RemoteLoadStats;
  cpu: RemoteCpuStats;
  memory: RemoteMemoryStats;
  networks: RemoteNetworkStats[];
  network_summary: RemoteNetworkSummaryStats;
  disks: RemoteDiskStats[];
}
