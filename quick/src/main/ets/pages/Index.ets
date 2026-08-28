import { hilog } from '@kit.PerformanceAnalysisKit';
import { util } from '@kit.ArkTS';
import { KeyCode } from '@kit.InputKit';
import { inputMethod } from '@kit.IMEKit';
import { preferences } from '@kit.ArkData';
import { pasteboard } from '@kit.BasicServicesKit';
import { promptAction } from '@kit.ArkUI';
import testNapi from 'libquick.so';

const DOMAIN = 0x0000;
const EVT_CONNECTED = 1;
const EVT_OUTPUT = 2;
const EVT_ERROR = 3;
const EVT_DISCONNECTED = 4;
const EVT_SCREEN = 5;
const EVT_MONITOR = 6;
const EVT_SFTP_LIST = 7;
const EVT_SFTP_TEXT = 8;
const EVT_SFTP_DONE = 9;

// meatshell / FinalShell 风格深色主题
const COL_BG = '#1e1e24';          // 主背景
const COL_SIDEBAR = '#252526';     // 面板背景
const COL_PANEL = '#2d2d30';       // 面板稍浅（输入框/按钮底色）
const COL_BORDER = '#3a3a3f';      // 分隔线
const COL_FG = '#cccccc';          // 主文字
const COL_FG_DIM = '#8a8a93';      // 次要文字
const COL_ACCENT = '#5c6bc0';      // 主题色 indigo（发送/上传/激活 Tab）
const COL_GREEN = '#4CAF50';
const COL_RED = '#E5484D';
const COL_AMBER = '#EF9F27';

class ScreenSegment {
  fg: string = '';
  bg: string = '';
  bold: boolean = false;
  text: string = '';

  constructor(fg: string, bg: string, bold: boolean, text: string) {
    this.fg = fg;
    this.bg = bg;
    this.bold = bold;
    this.text = text;
  }
}

class ScreenFrame {
  rows: number = 24;
  cols: number = 80;
  cursorRow: number = 0;
  cursorChar: number = 0;
  isAlt: number = 0;
  lines: string[] = [];
  segs: ScreenSegment[][] = [];
}

// ANSI 16 色 + 256 色 → CSS 颜色
const ANSI16: string[] = [
  '#000000', '#CD3131', '#0DBC79', '#E5E510', '#2472C8', '#BC3FBC', '#11A8CD', '#E5E5E5',
  '#666666', '#F14C4C', '#23D18B', '#F5F543', '#3B8EEA', '#D670D6', '#29B8DB', '#FFFFFF',
];

