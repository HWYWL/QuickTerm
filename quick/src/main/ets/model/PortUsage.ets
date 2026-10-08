/**
 * 端口占用（插件中心 →「端口占用」→「打开」）的数据层。
 *
 * 干什么：把远端主机上正在占用端口的条目（监听中的服务、以及已建立连接的本地端点）
 * 摆出来 —— 端口、协议、监听地址、背后的进程与 PID，并对「暴露在全网 + 命中典型
 * 不该外放的服务端口」的组合标红。目标是回答两个问题：这台机器开了哪些口子？
 * 哪个程序占的、要不要现在就掐掉？
 *
 * 为什么不为它新开一条 native 采集通道：项目里已有通用的一次性命令链路
 * （testNapi.quickExecCommand → quick-exec 事件），而端口信息本来就是 ss / netstat
 * 的一行文本。在 Rust 侧再加一个 query 只是把同一段解析换个地方写，收益为零。
 * 所以本文件承担全部「命令怎么拼、输出怎么解析、风险怎么判」，UI 只管展示。
 *
 * ⚠️ 回执归属（本文件最要紧的一条约定）：
 *   quick-exec 的负载里**没有 requestId**，同一时刻两条命令在途时回执会串台。
 *   Index 里已经有连接诊断探针、AI 工具循环、Docker 写操作三路消费者在抢这条通道，
 *   项目靠「单在途」口头约定互相避让。本插件不依赖那个约定：每条命令的尾巴都缀上
 *   一个自造的 token（`echo '__QT_PORTS_<随机>'`），回执里必须**带着这个 token**
 *   才认领 —— 于是它与其它链路同时在途也不会互相抢走对方的回执。
 *   见 buildPortListCmd / buildPortKillCmd / takePortExec。
 *
 * 兼容性：ss 优先、netstat 回退（busybox 与老系统上常常只有后者），两者都没有时
 * 明确回报「缺工具」，而不是让界面显示「一个端口都没开」这种危险的空结论。
 */
import { QuickExecResult } from './remote/QuickEventTypes';

// 每条命令尾部缀的 token 前缀；回执据此认领（原因见文件头）
export const PORT_TOKEN_PREFIX: string = '__QT_PORTS_';

/** 远端既无 ss 也无 netstat 时的提示语（解析层识别它，UI 层据此给出明确指引） */
export const PORT_NO_TOOL: string = '远端既没有 ss 也没有 netstat，无法枚举端口';

/** 一条占用端口的记录 */
export interface PortRow {
  proto: string;      // tcp / tcp6 / udp / udp6
  state: string;      // LISTEN / UNCONN / ESTAB ...（netstat 的 udp 行无状态，统一补 UNCONN）
  localAddr: string;  // 监听地址（IPv6 已去掉方括号；0.0.0.0 / :: / * 表示全网）
  port: number;
  peerAddr: string;   // 对端地址（监听条目恒为 *:*，仅已连接条目有意义）
  procName: string;   // 进程名；ss -p 在非 root 下看不到别人的进程，这里可能为空
  pid: string;        // 同上，可能为空
  expose: boolean;    // 监听在全网地址 —— 外部可达（这才是「口子」）
  risky: boolean;     // expose 且命中「典型不该暴露在公网」的服务端口
  service: string;    // 端口对应的常见服务名（未知为 PORT_UNKNOWN_SERVICE）
  raw: string;        // 原始行，详情页展示与排障用
}

/** 未识别端口时的服务名占位 */
export const PORT_UNKNOWN_SERVICE: string = '未知服务';

/** 一个进程聚合了哪些端口（「按进程」视图的数据） */
export interface PortProcGroup {
  key: string;        // 有 PID 用 PID，看不到进程时统一归到 'unknown'
  name: string;
  pid: string;
  rows: PortRow[];
}

/** 采集结果的总览（UI 顶部统计条 + 风险提示条） */
export interface PortSummary {
  total: number;      // 条目总数
  listening: number;  // 监听/待收包条目数
  tcp: number;
  udp: number;
  expose: number;     // 全网可达条目数
  risky: number;      // 高危条目数
  noProc: number;     // 看不到进程的条目数（提示需要更高权限）
}

