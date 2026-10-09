// 会话新建/编辑弹窗（SSH + 分组 + 备注 + 认证）
// Serial/Telnet/代理/隧道/跳板机在后续 Phase 接入 Rust 后补齐
// 测试连接通过 onTest 返回 Promise<string>（结果文案），由 Index 驱动真实 SSH 连接
import { Session, TunnelRule, ENV_PROD, ENV_STAGE, ENV_TEST, envColor } from '../model/Session';
import { fileIo as fs, picker } from '@kit.CoreFileKit';
import { common } from '@kit.AbilityKit';
import { util } from '@kit.ArkTS';
import { hilog } from '@kit.PerformanceAnalysisKit';
import testNapi from 'libquick.so';
import { T_BG_PANEL, T_BORDER_SUBTLE, T_BORDER_STRONG,
  T_TEXT_PRIMARY, T_TEXT_SECONDARY, T_TEXT_MUTED, T_ACCENT, T_DANGER,
  FONT_XS, FONT_S, RAD_XS, BTN_TYPE, SP_XS, SP_S, SP_L, SP_M } from '../model/Theme';
import { T_INPUT_BG } from '../model/Theme';
import { KeyManagerDialog, SshTarget } from './KeyManagerDialog';
import { DialogShell } from './DialogShell';
import { INPUT_EDGE } from './InputEdge';
import { UsbSerialPortInfo, BtDeviceInfo, BtDeviceScanResult, SERIAL_TRANSPORT_LOCAL,
  SERIAL_TRANSPORT_USB, SERIAL_TRANSPORT_BT, isExternalSerialTransport, listUsbSerialPorts,
  listPairedBtDevices, ensureBtPermission, serialTransportLabel } from '../model/serial/SerialLink';

@Component
export struct SessionDialogView {
  editing: Session | null = null; // null = 新建
  groups: string[] = [];
  sessions: Session[] = []; // 跳板机候选（排除当前编辑会话）
  // 已连接的会话，交给密钥管理的「装到服务器」当安装目标（本组件不持有连接态，由 Index 传入）
  connectedTargets: SshTarget[] = [];
  onSubmit: (s: Session) => void = (_s: Session) => {};
  onTest: (s: Session) => Promise<string> = (_s: Session): Promise<string> => Promise.resolve('');
  onCancel: () => void = () => {};
  @State showKeyManager: boolean = false;

  @State proto: string = 'ssh'; // 'ssh' | 'telnet' | 'serial' | 'rdp' | 'vnc'
  @State name: string = '';
  @State group: string = '';
  @State note: string = '';
  @State envTag: string = ''; // 环境标记：'' 未标记 | prod 生产 | stage 预发 | test 测试
  @State host: string = '';
  @State port: string = '22';
  @State user: string = 'root';
  @State auth: string = 'password';
  @State password: string = '';
  @State keyPath: string = '';
  @State keyPassphrase: string = '';
  @State hostMissing: boolean = false;
  @State testStatus: string = '';
  @State groupsOpen: boolean = false;
  // 高级区（默认折叠）
  @State advancedOpen: boolean = false;
  @State charset: string = 'UTF-8';
  @State proxyType: string = '';
  @State proxyAddr: string = '';
  @State jumpSessionId: string = '';
  @State disableShellIntegration: boolean = false;
  @State sshReconnect: boolean = true;          // 断线自动重连
  @State sshReconnectMaxAttempts: string = '5'; // 最大连续重连次数
  @State sshTmuxAttach: boolean = false;        // 连接后自动附着 tmux
  @State sshTmuxSession: string = '';           // tmux 会话名，'' = 使用会话名称
  @State sshAgentForward: boolean = false;      // 转发本机保存的密钥到远端（agent 转发）
  @State postLoginEnabled: boolean = false;     // 登录后自动执行命令
  @State postLoginCommand: string = '';         // 待执行命令
  @State postLoginDelayMs: string = '1000';     // 延迟（毫秒）
  // ── Redis 直连（proto === 'redis'）──
  // 地址端口复用 host / port，认证复用 user / password（6+ 的 ACL 走两参 AUTH），
  // 这里只剩「单机还是集群」一项
  @State redisMode: string = 'standalone';      // 'standalone' 单机 | 'cluster' 集群
  // 跳板机（'' = 直连）：Redis 侧不做 SSH，靠这台 SSH 会话上的本地转发（-L）到达实例
  @State redisJumpSessionId: string = '';
  @State redisJumpOpen: boolean = false;
  @State tunnels: TunnelRule[] = [];
  @State charsetOpen: boolean = false;
  @State jumpOpen: boolean = false;
  // ── 串口参数（proto === 'serial'）──
  @State portPath: string = '';
  @State baudRate: string = '115200';
  @State dataBits: string = '8';
  @State stopBits: string = '1';
  @State parity: string = 'none';
  @State flowControl: string = 'none';
  @State serialPorts: string[] = [];
  @State portOpen: boolean = false;
  @State parityOpen: boolean = false;
  @State flowOpen: boolean = false;
  // 传输方式：本机设备 / USB 串口 / 蓝牙串口（后两者由 ArkTS 侧持有物理链路）
  @State serialTransport: string = SERIAL_TRANSPORT_LOCAL;
  @State serialDeviceId: string = '';
  @State serialDeviceName: string = '';
  @State usbPorts: UsbSerialPortInfo[] = [];
  @State btDevices: BtDeviceInfo[] = [];
  @State btListError: string = ''; // 蓝牙枚举失败原因（权限 / 蓝牙开关），空串表示无错误
  // ── RDP 参数（proto === 'rdp'）──
  @State domain: string = '';
  // 分辨率已移除手动设置：RDP 始终跟随屏幕/窗口自适应（满屏无黑边）
  @State rdpColorDepth: string = '32';
  @State showDisplaySettings: boolean = false;
  // ── VNC 参数（proto === 'vnc'）──
  @State vncTls: boolean = false;               // 启用 TLS 传输加密
  @State vncSecurityPolicy: string = 'trusted_network'; // secure_only | trusted_network | allow_plaintext
  @State vncViewOnly: boolean = false;          // 只读模式：本机输入不下发
  @State vncClipboardEnabled: boolean = true;   // 剪贴板同步
  @State vncPreferredEncoding: string = 'auto'; // 首选编码
  @State vncColorDepth: string = 'auto';        // 色深偏好
  @State vncFrameRateLimit: string = '30';      // 帧率上限，0 = 不限
  @State vncCertFingerprint: string = '';       // 已固定的服务器证书指纹（SHA-256）
  @State showVncSettings: boolean = false;
  isEditing: boolean = false;
  // 弹窗面板底色 + 不透明度（跟随壁纸主色与「弹窗透明度」设置，由 Index 的 syncWallpaperTint 写入 AppStorage）
  @StorageProp('dialogPanel') dialogPanel: string = T_BG_PANEL;
  @StorageProp('dialogOpacity') dialogOpacity: number = 100;

  aboutToAppear(): void {
    this.isEditing = this.editing !== null;
    const s = this.editing;
    if (s) {
      this.proto = s.proto || 'ssh';
      this.name = s.name;
      this.group = s.group;
      this.note = s.note;
      this.envTag = s.envTag;
      this.host = s.host;
      this.port = s.port;
      this.user = s.user;
      // RDP 会话默认用户名兜底：历史会话可能存的是 root，统一为 Administrator
      if (this.proto === 'rdp' && (this.user.trim() === '' || this.user === 'root')) {
        this.user = 'Administrator';
      }
      this.auth = s.auth;
      // 编辑时密码留空表示保持原密码（照搬桌面版占位符语义）
      this.password = '';
      this.keyPath = s.keyPath;
      this.keyPassphrase = '';
      this.charset = s.charset;
      this.proxyType = s.proxyType;
      this.proxyAddr = s.proxyAddr;
      this.jumpSessionId = s.jumpSessionId;
      this.disableShellIntegration = s.disableShellIntegration;
      this.sshReconnect = s.sshReconnect;
      this.sshReconnectMaxAttempts = s.sshReconnectMaxAttempts > 0 ? String(s.sshReconnectMaxAttempts) : '5';
      this.sshTmuxAttach = s.sshTmuxAttach;
      this.sshTmuxSession = s.sshTmuxSession;
      this.sshAgentForward = s.sshAgentForward;
      this.postLoginEnabled = s.postLoginEnabled;
      this.postLoginCommand = s.postLoginCommand;
      this.postLoginDelayMs = s.postLoginDelayMs > 0 ? String(s.postLoginDelayMs) : '1000';
      this.redisMode = s.redisMode === 'cluster' ? 'cluster' : 'standalone';
      this.redisJumpSessionId = s.redisJumpSessionId;
      this.tunnels = s.tunnels.map((t: TunnelRule): TunnelRule => {
        return { kind: t.kind, name: t.name, localHost: t.localHost,
          listenPort: t.listenPort, targetHost: t.targetHost, targetPort: t.targetPort };
      });
      this.portPath = s.portPath;
      this.baudRate = s.baudRate > 0 ? String(s.baudRate) : '115200';
      this.dataBits = s.dataBits > 0 ? String(s.dataBits) : '8';
      this.stopBits = s.stopBits > 0 ? String(s.stopBits) : '1';
      this.parity = s.parity.length > 0 ? s.parity : 'none';
      this.flowControl = s.flowControl.length > 0 ? s.flowControl : 'none';
      this.serialTransport = s.serialTransport.length > 0 ? s.serialTransport : SERIAL_TRANSPORT_LOCAL;
      this.serialDeviceId = s.serialDeviceId;
      this.serialDeviceName = s.serialDeviceName;
      if (isExternalSerialTransport(this.serialTransport)) {
        this.refreshSerialDevices();
      }
      this.domain = s.domain;
      this.rdpColorDepth = s.rdpColorDepth > 0 ? String(s.rdpColorDepth) : '32';
      this.vncTls = s.vncTls;
      this.vncSecurityPolicy = s.vncSecurityPolicy.length > 0 ? s.vncSecurityPolicy : 'trusted_network';
      this.vncViewOnly = s.vncViewOnly;
      this.vncClipboardEnabled = s.vncClipboardEnabled;
      this.vncPreferredEncoding = s.vncPreferredEncoding.length > 0 ? s.vncPreferredEncoding : 'auto';
      this.vncColorDepth = s.vncColorDepth.length > 0 ? s.vncColorDepth : 'auto';
      this.vncFrameRateLimit = s.vncFrameRateLimit >= 0 ? String(s.vncFrameRateLimit) : '30';
      this.vncCertFingerprint = s.vncCertFingerprint;
      hilog.info(0x0000, 'QTVncDlg',
        'aboutToAppear load id=%{public}s tls=%{public}s viewOnly=%{public}s clip=%{public}s enc=%{public}s depth=%{public}s fps=%{public}s pol=%{public}s',
        s.id, String(this.vncTls), String(this.vncViewOnly), String(this.vncClipboardEnabled),
        this.vncPreferredEncoding, this.vncColorDepth, this.vncFrameRateLimit, this.vncSecurityPolicy);
    }
    this.loadSerialPorts();
  }

  // 枚举本机串口设备（quickListSerialPorts 返回 JSON 数组字符串）
  loadSerialPorts(): void {
    try {
      const raw = testNapi.quickListSerialPorts();
      const arr = JSON.parse(raw) as string[];
      this.serialPorts = Array.isArray(arr) ? arr : [];
    } catch (_e) {
      this.serialPorts = [];
    }
  }

  // 切换传输方式：本机设备由 Rust 侧打开 /dev 节点，USB 与蓝牙由 ArkTS 侧持有链路
  selectTransport(t: string): void {
    if (this.serialTransport === t) {
      return;
    }
    this.serialTransport = t;
    this.portOpen = false;
    this.serialDeviceId = '';
    this.serialDeviceName = '';
    this.btListError = '';
    if (isExternalSerialTransport(t)) {
      this.refreshSerialDevices();
    }
  }

  // 按当前传输方式刷新设备列表
  refreshSerialDevices(): void {
    if (this.serialTransport === SERIAL_TRANSPORT_USB) {
      this.usbPorts = listUsbSerialPorts();
      if (this.serialDeviceId === '' && this.usbPorts.length > 0) {
        this.serialDeviceId = String(this.usbPorts[0].portId);
        this.serialDeviceName = this.usbPorts[0].deviceName;
      }
    } else if (this.serialTransport === SERIAL_TRANSPORT_BT) {
      this.loadBtDevices();
    }
  }

  // 蓝牙枚举前置动作：ACCESS_BLUETOOTH 是 user_grant 权限，未授权时 getPairedDevices
  // 会直接抛错（枚举不到任何设备），所以必须先申请授权、拿到之后再枚举
  loadBtDevices(): void {
    let ctx: common.UIAbilityContext | null = null;
    try {
      ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    } catch (_e) {
      ctx = null;
    }
    if (ctx === null) {
      this.btDevices = [];
      this.btListError = '无法获取应用上下文，蓝牙设备枚举失败。';
      return;
    }
    ensureBtPermission(ctx).then((ok: boolean): void => {
      if (!ok) {
        this.btDevices = [];
        this.btListError = '未授权蓝牙权限，请在系统弹窗中允许后重试。';
        return;
      }
      const scan: BtDeviceScanResult = listPairedBtDevices();
      this.btDevices = scan.devices;
      this.btListError = scan.error;
      if (this.serialDeviceId === '' && this.btDevices.length > 0) {
        this.serialDeviceId = this.btDevices[0].deviceId;
        this.serialDeviceName = this.btDevices[0].name;
      }
    }).catch((e: Error): void => {
      this.btDevices = [];
      this.btListError = `申请蓝牙权限失败：${e.message}`;
      hilog.warn(0x0000, 'QTSerialDlg', 'ensureBtPermission failed: %{public}s', e.message);
    });
  }

