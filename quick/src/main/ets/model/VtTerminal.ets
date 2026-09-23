// VT100/ANSI 终端模拟器（ArkTS）
// 把后端透传的解码文本流解析成结构化 ScreenFrame（复用现有 Canvas 渲染层）。
// 输出为屏幕快照结构：lines + segs + 光标 + scrollback。
import { ScreenSegment, ScreenFrame, idxToColor } from './Types';

// serializeRow 的返回结构（ArkTS 要求对象字面量有显式声明的类型）
interface RowSnapshot {
  segs: ScreenSegment[];
  line: string;
}

class VtCell {
  ch: string = ' ';
  fg: string = '';
  bg: string = '';
  bold: boolean = false;
  inverse: boolean = false;
  wide: boolean = false;
  cont: boolean = false;

  clear(): void {
    this.ch = ' ';
    this.fg = '';
    this.bg = '';
    this.bold = false;
    this.inverse = false;
    this.wide = false;
    this.cont = false;
  }

  copyFrom(o: VtCell): void {
    this.ch = o.ch;
    this.fg = o.fg;
    this.bg = o.bg;
    this.bold = o.bold;
    this.inverse = o.inverse;
    this.wide = o.wide;
    this.cont = o.cont;
  }

  sameAttr(o: VtCell): boolean {
    return this.fg === o.fg && this.bg === o.bg && this.bold === o.bold && this.inverse === o.inverse;
  }
}

function charWidth(code: number): number {
  if (code >= 0x1100 && code <= 0x115F) return 2;
  if (code >= 0x2E80 && code <= 0x303E) return 2;
  if (code >= 0x3041 && code <= 0x33FF) return 2;
  if (code >= 0x3400 && code <= 0x4DBF) return 2;
  if (code >= 0x4E00 && code <= 0x9FFF) return 2;
  if (code >= 0xA000 && code <= 0xA4CF) return 2;
  if (code >= 0xAC00 && code <= 0xD7A3) return 2;
  if (code >= 0xF900 && code <= 0xFAFF) return 2;
  if (code >= 0xFE30 && code <= 0xFE6F) return 2;
  if (code >= 0xFF00 && code <= 0xFF60) return 2;
  if (code >= 0xFFE0 && code <= 0xFFE6) return 2;
  if (code >= 0x1F300 && code <= 0x1FAFF) return 2;
  if (code >= 0x20000 && code <= 0x3FFFD) return 2;
  return 1;
}

const SCROLLBACK_MAX = 20000;

export class VtTerminal {
  private cols: number;
  private rows: number;
  private cells: VtCell[][] = [];
  private cursorRow: number = 0;
  private cursorCol: number = 0;
  private savedRow: number = 0;
  private savedCol: number = 0;
  private scrollTop: number = 0;
  private scrollBottom: number = 0;
  private isAlt: boolean = false;
  private cursorHidden: boolean = false;
  private wrapPending: boolean = false;
  private scrollback: ScreenSegment[][] = [];

  private escState: number = 0; // 0 普通 1 ESC 2 CSI 3 OSC 4 忽略单字节
  private csiParams: number[] = [];
  private csiPrivate: boolean = false;
  private csiStr: string = '';
  private oscBuf: string = '';
  private oscBel: boolean = false;

  private curFg: string = '';
  private curBg: string = '';
  private curBold: boolean = false;
  private curInverse: boolean = false;

  constructor(cols: number, rows: number) {
    this.cols = Math.max(2, cols);
    this.rows = Math.max(1, rows);
    this.alloc();
    this.scrollBottom = this.rows - 1;
  }

  private alloc(): void {
    this.cells = [];
    for (let r = 0; r < this.rows; r++) {
      const row: VtCell[] = [];
      for (let c = 0; c < this.cols; c++) {
        row.push(new VtCell());
      }
      this.cells.push(row);
    }
  }

  /**
   * 当前网格列数（只读）。
   *
   * 为什么需要暴露：Index.onTerminalResize 的去重规则是「几何没变就不下发」，而新建标签的
   * VtTerminal 是 80x24 默认值 —— 只要这一条的画布几何恰好与上一条会话相同，去重就会把
   * resize 整个跳过，网格停在 80x24、画布却已是满高（真机现象：日志只往上顶、全挤在上半部）。
   * 调用方靠这两个值识别「网格与画布不一致」，从而强制下发一次。
   */
  getCols(): number {
    return this.cols;
  }

