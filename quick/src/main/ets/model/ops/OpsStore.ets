/**
 * 运维事件与战报数据层 —— 两个新插件共用的底座：
 *   · 「服务器病历本」：每台机器的**事件时间线**（谁连过 / 断开 / 告警 / 拦截 / 部署 / 重启）
 *   · 「每日运维战报」：当天的连接台数、命令数、最常用命令、危险拦截数
 *
 * 为什么不复用 model/AssetStats.ets：那一层是**故意的无维度计数**（只有 4 个数字 + 日期桶，
 * 注释里写明「不存命令原文、主机地址与账号」）。病历本与战报恰好需要主机维度与命令名，
 * 是两个不同的东西，混在一起会把「大盘够用就不要留明细」这条隐私取舍悄悄破坏掉。
 * 所以另起一层，并同样把隐私边界写清楚（见下面的「隐私边界」）。
 *
 * 隐私边界（重要，改代码前先读）：
 *   1. 命令**只记名字**，且只对**已知的子命令型工具**带上第二个词（`docker ps`、`git pull`），
 *      参数、路径、URL、账号一律不取 —— 战报要的是「最常用命令」，不需要复现用户敲了什么；
 *   2. 事件里的 `text` 是**我们自己拼的一句话**（类型 + 机器 + 结果），不塞原始输出；
 *   3. 主机名用 `Session.displayHost()`（host 或 host:port），不含账号密码；
 *      「谁连过」用登录账号（`user`），这是病历本的核心信息，属于有意保留。
 *
 * 容量与保留：
 *   · 事件明细保留 **30 天**，且环形上限 2000 条（防异常刷屏把偏好库撑爆）；
 *   · 按天聚合（DayOps）同样保留 30 天，条数与天数同阶（≤30 条），几乎不占空间；
 *   · 落盘走 preferences 的 'ops_log' 键，写盘节流 5 秒，退出/打开弹窗前强制落一次
 *     （与 AssetStats 同一套路，理由见其文件头）。
 */
import { preferences } from '@kit.ArkData';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { common } from '@kit.AbilityKit';

const DOMAIN: number = 0x0000;
const PREF_NAME: string = 'quickterm';
const KEY_OPS: string = 'ops_log';
/** 病历本与战报都按用户要求保留 30 天 */
export const OPS_KEEP_DAYS: number = 30;
/** 事件明细环形上限：30 天内正常用量远到不了，纯粹是防意外（例如脚本刷屏） */
export const OPS_MAX_EVENTS: number = 2000;
/** 每天最多记多少种命令名（Top 列表用不到那么多，防内存与写盘膨胀） */
const DAY_TOP_MAX: number = 40;
const FLUSH_MS: number = 5000;
const DAY_MS: number = 86400000;

// 事件类型。字符串常量而不是 enum：落盘是 JSON，字符串一目了然、加类型不用改迁移
export const OPS_CONNECT: string = 'connect';
export const OPS_DISCONNECT: string = 'disconnect';
export const OPS_ALERT: string = 'alert';
export const OPS_GUARD: string = 'guard';
export const OPS_DEPLOY: string = 'deploy';
export const OPS_REBOOT: string = 'reboot';

/** 一条事件（病历本时间线的行） */
export interface OpsEvent {
  /** 发生时刻（epoch ms） */
  t: number;
  /** 日期键 'YYYY-MM-DD'（本地日；剪枝与按天分组都按它） */
  d: string;
  /** 事件类型（OPS_* 之一） */
  k: string;
  /** 机器显示名（displayHost） */
  h: string;
  /** 哪台机器·谁连过：仅 connect 事件带账号，其余为空 */
  u: string;
  /** 我们自己拼的一句话说明（不含原始输出） */
  x: string;
}

/** 命令名计数（战报的「最常用命令」） */
export interface CmdCount {
  n: string;
  c: number;
}