/** 可选的主机（来自当前已连接的 SSH 会话） */
export interface PortHostOption {
  sid: string;        // quickterm 会话 id，用于下发命令
  label: string;      // 展示名（user@host 或标签标题）
}

// ══════════════════════════════════════════════════════════════════════════
// 端口用途字典
//
// 用「数组 + 线性查找」而不是 `{ 22: 'SSH' }` 索引对象：ArkTS 的索引签名受限
// （no-index-signature），对象下标取值要绕类型断言；这边条数不多，直查更省事，
// 也顺便把「该端口是否属于典型不该外放的服务」标在同一处（d 字段）。
// ══════════════════════════════════════════════════════════════════════════
interface PortServiceDef {
  p: number;
  n: string;
  d: boolean;   // true = 典型不该暴露在公网（数据库、缓存、远程管理、明文协议…）
}

const PORT_SERVICES: PortServiceDef[] = [
  { p: 20, n: 'FTP-Data', d: true },
  { p: 21, n: 'FTP', d: true },
  { p: 22, n: 'SSH', d: false },
  { p: 23, n: 'Telnet（明文）', d: true },
  { p: 25, n: 'SMTP', d: false },
  { p: 53, n: 'DNS', d: false },
  { p: 69, n: 'TFTP', d: true },
  { p: 80, n: 'HTTP', d: false },
  { p: 110, n: 'POP3', d: false },
  { p: 111, n: 'rpcbind', d: true },
  { p: 135, n: 'MSRPC', d: true },
  { p: 137, n: 'NetBIOS-NS', d: true },
  { p: 139, n: 'NetBIOS-SSN', d: true },
  { p: 143, n: 'IMAP', d: false },
  { p: 161, n: 'SNMP', d: true },
  { p: 389, n: 'LDAP', d: true },
  { p: 443, n: 'HTTPS', d: false },
  { p: 445, n: 'SMB', d: true },
  { p: 465, n: 'SMTPS', d: false },
  { p: 512, n: 'rexec', d: true },
  { p: 513, n: 'rlogin', d: true },
  { p: 514, n: 'rsh/syslog', d: true },
  { p: 587, n: 'SMTP-Submit', d: false },
  { p: 631, n: 'CUPS', d: false },
  { p: 873, n: 'rsync', d: true },
  { p: 993, n: 'IMAPS', d: false },
  { p: 995, n: 'POP3S', d: false },
  { p: 1080, n: 'SOCKS', d: true },
  { p: 1433, n: 'SQL Server', d: true },
  { p: 1521, n: 'Oracle', d: true },
  { p: 2049, n: 'NFS', d: true },
  { p: 2181, n: 'ZooKeeper', d: true },
  { p: 2375, n: 'Docker API（无 TLS）', d: true },
  { p: 2376, n: 'Docker API', d: true },
  { p: 3000, n: 'Node/Grafana', d: false },
  { p: 3306, n: 'MySQL', d: true },
  { p: 3389, n: 'RDP', d: true },
  { p: 4444, n: '常见反弹 Shell 端口', d: true },
  { p: 5000, n: '应用服务', d: false },
  { p: 5432, n: 'PostgreSQL', d: true },
  { p: 5672, n: 'AMQP', d: true },
  { p: 5900, n: 'VNC', d: true },
  { p: 5984, n: 'CouchDB', d: true },
  { p: 6379, n: 'Redis', d: true },
  { p: 6443, n: 'Kubernetes API', d: true },
  { p: 7001, n: 'WebLogic', d: true },
  { p: 8080, n: 'HTTP-Alt', d: false },
  { p: 8443, n: 'HTTPS-Alt', d: false },
  { p: 8888, n: '面板/Jupyter', d: true },
  { p: 9000, n: '应用服务', d: false },
  { p: 9090, n: 'Prometheus', d: false },
  { p: 9200, n: 'Elasticsearch', d: true },
  { p: 9300, n: 'ES 集群', d: true },
  { p: 11211, n: 'Memcached', d: true },
  { p: 15672, n: 'RabbitMQ 管理台', d: true },
  { p: 27017, n: 'MongoDB', d: true },
];

