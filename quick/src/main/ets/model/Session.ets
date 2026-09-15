// 会话数据模型
// Rust 层暂只支持密码认证，私钥字段先持久化，Phase 4 接入
import { util } from '@kit.ArkTS';
import { T_DANGER, T_WARNING, T_SUCCESS } from './Theme';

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
  // 登录后自动执行（SSH）：shell 就绪并等待 postLoginDelayMs 后自动发送一次命令
  postLoginEnabled: boolean = false;
  postLoginCommand: string = '';
  postLoginDelayMs: number = 1000;

  // ── 串口设置（proto === 'serial'）──────────────────────────────────
  portPath: string = '';        // 设备节点，如 /dev/ttyS0、/dev/ttyUSB0
  baudRate: number = 115200;    // 波特率
  dataBits: number = 8;         // 数据位：5/6/7/8
  stopBits: number = 1;         // 停止位：1/2
  parity: string = 'none';      // 校验：none/odd/even/mark/space
  flowControl: string = 'none'; // 流控：none/hardware/software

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
    s.postLoginEnabled = this.postLoginEnabled;
    s.postLoginCommand = this.postLoginCommand;
    s.postLoginDelayMs = this.postLoginDelayMs;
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
    s.postLoginEnabled = (o['postLoginEnabled'] as boolean) ?? false;
    s.postLoginCommand = (o['postLoginCommand'] as string) ?? '';
    s.postLoginDelayMs = (o['postLoginDelayMs'] as number) ?? 1000;
    s.portPath = (o['portPath'] as string) ?? '';
    s.baudRate = (o['baudRate'] as number) ?? 115200;
    s.dataBits = (o['dataBits'] as number) ?? 8;
    s.stopBits = (o['stopBits'] as number) ?? 1;
    s.parity = (o['parity'] as string) ?? 'none';
    s.flowControl = (o['flowControl'] as string) ?? 'none';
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
