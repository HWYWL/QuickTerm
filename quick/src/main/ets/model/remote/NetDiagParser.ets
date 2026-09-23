/**
 * 连接诊断的纯解析层：把「远端命令的输出」解析成面板能直接渲染的结构。
 *
 * 为什么放在 model/remote：与 MonitorProtocolParser / OutputTableParser 同一范式 ——
 * 纯函数、不碰 UI 状态、逐行容错（认不出的行跳过而不是整体失败）、可离线断言。
 *
 * 覆盖三类输出（都是**远端**工具打的，本机没有 DNS/TLS/ICMP 能力，见 ConnDiagnosticsDialog 头注释）：
 *   · `mtr -r -n` 与 `traceroute -n`（两种格式差别不小，都要认）
 *   · `getent hosts` / `nslookup` / `dig +short`（三种解析器输出形态）
 * 另外提供端口服务名与证书到期换算这类小工具。
 */

/** 端口探测的一行 */
export interface PortProbeRow {
  port: number;
  /** 服务名（SSH / HTTP / MySQL…），只是给人看的提示，不代表对端真在跑这个服务 */
  service: string;
  /** 是否握手成功（TCP 三次握手完成） */
  ok: boolean;
  /** 握手耗时毫秒（失败时为 -1） */
  ms: number;
  /** 说明：失败原因或「本会话端口」等标注 */
  note: string;
}

/** DNS 解析出来的一条（A / AAAA / CNAME / 说明） */
export interface DnsRow {
  kind: string;
  value: string;
}

/**
 * TLS 证书的展示结构。
 *
 * 由原生 `rdpProbeCertificate` 的结果规整而来（它是工程里唯一能做真实 TLS 握手的通道，
 * VNC/RDP 预检在用）。**只有叶证书**：原生侧拿到了完整链但只用于校验、没有外传，
 * 所以面板上要如实写「叶证书」，不要把签发者当成一条链来展示。
 */
export interface TlsInfoView {
  /** 握手与解析是否成功 */
  ok: boolean;
  /** 证书主体（CN 或完整 subject） */
  subject: string;
  /** 签发者（链上级的信息就它这一条） */
  issuer: string;
  commonName: string;
  notBeforeMs: number;
  notAfterMs: number;
  fingerprint: string;
  /** 是否由系统信任的根签发 */
  rootTrusted: boolean;
  /** 证书里的主机名与连接目标是否不一致（不一致 = 中间人风险或配置错） */
  hostMismatch: boolean;
  /** 失败原因（ok=false 时） */
  errorText: string;
}

/** 空证书结构（ArkUI 组件参数要有初值） */
export function emptyTlsInfo(): TlsInfoView {
  return {
    ok: false, subject: '', issuer: '', commonName: '', notBeforeMs: 0, notAfterMs: 0,
    fingerprint: '', rootTrusted: false, hostMismatch: false, errorText: '',
  };
}

/** 逐跳的一跳 */
export interface MtrHop {
  idx: number;
  host: string;
  /** 平均延迟毫秒；-1 = 该跳没回应（`*` 或 `???`） */
  ms: number;
  /** 丢包百分比；-1 = 该格式未提供（traceroute 没有这一列） */
  loss: number;
}

/**
 * 诊断面板默认探测的端口。
 *
 * 选择标准：一是覆盖常见远程运维入口，二是「通了才说明路径和策略都没问题」的那几个。
 * 22/3389/5900 分别对应本应用支持的 SSH / RDP / VNC；3306/5432/6379 是数据库；
 * 80/443/8080 用来判断是否只有应用端口被挡（很常见的一种企业网络策略）。
 */
export const DIAG_PORTS: number[] = [22, 80, 443, 3306, 5432, 6379, 8080, 3389, 5900];

// 首尾各留一个空格：查找时用 ' 22:' 这种形式匹配，若首项没有前导空格就永远匹配不到
// （这是断言抓到的：22 查不出来，6379 却正常）
const PORT_SERVICES: string = ' 22:SSH 23:Telnet 25:SMTP 53:DNS 80:HTTP 110:POP3 143:IMAP'
  + ' 443:HTTPS 465:SMTPS 587:SMTP 993:IMAPS 995:POP3S 1433:MSSQL 1521:Oracle'
  + ' 3306:MySQL 3389:RDP 5432:PostgreSQL 5672:AMQP 5900:VNC 6379:Redis'
  + ' 8080:HTTP-Alt 8443:HTTPS-Alt 9200:Elasticsearch 11211:Memcached 27017:MongoDB ';

