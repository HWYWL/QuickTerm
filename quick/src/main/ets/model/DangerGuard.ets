/**
 * 危险命令防火墙：在命令**执行之前**判定它是否属于「一敲下去就回不了头」的那一类。
 *
 * 为什么在客户端拦得有意义：终端客户端是唯一能在回车生效前插一手的地方 ——
 * 远端的 shell 钩子（我们已经在用的 `QuickTermCommand` OSC 标记）是在命令**执行后**
 * 由 prompt 钩子上报的，`fc -ln -1` 拿到的已经是历史记录，拦不住任何东西。
 *
 * 判定对象是**本地还原出来的命令行**（见 model/AssetStats.ets 的 CmdLineTracker）：
 * - 只统计 ASCII 可打印字符，所以判定对中文等无意义内容免疫；
 * - 该行若经过行编辑（方向键 / Home / End），缓冲可能与远端真实命令行不一致 ——
 *   这类情况由调用方用 `edited` 标记放宽判定（宁可多问一次）；
 * - 反过来，全屏程序（vim/top）里的回车也会被当成一次提交，可能误报。误报的代价是
 *   多一次确认，漏报的代价是数据没了 —— 因此宁可多问。
 *
 * 规则表**不在这里**：它在 model/Types.ets 的 `defaultDangerRules()`（可落盘、可被用户
 * 逐条开关与增删），由调用方传进来（见 Index.guardIntercept）。本文件只负责「怎么判」：
 * 遍历顺序即判定顺序、先命中先返回、非法正则跳过那一条。规则分两档：
 *   block —— 高危（清盘 / 抹设备 / 删家目录 / fork 炸弹）：必须让用户**逐字打出确认词**
 *   warn  —— 影响面大但常见（重装权限、停机、清库、强推）：一次确认即可
 */
import { DangerRule } from './Types';

export interface GuardHit {
  /** 'block' = 需打字确认；'warn' = 一次确认 */
  level: string;
  /** 规则名（写进日志；也是 block 档要求用户打出的确认词） */
  rule: string;
  /** 面向用户的一句话：为什么危险 */
  why: string;
}

export class DangerGuard {
  /**
   * 判定一条命令行；null = 放行。
   *
   * `rules` 由调用方传入（含用户开关状态与自定义规则），**表里的顺序就是判定顺序**：
   * 先命中先返回，因此内置规则（排在前面）优先于自定义规则。
   *
   * editedLine=true 表示这一行经过行编辑（方向键等），本地还原的内容可能不全 ——
   * 此时**额外**把「明显不完整但仍带破坏性动词」的行也拦下来（例如缓冲区只剩 `rm -rf`）。
   */
  static evaluate(command: string, editedLine: boolean = false,
    rules: DangerRule[] = []): GuardHit | null {
    const cmd = command.trim();
    if (cmd.length === 0) {
      return null;
    }
    for (const r of rules) {
      if (!r.enabled || r.pattern.length === 0) {
        continue;
      }
      let re: RegExp;
      try {
        re = new RegExp(r.pattern, r.ignoreCase ? 'i' : '');
      } catch (e) {
        // 用户手改坏了的正则：跳过这一条，不影响其余规则（也不该让回车卡住）
        continue;
      }
      if (re.test(cmd)) {
        return { level: r.level, rule: r.name, why: r.why };
      }
    }
    // 行编辑过的行：本地缓冲残缺，但出现「破坏性动词 + 通配/根」时仍要问一次。
    // 目的只在兜住「上箭头翻出历史里的危险命令」这类最难查的路径。
    if (editedLine && DangerGuard.looksDestructive(cmd)) {
      return {
        level: 'warn',
        rule: '疑似危险命令（命令行无法完整还原）',
        why: '这一行用过方向键/行编辑，本地无法还原完整命令，但残留内容含破坏性操作；'
          + '请确认远端那一行真的是你想执行的',
      };
    }
    return null;
  }

  /** 行编辑残缺缓冲的兜底：只有「动词+致命目标」同时出现才认 */
  private static looksDestructive(cmd: string): boolean {
    const dangerVerb = /\b(rm|dd|mkfs|shred|truncate|drop|flushall|shutdown|reboot)\b/i.test(cmd);
    if (!dangerVerb) {
      return false;
    }
    return /(\/|\*|~|\$HOME)/.test(cmd);
  }

  /** block 档要求逐字打出的确认词（用规则名，用户不可能误触确认） */
  static confirmWord(hit: GuardHit): string {
    return hit.rule;
  }
}