/** 查该端口对应的常见服务（未命中返回「未知服务」） */
export function lookupPortService(port: number): string {
  for (const s of PORT_SERVICES) {
    if (s.p === port) {
      return s.n;
    }
  }
  return PORT_UNKNOWN_SERVICE;
}

/** 该端口是否属于「典型不该暴露在公网」的服务 */
export function isDangerService(port: number): boolean {
  for (const s of PORT_SERVICES) {
    if (s.p === port) {
      return s.d;
    }
  }
  return false;
}

// ══════════════════════════════════════════════════════════════════════════
// 命令拼装
// ══════════════════════════════════════════════════════════════════════════

/** 生成一枚一次性 token（回执归属判据，见文件头） */
export function newPortToken(): string {
  return Date.now().toString(36) + Math.floor(Math.random() * 1679616).toString(36);
}

/**
 * 列举端口的命令。
 *
 * ss 优先、netstat 回退：`ss -tulpn` 在部分精简系统上不存在（busybox 只带 netstat），
 * 而 `2>/dev/null` 让「没有这个命令」不至于污染输出。末尾统一回显 token + 退出码：
 *   · token  —— 回执归属判据（见文件头）；
 *   · rc=$?  —— netstat 的退出码在部分系统上不可靠，这里显式回传，供 UI 区分
 *               「命令跑失败」与「确实一个端口都没开」。
 * 权限说明：`-p` 在非 root 下只能看到自己的进程，别人的端口会列出但进程列为空 ——
 * 那是远端的权限现象，界面上会单独提示，不是采集失败。
 */
export function buildPortListCmd(token: string): string {
  return '(ss -tulpn 2>/dev/null || netstat -tulpn 2>/dev/null'
    + ' || echo "' + PORT_NO_TOOL + '"); __qt_rc=$?; echo "' + PORT_TOKEN_PREFIX + token
    + ' rc=$__qt_rc"';
}

/**
 * 终止占用进程的命令。
 *
 * force=false 发 SIGTERM（进程可自行清理后退出），true 发 SIGKILL（无法拦截）。
 * 退出码显式回传：kill 失败（进程已消失、权限不足）时界面要如实说，而不是
 * 「成功」两个字糊过去。PID 由界面上的已解析数字拼进来，不存在自由输入。
 */
export function buildPortKillCmd(pid: string, force: boolean, token: string): string {
  const sig = force ? 'KILL' : 'TERM';
  return 'kill -' + sig + ' ' + pid + '; __qt_rc=$?; echo "' + PORT_TOKEN_PREFIX + token
    + ' rc=$__qt_rc"';
}

/** 只刷新「某一个进程占用的端口」（杀死后用于确认，避免整表重扫）：暂不做单独查询，
 *  统一走全量刷新 —— 端口表通常只有几十行，全量刷新比增量维护更不容易出错。 */

/** 回执解析结果 */
export interface PortExecBody {
  hit: boolean;   // 回执里是否带着本次的 token（false = 不是本插件的回执）
  rc: number;     // 远端退出码；-1 表示未知
  text: string;   // 去掉 token 尾巴后的纯净输出
}

/**
 * 认领回执：从 quick-exec 的 stdout 里剥掉 token 尾巴。
 *
 * 命中判定只用 token —— 这是本插件与 probe/AI/Docker 三路消费者同时在途时
 * 仍能各自拿到自己回执的唯一依据（quick-exec 没有 requestId）。
 * 返回 hit=false 时调用方必须**放行**（不认领），让别的链路先试。
 */
export function takePortExec(stdout: string, token: string): PortExecBody {
  const mark = PORT_TOKEN_PREFIX + token;
  const i = stdout.lastIndexOf(mark);
  if (i < 0) {
    return { hit: false, rc: -1, text: '' };
  }
  const text = stdout.substring(0, i).replace(/\s+$/, '');
  let rc = -1;
  const m = new RegExp('rc=(-?\\d+)').exec(stdout.substring(i));
  if (m !== null) {
    rc = parseInt(m[1]);
  }
  return { hit: true, rc: rc, text: text };
}

