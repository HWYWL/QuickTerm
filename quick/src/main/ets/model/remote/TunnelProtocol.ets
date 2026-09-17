/**
 * SSH 隧道的协议解析：运行时状态映射、地址解析、EVT_TUNNEL 增量合并。
 * 由 pages/Index.ets 抽出（MVVM 整改 P1），全部为无 UI 依赖的纯逻辑。
 */

import { TermTab, TunnelInfo } from '../TermTab';
import { TunnelAddr } from './QuickEventTypes';
import { COL_ACCENT, COL_FG_DIM, COL_GREEN, COL_RED } from './TerminalColors';

/** 隧道类型徽标色（L 本地 / R 远程 / D 动态） */
export function tunnelKindColorOf(kind: string): string {
  if (kind === 'R') {
    return COL_GREEN;
  }
  if (kind === 'D') {
    return '#b07ce8';
  }
  return COL_ACCENT;
}

/** 隧道状态文字色 */
export function tunnelStateColorOf(state: string): string {
  if (state === 'listening') {
    return COL_GREEN;
  }
  if (state === 'error') {
    return COL_RED;
  }
  return COL_FG_DIM;
}

/** 隧道状态中文文案 */
export function tunnelStateTextOf(state: string): string {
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

/** 后端 TunnelRuntimeStatus（snake_case）→ 前端 TunnelInfo.state */
export function mapTunnelRuntimeState(status: string): string {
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

/** 解析 "host:port"（host 可省略，默认 127.0.0.1） */
export function parseTunnelAddr(s: string): TunnelAddr | null {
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

/**
 * 解析 EVT_TUNNEL JSON，按 key 增量合并出新的隧道列表。
 * 返回 null 表示负载不是合法 JSON（调用方应保持原状）；否则返回合并后的列表，
 * 由调用方写回 `tab.tunnels` 并同步活动标签镜像。
 */
export function mergeTunnelEvent(tab: TermTab, json: string): TunnelInfo[] | null {
  let info: TunnelInfo;
  try {
    info = JSON.parse(json) as TunnelInfo;
  } catch (e) {
    return null;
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
  return list;
}