  // 当前传输方式下是否还没选好目标
  serialTargetMissing(): boolean {
    if (this.serialTransport === SERIAL_TRANSPORT_LOCAL) {
      return this.portPath.trim() === '';
    }
    return this.serialDeviceId === '';
  }

  // 当前目标的展示文案
  serialTargetLabel(): string {
    if (this.serialTransport === SERIAL_TRANSPORT_LOCAL) {
      return this.portPath === '' ? '选择串口设备' : this.portPath;
    }
    return this.serialDeviceName === '' ? '选择设备' : this.serialDeviceName;
  }

  parityLabel(p: string): string {
    if (p === 'odd') {
      return '奇校验 (Odd)';
    }
    if (p === 'even') {
      return '偶校验 (Even)';
    }
    if (p === 'mark') {
      return '标记 (Mark)';
    }
    if (p === 'space') {
      return '空格 (Space)';
    }
    return '无 (None)';
  }

  flowLabel(f: string): string {
    if (f === 'hardware') {
      return '硬件流控 (RTS/CTS)';
    }
    if (f === 'software') {
      return '软件流控 (XON/XOFF)';
    }
    return '无 (None)';
  }

  buildSession(): Session {
    const s = new Session();
    s.id = this.isEditing && this.editing ? this.editing.id : Session.newId();
    s.proto = this.proto;
    s.name = this.name.trim();
    if (s.name === '') {
      s.name = this.user + '@' + this.host;
    }
    s.host = this.host.trim();
    s.port = this.port.trim() === '' ? '22' : this.port.trim();
    s.user = this.user.trim();
    s.auth = this.auth;
    // 编辑时密码/口令留空 → 保持原值
    if (this.isEditing && this.editing) {
      s.password = this.password === '' ? this.editing.password : this.password;
      s.keyPassphrase = this.keyPassphrase === '' ? this.editing.keyPassphrase : this.keyPassphrase;
    } else {
      s.password = this.password;
      s.keyPassphrase = this.keyPassphrase;
    }
    s.keyPath = this.keyPath.trim();
    s.group = this.group.trim();
    s.note = this.note;
    s.envTag = this.envTag;
    s.lastUsed = this.isEditing && this.editing ? this.editing.lastUsed : 'never';
    s.charset = this.charset;
    s.proxyType = this.proxyType;
    s.proxyAddr = this.proxyAddr.trim();
    s.jumpSessionId = this.jumpSessionId;
    s.disableShellIntegration = this.disableShellIntegration;
    s.sshReconnect = this.sshReconnect;
    const maxAttempts = parseInt(this.sshReconnectMaxAttempts);
    s.sshReconnectMaxAttempts = isNaN(maxAttempts) ? 5 : Math.max(1, Math.min(50, maxAttempts));
    s.sshTmuxAttach = this.sshTmuxAttach;
    s.sshTmuxSession = this.sshTmuxSession.trim();
    s.sshAgentForward = this.sshAgentForward;
    s.postLoginEnabled = this.postLoginEnabled;
    s.postLoginCommand = this.postLoginCommand;
    const postDelay = parseInt(this.postLoginDelayMs);
    s.postLoginDelayMs = isNaN(postDelay) ? 1000 : Math.max(0, Math.min(60000, postDelay));
    s.redisMode = this.redisMode === 'cluster' ? 'cluster' : 'standalone';
    s.redisJumpSessionId = this.redisJumpSessionId;
    s.tunnels = this.tunnels;
    s.portPath = this.portPath.trim();
    s.baudRate = parseInt(this.baudRate) || 115200;
    s.dataBits = parseInt(this.dataBits) || 8;
    s.stopBits = parseInt(this.stopBits) || 1;
    s.parity = this.parity;
    s.flowControl = this.flowControl;
    s.serialTransport = this.serialTransport;
    s.serialDeviceId = this.serialDeviceId;
    s.serialDeviceName = this.serialDeviceName;
    s.domain = this.domain.trim();
    // 分辨率不再提供手动设置：固定为 0 = 跟随屏幕/窗口满屏自适应（无黑边）
    s.rdpWidth = 0;
    s.rdpHeight = 0;
    s.rdpColorDepth = parseInt(this.rdpColorDepth) || 32;
    // ── VNC 参数 ──
    s.vncTls = this.vncTls;
    s.vncSecurityPolicy = this.vncSecurityPolicy;
    s.vncViewOnly = this.vncViewOnly;
    s.vncClipboardEnabled = this.vncClipboardEnabled;
    s.vncPreferredEncoding = this.vncPreferredEncoding;
    s.vncColorDepth = this.vncColorDepth;
    const fr = parseInt(this.vncFrameRateLimit);
    s.vncFrameRateLimit = isNaN(fr) ? 30 : Math.max(0, fr);
    s.vncCertFingerprint = this.vncCertFingerprint.trim();
    hilog.info(0x0000, 'QTVncDlg',
      'buildSession id=%{public}s tls=%{public}s viewOnly=%{public}s clip=%{public}s enc=%{public}s depth=%{public}s fps=%{public}d pol=%{public}s',
      s.id, String(s.vncTls), String(s.vncViewOnly), String(s.vncClipboardEnabled),
      s.vncPreferredEncoding, s.vncColorDepth, s.vncFrameRateLimit, s.vncSecurityPolicy);
    return s;
  }

  // VNC 连接选项摘要（安全策略 / TLS / 编码 / 色深 / 帧率）
  private vncSettingsSummary(): string {
    const sec = this.vncPolicyLabel(this.vncSecurityPolicy);
    const tls = this.vncTls ? 'TLS 开' : 'TLS 关';
    const enc = this.vncPreferredEncoding === 'auto' ? '自动编码' : this.vncPreferredEncoding.toUpperCase();
    const fps = this.vncFrameRateLimit === '0' ? '不限帧率' : this.vncFrameRateLimit + ' fps';
    return sec + ' · ' + tls + ' · ' + enc + ' · ' + fps;
  }

  // 安全策略显示名
  private vncPolicyLabel(p: string): string {
    if (p === 'secure_only') {
      return '强制 TLS';
    }
    if (p === 'allow_plaintext') {
      return '允许明文';
    }
    return '可信网络';
  }

  // 安全策略说明文案
  private vncSecurityPolicyHint(): string {
    if (this.vncSecurityPolicy === 'secure_only') {
      return '仅允许加密连接：普通 VNC 服务器（5900 明文）会直接失败，需服务器本身支持 TLS。';
    }
    if (this.vncSecurityPolicy === 'allow_plaintext') {
      return '始终允许明文，仅在完全可信的网络中使用。';
    }
    return '可信网络下允许明文（推荐）：服务器支持 TLS 时优先加密，否则回退明文。';
  }

  // RDP 显示摘要（分辨率恒为跟随屏幕，仅展示色深）
  private rdpResSummary(): string {
    return '跟随屏幕 · ' + this.rdpColorDepth + ' 位色深';
  }

  switchProto(p: string): void {
    this.proto = p;
    // 用户名默认值随协议切换（仅替换未修改的默认值：SSH/Telnet=root，RDP=Administrator）
    if (p === 'rdp') {
      if (this.user === 'root' || this.user.trim() === '') {
        this.user = 'Administrator';
      }
    } else if (p === 'ssh' || p === 'telnet') {
      // 从 Redis 切回来时用户名可能是空的（下面那段会抹掉 root），一并兜住
      if (this.user === 'Administrator' || this.user.trim() === '') {
        this.user = 'root';
      }
    } else if (p === 'redis') {
      // Redis 的「用户名」是 ACL 用户，默认不存在 —— 而 Session.user 默认是 'root'，
      // 不抹掉就会对老版本实例（只认单参 AUTH）发出 AUTH root <口令> 而直接认证失败。
      // 用户真要用 root 这个名字当 ACL 用户，重新填一次即可（不会被再次抹掉）。
      if (this.user === 'root' || this.user === 'Administrator') {
        this.user = '';
      }
    }
    if (p === 'ssh') {
      this.port = '22';
    } else if (p === 'redis') {
      this.port = '6379';
    } else if (p === 'telnet') {
      this.port = '23';
    } else if (p === 'rdp') {
      this.port = '3389';
    } else if (p === 'vnc') {
      this.port = '5900';
    } else if (p === 'serial') {
      this.port = '';
      if (this.serialTransport === SERIAL_TRANSPORT_LOCAL) {
        // 自动识别本机串口：有设备则默认选中第一个，否则留空由用户下拉/手动输入
        if (this.portPath.trim() === '' && this.serialPorts.length > 0) {
          this.portPath = this.serialPorts[0];
        }
      } else {
        // USB / 蓝牙：枚举当前可用的物理设备
        this.refreshSerialDevices();
      }
    } else {
      this.port = '';
    }
  }

  // 连接方式切换标签（SSH / Telnet / 串口 / RDP / VNC）
  @Builder
  protoTabs() {
    Row({ space: SP_S }) {
      Text('SSH')
        .fontSize(FONT_XS)
        .fontColor(this.proto === 'ssh' ? Color.White : T_TEXT_PRIMARY)
        .textAlign(TextAlign.Center)
        .layoutWeight(1)
        .height(30)
        .borderRadius(RAD_XS)
        .backgroundColor(this.proto === 'ssh' ? T_ACCENT : Color.Transparent)
        .border({ width: 1, color: this.proto === 'ssh' ? T_ACCENT : T_BORDER_SUBTLE })
        .onClick((): void => {
          this.switchProto('ssh');
        })
      Text('Redis')
        .fontSize(FONT_XS)
        .fontColor(this.proto === 'redis' ? Color.White : T_TEXT_PRIMARY)
        .textAlign(TextAlign.Center)
        .layoutWeight(1)
        .height(30)
        .borderRadius(RAD_XS)
        .backgroundColor(this.proto === 'redis' ? T_ACCENT : Color.Transparent)
        .border({ width: 1, color: this.proto === 'redis' ? T_ACCENT : T_BORDER_SUBTLE })
        .onClick((): void => {
          this.switchProto('redis');
        })
      Text('Telnet')
        .fontSize(FONT_XS)
        .fontColor(this.proto === 'telnet' ? Color.White : T_TEXT_PRIMARY)
        .textAlign(TextAlign.Center)
        .layoutWeight(1)
        .height(30)
        .borderRadius(RAD_XS)
        .backgroundColor(this.proto === 'telnet' ? T_ACCENT : Color.Transparent)
        .border({ width: 1, color: this.proto === 'telnet' ? T_ACCENT : T_BORDER_SUBTLE })
        .onClick((): void => {
          this.switchProto('telnet');
        })
      Text('串口')
        .fontSize(FONT_XS)
        .fontColor(this.proto === 'serial' ? Color.White : T_TEXT_PRIMARY)
        .textAlign(TextAlign.Center)
        .layoutWeight(1)
        .height(30)
        .borderRadius(RAD_XS)
        .backgroundColor(this.proto === 'serial' ? T_ACCENT : Color.Transparent)
        .border({ width: 1, color: this.proto === 'serial' ? T_ACCENT : T_BORDER_SUBTLE })
        .onClick((): void => {
          this.switchProto('serial');
        })
      Text('RDP')
        .fontSize(FONT_XS)
        .fontColor(this.proto === 'rdp' ? Color.White : T_TEXT_PRIMARY)
        .textAlign(TextAlign.Center)
        .layoutWeight(1)
        .height(30)
        .borderRadius(RAD_XS)
        .backgroundColor(this.proto === 'rdp' ? T_ACCENT : Color.Transparent)
        .border({ width: 1, color: this.proto === 'rdp' ? T_ACCENT : T_BORDER_SUBTLE })
        .onClick((): void => {
          this.switchProto('rdp');
        })
      Text('VNC')
        .fontSize(FONT_XS)
        .fontColor(this.proto === 'vnc' ? Color.White : T_TEXT_PRIMARY)
        .textAlign(TextAlign.Center)
        .layoutWeight(1)
        .height(30)
        .borderRadius(RAD_XS)
        .backgroundColor(this.proto === 'vnc' ? T_ACCENT : Color.Transparent)
        .border({ width: 1, color: this.proto === 'vnc' ? T_ACCENT : T_BORDER_SUBTLE })
        .onClick((): void => {
          this.switchProto('vnc');
        })
    }
    .width('100%')
  }

  doSubmit(): void {
    if (this.proto === 'serial') {
      if (this.serialTargetMissing()) {
        this.hostMissing = true;
        return;
      }
    } else if (this.host.trim() === '') {
      this.hostMissing = true;
      return;
    }
    this.onSubmit(this.buildSession());
  }

  doTest(): void {
    if (this.proto === 'serial') {
      if (this.serialTargetMissing()) {
        this.hostMissing = true;
        return;
      }
    } else if (this.host.trim() === '') {
      this.hostMissing = true;
      return;
    }
    this.hostMissing = false;
    this.testStatus = '测试中...';
    this.onTest(this.buildSession()).then((msg: string): void => {
      this.testStatus = msg;
    }).catch((_e: Object): void => {
      this.testStatus = '测试失败';
    });
  }

