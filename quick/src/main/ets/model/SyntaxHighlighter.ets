// SFTP 文本查看/编辑器的语法高亮
// 按扩展名选择注释风格 → 整体扫描出扁平 token 流 → 按行拆分。
// 纯计算、无 @State 依赖，从 Index.ets 抽出以便独立复用与测试。
import { T_TEXT_SECONDARY, T_ACCENT, T_SUCCESS, T_WARNING, T_TEXT_PRIMARY } from './Theme';

// 语法高亮 token（text 可含换行；按行拆分后不含）
export interface HlToken {
  text: string;
  color: string;
}

const HL_COLOR_COMMENT: string = T_TEXT_SECONDARY; // 注释 → muted
const HL_COLOR_KEYWORD: string = T_ACCENT;         // 关键字 → primary
const HL_COLOR_STRING: string = T_SUCCESS;         // 字符串 → success
const HL_COLOR_NUMBER: string = T_WARNING;         // 数字/布尔 → warning
const HL_COLOR_TYPE: string = '#79c0ff';           // 类型/类名
const HL_COLOR_FUNC: string = '#58a6ff';           // 函数名
const HL_COLOR_PLAIN: string = T_TEXT_PRIMARY;     // 普通文本

// 关键字 / 类型用 Set 存放：scan 里每个标识符都要判定一次，
// 数组 indexOf 是 O(词表长度)，一段几千 token 的文本会放大成几十万次比较。
const HL_KEYWORD_SET: Set<string> = new Set<string>(['if', 'else', 'elif', 'fi', 'then', 'for', 'while', 'do', 'done',
  'switch', 'case', 'default', 'break', 'continue', 'return', 'function', 'func', 'fn', 'def',
  'class', 'struct', 'enum', 'interface', 'impl', 'trait', 'type', 'let', 'var', 'const', 'final',
  'static', 'public', 'private', 'protected', 'import', 'from', 'export', 'as', 'module',
  'package', 'namespace', 'new', 'this', 'self', 'super', 'extends', 'implements', 'throw',
  'try', 'catch', 'finally', 'async', 'await', 'yield', 'lambda', 'and', 'or', 'not', 'in', 'of',
  'true', 'false', 'null', 'nil', 'none', 'undefined', 'void', 'goto', 'include', 'define',
  'require', 'use', 'match', 'where', 'loop', 'each', 'local', 'global', 'echo', 'exit',
  'readonly', 'pub', 'mut']);

const HL_TYPE_SET: Set<string> = new Set<string>(['int', 'float', 'double', 'long', 'short', 'byte', 'char', 'bool',
  'boolean', 'string', 'str', 'void', 'auto', 'unsigned', 'signed', 'size_t', 'int8', 'int16',
  'int32', 'int64', 'uint', 'uint8', 'uint16', 'uint32', 'uint64', 'f32', 'f64', 'usize',
  'isize', 'object', 'array', 'list', 'dict', 'map', 'set', 'tuple', 'number', 'bigint', 'any',
  'unknown', 'never', 'symbol', 'vector']);

// 注释风格：1=# 2=// 与 /* */ 3=-- 4=<!-- -->
const STYLE_HASH: number = 1;
const STYLE_SLASH: number = 2;
const STYLE_DASH: number = 3;
const STYLE_XML: number = 4;

const MAX_TOKENS: number = 6000;

const CH_LF: number = 10;
const CH_TAB: number = 9;
const CH_SPACE: number = 32;
const CH_HASH: number = 35;
const CH_QUOTE: number = 34;
const CH_APOS: number = 39;
const CH_BACKTICK: number = 96;
const CH_SLASH: number = 47;
const CH_STAR: number = 42;
const CH_DASH: number = 45;
const CH_LT: number = 60;
const CH_BACKSLASH: number = 92;
const CH_LPAREN: number = 40;
const CH_UNDERSCORE: number = 95;
const CH_DOT: number = 46;
const CH_X_LOW: number = 120;
const CH_X_UP: number = 88;
const CH_A_LOW: number = 97;
const CH_F_LOW: number = 102;
const CH_A_UP: number = 65;
const CH_F_UP: number = 70;
const CH_Z_UP: number = 90;
const CH_Z_LOW: number = 122;
const CH_0: number = 48;
const CH_9: number = 57;

export class SyntaxHighlighter {
  private cacheFor: string = '';
  private cacheTokens: HlToken[] = [];
  private cacheLines: HlToken[][] = [];

  // 从文件路径提取语言标签（扩展名大写，无扩展名返回 TXT）
  static langLabel(path: string): string {
    const i = path.lastIndexOf('/');
    const name = i >= 0 ? path.substring(i + 1) : path;
    const dot = name.lastIndexOf('.');
    if (dot > 0 && dot < name.length - 1) {
      return name.substring(dot + 1).toUpperCase();
    }
    return 'TXT';
  }

