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
  { key: 'github-dark', name: 'GitHub Dark', fg: '#c9d1d9', ansi16: ['#484f58', '#ff7b72', '#3fb950', '#d29922', '#58a6ff', '#bc8cff', '#39c5cf', '#b1bac4', '#8b949e', '#ffa198', '#3fb950', '#e3b341', '#79c0ff', '#d2a8ff', '#56d4dd', '#f0f6fc'] },
  { key: 'quick-high-contrast', name: 'Quick High Contrast', fg: '#d7dee8', ansi16: ['#1b2430', '#ff6b6b', '#6ee7b7', '#facc15', '#60a5fa', '#c084fc', '#22d3ee', '#d7dee8', '#6f7d90', '#ff8a8a', '#8ff0cb', '#fde047', '#93c5fd', '#d8b4fe', '#67e8f9', '#ffffff'] },
  { key: 'quick-high-contrast-white', name: 'Quick High Contrast White', fg: '#0b1220', ansi16: ['#111827', '#b91c1c', '#166534', '#854d0e', '#1d4ed8', '#7e22ce', '#0e7490', '#4b5563', '#374151', '#991b1b', '#14532d', '#713f12', '#1e40af', '#6b21a8', '#155e75', '#111827'] },
  { key: 'dracula', name: 'Dracula', fg: '#f8f8f2', ansi16: ['#21222c', '#ff5555', '#50fa7b', '#f1fa8c', '#bd93f9', '#ff79c6', '#8be9fd', '#f8f8f2', '#7f8fbd', '#ff6e6e', '#69ff94', '#ffffa5', '#d6acff', '#ff92df', '#a4ffff', '#ffffff'] },
  { key: 'nord', name: 'Nord', fg: '#d8dee9', ansi16: ['#3b4252', '#e78284', '#a3be8c', '#ebcb8b', '#81a1c1', '#b48ead', '#88c0d0', '#e5e9f0', '#8b94a8', '#f08a93', '#b1cc99', '#f1d59d', '#93b4d6', '#c59cbd', '#9bd3e4', '#eceff4'] },
  { key: 'monokai-pro', name: 'Monokai Pro', fg: '#fcfcfa', ansi16: ['#403e41', '#ff6188', '#a9dc76', '#ffd866', '#66d9ef', '#ab9df2', '#78dce8', '#fcfcfa', '#727072', '#ff7b9a', '#bdef83', '#ffe385', '#7ee0f5', '#bfaef7', '#8ce7f2', '#ffffff'] },
  { key: 'solarized-light', name: 'Solarized Light', fg: '#586e75', ansi16: ['#073642', '#c42b2b', '#667900', '#7a5f00', '#006fb3', '#b12a6d', '#007f79', '#657b83', '#002b36', '#a91f1f', '#556b00', '#665100', '#005f9e', '#962057', '#006b66', '#586e75'] },
  { key: 'catppuccin-mocha', name: 'Catppuccin Mocha', fg: '#cdd6f4', ansi16: ['#45475a', '#f38ba8', '#a6e3a1', '#f9e2af', '#89b4fa', '#f5c2e7', '#94e2d5', '#bac2de', '#585b70', '#f5a0b7', '#b6f0b2', '#fbe8c0', '#9cc5ff', '#f7cfed', '#a6eee2', '#cdd6f4'] },
  { key: 'tokyo-night', name: 'Tokyo Night', fg: '#a9b1d6', ansi16: ['#414868', '#f7768e', '#9ece6a', '#e0af68', '#7aa2f7', '#bb9af7', '#7dcfff', '#c0caf5', '#565f89', '#ff8ea3', '#b9f27c', '#f4c980', '#8db8ff', '#c7a9ff', '#9ae6ff', '#d5dcff'] },
  { key: 'one-dark-pro', name: 'One Dark Pro', fg: '#abb2bf', ansi16: ['#3f4451', '#ef7d86', '#98c379', '#e5c07b', '#61afef', '#c678dd', '#56b6c2', '#9aa2ad', '#8b929e', '#ef7d86', '#98c379', '#d19a66', '#61afef', '#c678dd', '#56b6c2', '#e6e6e6'] },
  { key: 'rose-pine', name: 'Rosé Pine', fg: '#e0def4', ansi16: ['#26233a', '#eb6f92', '#9ccfd8', '#f6c177', '#9ccfd8', '#c4a7e7', '#5db0c4', '#e0def4', '#6e6a86', '#ff86a4', '#b7e3ea', '#ffd18f', '#b7e3ea', '#d3b7f3', '#5db0c4', '#f2e9f6'] },
  { key: 'gruvbox-dark', name: 'Gruvbox Dark', fg: '#ebdbb2', ansi16: ['#3c3836', '#ff6f61', '#b8bb26', '#fabd2f', '#83a598', '#d3869b', '#8ec07c', '#d5c4a1', '#928374', '#ff5f52', '#c7d94c', '#ffd75f', '#9bbdb0', '#e19ab0', '#a3d39c', '#fbf1c7'] },
  { key: 'github-light', name: 'GitHub Light', fg: '#1f2328', ansi16: ['#1f2328', '#cf222e', '#116329', '#9a6700', '#0969da', '#8250df', '#1b7c83', '#6e7781', '#57606a', '#a40e26', '#1a7f37', '#7d4e00', '#218bff', '#a475f9', '#3192aa', '#8c959f'] },
  { key: 'catppuccin-latte', name: 'Catppuccin Latte', fg: '#4c4f69', ansi16: ['#5c5f77', '#d20f39', '#2d7f1f', '#9a5d00', '#1558d6', '#b13c9a', '#0b747b', '#6c6f85', '#6c6f85', '#d20f39', '#2d7f1f', '#9a5d00', '#1558d6', '#b13c9a', '#0b747b', '#4c4f69'] },
  { key: 'rose-pine-dawn', name: 'Rosé Pine Dawn', fg: '#575279', ansi16: ['#575279', '#9f4a61', '#35717a', '#9a6200', '#3d7699', '#7b6098', '#286983', '#797593', '#797593', '#8f3f56', '#35717a', '#805000', '#326985', '#6f548a', '#1f5e75', '#575279'] },
  { key: 'nord-light', name: 'Nord Light', fg: '#2e3440', ansi16: ['#2e3440', '#9f4f59', '#3f7a38', '#8a5b00', '#4e6f96', '#76566f', '#3c6f7d', '#4c566a', '#4c566a', '#8d424b', '#346b2e', '#734b00', '#405f82', '#76566f', '#3c6f7d', '#2e3440'] },
  { key: 'one-light', name: 'One Light', fg: '#383a42', ansi16: ['#383a42', '#b74137', '#367d35', '#8d5c00', '#2f65de', '#a626a4', '#0184bc', '#696c77', '#696c77', '#b74137', '#367d35', '#8d5c00', '#2f65de', '#8f1f8d', '#006f9e', '#383a42'] },
  // 与 model/AppTheme.ets 的 apple 外观主题配套（浅色磨砂）：黑/白取自 ink+body，
  // 红/绿/黄/蓝取 Apple 的语义色（深色档保证在白色底上的对比度），
  // 亮色档整体提亮一档。刻意避开 Action Blue 之外的第二个品牌色。
  { key: 'apple-light', name: 'Apple Light', fg: '#1d1d1f', ansi16: ['#1d1d1f', '#c9252d', '#1d8a3f', '#a86a00', '#0066cc', '#8f3fa8', '#0b7285', '#7a7a7a', '#555555', '#d9484f', '#28a04c', '#bf7c00', '#2997ff', '#a855c4', '#0f8fa3', '#1d1d1f'] },
  // 与 model/AppTheme.ets 的 apple-liquid 外观主题配套（液态玻璃）。
  // 与 apple-light 同源，但玻璃面板透出的彩色氛围底会压低文字对比度，
  // 故深色档整体再压深一档、前景取更冷的近黑（#0b1220），保证白玻璃上依旧锐利；
  // 亮色档不追高亮度，克制在能看清的区间，避免彩色底上「亮色反而糊」。
  { key: 'apple-liquid-light', name: 'Apple Liquid Glass', fg: '#0b1220', ansi16: ['#0b1220', '#b3161f', '#0f7a36', '#8a5a00', '#0a6fd6', '#7b3399', '#0a6a7d', '#6b7789', '#4a5666', '#cf3038', '#149146', '#a86f00', '#0a84ff', '#9440b8', '#0d8398', '#0b1220'] },
  // 与 model/AppTheme.ets 的 harmony-light 外观主题配套（鸿蒙沉浸光感 · 浅色）。
  // 直接取 HarmonyOS 系统资源：常规档用 id_color_palette* 与 id_color_emphasize，
  // 亮色档用 id_color_palette_aux*（官方给定的「同色相更浅一档」），
  // 0/7/8 号位取文本色的三档灰（规范里没有纯黑/纯白的终端语义，文本色最贴切），
  // 15 号位（亮白）在浅色底上不可见，按浅色终端惯例回落成最深的一级文本色。
  { key: 'harmony-light', name: 'HarmonyOS Light', fg: '#181819', ansi16: ['#181819', '#E84026', '#64BB5C', '#F9A01E', '#0A59F7', '#AC49F5', '#46B1E3', '#606162', '#919293', '#E87361', '#92C48D', '#F9BC64', '#317AF7', '#C386F0', '#86C5E3', '#181819'] },
  // 与 model/AppTheme.ets 的 harmony-dark 外观主题配套（鸿蒙沉浸光感 · 深色）。
  // 全部取系统资源的深色档：palette8/4/10/6/2 与 emphasize/connected，亮色档同样用 aux*；
  // 0 号位在纯黑底上取 20% 白（#333333，即深色分隔线）才看得见，7 号位取一级文本深色档。
  { key: 'harmony-dark', name: 'HarmonyOS Dark', fg: '#DBDBDB', ansi16: ['#333333', '#D94838', '#5BA854', '#E08C3A', '#317AF7', '#8C55C2', '#4796C4', '#DBDBDB', '#666666', '#E87361', '#92C48D', '#F9BC64', '#5291FF', '#C386F0', '#86C5E3', '#FFFFFF'] },
  // 与 model/AppTheme.ets 的 win98 外观主题配套（Windows 98）。
  // 直接就是 VGA / Windows 控制台的 16 色标准值（8 个常规 + 8 个高亮），
  // 一个数都没改 —— 这套色板本身就是当年那台机器的色板，不存在「取色」问题，
  // 前景沿用经典控制台的浅灰 #C0C0C0（即 VGA 7 号位）。
  { key: 'win98', name: 'Windows 98 Console', fg: '#C0C0C0', ansi16: ['#000000', '#800000', '#008000', '#808000', '#000080', '#800080', '#008080', '#C0C0C0', '#808080', '#FF0000', '#00FF00', '#FFFF00', '#0000FF', '#FF00FF', '#00FFFF', '#FFFFFF'] },
  // 与 model/AppTheme.ets 的 winxp 外观主题配套。XP 自带的控制台用的也是上面那套 VGA 板
  // （同一个 conhost），但这里改用微软官方文档化的 Campbell 方案（Windows Console
  // color schemes）：一是避免与 Win98 主题的终端配色逐字节重复（选哪个都看不出区别
  // 就没意义了），二是 Campbell 本就是 VGA 的官方现代化后继、同样有出处。
  { key: 'winxp', name: 'Windows Console (Campbell)', fg: '#CCCCCC', ansi16: ['#0C0C0C', '#C50F1F', '#13A10E', '#C19C00', '#0037DA', '#881798', '#3A96DD', '#CCCCCC', '#767676', '#E74856', '#16C60C', '#F9F1A5', '#3B78FF', '#B4009E', '#61D6D6', '#F2F2F2'] },
  // 与 model/AppTheme.ets 的 win11-acrylic 外观主题配套（Windows 11 亚克力玻璃）。
  // 深色档取自 Win11 / Fluent 的系统色（浅色主题档）：Success #0F7B0F、Caution #9D5D00、
  // Critical #C42B1C、Communication blue #005FB8；紫 / 青取 Fluent 共享色板
  // （#8764B8 / #038387，规范里没有终端语义色，共享色板是最近的一档）。
  // 亮色档取同族更亮一档（#D13438 / #13A10E / #C19C00 / #0078D4 / #B146C2 / #00B7C3）。
  // 0/15 号位取文本色 —— 浅底上「亮白」不可见，按浅色终端惯例回落成最深文本色；
  // 7/8 号位取中性灰阶且 8 比 7 **更深**（浅色底上「亮」等于更看不清），与 apple-liquid-light 同法。
  { key: 'win11-acrylic', name: 'Windows 11 Acrylic', fg: '#0f1b2d', ansi16: ['#0f1b2d', '#c42b1c', '#0f7b0f', '#9d5d00', '#005fb8', '#8764b8', '#038387', '#6b7a94', '#4f5f7a', '#d13438', '#13a10e', '#c19c00', '#0078d4', '#b146c2', '#00b7c3', '#0f1b2d'] },
];