  @Builder
  labeledInput(label: string, placeholder: string, value: string, onChange: (v: string) => void,
    isPassword: boolean) {
    Column() {
      Text(label)
        .fontSize(FONT_XS)
        .fontColor(T_TEXT_SECONDARY)
        .width('100%')
      TextInput({ text: value, placeholder: placeholder })
        .width('100%')
        .height(34)
        .margin({ top: SP_XS })
        .borderRadius(RAD_XS)
        .backgroundColor(T_INPUT_BG)
        .attributeModifier(INPUT_EDGE)
        .fontColor(T_TEXT_PRIMARY)
        .placeholderColor(T_TEXT_MUTED)
        .type(isPassword ? InputType.Password : InputType.Normal)
        .onChange(onChange)
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  // 分组输入：可输入新分组，也可点 ▾ 选择已有分组（对应 GroupCombo）
  @Builder
  groupCombo() {
    Column() {
      Text('分组（可选）')
        .fontSize(FONT_XS)
        .fontColor(T_TEXT_SECONDARY)
        .width('100%')
      Row() {
        TextInput({ text: this.group, placeholder: '例如：生产环境 / 数据库' })
          .layoutWeight(1)
          .height(34)
          .backgroundColor(Color.Transparent)
          .fontColor(T_TEXT_PRIMARY)
          .placeholderColor(T_TEXT_MUTED)
          .padding(0)
          .onChange((v: string): void => {
            this.group = v;
          })
        SymbolGlyph($r('sys.symbol.chevron_down'))
          .fontSize(FONT_XS)
          .fontColor([this.groups.length > 0 ? T_TEXT_SECONDARY : T_BORDER_STRONG])
          .width(30)
          .height(30)
          .onClick((): void => {
            if (this.groups.length > 0) {
              this.groupsOpen = !this.groupsOpen;
            }
          })
      }
      .width('100%')
      .height(34)
      .margin({ top: SP_XS })
      .borderRadius(RAD_XS)
      .border({ width: 1, color: T_BORDER_STRONG })
      .backgroundColor(Color.Transparent)
      .padding({ left: SP_M, right: SP_XS })

      if (this.groupsOpen) {
        Column() {
          ForEach(this.groups, (g: string) => {
            Text(g)
              .fontSize(FONT_S)
              .fontColor(T_TEXT_PRIMARY)
              .width('100%')
              .height(32)
              .padding({ left: SP_M })
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .onClick((): void => {
                this.group = g;
                this.groupsOpen = false;
              })
          }, (g: string): string => 'grp#' + g)
        }
        .width('100%')
        .backgroundColor(T_BG_PANEL)
        .borderRadius(RAD_XS)
        .border({ width: 1, color: T_BORDER_SUBTLE })
        .margin({ top: 2 })
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  // 环境标记：连上后终端/标签/大盘按标记上色（生产=红），危险命令前多一道心理刹车
  @Builder
  envPicker() {
    Column() {
      Text('环境标记（可选）')
        .fontSize(FONT_XS)
        .fontColor(T_TEXT_SECONDARY)
        .width('100%')
      Row({ space: SP_S }) {
        this.envChip('', '无')
        this.envChip(ENV_PROD, '生产')
        this.envChip(ENV_STAGE, '预发')
        this.envChip(ENV_TEST, '测试')
      }
      .width('100%')
      .margin({ top: SP_XS })
      Text('生产环境连接后会显示红色边框与 PROD 标识，并在监控大盘上标出')
        .fontSize(FONT_XS)
        .fontColor(T_TEXT_MUTED)
        .width('100%')
        .margin({ top: SP_XS })
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  envChip(tag: string, label: string) {
    Text(label)
      .fontSize(FONT_XS)
      .fontColor(this.envTag === tag ? (tag === '' ? T_TEXT_PRIMARY : '#000000') : T_TEXT_SECONDARY)
      .backgroundColor(this.envTag === tag ? (tag === '' ? '#44FFFFFF' : envColor(tag)) : '#22FFFFFF')
      .borderRadius(RAD_XS)
      .border({
        width: 1,
        color: this.envTag === tag ? (tag === '' ? T_TEXT_MUTED : envColor(tag)) : T_BORDER_SUBTLE
      })
      .padding({ left: SP_M, right: SP_M, top: 5, bottom: 5 })
      .onClick((): void => {
        this.envTag = tag;
      })
  }

  // 私钥文件选择：从系统文件选择器选私钥，加密后存入应用沙箱（.enc 后缀），
  // 明文私钥不落盘（连接时解密为内存内容经 keyData 传给 Rust）
  async browseKeyFile(): Promise<void> {
    let srcUri = '';
    try {
      const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const pk = new picker.DocumentViewPicker(ctx);
      const opts = new picker.DocumentSelectOptions();
      const uris = await pk.select(opts);
      if (uris.length === 0) {
        return; // 用户取消
      }
      srcUri = uris[0];
      const src = fs.openSync(srcUri, fs.OpenMode.READ_ONLY);
      const stat = fs.statSync(src.fd);
      const buf = new ArrayBuffer(stat.size);
      fs.readSync(src.fd, buf);
      fs.closeSync(src.fd);
      const plain = util.TextDecoder.create('utf-8').decodeToString(new Uint8Array(buf));
      const cipher = testNapi.credentialEncrypt(plain);
      if (!cipher) {
        return; // 加密失败（凭据密钥未就绪），静默返回，保留手输路径能力
      }
      const keyDir = ctx.filesDir + '/keys';
      if (!fs.accessSync(keyDir)) {
        fs.mkdirSync(keyDir, true);
      }
      const destPath = keyDir + '/id_key_' + Date.now() + '.enc';
      const dst = fs.openSync(destPath, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
      fs.writeSync(dst.fd, cipher);
      fs.closeSync(dst.fd);
      this.keyPath = destPath;
    } catch (e) {
      // 选择失败静默返回，保留手输路径能力
    }
  }

  // ── 高级折叠区（字符集 / 代理 / 跳板机 / shell 集成 / 端口转发，默认折叠）──
  jumpCandidates(): Session[] {
    // 跳板机只能是 SSH 会话：原生层靠它开 direct-tcpip 通道，其余协议无法做跳板；
    // 同时排除自身，避免把会话设成自己的跳板机（会成环）。
    return this.sessions.filter((s: Session): boolean =>
      (s.proto || 'ssh') === 'ssh'
        && !(this.isEditing && this.editing !== null && s.id === this.editing.id));
  }

  jumpLabel(): string {
    const found = this.sessions.find((s: Session): boolean => s.id === this.jumpSessionId);
    return found ? found.displayName() : '无（直接连接）';
  }

  addTunnel(): void {
    this.tunnels.push({ kind: 'L', name: '', localHost: '127.0.0.1',
      listenPort: '', targetHost: '', targetPort: '' });
    this.tunnels = this.tunnels.slice();
  }

  removeTunnel(i: number): void {
    this.tunnels.splice(i, 1);
    this.tunnels = this.tunnels.slice();
  }

  // ── Redis 直连的专属参数 ────────────────────────────────────────────────────
  // 地址与端口用上方那对通用输入（「主机」「端口」）—— 它本来就是「连到哪个地址」，
  // 与 SSH 同级复用同一组字段；这里只放 Redis 特有的三项。
  @Builder
  redisSection() {
    Column({ space: SP_S }) {
      // 单机 / 集群：集群下右栏会额外采一次 CLUSTER INFO（集群状态 / 节点数），
      // 且显示键数时会标注「本节点」——一个节点只掌握自己那部分键
      Row({ space: SP_S }) {
        Text('单机')
          .fontSize(FONT_XS)
          .fontColor(this.redisMode === 'standalone' ? Color.White : T_TEXT_PRIMARY)
          .textAlign(TextAlign.Center)
          .layoutWeight(1)
          .height(28)
          .borderRadius(RAD_XS)
          .backgroundColor(this.redisMode === 'standalone' ? T_ACCENT : Color.Transparent)
          .border({ width: 1, color: this.redisMode === 'standalone' ? T_ACCENT : T_BORDER_SUBTLE })
          .onClick((): void => {
            this.redisMode = 'standalone';
          })
        Text('集群')
          .fontSize(FONT_XS)
          .fontColor(this.redisMode === 'cluster' ? Color.White : T_TEXT_PRIMARY)
          .textAlign(TextAlign.Center)
          .layoutWeight(1)
          .height(28)
          .borderRadius(RAD_XS)
          .backgroundColor(this.redisMode === 'cluster' ? T_ACCENT : Color.Transparent)
          .border({ width: 1, color: this.redisMode === 'cluster' ? T_ACCENT : T_BORDER_SUBTLE })
          .onClick((): void => {
            this.redisMode = 'cluster';
          })
      }
      .width('100%')

      this.advNote('直连 RESP 协议，不需要远端安装 redis-cli。地址与端口填上面的「主机 / 端口」，'
        + '认证用「用户名 / 密码」：6+ 的 ACL 两者都填，6 之前只填密码，实例没开认证就都留空。'
        + '需要切库在控制台里敲 SELECT <库号>。')
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  // ── Redis 的跳板机 ────────────────────────────────────────────────────────
  // 只在「目标实例从本机不可达、但某台 SSH 主机可达」时需要。
  // 选一台**已保存的 SSH 会话**：连接时会在它上面开一条本地转发（-L），把 Redis 的
  // host:port 转到本机，Redis 客户端连 127.0.0.1 即可；断开/关标签时自动撤销转发。
  // 那台 SSH 会话自己若也配了跳板机，链路会自然串联（proxy_jump 在 native 是递归的）。
  @Builder
  redisJumpSection() {
    Column({ space: SP_S }) {
      Text('跳板机（可选）')
        .fontSize(FONT_XS)
        .fontColor(T_TEXT_SECONDARY)
        .width('100%')
      Column() {
        Row() {
          Text(this.redisJumpLabel())
            .fontSize(FONT_S)
            .fontColor(T_TEXT_PRIMARY)
            .layoutWeight(1)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          SymbolGlyph($r('sys.symbol.chevron_down'))
            .fontSize(FONT_XS)
            .fontColor([T_TEXT_SECONDARY])
            .width(30)
            .height(30)
            .onClick((): void => {
              this.redisJumpOpen = !this.redisJumpOpen;
            })
        }
        .width('100%')
        .height(34)
        .borderRadius(RAD_XS)
        .border({ width: 1, color: T_BORDER_STRONG })
        .backgroundColor('#33FFFFFF')
        .padding({ left: SP_M, right: SP_XS })
        if (this.redisJumpOpen) {
          Column() {
            Text('无（直接连接）')
              .fontSize(FONT_XS)
              .fontColor(this.redisJumpSessionId === '' ? T_ACCENT : T_TEXT_PRIMARY)
              .width('100%')
              .height(32)
              .maxLines(1)
              .onClick((): void => {
                this.redisJumpSessionId = '';
                this.redisJumpOpen = false;
              })
            // 候选与高级设置里那个跳板机同源：只列 SSH 会话，并排除正在编辑的自己
            ForEach(this.jumpCandidates(), (s: Session) => {
              Text(s.displayName())
                .fontSize(FONT_XS)
                .fontColor(s.id === this.redisJumpSessionId ? T_ACCENT : T_TEXT_PRIMARY)
                .width('100%')
                .height(32)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .onClick((): void => {
                  this.redisJumpSessionId = s.id;
                  this.redisJumpOpen = false;
                })
            }, (s: Session): string => 'rj' + s.id)
          }
          .width('100%')
          .margin({ top: SP_XS })
        }
      }
      .width('100%')
      this.advNote('经跳板机时：先在选中的 SSH 会话上建一条本地转发（-L）再连实例，'
        + '断开或关标签时自动撤销。目标实例只要「那台 SSH 主机」能连到就行。')
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  redisJumpLabel(): string {
    const found = this.sessions.find((s: Session): boolean => s.id === this.redisJumpSessionId);
    return found ? found.displayName() : '无（直接连接）';
  }

  @Builder
  advLabel(label: string) {
    Text(label)
      .fontSize(FONT_XS)
      .fontColor(T_TEXT_SECONDARY)
      .width('100%')
  }

  @Builder
  advNote(note: string) {
    Text(note)
      .fontSize(FONT_XS)
      .fontColor(T_TEXT_MUTED)
      .width('100%')
  }

  @Builder
  advancedSection() {
    Column({ space: SP_M }) {
      // 折叠头
      Row() {
        Text('高级（字符集、代理、隧道）')
          .fontSize(FONT_S)
          .fontColor(T_TEXT_PRIMARY)
          .layoutWeight(1)
        SymbolGlyph(this.advancedOpen ? $r('sys.symbol.chevron_up') : $r('sys.symbol.chevron_down'))
          .fontSize(FONT_XS)
          .fontColor([T_TEXT_SECONDARY])
      }
      .width('100%')
      .height(34)
      .padding({ left: SP_M, right: SP_M })
      .backgroundColor(Color.Transparent)
      .borderRadius(RAD_XS)
      .border({ width: 1, color: T_BORDER_SUBTLE })
      .alignItems(VerticalAlign.Center)
      .onClick((): void => {
        this.advancedOpen = !this.advancedOpen;
      })

      if (this.advancedOpen) {
        // ── 终端字符集 ──
        Column() {
          this.advLabel('终端字符集')
          Column() {
            Row() {
              Text(this.charset)
                .fontSize(FONT_S)
                .fontColor(T_TEXT_PRIMARY)
                .layoutWeight(1)
              SymbolGlyph($r('sys.symbol.chevron_down'))
                .fontSize(FONT_XS)
                .fontColor([T_TEXT_SECONDARY])
                .width(30)
                .height(30)
                .onClick((): void => {
                  this.charsetOpen = !this.charsetOpen;
                })
            }
            .width('100%')
            .height(34)
            .borderRadius(RAD_XS)
            .border({ width: 1, color: T_BORDER_STRONG })
            .backgroundColor('#33FFFFFF')
            .padding({ left: SP_M, right: SP_XS })
            if (this.charsetOpen) {
              Column() {
                ForEach(['UTF-8', 'GB2312', 'GBK'], (cs: string) => {
                  Text(cs)
                    .fontSize(FONT_S)
                    .fontColor(T_TEXT_PRIMARY)
                    .width('100%')
                    .height(32)
                    .padding({ left: SP_M })
                    .onClick((): void => {
                      this.charset = cs;
                      this.charsetOpen = false;
                    })
                }, (cs: string): string => 'cs#' + cs)
              }
              .width('100%')
              .backgroundColor(T_BG_PANEL)
              .borderRadius(RAD_XS)
              .border({ width: 1, color: T_BORDER_SUBTLE })
              .margin({ top: 2 })
            }
          }
          .width('100%')
          .margin({ top: SP_XS })
          .alignItems(HorizontalAlign.Start)
          this.advNote('远端使用 GB2312 或 GBK 输出时请选择 GBK。')
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)

        // ── 代理 ──
        Column() {
          this.advLabel('代理（可选）')
          Row({ space: SP_S }) {
            Text('无')
              .fontSize(FONT_S)
              .fontColor(this.proxyType === '' ? Color.White : T_TEXT_PRIMARY)
              .textAlign(TextAlign.Center)
              .layoutWeight(1)
              .height(30)
              .borderRadius(RAD_XS)
              .backgroundColor(this.proxyType === '' ? T_ACCENT : Color.Transparent)
              .border({ width: 1, color: this.proxyType === '' ? T_ACCENT : T_BORDER_SUBTLE })
              .onClick((): void => {
                this.proxyType = '';
              })
            Text('SOCKS5')
              .fontSize(FONT_S)
              .fontColor(this.proxyType === 'socks5' ? Color.White : T_TEXT_PRIMARY)
              .textAlign(TextAlign.Center)
              .layoutWeight(1)
              .height(30)
              .borderRadius(RAD_XS)
              .backgroundColor(this.proxyType === 'socks5' ? T_ACCENT : Color.Transparent)
              .border({ width: 1, color: this.proxyType === 'socks5' ? T_ACCENT : T_BORDER_SUBTLE })
              .onClick((): void => {
                this.proxyType = 'socks5';
              })
            Text('HTTP')
              .fontSize(FONT_S)
              .fontColor(this.proxyType === 'http' ? Color.White : T_TEXT_PRIMARY)
              .textAlign(TextAlign.Center)
              .layoutWeight(1)
              .height(30)
              .borderRadius(RAD_XS)
              .backgroundColor(this.proxyType === 'http' ? T_ACCENT : Color.Transparent)
              .border({ width: 1, color: this.proxyType === 'http' ? T_ACCENT : T_BORDER_SUBTLE })
              .onClick((): void => {
                this.proxyType = 'http';
              })
          }
          .width('100%')
          .margin({ top: SP_XS })
          // 选 SOCKS5/HTTP 后显示代理地址输入（Proxy address，host:port）
          if (this.proxyType !== '') {
            Column() {
              this.advLabel('代理地址')
              TextInput({ text: this.proxyAddr, placeholder: '127.0.0.1:1080' })
                .width('100%')
                .height(34)
                .margin({ top: SP_XS })
                .borderRadius(RAD_XS)
                .backgroundColor(T_INPUT_BG)
                .attributeModifier(INPUT_EDGE)
                .fontColor(T_TEXT_PRIMARY)
                .placeholderColor(T_TEXT_MUTED)
                .onChange((v: string): void => {
                  this.proxyAddr = v;
                })
            }
            .width('100%')
            .alignItems(HorizontalAlign.Start)
            .margin({ top: SP_XS })
          }
          this.advNote(this.proxyType === ''
            ? '不使用代理 — 使用环境变量或直接连接。'
            : (this.proxyType === 'socks5'
              ? '通过 SOCKS5 代理连接，格式 主机:端口。'
              : '通过 HTTP 代理连接，格式 主机:端口。'))
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)

        // ── 跳板机 ──
        Column() {
          this.advLabel('跳板机（可选）')
          Column() {
            Row() {
              Text(this.jumpLabel())
                .fontSize(FONT_S)
                .fontColor(T_TEXT_PRIMARY)
                .layoutWeight(1)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
              SymbolGlyph($r('sys.symbol.chevron_down'))
                .fontSize(FONT_XS)
                .fontColor([T_TEXT_SECONDARY])
                .width(30)
                .height(30)
                .onClick((): void => {
                  this.jumpOpen = !this.jumpOpen;
                })
            }
            .width('100%')
            .height(34)
            .borderRadius(RAD_XS)
            .border({ width: 1, color: T_BORDER_STRONG })
            .backgroundColor('#33FFFFFF')
            .padding({ left: SP_M, right: SP_XS })
            if (this.jumpOpen) {
              Column() {
                Text('无（直接连接）')
                  .fontSize(FONT_S)
                  .fontColor(T_TEXT_PRIMARY)
                  .width('100%')
                  .height(32)
                  .padding({ left: SP_M })
                  .maxLines(1)
                  .onClick((): void => {
                    this.jumpSessionId = '';
                    this.jumpOpen = false;
                  })
                ForEach(this.jumpCandidates(), (s: Session) => {
                  Text(s.displayName())
                    .fontSize(FONT_S)
                    .fontColor(T_TEXT_PRIMARY)
                    .width('100%')
                    .height(32)
                    .padding({ left: SP_M })
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                    .onClick((): void => {
                      this.jumpSessionId = s.id;
                      this.jumpOpen = false;
                    })
                }, (s: Session): string => 'jmp#' + s.id)
              }
              .width('100%')
              .backgroundColor(T_BG_PANEL)
              .borderRadius(RAD_XS)
              .border({ width: 1, color: T_BORDER_SUBTLE })
              .margin({ top: 2 })
            }
          }
          .width('100%')
          .margin({ top: SP_XS })
          .alignItems(HorizontalAlign.Start)
          this.advNote('通过另一个已保存的 SSH 会话作为跳板来连接。')
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)

        // ── 禁用 shell 集成 ──
        Column() {
          Row() {
            Row() {
              if (this.disableShellIntegration) {
                Text('✓')
                  .fontSize(FONT_XS)
                  .fontColor(Color.White)
              }
            }
            .width(18)
            .height(18)
            .borderRadius(3)
            .backgroundColor(this.disableShellIntegration ? T_ACCENT : Color.Transparent)
            .border({ width: 1, color: this.disableShellIntegration ? T_ACCENT : T_BORDER_STRONG })
            .alignItems(VerticalAlign.Center)
            .justifyContent(FlexAlign.Center)
            Text('禁用 shell 集成（Windows / pwsh 服务器）')
              .fontSize(FONT_XS)
              .fontColor(T_TEXT_PRIMARY)
              .margin({ left: SP_S })
              .layoutWeight(1)
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)
          .onClick((): void => {
            this.disableShellIntegration = !this.disableShellIntegration;
          })
          this.advNote('Windows / pwsh 等非 POSIX shell 服务器请勾选：跳过 cwd 跟随与自动资源采集，否则它们可能弄坏 shell。')
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)

        // ── 断线自动重连 ──
        Column() {
          Row() {
            Row() {
              if (this.sshReconnect) {
                Text('✓')
                  .fontSize(FONT_XS)
                  .fontColor(Color.White)
              }
            }
            .width(18)
            .height(18)
            .borderRadius(3)
            .backgroundColor(this.sshReconnect ? T_ACCENT : Color.Transparent)
            .border({ width: 1, color: this.sshReconnect ? T_ACCENT : T_BORDER_STRONG })
            .alignItems(VerticalAlign.Center)
            .justifyContent(FlexAlign.Center)
            Text('断线自动重连')
              .fontSize(FONT_XS)
              .fontColor(T_TEXT_PRIMARY)
              .margin({ left: SP_S })
              .layoutWeight(1)
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)
          .onClick((): void => {
            this.sshReconnect = !this.sshReconnect;
          })
          if (this.sshReconnect) {
            Row({ space: SP_S }) {
              Text('最多重连')
                .fontSize(FONT_XS)
                .fontColor(T_TEXT_SECONDARY)
              TextInput({ text: this.sshReconnectMaxAttempts, placeholder: '5' })
                .layoutWeight(1)
                .height(32)
                .borderRadius(RAD_XS)
                .backgroundColor(T_INPUT_BG)
                .attributeModifier(INPUT_EDGE)
                .fontColor(T_TEXT_PRIMARY)
                .placeholderColor(T_TEXT_MUTED)
                .type(InputType.Number)
                .onChange((v: string): void => {
                  this.sshReconnectMaxAttempts = v;
                })
              Text('次')
                .fontSize(FONT_XS)
                .fontColor(T_TEXT_SECONDARY)
            }
            .width('100%')
            .margin({ top: SP_S })
            .alignItems(VerticalAlign.Center)
          }
          this.advNote('网络中断或连接被重置时自动重连；输入 exit 或手动关闭标签不会触发。')
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
        .margin({ top: SP_M })

        // ── tmux 自动附着 ──
        Column() {
          Row() {
            Row() {
              if (this.sshTmuxAttach) {
                Text('✓')
                  .fontSize(FONT_XS)
                  .fontColor(Color.White)
              }
            }
            .width(18)
            .height(18)
            .borderRadius(3)
            .backgroundColor(this.sshTmuxAttach ? T_ACCENT : Color.Transparent)
            .border({ width: 1, color: this.sshTmuxAttach ? T_ACCENT : T_BORDER_STRONG })
            .alignItems(VerticalAlign.Center)
            .justifyContent(FlexAlign.Center)
            Text('连接后自动附着 tmux')
              .fontSize(FONT_XS)
              .fontColor(T_TEXT_PRIMARY)
              .margin({ left: SP_S })
              .layoutWeight(1)
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)
          .onClick((): void => {
            this.sshTmuxAttach = !this.sshTmuxAttach;
          })
          if (this.sshTmuxAttach) {
            Row({ space: SP_S }) {
              Text('会话名')
                .fontSize(FONT_XS)
                .fontColor(T_TEXT_SECONDARY)
              TextInput({ text: this.sshTmuxSession, placeholder: '留空则使用会话名称' })
                .layoutWeight(1)
                .height(32)
                .borderRadius(RAD_XS)
                .backgroundColor(T_INPUT_BG)
                .attributeModifier(INPUT_EDGE)
                .fontColor(T_TEXT_PRIMARY)
                .placeholderColor(T_TEXT_MUTED)
                .onChange((v: string): void => {
                  this.sshTmuxSession = v;
                })
            }
            .width('100%')
            .margin({ top: SP_S })
            .alignItems(VerticalAlign.Center)
          }
          this.advNote('每次连接（含重连）执行 tmux new-session -A，网络抖动不丢失工作现场；远端需已安装 tmux。')
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
        .margin({ top: SP_M })

        // ── agent 转发 ──
        Column() {
          Row() {
            Row() {
              if (this.sshAgentForward) {
                Text('✓')
                  .fontSize(FONT_XS)
                  .fontColor(Color.White)
              }
            }
            .width(18)
            .height(18)
            .borderRadius(3)
            .backgroundColor(this.sshAgentForward ? T_ACCENT : Color.Transparent)
            .border({ width: 1, color: this.sshAgentForward ? T_ACCENT : T_BORDER_STRONG })
            .alignItems(VerticalAlign.Center)
            .justifyContent(FlexAlign.Center)
            Text('转发本机密钥（agent 转发）')
              .fontSize(FONT_XS)
              .fontColor(T_TEXT_PRIMARY)
              .margin({ left: SP_S })
              .layoutWeight(1)
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)
          .onClick((): void => {
            this.sshAgentForward = !this.sshAgentForward;
          })
          this.advNote('转发的是 agent 通道，私钥不出本机：连上后远端可直接 git push / scp / ssh 到别的机器。范围为「密钥管理」中保存的全部密钥；改动需重新连接后生效。')
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
        .margin({ top: SP_M })

        // ── 登录后自动执行 ──
        Column() {
          Row() {
            Row() {
              if (this.postLoginEnabled) {
                Text('✓')
                  .fontSize(FONT_XS)
                  .fontColor(Color.White)
              }
            }
            .width(18)
            .height(18)
            .borderRadius(3)
            .backgroundColor(this.postLoginEnabled ? T_ACCENT : Color.Transparent)
            .border({ width: 1, color: this.postLoginEnabled ? T_ACCENT : T_BORDER_STRONG })
            .alignItems(VerticalAlign.Center)
            .justifyContent(FlexAlign.Center)
            Text('登录后自动执行命令')
              .fontSize(FONT_XS)
              .fontColor(T_TEXT_PRIMARY)
              .margin({ left: SP_S })
              .layoutWeight(1)
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)
          .onClick((): void => {
            this.postLoginEnabled = !this.postLoginEnabled;
          })
          if (this.postLoginEnabled) {
            TextArea({ text: this.postLoginCommand, placeholder: '例如：cd /opt/app && tail -f logs/app.log' })
              .width('100%')
              .height(64)
              .margin({ top: SP_S })
              .fontSize(FONT_XS)
              .fontColor(T_TEXT_PRIMARY)
              .placeholderColor(T_TEXT_MUTED)
              .backgroundColor(T_INPUT_BG)
              .attributeModifier(INPUT_EDGE)
              .borderRadius(RAD_XS)
              .onChange((v: string): void => {
                this.postLoginCommand = v;
              })
            Row({ space: SP_S }) {
              Text('延迟')
                .fontSize(FONT_XS)
                .fontColor(T_TEXT_SECONDARY)
              TextInput({ text: this.postLoginDelayMs, placeholder: '1000' })
                .layoutWeight(1)
                .height(32)
                .borderRadius(RAD_XS)
                .backgroundColor(T_INPUT_BG)
                .attributeModifier(INPUT_EDGE)
                .fontColor(T_TEXT_PRIMARY)
                .placeholderColor(T_TEXT_MUTED)
                .type(InputType.Number)
                .onChange((v: string): void => {
                  this.postLoginDelayMs = v;
                })
              Text('毫秒后发送')
                .fontSize(FONT_XS)
                .fontColor(T_TEXT_SECONDARY)
            }
            .width('100%')
            .margin({ top: SP_S })
            .alignItems(VerticalAlign.Center)
          }
          this.advNote('连接就绪后自动发送一次，多条命令用 ; 或 && 连接；命令留空则不下发。')
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)

        // ── 端口转发 ──
        Column() {
          this.advLabel('端口转发')
          ForEach(this.tunnels, (t: TunnelRule, i: number) => {
            Column({ space: SP_S }) {
              Row({ space: SP_S }) {
                Text('本地 -L')
                  .fontSize(FONT_XS)
                  .fontColor(t.kind === 'L' ? Color.White : T_TEXT_PRIMARY)
                  .textAlign(TextAlign.Center)
                  .layoutWeight(1)
                  .height(28)
                  .borderRadius(RAD_XS)
                  .backgroundColor(t.kind === 'L' ? T_ACCENT : Color.Transparent)
                  .border({ width: 1, color: t.kind === 'L' ? T_ACCENT : T_BORDER_SUBTLE })
                  .onClick((): void => {
                    t.kind = 'L';
                    this.tunnels = this.tunnels.slice();
                  })
                Text('远程 -R')
                  .fontSize(FONT_XS)
                  .fontColor(t.kind === 'R' ? Color.White : T_TEXT_PRIMARY)
                  .textAlign(TextAlign.Center)
                  .layoutWeight(1)
                  .height(28)
                  .borderRadius(RAD_XS)
                  .backgroundColor(t.kind === 'R' ? T_ACCENT : Color.Transparent)
                  .border({ width: 1, color: t.kind === 'R' ? T_ACCENT : T_BORDER_SUBTLE })
                  .onClick((): void => {
                    t.kind = 'R';
                    this.tunnels = this.tunnels.slice();
                  })
                Text('动态 -D')
                  .fontSize(FONT_XS)
                  .fontColor(t.kind === 'D' ? Color.White : T_TEXT_PRIMARY)
                  .textAlign(TextAlign.Center)
                  .layoutWeight(1)
                  .height(28)
                  .borderRadius(RAD_XS)
                  .backgroundColor(t.kind === 'D' ? T_ACCENT : Color.Transparent)
                  .border({ width: 1, color: t.kind === 'D' ? T_ACCENT : T_BORDER_SUBTLE })
                  .onClick((): void => {
                    t.kind = 'D';
                    this.tunnels = this.tunnels.slice();
                  })
                SymbolGlyph($r('sys.symbol.xmark'))
                  .fontSize(14)
                  .fontColor([T_TEXT_MUTED])
                  .width(26)
                  .height(28)
                  .onClick((): void => {
                    this.removeTunnel(i);
                  })
              }
              .width('100%')
              .alignItems(VerticalAlign.Center)
              TextInput({ text: t.name, placeholder: '名称（可选）' })
                .width('100%')
                .height(32)
                .borderRadius(RAD_XS)
                .backgroundColor(T_INPUT_BG)
                .attributeModifier(INPUT_EDGE)
                .fontColor(T_TEXT_PRIMARY)
                .placeholderColor(T_TEXT_MUTED)
                .onChange((v: string): void => {
                  t.name = v;
                })
              Row({ space: SP_S }) {
                TextInput({ text: t.localHost, placeholder: '127.0.0.1' })
                  .layoutWeight(1)
                  .height(32)
                  .borderRadius(RAD_XS)
                  .backgroundColor(T_INPUT_BG)
                  .attributeModifier(INPUT_EDGE)
                  .fontColor(T_TEXT_PRIMARY)
                  .placeholderColor(T_TEXT_MUTED)
                  .onChange((v: string): void => {
                    t.localHost = v;
                  })
                TextInput({ text: t.listenPort, placeholder: '监听端口' })
                  .layoutWeight(1)
                  .height(32)
                  .borderRadius(RAD_XS)
                  .backgroundColor(T_INPUT_BG)
                  .attributeModifier(INPUT_EDGE)
                  .fontColor(T_TEXT_PRIMARY)
                  .placeholderColor(T_TEXT_MUTED)
                  .type(InputType.Number)
                  .onChange((v: string): void => {
                    t.listenPort = v;
                  })
              }
              .width('100%')
              Row({ space: SP_S }) {
                TextInput({ text: t.targetHost, placeholder: '目标主机' })
                  .layoutWeight(1)
                  .height(32)
                  .borderRadius(RAD_XS)
                  .backgroundColor(T_INPUT_BG)
                  .attributeModifier(INPUT_EDGE)
                  .fontColor(T_TEXT_PRIMARY)
                  .placeholderColor(T_TEXT_MUTED)
                  .onChange((v: string): void => {
                    t.targetHost = v;
                  })
                TextInput({ text: t.targetPort, placeholder: '目标端口' })
                  .layoutWeight(1)
                  .height(32)
                  .borderRadius(RAD_XS)
                  .backgroundColor(T_INPUT_BG)
                  .attributeModifier(INPUT_EDGE)
                  .fontColor(T_TEXT_PRIMARY)
                  .placeholderColor(T_TEXT_MUTED)
                  .type(InputType.Number)
                  .onChange((v: string): void => {
                    t.targetPort = v;
                  })
              }
              .width('100%')
            }
            .width('100%')
            .padding(SP_M)
            .borderRadius(RAD_XS)
            .backgroundColor(Color.Transparent)
            .border({ width: 1, color: T_BORDER_SUBTLE })
          }, (t: TunnelRule, i: number): string =>
            i + '|' + t.kind + '|' + t.name + '|' + t.localHost + '|' + t.listenPort +
            '|' + t.targetHost + '|' + t.targetPort)
          Row() {
            Blank()
            Button('添加')
              .type(BTN_TYPE)
              .height(30)
              .fontSize(FONT_XS)
              .backgroundColor(T_ACCENT)
              .fontColor(Color.White)
              .onClick((): void => {
                this.addTunnel();
              })
          }
          .width('100%')
          this.advNote('-L: 本地端口 → 经服务器转发的目标；-R: 服务器端口 → 本地目标；-D: 动态 SOCKS5。')
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  // ── RDP 显示设置入口（会话弹窗内一行摘要，点击打开子对话框）──
  @Builder
  displaySettingsEntry() {
    Column() {
      Text('显示设置')
        .fontSize(FONT_XS)
        .fontColor(T_TEXT_SECONDARY)
        .width('100%')
      Row() {
        Text(this.rdpResSummary())
          .fontSize(FONT_S)
          .fontColor(T_TEXT_PRIMARY)
          .layoutWeight(1)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        SymbolGlyph($r('sys.symbol.chevron_right'))
          .fontSize(FONT_XS)
          .fontColor([T_TEXT_SECONDARY])
          .width(30)
          .height(30)
      }
      .width('100%')
      .height(34)
      .margin({ top: SP_XS })
      .borderRadius(RAD_XS)
      .border({ width: 1, color: T_BORDER_STRONG })
      .backgroundColor('#33FFFFFF')
      .padding({ left: SP_M, right: SP_XS })
      .alignItems(VerticalAlign.Center)
      .onClick((): void => {
        this.showDisplaySettings = true;
      })
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  // ── RDP 显示设置子对话框：色深（分辨率固定跟随屏幕自适应）──
  @Builder
  displaySettingsDialog() {
    DialogShell({
      title: '显示设置',
      panelWidth: 420,
      widthRatio: '80%',
      panelBase: this.dialogPanel,
      // 面板可拖动
      panelDraggable: true,
      dialogOpacity: this.dialogOpacity,
      onClose: (): void => {
        this.showDisplaySettings = false;
      },
      content: (): void => {
        this.displaySettingsBody();
      },
    })
  }

  // 显示设置内容区（蒙层 / 标题栏 / 卡片骨架交给 DialogShell）
  @Builder
  displaySettingsBody() {
        Column({ space: SP_M }) {
          // 色深（分辨率固定跟随屏幕自适应，无手动设置）
          Column() {
            Text('颜色深度')
              .fontSize(FONT_XS)
              .fontColor(T_TEXT_SECONDARY)
              .width('100%')
            Row({ space: SP_S }) {
              ForEach(['16', '24', '32'], (d: string) => {
                Text(d + ' 位')
                  .fontSize(FONT_XS)
                  .fontColor(this.rdpColorDepth === d ? Color.White : T_TEXT_PRIMARY)
                  .textAlign(TextAlign.Center)
                  .layoutWeight(1)
                  .height(30)
                  .borderRadius(RAD_XS)
                  .backgroundColor(this.rdpColorDepth === d ? T_ACCENT : Color.Transparent)
                  .border({ width: 1, color: this.rdpColorDepth === d ? T_ACCENT : T_BORDER_SUBTLE })
                  .onClick((): void => {
                    this.rdpColorDepth = d;
                  })
              }, (d: string): string => 'depth#' + d)
            }
            .width('100%')
            .margin({ top: SP_XS })
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
        }
        .width('100%')
        .padding(SP_L)
        .alignItems(HorizontalAlign.Start)

        Row({ space: SP_S }) {
          Button('取消')
            .type(BTN_TYPE)
            .layoutWeight(1)
            .height(34)
            .fontSize(FONT_S)
            .backgroundColor('#33FFFFFF')
            .fontColor(T_TEXT_PRIMARY)
            .onClick((): void => {
              this.showDisplaySettings = false;
            })
          Button('确定')
            .type(BTN_TYPE)
            .layoutWeight(1)
            .height(34)
            .fontSize(FONT_S)
            .backgroundColor(T_ACCENT)
            .fontColor(Color.White)
            .onClick((): void => {
              this.showDisplaySettings = false;
            })
        }
        .width('100%')
        .padding({ left: SP_L, right: SP_L, bottom: SP_L })
  }

  // ── VNC 连接选项入口（会话弹窗内一行摘要，点击打开子对话框）──
  @Builder
  vncSettingsEntry() {
    Column() {
      Text('连接选项')
        .fontSize(FONT_XS)
        .fontColor(T_TEXT_SECONDARY)
        .width('100%')
      Row() {
        Text(this.vncSettingsSummary())
          .fontSize(FONT_S)
          .fontColor(T_TEXT_PRIMARY)
          .layoutWeight(1)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        SymbolGlyph($r('sys.symbol.chevron_right'))
          .fontSize(FONT_XS)
          .fontColor([T_TEXT_SECONDARY])
          .width(30)
          .height(30)
      }
      .width('100%')
      .height(34)
      .margin({ top: SP_XS })
      .borderRadius(RAD_XS)
      .border({ width: 1, color: T_BORDER_STRONG })
      .backgroundColor('#33FFFFFF')
      .padding({ left: SP_M, right: SP_XS })
      .alignItems(VerticalAlign.Center)
      .onClick((): void => {
        hilog.info(0x0000, 'QTVncDlg', 'entry open, summary=%{public}s', this.vncSettingsSummary());
        this.showVncSettings = true;
      })
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  // ── VNC 连接选项子对话框：编码 / 色深 / 帧率 + 只读 / 剪贴板 / TLS ──
  @Builder
  vncSettingsDialog() {
    DialogShell({
      title: '连接选项',
      panelWidth: 420,
      widthRatio: '80%',
      panelBase: this.dialogPanel,
      // 面板可拖动
      panelDraggable: true,
      dialogOpacity: this.dialogOpacity,
      onClose: (): void => {
        this.showVncSettings = false;
      },
      content: (): void => {
        this.vncSettingsBody();
      },
    })
  }

  // 连接选项内容区（蒙层 / 标题栏 / 卡片骨架交给 DialogShell）
  @Builder
  vncSettingsBody() {
        Column({ space: SP_M }) {
          // 安全策略：决定明文是否被允许（secure_only 会在未启用 TLS 时直接拒绝连接）
          Column() {
            Text('安全策略')
              .fontSize(FONT_XS)
              .fontColor(T_TEXT_SECONDARY)
              .width('100%')
            Row({ space: SP_S }) {
              ForEach(['trusted_network', 'allow_plaintext', 'secure_only'], (p: string) => {
                Text(this.vncPolicyLabel(p))
                  .fontSize(FONT_XS)
                  .fontColor(this.vncSecurityPolicy === p ? Color.White : T_TEXT_PRIMARY)
                  .textAlign(TextAlign.Center)
                  .layoutWeight(1)
                  .height(30)
                  .borderRadius(RAD_XS)
                  .backgroundColor(this.vncSecurityPolicy === p ? T_ACCENT : Color.Transparent)
                  .border({ width: 1, color: this.vncSecurityPolicy === p ? T_ACCENT : T_BORDER_SUBTLE })
                  .onClick((): void => {
                    hilog.info(0x0000, 'QTVncDlg', 'policy pick=%{public}s', p);
                    this.vncSecurityPolicy = p;
                  })
              }, (p: string): string => 'vpol#' + p)
            }
            .width('100%')
            .margin({ top: SP_XS })
            Text(this.vncSecurityPolicyHint())
              .fontSize(FONT_XS)
              .fontColor(T_TEXT_MUTED)
              .width('100%')
              .margin({ top: SP_XS })
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)

          // 首选编码（auto = 交给原生按服务器能力协商）
          Column() {
            Text('首选编码')
              .fontSize(FONT_XS)
              .fontColor(T_TEXT_SECONDARY)
              .width('100%')
            Row({ space: SP_S }) {
              ForEach(['auto', 'zrle', 'hextile', 'raw', 'copyrect'], (e: string) => {
                Text(e === 'auto' ? '自动' : e.toUpperCase())
                  .fontSize(FONT_XS)
                  .fontColor(this.vncPreferredEncoding === e ? Color.White : T_TEXT_PRIMARY)
                  .textAlign(TextAlign.Center)
                  .layoutWeight(1)
                  .height(30)
                  .borderRadius(RAD_XS)
                  .backgroundColor(this.vncPreferredEncoding === e ? T_ACCENT : Color.Transparent)
                  .border({ width: 1, color: this.vncPreferredEncoding === e ? T_ACCENT : T_BORDER_SUBTLE })
                  .onClick((): void => {
                    hilog.info(0x0000, 'QTVncDlg', 'encoding pick=%{public}s', e);
                    this.vncPreferredEncoding = e;
                  })
              }, (e: string): string => 'enc#' + e)
            }
            .width('100%')
            .margin({ top: SP_XS })
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)

          // 色深偏好
          Column() {
            Text('色深偏好')
              .fontSize(FONT_XS)
              .fontColor(T_TEXT_SECONDARY)
              .width('100%')
            Row({ space: SP_S }) {
              ForEach(['auto', '24', '16', '8'], (d: string) => {
                Text(d === 'auto' ? '自动' : d + ' 位')
                  .fontSize(FONT_XS)
                  .fontColor(this.vncColorDepth === d ? Color.White : T_TEXT_PRIMARY)
                  .textAlign(TextAlign.Center)
                  .layoutWeight(1)
                  .height(30)
                  .borderRadius(RAD_XS)
                  .backgroundColor(this.vncColorDepth === d ? T_ACCENT : Color.Transparent)
                  .border({ width: 1, color: this.vncColorDepth === d ? T_ACCENT : T_BORDER_SUBTLE })
                  .onClick((): void => {
                    hilog.info(0x0000, 'QTVncDlg', 'depth pick=%{public}s', d);
                    this.vncColorDepth = d;
                  })
              }, (d: string): string => 'vdepth#' + d)
            }
            .width('100%')
            .margin({ top: SP_XS })
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)

          // 帧率上限（0 = 不限）
          Column() {
            Text('帧率上限（0 = 不限）')
              .fontSize(FONT_XS)
              .fontColor(T_TEXT_SECONDARY)
              .width('100%')
            TextInput({ text: this.vncFrameRateLimit, placeholder: '30' })
              .type(InputType.Number)
              .width('100%')
              .height(34)
              .margin({ top: SP_XS })
              .borderRadius(RAD_XS)
              .backgroundColor(T_INPUT_BG)
              .attributeModifier(INPUT_EDGE)
              .fontColor(T_TEXT_PRIMARY)
              .placeholderColor(T_TEXT_MUTED)
              .onChange((v: string): void => {
                this.vncFrameRateLimit = v;
              })
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)

          // 只读模式
          Row() {
            Text('只读模式（本机输入不下发）')
              .fontSize(FONT_XS)
              .fontColor(T_TEXT_SECONDARY)
              .layoutWeight(1)
            Toggle({ type: ToggleType.Switch, isOn: this.vncViewOnly })
              .selectedColor(T_ACCENT)
              .onChange((on: boolean): void => {
                this.vncViewOnly = on;
              })
          }
          .width('100%')

          // 剪贴板同步
          Row() {
            Text('剪贴板同步')
              .fontSize(FONT_XS)
              .fontColor(T_TEXT_SECONDARY)
              .layoutWeight(1)
            Toggle({ type: ToggleType.Switch, isOn: this.vncClipboardEnabled })
              .selectedColor(T_ACCENT)
              .onChange((on: boolean): void => {
                hilog.info(0x0000, 'QTVncDlg', 'clipboard toggle=%{public}s', String(on));
                this.vncClipboardEnabled = on;
              })
          }
          .width('100%')

          // TLS 加密
          Row() {
            Text('TLS 加密（传输层）')
              .fontSize(FONT_XS)
              .fontColor(T_TEXT_SECONDARY)
              .layoutWeight(1)
            Toggle({ type: ToggleType.Switch, isOn: this.vncTls })
              .selectedColor(T_ACCENT)
              .onChange((on: boolean): void => {
                hilog.info(0x0000, 'QTVncDlg', 'tls toggle=%{public}s', String(on));
                this.vncTls = on;
              })
          }
          .width('100%')

          // 已固定的服务器证书指纹（可选，留空则首次连接时确认）
          Column() {
            Text('证书指纹 SHA-256（可选）')
              .fontSize(FONT_XS)
              .fontColor(T_TEXT_SECONDARY)
              .width('100%')
            TextInput({ text: this.vncCertFingerprint, placeholder: '留空则首次连接时弹窗确认' })
              .width('100%')
              .height(34)
              .margin({ top: SP_XS })
              .borderRadius(RAD_XS)
              .backgroundColor(T_INPUT_BG)
              .attributeModifier(INPUT_EDGE)
              .fontColor(T_TEXT_PRIMARY)
              .placeholderColor(T_TEXT_MUTED)
              .onChange((v: string): void => {
                this.vncCertFingerprint = v;
              })
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)

          Text('未填写指纹时，首次连接会展示服务器证书供确认；确认后即按本次结果连接。')
            .fontSize(FONT_XS)
            .fontColor(T_TEXT_MUTED)
            .width('100%')
        }
        .width('100%')
        .padding(SP_L)
        .alignItems(HorizontalAlign.Start)

        Row({ space: SP_S }) {
          Button('取消')
            .type(BTN_TYPE)
            .layoutWeight(1)
            .height(34)
            .fontSize(FONT_S)
            .backgroundColor('#33FFFFFF')
            .fontColor(T_TEXT_PRIMARY)
            .onClick((): void => {
              this.showVncSettings = false;
            })
          Button('确定')
            .type(BTN_TYPE)
            .layoutWeight(1)
            .height(34)
            .fontSize(FONT_S)
            .backgroundColor(T_ACCENT)
            .fontColor(Color.White)
            .onClick((): void => {
              hilog.info(0x0000, 'QTVncDlg',
                'confirm tls=%{public}s viewOnly=%{public}s clip=%{public}s enc=%{public}s depth=%{public}s fps=%{public}s pol=%{public}s',
                String(this.vncTls), String(this.vncViewOnly), String(this.vncClipboardEnabled),
                this.vncPreferredEncoding, this.vncColorDepth, this.vncFrameRateLimit, this.vncSecurityPolicy);
              this.showVncSettings = false;
            })
        }
        .width('100%')
        .padding({ left: SP_L, right: SP_L, bottom: SP_L })
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      DialogShell({
        title: this.isEditing ? '编辑会话' : '新建会话',
        panelWidth: 560,
        widthRatio: '86%',
        maxHeightRatio: '88%',
        panelBase: this.dialogPanel,
        // 标题栏拖动（原组件自持的 dlgOffX/dlgOffY + PanGesture 收进外壳）
        panelDraggable: true,
        dialogOpacity: this.dialogOpacity,
        onClose: (): void => {
          this.onCancel();
        },
        content: (): void => {
          this.mainBody();
        },
      })

      // ── 子对话框：叠在主对话框之上，各自带蒙层，形成栈式返回 ──
      if (this.showDisplaySettings) {
        this.displaySettingsDialog()
      }
      if (this.showVncSettings) {
        this.vncSettingsDialog()
      }
      if (this.showKeyManager) {
        KeyManagerDialog({
          selectedPath: this.keyPath,
          connected: this.connectedTargets,
          onPick: (p: string): void => {
            this.keyPath = p;
          },
          onClose: (): void => {
            this.showKeyManager = false;
          },
        })
      }
    }
    .width('100%')
    .height('100%')
  }

  // 主对话框内容区（蒙层 / 标题栏 / 卡片骨架交给 DialogShell）
  @Builder
  mainBody() {
        Scroll() {
          Column({ space: SP_M }) {
            // 连接方式切换（SSH / Telnet / 串口 / RDP / VNC）
            this.protoTabs()
            // Redis 直连的专属参数（地址与端口用下面的通用「主机 / 端口」行）
            if (this.proto === 'redis') {
              this.redisSection()
            }
            this.labeledInput('名称', '例如：production web-01', this.name,
              (v: string): void => {
                this.name = v;
              }, false)
            this.groupCombo()
            this.labeledInput('备注（可选）', '这台主机的任何备注信息', this.note,
              (v: string): void => {
                this.note = v;
              }, false)
            this.envPicker()

            // 主机 + 端口（串口时改为设备路径输入）
            if (this.proto === 'serial') {
              // 传输方式：HarmonyOS 沙箱内应用访问不到 /dev/tty*，
              // 真正可用的是 USB 串口（@ohos.usbManager.serial）与蓝牙串口（SPP）
              Column() {
                Text('传输方式')
                  .fontSize(FONT_XS)
                  .fontColor(T_TEXT_SECONDARY)
                  .width('100%')
                Row({ space: SP_XS }) {
                  ForEach([SERIAL_TRANSPORT_LOCAL, SERIAL_TRANSPORT_USB, SERIAL_TRANSPORT_BT],
                    (t: string) => {
                      Text(serialTransportLabel(t))
                        .fontSize(FONT_S)
                        .fontColor(this.serialTransport === t ? T_ACCENT : T_TEXT_SECONDARY)
                        .textAlign(TextAlign.Center)
                        .layoutWeight(1)
                        .height(30)
                        .borderRadius(RAD_XS)
                        .backgroundColor(this.serialTransport === t ? '#1A5B8DEF' : '#33FFFFFF')
                        .border({ width: 1,
                          color: this.serialTransport === t ? T_ACCENT : T_BORDER_SUBTLE })
                        .onClick((): void => {
                          this.selectTransport(t);
                        })
                    }, (t: string): string => 'transport#' + t)
                }
                .width('100%')
                .margin({ top: SP_XS })

                Text(this.serialTransport === SERIAL_TRANSPORT_USB ? 'USB 串口设备'
                  : (this.serialTransport === SERIAL_TRANSPORT_BT ? '蓝牙设备' : '串口设备'))
                  .fontSize(FONT_XS)
                  .fontColor(T_TEXT_SECONDARY)
                  .width('100%')
                  .margin({ top: SP_M })
                Column() {
                  Row() {
                    Text(this.serialTargetLabel())
                      .fontSize(FONT_S)
                      .fontColor(this.serialTargetMissing() ? T_TEXT_MUTED : T_TEXT_PRIMARY)
                      .layoutWeight(1)
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                    SymbolGlyph($r('sys.symbol.chevron_down'))
                      .fontSize(FONT_XS)
                      .fontColor([T_TEXT_SECONDARY])
                      .width(30)
                      .height(30)
                      .onClick((): void => {
                        if (isExternalSerialTransport(this.serialTransport)) {
                          this.refreshSerialDevices();
                        }
                        this.portOpen = !this.portOpen;
                        this.parityOpen = false;
                        this.flowOpen = false;
                      })
                  }
                  .width('100%')
                  .height(34)
                  .borderRadius(RAD_XS)
                  .border({ width: 1, color: T_BORDER_STRONG })
                  .backgroundColor('#33FFFFFF')
                  .padding({ left: SP_M, right: SP_XS })
                  if (this.portOpen) {
                    Column() {
                      if (this.serialTransport === SERIAL_TRANSPORT_LOCAL) {
                        if (this.serialPorts.length === 0) {
                          Column() {
                            Text('未检测到本机串口：HarmonyOS 应用访问不到 /dev/tty*，请改用 USB 串口或蓝牙串口。')
                              .fontSize(FONT_XS)
                              .fontColor(T_TEXT_MUTED)
                              .width('100%')
                            TextInput({ text: this.portPath, placeholder: '/dev/ttyS0' })
                              .width('100%')
                              .height(32)
                              .margin({ top: SP_XS })
                              .borderRadius(RAD_XS)
                              .backgroundColor(T_INPUT_BG)
                              .attributeModifier(INPUT_EDGE)
                              .fontColor(T_TEXT_PRIMARY)
                              .placeholderColor(T_TEXT_MUTED)
                              .onChange((v: string): void => {
                                this.portPath = v;
                              })
                          }
                          .width('100%')
                          .padding({ left: SP_M, right: SP_M, top: SP_S, bottom: SP_S })
                        }
                        ForEach(this.serialPorts, (p: string) => {
                          Row() {
                            Text(p)
                              .fontSize(FONT_S)
                              .fontColor(p === this.portPath ? T_ACCENT : T_TEXT_PRIMARY)
                              .layoutWeight(1)
                              .maxLines(1)
                              .textOverflow({ overflow: TextOverflow.Ellipsis })
                            if (p === this.portPath) {
                              SymbolGlyph($r('sys.symbol.checkmark'))
                                .fontSize(FONT_XS)
                                .fontColor([T_ACCENT])
                            }
                          }
                          .width('100%')
                          .height(32)
                          .padding({ left: SP_M, right: SP_M })
                          .onClick((): void => {
                            this.portPath = p;
                            this.portOpen = false;
                          })
                        }, (p: string): string => 'port#' + p)
                      } else if (this.serialTransport === SERIAL_TRANSPORT_USB) {
                        if (this.usbPorts.length === 0) {
                          Column() {
                            Text('未检测到 USB 串口。请用 OTG 接上 USB 转串口模块（CH340 / CP2102 等）后再重新扫描。')
                              .fontSize(FONT_XS)
                              .fontColor(T_TEXT_MUTED)
                              .width('100%')
                            Text('重新扫描')
                              .fontSize(FONT_XS)
                              .fontColor(T_ACCENT)
                              .margin({ top: SP_XS })
                              .onClick((): void => {
                                this.refreshSerialDevices();
                              })
                          }
                          .width('100%')
                          .alignItems(HorizontalAlign.Start)
                          .padding({ left: SP_M, right: SP_M, top: SP_S, bottom: SP_S })
                        }
                        ForEach(this.usbPorts, (p: UsbSerialPortInfo) => {
                          Row() {
                            Text(p.deviceName.length > 0 ? p.deviceName : `串口 ${p.portId}`)
                              .fontSize(FONT_S)
                              .fontColor(String(p.portId) === this.serialDeviceId ? T_ACCENT : T_TEXT_PRIMARY)
                              .layoutWeight(1)
                              .maxLines(1)
                              .textOverflow({ overflow: TextOverflow.Ellipsis })
                            if (String(p.portId) === this.serialDeviceId) {
                              SymbolGlyph($r('sys.symbol.checkmark'))
                                .fontSize(FONT_XS)
                                .fontColor([T_ACCENT])
                            }
                          }
                          .width('100%')
                          .height(32)
                          .padding({ left: SP_M, right: SP_M })
                          .onClick((): void => {
                            this.serialDeviceId = String(p.portId);
                            this.serialDeviceName = p.deviceName;
                            this.portOpen = false;
                          })
                        }, (p: UsbSerialPortInfo): string => 'usb#' + p.portId)
                      } else {
                        if (this.btDevices.length === 0) {
                          Column() {
                            if (this.btListError.length > 0) {
                              Text(this.btListError)
                                .fontSize(FONT_XS)
                                .fontColor(T_DANGER)
                                .width('100%')
                            } else {
                              Text('没有已配对的蓝牙设备。请先在系统设置里与串口设备配对，再重新扫描。')
                                .fontSize(FONT_XS)
                                .fontColor(T_TEXT_MUTED)
                                .width('100%')
                            }
                            Text('重新扫描')
                              .fontSize(FONT_XS)
                              .fontColor(T_ACCENT)
                              .margin({ top: SP_XS })
                              .onClick((): void => {
                                this.refreshSerialDevices();
                              })
                          }
                          .width('100%')
                          .alignItems(HorizontalAlign.Start)
                          .padding({ left: SP_M, right: SP_M, top: SP_S, bottom: SP_S })
                        }
                        ForEach(this.btDevices, (d: BtDeviceInfo) => {
                          Row() {
                            Column() {
                              Text(d.name.length > 0 ? d.name : d.deviceId)
                                .fontSize(FONT_S)
                                .fontColor(d.deviceId === this.serialDeviceId ? T_ACCENT : T_TEXT_PRIMARY)
                                .width('100%')
                                .maxLines(1)
                                .textOverflow({ overflow: TextOverflow.Ellipsis })
                              if (d.name.length > 0) {
                                Text(d.deviceId)
                                  .fontSize(FONT_XS)
                                  .fontColor(T_TEXT_MUTED)
                                  .width('100%')
                                  .maxLines(1)
                                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                              }
                            }
                            .layoutWeight(1)
                            .alignItems(HorizontalAlign.Start)
                            if (d.deviceId === this.serialDeviceId) {
                              SymbolGlyph($r('sys.symbol.checkmark'))
                                .fontSize(FONT_XS)
                                .fontColor([T_ACCENT])
                            }
                          }
                          .width('100%')
                          .height(40)
                          .padding({ left: SP_M, right: SP_M })
                          .onClick((): void => {
                            this.serialDeviceId = d.deviceId;
                            this.serialDeviceName = d.name;
                            this.portOpen = false;
                          })
                        }, (d: BtDeviceInfo): string => 'bt#' + d.deviceId)
                      }
                    }
                    .width('100%')
                    .backgroundColor(T_BG_PANEL)
                    .borderRadius(RAD_XS)
                    .border({ width: 1, color: T_BORDER_SUBTLE })
                    .margin({ top: 2 })
                  }
                }
                .width('100%')
                .margin({ top: SP_XS })
                .alignItems(HorizontalAlign.Start)
              }
              .width('100%')
              .alignItems(HorizontalAlign.Start)
            } else {
              Row({ space: SP_M }) {
                Column() {
                  Text('主机 / IP')
                    .fontSize(FONT_XS)
                    .fontColor(T_TEXT_SECONDARY)
                    .width('100%')
                  TextInput({ text: this.host, placeholder: '192.168.1.10' })
                    .width('100%')
                    .height(34)
                    .margin({ top: SP_XS })
                    .borderRadius(RAD_XS)
                    .backgroundColor(T_INPUT_BG)
                    .attributeModifier(INPUT_EDGE)
                    .fontColor(T_TEXT_PRIMARY)
                    .placeholderColor(T_TEXT_MUTED)
                    .onChange((v: string): void => {
                      this.host = v;
                    })
                }
                .layoutWeight(2)
                .alignItems(HorizontalAlign.Start)

                Column() {
                  Text('端口')
                    .fontSize(FONT_XS)
                    .fontColor(T_TEXT_SECONDARY)
                    .width('100%')
                  TextInput({ text: this.port, placeholder: '22' })
                    .width('100%')
                    .height(34)
                    .margin({ top: SP_XS })
                    .borderRadius(RAD_XS)
                    .backgroundColor(T_INPUT_BG)
                    .attributeModifier(INPUT_EDGE)
                    .fontColor(T_TEXT_PRIMARY)
                    .placeholderColor(T_TEXT_MUTED)
                    .type(InputType.Number)
                    .onChange((v: string): void => {
                      this.port = v;
                    })
                }
                .layoutWeight(1)
                .alignItems(HorizontalAlign.Start)
              }
              .width('100%')
            }

            if (this.hostMissing && (this.proto === 'serial' ? this.serialTargetMissing() : this.host.trim() === '')) {
              Text(this.proto === 'serial' ? '请选择串口设备。' : '请输入主机 / IP 地址。')
                .fontSize(FONT_XS)
                .fontColor(T_DANGER)
                .width('100%')
            }

            // 用户名是 SSH / Telnet / RDP / **Redis（6+ 的 ACL 用户）** 的概念；串口与 VNC 没有
            if (this.proto !== 'serial' && this.proto !== 'vnc') {
              this.labeledInput('用户名', '留空则连接时提示输入', this.user,
                (v: string): void => {
                  this.user = v;
                }, false)
            }

            // ── 认证方式 / 密码 / 高级（仅 SSH 显示）──
            if (this.proto === 'ssh') {
            // 认证方式
            Column() {
              Text('认证方式')
                .fontSize(FONT_XS)
                .fontColor(T_TEXT_SECONDARY)
                .width('100%')
              Row({ space: SP_S }) {
                // 内联写法：@Builder 值传参非响应式，auth 变化不会重渲染（按钮不变蓝的根因）
                Text('密码')
                  .fontSize(FONT_S)
                  .fontColor(this.auth === 'password' ? Color.White : T_TEXT_PRIMARY)
                  .textAlign(TextAlign.Center)
                  .layoutWeight(1)
                  .height(30)
                  .borderRadius(RAD_XS)
                  .backgroundColor(this.auth === 'password' ? T_ACCENT : Color.Transparent)
                  .border({ width: 1, color: this.auth === 'password' ? T_ACCENT : T_BORDER_SUBTLE })
                  .onClick((): void => {
                    this.auth = 'password';
                  })
                Text('私钥')
                  .fontSize(FONT_S)
                  .fontColor(this.auth === 'key' ? Color.White : T_TEXT_PRIMARY)
                  .textAlign(TextAlign.Center)
                  .layoutWeight(1)
                  .height(30)
                  .borderRadius(RAD_XS)
                  .backgroundColor(this.auth === 'key' ? T_ACCENT : Color.Transparent)
                  .border({ width: 1, color: this.auth === 'key' ? T_ACCENT : T_BORDER_SUBTLE })
                  .onClick((): void => {
                    this.auth = 'key';
                  })
                Text('键盘交互')
                  .fontSize(FONT_S)
                  .fontColor(this.auth === 'keyboard-interactive' ? Color.White : T_TEXT_PRIMARY)
                  .textAlign(TextAlign.Center)
                  .layoutWeight(1)
                  .height(30)
                  .borderRadius(RAD_XS)
                  .backgroundColor(this.auth === 'keyboard-interactive' ? T_ACCENT : Color.Transparent)
                  .border({ width: 1, color: this.auth === 'keyboard-interactive' ? T_ACCENT : T_BORDER_SUBTLE })
                  .onClick((): void => {
                    this.auth = 'keyboard-interactive';
                  })
              }
              .width('100%')
              .margin({ top: SP_XS })
            }
            .width('100%')
            .alignItems(HorizontalAlign.Start)

            if (this.auth === 'keyboard-interactive') {
              this.labeledInput('密码',
                this.isEditing ? '留空保持当前密码' : '••••••••', this.password,
                (v: string): void => {
                  this.password = v;
                }, true)
              Text('键盘交互认证（JumpServer 等堡垒机）：密码用于登录，验证码/动态口令将在连接时弹窗输入。')
                .fontSize(FONT_XS)
                .fontColor(T_TEXT_MUTED)
                .width('100%')
            } else if (this.auth === 'password') {
              this.labeledInput('密码',
                this.isEditing ? '留空保持当前密码' : '••••••••', this.password,
                (v: string): void => {
                  this.password = v;
                }, true)
            } else {
              // 私钥路径：手输 + 文件选择器（选中后复制进应用沙箱，Rust 读沙箱路径）
              Column() {
                Text('私钥路径')
                  .fontSize(FONT_XS)
                  .fontColor(T_TEXT_SECONDARY)
                  .width('100%')
                Row() {
                  TextInput({ text: this.keyPath, placeholder: '/home/you/.ssh/id_ed25519 或点右侧选择' })
                    .layoutWeight(1)
                    .height(34)
                    .borderRadius(RAD_XS)
                    .backgroundColor(T_INPUT_BG)
                    .attributeModifier(INPUT_EDGE)
                    .fontColor(T_TEXT_PRIMARY)
                    .placeholderColor(T_TEXT_MUTED)
                    .onChange((v: string): void => {
                      this.keyPath = v;
                    })
                  Button('选择')
                    .type(BTN_TYPE)
                    .height(34)
                    .fontSize(FONT_XS)
                    .backgroundColor('#33FFFFFF')
                    .fontColor(T_TEXT_PRIMARY)
                    .margin({ left: SP_S })
                    .onClick((): void => {
                      this.browseKeyFile();
                    })
                  Button('密钥库')
                    .type(BTN_TYPE)
                    .height(34)
                    .fontSize(FONT_XS)
                    .backgroundColor('#33FFFFFF')
                    .fontColor(T_ACCENT)
                    .margin({ left: SP_S })
                    .onClick((): void => {
                      this.showKeyManager = true;
                    })
                }
                .width('100%')
                .margin({ top: SP_XS })
                .alignItems(VerticalAlign.Center)
              }
              .width('100%')
              .alignItems(HorizontalAlign.Start)
              Text('可手动填写路径，或点「选择」导入私钥文件（不是 .pub 公钥）；也可以从「密钥库」里挑一把已保存或新生成的密钥。')
                .fontSize(FONT_XS)
                .fontColor(T_TEXT_MUTED)
                .width('100%')
              this.labeledInput('私钥口令', '密钥未加密则留空', this.keyPassphrase,
                (v: string): void => {
                  this.keyPassphrase = v;
                }, true)
            }

            // 高级（默认折叠）
            this.advancedSection()
            } else if (this.proto === 'redis') {
              // Redis 认证：6+ 的 ACL 是 AUTH <用户名> <口令>（用户名取上方的「用户名」），
              // 6 之前只认 AUTH <口令>（用户名留空即可），实例没开认证就都留空。
              // 只填密码 = 单参形式，两个字段的这层关系在 Redis 区的说明里也写了一遍。
              this.labeledInput('密码',
                this.isEditing ? '留空保持当前密码' : '未设密码则留空', this.password,
                (v: string): void => {
                  this.password = v;
                }, true)
              // 密码框下方：目标实例从本机不可达时，选一台 SSH 会话当跳板机
              this.redisJumpSection()
            } else if (this.proto === 'telnet') {
              // Telnet：密码（连接后按提示自动发送）+ 终端字符集
              this.labeledInput('密码',
                this.isEditing ? '留空保持当前密码' : '可留空（连接后按提示输入）', this.password,
                (v: string): void => {
                  this.password = v;
                }, true)
              Column() {
                Text('终端字符集')
                  .fontSize(FONT_XS)
                  .fontColor(T_TEXT_SECONDARY)
                  .width('100%')
                TextInput({ text: this.charset, placeholder: 'UTF-8' })
                  .width('100%')
                  .height(34)
                  .margin({ top: SP_XS })
                  .borderRadius(RAD_XS)
                  .backgroundColor(T_INPUT_BG)
                  .attributeModifier(INPUT_EDGE)
                  .fontColor(T_TEXT_PRIMARY)
                  .placeholderColor(T_TEXT_MUTED)
                  .onChange((v: string): void => {
                    this.charset = v;
                  })
              }
              .width('100%')
              .alignItems(HorizontalAlign.Start)
            } else if (this.proto === 'serial') {
              // 外部传输（USB / 蓝牙）的线路参数由系统能力或对端设备决定，这里给出说明
              if (this.serialTransport === SERIAL_TRANSPORT_USB) {
                Text('USB 串口由系统 USB 串口能力驱动：支持波特率 / 数据位 / 停止位 / 校验，流控不生效。')
                  .fontSize(FONT_XS)
                  .fontColor(T_TEXT_MUTED)
                  .width('100%')
                  .margin({ bottom: SP_S })
              } else if (this.serialTransport === SERIAL_TRANSPORT_BT) {
                Text('蓝牙串口走 SPP 透传：线路参数由对端设备决定，此处设置仅作记录。')
                  .fontSize(FONT_XS)
                  .fontColor(T_TEXT_MUTED)
                  .width('100%')
                  .margin({ bottom: SP_S })
              }
              // 串口参数：波特率 / 数据位 / 停止位 / 校验 / 流控 + 终端字符集
              Row({ space: SP_M }) {
                Column() {
                  Text('波特率')
                    .fontSize(FONT_XS)
                    .fontColor(T_TEXT_SECONDARY)
                    .width('100%')
                  TextInput({ text: this.baudRate, placeholder: '115200' })
                    .width('100%')
                    .height(34)
                    .margin({ top: SP_XS })
                    .borderRadius(RAD_XS)
                    .backgroundColor(T_INPUT_BG)
                    .attributeModifier(INPUT_EDGE)
                    .fontColor(T_TEXT_PRIMARY)
                    .placeholderColor(T_TEXT_MUTED)
                    .type(InputType.Number)
                    .onChange((v: string): void => {
                      this.baudRate = v;
                    })
                }
                .layoutWeight(1)
                .alignItems(HorizontalAlign.Start)

                Column() {
                  Text('数据位')
                    .fontSize(FONT_XS)
                    .fontColor(T_TEXT_SECONDARY)
                    .width('100%')
                  TextInput({ text: this.dataBits, placeholder: '8' })
                    .width('100%')
                    .height(34)
                    .margin({ top: SP_XS })
                    .borderRadius(RAD_XS)
                    .backgroundColor(T_INPUT_BG)
                    .attributeModifier(INPUT_EDGE)
                    .fontColor(T_TEXT_PRIMARY)
                    .placeholderColor(T_TEXT_MUTED)
                    .type(InputType.Number)
                    .onChange((v: string): void => {
                      this.dataBits = v;
                    })
                }
                .layoutWeight(1)
                .alignItems(HorizontalAlign.Start)

                Column() {
                  Text('停止位')
                    .fontSize(FONT_XS)
                    .fontColor(T_TEXT_SECONDARY)
                    .width('100%')
                  TextInput({ text: this.stopBits, placeholder: '1' })
                    .width('100%')
                    .height(34)
                    .margin({ top: SP_XS })
                    .borderRadius(RAD_XS)
                    .backgroundColor(T_INPUT_BG)
                    .attributeModifier(INPUT_EDGE)
                    .fontColor(T_TEXT_PRIMARY)
                    .placeholderColor(T_TEXT_MUTED)
                    .type(InputType.Number)
                    .onChange((v: string): void => {
                      this.stopBits = v;
                    })
                }
                .layoutWeight(1)
                .alignItems(HorizontalAlign.Start)
              }
              .width('100%')

              // 校验位下拉（无 / 奇 / 偶 / 标记 / 空格）
              Column() {
                Text('校验位')
                  .fontSize(FONT_XS)
                  .fontColor(T_TEXT_SECONDARY)
                  .width('100%')
                Column() {
                  Row() {
                    Text(this.parityLabel(this.parity))
                      .fontSize(FONT_S)
                      .fontColor(T_TEXT_PRIMARY)
                      .layoutWeight(1)
                    SymbolGlyph($r('sys.symbol.chevron_down'))
                      .fontSize(FONT_XS)
                      .fontColor([T_TEXT_SECONDARY])
                      .width(30)
                      .height(30)
                      .onClick((): void => {
                        this.parityOpen = !this.parityOpen;
                        this.portOpen = false;
                        this.flowOpen = false;
                      })
                  }
                  .width('100%')
                  .height(34)
                  .borderRadius(RAD_XS)
                  .border({ width: 1, color: T_BORDER_STRONG })
                  .backgroundColor('#33FFFFFF')
                  .padding({ left: SP_M, right: SP_XS })
                  if (this.parityOpen) {
                    Column() {
                      ForEach(['none', 'odd', 'even', 'mark', 'space'], (p: string) => {
                        Row() {
                          Text(this.parityLabel(p))
                            .fontSize(FONT_S)
                            .fontColor(p === this.parity ? T_ACCENT : T_TEXT_PRIMARY)
                            .layoutWeight(1)
                          if (p === this.parity) {
                            SymbolGlyph($r('sys.symbol.checkmark'))
                              .fontSize(FONT_XS)
                              .fontColor([T_ACCENT])
                          }
                        }
                        .width('100%')
                        .height(32)
                        .padding({ left: SP_M, right: SP_M })
                        .onClick((): void => {
                          this.parity = p;
                          this.parityOpen = false;
                        })
                      }, (p: string): string => 'parity#' + p)
                    }
                    .width('100%')
                    .backgroundColor(T_BG_PANEL)
                    .borderRadius(RAD_XS)
                    .border({ width: 1, color: T_BORDER_SUBTLE })
                    .margin({ top: 2 })
                  }
                }
                .width('100%')
                .margin({ top: SP_XS })
                .alignItems(HorizontalAlign.Start)
              }
              .width('100%')
              .alignItems(HorizontalAlign.Start)

              // 流控下拉（无 / 硬件 / 软件）
              Column() {
                Text('流控')
                  .fontSize(FONT_XS)
                  .fontColor(T_TEXT_SECONDARY)
                  .width('100%')
                Column() {
                  Row() {
                    Text(this.flowLabel(this.flowControl))
                      .fontSize(FONT_S)
                      .fontColor(T_TEXT_PRIMARY)
                      .layoutWeight(1)
                    SymbolGlyph($r('sys.symbol.chevron_down'))
                      .fontSize(FONT_XS)
                      .fontColor([T_TEXT_SECONDARY])
                      .width(30)
                      .height(30)
                      .onClick((): void => {
                        this.flowOpen = !this.flowOpen;
                        this.portOpen = false;
                        this.parityOpen = false;
                      })
                  }
                  .width('100%')
                  .height(34)
                  .borderRadius(RAD_XS)
                  .border({ width: 1, color: T_BORDER_STRONG })
                  .backgroundColor('#33FFFFFF')
                  .padding({ left: SP_M, right: SP_XS })
                  if (this.flowOpen) {
                    Column() {
                      ForEach(['none', 'hardware', 'software'], (f: string) => {
                        Row() {
                          Text(this.flowLabel(f))
                            .fontSize(FONT_S)
                            .fontColor(f === this.flowControl ? T_ACCENT : T_TEXT_PRIMARY)
                            .layoutWeight(1)
                          if (f === this.flowControl) {
                            SymbolGlyph($r('sys.symbol.checkmark'))
                              .fontSize(FONT_XS)
                              .fontColor([T_ACCENT])
                          }
                        }
                        .width('100%')
                        .height(32)
                        .padding({ left: SP_M, right: SP_M })
                        .onClick((): void => {
                          this.flowControl = f;
                          this.flowOpen = false;
                        })
                      }, (f: string): string => 'flow#' + f)
                    }
                    .width('100%')
                    .backgroundColor(T_BG_PANEL)
                    .borderRadius(RAD_XS)
                    .border({ width: 1, color: T_BORDER_SUBTLE })
                    .margin({ top: 2 })
                  }
                }
                .width('100%')
                .margin({ top: SP_XS })
                .alignItems(HorizontalAlign.Start)
              }
              .width('100%')
              .alignItems(HorizontalAlign.Start)

              Column() {
                Text('终端字符集')
                  .fontSize(FONT_XS)
                  .fontColor(T_TEXT_SECONDARY)
                  .width('100%')
                TextInput({ text: this.charset, placeholder: 'UTF-8' })
                  .width('100%')
                  .height(34)
                  .margin({ top: SP_XS })
                  .borderRadius(RAD_XS)
                  .backgroundColor(T_INPUT_BG)
                  .attributeModifier(INPUT_EDGE)
                  .fontColor(T_TEXT_PRIMARY)
                  .placeholderColor(T_TEXT_MUTED)
                  .onChange((v: string): void => {
                    this.charset = v;
                  })
              }
              .width('100%')
              .alignItems(HorizontalAlign.Start)
              Text(this.serialTransport === SERIAL_TRANSPORT_USB
                ? 'USB 串口需配合 USB 转串口模块（CH340 / CP2102 等），首次访问该端口时系统会弹窗授权。'
                : (this.serialTransport === SERIAL_TRANSPORT_BT
                  ? '蓝牙串口需先在系统设置中与对端完成配对；对端必须监听标准 SPP 服务（RFCOMM）。'
                  : '串口设备需暴露 /dev/tty* 节点并具备访问权限；常见波特率如 9600、19200、38400、57600、115200。'))
                .fontSize(FONT_XS)
                .fontColor(T_TEXT_MUTED)
                .width('100%')
            } else if (this.proto === 'rdp') {
              // RDP：密码 + 域 + 显示设置（子对话框）
              this.labeledInput('密码',
                this.isEditing ? '留空保持当前密码' : '••••••••', this.password,
                (v: string): void => {
                  this.password = v;
                }, true)
              this.labeledInput('Windows 域', '留空为本地账号（可选）', this.domain,
                (v: string): void => {
                  this.domain = v;
                }, false)
              this.displaySettingsEntry();
            } else if (this.proto === 'vnc') {
              // VNC：密码 + 连接选项（安全策略 / 编码 / 色深 / 帧率 / 只读 / 剪贴板 / TLS）
              this.labeledInput('密码',
                this.isEditing ? '留空保持当前密码' : '••••••••', this.password,
                (v: string): void => {
                  this.password = v;
                }, true)
              this.vncSettingsEntry();
            } else {
              // Telnet：仅密码
              this.labeledInput('密码',
                this.isEditing ? '留空保持当前密码' : '••••••••', this.password,
                (v: string): void => {
                  this.password = v;
                }, true)
            }

            // 底部按钮
            Row({ space: SP_S }) {
              Button('测试连接')
                .type(BTN_TYPE)
                .layoutWeight(1)
                .height(34)
                .fontSize(FONT_S)
                .backgroundColor('#33FFFFFF')
                .fontColor(T_TEXT_PRIMARY)
                .onClick((): void => {
                  this.doTest();
                })
              Button('取消')
                .type(BTN_TYPE)
                .layoutWeight(1)
                .height(34)
                .fontSize(FONT_S)
                .backgroundColor('#33FFFFFF')
                .fontColor(T_TEXT_PRIMARY)
                .onClick((): void => {
                  this.onCancel();
                })
              Button(this.isEditing ? '保存' : '创建')
                .type(BTN_TYPE)
                .layoutWeight(1)
                .height(34)
                .fontSize(FONT_S)
                .backgroundColor(T_ACCENT)
                .fontColor(Color.White)
                .onClick((): void => {
                  this.doSubmit();
                })
            }
            .width('100%')
            .margin({ top: SP_XS })

            if (this.testStatus !== '') {
              Text(this.testStatus)
                .fontSize(FONT_XS)
                .fontColor(this.testStatus === '连接成功' ? '#4ec9b0' : T_TEXT_MUTED)
                .width('100%')
            }
          }
          .width('100%')
          .padding(SP_L)
        }
        .width('100%')
        .align(Alignment.TopStart)
        .constraintSize({ maxHeight: 560 })
        .scrollBar(BarState.Auto)
        // 高度自适应内容（弹窗矮时比例协调）；内容超 560vp 后 Scroll 内部滚动，
        // 保证展开高级区后底部按钮仍可通过滚动到达
  }
}
