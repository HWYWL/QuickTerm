// 资产大盘统计（登录事件 + 命令事件）
//
// 设计要点：
//   1. 按自然日分桶落盘（Preferences）。存储量是 O(天数) 而不是 O(事件数)：
//      半年也只有 180 条记录（约 9 KB），不会像事件明细那样无限膨胀，同时天然
//      支持「3 天 / 7 天 / 15 天 / 1 个月 / 全部」这类区间筛选。
//   2. 「本次」区间不走落盘数据 —— 它的语义是「打开软件到现在」，天粒度装不下，
//      改由内存计数器（session）精确承担，应用退出即归零，这正是期望语义。
//   3. 只存计数，不存命令原文、主机地址与账号：大盘不需要，也避免把用户敲过的
//      命令明文长期留在 preferences 里。
//   4. 写盘节流：每条命令都 flush 会把 preferences 打爆（一次全量 JSON 序列化），
//      改为 5 秒合并一次，另外在应用退出 / 大盘打开时强制落一次。
import { preferences } from '@kit.ArkData';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { common } from '@kit.AbilityKit';

const DOMAIN: number = 0x0000;
const PREF_NAME: string = 'quickterm';
const KEY_STATS: string = 'asset_stats';
// 保留天数：超过这个天数的桶在写盘时丢弃（半年足够覆盖「1 个月」筛选项的 6 倍余量）
const KEEP_DAYS: number = 180;
// 写盘合并窗口
const FLUSH_MS: number = 5000;
const DAY_MS: number = 86400000;

// ── 区间（大盘顶部的筛选器）────────────────────────────────────────────────
export const RANGE_SESSION: string = 'session';  // 本次（打开软件到现在）
export const RANGE_3D: string = '3d';
export const RANGE_7D: string = '7d';
export const RANGE_15D: string = '15d';
export const RANGE_30D: string = '30d';
export const RANGE_ALL: string = 'all';

export interface RangeOption {
  key: string;
  label: string;
}

export const RANGE_OPTIONS: RangeOption[] = [
  { key: RANGE_SESSION, label: '本次' },
  { key: RANGE_3D, label: '3 天' },
  { key: RANGE_7D, label: '7 天' },
  { key: RANGE_15D, label: '15 天' },
  { key: RANGE_30D, label: '1 个月' },
  { key: RANGE_ALL, label: '全部' },
];

// 区间 → 天数；0 表示不限（全部）
export function rangeToDays(key: string): number {
  if (key === RANGE_3D) {
    return 3;
  }
  if (key === RANGE_7D) {
    return 7;
  }
  if (key === RANGE_15D) {
    return 15;
  }
  if (key === RANGE_30D) {
    return 30;
  }
  return 0;
}

// ── 计数与分桶 ─────────────────────────────────────────────────────────────
export interface AssetStatCounts {
  login: number;      // 登录成功
  loginFail: number;  // 登录失败
  cmd: number;        // 命令总数
  risk: number;       // 高风险命令数
}

// 一天的计数桶。字段名刻意压到 2 字符：落盘是纯 JSON，180 条记录的键名开销也要算
interface StatBucket {
  d: string;   // 日期键 'YYYY-MM-DD'（本地时区）
  lg: number;  // 登录成功
  lf: number;  // 登录失败
  cm: number;  // 命令数
  rk: number;  // 高风险命令数
}

function emptyBucket(d: string): StatBucket {
  return { d: d, lg: 0, lf: 0, cm: 0, rk: 0 };
}

// 本地时区日期键。用 UTC 会把「今天」按东八区提前 8 小时错位，筛 3 天时少算一天
function dayKey(ts: number): string {
  const dt = new Date(ts);
  const m = dt.getMonth() + 1;
  const d = dt.getDate();
  return dt.getFullYear().toString() + '-' + (m < 10 ? '0' : '') + m.toString()
    + '-' + (d < 10 ? '0' : '') + d.toString();
}

// ── 高风险命令规则 ─────────────────────────────────────────────────────────
// 只用于分类计数，不阻断执行（拦截若要做，应另在终端前置校验里做，与本文件无关）。
// why 保留着，便于后续在大盘里下钻展示「为什么算高风险」。
interface RiskRule {
  re: RegExp;
  why: string;
}

