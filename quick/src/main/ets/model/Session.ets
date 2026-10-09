// 会话数据模型
// 认证方式：password / key / keyboard-interactive 三条都已接通 —— key 用 keyPath
//（配合 keyPassphrase，支持 .enc 加密私钥，读取与解密见 Index.loadKeyData），
// 连接时由 Index.buildSshConfigBase 组装成原生 QuickAuth
import { util } from '@kit.ArkTS';
import { T_DANGER, T_WARNING, T_SUCCESS } from './Theme';
// Redis 直连的命令拼装在 model/RedisClient.ets 里（RESP 报文），本文件不参与

// 环境标记：'' 未标记 | 'prod' 生产 | 'stage' 预发 | 'test' 测试
// 用途是"防手抖"——连上生产机后终端加红边 + PROD 标识，敲危险命令前先愣一下。
export const ENV_PROD: string = 'prod';
export const ENV_STAGE: string = 'stage';
export const ENV_TEST: string = 'test';

export function envLabel(tag: string): string {
  if (tag === ENV_PROD) {
    return '生产';
  }
  if (tag === ENV_STAGE) {
    return '预发';
  }
  if (tag === ENV_TEST) {
    return '测试';
  }
  return '';
}

export function envColor(tag: string): string {
  if (tag === ENV_PROD) {
    return T_DANGER;
  }
  if (tag === ENV_STAGE) {
    return T_WARNING;
  }
  if (tag === ENV_TEST) {
    return T_SUCCESS;
  }
  return '';
}

// 环境色的浅底版本（横幅底纹）：ArkUI 的 8 位色是 #AARRGGBB，
// 必须在 '#' 之后插透明度——直接拼在 6 位色尾部会被当成 #RRGGBBAA 误读。
export function envTint(tag: string, alpha: string): string {
  const c = envColor(tag);
  return c === '' ? '' : '#' + alpha + c.substring(1);
}

// 端口转发规则（Rust 侧后续接入）
export interface TunnelRule {
  kind: string;       // 'L' 本地 | 'R' 远程 | 'D' 动态
  name: string;       // 可选
  localHost: string;  // 动态(D)时留空
  listenPort: string;
  targetHost: string;
  targetPort: string;
}

export class Session {
  id: string = '';
  proto: string = 'ssh'; // 'ssh' | 'telnet' | 'serial' | 'rdp' | 'vnc'
  name: string = '';
  host: string = '';
  port: string = '22';
  user: string = 'root';
  auth: string = 'password'; // 'password' | 'key' | 'keyboard-interactive'
  password: string = '';
  keyPath: string = '';
  keyPassphrase: string = '';
  group: string = '';        // 分组名，'' = 未分组
  note: string = '';
  envTag: string = '';       // 环境标记：'' 未标记 | 'prod' 生产 | 'stage' 预发 | 'test' 测试
  lastUsed: string = 'never';
  // 在线状态（会话列表红绿点）：-1 未知/探测中，0 离线（红），1 在线（绿）。
  // 运行时由 TCP 探测填充，并持久化缓存以便下次启动立即显示。
  online: number = -1;

  // ── 高级设置（字符集 / 代理 / 跳板机 / shell 集成 / 隧道）──────────────
  // 先 UI + 持久化，连接时 Rust 侧后续逐项接入
  charset: string = 'UTF-8';              // 终端字符集：UTF-8 | GB2312 | GBK
  proxyType: string = '';                 // '' 无 | 'socks5' | 'http'
  proxyAddr: string = '';                 // 代理地址 host:port
  jumpSessionId: string = '';             // 跳板机：另一会话 id，'' = 直接连接
  disableShellIntegration: boolean = false;
  tunnels: TunnelRule[] = [];
  sshReconnect: boolean = true;           // 断线自动重连（仅传输意外中断时触发）
  sshReconnectMaxAttempts: number = 5;    // 最大连续重连次数
  sshTmuxAttach: boolean = false;         // 连接后自动附着远端 tmux 会话
  sshTmuxSession: string = '';            // tmux 会话名，'' = 使用会话名称
  // agent 转发：把本机保存的密钥通过 agent 通道转发到远端（私钥不出本机），
  // 使远端能直接 git push / scp 到别的机器。开通后需重新连接才生效（连接期协商）。
  sshAgentForward: boolean = false;
  // 登录后自动执行（SSH）：shell 就绪并等待 postLoginDelayMs 后自动发送一次命令
  postLoginEnabled: boolean = false;
  postLoginCommand: string = '';
  postLoginDelayMs: number = 1000;