/** 把回执结果转成解析用的文本；未命中或远端缺工具时给出可展示的说明 */
export function takePortExecText(r: QuickExecResult, token: string): string {
  const s = r.stdout === null || r.stdout === undefined ? '' : r.stdout;
  const e = r.stderr === null || r.stderr === undefined ? '' : r.stderr;
  const body = takePortExec(s, token);
  if (body.hit) {
    return body.text;
  }
  // 没命中 token（例如连接在途中断开、回执走了别的链路）：退回 stderr，界面如实提示
  return e.length > 0 ? e : '';
}

// ══════════════════════════════════════════════════════════════════════════
// 解析
// ══════════════════════════════════════════════════════════════════════════

/** 全数字？用于区分 ss（该列是状态字）与 netstat（该列是队列长度）的行格式 */
function allDigits(s: string): boolean {
  if (s.length === 0) {
    return false;
  }
  for (let i = 0; i < s.length; i++) {
    const c = s.charCodeAt(i);
    if (c < 48 || c > 57) {
      return false;
    }
  }
  return true;
}

/** 状态字？（LISTEN / ESTAB / UNCONN / TIME_WAIT…）用于 netstat 行里跳过可选的 State 列 */
function isStateWord(s: string): boolean {
  if (s.length === 0) {
    return false;
  }
  for (let i = 0; i < s.length; i++) {
    const c = s.charCodeAt(i);
    const ok = (c >= 65 && c <= 90) || c === 95;
    if (!ok) {
      return false;
    }
  }
  return true;
}

/** 从 'addr:port' / '[::]:port' / ':::port' / '*:port' 拆出地址与端口 */
function splitAddrPort(s: string): string[] {
  const i = s.lastIndexOf(':');
  if (i < 0) {
    return [s, ''];
  }
  let addr = s.substring(0, i);
  if (addr.startsWith('[') && addr.endsWith(']')) {
    addr = addr.substring(1, addr.length - 1);
  }
  return [addr, s.substring(i + 1)];
}

/** 监听地址是否全网可达（0.0.0.0 / :: / * / 空）—— 这才是「对外开的口子」 */
export function isExposedAddr(addr: string): boolean {
  return addr === '0.0.0.0' || addr === '::' || addr === '*' || addr.length === 0;
}

/** 是否仅本机回环（只有本机进程能连） */
export function isLoopbackAddr(addr: string): boolean {
  return addr === '127.0.0.1' || addr === '::1' || addr.startsWith('127.');
}

/** 监听范围的人话描述 */
export function scopeText(addr: string): string {
  if (isExposedAddr(addr)) {
    return '全网可达（所有网卡）';
  }
  if (isLoopbackAddr(addr)) {
    return '仅本机回环';
  }
  return '指定地址';
}

/** 解析 ss 的 users:(("sshd",pid=1234,fd=3),...) 段；返回 ['sshd', 1234] 或 null */
function parseSsUser(rest: string): string[] | null {
  const re = new RegExp('\\(\\("([^"]+)",pid=(\\d+)');
  const m = re.exec(rest);
  if (m === null) {
    return null;
  }
  return [m[1], m[2]];
}

/** 该行是协议行吗（表头行会被这一关挡掉） */
function isProto(s: string): boolean {
  return s === 'tcp' || s === 'udp' || s === 'tcp6' || s === 'udp6';
}

/**
 * 解析一行 ss / netstat 输出。不是端口行（表头、空行、噪声）返回 null。
 *
 * 两种格式的判别只用一个判据：**第 2 列**。
 *   ss      → `tcp LISTEN 0 128 0.0.0.0:22 ...`  第 2 列是状态字
 *   netstat → `tcp 0      0   0.0.0.0:22 ...`    第 2 列是队列长度（数字）
 * 比"看第几列是地址"稳，因为 netstat 的 UDP 行没有 State 列、列数会少一个。
 */
