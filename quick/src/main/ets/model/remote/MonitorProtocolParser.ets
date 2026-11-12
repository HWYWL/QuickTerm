/**
 * 远端监控数据解析（EVT_MONITOR / EVT_PROC）。
 * 由 pages/Index.ets 抽出（MVVM 整改 P1）。
 *
 * 解析结果直接写入传入的 TermTab（TermTab 是 @Observed 模型，赋值即驱动 UI），
 * 因此本文件不持有任何 UI 状态；阈值告警由调用方在解析完成后自行触发。
 */

import { TermTab, ProcRow } from '../TermTab';
import { DiskInfo, NetCounter } from '../Types';
import { FormatUtil } from '../FormatUtil';
import { RemoteMonitorStats, RemoteDiskStats, TREND_INTERVAL_MS, TREND_POINTS } from './MonitorStatsTypes';

/**
 * 解析 /proc 文本样本（cpu 行 + meminfo + net/dev + `__DF__` 后的 df 输出），
 * CPU 使用率与网络速率由跨次差分算出。写入 tab。
 */
export function parseMonitorText(tab: TermTab, text: string): void {
  const lines = text.split('\n');
  let cpu: number[] = [];
  const mem: Map<string, number> = new Map();
  const netRxTx: Map<string, number[]> = new Map();
  const disks: DiskInfo[] = [];
  // 整盘汇总：按挂载点去重（旧文本协议拿不到设备名，只能做到这一步）
  const diskMountSeen: Set<string> = new Set<string>();
  let diskUsedBytes = 0;
  let diskTotalBytes = 0;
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
          disks.push(new DiskInfo(path, FormatUtil.fmtSize(availKb * 1024), FormatUtil.fmtSize(sizeKb * 1024),
            Math.min(1, Math.max(0, (sizeKb - availKb) / sizeKb))));
          // 整盘汇总：同一条 df 输出里同一个挂载点只算一次（旧文本协议没有设备名，
          // 只能按挂载点去重），已用 = 总量 - 可用
          if (!diskMountSeen.has(path)) {
            diskMountSeen.add(path);
            diskTotalBytes += sizeKb * 1024;
            diskUsedBytes += (sizeKb - availKb) * 1024;
          }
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
    tab.memUsed = FormatUtil.fmtSize((memTotal - memAvail) * 1024);
    tab.memTotal = FormatUtil.fmtSize(memTotal * 1024);
  }
  const swapTotal = mem.get('SwapTotal') || 0;
  const swapFree = mem.get('SwapFree') || 0;
  if (swapTotal > 0) {
    tab.swapUsage = Math.min(100, Math.round((swapTotal - swapFree) / swapTotal * 100));
    tab.swapUsed = FormatUtil.fmtSize((swapTotal - swapFree) * 1024);
    tab.swapTotal = FormatUtil.fmtSize(swapTotal * 1024);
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
      tab.netDown = FormatUtil.fmtRate(downRate);
      tab.netUp = FormatUtil.fmtRate(upRate);
      // 采样入历史（保底窗口 60 个点，供双折线渲染）。两个方向各存一条，
      // 合成一条会把「下载 10M、上传 10K」画成一条锯齿，读不出是哪个方向
      tab.netHistory = tab.netHistory.concat(Math.min(1e6, downRate)).slice(-60);
      tab.netHistoryUp = tab.netHistoryUp.concat(Math.min(1e6, upRate)).slice(-60);
      tab.localHistory = tab.localHistory.concat(0).slice(-60);
      tab.localHistoryUp = tab.localHistoryUp.concat(0).slice(-60);
    }
    tab.lastMonitorTick = now;
    tab.netPrev = new NetCounter(rx, tx);
  }
  tab.diskList = disks.slice(0, 8);
  tab.diskUsedBytes = diskUsedBytes;
  tab.diskTotalBytes = diskTotalBytes;
  tab.diskUsage = diskTotalBytes > 0
    ? Math.min(100, Math.max(0, Math.round(diskUsedBytes / diskTotalBytes * 100)))
    : 0;
}

/**
 * 整盘用量汇总：按「设备」去重后把各文件系统的已用 / 容量相加。
 *
 * 为什么按设备去重，而不是按分区或挂载点：
 *  - 同一块盘的多个分区（/dev/sda1、/dev/sda2…）设备名不同，会被正确累加；
 *  - btrfs 子卷、bind mount 会让同一个设备出现在多个挂载点上（findmnt 的 SOURCE
 *    还带 /dev/sda1[/@home] 这种子卷后缀），不去重就会把同一块盘算两遍。
 *
 * 百分比 = Σ已用 / Σ(已用+可用)，与 df 的 Use% 同一口径：
 * 既不是各分区百分比的算术平均（小分区会被放大），也不是取最满的分区
 * （一块 8T 盘会被 20G 的 /boot 带偏）。
 */
