/**
 * Redis 运行指标：`redis-cli INFO` / `CLUSTER INFO` 的输出解析（纯函数，无副作用）。
 *
 * 采集路径与 Docker 的读写同一套思路：借通用一次性命令通道
 * （quickExecCommand → quick-exec 事件）在**已有 SSH 会话**上跑 redis-cli，
 * 不为它另开 native 接口（缘由见 Index 里「Docker 写操作通道」那段说明）。
 * 好处是跳板机 / 密钥认证 / 断线重连 / 端口转发 / 录制这些全部自动成立 ——
 * 自研一个 Redis 协议客户端就要把它们再实现一遍（RDP/VNC 就是没接 SSH 的现成反例）。
 *
 * 为什么命令里要埋标记（REDIS_MARK）：quick-exec 的负载里**没有 requestId**，
 * 现有约定是「同一时刻只有一条在途」，但那条约定只在自己子系统内成立
 * （进程操作那一路根本没有 waiter，靠落到 tab.execOut 回写），两路并发必然认错回执。
 * 用 stdout 首行的标记做硬识别，既不抢别人的回执，也不把自己的结果漏进别人的输出框。
 */

/** 采集命令的起始标记（远端 echo 出来的首行） */
export const REDIS_MARK: string = '__QTREDIS__';
/** 集群段的标记（只有集群模式才会 echo） */
export const REDIS_CLUSTER_MARK: string = '__QTCLUSTER__';

/** 解析后的 Redis 运行指标（右栏卡片直接用） */
export interface RedisInfo {
  version: string;      // redis_version
  mode: string;         // 'standalone' | 'cluster'（redis_mode；缺失时回退会话配置）
  uptimeSec: number;    // uptime_in_seconds
  uptimeText: string;   // 已格式化为「3天4小时」这类文案
  clients: number;      // connected_clients
  keys: number;         // keyspace 各库 keys= 求和（集群下是**本节点**可见的键，文案会标注）
  memory: string;       // used_memory_human
  memoryPeak: string;   // used_memory_peak_human
  maxmemory: string;    // maxmemory_human
  role: string;         // master | slave | replica
  rdbOk: boolean;       // rdb_last_bgsave_status == ok
  aofEnabled: boolean;  // aof_enabled == 1
  hitRate: number;      // 命中率 0~1；-1 = 无数据
  clusterState: string; // 'ok' | 'fail' | ''（非集群 / 没采到）
  clusterNodes: number; // cluster_known_nodes
  clusterSize: number;  // cluster_size（主节点数）
  // ── 以下几项供「服务器资源」那三行（CPU / 内存 / 缓存）使用，都要原始数值 ──
  usedMemBytes: number;  // used_memory（字节）
  maxMemBytes: number;   // maxmemory（0 = 未设上限）
  sysMemBytes: number;   // total_system_memory（总量）
  hits: number;          // keyspace_hits（**次数**，不是比率）
  misses: number;        // keyspace_misses
  cpuSec: number;        // used_cpu_sys + used_cpu_user（累计 CPU 秒；占用率要靠两次采样求增量）
  opsPerSec: number;     // instantaneous_ops_per_sec（每秒命令数）
}

/** 秒 → 「3天4小时」/「4小时12分」/「12分」/「30秒」 */
export function formatRedisUptime(sec: number): string {
  if (sec <= 0) {
    return '—';
  }
  const d = Math.floor(sec / 86400);
  const h = Math.floor((sec % 86400) / 3600);
  const m = Math.floor((sec % 3600) / 60);
  if (d > 0) {
    return d + '天' + h + '小时';
  }
  if (h > 0) {
    return h + '小时' + m + '分';
  }
  if (m > 0) {
    return m + '分';
  }
  return sec + '秒';
}

/**
 * INFO 是「KEY:VALUE + # Section」的文本，逐行拆成键值表。
 * keyspace 段的值形如 "keys=1234,expires=5,avg_ttl=0"，单独累加后返回。
 */