  // ── Redis 直连（proto === 'redis'）──────────────────────────────────
  // 与 SSH 同级的独立协议：直连 host:port，走 RESP，**不需要远端有 redis-cli**。
  // 连接地址就用上面的 host / port（它本来就是「连到哪个地址」），这里只放 Redis 特有的三项。
  redisMode: string = 'standalone';  // 'standalone' 单机 | 'cluster' 集群
  // 认证复用 user / password：Redis 6+ 的 ACL 是 AUTH <用户名> <口令>（两个都填），
  // 6 之前只认 AUTH <口令>（用户名留空），没开认证就都留空。
  // 口令只走 AUTH 报文，**不进任何命令行、不进 argv**。
  // 库号不做成配置项：绝大多数实例只用 0 号库，需要切库在控制台敲 SELECT <n> 即可。
  // 经跳板机连接：填一台**已保存的 SSH 会话**的 id（'' = 直连）。
  // 实现不是「在 Redis 协议里做跳板」，而是借 native 的本地转发（-L）：在那台 SSH 会话上
  // 把目标的 host:port 转到本机，RESP 客户端连 127.0.0.1 即可 —— 跳板链（该会话自己的
  // proxy_jump）由 SSH 那套现成能力承担，Redis 这一侧一行 SSH 代码都不用写。
  redisJumpSessionId: string = '';

  // ── 串口设置（proto === 'serial'）──────────────────────────────────
  portPath: string = '';        // 设备节点，如 /dev/ttyS0、/dev/ttyUSB0（transport='local' 时用）
  baudRate: number = 115200;    // 波特率
  dataBits: number = 8;         // 数据位：5/6/7/8
  stopBits: number = 1;         // 停止位：1/2
  parity: string = 'none';      // 校验：none/odd/even/mark/space
  flowControl: string = 'none'; // 流控：none/hardware/software
  // 传输方式：'local' 本机 /dev 设备（HarmonyOS 沙箱内打不开，仅作兼容保留）；
  // 'usb' USB 串口（@ohos.usbManager.serial，需 USB 转串口模块）；
  // 'bt'  蓝牙串口（@ohos.bluetooth.socket 的 SPP）。
  // usb / bt 两类由 ArkTS 持有物理链路，字节经 quickSerialFeed 喂给 Rust 会话。
  serialTransport: string = 'local';
  // USB = 端口号字符串（SerialPort.portId）；蓝牙 = 设备 MAC 地址；local = ''（改用 portPath）
  serialDeviceId: string = '';
  serialDeviceName: string = ''; // 设备展示名，仅用于界面回显与日志

  // ── RDP 设置（proto === 'rdp'）────────────────────────────────────
  domain: string = '';          // Windows 域，'' = 本地账号
  rdpWidth: number = 0;         // 桌面宽度；0 = 跟随屏幕自适应（满屏无黑边）
  rdpHeight: number = 0;        // 桌面高度；0 = 跟随屏幕自适应
  rdpColorDepth: number = 32;   // 颜色深度：16/24/32

  // ── VNC 设置（proto === 'vnc'）────────────────────────────────────
  vncTls: boolean = false;               // 启用 TLS 传输加密；自签名证书首次连接需确认
  vncSecurityPolicy: string = 'trusted_network'; // 安全策略：secure_only（强制TLS）| trusted_network（可信网络）| allow_plaintext（允许明文）
  vncViewOnly: boolean = false;          // 只读模式：本机键盘鼠标不下发
  vncClipboardEnabled: boolean = true;   // 剪贴板双向同步
  vncPreferredEncoding: string = 'auto'; // 首选编码：auto | zrle | hextile | raw | copyrect
  vncColorDepth: string = 'auto';        // 色深偏好：auto | 24 | 16 | 8
  vncFrameRateLimit: number = 30;        // 帧率上限；0 = 不限制
  vncCertFingerprint: string = '';       // 已信任的服务器证书指纹（SHA-256），'' = 未固定

  static newId(): string {
    return util.generateRandomUUID(true);
  }