export function parsePortLine(line: string): PortRow | null {
  const s = line.trim();
  if (s.length === 0) {
    return null;
  }
  const f = s.split(/\s+/);
  if (f.length < 5) {
    return null;
  }
  const proto = f[0].toLowerCase();
  if (!isProto(proto)) {
    return null;
  }

  let state = '';
  let local = '';
  let peer = '';
  let procName = '';
  let pid = '';

  if (!allDigits(f[1])) {
    // ── ss 格式 ──
    state = f[1];
    local = f[4];
    peer = f[5];
    // 进程列可能紧贴在 peer 后（也可能整列缺失）；取第 6 列起的全部内容再匹配
    let rest = '';
    for (let i = 6; i < f.length; i++) {
      rest += (i === 6 ? '' : ' ') + f[i];
    }
    const u = parseSsUser(rest);
    if (u !== null) {
      procName = u[0];
      pid = u[1];
    }
  } else {
    // ── netstat 格式 ──
    local = f[3];
    peer = f[4];
    // TCP 有 State 列、UDP 没有：靠"倒数第二列是不是状态字"来定位 PID/Program 列
    let procField = '';
    if (f.length > 5 && isStateWord(f[5])) {
      state = f[5];
      procField = f.length > 6 ? f[6] : '';
    } else {
      // UDP 行没有状态：ss 用 UNCONN 表示"等待收包"，这里补齐以统一两种来源的语义
      state = proto === 'udp' || proto === 'udp6' ? 'UNCONN' : 'UNKNOWN';
      procField = f.length > 5 ? f[5] : '';
    }
    // PID/Program 形如 `1234/sshd`；无权限或 UDP 无关联进程时是 `-` 或空
    const slash = procField.indexOf('/');
    if (slash > 0 && allDigits(procField.substring(0, slash))) {
      pid = procField.substring(0, slash);
      procName = procField.substring(slash + 1);
    }
  }

  const ap = splitAddrPort(local);
  const port = parseInt(ap[1]);
  if (isNaN(port)) {
    return null;
  }
  const addr = ap[0];
  const expose = isExposedAddr(addr);
  return {
    proto: proto,
    state: state,
    localAddr: addr,
    port: port,
    peerAddr: peer,
    procName: procName,
    pid: pid,
    expose: expose,
    risky: expose && isDangerService(port),
    service: lookupPortService(port),
    raw: s,
  };
}

/** 解析整段输出（跳过表头与噪声行）；远端缺工具时返回空表，由调用方看文本判定 */
export function parsePortList(text: string): PortRow[] {
  const out: PortRow[] = [];
  const lines = text.split('\n');
  for (const line of lines) {
    const row = parsePortLine(line);
    if (row !== null) {
      out.push(row);
    }
  }
  return out;
}

/** 条目的稳定标识（端口 + 协议 + 监听地址：同端口被多进程 SO_REUSEPORT 复用时不至于混淆） */
export function portKey(r: PortRow): string {
  return r.port.toString() + '/' + r.proto + '@' + r.localAddr;
}

// ══════════════════════════════════════════════════════════════════════════
// 呈现用的整理
// ══════════════════════════════════════════════════════════════════════════

/**
 * 排序：高危在前，其次全网可达，再按端口升序。
 * 「先看该处理的」比「按端口号排」更贴合这个面板的使用场景。
 */
export function sortPorts(rows: PortRow[]): PortRow[] {
  const copy = rows.slice();
  copy.sort((a: PortRow, b: PortRow): number => {
    if (a.risky !== b.risky) {
      return a.risky ? -1 : 1;
    }
    if (a.expose !== b.expose) {
      return a.expose ? -1 : 1;
    }
    return a.port - b.port;
  });
  return copy;
}

/**
 * 过滤：关键字（端口号 / 进程名 / 服务名 / 地址）+ 协议 + 仅看全网可达。
 * 关键字大小写不敏感；空串表示不过滤。
 */
