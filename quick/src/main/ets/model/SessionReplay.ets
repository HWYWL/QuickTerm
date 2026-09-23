/**
 * 会话回放（时间机器）：把录制下来的 transcript 还原成一条**可按时间播放的时间轴**。
 *
 * 为什么值得做：录制文件早就写下来了，但一直只能当「一大段文本」看 —— 而它天然带时间戳
 * 与输入/输出标注（内核 `format_record_parts` 的 `[时间] [IN|OUT] 正文` 格式）。
 * 有了时间轴就能像录像一样回放：spinner 转、进度条爬、vim 刷屏都能重演，
 * 而不是让人对着几千行文本回忆「当时屏幕长什么样」。
 *
 * 解析要点（与内核格式严格对应，见 core/recording/format.rs）：
 *   - 形如 `[2026-09-22 10:00:00.123] [OUT] 正文`；关掉时间戳/标注时会退化成
 *     `[时间] 正文` 或 `[标注] 正文` 或纯正文 —— 都按「没有时间」处理（固定节奏播放）。
 *   - 一条记录可能**多行**（内核把一段输出整体包一个前缀，内部换行原样保留），
 *     所以不匹配前缀的后续行要接到上一条上，不能当成新记录。
 *   - 大文件不做全量：只取末尾 REPLAY_RECORD_LIMIT 条（回放关心的是「最后那几分钟」，
 *     而把几万条全塞进来会让播放开始变慢、内存也涨）。
 */

/** 回放时间轴上的一个事件 */
export interface ReplayRecord {
  /** 记录时刻（epoch ms）；无时间戳格式下为 0 */
  tMs: number;
  /** IN（用户输入）/ OUT（远端输出）/ SYS（录制器写的系统行）等 */
  kind: string;
  /** 正文（可含换行） */
  text: string;
  /** 播放时间轴上的偏移（ms），已做空闲压缩 */
  playAt: number;
}

export interface ReplayTimeline {
  records: ReplayRecord[];
  /** 供「跳到某条命令」用的输入记录下标 */
  cmdIndexes: number[];
  /** 时间轴总长（ms） */
  durationMs: number;
  /** 是否因为超出上限被截断（只保留末尾） */
  truncated: boolean;
  /** 是否带时间戳（false 时按固定节奏播放） */
  timed: boolean;
}

/** 单条记录之间的空档上限：真实排障里动辄几分钟没人敲键盘，原样播放没人看得下去 */
const IDLE_CAP_MS: number = 1200;
/** 超过上限时保留的间隔（让「想了想」的停顿仍有节奏感） */
const IDLE_KEEP_MS: number = 500;
/** 无时间戳时的固定节奏 */
const FIXED_CADENCE_MS: number = 24;
/** 最多回放多少条记录（只取末尾） */
export const REPLAY_RECORD_LIMIT: number = 20000;

const RE_TIMED_LABEL = /^\[(\d{4})-(\d{2})-(\d{2}) (\d{2}):(\d{2}):(\d{2})\.(\d{3})\]\s*\[([A-Za-z_]+)\]\s?/;
const RE_TIMED_ONLY = /^\[(\d{4})-(\d{2})-(\d{2}) (\d{2}):(\d{2}):(\d{2})\.(\d{3})\]\s?/;
const RE_LABEL_ONLY = /^\[([A-Za-z_]+)\]\s?/;

/**
 * 解析 transcript 文本。
 *
 * compressIdle=true 时把长空档压到 IDLE_KEEP_MS（否则原样保留真实间隔）。
 */
