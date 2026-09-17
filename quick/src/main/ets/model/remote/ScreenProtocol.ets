/**
 * 终端屏幕二进制协议的解析（EVT_SCREEN / EVT_TERM_LINES）。
 * 由 pages/Index.ets 抽出（MVVM 整改 P1）。
 *
 * 段格式（小端）：
 *   fgCode(u16) bgCode(u16) flags(u8) col(u16) cells(u16) textLen(u16)
 *   fgCode/bgCode 为 257 时紧跟 3 字节 RGB；>0 时为 256 色索引（需 -1）；0 表示继承默认色。
 */

import { util } from '@kit.ArkTS';
import { ScreenFrame, ScreenSegment, idxToColor } from '../Types';

/** 解析整屏帧（EVT_SCREEN） */
export function parseScreenFrame(data: Uint8Array, decoder: util.TextDecoder): ScreenFrame {
  const f = new ScreenFrame();
  const dv = new DataView(data.buffer, data.byteOffset, data.byteLength);
  let off = 0;
  f.rows = dv.getUint32(off, true);
  off += 4;
  f.cols = dv.getUint32(off, true);
  off += 4;
  f.cursorRow = dv.getUint32(off, true);
  off += 4;
  f.cursorCol = dv.getUint32(off, true);
  off += 4;
  f.isAlt = data[off];
  off += 1;
  f.scrollMax = dv.getUint32(off, true);
  off += 4;
  f.viewOffset = dv.getUint32(off, true);
  off += 4;
  for (let r = 0; r < f.rows; r++) {
    const lineLen = dv.getUint16(off, true);
    off += 2;
    const lineEnd = off + lineLen;
    const segCount = data[off];
    off += 1;
    const segs: ScreenSegment[] = [];
    let lineText = '';
    for (let i = 0; i < segCount && off < lineEnd; i++) {
      const fgCode = dv.getUint16(off, true);
      const bgCode = dv.getUint16(off + 2, true);
      const flags = data[off + 4];
      const col = dv.getUint16(off + 5, true);
      const cells = dv.getUint16(off + 7, true);
      const textLen = dv.getUint16(off + 9, true);
      off += 11;
      let fg = '';
      let bg = '';
      if (fgCode === 257) {
        const r0 = data[off];
        const g0 = data[off + 1];
        const b0 = data[off + 2];
        off += 3;
        fg = '#' + [r0, g0, b0].map((x: number): string => x.toString(16).padStart(2, '0')).join('');
      } else if (fgCode > 0) {
        fg = idxToColor(fgCode - 1);
      }
      if (bgCode === 257) {
        const r0 = data[off];
        const g0 = data[off + 1];
        const b0 = data[off + 2];
        off += 3;
        bg = '#' + [r0, g0, b0].map((x: number): string => x.toString(16).padStart(2, '0')).join('');
      } else if (bgCode > 0) {
        bg = idxToColor(bgCode - 1);
      }
      const sub = data.subarray(off, off + textLen);
      off += textLen;
      const text = decoder.decodeToString(sub);
      segs.push(new ScreenSegment(fg, bg, (flags & 1) !== 0, (flags & 2) !== 0, col, cells, text));
      lineText += text;
    }
    off = lineEnd;
    f.segs.push(segs);
    f.lines.push(lineText);
  }
  return f;
}

/**
 * 解析历史行段数据（EVT_TERM_LINES payload）：每行 = lineLen(u16) + segCount(u8) + 段序列，
 * 段格式与 parseScreenFrame 完全一致，返回每行一段数组。
 */
export function parseSegLines(data: Uint8Array, decoder: util.TextDecoder): ScreenSegment[][] {
  const dv = new DataView(data.buffer, data.byteOffset, data.byteLength);
  const rows: ScreenSegment[][] = [];
  const end = data.byteLength;
  let off = 0;
  while (off + 3 <= end) {
    const lineLen = dv.getUint16(off, true);
    off += 2;
    const lineEnd = off + lineLen;
    const segCount = data[off];
    off += 1;
    const segs: ScreenSegment[] = [];
    for (let i = 0; i < segCount && off < lineEnd; i++) {
      const fgCode = dv.getUint16(off, true);
      const bgCode = dv.getUint16(off + 2, true);
      const flags = data[off + 4];
      const col = dv.getUint16(off + 5, true);
      const cells = dv.getUint16(off + 7, true);
      const textLen = dv.getUint16(off + 9, true);
      off += 11;
      let fg = '';
      let bg = '';
      if (fgCode === 257) {
        const r0 = data[off];
        const g0 = data[off + 1];
        const b0 = data[off + 2];
        off += 3;
        fg = '#' + [r0, g0, b0].map((x: number): string => x.toString(16).padStart(2, '0')).join('');
      } else if (fgCode > 0) {
        fg = idxToColor(fgCode - 1);
      }
      if (bgCode === 257) {
        const r0 = data[off];
        const g0 = data[off + 1];
        const b0 = data[off + 2];
        off += 3;
        bg = '#' + [r0, g0, b0].map((x: number): string => x.toString(16).padStart(2, '0')).join('');
      } else if (bgCode > 0) {
        bg = idxToColor(bgCode - 1);
      }
      const sub = data.subarray(off, off + textLen);
      off += textLen;
      const text = decoder.decodeToString(sub);
      segs.push(new ScreenSegment(fg, bg, (flags & 1) !== 0, (flags & 2) !== 0, col, cells, text));
    }
    off = lineEnd;
    rows.push(segs);
  }
  return rows;
}

/** 段式行 → 纯文本（拼接各段 text，忽略颜色/列号） */
export function segsToLine(segs: ScreenSegment[]): string {
  let s = '';
  for (let k = 0; k < segs.length; k++) {
    s += segs[k].text;
  }
  return s;
}