  /** 当前网格行数（只读）。用途见 getCols。 */
  getRows(): number {
    return this.rows;
  }

  resize(cols: number, rows: number): void {
    const nc = Math.max(2, cols);
    const nr = Math.max(1, rows);
    if (nc === this.cols && nr === this.rows) {
      return;
    }
    const oldCells = this.cells;
    const oldRows = this.rows;
    const oldCols = this.cols;
    this.cols = nc;
    this.rows = nr;
    this.alloc();
    const keepRows = Math.min(oldRows, nr);
    for (let r = 0; r < keepRows; r++) {
      const oldRow = oldCells[r];
      const newRow = this.cells[r];
      let c = 0;
      for (let oc = 0; oc < oldCols && c < nc; oc++) {
        const cell = oldRow[oc];
        if (cell.cont) {
          continue;
        }
        const w = cell.wide ? 2 : 1;
        if (c + w > nc) {
          break;
        }
        newRow[c].copyFrom(cell);
        if (w === 2) {
          newRow[c + 1].ch = ' ';
          newRow[c + 1].cont = true;
        }
        c += w;
      }
    }
    if (this.cursorRow >= nr) {
      this.cursorRow = nr - 1;
    }
    if (this.cursorCol >= nc) {
      this.cursorCol = nc - 1;
    }
    this.scrollBottom = nr - 1;
    this.scrollTop = 0;
  }

  reset(): void {
    this.alloc();
    this.cursorRow = 0;
    this.cursorCol = 0;
    this.scrollTop = 0;
    this.scrollBottom = this.rows - 1;
    this.isAlt = false;
    this.cursorHidden = false;
    this.wrapPending = false;
    this.scrollback = [];
  }

  private pushScrollback(segs: ScreenSegment[]): void {
    this.scrollback.push(segs);
    if (this.scrollback.length > SCROLLBACK_MAX) {
      this.scrollback = this.scrollback.slice(this.scrollback.length - SCROLLBACK_MAX);
    }
  }

  getFrame(): ScreenFrame {
    const f = new ScreenFrame();
    f.rows = this.rows;
    f.cols = this.cols;
    f.cursorRow = this.cursorRow;
    f.cursorCol = this.cursorCol;
    f.isAlt = this.isAlt ? 1 : 0;
    f.scrollMax = this.scrollback.length;
    f.viewOffset = 0;
    for (let r = 0; r < this.rows; r++) {
      const pair = this.serializeRow(r);
      f.segs.push(pair.segs);
      f.lines.push(pair.line);
    }
    return f;
  }

  getScrollback(): ScreenSegment[][] {
    return this.scrollback;
  }

  isCursorHidden(): boolean {
    return this.cursorHidden;
  }

  private serializeRow(r: number): RowSnapshot {
    const row = this.cells[r];
    const segs: ScreenSegment[] = [];
    let line = '';
    let i = 0;
    while (i < this.cols) {
      const cell = row[i];
      if (cell.cont) {
        line += ' ';
        i++;
        continue;
      }
      if (cell.wide) {
        segs.push(new ScreenSegment(cell.fg, cell.bg, cell.bold, cell.inverse, i, 2, cell.ch));
        line += cell.ch;
        i += 2;
        continue;
      }
      const start = i;
      let j = i;
      let text = '';
      while (j < this.cols) {
        const c = row[j];
        if (c.cont || c.wide || !c.sameAttr(cell)) {
          break;
        }
        text += c.ch;
        j++;
      }
      segs.push(new ScreenSegment(cell.fg, cell.bg, cell.bold, cell.inverse, start, j - start, text));
      line += text;
      i = j;
    }
    return { segs: segs, line: line };
  }

  private ensureCursor(): void {
    if (this.cursorRow < 0) {
      this.cursorRow = 0;
    }
    if (this.cursorRow >= this.rows) {
      this.cursorRow = this.rows - 1;
    }
    if (this.cursorCol < 0) {
      this.cursorCol = 0;
    }
    if (this.cursorCol >= this.cols) {
      this.cursorCol = this.cols - 1;
    }
  }

