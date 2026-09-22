/**
 * 触屏虚拟按键栏的键位表（业务数据：按键栏 UI 读它，是键位定义的唯一出处）。
 *
 * 为什么需要它：终端在平板上只能靠软键盘输入，而 Esc / Tab / 方向键 / Ctrl+C 这些
 * 软键盘根本给不出来（或要翻两层）。按键栏把这些键做成常驻一排，点一下就发字节。
 * 按键栏本身是插件（PLUGIN_KEYBAR，panel 类，默认关闭），在插件中心里开关。
 *
 * 两条约定：
 *   1. 每个键要么是**修饰键**（ctrl / alt：不改字节，只改后续按键的编码），要么带一段
 *      `bytes` —— 直接写进 PTY 的字符串，转义序列在字符串里写成 \u001b 形式。
 *   2. 这些序列与 model/KeyEncoder.ets 的物理键盘通路**必须一致**（那是同一个终端的
 *      另一条输入路径）。改这里时顺手看一眼那边，别只改一处。
 */

export interface KeyBarKey {
  id: string;
  label: string;
  /** 直接发送的字符串；修饰键为空串 */
  bytes: string;
  /** 修饰键：点击后不发送，只让下一个键带上修饰 */
  modifier?: boolean;
}

const ESC: string = '\u001b';

/** 全部可选键位。**数组顺序就是按键栏与设置页里的显示顺序** */
export const KEYBAR_KEYS: KeyBarKey[] = [
  { id: 'esc', label: 'Esc', bytes: ESC },
  { id: 'tab', label: 'Tab', bytes: '\t' },
  { id: 'ctrl', label: 'Ctrl', bytes: '', modifier: true },
  { id: 'alt', label: 'Alt', bytes: '', modifier: true },
  // 方向键：CSI 序列，与 KeyEncoder.encode 一致
  { id: 'up', label: '↑', bytes: ESC + '[A' },
  { id: 'down', label: '↓', bytes: ESC + '[B' },
  { id: 'right', label: '→', bytes: ESC + '[C' },
  { id: 'left', label: '←', bytes: ESC + '[D' },
  { id: 'home', label: 'Home', bytes: ESC + '[H' },
  { id: 'end', label: 'End', bytes: ESC + '[F' },
  { id: 'pgup', label: 'PgUp', bytes: ESC + '[5~' },
  { id: 'pgdn', label: 'PgDn', bytes: ESC + '[6~' },
  { id: 'del', label: 'Del', bytes: ESC + '[3~' },
  { id: 'ins', label: 'Ins', bytes: ESC + '[2~' },
  // 功能键：xterm 序列（F1–F4 走 SS3，F5 起走 CSI ~）。与 model/KeyEncoder.ets 的物理键盘通路一致
  { id: 'f1', label: 'F1', bytes: ESC + 'OP' },
  { id: 'f2', label: 'F2', bytes: ESC + 'OQ' },
  { id: 'f3', label: 'F3', bytes: ESC + 'OR' },
  { id: 'f4', label: 'F4', bytes: ESC + 'OS' },
  { id: 'f5', label: 'F5', bytes: ESC + '[15~' },
  { id: 'f6', label: 'F6', bytes: ESC + '[17~' },
  { id: 'f7', label: 'F7', bytes: ESC + '[18~' },
  { id: 'f8', label: 'F8', bytes: ESC + '[19~' },
  { id: 'f9', label: 'F9', bytes: ESC + '[20~' },
  { id: 'f10', label: 'F10', bytes: ESC + '[21~' },
  { id: 'f11', label: 'F11', bytes: ESC + '[23~' },
  { id: 'f12', label: 'F12', bytes: ESC + '[24~' },
  // 常用 Ctrl 组合（对照 ASCII：Ctrl+A..Z = 0x01..0x1A）
  { id: 'ctrl-c', label: 'C-c', bytes: '\u0003' },
  { id: 'ctrl-d', label: 'C-d', bytes: '\u0004' },
  { id: 'ctrl-z', label: 'C-z', bytes: '\u001a' },
  { id: 'ctrl-l', label: 'C-l', bytes: '\u000c' },
  { id: 'ctrl-r', label: 'C-r', bytes: '\u0012' },
  { id: 'ctrl-w', label: 'C-w', bytes: '\u0017' },
  { id: 'ctrl-u', label: 'C-u', bytes: '\u0015' },
  { id: 'ctrl-k', label: 'C-k', bytes: '\u000b' },
  // 软键盘上要翻页才能找到、而命令里高频的符号
  { id: 'slash', label: '/', bytes: '/' },
  { id: 'minus', label: '-', bytes: '-' },
  { id: 'pipe', label: '|', bytes: '|' },
  { id: 'tilde', label: '~', bytes: '~' },
  { id: 'dollar', label: '$', bytes: '$' },
  { id: 'amp', label: '&', bytes: '&' },
  { id: 'star', label: '*', bytes: '*' },
  { id: 'bang', label: '!', bytes: '!' },
  { id: 'bslash', label: '\\', bytes: '\\' },
  { id: 'quote', label: "'", bytes: "'" },
  { id: 'dquote', label: '"', bytes: '"' },
  { id: 'colon', label: ':', bytes: ':' },
  { id: 'semi', label: ';', bytes: ';' },
  { id: 'eq', label: '=', bytes: '=' },
  { id: 'at', label: '@', bytes: '@' },
  { id: 'hash', label: '#', bytes: '#' },
  { id: 'pct', label: '%', bytes: '%' },
  { id: 'caret', label: '^', bytes: '^' },
  { id: 'uscore', label: '_', bytes: '_' },
  { id: 'plus', label: '+', bytes: '+' },
  { id: 'lbrace', label: '{', bytes: '{' },
  { id: 'rbrace', label: '}', bytes: '}' },
  { id: 'lbrack', label: '[', bytes: '[' },
  { id: 'rbrack', label: ']', bytes: ']' },
  { id: 'lt', label: '<', bytes: '<' },
  { id: 'gt', label: '>', bytes: '>' },
  { id: 'comma', label: ',', bytes: ',' },
  { id: 'dot', label: '.', bytes: '.' },
  { id: 'quest', label: '?', bytes: '?' },
];

