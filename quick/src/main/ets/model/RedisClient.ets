/**
 * Redis 直连客户端（裸 TCP + RESP2），**纯 ArkTS，不经 native**。
 *
 * 为什么放在这一侧：终端的渲染链路本来就是 ArkTS 的 —— native 只负责把输出字节发过来，
 * 再由 `VtTerminal.write()` 解析成屏幕、`getFrame()` 交给 Canvas。也就是说「协议客户端
 * 产生文本 → 喂给 VtTerminal」这条路已经是既有事实，Redis 直接把 RESP 回执格式化成
 * 文本喂进去即可，一行 native 都不用加。
 *
 * 代价（说清楚）：不走 native 的会话就没有 SSH 那套外壳 ——
 *   · 不支持跳板机 / 代理（SSH 会话支持）——直连场景不需要；
 *   · 不参与录制 / 远端监控采集（那些都锚在 native session 上）；
 *   · 将来若要 TLS(rediss) 或经跳板机，应把它移进 native（照 Telnet 的样子）。
 *
 * 口令只走 TCP 报文（AUTH 命令），**不进任何命令行、不进 argv** ——
 * 这一点比「在 SSH 上跑 redis-cli」干净（那种方式口令会短暂出现在远端 shell 的 argv 里）。
 */
import { socket } from '@kit.NetworkKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { util } from '@kit.ArkTS';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { REDIS_MARK, REDIS_CLUSTER_MARK } from './remote/RedisProtocolParser';

const DOMAIN: number = 0x0001;   // hilog 的域是数字，不能给字符串
const CONNECT_TIMEOUT_MS = 8000;

/** RESP 回执（RESP2 的 5 种类型 + nil） */
export interface RespValue {
  kind: string;         // 'status' | 'error' | 'int' | 'bulk' | 'array' | 'nil'
  text: string;         // status / error / bulk 的文本
  num: number;          // int 的值
  items: RespValue[];   // array 的元素
}

/** 解析中间结果：值 + 消耗到的位置；返回 null 表示「还没收全，等下一批」 */
interface RespParse {
  v: RespValue;
  next: number;
}

export interface RedisConnOpts {
  host: string;
  port: number;
  /** ACL 用户名（Redis 6+）。留空 = 单参 AUTH（6 之前的实例 / 默认用户 / 无认证） */
  username: string;
  password: string;
  mode: string;   // 'standalone' | 'cluster'
}

const DECODER: util.TextDecoder = util.TextDecoder.create('utf-8', { ignoreBOM: true });

function bytesToStr(b: Uint8Array): string {
  if (b.length === 0) {
    return '';
  }
  try {
    return DECODER.decodeToString(b);
  } catch (e) {
    return '';
  }
}

function mkValue(kind: string): RespValue {
  return { kind: kind, text: '', num: 0, items: [] };
}

/** 从 from 起找 CRLF 的位置（-1 = 还没到） */
function findCrlf(b: Uint8Array, from: number): number {
  for (let i = from; i + 1 < b.length; i++) {
    if (b[i] === 13 && b[i + 1] === 10) {
      return i;
    }
  }
  return -1;
}

/**
 * 解析一条 RESP 回执。不完整时返回 null（等下一批字节）——
 * 数组类型是递归解析，中途不完整会整条重来（放弃已解析的部分），
 * 换来的是不需要维护解析状态机；Redis 回执规模下这点重算可以忽略。
 */