let activeTheme: TermTheme = TERM_THEMES[0];

// 按	key 切换主题（未匹配时回退默认）
export function setTermThemeByKey(key: string): void {
  const found = TERM_THEMES.find((t: TermTheme): boolean => t.key === key);
  activeTheme = found ?? TERM_THEMES[0];
}

// 终端配色 key 是否有效。给「落盘的 key 已随外观主题被移除」这种迁移场景用 ——
// 那种情况下 setTermThemeByKey 会静默退回 TERM_THEMES[0]，而那一套未必配得上
// 当前外观主题（见 Index.loadTermPrefs 的注释）。
export function hasTermTheme(key: string): boolean {
  return TERM_THEMES.some((t: TermTheme): boolean => t.key === key);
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

// 预设规则的版本号。**每次改动 defaultHighlightRules 的预设集都必须 +1** ——
// 规则是持久化在偏好里的（Index.loadTermPrefs 优先读落盘那份），
// 只改预设表对老用户完全不生效，必须靠这个版本号触发一次性迁移。
export const HL_RULES_REV: number = 2;

/**
 * 把偏好里存着的规则升级到当前预设版本。
 *
 * 语义：预设规则以**新表为准**（名称 / 正则 / 颜色 / 大小写全部换成新的），但保留用户在
 * 旧版里对这些规则的**开关状态** —— 关掉的那几条不该在升级后被重新打开。
 * 自定义规则原样保留，排在预设之后。
 *
 * 敢覆盖预设的正则与名称，是因为它们是内置规则的「官方定义」，改版正是它们存在的意义；
 * 代价是：用户若在旧版改过某条内置规则的正则/颜色，那次修改会随升级被覆盖。
 * 这比「新预设永远不生效」要好 —— 后者会让改预设这件事失去意义。
 */
export function migrateHighlightRules(saved: HighlightRule[]): HighlightRule[] {
  const custom = saved.filter((r: HighlightRule): boolean => !r.builtin);
  const merged: HighlightRule[] = defaultHighlightRules().map((r: HighlightRule): HighlightRule => {
    const prev = saved.find((s: HighlightRule): boolean => s.builtin && s.id === r.id);
    if (prev === undefined) {
      return r;
    }
    return { id: r.id, name: r.name, pattern: r.pattern, color: r.color,
      ignoreCase: r.ignoreCase, enabled: prev.enabled, builtin: true };
  });
  return merged.concat(custom);
}

/**
 * 预设规则（覆盖 IP/端口、日志级别、文件权限、时间、链接、文件大小、shell 语法、数字）。
 *
 * ⚠️ 数组顺序**就是优先级**：computeHighlights 对重叠区间「先命中优先」，所以越具体的
 * 规则必须排得越靠前。数字规则最泛（几乎每行日志都有数字），必须垫底 —— 否则它会把
 * 文件大小里的 "1.5"、时间里的 "12:34:56" 整段先吃掉，那两条规则就再也命不中了。
 *
 * 改动此表时记得把 HL_RULES_REV 加一。
 */
export function defaultHighlightRules(): HighlightRule[] {
  const mk = (id: string, name: string, pattern: string, color: string,
    ignoreCase: boolean): HighlightRule => {
    return { id: id, name: name, pattern: pattern, color: color, ignoreCase: ignoreCase,
      enabled: true, builtin: true };
  };
  const ip = '(\\d+\\.){3}\\d+(:\\d+)?';
  // 权限位：ls -l 首列的 drwxr-xr-x / -rw-r--r-- / lrwxrwxrwx …
  const perm = '(d|-|l|b|c|p|s)((r|-)(w|-)(x|-)){3}';
  // 时间：syslog 的 "Sep 20 12:34:56" / ISO 的 2026-09-20T12:34:56 / 裸的 12:34(:56)
  const ts = '(Jan|Feb|Mar|Apr|May|Jun|Jul|Aug|Sep|Oct|Nov|Dec)\\s+\\d{1,2}\\s+(\\d{4}|\\d{2}:\\d{2}(:\\d{2})?)'
    + '|\\d{2}:\\d{2}(:\\d{2})?'
    + '|\\d{4}-\\d{2}-\\d{2}T\\d{2}:\\d{2}:\\d{2}';
  // 文件大小：5M / 5MB / 5MiB / 1.5G。ignoreCase 让它连小写的 kb/mb 一起匹配
  const size = '\\b\\d+(\\.\\d+)?[KMGTP]i?B?\\b';
  // 链接：Gruber 式 URL 正则的简化版，尾字符类用来甩掉句尾标点。
  // 字符类里的单引号写成 \x27：这段正则同时含 " 和 ` ，只有单引号能当字符串定界符，
  // 而单引号本身又不能直接出现 —— 用等价的 \x27 绕开，正则语义不变。
  const url = 'https?:[/]{2}[^\\s"\\x27!*(){}|\\\\\\^<>`]*[^\\s"\\x27:,.!?{}|\\\\\\^~\\[\\]`()<>]';
  const kw = '\\b(if|then|else|elif|fi|case|esac|for|select|while|until|do|done|in|function|time|coproc)\\b';
  const builtin = '\\b(echo|ls|cd|pwd|touch|mkdir|rm|rmdir|mv|cp|cat|more|less|head|tail|grep'
    + '|find|man|info|whatis|whereis|which|type|help)\\b';
  const num = '\\b\\d+(\\.\\d+)?\\b';
  return [
    mk('hl-error', 'ERROR 日志', '\\b(?:ERROR|FATAL|CRITICAL|FAIL(?:ED|URE)?)\\b', '#FF5555', true),
    mk('hl-warn', 'WARN 日志', '\\bWARN(?:ING)?\\b', '#E5C07B', true),
    mk('hl-info', 'INFO 日志', '\\bINFO\\b', '#3FB950', true),
    mk('hl-debug', 'DEBUG 日志', '\\bDEBUG\\b', '#8B949E', true),
    mk('hl-perm', '文件权限', perm, '#56D4DD', false),
    mk('hl-ts', '时间', ts, '#BC8CFF', false),
    mk('hl-ipv4', 'IP地址与端口号', ip, '#58A6FF', false),
    mk('hl-url', '链接', url, '#A5D6FF', true),
    mk('hl-size', '文件大小', size, '#F0883E', true),
    mk('hl-kw', 'Shell 关键词', kw, '#F778BA', true),
    mk('hl-builtin', '内置命令', builtin, '#7EE787', true),
    // 垫底：最泛的规则，只兜其他规则没覆盖到的数字
    mk('hl-num', '数字', num, '#79C0FF', false),
  ];
}

// ── 危险命令防火墙规则 ───────────────────────────────────────────────────
/**
 * 一条危险命令规则。
 *
 * 与文本高亮规则同一套路：**整表**持久化在偏好里、每条一个开关、内置规则不可删除。
 * 判定对象是本地还原出来的命令行（见 model/AssetStats.ets 的 CmdLineTracker），
 * 引擎在 model/DangerGuard.ets，逐条开关与自定义规则的界面在 view/DangerRulesDialog.ets。
 */
export interface DangerRule {
  id: string;
  /**
   * 规则名。block 档同时是要求用户**逐字打出**的确认词，所以不能重复、也不宜太长
   * （界面上限制 24 字，见 DangerRulesDialog）。
   */
  name: string;
  /** 正则表达式（字符串形式：要落盘、也允许用户改；判定时现编译，非法则跳过该条） */
  pattern: string;
  ignoreCase: boolean;
  /** 'block' = 需逐字确认；'warn' = 一次确认。界面上每条都能在两者间切换 */
  level: string;
  /**
   * 用户手工调过这一条的档位（内置规则的默认值不写这个字段）。
   *
   * 只为一件事存在：将来 `DG_RULES_REV` 升级时，内置规则的名称/正则/说明/等级都按**新预设表**
   * 刷新（那是「官方定义」的一部分），但用户自己调过档的那些不该被抹掉 —— 迁移时靠它区分
   * 「跟随预设」与「用户定过」。开关状态不需要这个字段：那本来就是用户的选择，迁移一律保留。
   */
  levelCustom?: boolean;
  /** 面向用户的一句话：为什么危险 */
  why: string;
  enabled: boolean;
  /** 内置规则：不可删除（可开关）；自定义规则可删可改 */
  builtin: boolean;
}

/**
 * 预设规则的版本号。**每次改动 defaultDangerRules 的预设集都必须 +1** ——
 * 规则整表持久化在偏好里（Index.loadTermPrefs 优先读落盘那份），只改预设表对老用户
 * 完全不生效，必须靠这个版本号触发一次性迁移。理由与 HL_RULES_REV 相同。
 */
export const DG_RULES_REV: number = 1;

/**
 * 把偏好里存着的规则升级到当前预设版本：预设规则以**新表为准**（名称 / 正则 / 说明 /
 * 等级换成新的），但保留用户在旧版里对每条做的选择 —— 关掉的那几条不该在升级后被重新
 * 打开；**手工调过档位的**那条等级也照旧（靠 `levelCustom` 标记区分「跟随预设」与「用户定过」）。
 * 自定义规则原样保留，排在内置之后（也就是判定顺序在后）。
 */
export function migrateDangerRules(saved: DangerRule[]): DangerRule[] {
  const custom = saved.filter((r: DangerRule): boolean => !r.builtin);
  const merged: DangerRule[] = defaultDangerRules().map((r: DangerRule): DangerRule => {
    const prev = saved.find((s: DangerRule): boolean => s.builtin && s.id === r.id);
    if (prev === undefined) {
      return r;
    }
    const keepLevel = prev.levelCustom === true;
    return { id: r.id, name: r.name, pattern: r.pattern, ignoreCase: r.ignoreCase,
      level: keepLevel ? prev.level : r.level, why: r.why, enabled: prev.enabled,
      builtin: true, levelCustom: keepLevel };
  });
  return merged.concat(custom);
}

/**
 * 内置危险规则表（14 条）。
 *
 * 两条不变式，改动时别破坏：
 *   1. **数组顺序就是判定顺序**（先命中先返回），越靠前越致命；自定义规则由
 *      migrateDangerRules 追加在末尾，所以内置规则优先。
 *   2. 一律「先看命令、再看目标」的写法，避免把 `rm -rf ./build` 这类正常操作也拦下。
 *
 * 改动此表时记得把 DG_RULES_REV 加一。
 */
export function defaultDangerRules(): DangerRule[] {
  const mk = (id: string, name: string, pattern: string, level: string, why: string,
    ignoreCase: boolean = false): DangerRule => {
    return { id: id, name: name, pattern: pattern, ignoreCase: ignoreCase, level: level,
      why: why, enabled: true, builtin: true };
  };
  return [
    mk('rm-root', '删除根目录',
      '(^|[;&|]\\s*)rm\\s+(-[a-zA-Z]+\\s+)*(\\/|\\/\\*|--no-preserve-root\\s+\\/)(\\s|$)',
      'block', '递归删除 / 或其下全部内容，系统文件会被清空且无法恢复'),
    mk('rm-home', '删除家目录',
      '(^|[;&|]\\s*)rm\\s+(-[a-zA-Z]+\\s+)*[~](\\/|\\s|$)|\\brm\\s+-[a-zA-Z]*r[a-zA-Z]*\\s+\\$HOME(\\s|\\/|$)',
      'block', '递归删除家目录及其下所有文件（含密钥、配置）'),
    mk('rm-cwd', '删除当前目录全部',
      '(^|[;&|]\\s*)rm\\s+-[a-zA-Z]*[rf][a-zA-Z]*\\s+\\.(\\/)?\\*?(\\s|$)',
      'block', '删除当前目录下的所有内容（`rm -rf .*` 连隐藏文件一起删，含 .git / 密钥）'),
    mk('disk-wipe', '抹写块设备',
      '\\bdd\\b[^\\n]*\\bof=\\/dev\\/|\\bmkfs(\\.\\w+)?\\b|\\b(shred|wipefs)\\b[^\\n]*\\/dev\\/|>\\s*\\/dev\\/(sd|nvme|vd|hd|mmcblk)',
      'block', '直接写裸盘 / 建立文件系统，盘上原有数据全部丢失'),
    mk('fork-bomb', 'fork 炸弹',
      ':\\s*\\(\\s*\\)\\s*\\{.*:\\s*\\|\\s*:.*\\}',
      'block', '自复制进程会瞬间耗光进程表，机器只能硬重启'),
    mk('overwrite-etc', '覆盖关键文件',
      '>\\s*\\/etc\\/(passwd|shadow|fstab|sudoers|hosts)\\b|>\\s*\\/boot\\/',
      'block', '把系统账号 / 挂载表 / 启动项清空，会导致无法登录或无法开机'),
    mk('shutdown', '停机 / 重启',
      '(^|[;&|]\\s*)(shutdown|reboot|halt|poweroff)\\b|(^|[;&|]\\s*)init\\s+0\\b|systemctl\\s+(poweroff|reboot|halt)',
      'warn', '会让这台机器上所有服务中断（远程执行时尤其要确认是不是本机）'),
    mk('chmod-root', '递归改根权限',
      '\\bchmod\\s+-[a-zA-Z]*R[a-zA-Z]*\\s+[0-7]{3,4}\\s+\\/(\\s|$)|\\bchown\\s+-[a-zA-Z]*R[a-zA-Z]*\\s+\\S+\\s+\\/(\\s|$)',
      'warn', '把根目录整体改成 777 / 换属主，系统会失去权限防线（且很难回滚）'),
    mk('drop-db', '清空数据库',
      '\\bdrop\\s+(database|table|schema)\\b|\\btruncate\\s+table\\b|\\bdelete\\s+from\\s+\\w+\\s*;\\s*$',
      'warn', '删库 / 清表不可回滚，确认不是误连生产环境', true),
    mk('redis-flush', '清空 Redis',
      '\\bflushall\\b|\\bflushdb\\b',
      'warn', 'FLUSHALL / FLUSHDB 会清掉整库键值（我们自己也支持 Redis 直连会话）', true),
    mk('container-prune', '批量清理容器 / K8s 资源',
      'docker\\s+(system|volume|image|container)\\s+prune|\\bkubectl\\s+delete\\b',
      'warn', 'prune / delete 会成批删掉容器、卷或集群资源', true),
    mk('git-force', '强制推送 / 丢弃本地改动',
      'git\\s+push\\b[^\\n]*(\\s--force\\b|\\s-f\\b)|\\bgit\\s+reset\\s+--hard\\b|\\bgit\\s+clean\\s+-[a-zA-Z]*[df]',
      'warn', '强推会改写远端历史；reset --hard / clean -fd 会丢掉未提交的改动', true),
    mk('curl-pipe-sh', '管道执行网络脚本',
      '\\b(curl|wget)\\b[^\\n|]*\\|\\s*(sudo\\s+)?(ba|z|da)?sh\\b',
      'warn', '把远端脚本直接交给 shell 执行，内容未过目就获得了本机权限'),
    mk('firewall-off', '关闭防火墙 / 强制放行',
      '\\biptables\\s+(-F|--flush)\\b|\\bufw\\s+disable\\b|\\bsetenforce\\s+0\\b|\\bsystemctl\\s+(stop|disable)\\s+(firewalld|ufw)\\b',
      'warn', '清空防火墙规则或关掉 SELinux 会立刻削弱主机防护'),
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

/**
 * SFTP 下载队列的一项。
 *
 * 为什么要有队列：下载与上传一样是「一次只跑一个」的后端任务（同一个会话的传输串行推进），
 * 而用户在文件面板里连点几个文件的意图是「都下下来」，不是「只下第一个、其余给我报错」。
 * 所以入队即排队，前一个结束后自动开始下一个。
 *
 * saveUri 为空表示「还没定保存位置」：位置在**轮到自己时**才问用户 —— 排队期间弹选择器
 * 会打断用户，而排在后面的文件可能最后被取消，白问一次。
 */
export class DownloadJob {
  remote: string;   // 远端绝对路径
  name: string;     // 名称（展示 + 落地文件名都用它）
  isDir: boolean;   // 目录要走递归下载接口
  // 保存位置：「另存为」返回的文件 uri。目录项预填 `name.zip`，落地就是这个 zip 文件
  //（目录下载统一打包，原因见 Index.saveDownloadedDir）
  saveUri: string;

  constructor(remote: string, name: string, isDir: boolean, saveUri: string) {
    this.remote = remote;
    this.name = name;
    this.isDir = isDir;
    this.saveUri = saveUri;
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

// 快捷键弹窗的一行/一组（设置弹窗「快捷键」分类展示用）
export interface ShortcutRowData {
  keys: string;
  desc: string;
}

export interface ShortcutGroup {
  title: string;
  rows: ShortcutRowData[];
}

// 界面设置弹窗左侧分类
export interface UIPrefItem {
  icon: Resource;
  label: string;
}

// ── quickterm 事件负载（从 Index.ets 抽出，供连接/认证弹窗组件共用）────────
export interface QuickHostKeyInfo {
  request_id: string;
  host: string;
  port: number;
  key_type: string;
  fingerprint: string;
  is_key_changed: boolean;
}

// SSH 认证请求（ssh-auth-request，snake_case）
export interface QuickSshAuthPrompt {
  request_id: string;
  connection_name: string;
  host: string;
  username: string;
  reason: string;
  prompt_kind: string; // password | passphrase | publickey | auth_method
  available_methods: string[];
  current_auth_mode: string;
  attempt: number;
  can_save: boolean;
  password_id: string | null;
}

// keyboard-interactive 提示项（otp-request，camelCase）
export interface QuickOtpItem {
  prompt: string;
  echo: boolean;
}

export interface QuickOtpPrompt {
  requestId: string;
  connectionName: string;
  name: string | null;
  instructions: string | null;
  prompts: QuickOtpItem[];
}

// 传输记录条目（下载/上传历史）
export interface TransferItem {
  name: string;
  size: number;
  time: string;   // 完成时间 HH:mm
  status: string; // 已完成 | 已取消 | 失败
  path: string;   // 保存位置（下载=本地路径，上传=远程路径）
  dir: string;    // 方向：下载 | 上传
  // ── 重试所需的两端原始信息 ──
  // 老记录没有这两个字段（读出来是 undefined）→ 界面按「不可重试」处理，
  // 不去猜路径：猜错会把文件下/传到别的地方，比不给重试更糟
  src?: string;   // 来源：下载=远端路径，上传=本地 uri
  dst?: string;   // 目标：下载=本地保存 uri，上传=远端路径
  kind?: string;  // 'file' | 'dir'（目录下载重试要走目录接口）
}

// 命令片段（名称 + 命令内容，点击发送执行）
export interface Snippet {
  id: string;
  name: string;
  command: string;
}