// 注意：全部不带 g 标志。带 g 的正则带 lastIndex 状态，test() 连续调用会漏匹配
const RISK_RULES: RiskRule[] = [
  { re: /\brm\b[^|;&]*\s-[a-zA-Z]*[rR]/, why: '递归删除' },
  { re: /\bmkfs\b/, why: '格式化文件系统' },
  { re: /\bdd\b[^|;&]*\bof=\s*\/dev\//, why: '裸写块设备' },
  { re: /\/dev\/(sd[a-z]|nvme\d|hd[a-z]|vd[a-z])/, why: '直操作块设备' },
  { re: /\b(shutdown|reboot|halt|poweroff)\b/, why: '关机 / 重启' },
  { re: /\binit\s+[06]\b/, why: '切换运行级别' },
  { re: /:\s*\(\s*\)\s*\{.*\|.*&.*\}\s*;\s*:/, why: 'fork 炸弹' },
  { re: /\bchmod\s+(-[a-zA-Z]+\s+)*[0-7]*777\b/, why: '放开全部权限' },
  { re: /\bchmod\s+(-[a-zA-Z]+\s+)*-?[a-zA-Z]*R/, why: '递归改权限' },
  { re: /\bchown\s+(-[a-zA-Z]+\s+)*-[a-zA-Z]*R/, why: '递归改属主' },
  { re: /\b(iptables\s+-F|ufw\s+disable|setenforce\s+0)\b/, why: '关闭防火墙 / SELinux' },
  { re: /\b(userdel|groupdel|passwd)\b/, why: '账号变更' },
  { re: /\bkill\s+-9\s+-1\b/, why: '杀光全部进程' },
  { re: /\btruncate\s+-s\s*0\b/, why: '清空文件内容' },
  { re: /\bgit\s+push\b[^|;&]*(--force\b|\s-f\b)/, why: '强制推送' },
  { re: /\bgit\s+reset\s+--hard\b/, why: '丢弃工作区改动' },
  { re: /\b(DROP\s+(TABLE|DATABASE)|TRUNCATE\s+TABLE)\b/i, why: '删表 / 删库' },
  { re: /\bFLUSHALL\b/i, why: '清空 Redis 全部键' },
  { re: /\b(curl|wget)\b[^|]*\|\s*(sudo\s+)?(ba|z|k)?sh\b/, why: '管道执行远程脚本' },
  { re: /\bmv\s+\/[^ ]*\s+\/dev\/null/, why: '丢弃根目录内容' },
];

// 命令行是否命中高风险规则
export function isRiskyCommand(cmd: string): boolean {
  const t = cmd.trim();
  if (t.length === 0) {
    return false;
  }
  for (let i = 0; i < RISK_RULES.length; i++) {
    if (RISK_RULES[i].re.test(t)) {
      return true;
    }
  }
  return false;
}

// ── 统计仓库 ───────────────────────────────────────────────────────────────
export class AssetStats {
  private static ctx: common.Context | null = null;
  // 按日期升序的桶列表
  private static buckets: StatBucket[] = [];
  // 本次运行（内存计数，不落盘）
  private static session: AssetStatCounts = { login: 0, loginFail: 0, cmd: 0, risk: 0 };
  private static flushTimer: number = -1;
  private static loaded: boolean = false;

  // 启动时调用一次：装载历史桶
  static init(ctx: common.Context): void {
    if (AssetStats.loaded) {
      return;
    }
    AssetStats.ctx = ctx;
    AssetStats.loaded = true;
    try {
      const pref = preferences.getPreferencesSync(ctx, { name: PREF_NAME });
      const raw = pref.getSync(KEY_STATS, '[]') as string;
      const arr = JSON.parse(raw) as object[];
      if (Array.isArray(arr)) {
        for (const item of arr) {
          // 老数据 / 脏数据兜底：缺字段的桶按 0 补齐，避免 NaN 污染整张大盘
          const o = item as Record<string, Object>;
          AssetStats.buckets.push({
            d: (o['d'] as string) ?? '',
            lg: (o['lg'] as number) ?? 0,
            lf: (o['lf'] as number) ?? 0,
            cm: (o['cm'] as number) ?? 0,
            rk: (o['rk'] as number) ?? 0,
          });
        }
      }
    } catch (e) {
      hilog.info(DOMAIN, 'quickcore', 'AssetStats.load err');
    }
  }

  // 取（或创建）今天的桶
  private static today(): StatBucket {
    const key = dayKey(Date.now());
    const last = AssetStats.buckets.length > 0
      ? AssetStats.buckets[AssetStats.buckets.length - 1] : null;
    if (last !== null && last.d === key) {
      return last;
    }
    const b = emptyBucket(key);
    AssetStats.buckets.push(b);
    AssetStats.trim();
    return b;
  }

  // 丢弃超出保留期的老桶
  private static trim(): void {
    if (AssetStats.buckets.length <= KEEP_DAYS) {
      return;
    }
    AssetStats.buckets = AssetStats.buckets.slice(AssetStats.buckets.length - KEEP_DAYS);
  }

  // 记录一次登录结果（成功 / 失败）。协议与会话不落盘，仅用于本次运行
  static addLogin(ok: boolean): void {
    const b = AssetStats.today();
    if (ok) {
      AssetStats.session.login++;
      b.lg++;
    } else {
      AssetStats.session.loginFail++;
      b.lf++;
    }
    AssetStats.scheduleFlush();
  }

  // 记录一条已提交的命令
  static addCommand(cmd: string): void {
    const risky = isRiskyCommand(cmd);
    AssetStats.session.cmd++;
    const b = AssetStats.today();
    b.cm++;
    if (risky) {
      AssetStats.session.risk++;
      b.rk++;
    }
    AssetStats.scheduleFlush();
  }

  // 合并写盘：5 秒内的多次变更只落一次
  private static scheduleFlush(): void {
    if (AssetStats.flushTimer >= 0) {
      return;
    }
    AssetStats.flushTimer = setTimeout((): void => {
      AssetStats.flushTimer = -1;
      AssetStats.flush();
    }, FLUSH_MS);
  }

  // 立即落盘（应用退到后台 / 销毁前调用，避免丢最后 5 秒的数据）
  static flushNow(): void {
    if (AssetStats.flushTimer >= 0) {
      clearTimeout(AssetStats.flushTimer);
      AssetStats.flushTimer = -1;
    }
    AssetStats.flush();
  }

  private static flush(): void {
    if (AssetStats.ctx === null) {
      return;
    }
    AssetStats.trim();
    try {
      const pref = preferences.getPreferencesSync(AssetStats.ctx, { name: PREF_NAME });
      pref.putSync(KEY_STATS, JSON.stringify(AssetStats.buckets));
      pref.flush();
    } catch (e) {
      hilog.info(DOMAIN, 'quickcore', 'AssetStats.flush err');
    }
  }

  // 按区间取计数快照。返回新对象，调用方可安全塞进 @State
  static snapshot(range: string): AssetStatCounts {
    if (range === RANGE_SESSION) {
      return {
        login: AssetStats.session.login,
        loginFail: AssetStats.session.loginFail,
        cmd: AssetStats.session.cmd,
        risk: AssetStats.session.risk,
      };
    }
    const days = rangeToDays(range);
    // 「最近 N 天」含今天：N=3 时取今天 / 昨天 / 前天，起点是 now-(N-1) 天
    const cutoff = days > 0 ? dayKey(Date.now() - (days - 1) * DAY_MS) : '';
    let login = 0;
    let loginFail = 0;
    let cmd = 0;
    let risk = 0;
    for (let i = 0; i < AssetStats.buckets.length; i++) {
      const b = AssetStats.buckets[i];
      if (cutoff !== '' && b.d < cutoff) {
        continue;
      }
      login += b.lg;
      loginFail += b.lf;
      cmd += b.cm;
      risk += b.rk;
    }
    return { login: login, loginFail: loginFail, cmd: cmd, risk: risk };
  }

  // 清零历史（不含本次运行计数）。大盘上的「重置统计」入口用
  static clearHistory(): void {
    AssetStats.buckets = [];
    AssetStats.flush();
  }
}

// ── 命令行跟踪 ─────────────────────────────────────────────────────────────
// 把终端字节流还原成"用户敲了哪些命令"。所有输入都经 Index.sendTermBytes 下发，
// 在那里喂给本跟踪器即可，无需挂到键盘事件上。
//
// 明确做不到 100%：vim / top / less 这类全屏程序里的回车同样会被当成一次提交，
// 这是终端客户端的共性（本地没有远端命令行语义）。可接受的近似，
// 用 ESC 序列清空缓冲来压掉一部分（方向键、Ctrl+A/E 等行编辑会把缓冲清掉，
// 之后那行不再被结算，宁可漏计也不误判成一条带错内容的命令）。
export class CmdLineTracker {
  // 按会话分别维护：多标签同时开着时不能互相污染
  private bufs: Map<string, string> = new Map();
  // 本行是否出现过 ESC（方向键 / Home / End / 行编辑）：这些操作由远端 readline
  // 处理，本地缓冲已与真实命令行不一致。标记只用于风险判定，不影响计数
  private dirty: Map<string, boolean> = new Map();

  // 喂入一段终端输入；命中回车即结算
  feed(sid: string, bytes: Uint8Array): void {
    if (sid.length === 0) {
      return;
    }
    let buf = this.bufs.get(sid);
    if (buf === undefined) {
      buf = '';
    }
    let dy = this.dirty.get(sid) === true;
    for (let i = 0; i < bytes.length; i++) {
      const b = bytes[i];
      if (b === 13) {
        // CR：结算一行
        const cmd = buf.trim();
        if (cmd.length > 0) {
          AssetStats.addCommand(cmd);
        } else if (dy) {
          // 缓冲为空但本行经过行编辑：多半是按上箭头翻出历史命令后直接回车，
          // 确实提交了一条命令，只是内容拿不到（按「正常」计，不参与风险判定）
          AssetStats.addCommand('');
        }
        buf = '';
        dy = false;
      } else if (b === 127 || b === 8) {
        // 退格
        if (buf.length > 0) {
          buf = buf.substring(0, buf.length - 1);
        }
      } else if (b === 3 || b === 21) {
        // Ctrl+C / Ctrl+U：放弃当前行
        buf = '';
        dy = false;
      } else if (b === 27) {
        // ESC：方向键 / 行编辑的起始字节。这里不清空缓冲 —— 「按上箭头翻出历史
        // 命令再回车」是极常见的操作，清空会让这类命令完全不被统计；只置脏标记。
        // 其后的 CSI 参数字节落在下面的可打印分支之外，无需单独消费
        dy = true;
      } else if (b >= 32 && b <= 126) {
        // 只收 ASCII 可打印：中文等非 ASCII 对风险判定无意义，跳过还能避免
        // 把 UTF-8 多字节按单字节切片切坏
        buf += String.fromCharCode(b);
      }
      // 其余控制字符（Tab / Ctrl+Z 等）直接忽略
      if (buf.length > 512) {
        buf = ''; // 异常长行（如误连的二进制输出）直接丢弃，不让它撑爆内存
        dy = false;
      }
    }
    this.bufs.set(sid, buf);
    this.dirty.set(sid, dy);
  }

  // cd 补全弹窗会拦下回车、自己发命令（见 Index.sendTermBytes 的 cdPopupOpen 分支），
  // 此时缓冲内容已由弹窗处理：主动结算并清空，避免残留下来和下一条命令粘成一条
  commit(sid: string): void {
    const cmd = (this.bufs.get(sid) ?? '').trim();
    if (cmd.length > 0) {
      AssetStats.addCommand(cmd);
    }
    this.bufs.set(sid, '');
    this.dirty.set(sid, false);
  }

  // 会话关闭时清理，避免 Map 随标签数无限增长
  drop(sid: string): void {
    this.bufs.delete(sid);
    this.dirty.delete(sid);
  }
}