function parseResp(b: Uint8Array, off: number): RespParse | null {
  if (off >= b.length) {
    return null;
  }
  const type = b[off];
  const e = findCrlf(b, off);
  if (e < 0) {
    return null;
  }
  const head = bytesToStr(b.subarray(off + 1, e));
  const next = e + 2;
  if (type === 43) {
    const v = mkValue('status');
    v.text = head;
    return { v: v, next: next };
  }
  if (type === 45) {
    const v = mkValue('error');
    v.text = head;
    return { v: v, next: next };
  }
  if (type === 58) {
    const v = mkValue('int');
    const n = parseInt(head);
    v.num = isNaN(n) ? 0 : n;
    v.text = head;
    return { v: v, next: next };
  }
  if (type === 36) {
    const n = parseInt(head);
    if (isNaN(n) || n < 0) {
      return { v: mkValue('nil'), next: next };
    }
    if (b.length < next + n + 2) {
      return null;   // 正文还没收全
    }
    const v = mkValue('bulk');
    v.text = bytesToStr(b.subarray(next, next + n));
    return { v: v, next: next + n + 2 };
  }
  if (type === 42) {
    const n = parseInt(head);
    if (isNaN(n) || n < 0) {
      return { v: mkValue('nil'), next: next };
    }
    const items: RespValue[] = [];
    let cur = next;
    for (let i = 0; i < n; i++) {
      const r = parseResp(b, cur);
      if (r === null) {
        return null;   // 元素还没收全
      }
      items.push(r.v);
      cur = r.next;
    }
    const v = mkValue('array');
    v.items = items;
    return { v: v, next: cur };
  }
  // 未知类型（例如 RESP3 的推送）：跳过这一行，别把整条流卡死
  return { v: mkValue('nil'), next: next };
}

/** 把命令行切成参数：空格分隔，支持 "..." 与 '...'（redis-cli 的基本语义） */
export function tokenizeRedisLine(line: string): string[] {
  const out: string[] = [];
  let cur = '';
  let quote = '';
  let started = false;
  for (let i = 0; i < line.length; i++) {
    const c = line.charAt(i);
    if (quote !== '') {
      if (c === '\\' && quote === '"' && i + 1 < line.length) {
        i = i + 1;
        cur = cur + line.charAt(i);
        continue;
      }
      if (c === quote) {
        quote = '';
        continue;
      }
      cur = cur + c;
      continue;
    }
    if (c === '"' || c === '\'') {
      quote = c;
      started = true;
      continue;
    }
    if (c === ' ' || c === '\t') {
      if (started) {
        out.push(cur);
        cur = '';
        started = false;
      }
      continue;
    }
    cur = cur + c;
    started = true;
  }
  if (started) {
    out.push(cur);
  }
  return out;
}

/** RESP 编码：一律用数组 + bulk string 发（redis-cli 的做法，二进制安全） */
function encodeCommand(args: string[]): string {
  let s = '*' + args.length + '\r\n';
  for (const a of args) {
    const bytes = utf8Len(a);
    s = s + '$' + bytes + '\r\n' + a + '\r\n';
  }
  return s;
}

// bulk 长度必须是**字节数**而不是字符数（中文一个字符占 3 字节，写字符数会被服务端判为协议错误）
function utf8Len(s: string): number {
  let n = 0;
  for (let i = 0; i < s.length; i++) {
    const c = s.charCodeAt(i);
    if (c < 0x80) {
      n = n + 1;
    } else if (c < 0x800) {
      n = n + 2;
    } else if (c >= 0xD800 && c <= 0xDBFF) {
      n = n + 4;
      i = i + 1;   // 代理对：跳过低位
    } else {
      n = n + 3;
    }
  }
  return n;
}

function quoteBulk(t: string): string {
  let s = '';
  for (let i = 0; i < t.length; i++) {
    const c = t.charAt(i);
    if (c === '"' || c === '\\') {
      s = s + '\\' + c;
    } else if (c === '\n') {
      s = s + '\\n';
    } else if (c === '\r') {
      s = s + '\\r';
    } else if (c === '\t') {
      s = s + '\\t';
    } else {
      s = s + c;
    }
  }
  return '"' + s + '"';
}

const ESC_RED = '\u001b[31m';
const ESC_CYAN = '\u001b[36m';
const ESC_YELLOW = '\u001b[33m';
const ESC_DIM = '\u001b[2m';
const ESC_OFF = '\u001b[0m';

