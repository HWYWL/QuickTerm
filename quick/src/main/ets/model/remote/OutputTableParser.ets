/**
 * 命令输出「表格化」解析器：把终端里已经打印出来的结果，识别成可排序 / 可筛选 / 可导 CSV 的表。
 *
 * 与同目录 MonitorProtocolParser / SftpProtocolParser 同一范式：
 *   · **纯函数**，不持有任何 UI 状态、不写 @State；
 *   · 失败返回 null（或静默跳过脏行），调用方负责提示；
 *   · 行级容错：逐行判断，跳过表头/分隔/半截行，绝不因一行不合规就整体放弃。
 *
 * 与它们的关键差别：那两个解析器的输入是**远端按哨兵标记推送的结构化文本**（`__DF__` 之类），
 * 而本模块的输入是**用户自己敲的命令在屏幕上留下的原始行** —— 没有哨兵、没有行号、没有
 * 「哪几行属于哪条命令」的元数据（远端 OSC 只上报命令文本，不带退出码/行号）。
 * 因此这里靠**输出自身的形状**识别：表头词 + 列结构 + 行模式，并从末尾往前找最后一段可解析块
 *（用户刚跑的命令，输出最靠后）。
 *
 * 支持：`ls -l`、`df -h`、`docker ps`、`kubectl get`。加新命令只需在 SPECS 里加一条。
 */

/** 一张解析出来的表 */
export interface OutputTable {
  /** 解析器 id（'ls-l' / 'df-h' / 'docker-ps' / 'kubectl-get'） */
  id: string;
  /** 展示名（弹窗标题用） */
  title: string;
  /** 推断出的命令（仅用于展示，不是真实执行记录） */
  command: string;
  headers: string[];
  /** 每行长度恒等于 headers.length（缺列补空串，保证表格不错位） */
  rows: string[][];
  /** 该表对应的**原文行**（表格左边并排显示，便于核对） */
  rawLines: string[];
  /**
   * 本块在输入行数组里的起止下标（`[startLine, endLine)`）。
   *
   * 与 rawLines 冗余，但检测时必须用它：`parse` 可能从**块的中间**被调用（从末尾往前扫命中
   * 的是最后一个数据行），此时「命中位置 + rawLines 长度」并不等于块的结束位置 ——
   * 早先按前者比较，出现过「明明后面还有 df 的输出却报了前面的 ls」。
   */
  startLine: number;
  endLine: number;
}

/**
 * 一条命令的解析器注册项。
 *
 * 用**类**而不是接口 + 对象字面量：它的字段是函数，ArkTS 不接受「函数字段的对象字面量」
 *（`arkts-no-untyped-obj-literals`），有构造函数的类才是它认的写法。
 * 这里只有「怎么认、怎么解」两件事 —— 表名/命令名由解析器自己写进返回值，不在这里重复。
 */
class OutputTableSpec {
  /** 在 lines[start] 处能否起表；命中后由 parse 负责向前后扩展成完整块 */
  match: (lines: string[], start: number) => boolean;
  parse: (lines: string[], start: number) => OutputTable | null;

  constructor(match: (lines: string[], start: number) => boolean,
    parse: (lines: string[], start: number) => OutputTable | null) {
    this.match = match;
    this.parse = parse;
  }
}

// ── 通用工具（导出以便单测与复用）────────────────────────────────────────

const SIZE_UNITS: string = 'KMGTPE';

/**
 * 人类可读体积 → 字节数；认不出来返回 -1。
 * 覆盖三种写法：纯数字（`1517960`）、带单位（`4.0K` / `54G` / `1.2GiB`）、未知/占位（`?` / `-`）。
 */
export function humanSizeToBytes(s: string): number {
  const t = s.trim();
  if (t.length === 0 || t === '?' || t === '-' || t === '--') {
    return -1;
  }
  const m = /^([0-9]+(?:\.[0-9]+)?)([KMGTPE]?)(i?B)?$/.exec(t);
  if (m === null) {
    return -1;
  }
  let v = parseFloat(m[1]);
  const u = m[2].toUpperCase();
  if (u.length > 0) {
    const idx = SIZE_UNITS.indexOf(u);
    if (idx < 0) {
      return -1;
    }
    v = v * Math.pow(1024, idx + 1);
  }
  return v;
}