  // 根据扩展名返回注释风格
  static commentStyle(ext: string): number {
    const e = ext.toLowerCase();
    if (e === 'sh' || e === 'bash' || e === 'zsh' || e === 'py' || e === 'rb' ||
      e === 'yaml' || e === 'yml' || e === 'toml' || e === 'pl' || e === 'r' ||
      e === 'conf' || e === 'ini' || e === 'properties' || e === 'mk') {
      return STYLE_HASH;
    }
    if (e === 'sql' || e === 'lua') {
      return STYLE_DASH;
    }
    if (e === 'html' || e === 'htm' || e === 'xml' || e === 'svg') {
      return STYLE_XML;
    }
    return STYLE_SLASH;
  }

  // 保留空白：空格/制表符替换为非断行空格，避免 Text 组件折叠缩进
  static preserveSpaces(s: string): string {
    return s.split(' ').join('\u00A0').split('\t').join('\u00A0\u00A0\u00A0\u00A0');
  }

  // 整体扫描：返回扁平 token 流（token.text 可含换行）。超限返回空数组（退化为纯文本）
  static scan(text: string, style: number): HlToken[] {
    const tokens: HlToken[] = [];
    const n: number = text.length;
    let i: number = 0;
    while (i < n) {
      if (tokens.length > MAX_TOKENS) {
        return [];
      }
      const c: number = text.charCodeAt(i);
      // 行注释 //
      if (style === STYLE_SLASH && c === CH_SLASH && i + 1 < n && text.charCodeAt(i + 1) === CH_SLASH) {
        i = SyntaxHighlighter.pushToEol(text, tokens, i, n);
        continue;
      }
      // 块注释 /* */
      if (style === STYLE_SLASH && c === CH_SLASH && i + 1 < n && text.charCodeAt(i + 1) === CH_STAR) {
        const end: number = text.indexOf('*/', i + 2);
        const j: number = end >= 0 ? end + 2 : n;
        tokens.push({ text: text.substring(i, j), color: HL_COLOR_COMMENT });
        i = j;
        continue;
      }
      // # 注释
      if (style === STYLE_HASH && c === CH_HASH) {
        i = SyntaxHighlighter.pushToEol(text, tokens, i, n);
        continue;
      }
      // -- 注释（sql/lua）
      if (style === STYLE_DASH && c === CH_DASH && i + 1 < n && text.charCodeAt(i + 1) === CH_DASH) {
        i = SyntaxHighlighter.pushToEol(text, tokens, i, n);
        continue;
      }
      // <!-- 注释 -->
      if (style === STYLE_XML && c === CH_LT && i + 3 < n && text.substring(i, i + 4) === '<!--') {
        const end: number = text.indexOf('-->', i + 4);
        const j: number = end >= 0 ? end + 3 : n;
        tokens.push({ text: text.substring(i, j), color: HL_COLOR_COMMENT });
        i = j;
        continue;
      }
      // 字符串（单/双/反引号，支持反斜杠转义）
      if (c === CH_QUOTE || c === CH_APOS || c === CH_BACKTICK) {
        const quote: number = c;
        let j: number = i + 1;
        while (j < n) {
          if (text.charCodeAt(j) === CH_BACKSLASH && j + 1 < n) {
            j += 2;
            continue;
          }
          if (text.charCodeAt(j) === quote) {
            j++;
            break;
          }
          j++;
        }
        tokens.push({ text: text.substring(i, j), color: HL_COLOR_STRING });
        i = j;
        continue;
      }
      // 数字（含 0x 十六进制、小数点、下划线）
      if (c >= CH_0 && c <= CH_9) {
        let j: number = i;
        while (j < n) {
          const cc: number = text.charCodeAt(j);
          if ((cc >= CH_0 && cc <= CH_9) || (cc >= CH_A_LOW && cc <= CH_F_LOW) ||
            (cc >= CH_A_UP && cc <= CH_F_UP) || cc === CH_DOT || cc === CH_UNDERSCORE ||
            cc === CH_X_LOW || cc === CH_X_UP) {
            j++;
          } else {
            break;
          }
        }
        tokens.push({ text: text.substring(i, j), color: HL_COLOR_NUMBER });
        i = j;
        continue;
      }
      // 标识符（关键字 / 类型 / 函数名 / 普通）
      if ((c >= CH_A_UP && c <= CH_Z_UP) || (c >= CH_A_LOW && c <= CH_Z_LOW) || c === CH_UNDERSCORE) {
        let j: number = i;
        while (j < n) {
          const cc: number = text.charCodeAt(j);
          if ((cc >= CH_A_UP && cc <= CH_Z_UP) || (cc >= CH_A_LOW && cc <= CH_Z_LOW) ||
            (cc >= CH_0 && cc <= CH_9) || cc === CH_UNDERSCORE) {
            j++;
          } else {
            break;
          }
        }
        const word: string = text.substring(i, j);
        let color: string = HL_COLOR_PLAIN;
        if (HL_KEYWORD_SET.has(word)) {
          color = HL_COLOR_KEYWORD;
        } else if (HL_TYPE_SET.has(word)) {
          color = HL_COLOR_TYPE;
        } else {
          // 函数名：标识符后紧跟 (
          let k: number = j;
          while (k < n && (text.charCodeAt(k) === CH_SPACE || text.charCodeAt(k) === CH_TAB)) {
            k++;
          }
          if (k < n && text.charCodeAt(k) === CH_LPAREN) {
            color = HL_COLOR_FUNC;
          }
        }
        tokens.push({ text: word, color: color });
        i = j;
        continue;
      }
      // 其余（空白/标点/运算符）：连续累积成段，减少 token 数量
      let j: number = i;
      while (j < n) {
        const cc: number = text.charCodeAt(j);
        if (cc === CH_QUOTE || cc === CH_APOS || cc === CH_BACKTICK) {
          break;
        }
        if (cc >= CH_0 && cc <= CH_9) {
          break;
        }
        if ((cc >= CH_A_UP && cc <= CH_Z_UP) || (cc >= CH_A_LOW && cc <= CH_Z_LOW) ||
          cc === CH_UNDERSCORE) {
          break;
        }
        if (cc === CH_HASH && style === STYLE_HASH) {
          break;
        }
        if (cc === CH_SLASH && style === STYLE_SLASH && j + 1 < n &&
          (text.charCodeAt(j + 1) === CH_SLASH || text.charCodeAt(j + 1) === CH_STAR)) {
          break;
        }
        if (cc === CH_DASH && style === STYLE_DASH && j + 1 < n && text.charCodeAt(j + 1) === CH_DASH) {
          break;
        }
        if (cc === CH_LT && style === STYLE_XML && j + 3 < n && text.substring(j, j + 4) === '<!--') {
          break;
        }
        j++;
      }
      if (j === i) {
        j = i + 1;
      }
      tokens.push({ text: text.substring(i, j), color: HL_COLOR_PLAIN });
      i = j;
    }
    return tokens;
  }