/** 一天的聚合。字段名压到 2~4 字符：落盘是纯 JSON，30 条记录的键名开销也要算 */
export interface DayOps {
  d: string;
  /** 当天连过的机器（去重，按首次连接顺序） */
  hs: string[];
  /** 当天命令数 */
  cm: number;
  /** 当天危险命令拦截数 */
  gd: number;
  /** 当天命令名计数（最多 DAY_TOP_MAX 项） */
  tp: CmdCount[];
}

/** 机器列表行（病历本的列表页） */
export interface MachineRow {
  host: string;
  /** 最近一次事件时刻；0 = 只有过命令、没有留事件 */
  lastTs: number;
  connects: number;
  disconnects: number;
  alerts: number;
  guards: number;
  deploys: number;
  reboots: number;
  /** 30 天内事件总数 */
  total: number;
}

/** 时间线按天分组（时间倒序：最近的在上） */
export interface TimelineDay {
  d: string;
  items: OpsEvent[];
}

/** 近 N 日的一根柱子 */
export interface WeekBar {
  d: string;
  cm: number;
  gd: number;
}

/** 战报（一次算好交给弹窗渲染，弹窗不做计算） */
export interface OpsDailyReport {
  day: string;
  /** 当天连接台数（去重） */
  hostCount: number;
  hostList: string[];
  /** 当天连接次数（同机重连算多次） */
  connectCount: number;
  cmd: number;
  guard: number;
  alert: number;
  /** 最常用命令（已按次数降序，最多 8 项） */
  top: CmdCount[];
  /** 近 7 日柱状（含今天，末尾是今天） */
  week: WeekBar[];
  /** 30 天内事件总数，用于给「病历本」一个规模感 */
  eventTotal: number;
}

// ── 纯函数（可离线验证，无副作用、不碰任何状态）────────────────────────────

/** 本地时区日期键。用 UTC 会把「今天」按东八区错位（与 AssetStats.dayKey 同一理由）。 */
export function dayKeyOf(ts: number): string {
  const dt = new Date(ts);
  const m = dt.getMonth() + 1;
  const d = dt.getDate();
  return dt.getFullYear().toString() + '-' + (m < 10 ? '0' : '') + m.toString()
    + '-' + (d < 10 ? '0' : '') + d.toString();
}

/**
 * 空报表：给 `@State` 初值与弹窗的参数默认值用。
 *
 * ArkUI 的组件参数必须有初值，而 OpsDailyReport 字段多，就地写对象字面量既啰嗦又容易漏字段；
 * 集中在这里一处生成，将来加字段只改这里。
 */
export function emptyOpsReport(): OpsDailyReport {
  return {
    day: '', hostCount: 0, hostList: [], connectCount: 0, cmd: 0, guard: 0, alert: 0,
    top: [], week: [], eventTotal: 0,
  };
}

/** 时刻 → 'HH:MM'（时间线每行左边那个） */
export function clockOf(ts: number): string {
  const dt = new Date(ts);
  const h = dt.getHours();
  const m = dt.getMinutes();
  return (h < 10 ? '0' : '') + h.toString() + ':' + (m < 10 ? '0' : '') + m.toString();
}

/**
 * 可能带子命令的工具。只对这些工具取第二个词：
 * `docker ps` / `git pull` 比 `docker` / `git` 有用得多；而别的命令第二个词往往是
 * 路径或参数（可能含敏感值），一律不取。
 */
const SUBCOMMAND_TOOLS: string = ' docker kubectl git systemctl apt apt-get yum dnf pip pip3'
  + ' npm yarn pnpm go cargo make ssh scp rsync tar zip unzip helm terraform ansible'
  + ' redis-cli mysql psql sqlite3 journalctl supervisord nginx tmux screen ';

/** 前置包装（对「命令名」无语义，剥掉再取动词） */
const WRAPPERS: string[] = ['sudo ', 'nohup ', 'command ', '/usr/bin/env ', 'time '];

/**
 * 命令 → 「命令名」（战报的最常用命令）。
 *
 * 三步：剥掉 sudo 之类包装 → 取第一个词 → 只有已知工具才补第二个词（子命令）。
 * 参数一律丢弃：这样既够用，也让「命令明文永远不落盘」这条边界能被一句话说清。
 */