/** 单元格 → 可比较的数值（体积 / 百分比 / 纯数字）；不是数就返回 null */
function numericOf(s: string): number | null {
  const t = s.trim();
  if (t.length === 0) {
    return null;
  }
  // 百分比：`24%`（df -h 的 Use%）按百分数比
  if (/^[0-9]+(\.[0-9]+)?%$/.test(t)) {
    return parseFloat(t.substring(0, t.length - 1));
  }
  // 纯数字（ls -l 的链接数、字节数）
  if (/^[0-9]+$/.test(t)) {
    return parseFloat(t);
  }
  const b = humanSizeToBytes(t);
  // 带单位的体积；`?` 之类返回 -1，视为不可比
  return b >= 0 ? b : null;
}

/** 单元格 → 时间戳（`2024-06-06 08:00` / `2024-06-06` / `06-06 08:00`）；认不出返回 null */
function timeOf(s: string): number | null {
  const t = s.trim();
  const m = /^(\d{4})-(\d{2})-(\d{2})(?:[ T](\d{2}):(\d{2}))?$/.exec(t);
  if (m === null) {
    return null;
  }
  const y = parseInt(m[1], 10);
  const mo = parseInt(m[2], 10) - 1;
  const d = parseInt(m[3], 10);
  const hh = m[4] === undefined ? 0 : parseInt(m[4], 10);
  const mi = m[5] === undefined ? 0 : parseInt(m[5], 10);
  return Date.UTC(y, mo, d, hh, mi);
}

/**
 * 两单元格的排序比较。
 *
 * 为什么要专门写：表格里同一列往往是「体积」或「百分比」，按字符串比会得到
 * `1.2G < 4.0K`（字典序）这种荒谬结果；时间列 `2024-06-06` 恰好字典序也对，
 * 但仍统一走这里，避免以后换格式踩坑。数值 > 时间 > 字符串，逐级回退。
 */
export function compareCells(a: string, b: string): number {
  const x = a.trim();
  const y = b.trim();
  if (x === y) {
    return 0;
  }
  const na = numericOf(x);
  const nb = numericOf(y);
  if (na !== null && nb !== null) {
    return na < nb ? -1 : 1;
  }
  const ta = timeOf(x);
  const tb = timeOf(y);
  if (ta !== null && tb !== null) {
    return ta < tb ? -1 : 1;
  }
  // 空串永远排最后：`?`（无权限读到的字段）不该插在正常数据中间
  if (x.length === 0) {
    return 1;
  }
  if (y.length === 0) {
    return -1;
  }
  return x < y ? -1 : 1;
}