function collect(body: string, out: Map<string, string>): number {
  let keys = 0;
  const lines = body.split('\n');
  for (const raw of lines) {
    const line = raw.trim();
    if (line.length === 0 || line.startsWith('#') || line.startsWith('__')) {
      continue;
    }
    const i = line.indexOf(':');
    if (i <= 0) {
      continue;
    }
    const k = line.substring(0, i);
    const v = line.substring(i + 1);
    out.set(k, v);
    if (k.startsWith('db') && v.indexOf('keys=') >= 0) {
      const seg = v.split(',');
      for (const s of seg) {
        if (s.startsWith('keys=')) {
          const n = parseInt(s.substring(5));
          if (!isNaN(n)) {
            keys = keys + n;
          }
        }
      }
    }
  }
  return keys;
}

function num(m: Map<string, string>, k: string): number {
  const v = m.get(k);
  if (v === undefined) {
    return -1;
  }
  const n = parseInt(v);
  return isNaN(n) ? -1 : n;
}

function str(m: Map<string, string>, k: string): string {
  const v = m.get(k);
  return v === undefined ? '' : v;
}

/**
 * 解析采集命令的完整 stdout。
 *
 * 返回 null 表示**一条 Redis 数据都没拿到**（redis-cli 不存在 / 认证失败 / 连不上实例），
 * 调用方据此显示 redisFailReason 的人话原因 —— 而不是画一堆「—」让人以为是采集慢。
 */
export function parseRedisStatus(stdout: string, fallbackMode: string): RedisInfo | null {
  const cut = stdout.indexOf(REDIS_CLUSTER_MARK);
  const mainPart = cut >= 0 ? stdout.substring(0, cut) : stdout;
  const clusterPart = cut >= 0 ? stdout.substring(cut + REDIS_CLUSTER_MARK.length) : '';
  const start = mainPart.indexOf(REDIS_MARK);
  const body = start >= 0 ? mainPart.substring(start + REDIS_MARK.length) : mainPart;
  const m = new Map<string, string>();
  const keys = collect(body, m);
  if (str(m, 'redis_version') === '') {
    return null;
  }
  const cm = new Map<string, string>();
  if (clusterPart.length > 0) {
    collect(clusterPart, cm);
  }
  const hits = num(m, 'keyspace_hits');
  const misses = num(m, 'keyspace_misses');
  const total = hits + misses;
  const mode = str(m, 'redis_mode');
  const uptime = num(m, 'uptime_in_seconds');
  const cpuSys = num(m, 'used_cpu_sys');
  const cpuUser = num(m, 'used_cpu_user');
  // 任一项缺失就整体按「未知」(-1)，不能把缺的当 0 —— 那会让算出来的占用率偏低
  const cpuSec = (cpuSys >= 0 && cpuUser >= 0) ? cpuSys + cpuUser : -1;
  return {
    version: str(m, 'redis_version'),
    // redis_mode 缺失（老版本 / 被裁剪的托管实例）时退回「新建会话时的选择」，
    // 至少不显示成空
    mode: mode.length > 0 ? mode : fallbackMode,
    uptimeSec: uptime,
    uptimeText: formatRedisUptime(uptime),
    clients: num(m, 'connected_clients'),
    keys: keys,
    memory: str(m, 'used_memory_human'),
    memoryPeak: str(m, 'used_memory_peak_human'),
    maxmemory: str(m, 'maxmemory_human'),
    role: str(m, 'role'),
    rdbOk: str(m, 'rdb_last_bgsave_status') === 'ok',
    aofEnabled: str(m, 'aof_enabled') === '1',
    hitRate: (hits >= 0 && misses >= 0 && total > 0) ? hits / total : -1,
    clusterState: str(cm, 'cluster_state'),
    clusterNodes: num(cm, 'cluster_known_nodes'),
    clusterSize: num(cm, 'cluster_size'),
    usedMemBytes: num(m, 'used_memory'),
    maxMemBytes: num(m, 'maxmemory'),
    sysMemBytes: num(m, 'total_system_memory'),
    hits: hits,
    misses: misses,
    cpuSec: cpuSec,
    opsPerSec: num(m, 'instantaneous_ops_per_sec')
  };
}

/**
 * 采集失败原因：按 stderr 归类成人话。
 * 四类是最常见的四种失败，剩下的原样回显首行（截断，避免把整段 stderr 塞进 20px 高的行）。
 */