/**
 * 按键栏默认显示哪些键（顺序即上表顺序；逗号分隔）。用户可在插件中心点「打开」逐个勾选，
 * 选择结果以同样的 csv 形式存偏好（见 KeyBarDialog 与 toggleKeyBarKey）；
 * 这里只是**首次使用时的默认集合**，改它不影响已自定义过的用户
 */
export const KEYBAR_DEFAULT: string = 'esc,tab,ctrl,alt,up,down,left,right,ctrl-c,slash,minus,pipe,tilde';

function byId(id: string): KeyBarKey | null {
  for (const k of KEYBAR_KEYS) {
    if (k.id === id) {
      return k;
    }
  }
  return null;
}

/** 逗号分隔的偏好字符串 → 键位列表（未知 id 直接丢弃，避免改表后老配置报错） */
export function parseKeyBarKeys(csv: string): KeyBarKey[] {
  const out: KeyBarKey[] = [];
  for (const raw of csv.split(',')) {
    const id = raw.trim();
    if (id.length === 0) {
      continue;
    }
    const k = byId(id);
    if (k !== null) {
      out.push(k);
    }
  }
  return out;
}

/**
 * 切换某个键的显示状态并回写 csv（按键栏键位弹窗里的勾选动作）。
 * 新勾选的键**追加在末尾**而不是插回原位置：保持「用户加进来的排在后面」这一直觉，
 * 也让已有键的相对顺序（表顺序）稳定不变
 */
export function toggleKeyBarKey(csv: string, id: string): string {
  const ids: string[] = [];
  for (const k of parseKeyBarKeys(csv)) {
    ids.push(k.id);
  }
  const at = ids.indexOf(id);
  if (at >= 0) {
    ids.splice(at, 1);
  } else {
    ids.push(id);
  }
  return ids.join(',');
}

/** 该键当前是否显示（弹窗里的勾选态） */
export function keyBarHas(csv: string, id: string): boolean {
  for (const k of parseKeyBarKeys(csv)) {
    if (k.id === id) {
      return true;
    }
  }
  return false;
}