/** 一行是否像「提示符」（命令跑完回到 shell）：`user@host:~#`、`root@a:/tmp$`、`#`、`$` */
function looksLikePrompt(line: string): boolean {
  const t = line.trim();
  if (t.length === 0) {
    return true;
  }
  if (t === '#' || t === '$' || t === '>') {
    return true;
  }
  return /^[A-Za-z0-9_.-]+@[A-Za-z0-9_.-]+.*[#$]\s*$/.test(t)
    || /^[A-Za-z0-9_.-]+:[^\s]*[#$]\s*$/.test(t);
}

/**
 * 表 → CSV（RFC4180：含逗号/引号/换行的字段加引号，内部引号翻倍；CRLF 行尾，Excel 友好）。
 *
 * 参数是「表头 + 行」而不是整张 OutputTable：界面上导出的是**当前视图**（筛选 + 排序后的行），
 * 行数组与原始表不再相同，调用方直接把视图行传进来即可。
 */
export function rowsToCsv(headers: string[], rows: string[][]): string {
  const esc = (s: string): string => {
    if (s.indexOf(',') >= 0 || s.indexOf('"') >= 0 || s.indexOf('\n') >= 0
      || s.indexOf('\r') >= 0) {
      return '"' + s.split('"').join('""') + '"';
    }
    return s;
  };
  const lines: string[] = [headers.map(esc).join(',')];
  for (const r of rows) {
    lines.push(r.map(esc).join(','));
  }
  return lines.join('\r\n') + '\r\n';
}

/** 整张表 → CSV（未筛选未排序的原始结果） */
export function tableToCsv(t: OutputTable): string {
  return rowsToCsv(t.headers, t.rows);
}

/** 按空白切分并丢掉空段（表头与 `kubectl get` 之类固定列数的行用得上） */
function words(line: string): string[] {
  const out: string[] = [];
  for (const w of line.trim().split(/\s+/)) {
    if (w.length > 0) {
      out.push(w);
    }
  }
  return out;
}

/** 表头行各列的**词**起始列号（定宽切片兜底用） */
function headerStarts(headerLine: string): number[] {
  const starts: number[] = [];
  const re = /\S+/g;
  let m: RegExpExecArray | null;
  while ((m = re.exec(headerLine)) !== null) {
    starts.push(m.index);
  }
  return starts;
}

/**
 * 按「**2 个及以上空格**」切段。
 *
 * 为什么这是关键工具：`docker ps` / `kubectl get` 的**列名本身就含空格**
 *（`CONTAINER ID`、`Mounted on`、`PORT(S)`），而列与列之间是对齐填充（≥2 空格）、
 * 列名内部的空格只有一个。于是「≥2 空格」恰好等于列边界 —— 按它切既能得到正确的列名，
 * 也能让列内含空格的**值**（`"/bin/sh -c 'nginx -g daemon off;'"`）留在一格里。
 */
function splitWide(line: string): string[] {
  const out: string[] = [];
  for (const seg of line.trim().split(/\s{2,}/)) {
    const s = seg.trim();
    if (s.length > 0) {
      out.push(s);
    }
  }
  return out;
}

/** 表头 → 列名：优先「≥2 空格」切（保留多词列名），切不出多列才退回按词切 */
function headerNames(headerLine: string): string[] {
  const wide = splitWide(headerLine);
  if (wide.length >= 2) {
    return wide;
  }
  return words(headerLine);
}

/**
 * 数据行 → 单元格（长度恒等于 colCount）。
 *
 * 三条路逐级回退：
 *   1. 按「≥2 空格」切且段数正好等于列数 —— 最优，列内含空格的值原样保留；
 *   2. 按表头词位置切片 —— 容纳「某列的值比列宽长、把后面的列顶开」的行；
 *   3. 按空白硬切、缺的补空串 —— 至少保证每行长度一致，表格不错位。
 */
function rowCells(headerLine: string, line: string, colCount: number): string[] {
  const wide = splitWide(line);
  if (wide.length === colCount) {
    return wide;
  }
  const starts = headerStarts(headerLine);
  if (starts.length === colCount) {
    const cells: string[] = [];
    for (let c = 0; c < colCount; c++) {
      const from = starts[c];
      const to = c + 1 < colCount ? starts[c + 1] : line.length;
      const seg = from >= line.length ? '' : line.substring(from, to);
      cells.push(seg.trim());
    }
    return cells;
  }
  const w = words(line);
  const cells: string[] = [];
  for (let c = 0; c < colCount; c++) {
    cells.push(c < w.length ? w[c] : '');
  }
  return cells;
}

/**
 * 从表头行往下收集数据行。
 *
 * 终止条件（按顺序）：空行 / 像提示符的行 / 该行可用空白切出的段数少于 2（说明不是数据行）。
 * 用「段数 ≥ 2」而不是「等于列数」：`kubectl get` 的末列可能为空，要求严格相等会把整块判掉。
 */
function collectRows(lines: string[], from: number, colCount: number): string[][] {
  const rows: string[][] = [];
  const headerLine = lines[from - 1];
  for (let i = from; i < lines.length; i++) {
    const line = lines[i];
    if (line.trim().length === 0 || looksLikePrompt(line)) {
      break;
    }
    if (words(line).length < 2) {
      break;
    }
    rows.push(rowCells(headerLine, line, colCount));
  }
  return rows;
}

// ── 各命令的解析器 ───────────────────────────────────────────────────────

/** `ls -l` 的模式位：`-rwxr-xr-x`、`l?????????`（stat 失败时全是问号，真机上见过） */
const LS_MODE_RE = /^[-dlbcps?][-rwxsStT?]{9}\s/;
/** `total 8224768`（toybox/GNU 都打） */
const LS_TOTAL_RE = /^total\s+\d+\s*$/;

function isLsLongLine(line: string): boolean {
  return LS_MODE_RE.test(line);
}

const MONTH_NAMES: string = 'Jan Feb Mar Apr May Jun Jul Aug Sep Oct Nov Dec';

/**
 * 时间字段的**一段**是否像时间。
 *
 * `ls -l` 的时间占几段是变化的，不能写死：
 *   · `2024-06-06 08:00`（toybox / GNU --time-style=long-iso）→ 2 段
 *   · `Jun 6 08:00`（GNU 默认英文月）→ 3 段
 *   · `?`（stat 失败，真机上大把）→ **1 段**，于是那一行只切出 7 个词
 *   · `12:34`（自定义 time-style）→ 1 段
 * 第 0 段额外允许 `?`；后续段不允许（避免把 `?` 后面的文件名当成时间）。
 */
function isTimestampToken(s: string, idx: number): boolean {
  if (s === '?') {
    return idx === 0;
  }
  if (/^\d{4}-\d{2}-\d{2}$/.test(s)) {
    return true;
  }
  if (/^\d{2}:\d{2}(:\d{2})?$/.test(s)) {
    return true;
  }
  if (MONTH_NAMES.indexOf(s) >= 0) {
    return true;
  }
  if (idx === 1 && /^\d{1,2}$/.test(s)) {
    return true;   // `Jun 6`
  }
  if (idx === 2 && /^\d{4}$/.test(s)) {
    return true;   // `Jun 6 2024`
  }
  return false;
}

/**
 * `ls -l` 解析。
 *
 * 三个真机坑：
 *   1. **没有表头**（GNU/toybox 都不打列名）→ 自己造表头，否则无法展示；
 *   2. stat 失败的条目整行是问号（`-????????? ? ?    ?           ?   _updown`，设备上大把），
 *      它的**字段数比正常行少一个**（日期与时间被压成一个 `?`）—— 早先按「少于 8 段就跳过」
 *      处理会把这类行整行丢掉，现在改成按时间字段占 1~3 段自适应；
 *   3. 名称可能带空格、符号链接还带 `-> 目标`：名称一律取「时间字段之后的行内剩余内容」，
 *      用原文下标截取而不是重新拼词，连续空格与箭头都不会被切坏。
 */
function parseLsLong(lines: string[], start: number): OutputTable | null {
  // 回溯到块首。必须自己回溯：detectOutputTable 从末尾往前扫，命中的是**最后一个数据行**，
  // 直接从这里往前解析的话只会得到尾巴一行（这是实测断言抓到的）。
  let begin = start;
  while (begin > 0 && isLsLongLine(lines[begin - 1])) {
    begin = begin - 1;
  }
  // 再向上吃掉 `total N`（它紧贴在数据行上面，属于同一块输出）
  if (begin > 0 && LS_TOTAL_RE.test(lines[begin - 1])) {
    begin = begin - 1;
  }
  const dataFrom = LS_TOTAL_RE.test(lines[begin]) ? begin + 1 : begin;
  const rows: string[][] = [];
  // 记录**最后一条真正被收下的行**下标：中途跳过的行（格式超预期）不该让原文区间缩短，
  // 否则弹窗左边那份「原文」会比表格少尾巴
  let lastIdx = begin - 1;
  for (let i = dataFrom; i < lines.length; i++) {
    const line = lines[i];
    if (!isLsLongLine(line)) {
      break;
    }
    lastIdx = i;
    const w = words(line);
    // 固定 5 段：权限 链接 属主 属组 大小；之后是 1~3 段时间；最后是名称
    if (w.length < 7) {
      continue;
    }
    let k = 5;
    let parts = 0;
    while (k < w.length - 1 && parts < 3 && isTimestampToken(w[k], parts)) {
      k++;
      parts++;
    }
    if (parts === 0) {
      // 时间字段认不出来（格式超出预期）：宁可跳过这一行，也不要把它当成名称切坏整表
      continue;
    }
    const timeText = w.slice(5, k).join(' ');
    const nameIdx = indexOfNthWord(line, k + 1);
    const name = nameIdx >= 0 ? line.substring(nameIdx).trim() : w[k];
    rows.push([w[0], w[1], w[2], w[3], w[4], timeText, name]);
  }
  if (rows.length === 0) {
    return null;
  }
  // 原文 = begin 到「最后一条属于本块的行」的连续区间（含 `total` 行与中途跳过的行）
  const raw: string[] = [];
  for (let i = begin; i <= lastIdx && i < lines.length; i++) {
    raw.push(lines[i]);
  }
  return {
    id: 'ls-l',
    title: '目录列表',
    command: 'ls -l',
    headers: ['权限', '链接', '属主', '属组', '大小', '修改时间', '名称'],
    rows: rows,
    rawLines: raw,
    startLine: begin,
    endLine: lastIdx + 1,
  };
}

/** 行内第 n 个词（1 起）的起始列号；找不到返回 -1 */
function indexOfNthWord(line: string, n: number): number {
  const re = /\S+/g;
  let m: RegExpExecArray | null;
  let k = 0;
  while ((m = re.exec(line)) !== null) {
    k++;
    if (k === n) {
      return m.index;
    }
  }
  return -1;
}

function isDfHeader(line: string): boolean {
  const t = line;
  return /^Filesystem\s/.test(t) && t.indexOf('Use%') >= 0 && t.indexOf('Mounted') >= 0;
}

/**
 * `df -h` 解析。
 *
 * 列名与列位置在这个命令上都**不可靠**：GNU 的表头是各列对齐填充，toybox（鸿蒙设备上就是它）
 * 把 `Size Used Avail Use% Mounted on` 挤成一串单空格（真机样本如此），按列位置切会串列。
 * 但 df 的**数据行结构是稳定的**：前 5 列（文件系统 / 容量 / 已用 / 可用 / 百分比）都不含空格，
 * 只有最后的挂载点可能含空格 —— 所以按空白切、第 6 个词起整体作为挂载点，与表头排版无关。
 * 列名用 df 标准化的 6 项即可。
 */
function parseDfH(lines: string[], start: number): OutputTable | null {
  const rows: string[][] = [];
  for (let i = start + 1; i < lines.length; i++) {
    const line = lines[i];
    if (line.trim().length === 0 || looksLikePrompt(line)) {
      break;
    }
    const w = words(line);
    if (w.length < 6) {
      break;
    }
    const mountIdx = indexOfNthWord(line, 6);
    const mount = mountIdx >= 0 ? line.substring(mountIdx).trim() : w[5];
    rows.push([w[0], w[1], w[2], w[3], w[4], mount]);
  }
  if (rows.length === 0) {
    return null;
  }
  return {
    id: 'df-h',
    title: '磁盘占用',
    command: 'df -h',
    headers: ['Filesystem', 'Size', 'Used', 'Avail', 'Use%', 'Mounted on'],
    rows: rows,
    rawLines: lines.slice(start, start + 1 + rows.length),
    startLine: start,
    endLine: start + 1 + rows.length,
  };
}

function isDockerPsHeader(line: string): boolean {
  return line.indexOf('CONTAINER ID') >= 0 && line.indexOf('IMAGE') >= 0
    && line.indexOf('STATUS') >= 0;
}

/** `docker ps` 解析（`docker ps -a` 同形；COMMAND/PORTS 含空格，靠「≥2 空格」分列） */
function parseDockerPs(lines: string[], start: number): OutputTable | null {
  const headerLine = lines[start];
  const headers = headerNames(headerLine);
  if (headers.length < 4) {
    return null;
  }
  const rows = collectRows(lines, start + 1, headers.length);
  if (rows.length === 0) {
    return null;
  }
  return {
    id: 'docker-ps',
    title: '容器列表',
    command: 'docker ps',
    headers: headers,
    rows: rows,
    rawLines: lines.slice(start, start + 1 + rows.length),
    startLine: start,
    endLine: start + 1 + rows.length,
  };
}

/** `kubectl get` 的表头：至少含 NAME，且含 READY / STATUS / AGE / NAMESPACE 之一（避免误判全大写行） */
function isKubectlHeader(line: string): boolean {
  const w = words(line);
  if (w.length < 2 || w[0] !== 'NAME') {
    return false;
  }
  let hasCol = false;
  for (const x of w) {
    if (x === 'READY' || x === 'STATUS' || x === 'AGE' || x === 'NAMESPACE'
      || x === 'RESTARTS' || x === 'IP' || x === 'NODE') {
      hasCol = true;
    }
  }
  // 全部词都是大写的列名样式，降低把正巧以 NAME 开头的普通输出误判成表格的概率
  for (const x of w) {
    if (x !== x.toUpperCase()) {
      return false;
    }
  }
  return hasCol;
}

/** `kubectl get` 解析（`get pods` / `get svc` / `get all` / `-o wide` 同形） */
function parseKubectlGet(lines: string[], start: number): OutputTable | null {
  const headers = headerNames(lines[start]);
  if (headers.length < 2) {
    return null;
  }
  const rows = collectRows(lines, start + 1, headers.length);
  if (rows.length === 0) {
    return null;
  }
  return {
    id: 'kubectl-get',
    title: 'Kubernetes 资源',
    command: 'kubectl get',
    headers: headers,
    rows: rows,
    rawLines: lines.slice(start, start + 1 + rows.length),
    startLine: start,
    endLine: start + 1 + rows.length,
  };
}

/** 全部解析器（顺序无关：detectOutputTable 取「结束位置最靠后」的那一块） */
const SPECS: OutputTableSpec[] = [
  new OutputTableSpec(
    (lines: string[], start: number): boolean => isLsLongLine(lines[start]), parseLsLong),
  new OutputTableSpec(
    (lines: string[], start: number): boolean => isDfHeader(lines[start]), parseDfH),
  new OutputTableSpec(
    (lines: string[], start: number): boolean => isDockerPsHeader(lines[start]), parseDockerPs),
  new OutputTableSpec(
    (lines: string[], start: number): boolean => isKubectlHeader(lines[start]), parseKubectlGet),
];

/**
 * 从屏幕行里找出**最后一段**可表格化的输出。
 *
 * 为什么从末尾往前扫：用户想看的多半是刚跑的那条命令的结果，它一定在流的靠后位置。
 * 多个候选时按「块的结束行号」取最靠后的一个（例如先 `ls -l` 再 `df -h`，应给 df）。
 * 找不到返回 null（调用方据此提示「没识别到可表格化的输出」）。
 */
export function detectOutputTable(lines: string[]): OutputTable | null {
  let best: OutputTable | null = null;
  let bestEnd = -1;
  for (const spec of SPECS) {
    for (let i = lines.length - 1; i >= 0; i--) {
      if (!spec.match(lines, i)) {
        continue;
      }
      const t = spec.parse(lines, i);
      if (t === null) {
        continue;
      }
      // 用块自己的结束下标比「更靠后」，而不是「命中位置 + 行数」（后者在回溯过块首时会算小）
      if (t.endLine > bestEnd) {
        best = t;
        bestEnd = t.endLine;
      }
      // 该解析器只需要最后一块，继续看下一个解析器
      break;
    }
  }
  return best;
}