export function parseReplay(text: string, compressIdle: boolean = true): ReplayTimeline {
  const all: ReplayRecord[] = [];
  let timed = false;
  let hasPrev = false;
  const lines = text.split('\n');
  // 只保留末尾：先在「行」这一级截断，避免中间数组也要全量建一遍
  const start = lines.length > REPLAY_RECORD_LIMIT * 2
    ? lines.length - REPLAY_RECORD_LIMIT * 2
    : 0;
  const truncated = start > 0;
  for (let i = start; i < lines.length; i++) {
    const line = lines[i];
    const hit = matchPrefix(line);
    if (hit === null) {
      // 续行：接到上一条（没有上一条时丢弃，例如文件头的分隔线）
      if (hasPrev) {
        all[all.length - 1].text += '\n' + line;
      }
      continue;
    }
    if (hit.tMs > 0) {
      timed = true;
    }
    const rec: ReplayRecord = { tMs: hit.tMs, kind: hit.kind, text: hit.rest, playAt: 0 };
    all.push(rec);
    hasPrev = true;
  }
  const records = all.length > REPLAY_RECORD_LIMIT
    ? all.slice(all.length - REPLAY_RECORD_LIMIT)
    : all;
  const cmdIndexes: number[] = [];
  for (let i = 0; i < records.length; i++) {
    if (records[i].kind === 'IN') {
      cmdIndexes.push(i);
    }
  }
  const durationMs = buildTimeline(records, timed, compressIdle);
  return {
    records: records,
    cmdIndexes: cmdIndexes,
    durationMs: durationMs,
    truncated: truncated || all.length > records.length,
    timed: timed,
  };
}

/** 行首前缀解析结果（ArkTS 不允许无类型对象字面量，故显式声明） */
interface LineHit {
  tMs: number;
  kind: string;
  rest: string;
}

/** 行首前缀解析；返回 null 表示这是上一条的续行 */
function matchPrefix(line: string): LineHit | null {
  const m = RE_TIMED_LABEL.exec(line);
  if (m !== null) {
    const hit: LineHit = {
      tMs: toMs(m[1], m[2], m[3], m[4], m[5], m[6], m[7]),
      kind: m[8].toUpperCase(),
      rest: line.substring(m[0].length),
    };
    return hit;
  }
  const t = RE_TIMED_ONLY.exec(line);
  if (t !== null) {
    const hit: LineHit = {
      tMs: toMs(t[1], t[2], t[3], t[4], t[5], t[6], t[7]),
      kind: 'OUT',
      rest: line.substring(t[0].length),
    };
    return hit;
  }
  const l = RE_LABEL_ONLY.exec(line);
  if (l !== null) {
    const hit: LineHit = { tMs: 0, kind: l[1].toUpperCase(), rest: line.substring(l[0].length) };
    return hit;
  }
  return null;
}

function toMs(y: string, mo: string, d: string, h: string, mi: string, s: string,
  ms: string): number {
  const year = parseInt(y, 10);
  const month = parseInt(mo, 10) - 1;
  const day = parseInt(d, 10);
  const hour = parseInt(h, 10);
  const minute = parseInt(mi, 10);
  const sec = parseInt(s, 10);
  const milli = parseInt(ms, 10);
  if (isNaN(year) || isNaN(month) || isNaN(day)) {
    return 0;
  }
  // 用本地时间构造：录制时写的就是本地时间（chrono_timestamp 取 now_local）
  return new Date(year, month, day, hour, minute, sec, milli).getTime();
}

/** 生成播放时间轴（写回每条记录的 playAt），返回总时长 */
function buildTimeline(records: ReplayRecord[], timed: boolean,
  compressIdle: boolean): number {
  let at = 0;
  let prevT = -1;
  for (let i = 0; i < records.length; i++) {
    const r = records[i];
    if (i === 0) {
      at = 0;
    } else if (timed && r.tMs > 0 && prevT > 0) {
      let gap = r.tMs - prevT;
      if (gap < 0) {
        gap = 0;  // 时钟回拨 / 跨轮转文件：当作无间隔
      }
      if (compressIdle && gap > IDLE_CAP_MS) {
        gap = IDLE_KEEP_MS;
      }
      at += gap;
    } else {
      at += FIXED_CADENCE_MS;
    }
    r.playAt = at;
    if (r.tMs > 0) {
      prevT = r.tMs;
    }
  }
  return at;
}

/** 播放时间轴上的时间显示（mm:ss） */
export function replayClock(ms: number): string {
  const total = Math.max(0, Math.floor(ms / 1000));
  const m = Math.floor(total / 60);
  const s = total % 60;
  return (m < 10 ? '0' + m : '' + m) + ':' + (s < 10 ? '0' + s : '' + s);
}