  private scrollUp(): void {
    const top = this.scrollTop;
    const bottom = this.scrollBottom;
    if (top >= bottom) {
      return;
    }
    this.pushScrollback(this.serializeRow(top).segs);
    for (let r = top; r < bottom; r++) {
      for (let c = 0; c < this.cols; c++) {
        this.cells[r][c].copyFrom(this.cells[r + 1][c]);
      }
    }
    for (let c = 0; c < this.cols; c++) {
      this.cells[bottom][c].clear();
    }
  }

  private scrollDown(): void {
    const top = this.scrollTop;
    const bottom = this.scrollBottom;
    if (top >= bottom) {
      return;
    }
    for (let r = bottom; r > top; r--) {
      for (let c = 0; c < this.cols; c++) {
        this.cells[r][c].copyFrom(this.cells[r - 1][c]);
      }
    }
    for (let c = 0; c < this.cols; c++) {
      this.cells[top][c].clear();
    }
  }

  private lineFeed(): void {
    if (this.cursorRow === this.scrollBottom) {
      this.scrollUp();
    } else if (this.cursorRow < this.rows - 1) {
      this.cursorRow++;
    }
    this.wrapPending = false;
  }

  private putChar(ch: string): void {
    const code = ch.charCodeAt(0);
    const w = charWidth(code);
    if (w === 2 && this.cursorCol === this.cols - 1) {
      this.putChar(' ');
      this.lineFeed();
    }
    const row = this.cells[this.cursorRow];
    if (w === 2) {
      row[this.cursorCol].clear();
      row[this.cursorCol].ch = ch;
      row[this.cursorCol].wide = true;
      row[this.cursorCol].fg = this.curFg;
      row[this.cursorCol].bg = this.curBg;
      row[this.cursorCol].bold = this.curBold;
      row[this.cursorCol].inverse = this.curInverse;
      if (this.cursorCol + 1 < this.cols) {
        row[this.cursorCol + 1].clear();
        row[this.cursorCol + 1].cont = true;
      }
      this.cursorCol += 2;
    } else {
      row[this.cursorCol].clear();
      row[this.cursorCol].ch = ch;
      row[this.cursorCol].fg = this.curFg;
      row[this.cursorCol].bg = this.curBg;
      row[this.cursorCol].bold = this.curBold;
      row[this.cursorCol].inverse = this.curInverse;
      this.cursorCol++;
    }
    if (this.cursorCol >= this.cols) {
      this.cursorCol = this.cols;
      this.wrapPending = true;
    }
  }

  private applySgr(params: number[]): void {
    if (params.length === 0) {
      params = [0];
    }
    let i = 0;
    while (i < params.length) {
      const p = params[i];
      if (p === 0) {
        this.curFg = '';
        this.curBg = '';
        this.curBold = false;
        this.curInverse = false;
      } else if (p === 1) {
        this.curBold = true;
      } else if (p === 7) {
        this.curInverse = true;
      } else if (p === 22) {
        this.curBold = false;
      } else if (p === 27) {
        this.curInverse = false;
      } else if (p >= 30 && p <= 37) {
        this.curFg = idxToColor(p - 30);
      } else if (p === 38) {
        i = this.sgrColor(params, i, false);
      } else if (p === 39) {
        this.curFg = '';
      } else if (p >= 40 && p <= 47) {
        this.curBg = idxToColor(p - 40);
      } else if (p === 48) {
        i = this.sgrColor(params, i, true);
      } else if (p === 49) {
        this.curBg = '';
      } else if (p >= 90 && p <= 97) {
        this.curFg = idxToColor(p - 90 + 8);
      } else if (p >= 100 && p <= 107) {
        this.curBg = idxToColor(p - 100 + 8);
      }
      i++;
    }
  }

  private sgrColor(params: number[], i: number, isBg: boolean): number {
    if (i + 1 >= params.length) {
      return i;
    }
    const mode = params[i + 1];
    if (mode === 5 && i + 2 < params.length) {
      const color = idxToColor(params[i + 2]);
      if (isBg) {
        this.curBg = color;
      } else {
        this.curFg = color;
      }
      return i + 2;
    } else if (mode === 2 && i + 4 < params.length) {
      const r = params[i + 2] & 0xFF;
      const g = params[i + 3] & 0xFF;
      const b = params[i + 4] & 0xFF;
      const css = '#' + [r, g, b].map((x: number): string => x.toString(16).padStart(2, '0')).join('');
      if (isBg) {
        this.curBg = css;
      } else {
        this.curFg = css;
      }
      return i + 4;
    }
    return i;
  }

