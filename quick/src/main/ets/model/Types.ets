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

// ANSI 16 色 + 256 色 → CSS 颜色
const ANSI16: string[] = [
  '#000000', '#CD3131', '#0DBC79', '#E5E510', '#2472C8', '#BC3FBC', '#11A8CD', '#E5E5E5',
  '#666666', '#F14C4C', '#23D18B', '#F5F543', '#3B8EEA', '#D670D6', '#29B8DB', '#FFFFFF',
];

export function idxToColor(n: number): string {
  if (n < 16) {
    return ANSI16[n];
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