/** 端口 → 服务名；认不出返回空串（界面上直接不显示，不编名字） */
export function portService(port: number): string {
  const needle = ' ' + port.toString() + ':';
  const i = PORT_SERVICES.indexOf(needle);
  if (i < 0) {
    return '';
  }
  const from = i + needle.length;
  const to = PORT_SERVICES.indexOf(' ', from);
  return to < 0 ? PORT_SERVICES.substring(from) : PORT_SERVICES.substring(from, to);
}

/**
 * 解析 `mtr -r -n`（report 模式）的输出。
 *
 * 真实形态（列之间空格数不固定，`???` 表示该跳不回包）：
 * ```
 * HOST: client             Loss%   Snt   Last   Avg  Best  Wrst StDev
 *   1.|-- 192.168.1.1      0.0%     3    1.2   1.3   1.1   1.6   0.2
 *   2.|-- ???            100.0%     3    0.0   0.0   0.0   0.0   0.0
 * ```
 * 不同版本前缀有 `1.|--`、`1. `、` 1.` 几种，故用宽松匹配：行首跳号 + 可选 `|--` + 主机 + `loss%` + 次数 + 均值。
 */
export function parseMtrOutput(text: string): MtrHop[] {
  const hops: MtrHop[] = [];
  for (const raw of text.split('\n')) {
    const line = raw.trimEnd();
    if (line.trim().length === 0) {
      continue;
    }
    // 跳号与主机：`1.|-- host` / `1. host` / `1.  host`
    const head = /^\s*(\d+)\.[\s|]*-{0,3}\s*(\S+)\s+(.*)$/.exec(line);
    if (head === null) {
      continue;
    }
    const idx = parseInt(head[1], 10);
    const hostRaw = head[2];
    const rest = head[3];
    // 丢包率与均值：`0.0% 3 1.2 1.3 ...`（loss 在前，avg 是第 4 个字段）
    const cols = rest.split(/\s+/);
    let loss = -1;
    let ms = -1;
    if (cols.length >= 1 && cols[0].indexOf('%') > 0) {
      const l = parseFloat(cols[0].substring(0, cols[0].length - 1));
      loss = isNaN(l) ? -1 : l;
      // Snt Last Avg ...：Avg 是第 4 个（下标 3）
      if (cols.length >= 4) {
        const a = parseFloat(cols[3]);
        ms = isNaN(a) ? -1 : a;
      }
    }
    hops.push({
      idx: idx,
      // `???` / `*` 都是「这一跳没回包」，统一成 ??? 交给界面显示
      host: (hostRaw === '???' || hostRaw === '*') ? '???' : hostRaw,
      ms: ms,
      loss: loss,
    });
  }
  return hops;
}

/**
 * 解析 `traceroute -n` 的输出（mtr 不存在时的兜底，格式与 mtr 完全不同）。
 *
 * 真实形态：
 * ```
 * traceroute to 1.1.1.1 (1.1.1.1), 15 hops max, 60 byte packets
 *  1  192.168.1.1  0.512 ms  0.480 ms  0.470 ms
 *  2  * * *
 *  3  10.0.0.1  12.1 ms  11.9 ms  12.4 ms
 * ```
 * 每跳给三个时间，取平均；`* * *` 记成未回应。丢包率该格式不提供，填 -1（界面据此不显示丢包列）。
 */
export function parseTracerouteOutput(text: string): MtrHop[] {
  const hops: MtrHop[] = [];
  for (const raw of text.split('\n')) {
    const line = raw.trim();
    const head = /^(\d+)\s+(\S+)\s*(.*)$/.exec(line);
    if (head === null) {
      continue;
    }
    const idx = parseInt(head[1], 10);
    const hostRaw = head[2];
    const times: number[] = [];
    const re = /([\d.]+)\s*ms/g;
    let m: RegExpExecArray | null;
    while ((m = re.exec(line)) !== null) {
      const v = parseFloat(m[1]);
      if (!isNaN(v)) {
        times.push(v);
      }
    }
    let ms = -1;
    if (times.length > 0) {
      let sum = 0;
      for (const t of times) {
        sum += t;
      }
      ms = Math.round(sum / times.length * 10) / 10;
    }
    hops.push({
      idx: idx,
      host: (hostRaw === '*' || hostRaw.indexOf('*') === 0) ? '???' : hostRaw,
      ms: ms,
      loss: -1,
    });
  }
  return hops;
}

/** 两种逐跳格式一起认（先按 mtr，再按 traceroute；前者命中就不再试后者） */
export function parseHops(text: string): MtrHop[] {
  const byMtr = parseMtrOutput(text);
  if (byMtr.length > 0) {
    return byMtr;
  }
  return parseTracerouteOutput(text);
}