  private execCsi(finalByte: string): void {
    const ps = this.csiParams.slice();
    const p0 = ps.length > 0 && ps[0] > 0 ? ps[0] : 1;
    switch (finalByte) {
      case 'A':
        this.cursorRow = Math.max(this.scrollTop, this.cursorRow - p0);
        break;
      case 'B':
        this.cursorRow = Math.min(this.scrollBottom, this.cursorRow + p0);
        break;
      case 'C':
        this.cursorCol = Math.min(this.cols - 1, this.cursorCol + p0);
        break;
      case 'D':
        this.cursorCol = Math.max(0, this.cursorCol - p0);
        break;
      case 'E':
        this.cursorCol = 0;
        this.cursorRow = Math.min(this.scrollBottom, this.cursorRow + p0);
        break;
      case 'F':
        this.cursorCol = 0;
        this.cursorRow = Math.max(this.scrollTop, this.cursorRow - p0);
        break;
      case 'G':
        this.cursorCol = Math.max(0, Math.min(this.cols - 1, p0 - 1));
        break;
      case 'H':
      case 'f': {
        const row = ps.length > 0 && ps[0] > 0 ? ps[0] : 1;
        const col = ps.length > 1 && ps[1] > 0 ? ps[1] : 1;
        this.cursorRow = Math.max(0, Math.min(this.rows - 1, row - 1));
        this.cursorCol = Math.max(0, Math.min(this.cols - 1, col - 1));
        break;
      }
      case 'd': {
        const row = ps.length > 0 && ps[0] > 0 ? ps[0] : 1;
        this.cursorRow = Math.max(0, Math.min(this.rows - 1, row - 1));
        break;
      }
      case 'J': {
        const mode = ps.length > 0 ? ps[0] : 0;
        if (mode === 2 || mode === 3) {
          this.clearScreen();
          this.cursorRow = 0;
          this.cursorCol = 0;
        } else if (mode === 0) {
          this.eraseFromCursorToEnd();
        } else if (mode === 1) {
          this.eraseFromStartToCursor();
        }
        break;
      }
      case 'K': {
        const mode = ps.length > 0 ? ps[0] : 0;
        if (mode === 0) {
          this.eraseRow(this.cursorRow, this.cursorCol, this.cols - 1);
        } else if (mode === 1) {
          this.eraseRow(this.cursorRow, 0, this.cursorCol);
        } else {
          this.eraseRow(this.cursorRow, 0, this.cols - 1);
        }
        break;
      }
      case 'L':
        for (let n = 0; n < p0; n++) {
          this.insertLine();
        }
        break;
      case 'M':
        for (let n = 0; n < p0; n++) {
          this.deleteLine();
        }
        break;
      case 'P':
        for (let n = 0; n < p0; n++) {
          this.deleteChar();
        }
        break;
      case '@':
        for (let n = 0; n < p0; n++) {
          this.insertChar();
        }
        break;
      case 'X':
        for (let n = 0; n < p0; n++) {
          this.eraseCellAt(this.cursorCol + n);
        }
        break;
      case 'S':
        for (let n = 0; n < p0; n++) {
          this.scrollUp();
        }
        break;
      case 'T':
        for (let n = 0; n < p0; n++) {
          this.scrollDown();
        }
        break;
      case 'r': {
        const top = ps.length > 0 && ps[0] > 0 ? ps[0] - 1 : 0;
        const bottom = ps.length > 1 && ps[1] > 0 ? ps[1] - 1 : this.rows - 1;
        this.scrollTop = Math.max(0, Math.min(this.rows - 1, top));
        this.scrollBottom = Math.max(this.scrollTop, Math.min(this.rows - 1, bottom));
        this.cursorRow = 0;
        this.cursorCol = 0;
        break;
      }
      case 's':
        this.savedRow = this.cursorRow;
        this.savedCol = this.cursorCol;
        break;
      case 'u':
        this.cursorRow = this.savedRow;
        this.cursorCol = this.savedCol;
        this.ensureCursor();
        break;
      case 'm':
        this.applySgr(ps);
        break;
      case 'h':
        this.setMode(ps, true);
        break;
      case 'l':
        this.setMode(ps, false);
        break;
      default:
        break;
    }
    this.ensureCursor();
  }

