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
 * 规则表是**纯数据**，加规则不用改逻辑；分两档：
 *   block —— 高危（清盘 / 抹设备 / 删家目录 / fork 炸弹）：必须让用户**逐字打出确认词**
 *   warn  —— 影响面大但常见（重装权限、停机、清库、强推）：一次确认即可
 */
export interface GuardHit {
  /** 'block' = 需打字确认；'warn' = 一次确认 */
  level: string;
  /** 规则名（写进日志；也是 block 档要求用户打出的确认词） */
  rule: string;
  /** 面向用户的一句话：为什么危险 */
  why: string;
}

interface GuardRule {
  rule: string;
  level: string;
  why: string;
  re: RegExp;
}

// 规则一律「先看命令，再看目标」的写法，避免把 `rm -rf ./build` 这类正常操作也拦下。
// 命中即返回第一条 —— 顺序有意为之：越靠前越致命。
const RULES: GuardRule[] = [
  {
    rule: '删除根目录',
    level: 'block',
    why: '递归删除 / 或其下全部内容，系统文件会被清空且无法恢复',
    re: /(^|[;&|]\s*)rm\s+(-[a-zA-Z]+\s+)*(\/|\/\*|--no-preserve-root\s+\/)(\s|$)/,
  },
  {
    rule: '删除家目录',
    level: 'block',
    why: '递归删除家目录及其下所有文件（含密钥、配置）',
    re: /(^|[;&|]\s*)rm\s+(-[a-zA-Z]+\s+)*[~](\/|\s|$)|\brm\s+-[a-zA-Z]*r[a-zA-Z]*\s+\$HOME(\s|\/|$)/,
  },
  {
    rule: '删除当前目录全部',
    level: 'block',
    why: '删除当前目录下的所有内容（`rm -rf .*` 连隐藏文件一起删，含 .git / 密钥）',
    re: /(^|[;&|]\s*)rm\s+-[a-zA-Z]*[rf][a-zA-Z]*\s+\.(\/)?\*?(\s|$)/,
  },
  {
    rule: '抹写块设备',
    level: 'block',
    why: '直接写裸盘 / 建立文件系统，盘上原有数据全部丢失',
    re: /\bdd\b[^\n]*\bof=\/dev\/|\bmkfs(\.\w+)?\b|\b(shred|wipefs)\b[^\n]*\/dev\/|>\s*\/dev\/(sd|nvme|vd|hd|mmcblk)/,
  },
  {
    rule: 'fork 炸弹',
    level: 'block',
    why: '自复制进程会瞬间耗光进程表，机器只能硬重启',
    re: /:\s*\(\s*\)\s*\{.*:\s*\|\s*:.*\}/,
  },
  {
    rule: '覆盖关键文件',
    level: 'block',
    why: '把系统账号 / 挂载表 / 启动项清空，会导致无法登录或无法开机',
    re: />\s*\/etc\/(passwd|shadow|fstab|sudoers|hosts)\b|>\s*\/boot\//,
  },
  {
    rule: '停机 / 重启',
    level: 'warn',
    why: '会让这台机器上所有服务中断（远程执行时尤其要确认是不是本机）',
    re: /(^|[;&|]\s*)(shutdown|reboot|halt|poweroff)\b|(^|[;&|]\s*)init\s+0\b|systemctl\s+(poweroff|reboot|halt)/,
  },
  {
    rule: '递归改根权限',
    level: 'warn',
    why: '把根目录整体改成 777 / 换属主，系统会失去权限防线（且很难回滚）',
    re: /\bchmod\s+-[a-zA-Z]*R[a-zA-Z]*\s+[0-7]{3,4}\s+\/(\s|$)|\bchown\s+-[a-zA-Z]*R[a-zA-Z]*\s+\S+\s+\/(\s|$)/,
  },
  {
    rule: '清空数据库',
    level: 'warn',
    why: '删库 / 清表不可回滚，确认不是误连生产环境',
    re: /\bdrop\s+(database|table|schema)\b|\btruncate\s+table\b|\bdelete\s+from\s+\w+\s*;\s*$/i,
  },
  {
    rule: '清空 Redis',
    level: 'warn',
    why: 'FLUSHALL / FLUSHDB 会清掉整库键值（我们自己也支持 Redis 直连会话）',
    re: /\bflushall\b|\bflushdb\b/i,
  },
  {
    rule: '批量清理容器 / K8s 资源',
    level: 'warn',
    why: 'prune / delete 会成批删掉容器、卷或集群资源',
    re: /docker\s+(system|volume|image|container)\s+prune|\bkubectl\s+delete\b/i,
  },
  {
    rule: '强制推送 / 丢弃本地改动',
    level: 'warn',
    why: '强推会改写远端历史；reset --hard / clean -fd 会丢掉未提交的改动',
    re: /git\s+push\b[^\n]*(\s--force\b|\s-f\b)|\bgit\s+reset\s+--hard\b|\bgit\s+clean\s+-[a-zA-Z]*[df]/i,
  },
  {
    rule: '管道执行网络脚本',
    level: 'warn',
    why: '把远端脚本直接交给 shell 执行，内容未过目就获得了本机权限',
    re: /\b(curl|wget)\b[^\n|]*\|\s*(sudo\s+)?(ba|z|da)?sh\b/,
  },
  {
    rule: '关闭防火墙 / 强制放行',
    level: 'warn',
    why: '清空防火墙规则或关掉 SELinux 会立刻削弱主机防护',
    re: /\biptables\s+(-F|--flush)\b|\bufw\s+disable\b|\bsetenforce\s+0\b|\bsystemctl\s+(stop|disable)\s+(firewalld|ufw)\b/,
  },
];

export class DangerGuard {
  /**
   * 判定一条命令行；null = 放行。
   *
   * editedLine=true 表示这一行经过行编辑（方向键等），本地还原的内容可能不全 ——
   * 此时**额外**把「明显不完整但仍带破坏性动词」的行也拦下来（例如缓冲区只剩 `rm -rf`）。
   */
  static evaluate(command: string, editedLine: boolean = false): GuardHit | null {
    const cmd = command.trim();
    if (cmd.length === 0) {
      return null;
    }
    for (const r of RULES) {
      if (r.re.test(cmd)) {
        return { level: r.level, rule: r.rule, why: r.why };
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