export function redisFailReason(stderr: string, stdout: string): string {
  const raw = stderr.length > 0 ? stderr : stdout;
  const s = raw.toLowerCase();
  if (s.indexOf('command not found') >= 0 || s.indexOf('not found') >= 0) {
    return '远端未安装 redis-cli（可在会话里改用手写命令）';
  }
  if (s.indexOf('noauth') >= 0 || s.indexOf('wrongpass') >= 0) {
    return '需要认证：请在会话里填写 Redis 口令';
  }
  if (s.indexOf('could not connect') >= 0 || s.indexOf('connection refused') >= 0
    || s.indexOf('connection reset') >= 0) {
    return '连不上实例：检查地址 / 端口，或服务未启动';
  }
  if (s.indexOf('timeout') >= 0 || s.indexOf('timed out') >= 0) {
    return '连接超时：实例不可达';
  }
  const one = raw.trim().split('\n')[0];
  return one.length > 0 ? one.substring(0, 60) : '未取到数据';
}

/**
 * 一个客户端连接（`CLIENT LIST` 的一行）。
 *
 * @Observed：右栏列表要与进程列表同一套做法 —— ForEach 的键只取 id（稳定），
 * 每轮轮询拿到的是**新对象**，靠 @ObjectLink 观察对象本身把数值刷新进已复用的行组件。
 * 若把 omem / idle 编进键，每 5 秒就会整列重建一次；若键稳定又不观察对象，
 * 数值就永远停在第一次的值（这正是「改了不刷新」那类 bug 的成因）。
 */
@Observed
export class RedisClientRow {
  id: string = '';
  addr: string = '';     // 客户端地址 ip:port
  name: string = '';     // CLIENT SETNAME 设的名字
  user: string = '';     // ACL 用户（6.0+）
  cmd: string = '';      // 最后一条命令，如 get / client|list
  idle: number = 0;      // 空闲秒数
  age: number = 0;       // 连接存活秒数
  db: number = 0;        // 所在库
  // 输出缓冲占用（字节）。这是本列表**唯一值得告警**的量：客户端不读数据时它会涨到
  // 几百 MB 把 Redis 内存吃爆（MONITOR/SUBSCRIBE 忘了关、慢消费者），
  // 所以行底色的宽度与颜色都以它为准（见 MonitorPanel.RedisClientLine）
  omem: number = 0;
  /**
   * 这一行的**全部** key=value（保持服务端给的顺序）。
   *
   * 详情弹窗靠它工作：CLIENT LIST 的字段随版本变化（tot-net-* / resp / redir 是 7.0+，
   * lib-name / lib-ver 是 7.2+，托管实例还会裁字段），所以不逐个建模 ——
   * 常用的几个上面已有具名属性（列表行要用），其余原样留着，详情页按已知键给出中文标签、
   * 未知键原样列出。这样任何版本都不会「少显示一块」，也不用随版本改代码。
   */
  fields: Map<string, string> = new Map<string, string>();
}

/**
 * 解析 `CLIENT LIST`：每行一个客户端，「key=value」空格分隔。
 * 只取界面用得到的字段，且全都在 2.8 就有 —— 不依赖 7.0 才加的 tot-net-* / resp / redir。
 */
export function parseRedisClients(text: string): RedisClientRow[] {
  const out: RedisClientRow[] = [];
  const lines = text.split('\n');
  for (const raw of lines) {
    const line = raw.trim();
    // 跳过空行与报错文本（NOPERM / unknown command 之类会混在 stdout 里）
    if (line.indexOf('id=') !== 0) {
      continue;
    }
    const row = new RedisClientRow();
    const parts = line.split(' ');
    for (const kv of parts) {
      const eq = kv.indexOf('=');
      if (eq <= 0) {
        continue;
      }
      const k = kv.substring(0, eq);
      const v = kv.substring(eq + 1);
      row.fields.set(k, v);   // 全字段留存，供详情弹窗按版本如实展示
      if (k === 'id') {
        row.id = v;
      } else if (k === 'addr') {
        row.addr = v;
      } else if (k === 'name') {
        row.name = v;
      } else if (k === 'user') {
        row.user = v;
      } else if (k === 'cmd') {
        row.cmd = v;
      } else if (k === 'idle') {
        row.idle = parseInt(v) || 0;
      } else if (k === 'age') {
        row.age = parseInt(v) || 0;
      } else if (k === 'db') {
        row.db = parseInt(v) || 0;
      } else if (k === 'omem') {
        row.omem = parseInt(v) || 0;
      }
    }
    if (row.id.length > 0) {
      out.push(row);
    }
  }
  return out;
}