export function commandName(cmd: string): string {
  let rest = cmd.trim();
  if (rest.length === 0) {
    return '';
  }
  for (let i = 0; i < 4; i++) {
    let cut = false;
    for (const w of WRAPPERS) {
      if (rest.startsWith(w)) {
        rest = rest.substring(w.length).trim();
        cut = true;
        break;
      }
    }
    // `FOO=bar cmd`：环境变量赋值前缀同样剥掉
    const m = /^[A-Za-z_][A-Za-z0-9_]*=[^\s]*\s+/.exec(rest);
    if (m !== null) {
      rest = rest.substring(m[0].length).trim();
      cut = true;
    }
    if (!cut) {
      break;
    }
  }
  const parts = rest.split(/\s+/);
  const head = parts[0].length > 0 ? parts[0] : '';
  if (head.length === 0 || SUBCOMMAND_TOOLS.indexOf(' ' + head + ' ') < 0) {
    return head;
  }
  if (parts.length < 2) {
    return head;
  }
  const sub = parts[1];
  // 子命令必须是「像子命令的裸词」：`-l` 是选项、`/path`、`a=b`、`u@h` 都不是
  if (sub.length === 0 || sub.indexOf('-') === 0 || /[/=@:.]/.test(sub)) {
    return head;
  }
  return head + ' ' + sub;
}

/**
 * 命令 → 值得进病历本的事件类型（'' = 只是普通命令，不进时间线）。
 *
 * 这里是**推断**不是观测：`systemctl restart nginx` 大概率是一次部署/变更，但不是必然。
 * 因此事件文本里会写明「推断」，不假装是权威记录 —— 病历本的价值在「串起来看得快」，
 * 而不是「作为审计证据」。真正权威的信号（连接、断开、告警、拦截）不在此列，见各自钩子。
 */
export function commandEventKind(cmd: string): string {
  const t = cmd.trim();
  if (t.length === 0) {
    return '';
  }
  if (/(^|[;&|]\s*)(sudo\s+)?(reboot|shutdown|halt|poweroff)\b/.test(t)
    || /(^|[;&|]\s*)init\s+0\b/.test(t) || /\bsystemctl\s+(reboot|poweroff|halt)\b/.test(t)) {
    return OPS_REBOOT;
  }
  if (/\bsystemctl\s+(restart|reload|start)\b/.test(t) || /\bservice\s+\S+\s+(restart|start)\b/.test(t)
    || /\bdocker(\s+compose)?\s+(up|restart|down|rm)\b/.test(t)
    || /\bkubectl\s+(apply|rollout|set|delete|scale)\b/.test(t) || /\bgit\s+pull\b/.test(t)
    || /\bhelm\s+(upgrade|install|rollback)\b/.test(t)
    || /\b(deploy|release|publish)\b/i.test(t)) {
    return OPS_DEPLOY;
  }
  return '';
}

/**
 * 事件明细剪枝：只留 30 天内，并套上环形上限。
 *
 * 超上限时按**时刻**取最新的 N 条，而不是按数组位置截尾 —— 数组顺序是「追加顺序」，
 * 正常路径下两者一致，但一旦数据来自乱序（恢复的旧存档、将来多来源写入），
 * 按位置截断会把**最旧的**那批留住、把新的丢掉。这是断言抓出来的，别再改回去。
 */
export function pruneEvents(list: OpsEvent[], nowMs: number): OpsEvent[] {
  const cutoff = nowMs - OPS_KEEP_DAYS * DAY_MS;
  const kept = list.filter((e: OpsEvent): boolean => e.t >= cutoff);
  if (kept.length <= OPS_MAX_EVENTS) {
    return kept;
  }
  const sorted = kept.slice().sort((a: OpsEvent, b: OpsEvent): number => a.t - b.t);
  return sorted.slice(sorted.length - OPS_MAX_EVENTS);
}

/** 按天聚合剪枝：日期键早于 cutoff 的整桶丢掉（日期键可直接字典序比较） */
export function pruneDays(list: DayOps[], nowMs: number): DayOps[] {
  const cutoffDay = dayKeyOf(nowMs - OPS_KEEP_DAYS * DAY_MS);
  return list.filter((x: DayOps): boolean => x.d >= cutoffDay);
}