/**
 * 回执 → 终端文本。刻意贴近 redis-cli 的呈现：
 * 整数 `(integer) 42`、空值 `(nil)`、状态原样、错误整行红、字符串带引号、
 * 数组逐项编号（嵌套再缩进三级）。这样从桌面 redis-cli 过来的人不用重新学读法。
 */
export function formatResp(v: RespValue): string {
  if (v.kind === 'status') {
    return ESC_CYAN + v.text + ESC_OFF;
  }
  if (v.kind === 'error') {
    return ESC_RED + '(error) ' + v.text + ESC_OFF;
  }
  if (v.kind === 'int') {
    return '(integer) ' + v.text;
  }
  if (v.kind === 'bulk') {
    return quoteBulk(v.text);
  }
  if (v.kind === 'array') {
    if (v.items.length === 0) {
      return '(empty array)';
    }
    let out = '';
    for (let i = 0; i < v.items.length; i++) {
      const item = v.items[i];
      const one = formatResp(item);
      const lines = one.split('\n');
      for (let j = 0; j < lines.length; j++) {
        if (j === 0) {
          out = out + (i + 1) + ') ' + lines[j] + '\r\n';
        } else {
          out = out + '   ' + lines[j] + '\r\n';
        }
      }
    }
    // 末尾那个 CRLF 由调用方负责，这里去掉以免多空一行
    return out.substring(0, out.length - 2);
  }
  return ESC_DIM + '(nil)' + ESC_OFF;
}

/** 一张连接。生命周期由 Index 持有（tab.redis）。 */
export class RedisClient {
  private opts: RedisConnOpts;
  private tcp: socket.TCPSocket | null = null;
  private buf: Uint8Array = new Uint8Array(0);
  // 按发送顺序排队的回执认领者：RESP 是**严格有序**的，所以「先进先出」就是正确归属，
  // 不需要 requestId，也不需要埋标记（对比之前在 SSH 通道上跑 redis-cli 的做法）
  private waiters: Array<(v: RespValue | null, err: string) => void> = [];
  private line: string = '';        // 本地行缓冲（未回车）
  private lastWasCr: boolean = false;
  private infoBuf: string = '';
  private ready: boolean = false;
  private closed: boolean = false;

  // ── 回调（由 Index 装配）──
  /** 往终端写文本（含 ANSI 色） */
  onText: (t: string) => void = (): void => {};
  /** 右栏指标：一次采集完成的原始文本（格式同 redis-cli INFO 输出） */
  onInfo: (text: string, err: string) => void = (): void => {};
  /** 右栏「客户端」一块：CLIENT LIST 的原始文本（每行一个连接，key=value 空格分隔） */
  onClients: (text: string, err: string) => void = (): void => {};
  onReady: () => void = (): void => {};
  onFail: (msg: string) => void = (): void => {};
  onClosed: (reason: string) => void = (): void => {};

  constructor(opts: RedisConnOpts) {
    this.opts = opts;
  }

  private prompt(): string {
    return ESC_YELLOW + this.opts.host + ':' + this.opts.port + '> ' + ESC_OFF;
  }

  private echo(t: string): void {
    this.onText(t);
  }