/** 是否像 IPv4/IPv6 地址（用于把解析结果里的地址挑出来） */
function looksLikeIp(s: string): boolean {
  if (/^(\d{1,3}\.){3}\d{1,3}$/.test(s)) {
    return true;
  }
  return /^[0-9a-fA-F:]{2,}$/.test(s) && s.indexOf(':') >= 0;
}

/**
 * 解析远端的域名解析结果，覆盖三种工具的输出：
 *
 * 1. `getent hosts <name>`：`10.0.0.5   web1.example.com web1`
 * 2. `nslookup <name>`：`Name:` / `Aliases:` / `Address:`
 * 3. `dig +short <name>`：裸地址或 CNAME（带结尾点）
 *
 * 为什么三种都认：远端未必装了 dig，也未必有 getent（busybox 环境常缺）；
 * 面板下发的是「按可用性依次尝试」的组合命令，谁先成功就会是哪种格式。
 */
export function parseHostLookup(text: string): DnsRow[] {
  const rows: DnsRow[] = [];
  const seen: string[] = [];
  const push = (kind: string, value: string): void => {
    const v = value.trim();
    if (v.length === 0) {
      return;
    }
    const key = kind + '|' + v;
    for (const s of seen) {
      if (s === key) {
        return;
      }
    }
    seen.push(key);
    rows.push({ kind: kind, value: v });
  };
  let afterName = false;
  for (const raw of text.split('\n')) {
    const line = raw.trim();
    if (line.length === 0) {
      continue;
    }
    // ① nslookup
    if (/^Name:/i.test(line)) {
      afterName = true;
      push('主机名', line.substring(5));
      continue;
    }
    if (/^Aliases:/i.test(line)) {
      afterName = true;
      for (const a of line.substring(8).trim().split(/\s+/)) {
        push('别名', a);
      }
      continue;
    }
    if (/^Address(es)?:/i.test(line)) {
      const i = line.indexOf(':');
      const val = line.substring(i + 1).trim();
      // nslookup 顶部那段是「DNS 服务器地址」，在出现 Name/Aliases 之前一律不算解析结果
      if (afterName) {
        // 形如 `1.2.3.4#53` 的服务器行不会走到这里（那在 Name 之前）；这里只取地址本身
        const cut = val.split(/\s+/);
        for (const one of cut) {
          const ip = one.indexOf('#') >= 0 ? one.substring(0, one.indexOf('#')) : one;
          if (looksLikeIp(ip)) {
            push('地址', ip);
          } else if (ip.length > 0) {
            push('地址', ip);
          }
        }
      }
      continue;
    }
    if (/^(Server|服务器):/i.test(line)) {
      continue;
    }
    // ② getent hosts：`<ip> <name> [alias...]`
    const getent = /^(\S+)\s+(\S+)(.*)$/.exec(line);
    if (getent !== null && looksLikeIp(getent[1])) {
      push('地址', getent[1]);
      push('主机名', getent[2]);
      for (const a of getent[3].trim().split(/\s+/)) {
        push('别名', a);
      }
      continue;
    }
    // ③ dig +short：裸地址，或以点结尾的 CNAME
    if (looksLikeIp(line)) {
      push('地址', line);
      continue;
    }
    if (/\.$/.test(line) && !/\s/.test(line)) {
      push('CNAME', line.substring(0, line.length - 1));
    }
  }
  return rows;
}

/** 证书剩余天数（向上取整到天；已过期返回负数） */
export function certDaysLeft(notAfterMs: number, nowMs: number): number {
  if (notAfterMs <= 0) {
    return -1;
  }
  return Math.floor((notAfterMs - nowMs) / 86400000);
}

/** 毫秒 → 'YYYY-MM-DD'（证书有效期只关心到天） */
export function fmtCertDate(ms: number): string {
  if (ms <= 0) {
    return '—';
  }
  const d = new Date(ms);
  const m = d.getMonth() + 1;
  const day = d.getDate();
  return d.getFullYear().toString() + '-' + (m < 10 ? '0' : '') + m.toString()
    + '-' + (day < 10 ? '0' : '') + day.toString();
}

/** 端口矩阵汇总成一句话（复制到剪贴板与面板顶部都用它） */
export function summarizePorts(rows: PortProbeRow[], sessionPort: number): string {
  if (rows.length === 0) {
    return '未检测';
  }
  let ok = 0;
  for (const r of rows) {
    if (r.ok) {
      ok++;
    }
  }
  let self = '';
  for (const r of rows) {
    if (r.port === sessionPort) {
      self = r.ok ? '本会话端口通' : '本会话端口不通';
      break;
    }
  }
  const head = ok.toString() + '/' + rows.length.toString() + ' 个端口可连接';
  return self.length > 0 ? head + '（' + self + '）' : head;
}