function idxToColor(n: number): string {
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

class SessionItem {
  name: string;
  host: string;
  port: string;
  user: string;
  password: string;
  group: string;

  constructor(name: string, host: string, port: string, user: string, password: string, group: string) {
    this.name = name;
    this.host = host;
    this.port = port;
    this.user = user;
    this.password = password;
    this.group = group;
  }
}

class DiskInfo {
  path: string;
  avail: string;
  size: string;

  constructor(path: string, avail: string, size: string) {
    this.path = path;
    this.avail = avail;
    this.size = size;
  }
}

class NetCounter {
  rx: number;
  tx: number;

  constructor(rx: number, tx: number) {
    this.rx = rx;
    this.tx = tx;
  }
}

class SftpEntry {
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

class SftpTreeNode {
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

@Entry
@Component
struct Index {
  private settings: RenderingContextSettings = new RenderingContextSettings(true);
  private context: CanvasRenderingContext2D = new CanvasRenderingContext2D(this.settings);
  private decoder: util.TextDecoder = util.TextDecoder.create('utf-8');
  private encoder: util.TextEncoder = new util.TextEncoder();

  @State host: string = '192.168.200.1'
  @State port: string = '22'
  @State user: string = 'root'
  @State password: string = ''
  @State status: string = '未连接'
  @State connected: boolean = false
  @State showConnectDialog: boolean = false
  // 终端标签页：显示当前会话名称，左侧状态灯（绿=已连接/红=未连接），右侧 x 关闭
  @State tabName: string = ''

  // SFTP 文件浏览器（双栏：目录树 + 文件列表）
  @State sftpEntries: SftpEntry[] = [];
  @State sftpPath: string = '/';
  @State sftpBusy: boolean = false;
  @State sftpTextContent: string = '';
  @State sftpTextPath: string = '';
  @State showSftpTextEditor: boolean = false;
  @State sftpEditorTitle: string = '';
  // 目录树：扁平节点列表（path/name/depth/expanded/hasChildren），懒加载
  @State sftpTreeNodes: SftpTreeNode[] = [];
  private sftpLoading: boolean = false;
  private treeDirs: Map<string, SftpEntry[]> = new Map();
  private treeExpanded: Set<string> = new Set();

  // ── 新布局状态（meatshell 风格：顶栏 + 路径工具栏 + 左右分栏）──
  @State showTerminal: boolean = true;      // 终端面板展开/折叠（顶栏 ^ 控制）
  @State cmdInput: string = '';             // 顶部命令输入框（回车发送到终端）
  @State cmdFocused: boolean = false;       // 命令框聚焦时不抢终端焦点
  @State selectedNames: string[] = [];      // 文件列表选中项（name 集合）
  @State hoveredName: string = '';          // 文件列表 hover 行
  @State hoveredTree: string = '';          // 目录树 hover 行
  @State activeTab: number = 0;             // 0=Files 1=Tunnels
  @State showMonitor: boolean = false;      // 系统监控对话框

  private sessionId: number = 0;
  private frame: ScreenFrame = new ScreenFrame();
  private canvasW: number = 800;
  private canvasH: number = 480;
  private cellW: number = 9.6;
  private cellH: number = 20;
  private cursorVisible: boolean = true;
  private lastResize: number = 0;
  private ctrlDown: boolean = false;
  private shiftDown: boolean = false;
  private lastCtrlTime: number = 0;
  private lastShiftTime: number = 0;

  // 会话列表：从 Preferences 加载（host/port/user/password 持久化）
  @State sessions: SessionItem[] = [];

  // 系统监控（SSH 命令采集真数据）
  @State cpuUsage: number = 0;
  @State memUsage: number = 0;
  @State memUsed: string = '0M';
  @State memTotal: string = '0M';
  @State swapUsage: number = 0;
  @State swapUsed: string = '0M';
  @State swapTotal: string = '0M';
  @State netUp: string = '0 KB/s';
  @State netDown: string = '0 KB/s';
  @State netIface: string = '-';
  @State diskList: DiskInfo[] = [];
  private cpuPrev: number[] = [];
  private netPrev: NetCounter = new NetCounter(0, 0);
  private lastMonitorTick: number = 0;
  private monitorTimer: number = -1;
  private monitoring: boolean = false;
  private lastMonitorQuery: number = 0;

  aboutToAppear(): void {
    testNapi.setEventCallback((sid: number, type: number, data: Uint8Array): void => {
      this.onEvent(sid, type, data);
    });
    this.loadSessions();
    setInterval((): void => {
      this.cursorVisible = !this.cursorVisible;
      if (this.connected) {
        this.draw();
      }
      // 修饰键状态超时复位：物理键盘偶发 Up 事件丢失，导致 ctrl/shift 卡死、
      // 后续按键被误判为组合键（间歇性"输不进去"的常见根因）
      const now = Date.now();
      if (this.ctrlDown && now - this.lastCtrlTime > 3000) {
        this.ctrlDown = false;
      }
      if (this.shiftDown && now - this.lastShiftTime > 3000) {
        this.shiftDown = false;
      }
    }, 500);
    // 定期恢复终端焦点：连接后焦点偶尔会被系统/组件抢走，导致按键收不到。
    // 注意：打开连接表单 / 命令输入框聚焦 / 终端面板折叠时不抢焦点
    setInterval((): void => {
      if (this.connected && !this.showConnectDialog && this.showTerminal && !this.cmdFocused) {
        this.getUIContext().getFocusController().requestFocus('terminal_area');
      }
    }, 2000);
    // 页面加载后主动聚焦终端区（defaultFocus 在多组件布局下不可靠）
    setTimeout((): void => {
      this.getUIContext().getFocusController().requestFocus('terminal_area');
      hilog.info(DOMAIN, 'meatcore', 'aboutToAppear requestFocus (UIContext)');
    }, 500);
  }

  // ── 会话持久化（Preferences）─────────────────────────────────────────────
  loadSessions(): void {
    try {
      const ctx = this.getUIContext().getHostContext();
      if (!ctx) {
        return;
      }
      const pref = preferences.getPreferencesSync(ctx, { name: 'quickshell' });
      const raw = pref.getSync('sessions', '[]') as string;
      const list = JSON.parse(raw) as SessionItem[];
      this.sessions = Array.isArray(list) ? list : [];
    } catch (e) {
      hilog.info(DOMAIN, 'meatcore', 'loadSessions err');
      this.sessions = [];
    }
  }

  saveSessions(): void {
    try {
      const ctx = this.getUIContext().getHostContext();
      if (!ctx) {
        return;
      }
      const pref = preferences.getPreferencesSync(ctx, { name: 'quickshell' });
      pref.putSync('sessions', JSON.stringify(this.sessions));
      pref.flush();
    } catch (e) {
      hilog.info(DOMAIN, 'meatcore', 'saveSessions err');
    }
  }

  // 连接成功后自动保存当前连接（同 host+port 已存在则更新，否则新增）
  saveCurrentSession(): void {
    const idx = this.sessions.findIndex((s: SessionItem): boolean =>
      s.host === this.host && s.port === this.port);
    const name = this.user + '@' + this.host;
    const item = new SessionItem(name, this.host, this.port, this.user, this.password, '我的服务器');
    if (idx >= 0) {
      const arr = this.sessions.slice();
      arr.splice(idx, 1, item);
      this.sessions = arr;
    } else {
      this.sessions = this.sessions.concat(item);
    }
    this.saveSessions();
  }

  deleteSession(s: SessionItem): void {
    this.sessions = this.sessions.filter((item: SessionItem): boolean =>
      !(item.host === s.host && item.port === s.port));
    this.saveSessions();
  }

  // 从会话列表填充连接表单并打开对话框
  fillFromSession(item: SessionItem): void {
    this.host = item.host;
    this.port = item.port;
    this.user = item.user;
    this.password = item.password;
    this.showConnectDialog = true;
  }

  onEvent(sid: number, type: number, data: Uint8Array): void {
    if (type === EVT_SCREEN) {
      this.frame = this.parseScreen(data);
      const first = this.frame.lines.length > 0 ? this.frame.lines[0] : '';
      hilog.info(DOMAIN, 'meatcore', 'screen bytes=%{public}d rows=%{public}d cols=%{public}d first=%{public}s',
        data.length, this.frame.rows, this.frame.cols, first);
      this.draw();
    } else if (type === EVT_CONNECTED) {
      this.status = '已连接';
      this.connected = true;
      this.showConnectDialog = false;
      this.draw();
      // 连接成功自动保存连接信息，避免每次调试重新输入
      this.saveCurrentSession();
      // 加载 SFTP 根目录（目录树 + 文件列表）
      this.sftpPath = '/';
      this.treeDirs.clear();
      this.treeExpanded.clear();
      this.selectedNames = [];
      this.rebuildTree();
      this.sftpList();
      // 启动系统监控轮询：每 2s 一次性 exec 采集一轮（monitorQuery 执行完退出即 flush，数据可靠）
      if (this.monitorTimer === -1) {
        this.monitorTimer = setInterval((): void => {
          if (this.connected && !this.monitoring) {
            this.monitoring = true;
            this.lastMonitorQuery = Date.now();
            testNapi.monitorQuery(this.sessionId);
          } else if (this.monitoring && Date.now() - this.lastMonitorQuery > 5000) {
            // 超时复位：monitorQuery 偶发失败（未收到 EVT_MONITOR）时防止轮询永久卡死
            this.monitoring = false;
            hilog.info(DOMAIN, 'meatcore', 'monitor query timeout, reset');
          }
        }, 2000);
        hilog.info(DOMAIN, 'meatcore', 'monitor polling started');
      }
      // 收起软键盘，避免输入法框架继续拦截蓝牙物理键盘；再把焦点交给终端
      setTimeout((): void => {
        try {
          inputMethod.getController().hideTextInput();
          hilog.info(DOMAIN, 'meatcore', 'hideTextInput done');
        } catch (e) {
          hilog.info(DOMAIN, 'meatcore', 'hideTextInput err');
        }
        this.getUIContext().getFocusController().requestFocus('terminal_area');
        hilog.info(DOMAIN, 'meatcore', 'requestFocus (UIContext) after connect');
      }, 300);
    } else if (type === EVT_ERROR) {
      this.status = '错误';
      hilog.info(DOMAIN, 'meatcore', 'error: %{public}s', this.decoder.decodeToString(data));
    } else if (type === EVT_DISCONNECTED) {
      this.status = '已断开';
      this.connected = false;
      this.monitoring = false;
      this.sftpEntries = [];
      this.selectedNames = [];
      testNapi.sftpClose(sid);
      if (this.monitorTimer !== -1) {
        clearInterval(this.monitorTimer);
        this.monitorTimer = -1;
      }
    } else if (type === EVT_MONITOR) {
      this.monitoring = false;
      const txt = this.decoder.decodeToString(data);
      hilog.info(DOMAIN, 'meatcore', 'monitor bytes=%{public}d cpu=%{public}d mem=%{public}d df=%{public}d head=%{public}s',
        data.length,
        txt.indexOf('cpu ') >= 0 ? 1 : 0,
        txt.indexOf('MemTotal') >= 0 ? 1 : 0,
        txt.indexOf('__DF__') >= 0 ? 1 : 0,
        txt.substring(0, 200).split('\n').join('|'));
      this.parseMonitor(txt);
    } else if (type === EVT_SFTP_LIST) {
      this.sftpLoading = false;
      const txt = this.decoder.decodeToString(data);
      this.parseSftpList(txt);
    } else if (type === EVT_SFTP_TEXT) {
      this.sftpLoading = false;
      this.sftpTextContent = this.decoder.decodeToString(data);
      this.sftpEditorTitle = this.sftpTextPath;
      this.showSftpTextEditor = true;
    } else if (type === EVT_SFTP_DONE) {
      this.sftpLoading = false;
      // 操作完成 → 刷新当前目录
      this.sftpList();
    }
  }

  // ── 系统监控数据解析 ─────────────────────────────────────────────────────
  // monitorQuery 一次性输出：/proc/stat + /proc/meminfo + /proc/net/dev
  // + __DF__ + df -k（__DF__ 之后的行是磁盘数据）。
  parseMonitor(text: string): void {
    const lines = text.split('\n');

    let cpu: number[] = [];
    const mem: Map<string, number> = new Map();
    const netRxTx: Map<string, number[]> = new Map();
    const disks: DiskInfo[] = [];
    let inDf = false;

    for (const raw of lines) {
      const line = raw.trim();
      if (line.length === 0) {
        continue;
      }
      if (line === '__DF__') {
        inDf = true;
        continue;
      }
      if (line.startsWith('cpu ') || line.startsWith('cpu\t')) {
        const parts = line.split(/\s+/);
        cpu = parts.slice(1).map((s: string): number => parseInt(s) || 0);
        continue;
      }
      if (inDf) {
        // df -k: Filesystem 1024-blocks Used Available Capacity Mounted on
        // 注意：df 行没有冒号，必须在冒号判断之前处理
        const parts = line.split(/\s+/);
        if (parts.length >= 6 && parts[0] !== 'Filesystem' && parts[0] !== '') {
          const path = parts[parts.length - 1];
          const sizeKb = parseInt(parts[1]) || 0;
          const availKb = parseInt(parts[3]) || 0;
          if (sizeKb > 0) {
            disks.push(new DiskInfo(path, this.fmtSize(availKb * 1024), this.fmtSize(sizeKb * 1024)));
          }
        }
        continue;
      }
      const colon = line.indexOf(':');
      if (colon <= 0) {
        continue;
      }
      const key = line.substring(0, colon).trim();
      const rest = line.substring(colon + 1).trim();
      // /proc/meminfo 或 /proc/net/dev
      if (key.startsWith('Mem') || key.startsWith('Swap') || key === 'Buffers' || key === 'Cached') {
        const kv = rest.split(/\s+/);
        mem.set(key, parseInt(kv[0]) || 0);
      } else {
        // net/dev: iface: rx_bytes ... tx_bytes ...
        const kv = rest.split(/\s+/).map((s: string): number => parseInt(s) || 0);
        if (kv.length >= 9) {
          netRxTx.set(key, [kv[0], kv[8]]);
        }
      }
    }

    // CPU 使用率（两次采样差值）
    if (cpu.length >= 5) {
      const idleIdx = 3;
      const iowaitIdx = 4;
      const total = cpu.reduce((a: number, b: number): number => a + b, 0);
      const idle = cpu[idleIdx] + (cpu[iowaitIdx] || 0);
      if (this.cpuPrev.length >= 5) {
        const prevTotal = this.cpuPrev.reduce((a: number, b: number): number => a + b, 0);
        const prevIdle = this.cpuPrev[idleIdx] + (this.cpuPrev[iowaitIdx] || 0);
        const dt = total - prevTotal;
        const di = idle - prevIdle;
        if (dt > 0) {
          this.cpuUsage = Math.min(100, Math.max(0, Math.round((dt - di) / dt * 100)));
        }
      }
      this.cpuPrev = cpu;
    }

    // 内存 / 交换
    const memTotal = mem.get('MemTotal') || 0;
    const memAvail = mem.get('MemAvailable') || mem.get('MemFree') || 0;
    if (memTotal > 0) {
      this.memUsage = Math.min(100, Math.round((memTotal - memAvail) / memTotal * 100));
      this.memUsed = this.fmtSize((memTotal - memAvail) * 1024);
      this.memTotal = this.fmtSize(memTotal * 1024);
    }
    const swapTotal = mem.get('SwapTotal') || 0;
    const swapFree = mem.get('SwapFree') || 0;
    if (swapTotal > 0) {
      this.swapUsage = Math.min(100, Math.round((swapTotal - swapFree) / swapTotal * 100));
      this.swapUsed = this.fmtSize((swapTotal - swapFree) * 1024);
      this.swapTotal = this.fmtSize(swapTotal * 1024);
    }

    // 网络速率（取第一个非 lo 接口）
    let iface = '';
    let rx = 0;
    let tx = 0;
    netRxTx.forEach((kv: number[], name: string): void => {
      if (name === 'lo' || iface !== '') {
        return;
      }
      iface = name;
      rx = kv[0];
      tx = kv[1];
    });
    if (iface !== '') {
      this.netIface = iface;
      const now = Date.now();
      const dt = (now - this.lastMonitorTick) / 1000;
      if (this.lastMonitorTick > 0 && dt > 0.5) {
        this.netDown = this.fmtRate(Math.max(0, (rx - this.netPrev.rx) / dt));
        this.netUp = this.fmtRate(Math.max(0, (tx - this.netPrev.tx) / dt));
      }
      this.lastMonitorTick = now;
      this.netPrev = new NetCounter(rx, tx);
    }

    this.diskList = disks.slice(0, 8);
    hilog.info(DOMAIN, 'meatcore', 'monitor parsed cpu=%{public}d mem=%{public}d swap=%{public}d disks=%{public}d net=%{public}s',
      this.cpuUsage, this.memUsage, this.swapUsage, this.diskList.length, this.netIface);
  }

  // ── SFTP 文件管理（双栏：目录树 + 文件列表）─────────────────────────────
  parseSftpList(txt: string): void {
    try {
      const arr = JSON.parse(txt) as object[];
      const list: SftpEntry[] = [];
      for (const item of arr) {
        const obj = item as Record<string, Object>;
        // Rust 侧 JSON 字段是下划线命名（is_dir），需显式读取
        const name = obj['name'] as string;
        const isDir = obj['is_dir'] as boolean;
        const size = obj['size'] as number;
        const mtime = obj['mtime'] as number;
        list.push(new SftpEntry(name, isDir, size, mtime));
      }
      list.sort((a: SftpEntry, b: SftpEntry): number => {
        if (a.isDir !== b.isDir) {
          return a.isDir ? -1 : 1;
        }
        return a.name < b.name ? -1 : 1;
      });
      // 更新目录树缓存（懒加载：只缓存目录列表）
      const dirsOnly = list.filter((e: SftpEntry): boolean => e.isDir);
      this.treeDirs.set(this.sftpPath, dirsOnly);
      this.rebuildTree();
      this.sftpEntries = list;
    } catch (e) {
      hilog.info(DOMAIN, 'meatcore', 'parseSftpList err: %{public}s', txt.substring(0, 100));
      this.sftpEntries = [];
    }
  }

  // 从缓存重建扁平树节点（展开的目录递归生成子节点）
  rebuildTree(): void {
    const nodes: SftpTreeNode[] = [];
    const walk = (path: string, depth: number): void => {
      const name = path === '/' ? '/' : path.substring(path.lastIndexOf('/') + 1);
      const dirs = this.treeDirs.get(path) || [];
      const expanded = this.treeExpanded.has(path);
      nodes.push(new SftpTreeNode(path, name, depth, expanded, dirs.length > 0));
      if (expanded) {
        for (const d of dirs) {
          const child = this.joinPath(path, d.name);
          walk(child, depth + 1);
        }
      }
    };
    // 确保根目录已加载
    if (!this.treeDirs.has('/')) {
      nodes.push(new SftpTreeNode('/', '/', 0, false, true));
    } else {
      walk('/', 0);
    }
    this.sftpTreeNodes = nodes;
  }

  // 单击目录树节点：展开/折叠（懒加载子目录）
  sftpTreeClick(node: SftpTreeNode): void {
    if (!node.hasChildren) {
      this.sftpTreeGoto(node.path);
      return;
    }
    if (this.treeExpanded.has(node.path)) {
      this.treeExpanded.delete(node.path);
      this.rebuildTree();
    } else {
      this.treeExpanded.add(node.path);
      // 懒加载：目录缓存未命中时发 list 请求（请求返回后走 parseSftpList → rebuildTree）
      if (!this.treeDirs.has(node.path)) {
        this.sftpListPath(node.path);
      } else {
        this.rebuildTree();
      }
    }
  }

  // 目录树导航：双击或点击叶子 → 右侧显示该目录内容
  sftpTreeGoto(path: string): void {
    this.sftpPath = path;
    if (!this.treeDirs.has(path)) {
      this.sftpListPath(path);
    } else {
      // 缓存命中：直接用缓存（含子目录），但文件列表仍需刷新
      this.sftpListPath(path);
    }
  }

  sftpList(): void {
    this.sftpListPath(this.sftpPath);
  }

  sftpListPath(path: string): void {
    if (!this.connected || this.sftpLoading) {
      return;
    }
    this.sftpLoading = true;
    testNapi.sftpList(this.sessionId, path);
  }

  sftpEnterDir(name: string): void {
    const p = this.joinPath(this.sftpPath, name);
    this.sftpPath = p;
    this.sftpList();
  }

  sftpGoUp(): void {
    if (this.sftpPath === '/' || this.sftpPath === '') {
      return;
    }
    const idx = this.sftpPath.lastIndexOf('/');
    this.sftpPath = idx <= 0 ? '/' : this.sftpPath.substring(0, idx);
    this.sftpList();
  }

  sftpOpenEntry(e: SftpEntry): void {
    if (e.isDir) {
      this.sftpEnterDir(e.name);
    } else {
      this.sftpTextPath = this.joinPath(this.sftpPath, e.name);
      this.sftpLoading = true;
      testNapi.sftpReadText(this.sessionId, this.sftpTextPath);
    }
  }

  joinPath(dir: string, name: string): string {
    if (dir === '/') {
      return '/' + name;
    }
    return dir + '/' + name;
  }

  sftpDelete(e: SftpEntry): void {
    const p = this.joinPath(this.sftpPath, e.name);
    testNapi.sftpRm(this.sessionId, p, e.isDir ? 1 : 0);
  }

  sftpMkdirAction(): void {
    testNapi.sftpMkdir(this.sessionId, this.joinPath(this.sftpPath, '新建文件夹'));
  }

  sftpSaveText(): void {
    testNapi.sftpWriteText(this.sessionId, this.sftpTextPath, this.sftpTextContent);
    this.showSftpTextEditor = false;
  }

  sftpFmtSize(size: number): string {
    if (size >= 1024 * 1024 * 1024) {
      return (size / (1024 * 1024 * 1024)).toFixed(1) + 'G';
    }
    if (size >= 1024 * 1024) {
      return (size / (1024 * 1024)).toFixed(1) + 'M';
    }
    if (size >= 1024) {
      return (size / 1024).toFixed(0) + 'K';
    }
    return size + 'B';
  }

  sftpFmtTime(t: number): string {
    if (t <= 0) {
      return '';
    }
    const d = new Date(t * 1000);
    const mm = (d.getMonth() + 1).toString().padStart(2, '0');
    const dd = d.getDate().toString().padStart(2, '0');
    const hh = d.getHours().toString().padStart(2, '0');
    const mi = d.getMinutes().toString().padStart(2, '0');
    return mm + '-' + dd + ' ' + hh + ':' + mi;
  }

  // YYYY-MM-DD HH:mm（文件列表"修改时间"列格式）
  fmtFullTime(t: number): string {
    if (t <= 0) {
      return '';
    }
    const d = new Date(t * 1000);
    const y = d.getFullYear().toString();
    const mm = (d.getMonth() + 1).toString().padStart(2, '0');
    const dd = d.getDate().toString().padStart(2, '0');
    const hh = d.getHours().toString().padStart(2, '0');
    const mi = d.getMinutes().toString().padStart(2, '0');
    return y + '-' + mm + '-' + dd + ' ' + hh + ':' + mi;
  }

  // ── 新布局交互（顶栏命令 / 选择 / 剪贴板 / 会话切换）──────────────────
  // 顶部命令输入框 → 发送到终端（回车 / 发送按钮）
  sendCommand(): void {
    if (!this.connected) {
      promptAction.showToast({ message: '未连接，无法发送命令' });
      return;
    }
    const cmd = this.cmdInput;
    if (cmd.trim().length === 0) {
      return;
    }
    testNapi.writeInput(this.sessionId, this.strBytes(cmd + '\n'));
    this.cmdInput = '';
    hilog.info(DOMAIN, 'meatcore', 'sendCommand: %{public}s', cmd);
  }

  // 顶栏 ^ 折叠/展开终端面板
  toggleTerminal(): void {
    this.showTerminal = !this.showTerminal;
    if (this.showTerminal && this.connected) {
      setTimeout((): void => {
        this.getUIContext().getFocusController().requestFocus('terminal_area');
      }, 200);
    }
  }

  // "所有会话"菜单：点击会话直接连接（已连接则切换）
  connectToSession(item: SessionItem): void {
    if (this.connected && this.host === item.host && this.port === item.port) {
      return;
    }
    this.host = item.host;
    this.port = item.port;
    this.user = item.user;
    this.password = item.password;
    if (this.connected) {
      this.disconnect();
      setTimeout((): void => {
        this.connect();
      }, 600);
    } else {
      this.connect();
    }
  }

  toggleSelect(name: string): void {
    const idx = this.selectedNames.indexOf(name);
    if (idx >= 0) {
      this.selectedNames = this.selectedNames.filter((n: string): boolean => n !== name);
    } else {
      this.selectedNames = this.selectedNames.concat(name);
    }
  }

  toggleSelectAll(): void {
    if (this.selectedNames.length === this.sftpEntries.length && this.sftpEntries.length > 0) {
      this.selectedNames = [];
    } else {
      this.selectedNames = this.sftpEntries.map((e: SftpEntry): string => e.name);
    }
  }

  // 复制：有选中项复制其绝对路径，否则复制当前目录路径
  copySelected(): void {
    if (!this.connected) {
      return;
    }
    const paths = this.selectedNames.length > 0
      ? this.selectedNames.map((n: string): string => this.joinPath(this.sftpPath, n))
      : [this.sftpPath];
    try {
      const data = pasteboard.createPlainTextData(paths.join('\n'));
      pasteboard.getSystemPasteboard().setData(data).then((): void => {
        promptAction.showToast({ message: '已复制 ' + paths.length + ' 个路径' });
      }).catch((): void => {
      });
    } catch (e) {
      promptAction.showToast({ message: '复制失败' });
    }
  }

  // 粘贴：读取剪贴板文本预览（粘贴为文件/上传后续实现）
  pasteAction(): void {
    try {
      pasteboard.getSystemPasteboard().getData().then((data: pasteboard.PasteData): void => {
        const text = data.getPrimaryText();
        promptAction.showToast({
          message: text && text.length > 0 ? '剪贴板: ' + text.substring(0, 30) : '剪贴板为空'
        });
      }).catch((): void => {
      });
    } catch (e) {
    }
  }

  uploadAction(): void {
    promptAction.showToast({ message: '上传功能开发中（后续接入文件选择器）' });
  }

  deleteSelected(): void {
    if (this.selectedNames.length === 0) {
      return;
    }
    for (const n of this.selectedNames) {
      const e = this.sftpEntries.find((x: SftpEntry): boolean => x.name === n);
      if (e) {
        testNapi.sftpRm(this.sessionId, this.joinPath(this.sftpPath, n), e.isDir ? 1 : 0);
      }
    }
    this.selectedNames = [];
  }

  fmtSize(bytes: number): string {
    if (bytes >= 1024 * 1024 * 1024) {
      return (bytes / (1024 * 1024 * 1024)).toFixed(1) + 'G';
    }
    if (bytes >= 1024 * 1024) {
      return (bytes / (1024 * 1024)).toFixed(1) + 'M';
    }
    if (bytes >= 1024) {
      return (bytes / 1024).toFixed(0) + 'K';
    }
    return bytes + 'B';
  }

  fmtRate(bps: number): string {
    if (bps >= 1024 * 1024) {
      return (bps / (1024 * 1024)).toFixed(1) + ' MB/s';
    }
    if (bps >= 1024) {
      return (bps / 1024).toFixed(1) + ' KB/s';
    }
    return bps.toFixed(0) + ' B/s';
  }

  parseScreen(data: Uint8Array): ScreenFrame {
    const f = new ScreenFrame();
    const dv = new DataView(data.buffer, data.byteOffset, data.byteLength);
    let off = 0;
    f.rows = dv.getUint32(off, true);
    off += 4;
    f.cols = dv.getUint32(off, true);
    off += 4;
    f.cursorRow = dv.getUint32(off, true);
    off += 4;
    f.cursorChar = dv.getUint32(off, true);
    off += 4;
    f.isAlt = data[off];
    off += 1;
    for (let r = 0; r < f.rows; r++) {
      const lineLen = dv.getUint16(off, true);
      off += 2;
      const lineEnd = off + lineLen;
      const segCount = data[off];
      off += 1;
      const segs: ScreenSegment[] = [];
      let lineText = '';
      for (let i = 0; i < segCount && off < lineEnd; i++) {
        const fgCode = dv.getUint16(off, true);
        const bgCode = dv.getUint16(off + 2, true);
        const flags = data[off + 4];
        const textLen = dv.getUint16(off + 5, true);
        off += 7;
        let fg = '';
        let bg = '';
        if (fgCode === 257) {
          const r = data[off];
          const g = data[off + 1];
          const b = data[off + 2];
          off += 3;
          fg = '#' + [r, g, b].map((x: number): string => x.toString(16).padStart(2, '0')).join('');
        } else if (fgCode > 0) {
          fg = idxToColor(fgCode - 1);
        }
        if (bgCode === 257) {
          const r = data[off];
          const g = data[off + 1];
          const b = data[off + 2];
          off += 3;
          bg = '#' + [r, g, b].map((x: number): string => x.toString(16).padStart(2, '0')).join('');
        } else if (bgCode > 0) {
          bg = idxToColor(bgCode - 1);
        }
        const sub = data.subarray(off, off + textLen);
        off += textLen;
        const text = this.decoder.decodeToString(sub);
        segs.push(new ScreenSegment(fg, bg, (flags & 1) !== 0, text));
        lineText += text;
      }
      off = lineEnd;
      f.segs.push(segs);
      f.lines.push(lineText);
    }
    return f;
  }

  draw(): void {
    const ctx = this.context;
    ctx.fillStyle = COL_BG;
    ctx.fillRect(0, 0, this.canvasW, this.canvasH);
    ctx.font = '16px monospace';
    ctx.textBaseline = 'top';
    ctx.fillStyle = COL_FG;

    const segsAll = this.frame.segs;
    for (let r = 0; r < segsAll.length; r++) {
      const segs = segsAll[r];
      let x = 4;
      const y = r * this.cellH + 2;
      for (const seg of segs) {
        // 背景色（先画背景再画字）
        if (seg.bg.length > 0) {
          const w = ctx.measureText(seg.text).width;
          ctx.fillStyle = seg.bg;
          ctx.fillRect(x, y, w, this.cellH);
        }
        ctx.fillStyle = seg.fg.length > 0 ? seg.fg : COL_FG;
        if (seg.bold) {
          ctx.font = 'bold 16px monospace';
        } else {
          ctx.font = '16px monospace';
        }
        ctx.fillText(seg.text, x, y);
        x += ctx.measureText(seg.text).width;
      }
    }

    if (this.connected && this.cursorVisible && this.frame.cursorRow < this.frame.lines.length) {
      const curLine = this.frame.lines[this.frame.cursorRow];
      const sub = curLine.substring(0, this.frame.cursorChar);
      const cx = ctx.measureText(sub).width + 4;
      const cy = this.frame.cursorRow * this.cellH + 2;
      ctx.fillStyle = COL_FG;
      ctx.fillRect(cx, cy, this.cellW, this.cellH);
      ctx.fillStyle = COL_BG;
      if (this.frame.cursorChar < curLine.length) {
        ctx.fillText(curLine.charAt(this.frame.cursorChar), cx + 1, cy + 1);
      }
    }

    // 未连接且无内容时显示提示，避免纯黑屏被误认为"窗口关闭"
    if (!this.connected && this.frame.lines.every((l: string): boolean => l.trim().length === 0)) {
      ctx.fillStyle = '#5A5A6A';
      const hint = '未连接 · 点击左侧会话或「＋ 新建会话」开始';
      ctx.fillText(hint, 12, this.canvasH / 2 - 8);
    }
  }

  strBytes(s: string): Uint8Array {
    return this.encoder.encodeInto(s);
  }

  encodeKey(e: KeyEvent): Uint8Array {
    const kc = e.keyCode;
    // Ctrl 组合：Ctrl+A-Z → 控制码 1-26
    if (this.ctrlDown) {
      if (kc >= KeyCode.KEYCODE_A && kc <= KeyCode.KEYCODE_Z) {
        return new Uint8Array([kc - KeyCode.KEYCODE_A + 1]);
      }
      return new Uint8Array([]);
    }
    // 数字键 0-9（shift 上档标点）
    if (kc >= KeyCode.KEYCODE_0 && kc <= KeyCode.KEYCODE_9) {
      const lower = '0123456789';
      const upper = ')!@#$%^&*(';
      const idx = kc - KeyCode.KEYCODE_0;
      return this.strBytes(this.shiftDown ? upper.charAt(idx) : lower.charAt(idx));
    }
    // 字母键 A-Z
    if (kc >= KeyCode.KEYCODE_A && kc <= KeyCode.KEYCODE_Z) {
      const base = String.fromCharCode(97 + (kc - KeyCode.KEYCODE_A));
      return this.strBytes(this.shiftDown ? base.toUpperCase() : base);
    }
    // 标点与特殊键
    switch (kc) {
      case KeyCode.KEYCODE_SPACE:
        return new Uint8Array([32]);
      case KeyCode.KEYCODE_GRAVE:
        return this.strBytes(this.shiftDown ? '~' : '`');
      case KeyCode.KEYCODE_MINUS:
        return this.strBytes(this.shiftDown ? '_' : '-');
      case KeyCode.KEYCODE_EQUALS:
        return this.strBytes(this.shiftDown ? '+' : '=');
      case KeyCode.KEYCODE_LEFT_BRACKET:
        return this.strBytes(this.shiftDown ? '{' : '[');
      case KeyCode.KEYCODE_RIGHT_BRACKET:
        return this.strBytes(this.shiftDown ? '}' : ']');
      case KeyCode.KEYCODE_BACKSLASH:
        return this.strBytes(this.shiftDown ? '|' : '\\');
      case KeyCode.KEYCODE_SEMICOLON:
        return this.strBytes(this.shiftDown ? ':' : ';');
      case KeyCode.KEYCODE_APOSTROPHE:
        return this.strBytes(this.shiftDown ? '"' : "'");
      case KeyCode.KEYCODE_COMMA:
        return this.strBytes(this.shiftDown ? '<' : ',');
      case KeyCode.KEYCODE_PERIOD:
        return this.strBytes(this.shiftDown ? '>' : '.');
      case KeyCode.KEYCODE_SLASH:
        return this.strBytes(this.shiftDown ? '?' : '/');
      case KeyCode.KEYCODE_AT:
        return this.strBytes('@');
      case KeyCode.KEYCODE_PLUS:
        return this.strBytes('+');
      case KeyCode.KEYCODE_ENTER:
        return new Uint8Array([13]);
      case KeyCode.KEYCODE_DEL:
        return new Uint8Array([127]);
      case KeyCode.KEYCODE_TAB:
        return new Uint8Array([9]);
      case KeyCode.KEYCODE_ESCAPE:
        return new Uint8Array([27]);
      case KeyCode.KEYCODE_DPAD_UP:
        return this.strBytes('\x1b[A');
      case KeyCode.KEYCODE_DPAD_DOWN:
        return this.strBytes('\x1b[B');
      case KeyCode.KEYCODE_DPAD_RIGHT:
        return this.strBytes('\x1b[C');
      case KeyCode.KEYCODE_DPAD_LEFT:
        return this.strBytes('\x1b[D');
      case KeyCode.KEYCODE_MOVE_HOME:
        return this.strBytes('\x1b[H');
      case KeyCode.KEYCODE_MOVE_END:
        return this.strBytes('\x1b[F');
      case KeyCode.KEYCODE_PAGE_UP:
        return this.strBytes('\x1b[5~');
      case KeyCode.KEYCODE_PAGE_DOWN:
        return this.strBytes('\x1b[6~');
      case KeyCode.KEYCODE_INSERT:
        return this.strBytes('\x1b[2~');
      case KeyCode.KEYCODE_FORWARD_DEL:
        return this.strBytes('\x1b[3~');
      default:
        break;
    }
    return new Uint8Array([]);
  }

  onKey(e: KeyEvent): void {
    hilog.info(DOMAIN, 'meatcore', 'key type=%{public}d code=%{public}d text=%{public}s ctrl=%{public}d shift=%{public}d',
      e.type, e.keyCode, e.keyText, this.ctrlDown ? 1 : 0, this.shiftDown ? 1 : 0);
    if (e.keyCode === KeyCode.KEYCODE_CTRL_LEFT || e.keyCode === KeyCode.KEYCODE_CTRL_RIGHT) {
      this.ctrlDown = (e.type === KeyType.Down);
      this.lastCtrlTime = Date.now();
      return;
    }
    if (e.keyCode === KeyCode.KEYCODE_SHIFT_LEFT || e.keyCode === KeyCode.KEYCODE_SHIFT_RIGHT) {
      this.shiftDown = (e.type === KeyType.Down);
      this.lastShiftTime = Date.now();
      return;
    }
    if (e.type !== KeyType.Down || !this.connected) {
      return;
    }
    const bytes = this.encodeKey(e);
    hilog.info(DOMAIN, 'meatcore', 'key code=%{public}d bytes=%{public}d', e.keyCode, bytes.length);
    if (bytes.length > 0) {
      testNapi.writeInput(this.sessionId, bytes);
    }
  }

  connect(): void {
    if (this.connected) {
      return;
    }
    this.sessionId = Date.now() % 1000000;
    this.frame = new ScreenFrame();
    this.status = '连接中...';
    this.tabName = this.user + '@' + this.host;
    const rc = testNapi.createSession(this.sessionId, this.host, parseInt(this.port), this.user, this.password);
    hilog.info(DOMAIN, 'meatcore', 'createSession rc=%{public}d', rc);
  }

  disconnect(): void {
    if (!this.connected) {
      return;
    }
    testNapi.disconnect(this.sessionId);
    this.monitoring = false;
    if (this.monitorTimer !== -1) {
      clearInterval(this.monitorTimer);
      this.monitorTimer = -1;
    }
    this.status = '断开中...';
  }

  onTerminalResize(): void {
    if (!this.connected) {
      return;
    }
    const cols = Math.max(20, Math.floor((this.canvasW - 8) / this.cellW));
    const rows = Math.max(8, Math.floor((this.canvasH - 4) / this.cellH));
    const now = Date.now();
    if (now - this.lastResize < 300) {
      return;
    }
    this.lastResize = now;
    testNapi.resizeTerminal(this.sessionId, cols, rows);
  }

  // ── 三栏区域：左会话栏 / 中终端+SFTP / 右监控 ──────────────────────────

  // 左栏：快速连接 + 会话列表
  @Builder
  sidebar() {
    Column() {
      Row() {
        Text('快速连接')
          .fontSize(15)
          .fontColor(COL_FG)
          .layoutWeight(1)
        Text('<')
          .fontSize(14)
          .fontColor(COL_FG_DIM)
      }
      .width('100%')
      .padding(12)

      Button('＋ 新建会话')
        .width('90%')
        .height(36)
        .fontSize(14)
        .backgroundColor(COL_ACCENT)
        .fontColor(Color.White)
        .onClick((): void => {
          this.showConnectDialog = true;
        })

      TextInput({ placeholder: '按名称或主机搜索...' })
        .width('90%')
        .height(34)
        .margin({ top: 8 })
        .backgroundColor(COL_PANEL)
        .fontColor(COL_FG)
        .focusable(false)

      Scroll() {
        Column() {
          this.sessionGroup('我的服务器')
        }
        .width('100%')
        .padding(8)
        .alignItems(HorizontalAlign.Start)
      }
      .layoutWeight(1)
      .width('100%')
    }
    .width(200)
    .height('100%')
    .backgroundColor(COL_SIDEBAR)
  }

  @Builder
  sessionGroup(group: string) {
    Column() {
      Text(group)
        .fontSize(12)
        .fontColor(COL_FG_DIM)
        .width('100%')
        .padding({ left: 8, top: 10, bottom: 4 })
      if (this.sessions.filter((s: SessionItem): boolean => s.group === group).length === 0) {
        Text('暂无会话，连接后自动保存')
          .fontSize(12)
          .fontColor(COL_FG_DIM)
          .width('100%')
          .padding({ left: 12, top: 6 })
      }
      ForEach(this.sessions.filter((s: SessionItem): boolean => s.group === group), (item: SessionItem) => {
        Row() {
          Text('▸')
            .fontSize(12)
            .fontColor(COL_FG_DIM)
          Text(item.name)
            .fontSize(13)
            .fontColor(COL_FG)
            .layoutWeight(1)
            .margin({ left: 6 })
        }
        .width('100%')
        .height(30)
        .padding({ left: 12, right: 8 })
        .onClick((): void => {
          this.fillFromSession(item);
        })
        .gesture(LongPressGesture()
          .onAction((): void => {
            this.deleteSession(item);
            hilog.info(DOMAIN, 'meatcore', 'deleted session %{public}s', item.host);
          }))
      }, (item: SessionItem): string => item.name + item.host + item.port)
    }
    .width('100%')
  }

  // ── 文件管理（SFTP）：meatshell 风格 顶栏 + 路径工具栏 + 左右分栏 ──

  // 顶部操作栏：快捷下拉 | 命令输入框 | 折叠箭头 | 所有会话下拉 | 发送
  @Builder
  topBar() {
    Row() {
      // 快捷下拉
      Text('快捷 ▾')
        .fontSize(13)
        .fontColor(COL_FG)
        .padding({ left: 12, right: 12 })
        .height(32)
        .borderRadius(6)
        .backgroundColor(COL_PANEL)
        .hoverEffect(HoverEffect.None)
        .bindMenu(this.quickMenu, { placement: Placement.BottomLeft })
      // 命令输入框（回车发送）
      TextInput({ text: this.cmdInput, placeholder: '输入命令，回车发送' })
        .layoutWeight(1)
        .height(34)
        .margin({ left: 8 })
        .backgroundColor(COL_PANEL)
        .fontColor(COL_FG)
        .placeholderColor(COL_FG_DIM)
        .caretColor(COL_ACCENT)
        .onChange((v: string): void => {
          this.cmdInput = v;
        })
        .onSubmit((enterKey: EnterKeyType, event: SubmitEvent): void => {
          this.sendCommand();
        })
        .onFocus((): void => {
          this.cmdFocused = true;
        })
        .onBlur((): void => {
          this.cmdFocused = false;
        })
      // 折叠/展开终端面板
      Text(this.showTerminal ? '⌄' : '^')
        .fontSize(16)
        .fontColor(COL_FG_DIM)
        .width(32)
        .textAlign(TextAlign.Center)
        .hoverEffect(HoverEffect.None)
        .onClick((): void => {
          this.toggleTerminal();
        })
      // 所有会话下拉
      Text('所有会话 ▾')
        .fontSize(13)
        .fontColor(COL_FG)
        .padding({ left: 10, right: 10 })
        .height(32)
        .borderRadius(6)
        .backgroundColor(COL_PANEL)
        .margin({ left: 4 })
        .hoverEffect(HoverEffect.None)
        .bindMenu(this.sessionsMenu, { placement: Placement.BottomRight })
      // 发送按钮
      Button('发送')
        .height(32)
        .fontSize(13)
        .backgroundColor(COL_ACCENT)
        .fontColor(Color.White)
        .margin({ left: 8 })
        .onClick((): void => {
          this.sendCommand();
        })
    }
    .width('100%')
    .height(46)
    .padding({ left: 10, right: 10 })
    .backgroundColor(COL_SIDEBAR)
    .alignItems(VerticalAlign.Center)
    .border({ width: { bottom: 1 }, color: COL_BORDER })
  }

  // 终端面板（顶栏 ^ 控制显示）
  @Builder
  terminalPanel() {
    Column() {
      Row() {
        Text('终端')
          .fontSize(11)
          .fontColor(COL_FG_DIM)
        Blank()
        Text(this.status)
          .fontSize(11)
          .fontColor(COL_FG_DIM)
          .margin({ right: 8 })
      }
      .width('100%')
      .height(22)
      .padding({ left: 10 })
      .backgroundColor(COL_PANEL)
      .alignItems(VerticalAlign.Center)
      Stack() {
        Canvas(this.context)
          .width('100%')
          .height('100%')
          .backgroundColor(COL_BG)
          .onReady((): void => {
            this.cellW = this.context.measureText('M').width;
            this.cellH = 20;
            this.draw();
          })
          .onAreaChange((oldValue: Area, newValue: Area): void => {
            this.canvasW = newValue.width as number;
            this.canvasH = newValue.height as number;
            this.draw();
            this.onTerminalResize();
          })
        // 透明键盘接收层：Text 是官方支持焦点控制的组件，能可靠触发 onKeyPreIme
        Text('')
          .width('100%')
          .height('100%')
          .focusable(true)
          .defaultFocus(true)
          .id('terminal_area')
          .onKeyPreIme((e: KeyEvent): boolean => {
            this.onKey(e);
            return true;
          })
      }
      .width('100%')
      .layoutWeight(1)
    }
    .width('100%')
    .height('36%')
    .backgroundColor(COL_BG)
    .border({ width: { bottom: 1 }, color: COL_BORDER })
  }

  // 路径与工具栏：Files/Tunnels 标签 + 路径 + 工具按钮组
  @Builder
  pathToolbar() {
    Row() {
      Text('Files')
        .fontSize(13)
        .fontColor(this.activeTab === 0 ? Color.White : COL_FG_DIM)
        .padding({ left: 12, right: 12, top: 5, bottom: 5 })
        .borderRadius(6)
        .backgroundColor(this.activeTab === 0 ? COL_ACCENT : Color.Transparent)
        .hoverEffect(HoverEffect.None)
        .onClick((): void => {
          this.activeTab = 0;
        })
      Text('Tunnels')
        .fontSize(13)
        .fontColor(this.activeTab === 1 ? Color.White : COL_FG_DIM)
        .padding({ left: 12, right: 12, top: 5, bottom: 5 })
        .borderRadius(6)
        .backgroundColor(this.activeTab === 1 ? COL_ACCENT : Color.Transparent)
        .margin({ left: 6 })
        .hoverEffect(HoverEffect.None)
        .onClick((): void => {
          this.activeTab = 1;
        })
      // 路径面包屑
      Text(this.sftpPath)
        .fontSize(12)
        .fontColor(COL_FG)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .layoutWeight(1)
        .margin({ left: 10 })
      // 复制
      Text('⧉')
        .fontSize(15)
        .fontColor(COL_FG_DIM)
        .width(30)
        .textAlign(TextAlign.Center)
        .hoverEffect(HoverEffect.None)
        .onClick((): void => {
          this.copySelected();
        })
      // 粘贴
      Text('📋')
        .fontSize(14)
        .fontColor(COL_FG_DIM)
        .width(30)
        .textAlign(TextAlign.Center)
        .hoverEffect(HoverEffect.None)
        .onClick((): void => {
          this.pasteAction();
        })
      // 返回上一级
      Text('↑')
        .fontSize(15)
        .fontColor(COL_FG_DIM)
        .width(30)
        .textAlign(TextAlign.Center)
        .hoverEffect(HoverEffect.None)
        .onClick((): void => {
          this.sftpGoUp();
        })
      // 上传（主色调按钮）
      Button('上传')
        .height(28)
        .fontSize(12)
        .backgroundColor(COL_ACCENT)
        .fontColor(Color.White)
        .margin({ left: 2 })
        .onClick((): void => {
          this.uploadAction();
        })
      // 刷新
      Text('⟳')
        .fontSize(15)
        .fontColor(COL_FG_DIM)
        .width(30)
        .textAlign(TextAlign.Center)
        .margin({ left: 2 })
        .hoverEffect(HoverEffect.None)
        .onClick((): void => {
          this.sftpList();
        })
      // 更多操作
      Text('▾')
        .fontSize(15)
        .fontColor(COL_FG_DIM)
        .width(30)
        .textAlign(TextAlign.Center)
        .hoverEffect(HoverEffect.None)
        .bindMenu(this.moreMenu, { placement: Placement.BottomRight })
    }
    .width('100%')
    .height(40)
    .padding({ left: 8, right: 8 })
    .backgroundColor(COL_SIDEBAR)
    .alignItems(VerticalAlign.Center)
    .border({ width: { bottom: 1 }, color: COL_BORDER })
  }

  // 左侧目录树
  @Builder
  treePanel() {
    Column() {
      Text('目录树')
        .fontSize(12)
        .fontColor(COL_FG_DIM)
        .width('100%')
        .padding({ left: 12, top: 8, bottom: 6 })
      if (this.sftpTreeNodes.length === 0) {
        Text(this.connected ? '加载中...' : '连接后自动加载')
          .fontSize(12)
          .fontColor(COL_FG_DIM)
          .padding({ left: 12, top: 6 })
      } else {
        List({ space: 0 }) {
          ForEach(this.sftpTreeNodes, (node: SftpTreeNode) => {
            ListItem() {
              Row() {
                // 层级缩进
                Row().width(node.depth * 16)
                Text(node.hasChildren ? (node.expanded ? '▼' : '▶') : '·')
                  .fontSize(10)
                  .fontColor(COL_ACCENT)
                  .width(14)
                Text('📁')
                  .fontSize(12)
                  .margin({ left: 2, right: 6 })
                Text(node.name)
                  .fontSize(12)
                  .fontColor(node.path === this.sftpPath ? Color.White : COL_FG)
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .layoutWeight(1)
              }
              .width('100%')
              .height(28)
              .padding({ left: 6, right: 6 })
              .borderRadius(4)
              .backgroundColor(node.path === this.sftpPath
                ? '#5c6bc033'
                : (this.hoveredTree === node.path ? COL_PANEL : Color.Transparent))
              .hoverEffect(HoverEffect.None)
              .onHover((isHover: boolean): void => {
                this.hoveredTree = isHover ? node.path : '';
              })
              .gesture(TapGesture({ count: 1 })
                .onAction((): void => {
                  this.sftpTreeClick(node);
                }))
              .gesture(TapGesture({ count: 2 })
                .onAction((): void => {
                  this.sftpTreeGoto(node.path);
                }))
            }
          }, (node: SftpTreeNode): string => node.path)
        }
        .layoutWeight(1)
        .width('100%')
        .scrollBar(BarState.Off)
      }
      // 底部当前绝对路径
      Row() {
        Text(this.sftpPath)
          .fontSize(11)
          .fontColor(COL_FG_DIM)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)
      }
      .width('100%')
      .height(28)
      .padding({ left: 10, right: 10 })
      .backgroundColor(COL_SIDEBAR)
      .border({ width: { top: 1 }, color: COL_BORDER })
      .alignItems(VerticalAlign.Center)
    }
    .width(240)
    .height('100%')
    .backgroundColor('#222226')
    .border({ width: { right: 1 }, color: COL_BORDER })
  }

  // 右侧文件列表
  @Builder
  filePanel() {
    Column() {
      if (this.activeTab === 0) {
        // ── Files ──
        // 表头：全选 + 名称 / 大小 / 修改时间
        Row() {
          Text(this.selectedNames.length === this.sftpEntries.length && this.sftpEntries.length > 0 ? '☑' : '☐')
            .fontSize(14)
            .fontColor(COL_ACCENT)
            .width(26)
            .hoverEffect(HoverEffect.None)
            .onClick((): void => {
              this.toggleSelectAll();
            })
          Text('名称')
            .fontSize(12)
            .fontColor(COL_FG_DIM)
            .layoutWeight(1)
          Text('大小')
            .fontSize(12)
            .fontColor(COL_FG_DIM)
            .width(70)
            .textAlign(TextAlign.End)
          Text('修改时间')
            .fontSize(12)
            .fontColor(COL_FG_DIM)
            .width(130)
            .textAlign(TextAlign.End)
        }
        .width('100%')
        .height(32)
        .padding({ left: 10, right: 12 })
        .backgroundColor('#2a2a2e')
        .alignItems(VerticalAlign.Center)
        .border({ width: { bottom: 1 }, color: COL_BORDER })

        if (this.sftpEntries.length === 0 && !this.sftpLoading) {
          Column() {
            Text(this.connected ? '目录为空或加载失败' : '连接后自动加载文件')
              .fontSize(13)
              .fontColor(COL_FG_DIM)
          }
          .layoutWeight(1)
          .width('100%')
          .justifyContent(FlexAlign.Center)
        } else {
          List() {
            ForEach(this.sftpEntries, (e: SftpEntry) => {
              ListItem() {
                Row() {
                  Text(this.selectedNames.indexOf(e.name) >= 0 ? '☑' : '☐')
                    .fontSize(14)
                    .fontColor(COL_ACCENT)
                    .width(26)
                  Text(e.isDir ? '📁' : '📄')
                    .fontSize(13)
                    .margin({ right: 8 })
                  Text(e.name)
                    .fontSize(13)
                    .fontColor(this.selectedNames.indexOf(e.name) >= 0 ? Color.White : COL_FG)
                    .layoutWeight(1)
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                  Text(e.isDir ? '-' : this.sftpFmtSize(e.size))
                    .fontSize(12)
                    .fontColor(COL_FG_DIM)
                    .width(70)
                    .textAlign(TextAlign.End)
                  Text(this.fmtFullTime(e.mtime))
                    .fontSize(12)
                    .fontColor(COL_FG_DIM)
                    .width(130)
                    .textAlign(TextAlign.End)
                }
                .width('100%')
                .height(34)
                .padding({ left: 10, right: 12 })
                .backgroundColor(this.selectedNames.indexOf(e.name) >= 0
                  ? '#5c6bc02e'
                  : (this.hoveredName === e.name ? COL_PANEL : Color.Transparent))
                .hoverEffect(HoverEffect.None)
                .onHover((isHover: boolean): void => {
                  this.hoveredName = isHover ? e.name : '';
                })
                // 单击选中，双击进入文件夹/打开文件，长按删除
                .gesture(TapGesture({ count: 1 })
                  .onAction((): void => {
                    this.toggleSelect(e.name);
                  }))
                .gesture(TapGesture({ count: 2 })
                  .onAction((): void => {
                    this.sftpOpenEntry(e);
                  }))
                .gesture(LongPressGesture()
                  .onAction((): void => {
                    this.sftpDelete(e);
                    this.toggleSelect(e.name);
                  }))
              }
            }, (e: SftpEntry): string => e.name)
          }
          .layoutWeight(1)
          .width('100%')
          .scrollBar(BarState.Off)
        }
      } else {
        // ── Tunnels 占位 ──
        Column() {
          Text('隧道功能开发中')
            .fontSize(13)
            .fontColor(COL_FG_DIM)
        }
        .layoutWeight(1)
        .width('100%')
        .justifyContent(FlexAlign.Center)
      }
    }
    .layoutWeight(1)
    .height('100%')
    .backgroundColor(COL_BG)
  }

  // ── 下拉菜单 ─────────────────────────────────────────────────────────
  @Builder
  quickMenu() {
    Menu() {
      MenuItem({ content: '＋ 新建连接' })
        .onClick((): void => {
          this.showConnectDialog = true;
        })
      MenuItem({ content: '断开连接' })
        .onClick((): void => {
          this.disconnect();
        })
      MenuItem({ content: '系统监控' })
        .onClick((): void => {
          this.showMonitor = true;
        })
      MenuItem({ content: '刷新目录' })
        .onClick((): void => {
          this.sftpList();
        })
    }
  }

  @Builder
  sessionsMenu() {
    Menu() {
      if (this.sessions.length === 0) {
        MenuItem({ content: '暂无会话，连接后自动保存' })
          .enabled(false)
      }
      ForEach(this.sessions, (item: SessionItem) => {
        MenuItem({ content: item.name + (this.tabName === item.name ? '  ●' : '') })
          .onClick((): void => {
            this.connectToSession(item);
          })
      }, (item: SessionItem): string => item.name + item.host + item.port)
      MenuItem({ content: '＋ 新建会话' })
        .onClick((): void => {
          this.showConnectDialog = true;
        })
    }
  }

  @Builder
  moreMenu() {
    Menu() {
      MenuItem({ content: '新建文件夹' })
        .onClick((): void => {
          this.sftpMkdirAction();
        })
      MenuItem({ content: this.selectedNames.length > 0
        ? '删除选中 (' + this.selectedNames.length + ')'
        : '删除选中' })
        .onClick((): void => {
          this.deleteSelected();
        })
    }
  }

  // 中间区：服务器标签页 + 终端（可折叠）+ 文件管理（新 SFTP UI）
  @Builder
  mainArea() {
    Column() {
      // 服务器标签页：名称 + 状态灯（绿=已连接/红=未连接）+ x 关闭
      Row() {
        Row() {
          Circle({ width: 8, height: 8 })
            .fill(this.connected ? COL_GREEN : COL_RED)
            .margin({ right: 8 })
          Text(this.tabName.length > 0 ? this.tabName : '未连接')
            .fontSize(13)
            .fontColor(COL_FG)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)
          Text('✕')
            .fontSize(14)
            .fontColor(COL_FG_DIM)
            .padding({ left: 8, right: 2 })
            .onClick((): void => {
              this.disconnect();
            })
        }
        .width('auto')
        .constraintSize({ maxWidth: '80%' })
        .height(32)
        .padding({ left: 12, right: 10 })
        .backgroundColor('#2A2F3A')
        .borderRadius({ topLeft: 8, topRight: 8 })
        .alignItems(VerticalAlign.Center)
        .margin({ left: 10, top: 6 })
        Blank()
        Text(this.status)
          .fontSize(12)
          .fontColor(COL_FG_DIM)
          .margin({ right: 10 })
      }
      .width('100%')
      .backgroundColor(COL_PANEL)

      // 终端（顶栏 ^ 控制折叠/展开）
      if (this.showTerminal) {
        this.terminalPanel()
      }

      // 文件管理（SFTP）：顶部操作栏 + 路径工具栏 + 左右分栏
      Column() {
        this.topBar()
        this.pathToolbar()
        Row() {
          this.treePanel()
          this.filePanel()
        }
        .width('100%')
        .layoutWeight(1)
      }
      .layoutWeight(1)
      .width('100%')
    }
    .layoutWeight(1)
    .height('100%')
    .backgroundColor(COL_BG)
  }

  // 系统监控对话框（快捷菜单 → 系统监控）
  @Builder
  monitorDialog() {
    Column() {
      Column() {
        Row() {
          Text('系统监控')
            .fontSize(15)
            .fontColor(COL_FG)
            .layoutWeight(1)
          Text('✕')
            .fontSize(16)
            .fontColor(COL_FG_DIM)
            .onClick((): void => {
              this.showMonitor = false;
            })
        }
        .width('100%')

        Text(this.host)
          .fontSize(12)
          .fontColor(COL_FG_DIM)
          .width('100%')
          .padding({ top: 4, bottom: 4 })
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })

        // CPU / 内存 / 交换：专用 @Builder 内部直接引用 @State，
        // 避免传参 @Builder 的状态快照问题（@State 变化不触发重渲染）
        this.cpuRow()
        this.memRow()
        this.swapRow()

        Divider().color(COL_BORDER).margin({ top: 8, bottom: 4 })

        // 网络
        Column() {
          Row() {
            Text('网络 ' + this.netIface)
              .fontSize(12)
              .fontColor(COL_FG)
              .layoutWeight(1)
          }
          .width('100%')
          Text('↑ ' + this.netUp + '   ↓ ' + this.netDown)
            .fontSize(12)
            .fontColor(COL_FG_DIM)
            .width('100%')
            .margin({ top: 4 })
        }
        .width('100%')
        .padding({ left: 12, right: 12 })

        Divider().color(COL_BORDER).margin({ top: 8, bottom: 4 })

        Text('磁盘')
          .fontSize(12)
          .fontColor(COL_FG)
          .width('100%')
          .padding({ left: 12, bottom: 4 })
        if (this.diskList.length === 0) {
          Text('采集磁盘中...')
            .fontSize(12)
            .fontColor(COL_FG_DIM)
            .width('100%')
            .padding({ left: 12, top: 3, bottom: 3 })
        }
        ForEach(this.diskList, (d: DiskInfo) => {
          this.diskRow(d.path, d.avail + ' / ' + d.size)
        }, (d: DiskInfo): string => d.path)
      }
      .padding(16)
      .width(340)
      .backgroundColor(COL_SIDEBAR)
      .borderRadius(12)
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .height('100%')
    .justifyContent(FlexAlign.Center)
    .backgroundColor('#00000088')
  }

  // 右栏：系统监控面板
  @Builder
  monitorPanel() {
    Column() {
      Row() {
        Text('运行状态')
          .fontSize(15)
          .fontColor(COL_FG)
          .layoutWeight(1)
        Text('>')
          .fontSize(14)
          .fontColor(COL_FG_DIM)
      }
      .width('100%')
      .padding(12)

      Text(this.host)
        .fontSize(12)
        .fontColor(COL_FG_DIM)
        .width('100%')
        .padding({ left: 12, bottom: 8 })
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })

      // CPU / 内存 / 交换：专用 @Builder 内部直接引用 @State，
      // 避免传参 @Builder 的状态快照问题（@State 变化不触发重渲染）
      this.cpuRow()
      this.memRow()
      this.swapRow()

      Divider().color(COL_BORDER).margin({ top: 10, bottom: 4 })

      // 网络
      Column() {
        Row() {
          Text('网络 ' + this.netIface)
            .fontSize(12)
            .fontColor(COL_FG)
            .layoutWeight(1)
        }
        .width('100%')
        Text('↑ ' + this.netUp + '   ↓ ' + this.netDown)
          .fontSize(12)
          .fontColor(COL_FG_DIM)
          .width('100%')
          .margin({ top: 4 })
      }
      .width('100%')
      .padding({ left: 12, right: 12 })

      Divider().color(COL_BORDER).margin({ top: 10, bottom: 4 })

      Text('磁盘')
        .fontSize(12)
        .fontColor(COL_FG)
        .width('100%')
        .padding({ left: 12, bottom: 4 })
      if (this.diskList.length === 0) {
        Text('采集磁盘中...')
          .fontSize(12)
          .fontColor(COL_FG_DIM)
          .width('100%')
          .padding({ left: 12, top: 3, bottom: 3 })
      }
      ForEach(this.diskList, (d: DiskInfo) => {
        this.diskRow(d.path, d.avail + ' / ' + d.size)
      }, (d: DiskInfo): string => d.path)

      Blank()
    }
    .width(280)
    .height('100%')
    .backgroundColor(COL_PANEL)
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  cpuRow() {
    Column() {
      Row() {
        Text('CPU')
          .fontSize(12)
          .fontColor(COL_FG_DIM)
          .layoutWeight(1)
        Text(this.cpuUsage + '%')
          .fontSize(12)
          .fontColor(COL_FG)
      }
      .width('100%')
      Progress({ value: this.cpuUsage, total: 100, type: ProgressType.Linear })
        .width('100%')
        .height(6)
        .color(COL_ACCENT)
        .backgroundColor(COL_BG)
        .margin({ top: 4 })
    }
    .width('100%')
    .padding({ left: 12, right: 12, top: 6, bottom: 6 })
  }

  @Builder
  memRow() {
    Column() {
      Row() {
        Text('内存')
          .fontSize(12)
          .fontColor(COL_FG_DIM)
          .layoutWeight(1)
        Text(this.memUsed + ' / ' + this.memTotal)
          .fontSize(12)
          .fontColor(COL_FG)
      }
      .width('100%')
      Progress({ value: this.memUsage, total: 100, type: ProgressType.Linear })
        .width('100%')
        .height(6)
        .color(COL_GREEN)
        .backgroundColor(COL_BG)
        .margin({ top: 4 })
    }
    .width('100%')
    .padding({ left: 12, right: 12, top: 6, bottom: 6 })
  }

  @Builder
  swapRow() {
    Column() {
      Row() {
        Text('交换')
          .fontSize(12)
          .fontColor(COL_FG_DIM)
          .layoutWeight(1)
        Text(this.swapUsed + ' / ' + this.swapTotal)
          .fontSize(12)
          .fontColor(COL_FG)
      }
      .width('100%')
      Progress({ value: this.swapUsage, total: 100, type: ProgressType.Linear })
        .width('100%')
        .height(6)
        .color(COL_FG_DIM)
        .backgroundColor(COL_BG)
        .margin({ top: 4 })
    }
    .width('100%')
    .padding({ left: 12, right: 12, top: 6, bottom: 6 })
  }

  @Builder
  metricRow(label: string, value: number, color: string, detail: string) {
    Column() {
      Row() {
        Text(label)
          .fontSize(12)
          .fontColor(COL_FG_DIM)
          .layoutWeight(1)
        Text(detail)
          .fontSize(12)
          .fontColor(COL_FG)
      }
      .width('100%')
      Progress({ value: value, total: 100, type: ProgressType.Linear })
        .width('100%')
        .height(6)
        .color(color)
        .backgroundColor(COL_BG)
        .margin({ top: 4 })
    }
    .width('100%')
    .padding({ left: 12, right: 12, top: 6, bottom: 6 })
  }

  @Builder
  diskRow(path: string, size: string) {
    Row() {
      Text(path)
        .fontSize(12)
        .fontColor(COL_FG)
        .layoutWeight(1)
      Text(size)
        .fontSize(12)
        .fontColor(COL_FG_DIM)
    }
    .width('100%')
    .padding({ left: 12, right: 12, top: 3, bottom: 3 })
  }

  @Builder
  connectDialog() {
    Column() {
      Column({ space: 8 }) {
        Text('新建会话')
          .fontSize(16)
          .fontColor(COL_FG)
          .width('100%')
        TextInput({ text: this.host, placeholder: '主机' })
          .width('100%')
          .height(40)
          .backgroundColor('#FFFFFF')
          .fontColor('#1A1A1A')
          .onChange((v: string): void => {
            this.host = v;
          })
        TextInput({ text: this.port, placeholder: '端口' })
          .width('100%')
          .height(40)
          .backgroundColor('#FFFFFF')
          .fontColor('#1A1A1A')
          .onChange((v: string): void => {
            this.port = v;
          })
        TextInput({ text: this.user, placeholder: '用户' })
          .width('100%')
          .height(40)
          .backgroundColor('#FFFFFF')
          .fontColor('#1A1A1A')
          .onChange((v: string): void => {
            this.user = v;
          })
        TextInput({ text: this.password, placeholder: '密码' })
          .width('100%')
          .height(40)
          .type(InputType.Password)
          .backgroundColor('#FFFFFF')
          .fontColor('#1A1A1A')
          .onChange((v: string): void => {
            this.password = v;
          })
        Row({ space: 12 }) {
          Button('取消')
            .layoutWeight(1)
            .onClick((): void => {
              this.showConnectDialog = false;
            })
          Button('连接')
            .layoutWeight(1)
            .backgroundColor(COL_ACCENT)
            .onClick((): void => {
              this.connect();
            })
        }
        .width('100%')
        .margin({ top: 4 })
      }
      .padding(20)
      .width(360)
      .backgroundColor(COL_SIDEBAR)
      .borderRadius(12)
    }
    .width('100%')
    .height('100%')
    .justifyContent(FlexAlign.Center)
    .backgroundColor('#00000088')
  }

  build() {
    Stack() {
      Row() {
        this.sidebar()
        this.mainArea()
        this.monitorPanel()
      }
      .width('100%')
      .height('100%')

      if (this.showConnectDialog) {
        this.connectDialog()
      }
      if (this.showSftpTextEditor) {
        this.sftpTextEditorDialog()
      }
      if (this.showMonitor) {
        this.monitorDialog()
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(COL_BG)
  }

  @Builder
  sftpTextEditorDialog() {
    Column() {
      Column({ space: 8 }) {
        Row() {
          Text(this.sftpEditorTitle)
            .fontSize(14)
            .fontColor(COL_FG)
            .layoutWeight(1)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Text('✕')
            .fontSize(16)
            .fontColor(COL_FG_DIM)
            .onClick((): void => {
              this.showSftpTextEditor = false;
            })
        }
        .width('100%')

        TextArea({ text: this.sftpTextContent })
          .width('100%')
          .height(280)
          .backgroundColor('#1A1A1A')
          .fontColor(COL_FG)
          .fontSize(13)
          .onChange((v: string): void => {
            this.sftpTextContent = v;
          })

        Row({ space: 12 }) {
          Button('取消')
            .layoutWeight(1)
            .onClick((): void => {
              this.showSftpTextEditor = false;
            })
          Button('保存')
            .layoutWeight(1)
            .backgroundColor(COL_ACCENT)
            .onClick((): void => {
              this.sftpSaveText();
            })
        }
        .width('100%')
      }
      .padding(20)
      .width('80%')
      .backgroundColor(COL_SIDEBAR)
      .borderRadius(12)
    }
    .width('100%')
    .height('100%')
    .justifyContent(FlexAlign.Center)
    .backgroundColor('#00000088')
  }
}