  // ── 连接 ────────────────────────────────────────────────────────────────
  async connect(): Promise<void> {
    const tcp = socket.constructTCPSocketInstance();
    this.tcp = tcp;
    tcp.on('message', (info: socket.SocketMessageInfo): void => {
      this.onBytes(new Uint8Array(info.message));
    });
    tcp.on('close', (): void => {
      if (!this.closed) {
        this.closed = true;
        this.failAll('连接已被对端关闭');
        this.onClosed('连接已被对端关闭');
      }
    });
    tcp.on('error', (err: BusinessError): void => {
      hilog.error(DOMAIN, 'redis', 'socket error: %{public}s', JSON.stringify(err));
      if (!this.closed) {
        this.closed = true;
        this.failAll('连接出错');
        this.onClosed('连接出错（' + err.message + '）');
      }
    });
    try {
      await tcp.connect({
        address: { address: this.opts.host, port: this.opts.port, family: 1 },
        timeout: CONNECT_TIMEOUT_MS
      });
    } catch (e) {
      this.closed = true;
      this.onFail('连不上 ' + this.opts.host + ':' + this.opts.port + '（地址/端口/防火墙？）');
      return;
    }
    // 握手：AUTH（有口令时）→ banner + 提示符。
    // Redis 6+ 的 ACL 是两参 AUTH <用户名> <口令>；只填了密码就走单参形式（6 之前的实例、
    // 以及默认用户）；两个都空 = 实例没开认证，直接进控制台。
    // 库号不在这里 SELECT：它已移出表单（绝大多数实例只用 0 号库），需要切库在控制台敲 SELECT <n>。
    if (this.opts.password.length > 0) {
      const args = this.opts.username.length > 0
        ? ['AUTH', this.opts.username, this.opts.password]
        : ['AUTH', this.opts.password];
      const r = await this.command(args);
      if (r.err.length > 0 || (r.v !== null && r.v.kind === 'error')) {
        const why = r.v !== null && r.v.kind === 'error' ? r.v.text : '认证失败';
        this.onFail('Redis 认证失败：' + why);
        this.close();
        return;
      }
    }
    this.ready = true;
    this.echo(ESC_DIM + 'Redis 直连已建立：' + this.opts.host + ':' + this.opts.port
      + '（' + (this.opts.mode === 'cluster' ? '集群' : '单机') + '）' + ESC_OFF + '\r\n');
    this.echo(ESC_DIM + '直接输入 Redis 命令，例如：PING / INFO / GET key / SCAN 0 COUNT 20'
      + ESC_OFF + '\r\n');
    this.echo(this.prompt());
    this.onReady();
  }

  close(): void {
    if (this.closed) {
      return;
    }
    this.closed = true;
    this.ready = false;
    const tcp = this.tcp;
    this.tcp = null;
    if (tcp !== null) {
      tcp.off('message');
      tcp.off('close');
      tcp.off('error');
      tcp.close().catch((): void => {});
    }
    this.failAll('连接已断开');
  }

  // ── 发送 ────────────────────────────────────────────────────────────────
  private async send(args: string[], cb: (v: RespValue | null, err: string) => void): Promise<void> {
    const tcp = this.tcp;
    if (tcp === null || this.closed) {
      cb(null, '连接已断开');
      return;
    }
    this.waiters.push(cb);
    try {
      await tcp.send({ data: encodeCommand(args) });
    } catch (e) {
      const h = this.waiters.shift();
      if (h !== undefined) {
        h(null, '发送失败');
      }
    }
  }

  /** 发一条命令并等回执（握手用） */
  private command(args: string[]): Promise<RedisReply> {
    return new Promise<RedisReply>((resolve: (r: RedisReply) => void): void => {
      this.send(args, (v: RespValue | null, err: string): void => {
        resolve({ v: v, err: err });
      });
    });
  }

  /** 右栏每轮采集：INFO（集群再取 CLUSTER INFO），合成解析器认得的文本后交给 onInfo */
  queryInfo(): void {
    if (!this.ready || this.closed) {
      return;
    }
    this.infoBuf = REDIS_MARK + '\n';
    this.send(['INFO'], (v: RespValue | null, err: string): void => {
      if (err.length > 0 || v === null) {
        this.onInfo('', err.length > 0 ? err : '未取到 INFO');
        return;
      }
      if (v.kind === 'error') {
        this.onInfo('', v.text);
        return;
      }
      this.infoBuf = this.infoBuf + v.text + '\n';
      if (this.opts.mode !== 'cluster') {
        this.onInfo(this.infoBuf, '');
        return;
      }
      this.send(['CLUSTER', 'INFO'], (v2: RespValue | null, err2: string): void => {
        const txt = v2 !== null && v2.kind !== 'error' ? v2.text : '';
        this.onInfo(this.infoBuf + REDIS_CLUSTER_MARK + '\n' + txt + '\n', err2);
      });
    });
  }

