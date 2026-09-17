/**
 * EVT_SYSINFO 全量输出的解析（分节）：
 * `__SYS__` 之前为轻量样本（cpu/meminfo/net/dev/df），之后为 KEY=VALUE 详情。
 * 由 pages/Index.ets 抽出（MVVM 整改 P1），解析结果写入传入的 TermTab。
 */

import { TermTab, SysNetRow, SysFsRow } from '../TermTab';
import { FormatUtil } from '../FormatUtil';

export function parseSysInfoText(tab: TermTab, text: string): void {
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
          size: FormatUtil.fmtSize((parseInt(parts[1]) || 0) * 1024),
          used: FormatUtil.fmtSize((parseInt(parts[2]) || 0) * 1024),
          avail: FormatUtil.fmtSize((parseInt(parts[3]) || 0) * 1024),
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
          sent: FormatUtil.fmtSize(kv[8]),
          recv: FormatUtil.fmtSize(kv[0]),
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
      total: FormatUtil.fmtSize(memTotal * 1024),
      used: FormatUtil.fmtSize((memTotal - memAvail) * 1024),
      free: FormatUtil.fmtSize((mem.get('MemFree') || 0) * 1024),
      usage: Math.round((memTotal - memAvail) / memTotal * 1000) / 10 + '%',
      cache: FormatUtil.fmtSize(((mem.get('Buffers') || 0) + (mem.get('Cached') || 0)) * 1024),
    };
  }
  const swapTotal = mem.get('SwapTotal') || 0;
  const swapFree = mem.get('SwapFree') || 0;
  if (swapTotal > 0) {
    tab.sysSwap = {
      total: FormatUtil.fmtSize(swapTotal * 1024),
      used: FormatUtil.fmtSize((swapTotal - swapFree) * 1024),
      free: FormatUtil.fmtSize(swapFree * 1024),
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