function applyDiskSummary(tab: TermTab, disks: RemoteDiskStats[]): void {
  let used = 0;
  let total = 0;
  const seen: Set<string> = new Set<string>();
  for (const d of disks) {
    const capacity = d.used + d.available;
    if (capacity <= 0) {
      continue;
    }
    const key = diskDeviceKey(d.device);
    if (seen.has(key)) {
      continue;
    }
    seen.add(key);
    used += d.used;
    total += capacity;
  }
  tab.diskUsedBytes = used;
  tab.diskTotalBytes = total;
  tab.diskUsage = total > 0 ? Math.min(100, Math.max(0, Math.round(used / total * 100))) : 0;
}

/** findmnt 的 btrfs 子卷 SOURCE 形如 /dev/sda1[/@home]，取方括号前的设备名 */
function diskDeviceKey(device: string): string {
  const d = device.trim();
  const bracket = d.indexOf('[');
  return bracket > 0 ? d.substring(0, bracket) : d;
}

/**
 * 解析 quick-monitor 的结构化 JSON（RemoteStats）：
 * CPU 使用率与网络速率已由 Rust 采样器跨次差分计算，这里只做单位格式化与历史入栈。
 * 注意：阈值告警（checkAlerts）由调用方在返回后触发，本函数不涉及告警状态。
 */
export function parseMonitorStats(tab: TermTab, text: string): void {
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
      tab.memUsed = FormatUtil.fmtSize(s.memory.used);
      tab.memTotal = FormatUtil.fmtSize(total);
      tab.cacheUsage = Math.min(100, Math.round(s.memory.cached / total * 100));
      tab.cacheUsed = FormatUtil.fmtSize(s.memory.cached);
      tab.cacheTotal = FormatUtil.fmtSize(total);
    }
  }
  // 负载（1/5/15 分钟）
  if (s.load !== undefined && s.load !== null) {
    tab.loadText = s.load.load1.toFixed(2) + ' / ' + s.load.load5.toFixed(2) + ' / ' + s.load.load15.toFixed(2);
  }
  // 网络：Rust 已排除 lo 与虚拟网卡，汇总速率可直接使用
  if (s.network_summary !== undefined && s.network_summary !== null) {
    tab.netDown = FormatUtil.fmtRate(s.network_summary.rx_bytes_per_sec);
    tab.netUp = FormatUtil.fmtRate(s.network_summary.tx_bytes_per_sec);
    tab.netHistory = tab.netHistory.concat(Math.min(1e6, s.network_summary.rx_bytes_per_sec)).slice(-60);
    tab.netHistoryUp = tab.netHistoryUp.concat(
      Math.min(1e6, s.network_summary.tx_bytes_per_sec)).slice(-60);
    tab.localHistory = tab.localHistory.concat(0).slice(-60);
    tab.localHistoryUp = tab.localHistoryUp.concat(0).slice(-60);
  }
  if (s.networks !== undefined && s.networks !== null && s.networks.length > 0) {
    tab.netIface = s.networks[0].nic;
  }
  // 磁盘
  if (s.disks !== undefined && s.disks !== null) {
    const list: DiskInfo[] = [];
    for (const d of s.disks) {
      if (d.total > 0) {
        list.push(new DiskInfo(d.mount, FormatUtil.fmtSize(d.available), FormatUtil.fmtSize(d.total),
          Math.min(1, Math.max(0, d.use_percent / 100))));
      }
    }
    tab.diskList = list.slice(0, 8);
    applyDiskSummary(tab, s.disks);
  }
  // 趋势入栈：10s 一点（监控 2s 一轮，逐轮入栈会把 30 点窗口压成 1 分钟）
  const nowTick = Date.now();
  if (tab.trendTick === 0 || nowTick - tab.trendTick >= TREND_INTERVAL_MS) {
    tab.trendTick = nowTick;
    tab.cpuHistory = tab.cpuHistory.concat(tab.cpuUsage).slice(-TREND_POINTS);
    tab.memHistory = tab.memHistory.concat(tab.memUsage).slice(-TREND_POINTS);
  }
}

/**
 * 解析 EVT_PROC：__ME__ 后为有效用户名，
 * __PS__ 后为 ps 行；首列非数字（表头 PID）自动跳过，命令列合并内部空格。
 */
export function parseProcsText(tab: TermTab, text: string): void {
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
    if (rows.length >= 12) {
      break; // 远端 head -n 13 已限 top-12，此处兜底
    }
  }
  tab.procs = rows;
}