  private setMode(ps: number[], on: boolean): void {
    for (const p of ps) {
      if (p === 25) {
        this.cursorHidden = !on;
      } else if (p === 47 || p === 1047) {
        if (on) {
          this.switchToAlt();
        } else {
          this.switchToMain();
        }
      } else if (p === 1048) {
        if (on) {
          this.savedRow = this.cursorRow;
          this.savedCol = this.cursorCol;
        } else {
          this.cursorRow = this.savedRow;
          this.cursorCol = this.savedCol;
          this.ensureCursor();
        }
      } else if (p === 1049) {
        if (on) {
          this.savedRow = this.cursorRow;
          this.savedCol = this.cursorCol;
          this.switchToAlt();
        } else {
          this.switchToMain();
          this.cursorRow = this.savedRow;
          this.cursorCol = this.savedCol;
          this.ensureCursor();
        }
      }
    }
  }

  private switchToAlt(): void {
    if (this.isAlt) {
      return;
    }
    this.isAlt = true;
    this.cursorRow = 0;
    this.cursorCol = 0;
    this.scrollTop = 0;
    this.scrollBottom = this.rows - 1;
  }

  private switchToMain(): void {
    if (!this.isAlt) {
      return;
    }
    this.isAlt = false;
    this.cursorRow = 0;
    this.cursorCol = 0;
    this.scrollTop = 0;
    this.scrollBottom = this.rows - 1;
  }

  private clearScreen(): void {
    for (let r = 0; r < this.rows; r++) {
      for (let c = 0; c < this.cols; c++) {
        this.cells[r][c].clear();
      }
    }
  }

  private eraseRow(r: number, from: number, to: number): void {
    if (r < 0 || r >= this.rows) {
      return;
    }
    for (let c = from; c <= to && c < this.cols; c++) {
      this.cells[r][c].clear();
    }
  }

  private eraseCellAt(col: number): void {
    if (col >= 0 && col < this.cols) {
      this.cells[this.cursorRow][col].clear();
    }
  }

  private eraseFromCursorToEnd(): void {
    this.eraseRow(this.cursorRow, this.cursorCol, this.cols - 1);
    for (let r = this.cursorRow + 1; r < this.rows; r++) {
      this.eraseRow(r, 0, this.cols - 1);
    }
  }

  private eraseFromStartToCursor(): void {
    this.eraseRow(this.cursorRow, 0, this.cursorCol);
    for (let r = 0; r < this.cursorRow; r++) {
      this.eraseRow(r, 0, this.cols - 1);
    }
  }

  private insertLine(): void {
    if (this.cursorRow < this.scrollTop || this.cursorRow > this.scrollBottom) {
      return;
    }
    for (let r = this.scrollBottom; r > this.cursorRow; r--) {
      for (let c = 0; c < this.cols; c++) {
        this.cells[r][c].copyFrom(this.cells[r - 1][c]);
      }
    }
    for (let c = 0; c < this.cols; c++) {
      this.cells[this.cursorRow][c].clear();
    }
    this.cursorCol = 0;
  }

  private deleteLine(): void {
    if (this.cursorRow < this.scrollTop || this.cursorRow > this.scrollBottom) {
      return;
    }
    for (let r = this.cursorRow; r < this.scrollBottom; r++) {
      for (let c = 0; c < this.cols; c++) {
        this.cells[r][c].copyFrom(this.cells[r + 1][c]);
      }
    }
    for (let c = 0; c < this.cols; c++) {
      this.cells[this.scrollBottom][c].clear();
    }
    this.cursorCol = 0;
  }

  private insertChar(): void {
    for (let c = this.cols - 1; c > this.cursorCol; c--) {
      this.cells[this.cursorRow][c].copyFrom(this.cells[this.cursorRow][c - 1]);
    }
    this.cells[this.cursorRow][this.cursorCol].clear();
  }

  private deleteChar(): void {
    for (let c = this.cursorCol; c < this.cols - 1; c++) {
      this.cells[this.cursorRow][c].copyFrom(this.cells[this.cursorRow][c + 1]);
    }
    this.cells[this.cursorRow][this.cols - 1].clear();
  }

  // ── 输入入口 ────────────────────────────────────────────────────────────
  write(text: string): void {
    const len = text.length;
    for (let idx = 0; idx < len; idx++) {
      this.feed(text.charAt(idx));
    }
  }

