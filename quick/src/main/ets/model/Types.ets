// 共享数据类型：终端屏幕帧 / SFTP 条目 / 磁盘信息 / 网络计数 / 目录树节点
// 从 Index.ets 抽出，供多组件共用
import { Session } from './Session';

export class ScreenSegment {
  fg: string = '';
  bg: string = '';
  bold: boolean = false;
  inverse: boolean = false; // 反显（渲染时交换 fg/bg）
  col: number = 0; // 段起始网格列
  cells: number = 0; // 段占用的网格列数
  text: string = '';

  constructor(fg: string, bg: string, bold: boolean, inverse: boolean, col: number, cells: number, text: string) {
    this.fg = fg;
    this.bg = bg;
    this.bold = bold;
    this.inverse = inverse;
    this.col = col;
    this.cells = cells;
    this.text = text;
  }
}

export class ScreenFrame {
  rows: number = 24;
  cols: number = 80;
  cursorRow: number = 0;
  cursorCol: number = 0; // 光标网格列（col × cell 宽绝对定位）
  isAlt: number = 0;
  scrollMax: number = 0; // 实际保留的历史行数（0=无回看）
  viewOffset: number = 0; // 当前视口距实时屏底部的行数（>0=回看中）
  lines: string[] = [];
  segs: ScreenSegment[][] = [];
}

// ── 终端配色主题 ─────────────────────────────────────────────────────────
// 主题只影响 ANSI 16 色与默认前景色；终端背景由壁纸/遮罩体系管理
export interface TermTheme {
  key: string;
  name: string;
  fg: string;       // 默认前景色
  ansi16: string[]; // ANSI 16 色（0-7 标准，8-15 亮色）
}

export const TERM_THEMES: TermTheme[] = [
  {
    key: 'quickshell', name: 'QuickShell 默认', fg: '#d4d4d4',
    ansi16: ['#000000', '#CD3131', '#0DBC79', '#E5E510', '#2472C8', '#BC3FBC', '#11A8CD', '#E5E5E5',
      '#666666', '#F14C4C', '#23D18B', '#F5F543', '#3B8EEA', '#D670D6', '#29B8DB', '#FFFFFF'],
  },
  {
    key: 'dracula', name: 'Dracula', fg: '#F8F8F2',
    ansi16: ['#21222C', '#FF5555', '#50FA7B', '#F1FA8C', '#BD93F9', '#FF79C6', '#8BE9FD', '#F8F8F2',
      '#4D4D4D', '#FF6E6E', '#69FF94', '#FFFFA5', '#D6ACFF', '#FF92DF', '#A4FFFF', '#FFFFFF'],
  },
  {
    key: 'nord', name: 'Nord', fg: '#D8DEE9',
    ansi16: ['#3B4252', '#BF616A', '#A3BE8C', '#EBCB8B', '#81A1C1', '#B48EAD', '#88C0D0', '#ECEFF4',
      '#4C566A', '#BF616A', '#A3BE8C', '#EBCB8B', '#81A1C1', '#B48EAD', '#8FBCBB', '#ECEFF4'],
  },
  {
    key: 'one-dark', name: 'One Dark', fg: '#ABB2BF',
    ansi16: ['#282C34', '#E06C75', '#98C379', '#E5C07B', '#61AFEF', '#C678DD', '#56B6C2', '#ABB2BF',
      '#5C6370', '#E06C75', '#98C379', '#E5C07B', '#61AFEF', '#C678DD', '#56B6C2', '#FFFFFF'],
  },
  {
    key: 'solarized-dark', name: 'Solarized Dark', fg: '#93A1A1',
    ansi16: ['#002B36', '#DC322F', '#859900', '#B58900', '#268BD2', '#D33682', '#2AA198', '#EEE8D5',
      '#073642', '#CB4B16', '#586E75', '#657B83', '#839496', '#6C71C4', '#93A1A1', '#FDF6E3'],
  },
  {
    key: 'github-dark', name: 'GitHub Dark', fg: '#C9D1D9',
    ansi16: ['#484F58', '#FF7B72', '#3FB950', '#D29922', '#58A6FF', '#BC8CFF', '#39C5CF', '#B1BAC4',
      '#6E7681', '#FFA198', '#56D364', '#E3B341', '#79C0FF', '#D2A8FF', '#56D4DD', '#F0F6FC'],
  },
  {
    key: 'atom', name: 'Atom', fg: '#DEDEDE',
    ansi16: ['#000000', '#FD5FF1', '#87C38A', '#FFD7B1', '#85BEE7', '#C9A91D', '#87CEEB', '#E4E4E4',
      '#6C6C6C', '#FF5189', '#B1EE87', '#FFD080', '#7DC1BF', '#CEACD8', '#84B9CB', '#E4E4E4'],
  },
  {
    key: 'homebrew', name: 'Homebrew', fg: '#00FF00',
    ansi16: ['#000000', '#990000', '#00A600', '#999900', '#0000B2', '#B200B2', '#00A6B2', '#BFBFBF',
      '#666666', '#E50000', '#00D900', '#E5E500', '#0000B2', '#E500E5', '#00E5E5', '#E5E5E5'],
  },
];

let activeTheme: TermTheme = TERM_THEMES[0];

// 按	key 切换主题（未匹配时回退默认）
export function setTermThemeByKey(key: string): void {
  const found = TERM_THEMES.find((t: TermTheme): boolean => t.key === key);
  activeTheme = found ?? TERM_THEMES[0];
}

// 当前主题的默认前景色（画布默认文字色）
export function termFgColor(): string {
  return activeTheme.fg;
}