/** 命令名计数 +1（保持降序，超出上限的尾部丢弃） */
export function bumpTop(top: CmdCount[], name: string): CmdCount[] {
  const next: CmdCount[] = [];
  let hit = false;
  for (const it of top) {
    if (it.n === name) {
      next.push({ n: it.n, c: it.c + 1 });
      hit = true;
    } else {
      next.push({ n: it.n, c: it.c });
    }
  }
  if (!hit) {
    next.push({ n: name, c: 1 });
  }
  next.sort((a: CmdCount, b: CmdCount): number => b.c - a.c);
  return next.length > DAY_TOP_MAX ? next.slice(0, DAY_TOP_MAX) : next;
}

/** 事件列表 → 机器列表（按最近活动倒序） */
export function machinesOf(events: OpsEvent[]): MachineRow[] {
  const rows: MachineRow[] = [];
  for (const e of events) {
    if (e.h.length === 0) {
      continue;
    }
    let row: MachineRow | null = null;
    for (const r of rows) {
      if (r.host === e.h) {
        row = r;
        break;
      }
    }
    if (row === null) {
      row = {
        host: e.h, lastTs: 0, connects: 0, disconnects: 0, alerts: 0, guards: 0,
        deploys: 0, reboots: 0, total: 0,
      };
      rows.push(row);
    }
    row.total++;
    if (e.t > row.lastTs) {
      row.lastTs = e.t;
    }
    if (e.k === OPS_CONNECT) {
      row.connects++;
    } else if (e.k === OPS_DISCONNECT) {
      row.disconnects++;
    } else if (e.k === OPS_ALERT) {
      row.alerts++;
    } else if (e.k === OPS_GUARD) {
      row.guards++;
    } else if (e.k === OPS_DEPLOY) {
      row.deploys++;
    } else if (e.k === OPS_REBOOT) {
      row.reboots++;
    }
  }
  rows.sort((a: MachineRow, b: MachineRow): number => b.lastTs - a.lastTs);
  return rows;
}

/** 某台机器的事件 → 按天分组（天与天内事件都倒序） */
export function timelineOf(events: OpsEvent[], host: string): TimelineDay[] {
  const days: TimelineDay[] = [];
  for (const e of events) {
    if (e.h !== host) {
      continue;
    }
    let day: TimelineDay | null = null;
    for (const d of days) {
      if (d.d === e.d) {
        day = d;
        break;
      }
    }
    if (day === null) {
      day = { d: e.d, items: [] };
      days.push(day);
    }
    day.items.push(e);
  }
  for (const d of days) {
    d.items.sort((a: OpsEvent, b: OpsEvent): number => b.t - a.t);
  }
  days.sort((a: TimelineDay, b: TimelineDay): number => (a.d < b.d ? 1 : -1));
  return days;
}

// ── 有状态的那部分：增量记录 + 落盘 ─────────────────────────────────────────

/** 落盘结构（一个键装两段：事件明细 + 按天聚合） */
interface OpsSaved {
  events: OpsEvent[];
  days: DayOps[];
}

function emptyDay(d: string): DayOps {
  return { d: d, hs: [], cm: 0, gd: 0, tp: [] };
}

export class OpsStore {
  private static events: OpsEvent[] = [];
  private static days: DayOps[] = [];
  /** 只在 init 时存下来；**不长期持有 Preferences 句柄** —— 每次 flush 重新打开，
   *  与 AssetStats 的写法保持一致（缓存句柄会在偏好库被重新打开后失效） */
  private static ctx: common.Context | null = null;
  private static flushTimer: number = -1;