  // 深拷贝（新 id），用于"复制会话"
  copy(): Session {
    const s = new Session();
    s.id = Session.newId();
    s.proto = this.proto;
    s.name = this.name;
    s.host = this.host;
    s.port = this.port;
    s.user = this.user;
    s.auth = this.auth;
    s.password = this.password;
    s.keyPath = this.keyPath;
    s.keyPassphrase = this.keyPassphrase;
    s.group = this.group;
    s.note = this.note;
    s.envTag = this.envTag;
    s.lastUsed = this.lastUsed;
    s.charset = this.charset;
    s.proxyType = this.proxyType;
    s.proxyAddr = this.proxyAddr;
    s.jumpSessionId = this.jumpSessionId;
    s.disableShellIntegration = this.disableShellIntegration;
    s.sshReconnect = this.sshReconnect;
    s.sshReconnectMaxAttempts = this.sshReconnectMaxAttempts;
    s.sshTmuxAttach = this.sshTmuxAttach;
    s.sshTmuxSession = this.sshTmuxSession;
    s.sshAgentForward = this.sshAgentForward;
    s.postLoginEnabled = this.postLoginEnabled;
    s.postLoginCommand = this.postLoginCommand;
    s.postLoginDelayMs = this.postLoginDelayMs;
    s.redisMode = this.redisMode;
    s.redisJumpSessionId = this.redisJumpSessionId;
    s.tunnels = this.tunnels.map((t: TunnelRule): TunnelRule => {
      return { kind: t.kind, name: t.name, localHost: t.localHost,
        listenPort: t.listenPort, targetHost: t.targetHost, targetPort: t.targetPort };
    });
    s.portPath = this.portPath;
    s.baudRate = this.baudRate;
    s.dataBits = this.dataBits;
    s.stopBits = this.stopBits;
    s.parity = this.parity;
    s.flowControl = this.flowControl;
    s.serialTransport = this.serialTransport;
    s.serialDeviceId = this.serialDeviceId;
    s.serialDeviceName = this.serialDeviceName;
    s.domain = this.domain;
    s.rdpWidth = this.rdpWidth;
    s.rdpHeight = this.rdpHeight;
    s.rdpColorDepth = this.rdpColorDepth;
    s.vncTls = this.vncTls;
    s.vncSecurityPolicy = this.vncSecurityPolicy;
    s.vncViewOnly = this.vncViewOnly;
    s.vncClipboardEnabled = this.vncClipboardEnabled;
    s.vncPreferredEncoding = this.vncPreferredEncoding;
    s.vncColorDepth = this.vncColorDepth;
    s.vncFrameRateLimit = this.vncFrameRateLimit;
    s.vncCertFingerprint = this.vncCertFingerprint;
    return s;
  }

  // 标签页/列表展示名：空名称回退 user@host
  displayName(): string {
    if (this.name.length > 0) {
      return this.name;
    }
    return this.user + '@' + this.host;
  }

  // host:port（port 为 22 时省略，照搬桌面版显示规则）
  displayHost(): string {
    if (this.port.length > 0 && this.port !== '22') {
      return this.host + ':' + this.port;
    }
    return this.host;
  }

  // Redis 直连不需要在这里拼任何命令行：它不走 SSH、不依赖远端 redis-cli，
  // 命令由 model/RedisClient.ets 以 RESP 报文直接发出（口令也走 AUTH 报文）。