  private feed(ch: string): void {
    const code = ch.charCodeAt(0);
    if (this.escState === 2) {
      this.feedCsi(ch, code);
      return;
    }
    if (this.escState === 3) {
      this.feedOsc(ch, code);
      return;
    }
    if (this.escState === 4) { // 字符集指定：忽略本字节
      this.escState = 0;
      return;
    }
    if (this.escState === 1) {
      this.feedEsc(ch, code);
      return;
    }
    // 普通状态
    if (code === 0x1B) {
      this.escState = 1;
    } else if (code === 0x0D) { // CR
      this.cursorCol = 0;
      this.wrapPending = false;
    } else if (code === 0x0A || code === 0x0B || code === 0x0C) { // LF VT FF
      this.lineFeed();
    } else if (code === 0x08) { // BS
      if (this.cursorCol > 0) {
        this.cursorCol--;
      }
    } else if (code === 0x09) { // TAB
      this.cursorCol = Math.min(this.cols - 1, (Math.floor(this.cursorCol / 8) + 1) * 8);
    } else if (code === 0x07) { // BEL
      // 忽略
    } else if (code >= 0x20) { // 可打印字符
      if (this.wrapPending) {
        this.wrapPending = false;
        this.lineFeed();
        this.cursorCol = 0;
      }
      this.putChar(ch);
    }
    // 其它控制字符忽略
  }

  private feedEsc(ch: string, code: number): void {
    if (code === 0x5B) { // [
      this.escState = 2;
      this.csiParams = [];
      this.csiPrivate = false;
    } else if (code === 0x5D) { // ]
      this.escState = 3;
      this.oscBuf = '';
      this.oscBel = false;
    } else if (code === 0x28 || code === 0x29) { // 字符集（忽略后续一个字节）
      this.escState = 4;
    } else if (code === 0x37) { // ESC 7 保存光标
      this.savedRow = this.cursorRow;
      this.savedCol = this.cursorCol;
      this.escState = 0;
    } else if (code === 0x38) { // ESC 8 恢复光标
      this.cursorRow = this.savedRow;
      this.cursorCol = this.savedCol;
      this.ensureCursor();
      this.escState = 0;
    } else if (code === 0x4D) { // ESC M 反向换行
      this.reverseIndex();
      this.escState = 0;
    } else if (code === 0x44) { // ESC D 索引
      this.lineFeed();
      this.escState = 0;
    } else if (code === 0x45) { // ESC E 下一行
      this.cursorCol = 0;
      this.lineFeed();
      this.escState = 0;
    } else if (code === 0x63) { // ESC c 重置
      this.reset();
      this.escState = 0;
    } else if (code === 0x3D || code === 0x3E) { // = >
      this.escState = 0;
    } else {
      this.escState = 0;
    }
  }

  private reverseIndex(): void {
    if (this.cursorRow === this.scrollTop) {
      this.scrollDown();
    } else if (this.cursorRow > 0) {
      this.cursorRow--;
    }
  }

  private feedCsi(ch: string, code: number): void {
    if (code >= 0x30 && code <= 0x39) { // 数字
      this.csiStr += ch;
      return;
    }
    if (code === 0x3B) { // ;
      let v = 0;
      if (this.csiStr.length > 0) {
        v = parseInt(this.csiStr);
      }
      this.csiParams.push(v);
      this.csiStr = '';
      return;
    }
    if (code === 0x3F) { // ?
      this.csiPrivate = true;
      return;
    }
    if (code >= 0x20 && code <= 0x2F) { // 中间字节（忽略）
      return;
    }
    if (code >= 0x40 && code <= 0x7E) { // 终结字节
      let v = 0;
      if (this.csiStr.length > 0) {
        v = parseInt(this.csiStr);
        this.csiParams.push(v);
      }
      this.csiStr = '';
      this.escState = 0;
      this.execCsi(ch);
      return;
    }
    // 其它：中止
    this.escState = 0;
    this.csiStr = '';
  }

  private feedOsc(ch: string, code: number): void {
    // OSC 结束于 BEL(0x07) 或 ST(ESC \)。内容（标题/超链接/剪贴板等）全部忽略。
    if (code === 0x07) {
      this.escState = 0;
      this.oscBuf = '';
      this.oscBel = false;
    } else if (code === 0x1B) {
      this.oscBel = true;
    } else if (this.oscBel && code === 0x5C) {
      this.escState = 0;
      this.oscBuf = '';
      this.oscBel = false;
    }
  }
}
