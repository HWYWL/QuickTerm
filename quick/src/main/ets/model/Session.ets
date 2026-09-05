// 会话数据模型 —— 对应 meatshell src/config/struct/session.rs 的 Session（Phase 1 字段子集）
// Rust 层暂只支持密码认证，私钥字段先持久化，Phase 4 接入
import { util } from '@kit.ArkTS';

// 端口转发规则（对应 meatshell tunnel 配置；Rust 侧后续接入）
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
  name: string = '';
  host: string = '';
  port: string = '22';
  user: string = 'root';
  auth: string = 'password'; // 'password' | 'key'
  password: string = '';
  keyPath: string = '';
  keyPassphrase: string = '';
  group: string = '';        // 分组名，'' = 未分组
  note: string = '';
  lastUsed: string = 'never';
  // 在线状态（会话列表红绿点）：-1 未知/探测中，0 离线（红），1 在线（绿）。
  // 运行时由 TCP 探测填充，并持久化缓存以便下次启动立即显示。
  online: number = -1;

  // ── 高级设置（字符集 / 代理 / 跳板机 / shell 集成 / 隧道）──────────────
  // 先 UI + 持久化，连接时 Rust 侧后续逐项接入
  charset: string = 'UTF-8';              // 终端字符集：UTF-8 | GB2312 | GBK
  proxyType: string = '';                 // '' 无 | 'socks5' | 'http'
  proxyAddr: string = '';                 // 代理地址 host:port（对齐原版 draft-proxy-hostport）
  jumpSessionId: string = '';             // 跳板机：另一会话 id，'' = 直接连接
  disableShellIntegration: boolean = false;
  tunnels: TunnelRule[] = [];

  static newId(): string {
    return util.generateRandomUUID(true);
  }

  // 深拷贝（新 id），用于"复制会话"
  copy(): Session {
    const s = new Session();
    s.id = Session.newId();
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
    s.lastUsed = this.lastUsed;
    s.charset = this.charset;
    s.proxyType = this.proxyType;
    s.proxyAddr = this.proxyAddr;
    s.jumpSessionId = this.jumpSessionId;
    s.disableShellIntegration = this.disableShellIntegration;
    s.tunnels = this.tunnels.map((t: TunnelRule): TunnelRule => {
      return { kind: t.kind, name: t.name, localHost: t.localHost,
        listenPort: t.listenPort, targetHost: t.targetHost, targetPort: t.targetPort };
    });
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
    s.host = (o['host'] as string) ?? '';
    s.port = ((o['port'] as string) ?? '') === '' ? '22' : (o['port'] as string);
    s.user = (o['user'] as string) ?? 'root';
    s.auth = (o['auth'] as string) ?? 'password';
    s.password = (o['password'] as string) ?? '';
    s.keyPath = (o['keyPath'] as string) ?? '';
    s.keyPassphrase = (o['keyPassphrase'] as string) ?? '';
    s.group = (o['group'] as string) ?? '';
    s.note = (o['note'] as string) ?? '';
    s.lastUsed = (o['lastUsed'] as string) ?? 'never';
    // 恢复上次探测的在线状态（-1 未知 / 0 离线 / 1 在线），首次打开即可标红
    s.online = (o['online'] as number) ?? -1;
    s.charset = (o['charset'] as string) ?? 'UTF-8';
    s.proxyType = (o['proxyType'] as string) ?? '';
    s.proxyAddr = (o['proxyAddr'] as string) ?? '';
    s.jumpSessionId = (o['jumpSessionId'] as string) ?? '';
    s.disableShellIntegration = (o['disableShellIntegration'] as boolean) ?? false;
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