// ANSI 16 色 + 256 色 → CSS 颜色（16 色随主题切换）
export function idxToColor(n: number): string {
  if (n < 16) {
    return activeTheme.ansi16[n];
  }
  if (n < 232) {
    const v = n - 16;
    const r = Math.floor(v / 36);
    const g = Math.floor((v % 36) / 6);
    const b = v % 6;
    const rr = r === 0 ? 0 : 55 + r * 40;
    const gg = g === 0 ? 0 : 55 + g * 40;
    const bb = b === 0 ? 0 : 55 + b * 40;
    return '#' + [rr, gg, bb].map((x: number): string => x.toString(16).padStart(2, '0')).join('');
  }
  const g = 8 + (n - 232) * 10;
  const s = g.toString(16).padStart(2, '0');
  return '#' + s + s + s;
}

// ── 文本高亮规则 ─────────────────────────────────────────────────────────
export interface HighlightRule {
  id: string;
  name: string;
  pattern: string;     // 正则表达式
  color: string;       // 高亮文字色
  ignoreCase: boolean;
  enabled: boolean;
  builtin: boolean;    // 预设规则（不可删除，可改色/开关）
}

// 预设规则（覆盖 IP / 日志级别 / 时间戳）
export function defaultHighlightRules(): HighlightRule[] {
  const mk = (id: string, name: string, pattern: string, color: string,
    ignoreCase: boolean): HighlightRule => {
    return { id: id, name: name, pattern: pattern, color: color, ignoreCase: ignoreCase,
      enabled: true, builtin: true };
  };
  const ipv4 = '\\b(?:25[0-5]|2[0-4]\\d|[01]?\\d\\d?)\\.(?:25[0-5]|2[0-4]\\d|[01]?\\d\\d?)\\.(?:25[0-5]|2[0-4]\\d|[01]?\\d\\d?)\\.(?:25[0-5]|2[0-4]\\d|[01]?\\d\\d?)\\b';
  const ts = '\\d{4}-\\d{2}-\\d{2}[T ]\\d{2}:\\d{2}:\\d{2}(?:\\.\\d+)?(?:Z|[+-]\\d{2}:?\\d{2})?|\\b\\d{2}:\\d{2}:\\d{2}\\b';
  return [
    mk('hl-ipv4', 'IPv4 地址', ipv4, '#58A6FF', false),
    mk('hl-error', 'ERROR 日志', '\\b(?:ERROR|FATAL|CRITICAL|FAIL(?:ED|URE)?)\\b', '#FF5555', true),
    mk('hl-warn', 'WARN 日志', '\\bWARN(?:ING)?\\b', '#E5C07B', true),
    mk('hl-info', 'INFO 日志', '\\bINFO\\b', '#3FB950', true),
    mk('hl-debug', 'DEBUG 日志', '\\bDEBUG\\b', '#8B949E', true),
    mk('hl-ts', '时间戳', ts, '#BC8CFF', false),
  ];
}

// 单行文本的高亮区间（字符起止 + 颜色）
export interface HlSpan {
  s: number;
  e: number;
  color: string;
}

// 对一行文本按启用规则计算高亮区间（重叠时先命中优先）
export function computeHighlights(text: string, rules: HighlightRule[]): HlSpan[] {
  const spans: HlSpan[] = [];
  for (const r of rules) {
    if (!r.enabled || r.pattern.length === 0) {
      continue;
    }
    try {
      const re = new RegExp(r.pattern, r.ignoreCase ? 'gi' : 'g');
      let m: RegExpExecArray | null;
      while ((m = re.exec(text)) !== null) {
        if (m[0].length === 0) {
          break;
        }
        // 与已有区间重叠则跳过（先命中优先）
        let overlap = false;
        for (const sp of spans) {
          if (m.index < sp.e && m.index + m[0].length > sp.s) {
            overlap = true;
            break;
          }
        }
        if (!overlap) {
          spans.push({ s: m.index, e: m.index + m[0].length, color: r.color });
        }
      }
    } catch (e) {
      // 非法正则跳过
    }
  }
  spans.sort((a: HlSpan, b: HlSpan): number => a.s - b.s);
  return spans;
}

export class SftpEntry {
  name: string;
  isDir: boolean;
  size: number;
  mtime: number;

  constructor(name: string, isDir: boolean, size: number, mtime: number) {
    this.name = name;
    this.isDir = isDir;
    this.size = size;
    this.mtime = mtime;
  }
}

export class SftpTreeNode {
  path: string;
  name: string;
  depth: number;
  expanded: boolean;
  hasChildren: boolean;

  constructor(path: string, name: string, depth: number, expanded: boolean, hasChildren: boolean) {
    this.path = path;
    this.name = name;
    this.depth = depth;
    this.expanded = expanded;
    this.hasChildren = hasChildren;
  }
}

export class DiskInfo {
  path: string;
  avail: string;
  size: string;
  percent: number; // 已用占比 0~1（行底色块）

  constructor(path: string, avail: string, size: string, percent: number) {
    this.path = path;
    this.avail = avail;
    this.size = size;
    this.percent = percent;
  }
}

export class NetCounter {
  rx: number;
  tx: number;

  constructor(rx: number, tx: number) {
    this.rx = rx;
    this.tx = tx;
  }
}

// 欢迎页会话列表的一行：分组头 或 会话行（对应 welcome.slint 的 SessionInfo 展开模型）
export class WelcomeRow {
  isHeader: boolean = false;
  group: string = '';
  emptyFolder: boolean = false; // 仅存在于 extraGroups 的空文件夹
  session: Session | null = null;
}