  /**
   * 右栏「客户端」一块：`CLIENT LIST`（只读）。
   *
   * 与 INFO 同一轮、同一条连接、同一个 FIFO 回执队列发出 —— 不额外开通道，
   * 也不额外发送频率。托管实例常禁用这条命令（NOPERM），失败时把服务端原话带回去，
   * 让界面显示「拿不到」的原因而不是空白。
   */
  queryClients(): void {
    if (!this.ready || this.closed) {
      return;
    }
    this.send(['CLIENT', 'LIST'], (v: RespValue | null, err: string): void => {
      if (err.length > 0 || v === null) {
        this.onClients('', err.length > 0 ? err : '未取到客户端列表');
        return;
      }
      if (v.kind === 'error') {
        this.onClients('', v.text);
        return;
      }
      this.onClients(v.text, '');
    });
  }

  private failAll(reason: string): void {
    const ws = this.waiters;
    this.waiters = [];
    for (const w of ws) {
      w(null, reason);
    }
  }

  // ── 收字节 ──────────────────────────────────────────────────────────────
  private onBytes(incoming: Uint8Array): void {
    const merged = new Uint8Array(this.buf.length + incoming.length);
    merged.set(this.buf, 0);
    merged.set(incoming, this.buf.length);
    this.buf = merged;
    let off = 0;
    for (;;) {
      const r = parseResp(this.buf, off);
      if (r === null) {
        break;
      }
      off = r.next;
      const h = this.waiters.shift();
      if (h !== undefined) {
        h(r.v, '');
      }
    }
    if (off > 0) {
      this.buf = this.buf.subarray(off);   // 剩下的半条留到下一批
    }
    // 防御：对端一直发不完整的垃圾时别把内存吃掉
    if (this.buf.length > 8 * 1024 * 1024) {
      this.buf = new Uint8Array(0);
    }
  }

  // ── 本地行编辑（终端不做本地回显，所以由这里回显）─────────────────────
  /**
   * 处理键盘字节。终端本身不回显（原生会话里回显是远端 shell 干的），
   * 所以这里自己把字符写回屏幕：可打印字符追加并回显、退格擦除、回车提交。
   */
  feedKeys(bytes: Uint8Array): void {
    const s = bytesToStr(bytes);
    for (let i = 0; i < s.length; i++) {
      const code = s.charCodeAt(i);
      if (code === 13) {
        this.lastWasCr = true;
        this.submit();
        continue;
      }
      if (code === 10) {
        if (this.lastWasCr) {
          this.lastWasCr = false;
          continue;   // CRLF 里的 LF
        }
        this.submit();
        continue;
      }
      this.lastWasCr = false;
      if (code === 127 || code === 8) {
        this.backspace();
        continue;
      }
      if (code === 3) {
        this.echo('^C\r\n' + this.prompt());
        this.line = '';
        continue;
      }
      if (code === 12) {
        continue;   // Ctrl+L：不动屏幕（清屏该由终端负责，这里不越权）
      }
      if (code < 32) {
        continue;   // 方向键等控制序列：ESC(27) 起头的都到这里被丢掉
      }
      this.line = this.line + s.charAt(i);
      this.echo(s.charAt(i));
    }
  }

  private backspace(): void {
    if (this.line.length === 0) {
      return;
    }
    this.line = this.line.substring(0, this.line.length - 1);
    this.echo('\b \b');
  }

  private submit(): void {
    const line = this.line;
    this.line = '';
    this.echo('\r\n');
    const args = tokenizeRedisLine(line);
    if (args.length === 0) {
      this.echo(this.prompt());
      return;
    }
    this.send(args, (v: RespValue | null, err: string): void => {
      if (err.length > 0) {
        this.echo(ESC_RED + '（' + err + '）' + ESC_OFF + '\r\n');
      } else if (v !== null) {
        this.echo(formatResp(v) + '\r\n');
      }
      this.echo(this.prompt());
    });
  }
}

interface RedisReply {
  v: RespValue | null;
  err: string;
}