  /** 应用启动时调用一次（与 AssetStats.init 同处） */
  static init(ctx: common.Context): void {
    OpsStore.ctx = ctx;
    try {
      const pref = preferences.getPreferencesSync(ctx, { name: PREF_NAME });
      const raw = pref.getSync(KEY_OPS, '') as string;
      if (raw.length === 0) {
        return;
      }
      const saved = JSON.parse(raw) as OpsSaved;
      OpsStore.events = saved.events !== undefined && saved.events !== null ? saved.events : [];
      OpsStore.days = saved.days !== undefined && saved.days !== null ? saved.days : [];
      // 启动即剪枝：应用可能隔了一个多月才被打开，读到的是过期的历史
      const now = Date.now();
      OpsStore.events = pruneEvents(OpsStore.events, now);
      OpsStore.days = pruneDays(OpsStore.days, now);
    } catch (e) {
      // 配置损坏时从空开始，而不是让应用起不来
      hilog.error(DOMAIN, 'ops', 'load err: %{public}s', JSON.stringify(e));
      OpsStore.events = [];
      OpsStore.days = [];
    }
  }

  static flushNow(): void {
    if (OpsStore.flushTimer >= 0) {
      clearTimeout(OpsStore.flushTimer);
      OpsStore.flushTimer = -1;
    }
    OpsStore.flush();
  }

  private static flush(): void {
    const ctx = OpsStore.ctx;
    if (ctx === null) {
      return;
    }
    try {
      const pref = preferences.getPreferencesSync(ctx, { name: PREF_NAME });
      const now = Date.now();
      OpsStore.events = pruneEvents(OpsStore.events, now);
      OpsStore.days = pruneDays(OpsStore.days, now);
      const saved: OpsSaved = { events: OpsStore.events, days: OpsStore.days };
      pref.putSync(KEY_OPS, JSON.stringify(saved));
      pref.flush();
    } catch (e) {
      hilog.error(DOMAIN, 'ops', 'flush err: %{public}s', JSON.stringify(e));
    }
  }

  /** 写盘节流：每条命令都落一次会把偏好库打爆（与 AssetStats 同一理由） */
  private static scheduleFlush(): void {
    if (OpsStore.flushTimer >= 0) {
      return;
    }
    OpsStore.flushTimer = setTimeout((): void => {
      OpsStore.flushTimer = -1;
      OpsStore.flush();
    }, FLUSH_MS);
  }

  /** 取（必要时新建）今天的聚合桶 */
  private static today(): DayOps {
    const d = dayKeyOf(Date.now());
    const last = OpsStore.days.length > 0 ? OpsStore.days[OpsStore.days.length - 1] : null;
    if (last !== null && last.d === d) {
      return last;
    }
    const b = emptyDay(d);
    OpsStore.days.push(b);
    OpsStore.days = pruneDays(OpsStore.days, Date.now());
    return b;
  }

  /** 追加一条事件（自动填时刻/日期；空类型或空主机直接丢弃） */
  private static pushEvent(kind: string, host: string, user: string, text: string): void {
    if (kind.length === 0) {
      return;
    }
    const now = Date.now();
    OpsStore.events.push({
      t: now, d: dayKeyOf(now), k: kind, h: host, u: user, x: text,
    });
    // 上限保护放在这里而不是只在写盘时：长时间不落盘时内存也不该无界
    if (OpsStore.events.length > OPS_MAX_EVENTS) {
      OpsStore.events = OpsStore.events.slice(OpsStore.events.length - OPS_MAX_EVENTS);
    }
    OpsStore.scheduleFlush();
  }

  // ── 五个记录入口（对应 Index 里的五个钩子）──────────────────────────────

  /** 连接成功。账号只有这里有 —— 病历本「谁连过」就靠它 */
  static recordConnect(host: string, user: string): void {
    if (host.length === 0) {
      return;
    }
    const b = OpsStore.today();
    let seen = false;
    for (const h of b.hs) {
      if (h === host) {
        seen = true;
        break;
      }
    }
    if (!seen) {
      b.hs.push(host);
    }
    const who = user.length > 0 ? '（' + user + '）' : '';
    OpsStore.pushEvent(OPS_CONNECT, host, user, '连接成功' + who);
  }