export function filterPorts(rows: PortRow[], kw: string, proto: string, exposeOnly: boolean): PortRow[] {
  const k = kw.trim().toLowerCase();
  return rows.filter((r: PortRow): boolean => {
    if (exposeOnly && !r.expose) {
      return false;
    }
    if (proto === 'tcp' && r.proto !== 'tcp' && r.proto !== 'tcp6') {
      return false;
    }
    if (proto === 'udp' && r.proto !== 'udp' && r.proto !== 'udp6') {
      return false;
    }
    if (k.length === 0) {
      return true;
    }
    if (r.port.toString().indexOf(k) >= 0) {
      return true;
    }
    if (r.procName.toLowerCase().indexOf(k) >= 0) {
      return true;
    }
    if (r.service.toLowerCase().indexOf(k) >= 0) {
      return true;
    }
    return r.localAddr.toLowerCase().indexOf(k) >= 0;
  });
}

/** 按进程聚合（「按进程」视图）：同一 PID 的多个端口归到一组 */
export function groupPortsByProc(rows: PortRow[]): PortProcGroup[] {
  const out: PortProcGroup[] = [];
  for (const r of rows) {
    const key = r.pid.length > 0 ? r.pid : 'unknown';
    let g: PortProcGroup | null = null;
    for (const it of out) {
      if (it.key === key) {
        g = it;
        break;
      }
    }
    if (g === null) {
      g = {
        key: key,
        name: r.procName.length > 0 ? r.procName : '（无权限查看进程）',
        pid: r.pid,
        rows: [],
      };
      out.push(g);
    }
    g.rows.push(r);
  }
  // 组内端口升序；组间按「端口数」降序（占得多的先看）
  for (const g of out) {
    g.rows = sortPorts(g.rows);
  }
  out.sort((a: PortProcGroup, b: PortProcGroup): number => b.rows.length - a.rows.length);
  return out;
}

/** 总览统计 */
export function summarizePorts(rows: PortRow[]): PortSummary {
  let listening = 0;
  let tcp = 0;
  let udp = 0;
  let expose = 0;
  let risky = 0;
  let noProc = 0;
  for (const r of rows) {
    if (r.state === 'LISTEN' || r.state === 'UNCONN') {
      listening++;
    }
    if (r.proto === 'tcp' || r.proto === 'tcp6') {
      tcp++;
    } else {
      udp++;
    }
    if (r.expose) {
      expose++;
    }
    if (r.risky) {
      risky++;
    }
    if (r.pid.length === 0) {
      noProc++;
    }
  }
  return {
    total: rows.length, listening: listening, tcp: tcp, udp: udp,
    expose: expose, risky: risky, noProc: noProc,
  };
}

/** 复制到剪贴板的整表文本（贴给同事时比截图好用） */
export function formatPortsText(rows: PortRow[], host: string): string {
  const lines: string[] = [];
  lines.push('【端口占用】' + host + '  ' + new Date().toString());
  const sum = summarizePorts(rows);
  lines.push('共 ' + sum.total.toString() + ' 条监听/连接，其中全网可达 ' + sum.expose.toString()
    + ' 条，高危 ' + sum.risky.toString() + ' 条');
  lines.push('');
  for (const r of sortPorts(rows)) {
    const proc = r.pid.length > 0 ? r.procName + '(' + r.pid + ')' : '-';
    lines.push(r.proto + ' ' + r.state + ' ' + r.localAddr + ':' + r.port.toString()
      + '  ' + r.service + '  ' + proc + (r.risky ? '  [高危]' : r.expose ? '  [全网]' : ''));
  }
  return lines.join('\n');
}

/** 采集时刻的展示文本（HH:MM:SS） */
export function portClock(ts: number): string {
  if (ts <= 0) {
    return '';
  }
  const d = new Date(ts);
  const hh = d.getHours().toString().padStart(2, '0');
  const mm = d.getMinutes().toString().padStart(2, '0');
  const ss = d.getSeconds().toString().padStart(2, '0');
  return hh + ':' + mm + ':' + ss;
}