  static fromObject(o: Record<string, Object>): Session {
    const s = new Session();
    s.id = (o['id'] as string) ?? '';
    if (s.id === '') {
      s.id = Session.newId();
    }
    s.name = (o['name'] as string) ?? '';
    s.proto = (o['proto'] as string) ?? 'ssh';
    s.host = (o['host'] as string) ?? '';
    s.port = ((o['port'] as string) ?? '') === '' ? '22' : (o['port'] as string);
    s.user = (o['user'] as string) ?? 'root';
    s.auth = (o['auth'] as string) ?? 'password';
    s.password = (o['password'] as string) ?? '';
    s.keyPath = (o['keyPath'] as string) ?? '';
    s.keyPassphrase = (o['keyPassphrase'] as string) ?? '';
    s.group = (o['group'] as string) ?? '';
    s.note = (o['note'] as string) ?? '';
    s.envTag = (o['envTag'] as string) ?? '';
    s.lastUsed = (o['lastUsed'] as string) ?? 'never';
    // 恢复上次探测的在线状态（-1 未知 / 0 离线 / 1 在线），首次打开即可标红
    s.online = (o['online'] as number) ?? -1;
    s.charset = (o['charset'] as string) ?? 'UTF-8';
    s.proxyType = (o['proxyType'] as string) ?? '';
    s.proxyAddr = (o['proxyAddr'] as string) ?? '';
    s.jumpSessionId = (o['jumpSessionId'] as string) ?? '';
    s.disableShellIntegration = (o['disableShellIntegration'] as boolean) ?? false;
    s.sshReconnect = (o['sshReconnect'] as boolean) ?? true;
    s.sshReconnectMaxAttempts = (o['sshReconnectMaxAttempts'] as number) ?? 5;
    s.sshTmuxAttach = (o['sshTmuxAttach'] as boolean) ?? false;
    s.sshTmuxSession = (o['sshTmuxSession'] as string) ?? '';
    s.sshAgentForward = (o['sshAgentForward'] as boolean) ?? false;
    s.postLoginEnabled = (o['postLoginEnabled'] as boolean) ?? false;
    s.postLoginCommand = (o['postLoginCommand'] as string) ?? '';
    s.postLoginDelayMs = (o['postLoginDelayMs'] as number) ?? 1000;
    s.redisMode = ((o['redisMode'] as string) ?? '') === '' ? 'standalone' : (o['redisMode'] as string);
    s.redisJumpSessionId = (o['redisJumpSessionId'] as string) ?? '';
    // 跳板机会话的在线状态**不跨启动保留**，复位成 -1（未知 → 不画点）。
    //
    // 理由：红绿点靠 TCP 直连探测刷新，而跳板机会话没有直连探测路径（见 Index.probeTargetList），
    // 只能由「本次进程内的连接结果」驱动（Index.markJumpSessionOnline）。于是持久化它
    // 就等于把一次瞬时失败永久钉成小红点 —— 它不会被任何探测改写，而用户下次连上时
    // 看到的仍是上次的红点，表现为「明明能正常连接，却一直标红」。
    // 探测类会话不受影响：它们的点由探测决定，启动几秒内就会刷新。
    if (s.jumpSessionId.length > 0 || s.redisJumpSessionId.length > 0) {
      s.online = -1;
    }
    s.portPath = (o['portPath'] as string) ?? '';
    s.baudRate = (o['baudRate'] as number) ?? 115200;
    s.dataBits = (o['dataBits'] as number) ?? 8;
    s.stopBits = (o['stopBits'] as number) ?? 1;
    s.parity = (o['parity'] as string) ?? 'none';
    s.flowControl = (o['flowControl'] as string) ?? 'none';
    // 旧数据没有这三个字段：transport 缺省回退 'local'（本机 /dev 设备）
    s.serialTransport = ((o['serialTransport'] as string) ?? '') === '' ? 'local' : (o['serialTransport'] as string);
    s.serialDeviceId = (o['serialDeviceId'] as string) ?? '';
    s.serialDeviceName = (o['serialDeviceName'] as string) ?? '';
    s.domain = (o['domain'] as string) ?? '';
    s.rdpWidth = (o['rdpWidth'] as number) ?? 0;   // 0 = 跟随屏幕自适应
    s.rdpHeight = (o['rdpHeight'] as number) ?? 0;
    s.rdpColorDepth = (o['rdpColorDepth'] as number) ?? 32;
    s.vncTls = (o['vncTls'] as boolean) ?? false;
    s.vncSecurityPolicy = (o['vncSecurityPolicy'] as string) ?? 'trusted_network';
    s.vncViewOnly = (o['vncViewOnly'] as boolean) ?? false;
    s.vncClipboardEnabled = (o['vncClipboardEnabled'] as boolean) ?? true;
    s.vncPreferredEncoding = (o['vncPreferredEncoding'] as string) ?? 'auto';
    s.vncColorDepth = (o['vncColorDepth'] as string) ?? 'auto';
    s.vncFrameRateLimit = (o['vncFrameRateLimit'] as number) ?? 30;
    s.vncCertFingerprint = (o['vncCertFingerprint'] as string) ?? '';
    const tunnels = o['tunnels'] as object[];
    if (Array.isArray(tunnels)) {
      for (const t of tunnels) {
        const tr = t as Record<string, Object>;
        s.tunnels.push({
          kind: (tr['kind'] as string) ?? 'L',
          name: (tr['name'] as string) ?? '',
          localHost: (tr['localHost'] as string) ?? '',
          listenPort: (tr['listenPort'] as string) ?? '',
          targetHost: (tr['targetHost'] as string) ?? '',
          targetPort: (tr['targetPort'] as string) ?? '',
        });
      }
    }
    return s;
  }
}