  // 读到行尾，整段作为注释；返回新的扫描位置
  private static pushToEol(text: string, tokens: HlToken[], from: number, n: number): number {
    let j: number = from;
    while (j < n && text.charCodeAt(j) !== CH_LF) {
      j++;
    }
    tokens.push({ text: text.substring(from, j), color: HL_COLOR_COMMENT });
    return j;
  }

  // 高亮 token（带缓存：内容与路径均不变时避免重复扫描）
  tokens(text: string, path: string): HlToken[] {
    this.ensureCache(text, path);
    return this.cacheTokens;
  }

  // 高亮按行拆分（带缓存）：每行是 token 数组，text 不含换行
  lines(text: string, path: string): HlToken[][] {
    this.ensureCache(text, path);
    if (this.cacheLines.length === 0) {
      this.cacheLines = this.buildLines(this.cacheTokens);
    }
    return this.cacheLines;
  }

  // 缓存键 = 内容 + 路径（路径决定注释风格，必须参与失效判断）
  private ensureCache(text: string, path: string): void {
    const key: string = path + '\u0000' + text;
    if (this.cacheFor !== key) {
      this.cacheFor = key;
      const style: number = SyntaxHighlighter.commentStyle(SyntaxHighlighter.langLabel(path));
      this.cacheTokens = SyntaxHighlighter.scan(text, style);
      this.cacheLines = [];
    }
  }

  private buildLines(tokens: HlToken[]): HlToken[][] {
    const lines: HlToken[][] = [];
    let cur: HlToken[] = [];
    for (let i = 0; i < tokens.length; i++) {
      const t: HlToken = tokens[i];
      const parts: string[] = t.text.split('\n');
      for (let k = 0; k < parts.length; k++) {
        if (k > 0) {
          lines.push(cur);
          cur = [];
        }
        if (parts[k].length > 0) {
          cur.push({ text: SyntaxHighlighter.preserveSpaces(parts[k]), color: t.color });
        }
      }
    }
    if (cur.length > 0) {
      lines.push(cur);
    }
    // 去掉文本末尾换行产生的空行（只读查看不渲染末尾空行）
    while (lines.length > 0 && lines[lines.length - 1].length === 0) {
      lines.pop();
    }
    return lines;
  }
}