  /**
   * 断开 / 连接错误。`text` 是**整句说明**（由调用方决定措辞）：
   * 正常断开写「连接已断开」，异常带上原因（`连接错误：<原因>`）—— 病历本上这两者要能一眼分开。
   */
  static recordDisconnect(host: string, text: string): void {
    if (host.length === 0) {
      return;
    }
    const t = text.trim();
    OpsStore.pushEvent(OPS_DISCONNECT, host, '', t.length > 0 ? t : '断开（未收到原因）');
  }

  /** 监控阈值告警（谁、哪个指标、超了多少） */
  static recordAlert(host: string, text: string): void {
    if (host.length === 0) {
      return;
    }
    OpsStore.pushEvent(OPS_ALERT, host, '', text);
  }

  /** 危险命令被拦下 */
  static recordGuard(host: string, rule: string): void {
    if (host.length === 0) {
      return;
    }
    const b = OpsStore.today();
    b.gd++;
    OpsStore.pushEvent(OPS_GUARD, host, '', '危险命令已拦截：' + rule);
  }

  /**
   * 一条命令提交（唯一入口：Index 里拿到整行命令的那处）。
   *
   * 做两件事：① 记「命令名 +1」进当天桶（战报用）；② 若它像是部署/重启，
   * 额外追加一条事件（病历本用）。命令**原文与参数都不落盘**，只落命令名。
   */
  static recordCommand(host: string, cmd: string): void {
    const name = commandName(cmd);
    if (name.length === 0) {
      return;
    }
    const b = OpsStore.today();
    b.cm++;
    b.tp = bumpTop(b.tp, name);
    const kind = commandEventKind(cmd);
    if (kind.length > 0) {
      const label = kind === OPS_REBOOT ? '重启' : '部署 / 变更';
      // 写明「推断」：这是按命令名猜的，不是权威观测
      OpsStore.pushEvent(kind, host, '', '疑似' + label + '（据命令「' + name + '」推断）');
    } else {
      // 普通命令只更新计数，不进事件明细
      OpsStore.scheduleFlush();
    }
  }

  // ── 查询（弹窗渲染用的快照）─────────────────────────────────────────────

  static machines(): MachineRow[] {
    return machinesOf(OpsStore.events);
  }

  static timeline(host: string): TimelineDay[] {
    return timelineOf(OpsStore.events, host);
  }

  /**
   * 战报：今天（`days`=1）或近 N 天。week 固定给近 7 日柱子（含今天），
   * 这样「今天没什么动静」时旁边仍有趋势可看。
   */
  static report(): OpsDailyReport {
    const now = Date.now();
    const today = OpsStore.today();
    let cmd = 0;
    let guard = 0;
    let alert = 0;
    let connectCount = 0;
    const hosts: string[] = [];
    for (const b of OpsStore.days) {
      if (b.d !== today.d) {
        continue;
      }
      cmd = b.cm;
      guard = b.gd;
      for (const h of b.hs) {
        hosts.push(h);
      }
    }
    for (const e of OpsStore.events) {
      if (e.d !== today.d) {
        continue;
      }
      if (e.k === OPS_CONNECT) {
        connectCount++;
      } else if (e.k === OPS_ALERT) {
        alert++;
      }
    }
    const week: WeekBar[] = [];
    for (let i = 6; i >= 0; i--) {
      const d = dayKeyOf(now - i * DAY_MS);
      let c = 0;
      let g = 0;
      for (const b of OpsStore.days) {
        if (b.d === d) {
          c = b.cm;
          g = b.gd;
          break;
        }
      }
      week.push({ d: d, cm: c, gd: g });
    }
    const top = today.tp.length > 8 ? today.tp.slice(0, 8) : today.tp;
    return {
      day: today.d,
      hostCount: hosts.length,
      hostList: hosts,
      connectCount: connectCount,
      cmd: cmd,
      guard: guard,
      alert: alert,
      top: top,
      week: week,
      eventTotal: OpsStore.events.length,
    };
  }

  /** 清空全部运维记录（设置/弹窗里的「清空」用；不影响 AssetStats 的计数） */
  static clearAll(): void {
    OpsStore.events = [];
    OpsStore.days = [];
    OpsStore.flushNow();
  }
}
