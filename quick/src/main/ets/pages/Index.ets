import { hilog } from '@kit.PerformanceAnalysisKit';
import { util } from '@kit.ArkTS';
import { KeyCode } from '@kit.InputKit';
import { inputMethod } from '@kit.IMEKit';
import { BusinessError, pasteboard } from '@kit.BasicServicesKit';
import { promptAction, componentUtils, display } from '@kit.ArkUI';
import { common } from '@kit.AbilityKit';
import { fileIo as fs, picker } from '@kit.CoreFileKit';
import { image } from '@kit.ImageKit';
import dataPreferences from '@ohos.data.preferences';
import notificationManager from '@ohos.notificationManager';
import notification from '@ohos.notification';
import pointer from '@ohos.multimodalInput.pointer';
import statistics from '@ohos.net.statistics';
import testNapi from 'libquick.so';

import { Session } from '../model/Session';
import { SessionStore } from '../model/SessionStore';
import { TermTab, SysCpuUsage, SysMemRow, SysSwapRow, SysNetRow, SysFsRow, ProcRow, TunnelInfo } from '../model/TermTab';
import { ScreenSegment, ScreenFrame, SftpEntry, SftpTreeNode, DiskInfo, NetCounter, idxToColor,
  setTermThemeByKey, termFgColor, TERM_THEMES, TermTheme, HighlightRule, HlSpan,
  defaultHighlightRules, computeHighlights } from '../model/Types';
import { T_TERM_BG, T_TERM_FG, T_BG_ROOT, T_BG_PANEL, T_BG_PANEL_ALT, T_BG_ELEVATED,
  T_BORDER_SUBTLE, T_BORDER_STRONG, T_TEXT_PRIMARY, T_TEXT_SECONDARY, T_TEXT_MUTED,
  T_ACCENT, T_SUCCESS, T_DANGER, FS_XS, FS_SM, FS_MD, RADIUS_SM, RADIUS_MD, RADIUS_LG,
  T_BTN_SECONDARY } from '../model/Theme';
import { WelcomeView } from '../view/WelcomeView';
import { SessionDialogView } from '../view/SessionDialogView';
import { TextInputDialog } from '../view/TextInputDialog';
import { TabBarView } from '../view/TabBarView';
import { MonitorPanel } from '../view/MonitorPanel';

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
const EVT_SFTP_FILE = 10;
const EVT_SFTP_DL_START = 11;
const EVT_TERM_TEXT = 12;
const EVT_TERM_LINES = 13;
const EVT_SYSINFO = 14;
const EVT_PROC = 15;
const EVT_CWD = 16;
const EVT_PROBE = 18;
const EVT_TUNNEL = 19;

// 传输记录条目（下载/上传历史，对齐 meatshell 传输记录面板）
interface TransferItem {
  name: string;
  size: number;
  time: string;   // 完成时间 HH:mm
  status: string; // 已完成 | 已取消 | 失败
  path: string;   // 保存位置（下载=本地路径，上传=远程路径）
  dir: string;    // 方向：下载 | 上传
}

// 命令片段（常用命令收藏，点击发送到当前终端执行）
interface Snippet {
  id: string;
  name: string;
  command: string;
}

// 主机在线探测结果（EVT_PROBE 负载）
interface ProbeResult {
  host: string;
  port: number;
  ok: boolean;
}

// 隧道地址解析结果（"host:port"，host 可省略默认 127.0.0.1）
interface TunnelAddr {
  host: string;
  port: number;
}

// 批量执行结果条目（每台服务器一行）
interface BatchResult {
  tabId: string;   // 关联的标签 id（连接成功后用于精确定位）
  sid: number;     // 会话 id（连接成功后填充）
  name: string;    // 服务器显示名
  state: string;   // connecting | ok | fail
}

// 下载开始事件负载（Rust EVT_SFTP_DL_START 的 JSON）
interface DlStartInfo {
  name: string;
  total: number;
}

// 终端搜索结果（Rust EVT_TERM_TEXT 的 JSON）
interface TermSearchResult {
  sm: number;
  hits: number[];
  sample?: string;
}

// 快捷键弹窗行/分组（对齐 meatshell ShortcutRow）
interface ShortcutRowData {
  keys: string;
  desc: string;
}

interface ShortcutGroup {
  title: string;
  rows: ShortcutRowData[];
}

// 界面设置弹窗左侧分类
interface UIPrefItem {
  icon: Resource;
  label: string;
}

// meatshell 深色主题别名（沿用旧渲染代码中的命名）
const COL_BG = T_TERM_BG;
const COL_SIDEBAR = T_BG_PANEL_ALT;
const COL_PANEL = T_BG_ELEVATED;
const COL_BORDER = T_BORDER_SUBTLE;
const COL_FG = T_TEXT_PRIMARY;
const COL_FG_DIM = T_TEXT_MUTED;
const COL_ACCENT = T_ACCENT;
const COL_GREEN = T_SUCCESS;
const COL_RED = T_DANGER;
// 终端专用：默认前景 = theme.slint term-fg；画布内边距左 10px / 顶 8px
const COL_TERM_FG = T_TERM_FG;
const TERM_PAD_L = 10;
const TERM_PAD_T = 8;

@Entry
@Component
struct Index {
  private settings: RenderingContextSettings = new RenderingContextSettings(true);
  private context: CanvasRenderingContext2D = new CanvasRenderingContext2D(this.settings);
  private decoder: util.TextDecoder = util.TextDecoder.create('utf-8');
  private encoder: util.TextEncoder = new util.TextEncoder();

  // ── 标签页 ─────────────────────────────────────────────────────────────
  // 标签仅为会话（对齐桌面版）；无标签时中栏显示空提示，从左侧选择连接
  @State tabs: TermTab[] = [];
  @State activeTabId: string = '';
  @State activeTab: TermTab = new TermTab('', 'none', '');

  // 活动标签镜像（@State 触发渲染；切换标签时与 TermTab 双向同步）
  @State status: string = '未连接';
  @State sftpEntries: SftpEntry[] = [];
  @State tunnels: TunnelInfo[] = [];
  @State sftpPath: string = '/';
  @State sftpTreeNodes: SftpTreeNode[] = [];
  @State selectedNames: string[] = [];
  private sftpLoading: boolean = false;
  // loading 期间被守卫挡掉的列目录请求：响应回来后补发（否则快速连点
  // 两个树节点时第二个请求被吞，表现为"再深一层点了没反应"）
  private pendingListPath: string = '';
  private pendingForCd: boolean = false;   // 排队请求是否为 cd 补全列目录
  private firstScreenLogged: Set<number> = new Set(); // 首屏日志（每会话一次）
  @State sftpTextContent: string = '';
  @State sftpTextPath: string = '';
  @State showSftpTextEditor: boolean = false;
  @State sftpEditorTitle: string = '';
  @State hoveredName: string = '';
  @State hoveredTree: string = '';

  // ── 会话管理 ───────────────────────────────────────────────────────────
  @State sessions: Session[] = [];
  @State extraGroups: string[] = [];
  @State collapsedGroups: string[] = [];
  @State showSessionDialog: boolean = false;
  private editingSession: Session | null = null;
  // 通用文本输入弹窗（新建/重命名分组、标签重命名）
  @State showTextInput: boolean = false;
  private textInputTitle: string = '';
  private textInputInitial: string = '';
  private textInputMode: string = '';
  private textInputTarget: string = '';

  // 标签上下文菜单
  @State ctxTabId: string = '';
  // 终端长按菜单（粘贴 / 复制选区）
  @State showTermMenu: boolean = false;
  // 关于弹窗（对齐原版 About：logo + 名称/版本 + 介绍 + 开源链接 + 许可证）
  @State showAbout: boolean = false;
  // 界面设置弹窗（对齐原版设置：左侧分类列表 + 右侧内容区，内容开发中）
  @State showUIPrefs: boolean = false;
  @State uiPrefSel: number = 0;
  @State prefsOffX: number = 0;   // 弹窗拖动偏移（标题栏拖拽）
  @State prefsOffY: number = 0;
  private prefsDragStart: number[] = [0, 0];
  @State tmOffX: number = 0;      // 传输管理弹窗拖动偏移
  @State tmOffY: number = 0;
  private tmDragStart: number[] = [0, 0];
  @State cursorPickerOpen: boolean = false; // 光标颜色选择面板
  private presetColors: string[] = [
    '#9E9E9E', '#FFFFFF', '#F44336', '#FF9800', '#FFEB3B', '#4CAF50',
    '#00BCD4', '#2196F3', '#3F51B5', '#9C27B0', '#E91E63', '#FF5722',
    '#F48FB1', '#FF8A65', '#FFF176', '#A5D6A7', '#81D4FA', '#B39DDB',
    '#BDBDBD', '#E0E0E0', '#CDDC39', '#AED581', '#80DEEA', '#B0BEC5',
    '#795548', '#9FA8DA', '#CE93D8', '#A1887F', '#78909C', '#37474F',
  ];
  private uiPrefItems: UIPrefItem[] = [
    { icon: $r('sys.symbol.textformat'), label: '字体' },
    { icon: $r('sys.symbol.keyboard'), label: '输入' },
    { icon: $r('sys.symbol.eye'), label: '渲染' },
    { icon: $r('sys.symbol.paintbrush'), label: '壁纸' },
    { icon: $r('sys.symbol.paintbrush'), label: '文本高亮' },
    { icon: $r('sys.symbol.keyboard'), label: '快捷键' },
    { icon: $r('sys.symbol.square_grid_2x2'), label: '侧栏' },
    { icon: $r('sys.symbol.icloud'), label: '会话同步' },
    { icon: $r('sys.symbol.arrow_down'), label: '下载' },
    { icon: $r('sys.symbol.info_circle'), label: '关于' },
  ];

  // ── 布局状态 ───────────────────────────────────────────────────────────
  @State showTerminal: boolean = true;
  @State fileTab: number = 0; // 0=Files 1=Tunnels
  @State showMonitor: boolean = false;
  // 隧道（端口转发）添加对话框表单
  @State showTunnelDialog: boolean = false;
  @State tunnelKind: string = 'L';
  @State tunnelListen: string = '';
  @State tunnelTarget: string = '';
  @State tunnelName: string = '';
  // 三栏布局折叠状态（左侧快速连接 / 右侧运行状态 / 下方文件模块）
  @State sidebarCollapsed: boolean = false;
  @State monitorCollapsed: boolean = false;
  @State sftpCollapsed: boolean = false;

  // ── 终端渲染 ───────────────────────────────────────────────────────────
  private frame: ScreenFrame = new ScreenFrame();
  private canvasW: number = 800;
  private canvasH: number = 480;
  private cellW: number = 9.6;
  private cellH: number = 21; // 20px 字体配 21px 行高（20px 字形在 17px 行高内会重叠）
  private cursorVisible: boolean = true;
  private lastResize: number = 0;
  private lastSentCols: number = 0;
  private lastSentRows: number = 0;
  private pendingResizeTimer: number = -1;
  private ctrlDown: boolean = false;
  private shiftDown: boolean = false;
  private altDown: boolean = false;
  private lastCtrlTime: number = 0;
  private lastShiftTime: number = 0;
  private lastAltTime: number = 0;
  // ── 划选状态（可视屏网格坐标；对齐 meatshell select-start/update/end）──
  private selStartRow: number = -1;
  private selStartCol: number = -1;
  private selEndRow: number = -1;
  private selEndCol: number = -1;
  private selMoved: boolean = false;
  private lastTapTime: number = 0;
  private lastTapRow: number = -1;
  private lastTapCol: number = -1;
  // 应用内剪贴板回退：模拟器 PasteboardService 不落盘（setData 成功、读回为空），
  // 系统剪贴板为空时用最近一次复制内容粘贴，真机上走系统剪贴板
  private lastCopied: string = '';
  // ── 滚轮回看（对齐 meatshell terminal-scroll / scrollbar）──────────────
  private scrollbarDragging: boolean = false; // 滚动条拖动中（Down 命中 track 后 Move 直接映射 offset）
  private scrollPanLast: number = 0; // 双指滑动上次 offsetY
  // 终端边界回弹（自绘弹性动画）：overscrollY 为视觉偏移（负=顶部回弹方向）
  private overscrollY: number = 0;
  private overscrollAnim: number = -1;
  private overscrollFired: boolean = false; // 本次连续超界已回弹过（滑回界内才重置）
  // 终端重绘节流：find / 等高频输出时合并同一批事件，避免每 chunk 全量重绘卡死
  private drawPending: boolean = false;

  // ── 监控轮询 / 连接测试 ────────────────────────────────────────────────
  private monitorTimer: number = -1;
  // 本机流量采样（statistics API，2s 周期）
  private statTimer: number = -1;
  private statPrev: number[] = [0, 0];
  private statPrevTick: number = 0;
  private testSid: number = -1;
  private testResolve: ((msg: string) => void) | null = null;
  private testTimer: number = -1;

  // 全屏沉浸：顶部状态栏避让高度（vp，QuickAbility 启动时写入）
  @StorageProp('topAvoidVp') topAvoidVp: number = 0;

  // ── 终端外观偏好（设置-字体分类；Preferences 持久化）────────────────────
  @State termFontPx: number = 20;      // 终端字体大小
  @State termLineSpacing: number = 100; // 终端行距百分比（50~200）
  @State termBoldNormal: boolean = false; // 普通输出使用加粗字重
  @State cursorStyle: string = 'block';   // block | bar | underline
  @State cursorColorHex: string = '#D4D4D4';
  @State pasteConfirmMulti: boolean = true;    // 确认多行粘贴（发送前弹确认）
  @State pasteExtraShortcuts: boolean = true;  // 额外粘贴快捷键（Ctrl+Alt+V/Shift+Insert/中键）
  @State pasteConfirmText: string = '';        // 非空 = 多行粘贴确认弹窗待确认内容
  @State rendererFps: number = 0;              // 终端重绘帧率限制（0=自动，30/60 限帧省电）
  @State wallpaper: string = 'img:ms_cyan';    // 默认 MS 青 | none | color:#hex | img:ms | img:miku | img:miku_cp | img:ms_cyan | img:ms_purple | img:win | custom
  @State wallpaperOpacity: number = 90;        // 壁纸遮罩透明度%（壁纸透过终端背景的程度）
  @State dialogOpacity: number = 30;           // 弹窗面板不透明度%（底色 alpha，叠加背景模糊）
  @State termThemeKey: string = 'quickshell';  // 终端配色主题（ANSI 16 色 + 默认前景）
  @State customWallpaperPath: string = '';     // 自定义壁纸（应用沙箱路径）
  @State wallpaperDominant: string = '#1b1d23'; // 壁纸平均主色（沉浸式蒙层基色）
  @State wallpaperPixelMap: image.PixelMap | null = null; // 自定义壁纸像素图（重启后异步加载）
  private solidWallpaperColors: string[] = [
    '#1b1d23', '#131722', '#241a44', '#1c2942',
    '#0e2a2a', '#2a1e1e', '#232946', '#3a2e2e',
  ];
  // 壁纸蒙层色：内容三栏的半透明底色（有壁纸时壁纸从其下透出）
  @StorageProp('wallpaperTint') wallpaperTint: string = T_BG_ROOT;
  // 弹窗面板/侧栏色（跟随壁纸主色派生；由 syncWallpaperTint 写入）
  @StorageProp('dialogPanel') dialogPanel: string = COL_PANEL;
  @StorageProp('dialogSidebar') dialogSidebar: string = COL_SIDEBAR;
  private uiPrefStore: dataPreferences.Preferences | null = null;

  // 壁纸蒙层色写入 AppStorage（沉浸式适配壁纸颜色）：
  //   纯色 = 该纯色（不透明，界面即纯色主题）；图片 = 主色 + alpha(遮罩%)；
  //   自定义 = 采样主色 + alpha；无壁纸 = 不透明根色。
  //   ArkUI 8 位颜色为 #AARRGGBB（alpha 在前）
  // 壁纸主色（派生弹窗面板色用）：纯色预设取其主题色，图片壁纸取基色，自定义取采样主色
  private wallpaperBaseColor(): string {
    if (this.wallpaper === 'light') {
      return '#eaeef4';
    }
    if (this.wallpaper === 'dark') {
      return '#151b28';
    }
    if (this.wallpaper === 'fantasy') {
      return '#251e45';
    }
    if (this.wallpaper === 'ms') {
      return '#1a263e';
    }
    if (this.wallpaper === 'img:ms') {
      return '#1c2942';
    }
    if (this.wallpaper === 'img:miku') {
      return '#e89aa8';
    }
    if (this.wallpaper === 'img:miku_cp') {
      return '#1c3048';
    }
    if (this.wallpaper === 'img:ms_cyan') {
      return '#143840';
    }
    if (this.wallpaper === 'img:ms_purple') {
      return '#241a44';
    }
    if (this.wallpaper === 'img:win') {
      return '#1e3a5f';
    }
    if (this.wallpaper === 'custom' && this.wallpaperDominant.length >= 7) {
      return this.wallpaperDominant;
    }
    return '';
  }

  // 主色 → 深色面板（保持色相、压缩亮度，保证与浅色文字的对比度）
  private derivePanel(base: string, k: number, add: number): string {
    const ch = (i: number): number => Math.min(255, Math.round(parseInt(base.substring(i, i + 2), 16) * k + add));
    const h = (v: number): string => v.toString(16).padStart(2, '0');
    return '#' + h(ch(1)) + h(ch(3)) + h(ch(5));
  }

  // 弹窗面板色 → 半透明版（alpha 由弹窗透明度设置决定，默认 0.78）：
  // 叠加 backdropBlur 后与壁纸融合
  private panelBlur(hex: string): string {
    const a = Math.round(Math.min(100, Math.max(0, this.dialogOpacity)) * 2.55)
      .toString(16).padStart(2, '0');
    return '#' + a + hex.substring(1);
  }

  private syncWallpaperTint(): void {
    let tint = T_BG_ROOT;
    const a = Math.round((100 - Math.min(100, Math.max(0, this.wallpaperOpacity))) * 2.55)
      .toString(16).padStart(2, '0');
    // 纯色/渐变预设：不透明纯色（界面即该主题色，取渐变中点色）
    if (this.wallpaper === 'light') {
      tint = '#eaeef4';
    } else if (this.wallpaper === 'dark') {
      tint = '#151b28';
    } else if (this.wallpaper === 'fantasy') {
      tint = '#251e45';
    } else if (this.wallpaper === 'ms') {
      tint = '#1a263e';
    } else if (this.wallpaper === 'img:ms') {
      tint = '#' + a + '1c2942';
    } else if (this.wallpaper === 'img:miku') {
      tint = '#' + a + 'e89aa8';
    } else if (this.wallpaper === 'img:miku_cp') {
      tint = '#' + a + '1c3048';
    } else if (this.wallpaper === 'img:ms_cyan') {
      tint = '#' + a + '143840';
    } else if (this.wallpaper === 'img:ms_purple') {
      tint = '#' + a + '241a44';
    } else if (this.wallpaper === 'img:win') {
      tint = '#' + a + '1e3a5f';
    } else if (this.wallpaper === 'custom' && this.wallpaperDominant.length >= 7) {
      tint = '#' + a + this.wallpaperDominant.substring(1);
    } else if (this.wallpaper.startsWith('color:')) {
      tint = this.wallpaper.substring(6);
    }
    // 'none' 保持不透明根色
    AppStorage.setOrCreate('wallpaperTint', tint);
    // 弹窗面板/侧栏色：跟随壁纸主色派生（沉浸式适配）
    const base = this.wallpaperBaseColor();
    const panel = base !== '' ? this.derivePanel(base, 0.22, 14) : COL_PANEL;
    const sidebar = base !== '' ? this.derivePanel(base, 0.16, 10) : COL_SIDEBAR;
    const header = base !== '' ? this.derivePanel(base, 0.16, 10) : COL_PANEL;
    AppStorage.setOrCreate('dialogPanel', panel);
    AppStorage.setOrCreate('dialogSidebar', sidebar);
    AppStorage.setOrCreate('dialogHeader', header);
    // 弹窗毛玻璃面板/标题栏的最终半透明色（alpha 跟随弹窗透明度设置）：
    // 新建会话弹窗等独立组件经 AppStorage 消费
    const a2 = Math.round(Math.min(100, Math.max(0, this.dialogOpacity)) * 2.55)
      .toString(16).padStart(2, '0');
    const aHeader = Math.round(Math.min(100, Math.max(0, this.dialogOpacity)) * 2.55 * 0.7)
      .toString(16).padStart(2, '0');
    AppStorage.setOrCreate('dialogPanelBlur', '#' + a2 + panel.substring(1));
    AppStorage.setOrCreate('dialogHeaderBlur', '#' + aHeader + header.substring(1));
  }

  // 当前壁纸是否为图片类（遮罩滑条仅图片壁纸时生效；纯色壁纸无需遮罩）
  isWallpaperImage(): boolean {
    return this.wallpaper.startsWith('img:') || this.wallpaper === 'custom';
  }

  loadTermPrefs(): void {
    try {
      const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
      this.uiPrefStore = dataPreferences.getPreferencesSync(ctx, { name: 'uiprefs' });
      this.termFontPx = this.uiPrefStore.getSync('termFontPx', 20) as number;
      this.termLineSpacing = this.uiPrefStore.getSync('termLineSpacing', 100) as number;
      this.termBoldNormal = this.uiPrefStore.getSync('termBoldNormal', false) as boolean;
      this.cursorStyle = this.uiPrefStore.getSync('cursorStyle', 'block') as string;
      this.cursorColorHex = this.uiPrefStore.getSync('cursorColorHex', '#D4D4D4') as string;
      this.pasteConfirmMulti = this.uiPrefStore.getSync('pasteConfirmMulti', true) as boolean;
      this.pasteExtraShortcuts = this.uiPrefStore.getSync('pasteExtraShortcuts', true) as boolean;
      this.rendererFps = this.uiPrefStore.getSync('rendererFps', 0) as number;
      const savedWallpaper = this.uiPrefStore.getSync('wallpaper', 'img:ms_cyan') as string;
      this.wallpaper = savedWallpaper;
      this.wallpaperOpacity = this.uiPrefStore.getSync('wallpaperOpacity', 48) as number;
      this.dialogOpacity = this.uiPrefStore.getSync('dialogOpacity', 30) as number;
      this.termThemeKey = this.uiPrefStore.getSync('termThemeKey', 'quickshell') as string;
      setTermThemeByKey(this.termThemeKey);
      this.notifyOnDone = this.uiPrefStore.getSync('notifyOnDone', true) as boolean;
      // 文本高亮规则：首次无数据时写入预设
      const savedHl = this.uiPrefStore.getSync('highlightRules', '') as string;
      if (savedHl.length > 0) {
        try {
          this.highlightRules = JSON.parse(savedHl) as HighlightRule[];
        } catch (e) {
          this.highlightRules = defaultHighlightRules();
          }
      } else {
        this.highlightRules = defaultHighlightRules();
        try {
          this.uiPrefStore.putSync('highlightRules', JSON.stringify(this.highlightRules));
        } catch (e) {
          }
      }
      // 三栏折叠状态持久化（默认都展开显示）
      this.sidebarCollapsed = this.uiPrefStore.getSync('sidebarCollapsed', false) as boolean;
      this.monitorCollapsed = this.uiPrefStore.getSync('monitorCollapsed', false) as boolean;
      this.sftpCollapsed = this.uiPrefStore.getSync('sftpCollapsed', false) as boolean;
      this.customWallpaperPath = this.uiPrefStore.getSync('customWallpaperPath', '') as string;
      // 壁纸恢复完成后再刷新蒙层/弹窗派生色（否则启动时蒙层为不透明根色，壁纸被盖住）
      this.syncWallpaperTint();
    } catch (e) {
      hilog.error(DOMAIN, 'meatcore', 'loadTermPrefs err: %{public}s', JSON.stringify(e));
    }
  }

  saveTermPrefs(): void {
    if (!this.uiPrefStore) {
      return;
    }
    try {
      this.uiPrefStore.putSync('termFontPx', this.termFontPx);
      this.uiPrefStore.putSync('termLineSpacing', this.termLineSpacing);
      this.uiPrefStore.putSync('termBoldNormal', this.termBoldNormal);
      this.uiPrefStore.putSync('cursorStyle', this.cursorStyle);
      this.uiPrefStore.putSync('cursorColorHex', this.cursorColorHex);
      this.uiPrefStore.putSync('pasteConfirmMulti', this.pasteConfirmMulti);
      this.uiPrefStore.putSync('pasteExtraShortcuts', this.pasteExtraShortcuts);
      this.uiPrefStore.putSync('rendererFps', this.rendererFps);
      this.uiPrefStore.putSync('wallpaper', this.wallpaper);
      this.uiPrefStore.putSync('wallpaperOpacity', this.wallpaperOpacity);
      this.uiPrefStore.putSync('dialogOpacity', this.dialogOpacity);
      this.uiPrefStore.putSync('termThemeKey', this.termThemeKey);
      this.uiPrefStore.putSync('notifyOnDone', this.notifyOnDone);
      this.uiPrefStore.putSync('sidebarCollapsed', this.sidebarCollapsed);
      this.uiPrefStore.putSync('monitorCollapsed', this.monitorCollapsed);
      this.uiPrefStore.putSync('sftpCollapsed', this.sftpCollapsed);
      this.uiPrefStore.putSync('customWallpaperPath', this.customWallpaperPath);
      this.syncWallpaperTint();
      this.uiPrefStore.flush();
    } catch (e) {
      hilog.error(DOMAIN, 'meatcore', 'saveTermPrefs err: %{public}s', JSON.stringify(e));
    }
  }

  // 应用外观偏好：重算格子尺寸 → 同步 PTY 尺寸 → 重绘
  applyTermPrefs(): void {
    this.termFontPx = Math.min(32, Math.max(10, Math.round(this.termFontPx)));
    this.termLineSpacing = Math.min(200, Math.max(50, Math.round(this.termLineSpacing / 10) * 10));
    try {
      this.context.font = this.termFontPx + 'px monospace';
      this.cellW = this.context.measureText('M').width;
    } catch (e) {
    }
    this.cellH = Math.max(10, Math.round(this.termFontPx * 1.05 * this.termLineSpacing / 100));
    this.saveTermPrefs();
    this.onTerminalResize();
    this.draw();
  }

  aboutToAppear(): void {
    testNapi.setEventCallback((sid: number, type: number, data: Uint8Array): void => {
      this.onEvent(sid, type, data);
    });
    const ctx = this.getUIContext().getHostContext();
    if (ctx) {
      this.sessions = SessionStore.load(ctx);
      this.extraGroups = SessionStore.loadExtraGroups(ctx);
      this.collapsedGroups = SessionStore.loadCollapsed(ctx);
      this.loadTermPrefs();
      if (this.wallpaper === 'custom') {
        this.loadWallpaperPixelMap(); // 重启后异步恢复自定义壁纸
      }
      // 主机在线探测：侧栏红绿点（超时 3s，逐条 EVT_PROBE 回报）
      if (this.sessions.length > 0) {
        const list = this.sessions.map((s: Session): string => s.host + ':' + s.port).join(',');
        testNapi.probeHosts(list);
      }
      // 传输记录启动即加载：设置-下载分类无需先点文件模块「记录」
      this.loadTransfers();
      this.loadSnippets();
    }
    // 长命令完成通知：应用后台期间终端输出停止 ≥2.5s → 判定执行完成，发系统通知
    setInterval((): void => {
      const bg = AppStorage.get<boolean>('appInBackground') === true;
      if (!bg) {
        // 回前台：复位，等待下一次后台
        this.bgNotified = false;
        this.bgHadOutput = false;
        return;
      }
      if (!this.notifyOnDone || this.bgNotified || !this.bgHadOutput) {
        return;
      }
      const idle = Date.now() - this.lastTermOutputTick;
      if (this.lastTermOutputTick > 0 && idle >= 2500) {
        this.bgNotified = true;
        this.bgHadOutput = false;
        const conn = this.activeTab.connected && this.isTerminalActive();
        if (!conn) {
          return;
          }
        const title = (this.activeTab.session ? this.activeTab.session.displayHost() : '终端') + ' 命令执行完成';
        const text = `已停止输出 ${Math.round(idle / 1000)} 秒，点击返回查看`;
        notificationManager.publish({
          id: 9001,
          content: {
            contentType: notification.ContentType.NOTIFICATION_CONTENT_BASIC_TEXT,
            normal: { title: title, text: text, additionalText: 'QuickShell' }
            }
        }).catch((e: BusinessError): void => {
          hilog.error(DOMAIN, 'meatcore', 'notify publish err %{public}d', e.code);
        });
      }
    }, 1000);
    // 首次启动请求通知授权（拒绝则静默，不影响功能）
    notificationManager.requestEnableNotification().catch((): void => {
    });
    // 监控轮询：对已连接标签发查询（monitorQuery 完成即 flush）。
    // 5s 周期：服务器流量/CPU 等指标按此频率刷新；超时阈值 10s 防轮询卡死
    this.monitorTimer = setInterval((): void => {
      const now = Date.now();
      this.tabs.forEach((t: TermTab): void => {
        if (t.kind === 'terminal' && t.connected) {
          if (!t.monitoring) {
            t.monitoring = true;
            t.lastMonitorQuery = now;
            testNapi.monitorQuery(t.sessionId);
          } else if (now - t.lastMonitorQuery > 10000) {
            // 超时复位：monitorQuery 偶发失败（未收到 EVT_MONITOR）时防止轮询永久卡死
            t.monitoring = false;
            }
          }
      });
      // 进程采样（同一 5s 周期）：仅活动标签，防重叠守卫同监控
      const at = this.tabs.find((t: TermTab): boolean => t.id === this.activeTabId);
      if (at && at.kind === 'terminal' && at.connected) {
        if (!at.procQuerying) {
          at.procQuerying = true;
          at.lastProcQuery = now;
          testNapi.procQuery(at.sessionId);
        } else if (now - at.lastProcQuery > 10000) {
          at.procQuerying = false; // 偶发失败防卡死
          }
      }
    }, 5000);
    setInterval((): void => {
      this.cursorVisible = !this.cursorVisible;
      if (this.isTerminalActive() && this.activeTab.connected) {
        this.draw();
      }
      // 修饰键状态超时复位：物理键盘偶发 Up 事件丢失导致 ctrl/shift 卡死
      const now = Date.now();
      if (this.ctrlDown && now - this.lastCtrlTime > 3000) {
        this.ctrlDown = false;
      }
      if (this.shiftDown && now - this.lastShiftTime > 3000) {
        this.shiftDown = false;
      }
      if (this.altDown && now - this.lastAltTime > 3000) {
        this.altDown = false;
      }
    }, 500);
    // 定期恢复终端焦点：连接后焦点偶尔被系统/组件抢走
    // （任何含输入框的弹窗打开期间必须跳过，否则输入框焦点每 2s 被抢走）
    setInterval((): void => {
      if (this.isTerminalActive() && this.activeTab.connected && this.showTerminal
        && !this.showSessionDialog && !this.showMonitor
        && !this.showSftpTextEditor && !this.showTextInput && !this.showSearchBar
        && !this.showSnippets && !this.showTransferManager) {
        this.getUIContext().getFocusController().requestFocus('terminal_area');
      }
    }, 2000);
    setTimeout((): void => {
      if (this.isTerminalActive()) {
        this.getUIContext().getFocusController().requestFocus('terminal_area');
      }
      hilog.info(DOMAIN, 'meatcore', 'aboutToAppear ready');
    }, 500);
    // 本机流量采样：设备自身收发字节（statistics API），5s 周期计算速率入历史
    this.statTimer = setInterval((): void => {
      const active = this.tabs.find((t: TermTab): boolean => t.id === this.activeTabId);
      if (!active || active.kind !== 'terminal' || !active.connected) {
        return;
      }
      const now = Date.now();
      statistics.getAllRxBytes().then((rx: number): void => {
        statistics.getAllTxBytes().then((tx: number): void => {
          const dt = (now - this.statPrevTick) / 1000;
          if (this.statPrevTick > 0 && dt > 0.5) {
            const downRate = Math.max(0, (rx - this.statPrev[0]) / dt);
            const upRate = Math.max(0, (tx - this.statPrev[1]) / dt);
            active.localDown = this.fmtRate(downRate);
            active.localUp = this.fmtRate(upRate);
            active.localHistory = active.localHistory.concat(Math.min(1e6, downRate)).slice(-60);
            }
          this.statPrev = [rx, tx];
          this.statPrevTick = now;
        });
      });
    }, 5000);
  }

  isTerminalActive(): boolean {
    return this.activeTab.kind === 'terminal';
  }

  // 当前任务网速：按分块累计字节的时间差计算（≥0.5s 采样一次，避免抖动）
  private updateTransferSpeed(accBytes: number): void {
    const now = Date.now();
    if (this.speedLastTick > 0) {
      const dt = (now - this.speedLastTick) / 1000;
      if (dt >= 0.5) {
        const rate = Math.max(0, (accBytes - this.speedLastBytes) / dt);
        this.transferSpeed = this.fmtRate(rate);
        this.speedLastTick = now;
        this.speedLastBytes = accBytes;
      }
    } else {
      this.speedLastTick = now;
      this.speedLastBytes = accBytes;
    }
  }

  private resetTransferSpeed(): void {
    this.transferSpeed = '';
    this.speedLastTick = 0;
    this.speedLastBytes = 0;
  }

  // ── 标签页切换：镜像状态双向同步 ────────────────────────────────────────
  flushActive(): void {
    const t = this.activeTab;
    if (t.kind !== 'terminal') {
      return;
    }
    t.status = this.status;
    t.sftpPath = this.sftpPath;
    t.sftpEntries = this.sftpEntries;
    t.selectedNames = this.selectedNames;
    t.tunnels = this.tunnels;
  }

  loadActive(): void {
    const t = this.activeTab;
    this.hoveredName = '';
    this.hoveredTree = '';
    this.selStartRow = -1;
    this.selStartCol = -1;
    this.selEndRow = -1;
    this.selEndCol = -1;
    this.selMoved = false;
    if (t.kind !== 'terminal') {
      return;
    }
    this.status = t.status;
    this.sftpPath = t.sftpPath;
    this.sftpEntries = t.sftpEntries;
    this.selectedNames = t.selectedNames;
    this.tunnels = t.tunnels;
    this.frame = t.frame;
    this.sftpLoading = false;
    this.rebuildTree();
    setTimeout((): void => {
      this.draw();
      if (t.connected) {
        this.onTerminalResize();
      }
    }, 60);
  }

  switchTab(id: string): void {
    if (id === this.activeTabId) {
      return;
    }
    this.flushActive();
    // 无活动标签（''）：清空中栏镜像状态
    if (id === '') {
      this.activeTab = new TermTab('', 'none', '');
      this.activeTabId = '';
      this.hoveredName = '';
      this.hoveredTree = '';
      this.selStartRow = -1;
      this.selStartCol = -1;
      this.selEndRow = -1;
      this.selEndCol = -1;
      this.frame = new ScreenFrame();
      this.status = '未连接';
      this.sftpEntries = [];
      this.selectedNames = [];
      this.tunnels = [];
      this.sftpTreeNodes = [];
      this.sftpPath = '/';
      this.draw();
      return;
    }
    const tab = this.tabs.find((t: TermTab): boolean => t.id === id);
    if (!tab) {
      return;
    }
    this.activeTab = tab;
    this.activeTabId = id;
    this.loadActive();
  }

  // ── 连接管理 ───────────────────────────────────────────────────────────
  // 每次点击会话都新建标签（对齐原版，不复用已连接标签）；
  // 新标签追加到标签栏末尾：最早的标签在模块最左（"已连接"行上方），
  // 后续新建的一个一个往后排
  connectSession(s: Session, pendingCmd?: string): TermTab {
    if (s.auth === 'key' && s.keyPath.trim() === '') {
      promptAction.showToast({ message: '请先在会话设置中填写私钥路径' });
      const dummy = new TermTab(util.generateRandomUUID(true), 'none', s.displayName());
      return dummy;
    }
    const tab = new TermTab(util.generateRandomUUID(true), 'terminal', s.displayName());
    tab.session = s;
    tab.pendingCmd = pendingCmd ?? '';
    this.tabs = this.tabs.concat(tab);
    this.switchTab(tab.id);
    this.startConnect(tab);
    return tab;
  }

  startConnect(tab: TermTab): void {
    const s = tab.session;
    if (!s || tab.connected) {
      return;
    }
    tab.sessionId = Date.now() % 1000000;
    tab.frame = new ScreenFrame();
    tab.connected = false;
    tab.status = '连接中...';
    // 连接中弹窗（Spinner 动画 + 取消）：批量执行时不弹（多台会互相覆盖），失败时切换为失败弹窗
    if (tab.pendingCmd.length === 0) {
      this.connectingName = s.displayName();
      this.showConnecting = true;
      this.showConnectFail = false;
    }
    if (tab.id === this.activeTabId) {
      this.frame = tab.frame;
      this.status = tab.status;
      this.draw();
    }
    const isKey = s.auth === 'key';
    // 防御：旧持久化数据的 keyPassphrase 可能为 undefined
    const kp = (s.keyPassphrase ?? '') as string;
    hilog.info(DOMAIN, 'meatcore', 'connect auth=%{public}s keyPath=%{public}s kpType=%{public}s passLen=%{public}d',
      s.auth, s.keyPath, typeof s.keyPassphrase, kp.length);
    let rc = -1;
    try {
      rc = testNapi.createSession(tab.sessionId, s.host, parseInt(s.port || '22'), s.user, s.password,
        isKey ? s.keyPath : '', isKey ? kp : '');
    } catch (e) {
      // NAPI 层可能抛 TypeError 等异常（此前未捕获会导致 jscrash 闪退）
      hilog.error(DOMAIN, 'meatcore', 'createSession threw: %{public}s', JSON.stringify(e));
      tab.status = '连接失败';
      if (tab.id === this.activeTabId) {
        this.status = tab.status;
      }
      this.tabs = this.tabs.slice();
      promptAction.showToast({ message: '连接失败: ' + JSON.stringify(e).substring(0, 100) });
      return;
    }
    hilog.info(DOMAIN, 'meatcore', 'createSession sid=%{public}d rc=%{public}d', tab.sessionId, rc);
  }

  disconnectActive(): void {
    if (this.isTerminalActive() && this.activeTab.connected) {
      testNapi.disconnect(this.activeTab.sessionId);
    }
  }

  closeTab(id: string): void {
    const tab = this.tabs.find((t: TermTab): boolean => t.id === id);
    if (!tab) {
      return;
    }
    if (tab.connected) {
      testNapi.disconnect(tab.sessionId);
    }
    if (tab.sessionId !== 0) {
      testNapi.sftpClose(tab.sessionId);
    }
    const arr = this.tabs.filter((t: TermTab): boolean => t.id !== id);
    this.tabs = arr;
    if (this.activeTabId === id) {
      // 切到相邻标签；无标签则回到空窗格
      this.switchTab(arr.length > 0 ? arr[arr.length - 1].id : '');
    }
  }

  duplicateTab(id: string): void {
    const tab = this.tabs.find((t: TermTab): boolean => t.id === id);
    if (tab && tab.session) {
      this.connectSession(tab.session);
    }
  }

  // 释放标签的连接与 SFTP 资源（批量关闭共用）
  releaseTab(tab: TermTab): void {
    if (tab.connected) {
      testNapi.disconnect(tab.sessionId);
    }
    if (tab.sessionId !== 0) {
      testNapi.sftpClose(tab.sessionId);
    }
  }

  // 关闭除指定标签外的全部标签（右键菜单：关闭其他）
  closeOtherTabs(id: string): void {
    this.tabs.forEach((t: TermTab): void => {
      if (t.id !== id) {
        this.releaseTab(t);
      }
    });
    this.tabs = this.tabs.filter((t: TermTab): boolean => t.id === id);
    this.switchTab(id);
  }

  // 关闭指定标签右侧的全部标签（右键菜单）
  closeRightTabs(id: string): void {
    const idx = this.tabs.findIndex((t: TermTab): boolean => t.id === id);
    if (idx < 0) {
      return;
    }
    const keep = this.tabs.slice(0, idx + 1);
    this.tabs.slice(idx + 1).forEach((t: TermTab): void => {
      this.releaseTab(t);
    });
    this.tabs = keep;
    if (!keep.some((t: TermTab): boolean => t.id === this.activeTabId)) {
      this.switchTab(id);
    }
  }

  // 关闭全部标签（右键菜单），回到欢迎页
  closeAllTabs(): void {
    this.tabs.forEach((t: TermTab): void => {
      this.releaseTab(t);
    });
    this.tabs = [];
    this.switchTab('');
  }

  reorderTab(id: string, dir: number): boolean {
    const idx = this.tabs.findIndex((t: TermTab): boolean => t.id === id);
    const j = idx + dir;
    if (idx < 0 || j < 0 || j >= this.tabs.length) {
      return false;
    }
    const arr = this.tabs.slice();
    const tmp = arr[idx];
    arr[idx] = arr[j];
    arr[j] = tmp;
    this.tabs = arr;
    return true;
  }

  // ── 事件路由（按 sessionId 找到所属标签）────────────────────────────────
  // 事件回调来自 native 线程（TSFN），处理链抛出的未捕获异常会导致 jscrash 闪退，
  // 因此整体兜底捕获并记录
  onEvent(sid: number, type: number, data: Uint8Array): void {
    try {
      this.handleEvent(sid, type, data);
    } catch (e) {
      hilog.error(DOMAIN, 'meatcore', 'onEvent err type=%{public}d: %{public}s', type, JSON.stringify(e));
    }
  }

  private handleEvent(sid: number, type: number, data: Uint8Array): void {
    if (type >= EVT_PROBE) {
      hilog.info(DOMAIN, 'meatcore', 'evt sid=%{public}d type=%{public}d len=%{public}d',
        sid, type, data.byteLength);
    }
    // 主机在线探测（全局事件，与标签无关）：侧栏红绿点
    if (type === EVT_PROBE) {
      const probeStr = this.decoder.decodeToString(data);
      hilog.info(DOMAIN, 'meatcore', 'probe raw: %{public}s sessions=%{public}d',
        probeStr, this.sessions.length);
      try {
        const r = JSON.parse(probeStr) as ProbeResult;
        let changed = false;
        this.sessions.forEach((s: Session): void => {
          if (s.host === r.host && parseInt(s.port || '22') === r.port && s.online !== (r.ok ? 1 : 0)) {
            s.online = r.ok ? 1 : 0;
            changed = true;
            }
        });
        hilog.info(DOMAIN, 'meatcore', 'probe done changed=%{public}s', String(changed));
        if (changed) {
          this.sessions = this.sessions.slice();
          this.saveAll();
          }
      } catch (e) {
        hilog.error(DOMAIN, 'meatcore', 'probe parse err: %{public}s', JSON.stringify(e));
      }
      return;
    }
    // 连接测试会话
    if (sid === this.testSid) {
      if (type === EVT_CONNECTED) {
        this.finishTest('连接成功', true);
      } else if (type === EVT_ERROR) {
        this.finishTest(this.decoder.decodeToString(data), true);
      } else if (type === EVT_DISCONNECTED && this.testResolve !== null) {
        this.finishTest('连接失败', false);
      }
      return;
    }
    const tab = this.tabs.find((t: TermTab): boolean => t.kind === 'terminal' && t.sessionId === sid);
    if (!tab) {
      // sid=0 的 EVT_ERROR 来自 Rust panic hook
      if (sid === 0 && type === EVT_ERROR) {
        const pmsg = this.decoder.decodeToString(data);
        hilog.error(DOMAIN, 'meatcore', 'rust panic: %{public}s', pmsg);
        promptAction.showToast({ message: 'PANIC: ' + pmsg.substring(0, 120), duration: 8000 });
      }
      return;
    }
    const isActive = tab.id === this.activeTabId;
    if (type === EVT_TERM_LINES) {
      // 新增历史行（段式带颜色）：仅入内存缓冲（每标签独立，关标签随对象释放）
      const active = this.tabs.find((t: TermTab): boolean => t.sessionId === sid);
      if (active) {
        const newSegs = this.parseSegLines(data);
        hilog.info(DOMAIN, 'meatcore', 'term lines +{public}d total={public}d', newSegs.length, active.histSegs.length + newSegs.length);
        const added = newSegs.length;
        active.histSegs.push(...newSegs);
        if (active.histSegs.length > 22000) {
          active.histSegs = active.histSegs.slice(-20000);
          }
        if (active.id === this.activeTabId) {
          const sm = active.histSegs.length;
          // 回看锚点：新行推入历史时视口跟随（保持所见内容不动）
          if (this.frame.viewOffset > 0) {
            this.frame.viewOffset = Math.min(sm, this.frame.viewOffset + added);
            }
          this.scheduleDraw();
          }
      }
    } else if (type === EVT_SCREEN) {
      // 本地回看中：保留该标签的本地视口位置（Rust 侧始终回实时屏 view_offset=0）
      const prevOffset = tab.frame.viewOffset;
      const newFrame = this.parseScreen(data);
      // 后台通知：记录最近输出时刻（用于判定「后台命令执行完成」）
      this.lastTermOutputTick = Date.now();
      if (AppStorage.get<boolean>('appInBackground') === true) {
        this.bgHadOutput = true;
      }
      // 文本高亮：对新帧逐行计算匹配区间（draw 直接消费缓存）
      if (this.highlightRules.length > 0) {
        this.hlCache = [];
        const hlLines = newFrame.lines;
        for (let r = 0; r < hlLines.length; r++) {
          this.hlCache.push(hlLines[r].length > 0
            ? computeHighlights(hlLines[r], this.highlightRules) : []);
          }
      }
      if (!this.firstScreenLogged.has(sid)) {
        this.firstScreenLogged.add(sid);
        const s = newFrame.lines.join(' | ').substring(0, 400);
        hilog.info(DOMAIN, 'meatcore', 'first screen sid=%{public}d rows=%{public}d: %{public}s', sid, newFrame.rows, s);
      }
      if (prevOffset > 0) {
        newFrame.viewOffset = Math.min(prevOffset, tab.histSegs.length);
      }
      tab.frame = newFrame;
      if (isActive) {
        this.frame = tab.frame;
        this.scheduleDraw();
      }
    } else if (type === EVT_CONNECTED) {
      tab.connected = true;
      tab.status = '已连接';
      tab.monitoring = false;
      this.showConnecting = false;
      this.showConnectFail = false;
      // 批量执行：连接成功即自动执行挂起命令，并更新批量结果状态
      if (tab.pendingCmd.length > 0) {
        const cmd = tab.pendingCmd;
        tab.pendingCmd = '';
        setTimeout((): void => {
          // 等待 shell 提示符稳定后再发送
          testNapi.writeInput(tab.sessionId, this.strBytes(cmd + '\r'));
        }, 500);
        this.updateBatchResult(tab.id, tab.sessionId, 'ok');
      }
      if (tab.session) {
        tab.session.lastUsed = new Date().toISOString();
      }
      // 自动采集一次系统信息：运行状态栏常驻显示硬件架构 / 操作系统
      // （sysinfoQuery 为一次性 exec，不随监控轮询；延迟确保 shell 就绪）
      setTimeout((): void => {
        if (tab.connected) {
          testNapi.sysinfoQuery(tab.sessionId);
        }
      }, 800);
      // 初始化该标签的 SFTP 状态
      tab.sftpPath = '/';
      tab.treeDirs.clear();
      tab.treeExpanded.clear();
      tab.treeExpanded.add('/'); // 登录后目录树默认展开根（对齐 meatshell）
      tab.selectedNames = [];
      // 初始化本地终端历史缓冲（仅内存，关标签随对象释放）
      tab.histSegs = [];
      this.tabs = this.tabs.slice();
      if (isActive) {
        this.status = tab.status;
        this.sftpPath = '/';
        this.selectedNames = [];
        this.rebuildTree();
        this.sftpList();
        // 首次连接：Canvas 在连接前已布局完成且之后尺寸不再变化，
        // 必须在此显式同步 PTY 尺寸（否则远端一直是初始 80x24）
        this.onTerminalResize();
        // 收起软键盘，把焦点交给终端
        setTimeout((): void => {
          try {
            inputMethod.getController().hideTextInput();
          } catch (e) {
            hilog.info(DOMAIN, 'meatcore', 'hideTextInput err');
            }
          if (this.activeTabId === tab.id) {
            this.getUIContext().getFocusController().requestFocus('terminal_area');
            }
        }, 300);
      }
    } else if (type === EVT_ERROR) {
      tab.status = '错误';
      // 系统信息采集失败（lspci/hostname 卡死等）：复位弹窗 loading
      if (this.sysInfoLoading) {
        this.sysInfoLoading = false;
      }
      // 下载失败/取消：关闭本地文件、删除半成品、记历史
      if (this.downloading) {
        this.failDownload();
      }
      // 任何 SFTP/下载错误都可能发生在请求途中，不复位会永久卡死
      // sftpListPath 的 loading 守卫（表现为"目录树只能点一次"）
      if (isActive) {
        this.resumeSftpQueue();
      }
      const msg = this.decoder.decodeToString(data);
      hilog.info(DOMAIN, 'meatcore', 'error sid=%{public}d: %{public}s', sid, msg);
      if (isActive) {
        this.status = tab.status;
      }
      // 连接中的错误 → 连接失败弹窗（不再静默卡「连接中」）；批量中则更新结果
      if (this.showConnecting) {
        this.showConnecting = false;
        this.connectFailMsg = msg.length > 0 ? msg : '连接失败';
        this.showConnectFail = true;
      } else {
        this.updateBatchResult(tab.id, tab.sessionId, 'fail');
      }
      if (isActive && !this.batchRunning) {
        promptAction.showToast({ message: '连接错误: ' + msg.substring(0, 80) });
      }
    } else if (type === EVT_DISCONNECTED) {
      hilog.info(DOMAIN, 'meatcore', 'disconnected sid=%{public}d', sid);
      tab.connected = false;
      tab.status = '已断开';
      tab.monitoring = false;
      // 连接中收到断开（服务器拒绝/断开）→ 连接失败弹窗；批量中更新结果
      if (this.showConnecting) {
        this.showConnecting = false;
        this.connectFailMsg = '连接被远端关闭';
        this.showConnectFail = true;
      } else if (this.batchRunning) {
        this.updateBatchResult(tab.id, tab.sessionId, 'fail');
      }
      tab.procs = [];
      tab.procQuerying = false;
      tab.tunnels = [];
      // 断开清空系统信息缓存：避免运行状态栏残留旧的硬件架构/操作系统
      tab.sysKv = {};
      tab.sysCpu = null;
      tab.sysMem = null;
      tab.sysSwap = null;
      tab.sysNets = [];
      tab.sysFss = [];
      this.tabs = this.tabs.slice();
      if (isActive) {
        this.status = tab.status;
        this.sftpEntries = [];
        this.selectedNames = [];
        this.tunnels = [];
        this.sftpTreeNodes = [];
      }
    } else if (type === EVT_MONITOR) {
      tab.monitoring = false;
      this.parseMonitor(tab, this.decoder.decodeToString(data));
    } else if (type === EVT_SYSINFO) {
      this.parseSysInfo(tab, this.decoder.decodeToString(data));
      this.tabs = this.tabs.slice();
      if (isActive && this.showSysInfo) {
        this.syncSysInfo(tab);
      }
    } else if (type === EVT_PROC) {
      this.parseProcs(tab, this.decoder.decodeToString(data));
      tab.procQuerying = false;
    } else if (type === EVT_CWD) {
      // 终端 cwd 跟随（shell 集成 OSC 7）：cd 后文件面板自动切到远端当前目录。
      // 同路径 Rust 端已去重；活动标签直接走 sftpTreeGoto（带 loading 队列守卫）
      const cwd = this.decoder.decodeToString(data);
      hilog.info(DOMAIN, 'meatcore', 'cwd evt: %{public}s panel=%{public}s active=%{public}s loading=%{public}s',
        cwd, tab.sftpPath, String(isActive), String(this.sftpLoading));
      if (cwd.startsWith('/') && cwd !== tab.sftpPath) {
        if (isActive) {
          this.selectedNames = [];
          this.sftpTreeGoto(cwd);
        } else {
          tab.sftpPath = cwd;
          }
      }
    } else if (type === EVT_SFTP_LIST) {
      this.parseSftpList(tab, this.decoder.decodeToString(data));
      // sftpLoading 是全局状态：无论响应所属标签是否活动都必须复位，
      // 否则切标签后 loading 永久卡死，cd 跟随等所有列目录全部失效
      this.resumeSftpQueue();
    } else if (type === EVT_SFTP_TEXT) {
      // 仅当发起请求的标签仍是活动标签时才弹出编辑器（防止切标签后误弹）
      if (isActive) {
        this.sftpLoading = false;
        this.sftpTextContent = this.decoder.decodeToString(data);
        this.sftpTextPath = this.joinPath(this.sftpPath, this.editorTargetName);
        this.sftpEditorTitle = this.sftpTextPath;
        this.showSftpTextEditor = true;
      }
    } else if (type === EVT_SFTP_DONE) {
      if (this.downloading) {
        // 下载完成：关文件 + 记历史 + 复位状态（finishDownload 内部已 resume 队列）
        this.finishDownload();
      } else {
        // loading 全局复位不依赖 isActive（同 EVT_SFTP_LIST，防切标签卡死）
        this.sftpLoading = false;
        if (this.pendingListPath.length > 0) {
          // 有排队的列目录请求则优先补发（否则 sftpList 刷新当前目录）
          this.resumeSftpQueue();
        } else if (isActive) {
          this.sftpList();
          }
      }
    } else if (type === EVT_TERM_TEXT) {
      // 终端搜索结果：JSON {"sm":快照时刻scrollMax,"hits":[全局行号...]}；
      // Rust 已同时将视口定位到第一处命中（随后的 EVT_SCREEN 会刷新绘制）
      try {
        const r = JSON.parse(this.decoder.decodeToString(data)) as TermSearchResult;
        this.termHitSm = r.sm;
        this.searchHitRows = r.hits;
        // 跳到第一个命中（Rust 已定位视口，这里同步高亮索引）
        this.searchCur = r.hits.length > 0 ? 0 : -1;
        this.draw();
      } catch (e) {
      }
    } else if (type === EVT_SFTP_DL_START) {
      // 下载开始：JSON {"name":..,"total":..}，记录总大小供进度显示
      try {
        const info = JSON.parse(this.decoder.decodeToString(data)) as DlStartInfo;
        if (info.total > 0) {
          this.downloadTotal = info.total;
          }
      } catch (e) {
      }
    } else if (type === EVT_SFTP_FILE) {
      // 下载：流式分块追加写入用户所选保存位置（DL_START 之后逐块到达）
      if (this.downloading && this.downloadFd >= 0) {
        try {
          fs.writeSync(this.downloadFd, data.buffer);
          this.downloadAcc += data.length;
          // 节流：每 512KB 刷新一次进度渲染与网速
          if (this.downloadAcc - this.downloadDone >= 512 * 1024) {
            this.downloadDone = this.downloadAcc;
            this.updateTransferSpeed(this.downloadAcc);
            }
        } catch (err) {
          hilog.error(DOMAIN, 'meatcore', 'download write err');
          this.failDownload();
          if (isActive) {
            promptAction.showToast({ message: '下载写入失败' });
            }
          }
      }
    } else if (type === EVT_TUNNEL) {
      // 隧道状态上报：按 key 增量更新（-L/-D/-R 启动/错误/关闭逐条回报）
      this.parseTunnel(tab, this.decoder.decodeToString(data));
    }
  }

  // 解析 EVT_TUNNEL JSON，增量更新 tab.tunnels；活动标签同步组件级镜像
  private parseTunnel(tab: TermTab, json: string): void {
    let info: TunnelInfo;
    try {
      info = JSON.parse(json) as TunnelInfo;
    } catch (e) {
      return;
    }
    const list = tab.tunnels.slice();
    const idx = list.findIndex((t: TunnelInfo): boolean => t.key === info.key);
    if (info.state === 'closed') {
      if (idx >= 0) {
        list.splice(idx, 1);
      }
    } else if (idx >= 0) {
      list.splice(idx, 1, info);
    } else {
      list.push(info);
    }
    tab.tunnels = list;
    if (tab.id === this.activeTabId) {
      this.tunnels = list;
    }
  }

  // 打开隧道添加对话框（默认 -L 本地转发）
  openTunnelDialog(): void {
    this.tunnelKind = 'L';
    this.tunnelListen = '';
    this.tunnelTarget = '';
    this.tunnelName = '';
    this.showTunnelDialog = true;
  }

  // 解析 "host:port"（host 可省略，默认 127.0.0.1）
  private parseHostPort(s: string): TunnelAddr | null {
    const str = s.trim();
    if (str === '') {
      return null;
    }
    const idx = str.lastIndexOf(':');
    if (idx < 0) {
      return null;
    }
    const host = idx === 0 ? '127.0.0.1' : str.substring(0, idx);
    const port = parseInt(str.substring(idx + 1));
    if (isNaN(port) || port <= 0 || port > 65535) {
      return null;
    }
    return { host: host, port: port };
  }

  // 提交隧道：组装规则字符串并调用 tunnelStart
  submitTunnel(): void {
    const t = this.activeTab;
    if (t.kind !== 'terminal' || !t.connected) {
      promptAction.showToast({ message: '请先连接会话' });
      return;
    }
    const listen = this.parseHostPort(this.tunnelListen);
    const target: TunnelAddr | null = this.tunnelKind === 'D'
      ? { host: '0.0.0.0', port: 0 }
      : this.parseHostPort(this.tunnelTarget);
    if (!listen || !target) {
      promptAction.showToast({ message: '请输入有效的监听地址与目标地址（host:port）' });
      return;
    }
    const sep = '\u001f';
    const rule = `${this.tunnelKind}${sep}${listen.host}${sep}${listen.port}${sep}${target.host}${sep}${target.port}${sep}${this.tunnelName.trim()}`;
    testNapi.tunnelStart(t.sessionId, rule);
    this.showTunnelDialog = false;
  }

  // 停止活动会话的全部隧道
  stopAllTunnels(): void {
    const t = this.activeTab;
    if (t.kind !== 'terminal' || !t.connected) {
      return;
    }
    testNapi.tunnelStop(t.sessionId);
  }

  // ── 连接测试（SessionDialog「测试连接」）────────────────────────────────
  testSession(s: Session): Promise<string> {
    return new Promise<string>((resolve: (v: string) => void) => {
      if (s.auth === 'key') {
        resolve('私钥认证暂未支持，请使用密码');
        return;
      }
      if (this.testSid !== -1) {
        resolve('已有测试进行中');
        return;
      }
      const sid = Date.now() % 1000000 + 1;
      this.testSid = sid;
      this.testResolve = resolve;
      this.testTimer = setTimeout((): void => {
        this.finishTest('连接超时', true);
      }, 15000);
      const isKey = s.auth === 'key';
      testNapi.createSession(sid, s.host, parseInt(s.port || '22'), s.user, s.password,
        isKey ? s.keyPath : '', isKey ? s.keyPassphrase : '');
    });
  }

  finishTest(msg: string, doDisconnect: boolean): void {
    if (this.testTimer !== -1) {
      clearTimeout(this.testTimer);
      this.testTimer = -1;
    }
    const r = this.testResolve;
    this.testResolve = null;
    if (doDisconnect && this.testSid !== -1) {
      testNapi.disconnect(this.testSid);
    }
    this.testSid = -1;
    if (r) {
      r(msg);
    }
  }

  // ── 会话 CRUD（欢迎页回调）─────────────────────────────────────────────
  saveAll(): void {
    const ctx = this.getUIContext().getHostContext();
    if (ctx) {
      SessionStore.save(ctx, this.sessions, this.extraGroups, this.collapsedGroups);
    }
  }

  dialogGroups(): string[] {
    const names: string[] = [];
    for (const s of this.sessions) {
      if (s.group !== '' && !names.includes(s.group)) {
        names.push(s.group);
      }
    }
    for (const g of this.extraGroups) {
      if (g !== '' && !names.includes(g)) {
        names.push(g);
      }
    }
    return names;
  }

  submitSession(s: Session): void {
    if (this.editingSession) {
      const idx = this.sessions.findIndex((x: Session): boolean => x.id === s.id);
      if (idx >= 0) {
        const arr = this.sessions.slice();
        arr.splice(idx, 1, s);
        this.sessions = arr;
      }
    } else {
      this.sessions = this.sessions.concat(s);
    }
    this.saveAll();
    this.showSessionDialog = false;
    this.editingSession = null;
  }

  duplicateSession(s: Session): void {
    const c = s.copy();
    c.name = s.displayName() + ' 副本';
    const idx = this.sessions.findIndex((x: Session): boolean => x.id === s.id);
    const arr = this.sessions.slice();
    arr.splice(idx + 1, 0, c);
    this.sessions = arr;
    this.saveAll();
  }

  removeSession(s: Session): void {
    this.sessions = this.sessions.filter((x: Session): boolean => x.id !== s.id);
    this.saveAll();
  }

  moveSession(s: Session, group: string): void {
    s.group = group;
    this.sessions = this.sessions.slice();
    this.saveAll();
  }

  // 分组内拖拽排序：与相邻同分组会话交换
  reorderSession(id: string, dir: number): boolean {
    const idx = this.sessions.findIndex((s: Session): boolean => s.id === id);
    if (idx < 0) {
      return false;
    }
    const g = this.sessions[idx].group;
    let j = idx + dir;
    while (j >= 0 && j < this.sessions.length && this.sessions[j].group !== g) {
      j += dir;
    }
    if (j < 0 || j >= this.sessions.length) {
      return false;
    }
    const arr = this.sessions.slice();
    const tmp = arr[idx];
    arr[idx] = arr[j];
    arr[j] = tmp;
    this.sessions = arr;
    return true;
  }

  toggleGroup(g: string): void {
    if (this.collapsedGroups.includes(g)) {
      this.collapsedGroups = this.collapsedGroups.filter((x: string): boolean => x !== g);
    } else {
      this.collapsedGroups = this.collapsedGroups.concat(g);
    }
    this.saveAll();
  }

  newGroup(name: string): void {
    if (!this.extraGroups.includes(name) && !this.dialogGroups().includes(name)) {
      this.extraGroups = this.extraGroups.concat(name);
      this.saveAll();
    }
  }

  renameGroup(oldName: string, newName: string): void {
    for (const s of this.sessions) {
      if (s.group === oldName) {
        s.group = newName;
      }
    }
    this.extraGroups = this.extraGroups.map((g: string): string => g === oldName ? newName : g);
    this.collapsedGroups = this.collapsedGroups.map((g: string): string => g === oldName ? newName : g);
    this.sessions = this.sessions.slice();
    this.saveAll();
  }

  deleteGroup(g: string): void {
    this.extraGroups = this.extraGroups.filter((x: string): boolean => x !== g);
    this.collapsedGroups = this.collapsedGroups.filter((x: string): boolean => x !== g);
    this.saveAll();
  }

  // 通用文本输入弹窗确认
  onTextInputOk(v: string): void {
    const mode = this.textInputMode;
    const target = this.textInputTarget;
    this.showTextInput = false;
    if (mode === 'new_group') {
      this.newGroup(v);
    } else if (mode === 'rename_group') {
      this.renameGroup(target, v);
    } else if (mode === 'rename_tab') {
      const tab = this.tabs.find((t: TermTab): boolean => t.id === target);
      if (tab) {
        tab.title = v;
        this.tabs = this.tabs.slice();
      }
    } else if (mode === 'rename_sftp') {
      // SFTP 重命名：target 为旧文件名
      this.sftpRenameEntry(this.sftpMenuTarget as SftpEntry, v);
      this.sftpMenuTarget = null;
    } else if (mode === 'new_sftp_dir') {
      testNapi.sftpMkdir(this.activeTab.sessionId, this.joinPath(this.sftpPath, v));
    } else if (mode === 'new_sftp_file') {
      this.sftpNewFile(v);
    } else if (mode === 'term_search') {
      this.startTermSearch(v);
    }
  }

  openTextInput(title: string, initial: string, mode: string, target: string): void {
    this.textInputTitle = title;
    this.textInputInitial = initial;
    this.textInputMode = mode;
    this.textInputTarget = target;
    this.showTextInput = true;
  }

  // ── 系统监控数据解析（写入指定标签）────────────────────────────────────
  parseMonitor(tab: TermTab, text: string): void {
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
        const parts = line.split(/\s+/);
        // 数据行判定：第二列是纯数字（header 的 "1024-blocks"/"1K-blocks" 含非数字字符；
        // 本地化 header 如 "文件系统" 也非数字，可一并跳过）
        if (parts.length >= 6 && /^\d+$/.test(parts[1])) {
          const path = parts[parts.length - 1];
          const sizeKb = parseInt(parts[1]) || 0;
          const availKb = parseInt(parts[3]) || 0;
          if (sizeKb > 0) {
            disks.push(new DiskInfo(path, this.fmtSize(availKb * 1024), this.fmtSize(sizeKb * 1024),
              Math.min(1, Math.max(0, (sizeKb - availKb) / sizeKb))));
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
      if (key.startsWith('Mem') || key.startsWith('Swap') || key === 'Buffers' || key === 'Cached') {
        const kv = rest.split(/\s+/);
        mem.set(key, parseInt(kv[0]) || 0);
      } else {
        const kv = rest.split(/\s+/).map((s: string): number => parseInt(s) || 0);
        if (kv.length >= 9) {
          netRxTx.set(key, [kv[0], kv[8]]);
          }
      }
    }

    if (cpu.length >= 5) {
      const idleIdx = 3;
      const iowaitIdx = 4;
      const total = cpu.reduce((a: number, b: number): number => a + b, 0);
      const idle = cpu[idleIdx] + (cpu[iowaitIdx] || 0);
      if (tab.cpuPrev.length >= 5) {
        const prevTotal = tab.cpuPrev.reduce((a: number, b: number): number => a + b, 0);
        const prevIdle = tab.cpuPrev[idleIdx] + (tab.cpuPrev[iowaitIdx] || 0);
        const dt = total - prevTotal;
        const di = idle - prevIdle;
        if (dt > 0) {
          tab.cpuUsage = Math.min(100, Math.max(0, Math.round((dt - di) / dt * 100)));
          }
      }
      tab.cpuPrev = cpu;
    }

    const memTotal = mem.get('MemTotal') || 0;
    const memAvail = mem.get('MemAvailable') || mem.get('MemFree') || 0;
    if (memTotal > 0) {
      tab.memUsage = Math.min(100, Math.round((memTotal - memAvail) / memTotal * 100));
      tab.memUsed = this.fmtSize((memTotal - memAvail) * 1024);
      tab.memTotal = this.fmtSize(memTotal * 1024);
    }
    const swapTotal = mem.get('SwapTotal') || 0;
    const swapFree = mem.get('SwapFree') || 0;
    if (swapTotal > 0) {
      tab.swapUsage = Math.min(100, Math.round((swapTotal - swapFree) / swapTotal * 100));
      tab.swapUsed = this.fmtSize((swapTotal - swapFree) * 1024);
      tab.swapTotal = this.fmtSize(swapTotal * 1024);
    }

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
      tab.netIface = iface;
      const now = Date.now();
      const dt = (now - tab.lastMonitorTick) / 1000;
      if (tab.lastMonitorTick > 0 && dt > 0.5) {
        const downRate = Math.max(0, (rx - tab.netPrev.rx) / dt);
        const upRate = Math.max(0, (tx - tab.netPrev.tx) / dt);
        tab.netDown = this.fmtRate(downRate);
        tab.netUp = this.fmtRate(upRate);
        // 采样入历史（保底窗口 60 个点，供 sparkline 渲染）
        tab.netHistory = tab.netHistory.concat(Math.min(1e6, downRate)).slice(-60);
        tab.localHistory = tab.localHistory.concat(0).slice(-60);
      }
      tab.lastMonitorTick = now;
      tab.netPrev = new NetCounter(rx, tx);
    }
    tab.diskList = disks.slice(0, 8);
  }

  // 解析 EVT_PROC（对齐 meatshell parse_process_block）：__ME__ 后为有效用户名，
  // __PS__ 后为 ps 行；首列非数字（表头 PID）自动跳过，命令列合并内部空格。
  private parseProcs(tab: TermTab, text: string): void {
    const meIdx = text.indexOf('__ME__');
    const psIdx = text.indexOf('__PS__');
    if (meIdx >= 0) {
      const meEnd = psIdx >= 0 ? psIdx : text.length;
      const meLine = text.substring(meIdx + 6, meEnd).trim().split('\n')[0].trim();
      if (meLine.length > 0) {
        tab.procUser = meLine;
      }
    }
    if (psIdx < 0) {
      return;
    }
    const rows: ProcRow[] = [];
    for (const raw of text.substring(psIdx + 6).split('\n')) {
      const line = raw.trim();
      if (line.length === 0) {
        continue;
      }
      const parts = line.split(/\s+/);
      if (parts.length < 5) {
        continue;
      }
      const pid = parseInt(parts[0]);
      if (isNaN(pid)) {
        continue; // 表头行 "PID USER ..."
      }
      const cpuV = parseFloat(parts[2]) || 0;
      rows.push({
        pid: String(pid),
        user: parts[1],
        cpu: cpuV.toFixed(1),
        mem: (parseFloat(parts[3]) || 0).toFixed(1),
        command: parts.slice(4).join(' '),
        cpuV: Math.min(100, Math.max(0, cpuV)),
      });
      if (rows.length >= 15) {
        break; // 远端 head -n 16 已限 top-15，此处兜底
      }
    }
    tab.procs = rows;
  }

  // ── SFTP 文件管理（按标签操作）─────────────────────────────────────────
  parseSftpList(tab: TermTab, txt: string): void {
    try {
      // 响应格式 {"path":"/xx","entries":[...]}：path 是请求路径。
      // 快速连点多个节点时"当前路径"已变，目录树数据必须按响应携带的
      // 请求路径归位（treeDirs 的键），否则挂错节点、展开后无内容
      const wrapper = JSON.parse(txt) as Record<string, Object>;
      const dirPath = wrapper['path'] as string;
      const arr = wrapper['entries'] as object[];
      const list: SftpEntry[] = [];
      for (const item of arr) {
        const obj = item as Record<string, Object>;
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
      const dirsOnly = list.filter((e: SftpEntry): boolean => e.isDir);
      // cd 补全专用响应：只填充补全列表，文件面板保持原目录（回车执行 cd 后经 OSC 7 跟随）
      if (this.cdPopupOpen && this.cdReqPath !== '' && dirPath === this.cdReqPath) {
        this.cdReqPath = '';
        tab.treeDirs.set(dirPath, dirsOnly);
        this.cdAllDirs = dirsOnly;
        this.cdEntries = dirsOnly.filter((e: SftpEntry): boolean => e.name.startsWith(this.cdPrefix));
        if (this.cdFromTab) {
          if (this.cdEntries.length === 1) {
            this.confirmCdEntry(0);
            return;
            }
          if (this.cdEntries.length > 1) {
            this.cdFromTab = false;
            }
          }
        return;
      }
      tab.treeDirs.set(dirPath, dirsOnly);
      tab.sftpEntries = list;
      // cd 补全：响应目录与补全目录一致时，按前缀过滤填充弹窗列表；
      // Tab 触发且唯一匹配 → 直接补全（shell Tab 语义），多项则列表待选
      if (this.cdPopupOpen && dirPath === this.cdBaseDir) {
        this.cdAllDirs = dirsOnly;
        this.cdEntries = dirsOnly.filter((e: SftpEntry): boolean => e.name.startsWith(this.cdPrefix));
        if (this.cdFromTab) {
          if (this.cdEntries.length === 1) {
            this.confirmCdEntry(0);
            return;
            }
          if (this.cdEntries.length > 1) {
            this.cdFromTab = false;
            }
          }
      }
      if (tab.id === this.activeTabId) {
        this.sftpEntries = list;
        this.rebuildTree();
      }
    } catch (e) {
      hilog.info(DOMAIN, 'meatcore', 'parseSftpList err: %{public}s', txt.substring(0, 100));
      tab.sftpEntries = [];
      if (tab.id === this.activeTabId) {
        this.sftpEntries = [];
      }
    }
  }

  // 按文件类型着色的图标颜色（对齐终端 ls 配色习惯）
  entryIconColor(e: SftpEntry): ResourceColor {
    if (e.isDir) {
      return '#e2c08d'; // 文件夹：金黄
    }
    const name = e.name.toLowerCase();
    const dot = name.lastIndexOf('.');
    const ext = dot >= 0 ? name.substring(dot + 1) : '';
    if (ext === '') {
      return '#4ade80'; // 无扩展名：可执行 / 二进制
    }
    if (['sh', 'bash', 'py', 'pl', 'rb', 'lua', 'js', 'ts', 'run', 'bin', 'exe', 'appimage', 'deb', 'rpm'].includes(ext)) {
      return '#4ade80'; // 脚本 / 可执行
    }
    if (['zip', 'tar', 'gz', 'tgz', 'bz2', 'xz', '7z', 'rar', 'jar', 'war', 'zst'].includes(ext)) {
      return '#f0883e'; // 压缩包
    }
    if (['png', 'jpg', 'jpeg', 'gif', 'bmp', 'svg', 'webp', 'ico'].includes(ext)) {
      return '#d2a8ff'; // 图片
    }
    if (['mp3', 'wav', 'flac', 'ogg', 'mp4', 'mkv', 'avi', 'mov', 'webm'].includes(ext)) {
      return '#f472b6'; // 音视频
    }
    if (['pdf', 'doc', 'docx', 'xls', 'xlsx', 'ppt', 'pptx'].includes(ext)) {
      return '#79c0ff'; // 办公文档
    }
    if (['conf', 'config', 'ini', 'json', 'yaml', 'yml', 'toml', 'xml', 'env', 'service'].includes(ext)) {
      return '#a5b4fc'; // 配置
    }
    return T_TEXT_SECONDARY; // 普通文本 / 其他
  }

  rebuildTree(): void {
    const t = this.activeTab;
    if (t.kind !== 'terminal') {
      this.sftpTreeNodes = [];
      return;
    }
    const nodes: SftpTreeNode[] = [];
    const walk = (path: string, depth: number): void => {
      const name = path === '/' ? '/' : path.substring(path.lastIndexOf('/') + 1);
      const dirs = t.treeDirs.get(path) || [];
      const expanded = t.treeExpanded.has(path);
      nodes.push(new SftpTreeNode(path, name, depth, expanded, dirs.length > 0));
      if (expanded) {
        for (const d of dirs) {
          const child = this.joinPath(path, d.name);
          walk(child, depth + 1);
          }
      }
    };
    if (!t.treeDirs.has('/')) {
      nodes.push(new SftpTreeNode('/', '/', 0, false, true));
    } else {
      walk('/', 0);
    }
    this.sftpTreeNodes = nodes;
  }

  sftpTreeClick(node: SftpTreeNode): void {
    const t = this.activeTab;
    // 单击目录：展开（懒加载）并在右侧显示该目录内容（对齐 meatshell）
    if (!t.treeExpanded.has(node.path)) {
      t.treeExpanded.add(node.path);
      if (!t.treeDirs.has(node.path)) {
        this.sftpListPath(node.path);
      } else {
        this.rebuildTree();
      }
    }
    this.sftpTreeGoto(node.path);
  }

  sftpTreeGoto(path: string): void {
    this.sftpPath = path;
    this.sftpListPath(path);
  }

  sftpList(): void {
    this.sftpListPath(this.sftpPath);
  }

  // forCd = cd 补全列目录：不改面板路径、响应由 parseSftpList 按 cdReqPath 识别后只喂补全。
  // 仍走 loading 队列（串行），避免与面板请求并发破坏 Rust 端 SFTP 通道
  sftpListPath(path: string, forCd: boolean = false): void {
    const t = this.activeTab;
    if (t.kind !== 'terminal' || !t.connected) {
      return;
    }
    if (this.sftpLoading) {
      // 记录最新意图，当前响应回来后补发
      hilog.info(DOMAIN, 'meatcore', 'sftpList queued: %{public}s forCd=%{public}s', path, String(forCd));
      this.pendingListPath = path;
      this.pendingForCd = forCd;
      return;
    }
    if (forCd) {
      this.cdReqPath = path;
    } else {
      // 先记录请求路径：parseSftpList 以 tab.sftpPath 为 treeDirs 存储键，
      // 不同步会导致子目录列表挂到旧节点、目录树展开后看不到内容
      t.sftpPath = path;
    }
    this.sftpLoading = true;
    testNapi.sftpList(t.sessionId, path);
  }

  // SFTP 操作完成后复位 loading 并补发排队请求
  resumeSftpQueue(): void {
    this.sftpLoading = false;
    if (this.pendingListPath.length > 0) {
      const next = this.pendingListPath;
      const forCd = this.pendingForCd;
      this.pendingListPath = '';
      this.pendingForCd = false;
      this.sftpListPath(next, forCd);
    }
  }

  sftpEnterDir(name: string): void {
    this.sftpPath = this.joinPath(this.sftpPath, name);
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
      // 双击文件 = 下载（对齐 meatshell）
      this.downloadEntry(e);
    }
  }

  // 手动双击检测：onClick 与 TapGesture(count:2) 同绑会互斥（多击手势永不
  // 触发），parallelGesture 实测也不可靠，改为在 onClick 内按 400ms 窗口计数
  private lastTapEntry: string = '';
  private lastTapAt: number = 0;

  entryTap(e: SftpEntry): void {
    const now = Date.now();
    if (this.lastTapEntry === e.name && now - this.lastTapAt < 400) {
      // 双击：先抵消两次单击造成的选中态，再执行打开/下载
      this.lastTapEntry = '';
      if (this.selectedNames.indexOf(e.name) >= 0) {
        this.selectedNames = this.selectedNames.filter((n: string): boolean => n !== e.name);
      }
      this.sftpOpenEntry(e);
      return;
    }
    this.lastTapEntry = e.name;
    this.lastTapAt = now;
    this.toggleSelect(e.name);
  }

  // ── 下载状态 ────────────────────────────────────────────────────────────
  // downloading=true 时 SFTP 面板显示下载进度条（文件名 + 百分比 + 取消按钮）
  @State downloading: boolean = false;
  @State downloadName: string = '';
  @State downloadDone: number = 0;
  @State downloadTotal: number = 0;
  private downloadAcc: number = 0;
  private downloadFd: number = -1;
  private downloadSaveUri: string = '';
  private downloadCanceled: boolean = false;

  // ── 传输管理弹窗（下载/上传时自动弹出：当前任务进度 + 网速 + 记录）──────
  @State showTransferManager: boolean = false;
  @State transferSpeed: string = '';
  private speedLastTick: number = 0;
  private speedLastBytes: number = 0;

  // ── 命令片段库（常用命令收藏，点击发送到当前终端执行）──────────────────
  @State snippets: Snippet[] = [];
  @State showSnippets: boolean = false;
  @State snippetName: string = '';
  @State snippetCmd: string = '';
  @State snippetEditId: string = '';  // 非空 = 编辑模式（保存时更新该条目）

  // ── 长命令完成通知（应用后台时命令输出停止 → 系统通知）──────────────────
  @State notifyOnDone: boolean = true;
  private lastTermOutputTick: number = 0;   // 最近一次终端输出时刻
  private bgHadOutput: boolean = false;     // 本次后台期间是否出现过输出
  private bgNotified: boolean = false;      // 本次后台已通知过（通知一次）

  // ── 连接状态弹窗（连接中 Spinner / 连接失败提示，均带转场动画）──────────
  @State showConnecting: boolean = false;
  @State connectingName: string = '';
  @State showConnectFail: boolean = false;
  @State connectFailMsg: string = '';

  // ── 批量命令执行（多选服务器并行执行同一命令）──────────────────────────
  @State showBatchExec: boolean = false;
  @State batchSelected: string[] = [];      // 选中的会话 id
  @State batchCmd: string = '';
  @State batchRunning: boolean = false;
  @State batchResults: BatchResult[] = [];  // {sid, name, state: connecting|ok|fail|skip}
  private batchSidSet: Set<number> = new Set();

  // ── 服务器监控大盘（聚合所有会话的监控指标）────────────────────────────
  @State showDashboard: boolean = false;

  // ── 文本高亮规则（预设 + 自定义，渲染时按正则着色）──────────────────────
  @State highlightRules: HighlightRule[] = [];
  @State showHlDialog: boolean = false;
  @State hlEditId: string = '';
  @State hlName: string = '';
  @State hlPattern: string = '';
  @State hlColor: string = '#FF5555';
  @State hlIgnoreCase: boolean = true;
  @State showHlPicker: boolean = false;   // 颜色选择器展开状态
  @State hlHue: number = 0;               // 色相滑块（0-360）
  private hlPresets: string[] = [
    '#FFB3BA', '#FFDFBA', '#FFFFBA', '#BAFFC9', '#BAE1FF', '#D5BAFF', '#E2E2E2', '#FFFFFF',
    '#FF5555', '#FF7B72', '#FF6E6E', '#E50000', '#D29922', '#E5C07B', '#F1FA8C', '#E5E500',
    '#3FB950', '#50FA7B', '#00D900', '#58A6FF', '#79C0FF', '#BD93F9', '#FF79C6', '#BC8CFF',
    '#8B949E', '#C9D1D9', '#93A1A1', '#6E7681', '#39C5CF', '#8FBCBB', '#1F6FEB', '#000000',
  ];
  // 每行高亮区间缓存（parseScreen 时计算，draw 直接消费）
  private hlCache: HlSpan[][] = [];

  // ── 传输记录（对齐 meatshell 传输记录面板，preferences 持久化）──────────
  @State transfers: TransferItem[] = [];
  private prefStore: dataPreferences.Preferences | null = null;

  // ── 详细系统信息（对齐 meatshell 系统信息窗口，手动触发一次性采集）──────
  @State showSysInfo: boolean = false;
  @State sysInfoKv: Record<string, string> = {};
  // Overview/CPU/GPU 预构建表格数据：@Builder 内禁止用方法读 @State
  // （ArkUI 不追踪方法内部依赖，会导致首次打开后数据到达不刷新）
  @State sysOverviewRows: string[][] = [];
  @State sysCpuCells: string[] = [];
  @State sysGpuCells: string[] = [];
  @State sysInfoCpu: SysCpuUsage | null = null;
  @State sysInfoMem: SysMemRow | null = null;
  @State sysInfoSwap: SysSwapRow | null = null;
  @State sysInfoNets: SysNetRow[] = [];
  @State sysInfoFss: SysFsRow[] = [];
  @State sysInfoLoading: boolean = false;

  // 下载：DocumentSavePicker 选保存位置 → 流式分块落盘（EVT_SFTP_FILE 逐块到达）
  async downloadEntry(e: SftpEntry): Promise<void> {
    const t = this.activeTab;
    if (t.kind !== 'terminal' || !t.connected) {
      promptAction.showToast({ message: '请先连接会话' });
      return;
    }
    if (this.downloading) {
      promptAction.showToast({ message: '已有下载进行中' });
      return;
    }
    this.loadTransfers();
    // 先选保存位置（默认文件名为远端文件名，重名由系统选择器确认覆盖）
    let uri = '';
    try {
      const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const savePicker = new picker.DocumentViewPicker(ctx);
      const opts = new picker.DocumentSaveOptions();
      opts.newFileNames = [e.name];
      const uris = await savePicker.save(opts);
      if (uris.length === 0) {
        return; // 用户取消选择保存位置
      }
      uri = uris[0];
    } catch (err) {
      promptAction.showToast({ message: '保存位置选择不可用' });
      return;
    }
    let fd = -1;
    try {
      const file = fs.openSync(uri, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
      fd = file.fd;
    } catch (err) {
      promptAction.showToast({ message: '无法写入所选位置' });
      return;
    }
    this.downloadFd = fd;
    this.downloadSaveUri = uri;
    this.downloadName = e.name;
    this.downloadDone = 0;
    this.downloadAcc = 0;
    this.downloadTotal = 0;
    this.downloadCanceled = false;
    this.downloading = true;
    this.sftpLoading = true;
    this.resetTransferSpeed();
    this.showTransferManager = true; // 自动弹出传输管理
    const rc = testNapi.sftpDownload(t.sessionId, this.joinPath(this.sftpPath, e.name));
    if (rc !== 0) {
      this.downloading = false;
      this.sftpLoading = false;
      try {
        fs.closeSync(fd);
      } catch (e2) {
      }
      promptAction.showToast({ message: '下载启动失败(' + rc + ')' });
    }
  }

  // 下载完成：关文件 + 记历史 + 复位状态
  private finishDownload(): void {
    if (this.downloadFd >= 0) {
      try {
        fs.closeSync(this.downloadFd);
      } catch (e) {
      }
      this.downloadFd = -1;
    }
    this.downloading = false;
    this.resetTransferSpeed();
    this.addTransfer(this.downloadName, this.downloadAcc, '已完成');
    promptAction.showToast({ message: '下载完成: ' + this.downloadName });
    this.downloadSaveUri = '';
    this.resumeSftpQueue();
  }

  // 下载失败/取消：关文件、删除半成品、记历史、复位状态
  private failDownload(): void {
    if (this.downloadFd >= 0) {
      try {
        fs.closeSync(this.downloadFd);
      } catch (e) {
      }
      this.downloadFd = -1;
    }
    if (this.downloadSaveUri.length > 0) {
      try {
        fs.unlinkSync(this.downloadSaveUri);
      } catch (e) {
      }
    }
    this.downloading = false;
    this.resetTransferSpeed();
    this.addTransfer(this.downloadName, this.downloadAcc, this.downloadCanceled ? '已取消' : '失败');
    this.downloadSaveUri = '';
    this.resumeSftpQueue();
  }

  // 追加一条传输记录并持久化（最多保留 50 条）
  private addTransfer(name: string, size: number, status: string, dir: string = '下载'): void {
    const now = new Date();
    const pad = (n: number): string => (n < 10 ? '0' + n : '' + n);
    const disp = dir === '上传'
      ? this.joinPath(this.sftpPath, name)
      : this.downloadSaveUri.replace('file://docs/storage/Users/currentUser', '');
    const item: TransferItem = {
      name: name,
      size: size,
      time: pad(now.getHours()) + ':' + pad(now.getMinutes()),
      status: status,
      path: disp,
      dir: dir
    };
    this.transfers = [item, ...this.transfers].slice(0, 50);
    this.saveTransfers();
  }

  // 从 preferences 加载传输记录（懒加载，仅首次）
  private async loadTransfers(): Promise<void> {
    if (this.prefStore) {
      return;
    }
    try {
      const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const store = await dataPreferences.getPreferences(ctx, 'transfers');
      this.prefStore = store;
      const raw = (await store.get('list', '')) as string;
      if (raw.length > 0) {
        const arr = JSON.parse(raw) as TransferItem[];
        // 兼容旧版本记录：补默认方向为「下载」
        arr.forEach((t: TransferItem): void => {
          if (!t.dir) {
            t.dir = '下载';
            }
        });
        this.transfers = arr;
      }
    } catch (e) {
    }
  }

  private saveTransfers(): void {
    const write = (): void => {
      if (this.prefStore) {
        this.prefStore.put('list', JSON.stringify(this.transfers)).then((): void => {
          this.prefStore?.flush();
        });
      }
    };
    if (!this.prefStore) {
      this.loadTransfers().then((): void => {
        write();
      });
      return;
    }
    write();
  }

  clearTransfers(): void {
    this.transfers = [];
    this.saveTransfers();
  }

  openTransfers(): void {
    this.loadTransfers();
    this.showTransferManager = true;
  }

  // ── 命令片段库 ─────────────────────────────────────────────────────────
  // 从偏好存储加载（uiPrefStore 在 loadTermPrefs 初始化）
  private loadSnippets(): void {
    if (!this.uiPrefStore) {
      return;
    }
    try {
      const raw = this.uiPrefStore.getSync('snippetList', '') as string;
      if (raw.length > 0) {
        this.snippets = JSON.parse(raw) as Snippet[];
      }
    } catch (e) {
      hilog.error(DOMAIN, 'meatcore', 'loadSnippets err');
    }
  }

  private saveSnippets(): void {
    if (!this.uiPrefStore) {
      return;
    }
    try {
      this.uiPrefStore.putSync('snippetList', JSON.stringify(this.snippets));
      this.uiPrefStore.flush();
    } catch (e) {
      hilog.error(DOMAIN, 'meatcore', 'saveSnippets err');
    }
  }

  // 新增片段：名称留空时自动取命令前 16 字符
  addSnippet(): void {
    const cmd = this.snippetCmd.trim();
    if (cmd.length === 0) {
      promptAction.showToast({ message: '请输入命令内容' });
      return;
    }
    const name = this.snippetName.trim().length > 0
      ? this.snippetName.trim()
      : (cmd.length > 16 ? cmd.substring(0, 16) + '…' : cmd);
    const item: Snippet = { id: Date.now().toString(), name: name, command: cmd };
    this.snippets = [item, ...this.snippets].slice(0, 100);
    this.snippetName = '';
    this.snippetCmd = '';
    this.saveSnippets();
  }

  removeSnippet(id: string): void {
    this.snippets = this.snippets.filter((s: Snippet): boolean => s.id !== id);
    this.saveSnippets();
  }

  // ── 批量命令执行 ───────────────────────────────────────────────────────
  // 勾选/取消勾选服务器
  toggleBatchSel(id: string): void {
    if (this.batchSelected.includes(id)) {
      this.batchSelected = this.batchSelected.filter((x: string): boolean => x !== id);
    } else {
      this.batchSelected = this.batchSelected.concat(id);
    }
  }

  batchSelectAll(on: boolean): void {
    this.batchSelected = on
      ? this.sessions.filter((s: Session): boolean => s.online !== 0).map((s: Session): string => s.id)
      : [];
  }

  // 顶部全选是否所有在线服务器均已选中
  private allOnlineSelected(): boolean {
    const online = this.sessions.filter((s: Session): boolean => s.online !== 0);
    return online.length > 0 && online.every((s: Session): boolean => this.batchSelected.includes(s.id));
  }

  // 分组内在线（非离线）服务器
  private groupOnlineSessions(g: string): Session[] {
    return this.sessionsOfGroup(g).filter((s: Session): boolean => s.online !== 0);
  }

  // 分组内在线服务器是否全部选中
  private groupBatchAllSelected(g: string): boolean {
    const online = this.groupOnlineSessions(g);
    return online.length > 0 && online.every((s: Session): boolean => this.batchSelected.includes(s.id));
  }

  // 切换分组全选（仅在线服务器；离线不参与）
  private toggleGroupBatchSel(g: string): void {
    const online = this.groupOnlineSessions(g);
    if (online.length === 0) {
      return;
    }
    const set = new Set(this.batchSelected);
    if (this.groupBatchAllSelected(g)) {
      for (const s of online) {
        set.delete(s.id);
      }
    } else {
      for (const s of online) {
        set.add(s.id);
      }
    }
    this.batchSelected = Array.from(set);
  }

  // 发起批量执行：已连接的立即发送；未连接的连接成功后自动执行（pendingCmd）
  execBatch(): void {
    const cmd = this.batchCmd.trim();
    if (cmd.length === 0) {
      promptAction.showToast({ message: '请输入要执行的命令' });
      return;
    }
    if (this.batchSelected.length === 0) {
      promptAction.showToast({ message: '请至少选择一台服务器' });
      return;
    }
    this.batchRunning = true;
    this.batchResults = [];
    this.batchSidSet = new Set<number>();
    for (const sid of this.batchSelected) {
      const s = this.sessions.find((x: Session): boolean => x.id === sid);
      if (!s) {
        continue;
      }
      const existTab = this.tabs.find((t: TermTab): boolean => t.session !== null &&
        t.session.id === s.id);
      if (existTab && existTab.connected) {
        // 已连接：直接发送
        setTimeout((): void => {
          testNapi.writeInput(existTab.sessionId, this.strBytes(cmd + '\r'));
        }, 200);
        this.batchResults = this.batchResults.concat(
          { tabId: existTab.id, sid: existTab.sessionId, name: s.displayName(), state: 'ok' });
        this.batchSidSet.add(existTab.sessionId);
      } else {
        const tab = this.connectSession(s, cmd);
        this.batchResults = this.batchResults.concat(
          { tabId: tab.id, sid: -1, name: s.displayName(), state: 'connecting' });
        this.batchSidSet.add(tab.sessionId);
      }
    }
    // 全部结束后自动收尾（约 30s：等待慢速连接）
    setTimeout((): void => {
      this.batchRunning = false;
    }, 30000);
  }

  // 批量结果状态更新（EVT_CONNECTED / EVT_ERROR / EVT_DISCONNECTED 回调）
  private updateBatchResult(tabId: string, sid: number, state: string): void {
    if (!this.batchRunning) {
      return;
    }
    this.batchResults = this.batchResults.map((r: BatchResult): BatchResult =>
      r.tabId === tabId && r.state === 'connecting' ?
        { tabId: r.tabId, sid: sid, name: r.name, state: state } : r);
  }

  // 开始编辑片段：表单填充内容，保存时更新原条目
  editSnippet(id: string): void {
    const s = this.snippets.find((x: Snippet): boolean => x.id === id);
    if (!s) {
      return;
    }
    this.snippetEditId = id;
    this.snippetName = s.name;
    this.snippetCmd = s.command;
  }

  // 保存编辑中的片段（updateSnippetEdit 由面板「保存修改」按钮调用）
  updateSnippetEdit(): void {
    if (this.snippetEditId.length === 0) {
      return;
    }
    const cmd = this.snippetCmd.trim();
    if (cmd.length === 0) {
      promptAction.showToast({ message: '请输入命令内容' });
      return;
    }
    const name = this.snippetName.trim().length > 0
      ? this.snippetName.trim()
      : (cmd.length > 16 ? cmd.substring(0, 16) + '…' : cmd);
    this.snippets = this.snippets.map((s: Snippet): Snippet =>
      s.id === this.snippetEditId ? { id: s.id, name: name, command: cmd } : s);
    this.snippetEditId = '';
    this.snippetName = '';
    this.snippetCmd = '';
    this.saveSnippets();
  }

  // 片段排序：dir=-1 上移 / 1 下移
  moveSnippet(id: string, dir: number): void {
    const idx = this.snippets.findIndex((s: Snippet): boolean => s.id === id);
    const next = idx + dir;
    if (idx < 0 || next < 0 || next >= this.snippets.length) {
      return;
    }
    const arr = this.snippets.slice();
    const tmp = arr[idx];
    arr[idx] = arr[next];
    arr[next] = tmp;
    this.snippets = arr;
    this.saveSnippets();
  }

  // 导出片段到 JSON 文件（系统保存选择器）
  exportSnippets(): void {
    if (this.snippets.length === 0) {
      promptAction.showToast({ message: '暂无片段可导出' });
      return;
    }
    try {
      const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const savePicker = new picker.DocumentViewPicker(ctx);
      const opts = new picker.DocumentSaveOptions();
      opts.newFileNames = ['quickshell_snippets.json'];
      savePicker.save(opts).then((uris: Array<string>): void => {
        if (uris.length === 0) {
          return;
          }
        const file = fs.openSync(uris[0], fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
        fs.writeSync(file.fd, JSON.stringify(this.snippets));
        fs.closeSync(file.fd);
        promptAction.showToast({ message: '片段已导出' });
      }).catch((_e: BusinessError): void => {
      });
    } catch (e) {
      promptAction.showToast({ message: '导出失败' });
    }
  }

  // 导入片段（JSON 文件，与导出格式一致；按 id 去重合并）
  importSnippets(): void {
    try {
      const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const pk = new picker.DocumentViewPicker(ctx);
      const opts = new picker.DocumentSelectOptions();
      opts.fileSuffixFilters = ['.json'];
      pk.select(opts).then((uris: Array<string>): void => {
        if (uris.length === 0) {
          return;
          }
        const file = fs.openSync(uris[0], fs.OpenMode.READ_ONLY);
        const stat = fs.statSync(file.fd);
        const buf = new ArrayBuffer(stat.size);
        fs.readSync(file.fd, buf);
        fs.closeSync(file.fd);
        const arr = JSON.parse(this.decoder.decodeToString(new Uint8Array(buf))) as Snippet[];
        if (!Array.isArray(arr)) {
          promptAction.showToast({ message: '文件格式不正确' });
          return;
          }
        const ids = new Set(this.snippets.map((s: Snippet): string => s.id));
        const merged = this.snippets.slice();
        arr.forEach((s: Snippet): void => {
          if (s.id && s.command) {
            const item: Snippet = { id: ids.has(s.id) ? Date.now().toString() + Math.random() : s.id,
              name: s.name || s.command, command: s.command };
            ids.add(item.id);
            merged.push(item);
            }
        });
        this.snippets = merged.slice(0, 100);
        this.saveSnippets();
        promptAction.showToast({ message: '已导入片段' });
      }).catch((_e: BusinessError): void => {
      });
    } catch (e) {
      promptAction.showToast({ message: '导入失败' });
    }
  }

  // 发送片段到当前终端并执行（追加回车）
  sendSnippet(command: string): void {
    if (!this.isTerminalActive() || !this.activeTab.connected) {
      promptAction.showToast({ message: '请先连接会话' });
      return;
    }
    this.showSnippets = false;
    this.sendTermBytes(this.strBytes(command + '\r'));
  }

  // ── 标签页切换：镜像状态双向同步 ────────────────────────────────────────

  // 取消当前下载：Rust 置位取消标志 → EVT_ERROR → failDownload 删除半成品
  cancelDownload(): void {
    this.downloadCanceled = true;
    testNapi.sftpDownloadCancel(this.activeTab.sessionId);
  }

  // ── 上传状态 ────────────────────────────────────────────────────────────
  // uploading=true 时 SFTP 面板显示进度条（文件名 + 百分比 + 取消按钮）
  @State uploading: boolean = false;
  @State uploadName: string = '';
  // 节流渲染：uploadDone 每累计 ~512KB 或最后一块才更新一次（避免每 64KB 触发重绘）
  @State uploadDone: number = 0;
  @State uploadTotal: number = 0;
  private uploadAcc: number = 0;
  private uploadQueue: string[] = [];

  uploadAction(): void {
    const t = this.activeTab;
    if (t.kind !== 'terminal' || !t.connected) {
      promptAction.showToast({ message: '请先连接会话' });
      return;
    }
    if (this.uploading) {
      promptAction.showToast({ message: '已有上传进行中' });
      return;
    }
    try {
      const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const docPicker = new picker.DocumentViewPicker(ctx);
      docPicker.select({ maxSelectNumber: 5 }).then((uris: string[]): void => {
        if (uris.length === 0) {
          return;
          }
        this.uploadQueue = uris.slice();
        this.uploading = true;
        this.resetTransferSpeed();
        this.showTransferManager = true; // 自动弹出传输管理
        this.uploadNext();
      }).catch((e: BusinessError): void => {
        hilog.info(DOMAIN, 'meatcore', 'picker select err %{public}d', e.code);
      });
    } catch (e) {
      promptAction.showToast({ message: '文件选择器不可用' });
    }
  }

  // 队列串行上传：每个文件完成后自动上传下一个
  private async uploadNext(): Promise<void> {
    while (this.uploadQueue.length > 0 && this.uploading) {
      const uri = this.uploadQueue.shift() as string;
      await this.uploadOne(uri);
    }
    // 队列耗尽：复位上传状态（成功后目录刷新由 EVT_SFTP_DONE 事件驱动）
    this.uploading = false;
    this.resetTransferSpeed();
  }

  // 上传单个文件：fs 分块读取 → NAPI 分块写入远端
  private async uploadOne(uri: string): Promise<void> {
    let file: fs.File | null = null;
    try {
      file = fs.openSync(uri, fs.OpenMode.READ_ONLY);
      let size = 0;
      try {
        size = fs.statSync(uri).size;
      } catch (e) {
        size = 0; // stat 失败时进度只显示已传字节
      }
      const name = file.name;
      this.uploadName = name;
      this.uploadDone = 0;
      this.uploadAcc = 0;
      this.uploadTotal = size;
      const rc = testNapi.sftpUploadBegin(this.activeTab.sessionId,
        this.joinPath(this.sftpPath, name));
      if (rc !== 0) {
        promptAction.showToast({ message: '上传启动失败(' + rc + ')' });
        return;
      }
      const buf = new ArrayBuffer(65536);
      const chunk = new Uint8Array(buf);
      while (true) {
        const n = await fs.read(file.fd, buf);
        if (n <= 0) {
          break;
          }
        const view = n === buf.byteLength ? chunk : chunk.subarray(0, n);
        const rc2 = testNapi.sftpUploadChunk(this.activeTab.sessionId, view);
        if (rc2 !== 0) {
          throw new Error('chunk rc=' + rc2);
          }
        this.uploadAcc += n;
        // 节流：每 512KB 或最后一块刷新一次进度渲染与网速
        if (this.uploadAcc - this.uploadDone >= 512 * 1024 || n < buf.byteLength) {
          this.uploadDone = this.uploadAcc;
          this.updateTransferSpeed(this.uploadAcc);
          }
      }
      testNapi.sftpUploadEnd(this.activeTab.sessionId);
      this.addTransfer(name, size, '已完成', '上传');
      promptAction.showToast({ message: '上传完成: ' + name });
    } catch (e) {
      // 用户取消时 uploading 已复位，不再重复提示
      if (this.uploading) {
        testNapi.sftpUploadCancel(this.activeTab.sessionId);
        const msg = e instanceof Error ? e.message : '';
        promptAction.showToast({ message: '上传失败: ' + (msg.length > 0 ? msg : '未知错误') });
      }
    } finally {
      if (file) {
        try {
          fs.closeSync(file.fd);
        } catch (e) {
          }
      }
    }
  }

  // 取消当前上传：清理远端半成品（Rust 侧 remove_file），停止剩余队列
  cancelUpload(): void {
    this.uploading = false;
    this.uploadQueue = [];
    testNapi.sftpUploadCancel(this.activeTab.sessionId);
  }

  // 查看/编辑：文本方式打开
  sftpViewEntry(e: SftpEntry): void {
    this.editorTargetName = e.name;
    this.sftpLoading = true;
    testNapi.sftpReadText(this.activeTab.sessionId, this.joinPath(this.sftpPath, e.name));
  }

  // 右键/长按菜单目标（null = 关闭）
  @State fileMenuEntry: SftpEntry | null = null;
  // 空白处菜单（文件栏空白右键/长按 → 新建/刷新）
  @State blankMenuOpen: boolean = false;
  // 右键菜单弹出位置（窗口坐标 vp，跟随鼠标/长按点）
  @State menuX: number = 0;
  @State menuY: number = 0;
  @State menuAreaW: number = 0;
  @State menuAreaH: number = 0;
  // 菜单打开时刻：用于遮罩防误关（右键 Press 打开后同一次操作的合成事件不关闭菜单）
  private menuOpenedAt: number = 0;
  // 重命名等跨弹窗引用
  sftpMenuTarget: SftpEntry | null = null;
  // 目录树宽度（可拖动分隔条调整，160~420px，对齐 meatshell 自由拖放）
  @State sftpTreeWidth: number = 240;
  @State treeDragHover: boolean = false;
  private treeWidthStart: number = 240;
  // 左侧快速连接栏宽度（可拖动分隔条调整，180~480px）
  @State sidebarWidth: number = 236;
  @State sidebarDragHover: boolean = false;
  private sidebarWidthStart: number = 236;
  // 右侧运行状态栏宽度（左缘可拖动分隔条调整，180~480px，对齐左侧栏交互）
  @State monitorWidth: number = 228;
  @State monitorDragHover: boolean = false;
  private monitorWidthStart: number = 228;
  // 终端区高度占主区百分比（与 SFTP 区之间水平分隔条可拖，15~90%）；默认命令行区域最大
  @State terminalHeightPct: number = 60;
  @State termVDragHover: boolean = false;
  private termHStart: number = 36;
  private mainAreaH: number = 0;

  openFileMenu(e: SftpEntry, x: number, y: number): void {
    this.fileMenuEntry = e;
    this.sftpMenuTarget = e;
    this.blankMenuOpen = false;
    this.menuOpenedAt = Date.now();
    this.setMenuPos(x, y);
  }

  // 文件栏空白处右键/长按：仅目录级操作（新建文件夹/新建文件/刷新）
  openBlankMenu(x: number, y: number): void {
    this.fileMenuEntry = null;
    this.blankMenuOpen = true;
    this.menuOpenedAt = Date.now();
    this.setMenuPos(x, y);
  }

  // 手势触发点 → 窗口 vp 坐标（globalDisplayX/Y 即全局显示 vp 坐标，全屏窗口与窗口坐标一致）
  private gestureWindowPos(g: GestureEvent): number[] {
    const f = g.fingerList.length > 0 ? g.fingerList[0] : null;
    if (f && f.globalDisplayX !== undefined && f.globalDisplayY !== undefined) {
      return [f.globalDisplayX, f.globalDisplayY];
    }
    return [0, 0];
  }

  // 菜单弹出位置：跟随触发点，并钳制在窗口内（预留菜单尺寸）
  private menuRawX: number = -1;
  private menuRawY: number = -1;

  private setMenuPos(x: number, y: number): void {
    this.menuRawX = Number.isFinite(x) ? x : -1;
    this.menuRawY = Number.isFinite(y) ? y : -1;
    this.clampMenuPos();
  }

  // 依据原始触发点与窗口尺寸计算菜单位置（遮罩 onAreaChange 后会重算一次）
  private clampMenuPos(): void {
    if (this.menuRawX < 0 || this.menuRawY < 0 || (this.menuRawX === 0 && this.menuRawY === 0)) {
      // 触摸长按无窗口坐标时回退居中
      this.menuX = Math.max(0, this.menuAreaW / 2 - 100);
      this.menuY = Math.max(0, this.menuAreaH / 2 - 160);
      return;
    }
    // 菜单宽 200，最高约 8 项 ≈ 300vp
    this.menuX = Math.min(Math.max(0, this.menuRawX), Math.max(0, this.menuAreaW - 212));
    this.menuY = Math.min(Math.max(0, this.menuRawY), Math.max(0, this.menuAreaH - 300));
  }

  sftpCopyPath(e: SftpEntry): void {
    const data = pasteboard.createPlainTextData(this.joinPath(this.sftpPath, e.name));
    pasteboard.getSystemPasteboard().setData(data);
    promptAction.showToast({ message: '路径已复制' });
  }

  sftpRenameEntry(e: SftpEntry, newName: string): void {
    if (newName.length === 0 || newName === e.name) {
      return;
    }
    testNapi.sftpRename(this.activeTab.sessionId,
      this.joinPath(this.sftpPath, e.name), this.joinPath(this.sftpPath, newName));
  }

  sftpNewFile(name: string): void {
    testNapi.sftpWriteText(this.activeTab.sessionId, this.joinPath(this.sftpPath, name), '');
  }

  private editorTargetName: string = '';

  joinPath(dir: string, name: string): string {
    if (dir === '/') {
      return '/' + name;
    }
    return dir + '/' + name;
  }

  sftpDelete(e: SftpEntry): void {
    testNapi.sftpRm(this.activeTab.sessionId, this.joinPath(this.sftpPath, e.name), e.isDir ? 1 : 0);
  }

  sftpMkdirAction(): void {
    testNapi.sftpMkdir(this.activeTab.sessionId, this.joinPath(this.sftpPath, '新建文件夹'));
  }

  sftpSaveText(): void {
    testNapi.sftpWriteText(this.activeTab.sessionId, this.sftpTextPath, this.sftpTextContent);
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

  // ── 布局交互（选择 / 剪贴板）────────────────────────────────────────────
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

  copySelected(): void {
    if (!this.isTerminalActive() || !this.activeTab.connected) {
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

  deleteSelected(): void {
    if (this.selectedNames.length === 0) {
      return;
    }
    for (const n of this.selectedNames) {
      const e = this.sftpEntries.find((x: SftpEntry): boolean => x.name === n);
      if (e) {
        testNapi.sftpRm(this.activeTab.sessionId, this.joinPath(this.sftpPath, n), e.isDir ? 1 : 0);
      }
    }
    this.selectedNames = [];
  }

  // ── 终端屏幕解析 / 绘制 ────────────────────────────────────────────────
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
    f.cursorCol = dv.getUint32(off, true);
    off += 4;
    f.isAlt = data[off];
    off += 1;
    f.scrollMax = dv.getUint32(off, true);
    off += 4;
    f.viewOffset = dv.getUint32(off, true);
    off += 4;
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
        const col = dv.getUint16(off + 5, true);
        const cells = dv.getUint16(off + 7, true);
        const textLen = dv.getUint16(off + 9, true);
        off += 11;
        let fg = '';
        let bg = '';
        if (fgCode === 257) {
          const r0 = data[off];
          const g0 = data[off + 1];
          const b0 = data[off + 2];
          off += 3;
          fg = '#' + [r0, g0, b0].map((x: number): string => x.toString(16).padStart(2, '0')).join('');
        } else if (fgCode > 0) {
          fg = idxToColor(fgCode - 1);
          }
        if (bgCode === 257) {
          const r0 = data[off];
          const g0 = data[off + 1];
          const b0 = data[off + 2];
          off += 3;
          bg = '#' + [r0, g0, b0].map((x: number): string => x.toString(16).padStart(2, '0')).join('');
        } else if (bgCode > 0) {
          bg = idxToColor(bgCode - 1);
          }
        const sub = data.subarray(off, off + textLen);
        off += textLen;
        const text = this.decoder.decodeToString(sub);
        segs.push(new ScreenSegment(fg, bg, (flags & 1) !== 0, (flags & 2) !== 0, col, cells, text));
        lineText += text;
      }
      off = lineEnd;
      f.segs.push(segs);
      f.lines.push(lineText);
    }
    return f;
  }

  // 解析历史行段数据（EVT_TERM_LINES payload）：每行 = lineLen(u16) + segCount(u8) + 段序列，
  // 段格式与 parseScreen 完全一致，返回每行一段数组。
  parseSegLines(data: Uint8Array): ScreenSegment[][] {
    const dv = new DataView(data.buffer, data.byteOffset, data.byteLength);
    const rows: ScreenSegment[][] = [];
    const end = data.byteLength;
    let off = 0;
    while (off + 3 <= end) {
      const lineLen = dv.getUint16(off, true);
      off += 2;
      const lineEnd = off + lineLen;
      const segCount = data[off];
      off += 1;
      const segs: ScreenSegment[] = [];
      for (let i = 0; i < segCount && off < lineEnd; i++) {
        const fgCode = dv.getUint16(off, true);
        const bgCode = dv.getUint16(off + 2, true);
        const flags = data[off + 4];
        const col = dv.getUint16(off + 5, true);
        const cells = dv.getUint16(off + 7, true);
        const textLen = dv.getUint16(off + 9, true);
        off += 11;
        let fg = '';
        let bg = '';
        if (fgCode === 257) {
          const r0 = data[off];
          const g0 = data[off + 1];
          const b0 = data[off + 2];
          off += 3;
          fg = '#' + [r0, g0, b0].map((x: number): string => x.toString(16).padStart(2, '0')).join('');
        } else if (fgCode > 0) {
          fg = idxToColor(fgCode - 1);
          }
        if (bgCode === 257) {
          const r0 = data[off];
          const g0 = data[off + 1];
          const b0 = data[off + 2];
          off += 3;
          bg = '#' + [r0, g0, b0].map((x: number): string => x.toString(16).padStart(2, '0')).join('');
        } else if (bgCode > 0) {
          bg = idxToColor(bgCode - 1);
          }
        const sub = data.subarray(off, off + textLen);
        off += textLen;
        const text = this.decoder.decodeToString(sub);
        segs.push(new ScreenSegment(fg, bg, (flags & 1) !== 0, (flags & 2) !== 0, col, cells, text));
      }
      off = lineEnd;
      rows.push(segs);
    }
    return rows;
  }

  // 回看视图：用本地历史段缓冲绘制（与实时屏一致带彩色，底部实时屏行也走段渲染）
  drawHistoryView(): void {
    const ctx = this.context;
    const hist = this.activeTab.histSegs;
    const sb = hist.length;
    // 防御性 clamp：本地缓存不足时（大量输出省略/裁剪）不越界画空白
    const back = Math.min(this.frame.viewOffset, sb);
    const rows = this.frame.rows;
    ctx.clearRect(0, 0, this.canvasW, this.canvasH);
    ctx.font = this.termFontPx + 'px monospace';
    ctx.textBaseline = 'middle';
    ctx.save();
    ctx.translate(0, this.overscrollY);
    for (let r = 0; r < rows; r++) {
      const gi = sb - back + r; // 视口行 r ↔ 全局行
      let segs: ScreenSegment[] = [];
      if (gi >= 0) {
        if (gi < sb) {
          segs = hist[gi] ?? [];
        } else {
          segs = this.frame.segs[gi - sb] ?? [];
          }
      }
      const y = r * this.cellH + TERM_PAD_T;
      for (const seg of segs) {
        const x = TERM_PAD_L + seg.col * this.cellW;
        const effFg = seg.inverse ? (seg.bg.length > 0 ? seg.bg : COL_BG)
          : (seg.fg.length > 0 ? seg.fg : termFgColor());
        const effBg = seg.inverse ? (seg.fg.length > 0 ? seg.fg : termFgColor()) : seg.bg;
        if (effBg.length > 0) {
          ctx.fillStyle = effBg;
          ctx.fillRect(x, y, Math.max(1, seg.cells) * this.cellW, this.cellH);
          }
        ctx.fillStyle = effFg;
        ctx.font = (seg.bold || this.termBoldNormal ? 'bold ' : '') + this.termFontPx + 'px monospace';
        ctx.fillText(seg.text, x, y + this.cellH / 2 - 1);
      }
    }
    // 滚动条（与实时屏共用样式，历史范围以本地缓存行数为准）
    if (sb > 0) {
      const trackX = this.canvasW - 9;
      const trackTop = TERM_PAD_T + 4;
      const trackH = this.canvasH - TERM_PAD_T * 2 - 8;
      const total = sb + this.frame.rows;
      const thumbH = Math.max(28, Math.floor(trackH * this.frame.rows / total));
      const maxScroll = Math.max(1, sb);
      const thumbY = trackTop + (trackH - thumbH) * (1 - back / maxScroll);
      ctx.fillStyle = T_ACCENT;
      ctx.fillRect(trackX, trackTop, 6, trackH);
      ctx.fillStyle = '#b4b9c4';
      ctx.fillRect(trackX, thumbY, 6, thumbH);
    }
    ctx.restore();
    // 回看角标（提示处于历史视图）
    ctx.fillStyle = '#5A5A6A';
    ctx.fillText('-- 历史回看（新输出到达时保持位置，输入可返回实时） --',
      TERM_PAD_L, this.canvasH - 20);
  }

  // 合并式重绘：同一事件批次内多次请求只画一次（find / 等高频输出防卡死）；
  // 渲染帧率限制（设置-渲染）：0=自动（每事件批立即重绘），30/60 = 按帧间隔合流
  scheduleDraw(): void {
    if (this.drawPending) {
      return;
    }
    this.drawPending = true;
    const interval = this.rendererFps > 0 ? Math.round(1000 / this.rendererFps) : 0;
    setTimeout((): void => {
      this.drawPending = false;
      this.draw();
    }, interval);
  }

  // 终端绘制 —— 一比一对齐 meatshell terminal_view.slint：
  // 所有 span 按 (row, col) × cell 网格绝对定位（CJK 宽字符不错位）；
  // 空白 cell 由 Rust 侧按 " " 归并下发（htop/btop 彩色面板背景完整）；
  // inverse 反显交换 fg/bg；默认前景 term-fg(#d4d4d4)；左 10px / 顶 8px 内边距
  draw(): void {
    const ctx = this.context;
    ctx.clearRect(0, 0, this.canvasW, this.canvasH); // 画布为纯内容层（背景由壁纸/蒙层提供）
    ctx.font = this.termFontPx + 'px monospace';
    ctx.textBaseline = 'middle'; // 字形在行格内垂直居中，消除行底大块空隙

    // 本地回看视图：历史行纯文本绘制（实时屏恢复后回到彩色渲染）
    if (this.frame.viewOffset > 0) {
      this.drawHistoryView();
      return;
    }

    const segsAll = this.frame.segs;
    // 文件模块折叠：终端网格贴画布底部绘制（提示符落在命令行区域底部）
    const padTop = TERM_PAD_T;
    ctx.save();
    ctx.translate(0, this.overscrollY);
    // 搜索命中行高亮（视口行 r ↔ 全局行 scrollMax-viewOffset+r）
    if (this.searchHitRows.length > 0 && this.searchTerm.length > 0) {
      const base = this.frame.scrollMax - this.frame.viewOffset;
      ctx.fillStyle = '#54e8e85a';
      for (let r = 0; r < this.frame.rows; r++) {
        if (this.searchHitRows.includes(base + r)) {
          ctx.fillRect(TERM_PAD_L, r * this.cellH + padTop,
            this.canvasW - TERM_PAD_L - 12, this.cellH);
          }
      }
    }
    // 划选高亮（画在背景之上、文字之下；accent 40%，对齐 meatshell）
    if (this.hasActiveSelection()) {
      const box = this.selNormalized();
      for (let r = box[0]; r <= box[2] && r < this.frame.rows; r++) {
        const from = r === box[0] ? box[1] : 0;
        const to = r === box[2] ? box[3] : (this.frame.cols - 1);
        if (to < from) {
          continue;
          }
        ctx.fillStyle = '#664a90e2';
        ctx.fillRect(TERM_PAD_L + from * this.cellW, r * this.cellH + padTop,
          (to - from + 1) * this.cellW, this.cellH);
      }
    }
    for (let r = 0; r < segsAll.length; r++) {
      const segs = segsAll[r];
      const y = r * this.cellH + padTop;
      const rowHl = this.hlCache[r] ?? [];
      for (const seg of segs) {
        const x = TERM_PAD_L + seg.col * this.cellW;
        // inverse：交换前景/背景。默认色互换规则对齐 meatshell vt_span_colors：
        // 文字 = 原bg（默认→term-bg 深色），底色 = 原fg（默认→term-fg 亮色）
        const effFg = seg.inverse ? (seg.bg.length > 0 ? seg.bg : COL_BG)
          : (seg.fg.length > 0 ? seg.fg : termFgColor());
        const effBg = seg.inverse ? (seg.fg.length > 0 ? seg.fg : termFgColor()) : seg.bg;
        if (effBg.length > 0) {
          ctx.fillStyle = effBg;
          ctx.fillRect(x, y, Math.max(1, seg.cells) * this.cellW, this.cellH);
          }
        ctx.font = (seg.bold || this.termBoldNormal ? 'bold ' : '') + this.termFontPx + 'px monospace';
        // 文本高亮：seg 字符范围与匹配区间求交，命中段用规则色绘制
        const segStart = seg.col;
        const segEnd = segStart + seg.text.length;
        if (rowHl.length > 0 && segEnd > segStart) {
          const chunks: HlSpan[] = [];
          for (const h of rowHl) {
            const s = Math.max(h.s, segStart);
            const e = Math.min(h.e, segEnd);
            if (e > s) {
              chunks.push({ s: s, e: e, color: h.color });
              }
            }
          if (chunks.length > 0) {
            chunks.sort((a: HlSpan, b: HlSpan): number => a.s - b.s);
            let cursor = segStart;
            for (const c of chunks) {
              if (c.s > cursor) {
                ctx.fillStyle = effFg;
                ctx.fillText(seg.text.substring(cursor - segStart, c.s - segStart),
                  TERM_PAD_L + cursor * this.cellW, y + this.cellH / 2 - 1);
                }
              ctx.fillStyle = c.color;
              ctx.fillText(seg.text.substring(c.s - segStart, c.e - segStart),
                TERM_PAD_L + c.s * this.cellW, y + this.cellH / 2 - 1);
              cursor = c.e;
              }
            if (cursor < segEnd) {
              ctx.fillStyle = effFg;
              ctx.fillText(seg.text.substring(cursor - segStart),
                TERM_PAD_L + cursor * this.cellW, y + this.cellH / 2 - 1);
              }
            continue;
            }
          }
        ctx.fillStyle = effFg;
        ctx.fillText(seg.text, x, y + this.cellH / 2 - 1);
      }
    }

    // 光标：三种样式（块状覆盖+反色字符 / 竖线 / 下划线），颜色可自定义
    if (this.isTerminalActive() && this.activeTab.connected && this.cursorVisible
      && this.frame.cursorRow < this.frame.segs.length) {
      const cx = TERM_PAD_L + this.frame.cursorCol * this.cellW;
      const cy = this.frame.cursorRow * this.cellH + padTop;
      ctx.fillStyle = this.cursorColorHex;
      if (this.cursorStyle === 'bar') {
        ctx.fillRect(cx, cy, 2, this.cellH);
      } else if (this.cursorStyle === 'underline') {
        ctx.fillRect(cx, cy + this.cellH - 3, this.cellW, 3);
      } else {
        ctx.fillRect(cx, cy, this.cellW, this.cellH);
        ctx.fillStyle = COL_BG;
        const curLine = this.frame.lines[this.frame.cursorRow];
        if (this.frame.cursorCol < curLine.length) {
          ctx.fillText(curLine.charAt(this.frame.cursorCol), cx, cy + this.cellH / 2 - 1);
          }
      }
    }

    if (!this.isTerminalActive() || !this.activeTab.connected) {
      const empty = this.frame.lines.every((l: string): boolean => l.trim().length === 0);
      if (empty) {
        ctx.fillStyle = '#5A5A6A';
        const hint = this.activeTab.status === '连接中...' ? '连接中...' : '未连接';
        ctx.fillText(hint, TERM_PAD_L, this.canvasH / 2 - 8);
      }
    }

    // 滚动条（对齐 meatshell：右缘细条，有历史时显示；回看中高亮）
    if (this.isTerminalActive() && this.frame.scrollMax > 0) {
      const trackX = this.canvasW - 9;
      const trackTop = TERM_PAD_T + 4;
      const trackH = this.canvasH - TERM_PAD_T * 2 - 8;
      const total = this.frame.scrollMax + this.frame.rows;
      const thumbH = Math.max(28, Math.floor(trackH * this.frame.rows / total));
      const maxScroll = Math.max(1, this.frame.scrollMax);
      const thumbY = trackTop + (trackH - thumbH)
        * (1 - this.frame.viewOffset / maxScroll);
      ctx.fillStyle = this.frame.viewOffset > 0 ? T_ACCENT : '#4a4e59';
      ctx.fillRect(trackX, trackTop, 6, trackH);
      ctx.fillStyle = '#b4b9c4';
      ctx.fillRect(trackX, thumbY, 6, thumbH);
    }
    ctx.restore();
  }

  // ── 划选复制（对齐 meatshell：拖拽高亮 → 松手复制；双击选词；按键清除）──
  private selNormalized(): number[] {
    let r1 = this.selStartRow;
    let c1 = this.selStartCol;
    let r2 = this.selEndRow;
    let c2 = this.selEndCol;
    if (r1 > r2 || (r1 === r2 && c1 > c2)) {
      const tr = r1; const tc = c1;
      r1 = r2; c1 = c2; r2 = tr; c2 = tc;
    }
    return [r1, c1, r2, c2];
  }

  private hasActiveSelection(): boolean {
    return this.selStartRow >= 0 && this.selEndRow >= 0
      && (this.selStartRow !== this.selEndRow || this.selStartCol !== this.selEndCol);
  }

  clearSelection(): void {
    if (this.selStartRow < 0 && this.selEndRow < 0) {
      return;
    }
    this.selStartRow = -1;
    this.selStartCol = -1;
    this.selEndRow = -1;
    this.selEndCol = -1;
    this.selMoved = false;
    this.draw();
  }

  copySelection(): void {
    if (!this.hasActiveSelection()) {
      return;
    }
    const box = this.selNormalized();
    const r1 = box[0]; const c1 = box[1]; const r2 = box[2]; const c2 = box[3];
    const lines: string[] = [];
    for (let r = r1; r <= r2 && r < this.frame.lines.length; r++) {
      const line = this.frame.lines[r] ?? '';
      const from = r === r1 ? Math.min(c1, line.length) : 0;
      const to = r === r2 ? Math.min(c2 + 1, line.length) : line.length;
      if (to > from) {
        lines.push(line.substring(from, to).trimEnd());
      }
    }
    const text = lines.join('\n');
    if (text.length === 0) {
      return;
    }
    const data = pasteboard.createPlainTextData(text);
    this.lastCopied = text;
    pasteboard.getSystemPasteboard().setData(data).then((): void => {
      hilog.info(DOMAIN, 'meatcore', 'copy ok len=%{public}d', text.length);
      promptAction.showToast({ message: '已复制到剪贴板' });
    }).catch((e: BusinessError): void => {
      hilog.error(DOMAIN, 'meatcore', 'copy err %{public}d %{public}s', e.code, e.message);
      promptAction.showToast({ message: '复制失败' });
    });
  }

  // 双击选词：从命中格向两侧扩展单词字符（对齐 meatshell select-word）
  selectWord(row: number, col: number): void {
    if (row < 0 || row >= this.frame.lines.length) {
      return;
    }
    const line = this.frame.lines[row];
    if (col >= line.length) {
      return;
    }
    const isWord = (ch: string): boolean =>
      /[A-Za-z0-9_.\-/@:~]/.test(ch);
    if (!isWord(line.charAt(col))) {
      return;
    }
    let from = col;
    let to = col;
    while (from > 0 && isWord(line.charAt(from - 1))) {
      from--;
    }
    while (to < line.length - 1 && isWord(line.charAt(to + 1))) {
      to++;
    }
    this.selStartRow = row;
    this.selStartCol = from;
    this.selEndRow = row;
    this.selEndCol = to;
    this.selMoved = true;
    this.draw();
    this.copySelection();
  }

  // ── 终端粘贴（对齐 meatshell paste-from-clipboard）──────────────────────
  pasteToTerminal(): void {
    if (!this.isTerminalActive() || !this.activeTab.connected) {
      promptAction.showToast({ message: '未连接，无法粘贴' });
      return;
    }
    pasteboard.getSystemPasteboard().getData((err: BusinessError, data: pasteboard.PasteData) => {
      if (err) {
        hilog.error(DOMAIN, 'meatcore', 'paste getData err %{public}d %{public}s', err.code, err.message);
        promptAction.showToast({ message: '读取剪贴板失败' });
        return;
      }
      const text = data?.getPrimaryText() ?? '';
      if (text.length === 0 && this.lastCopied.length > 0) {
        // 模拟器剪贴板不落盘的回退：用应用内最近复制内容
        this.writePaste(this.lastCopied);
        return;
      }
      if (text.length === 0) {
        promptAction.showToast({ message: '剪贴板为空' });
        return;
      }
      this.writePaste(text);
    });
  }

  private writePaste(text: string): void {
    // 终端粘贴约定：换行统一为 \r（readline 视为回车），与 meatshell 一致
    const payload = text.replace(/\r\n/g, '\r').replace(/\n/g, '\r');
    // 确认多行粘贴（设置-输入）：含换行时先弹确认窗口
    if (this.pasteConfirmMulti && payload.indexOf('\r') >= 0) {
      this.pasteConfirmText = payload;
      return;
    }
    this.sendTermBytes(this.strBytes(payload));
    promptAction.showToast({ message: '已粘贴' });
  }

  confirmPaste(): void {
    const payload = this.pasteConfirmText;
    this.pasteConfirmText = '';
    this.sendTermBytes(this.strBytes(payload));
    promptAction.showToast({ message: '已粘贴' });
  }

  // 统一的终端发送入口：cd 补全弹窗打开时拦截导航键操作弹窗，其余跟踪缓冲后写入 PTY
  private sendTermBytes(bytes: Uint8Array): void {
    if (this.cdPopupOpen && this.activeTab.connected) {
      // 单字节导航键：Enter 确认 / Esc 关闭（Esc 仍发往 shell）。
      // Tab 不在此拦截：必须透传给 shell 走 bash readline 原生补全。
      // 旧实现把 Tab 交给 confirmCdEntry——堡垒机会话 SFTP 被禁、本地列表
      // 永远为空，confirmCdEntry(-1) 会直接发送回车，把用户输入的命令
      // （如 `cd /h`）原样执行（-bash: No such file or directory）。
      if (bytes.length === 1) {
        const b = bytes[0];
        if (b === 13) {
          this.confirmCdEntry(this.cdSelIndex);
          return;
          }
        if (b === 27) {
          this.closeCdPopup();
          testNapi.writeInput(this.activeTab.sessionId, bytes);
          return;
          }
      }
      // 箭头为 ESC[A/B/C/D 三字节序列：↑↓ 选择、→ 确认、← 关闭
      if (bytes.length === 3 && bytes[0] === 0x1b && bytes[1] === 0x5b) {
        const c = bytes[2];
        if (c === 65) {
          this.moveCdSel(-1);
          return;
          }
        if (c === 66) {
          this.moveCdSel(1);
          return;
          }
        if (c === 67) {
          this.confirmCdEntry(Math.max(0, this.cdSelIndex));
          return;
          }
        if (c === 68) {
          this.closeCdPopup();
          return;
          }
      }
    }
    this.trackCdInput(bytes);
    testNapi.writeInput(this.activeTab.sessionId, bytes);
  }

  private moveCdSel(d: number): void {
    const n = this.cdEntries.length;
    if (n === 0) {
      this.cdSelIndex = -1;
      return;
    }
    let i = this.cdSelIndex + d;
    if (i < -1) {
      i = n - 1;
    }
    if (i >= n) {
      i = -1;
    }
    this.cdSelIndex = i;
    if (i >= 0) {
      this.cdScroller.scrollToIndex(i, true);
    }
  }

  // 确认补全：i>=0 补全对应子目录（tail = 去掉已输入前缀后的剩余部分）；
  // i<0（头行）= 执行当前输入（发送回车）
  private confirmCdEntry(i: number): void {
    if (i >= 0 && i < this.cdEntries.length) {
      const tail = this.cdEntries[i].name.substring(this.cdPrefix.length) + '/';
      this.cdBuf += tail;
      this.cdSelIndex = -1;
      this.cdPrefix = '';
      testNapi.writeInput(this.activeTab.sessionId, this.strBytes(tail));
      this.maybeCdComplete(); // 自动列出下一级
    } else {
      this.closeCdPopup();
      this.cdBuf = '';
      testNapi.writeInput(this.activeTab.sessionId, Uint8Array.of(13));
    }
  }

  private closeCdPopup(): void {
    if (this.cdPopupOpen) {
      this.cdPopupOpen = false;
      this.cdEntries = [];
      this.cdSelIndex = -1;
      this.cdFromTab = false;
      this.cdReqPath = '';
    }
  }

  // 跟踪终端输入：近似维护当前命令行缓冲（可打印字符 / 退格 / 回车 / Ctrl+C）
  private trackCdInput(bytes: Uint8Array): void {
    for (const b of bytes) {
      if (b === 13) {
        this.cdBuf = '';
        this.closeCdPopup();
      } else if (b === 127 || b === 8) {
        this.cdBuf = this.cdBuf.substring(0, Math.max(0, this.cdBuf.length - 1));
        this.closeCdPopup();
      } else if (b === 3) {
        this.cdBuf = '';
        this.closeCdPopup();
      } else if (b >= 32 && b < 127) {
        this.cdBuf += String.fromCharCode(b);
      } else {
        // 箭头 / Tab / 其他控制序列无法跟踪，清空缓冲
        this.cdBuf = '';
        this.closeCdPopup();
      }
    }
    this.maybeCdComplete();
  }

  // 远端路径归一化（/ 与 .. 处理），返回以 / 开头的绝对路径
  private normalizeRemote(p: string): string {
    const parts: string[] = [];
    for (const seg of p.split('/')) {
      if (seg === '' || seg === '.') {
        continue;
      }
      if (seg === '..') {
        parts.pop();
        continue;
      }
      parts.push(seg);
    }
    return '/' + parts.join('/');
  }

  // 预设壁纸渐变（缩略图与终端底层共用）
  private wallpaperGradient(wp: string): Array<[ResourceColor, number]> {
    if (wp === 'light') {
      return [['#dfe3ea', 0], ['#f5f7fa', 1]];
    }
    if (wp === 'fantasy') {
      return [['#3b2a63', 0], ['#0e1226', 1]];
    }
    if (wp === 'ms') {
      return [['#243456', 0], ['#101726', 1]];
    }
    return [['#1a2233', 0], ['#10141c', 1]]; // dark
  }

  // 终端画布背景：有壁纸时半透明（遮罩滑条控制透过程度），否则不透明。
  // 注意 ArkUI 8 位颜色为 #AARRGGBB（alpha 在前）
  private termBgWithAlpha(): string {
    if (this.wallpaper === 'none') {
      return COL_BG;
    }
    const a = Math.round(Math.min(100, Math.max(0, this.wallpaperOpacity)) * 2.55)
      .toString(16).padStart(2, '0');
    return '#' + a + COL_BG.substring(1);
  }

  // 自定义壁纸：文件选择器选图 → 复制进应用沙箱 → 解码为 PixelMap → 设为 custom
  pickWallpaper(): void {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    const pk = new picker.DocumentViewPicker(ctx);
    const opts = new picker.DocumentSelectOptions();
    pk.select(opts).then((uris: Array<string>): void => {
      if (uris.length === 0) {
        return;
      }
      const dstPath = ctx.filesDir + '/wallpaper_img';
      const src = fs.openSync(uris[0], fs.OpenMode.READ_ONLY);
      const dst = fs.openSync(dstPath, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
      fs.copyFileSync(src.fd, dst.fd);
      fs.closeSync(src.fd);
      fs.closeSync(dst.fd);
      this.customWallpaperPath = dstPath;
      this.wallpaper = 'custom';
      this.saveTermPrefs();
      this.loadWallpaperPixelMap();
      this.draw();
    }).catch((_e: BusinessError): void => {
      promptAction.showToast({ message: '壁纸导入失败' });
    });
  }

  // 沙箱图片 → PixelMap（绕开 Image file:// 首帧加载时序问题），
  // 并采样提取壁纸平均主色（沉浸式蒙层基色，对齐原版"适配壁纸颜色"）
  loadWallpaperPixelMap(): void {
    if (this.customWallpaperPath === '') {
      this.wallpaperPixelMap = null;
      return;
    }
    const src = image.createImageSource(this.customWallpaperPath);
    src.createPixelMap().then((pm: image.PixelMap): void => {
      this.wallpaperPixelMap = pm;
      this.extractDominantFrom(pm);
      this.draw();
    }).catch((_e: BusinessError): void => {
      this.wallpaperPixelMap = null;
    });
  }

  // 从 PixelMap 缩略采样求平均 RGB（PixelMap 像素序为 BGRA），得出主色 hex
  private extractDominantFrom(pm: image.PixelMap): void {
    pm.getImageInfo().then((info: image.ImageInfo): Promise<ArrayBuffer> => {
      const buf = new ArrayBuffer(info.size.width * info.size.height * 4);
      return pm.readPixelsToBuffer(buf).then((): ArrayBuffer => buf);
    }).then((buf: ArrayBuffer): void => {
      const u8 = new Uint8Array(buf);
      let r = 0;
      let g = 0;
      let b = 0;
      let n = 0;
      for (let i = 0; i + 3 < u8.length; i += 4) {
        b += u8[i];
        g += u8[i + 1];
        r += u8[i + 2];
        n++; // BGRA 序
      }
      if (n === 0) {
        return;
      }
      const hex = (v: number): string => Math.round(v / n).toString(16).padStart(2, '0');
      this.wallpaperDominant = '#' + hex(r) + hex(g) + hex(b);
      this.syncWallpaperTint();
    }).catch((_e: BusinessError): void => {
    });
  }

  // 输入缓冲跟踪补全：
  //   `cd <路径>/`（以 / 结尾）→ 列该目录全部子目录
  //   `cd <路径><段>`（部分段）→ 沿用当前列表按前缀过滤
  private maybeCdComplete(): void {
    const t = this.activeTab;
    if (!this.isTerminalActive() || !t.connected) {
      this.closeCdPopup();
      return;
    }
    const buf = this.cdBuf;
    const mAll = /^cd\s+(\S*\/)$/.exec(buf);
    const mPart = /^cd\s+(\S+)$/.exec(buf);
    if (mAll) {
      const target = mAll[1];
      const abs = target.startsWith('/') ? this.normalizeRemote(target)
        : this.normalizeRemote(this.joinPath(t.sftpPath, target));
      if (this.cdPopupOpen && abs === this.cdBaseDir) {
        return; // 同目录不重复请求
      }
      this.cdBaseDir = abs;
      this.cdPrefix = '';
      this.cdAllDirs = [];
      this.cdEntries = [];
      this.cdSelIndex = -1;
      this.cdFromTab = false;
      this.cdPopupOpen = true;
      this.sftpListPath(abs, true);
      return;
    }
    if (mPart) {
      const full = mPart[1];
      const cut = full.lastIndexOf('/');
      const seg = cut >= 0 ? full.substring(cut + 1) : full;
      const base = cut >= 0 ? this.normalizeRemote(full.substring(0, cut + 1))
        : this.normalizeRemote(t.sftpPath);
      if (this.cdBaseDir !== base) {
        // 基目录变化：请求父目录列表（按已输入段过滤）
        this.cdBaseDir = base;
        this.cdPrefix = seg;
        this.cdAllDirs = [];
        this.cdEntries = [];
        this.cdSelIndex = -1;
        this.cdFromTab = false;
        this.cdPopupOpen = true;
        this.sftpListPath(base, true);
        return;
      }
      // 基目录不变：仅按新前缀过滤当前列表（弹窗保持打开）
      this.cdPrefix = seg;
      this.cdSelIndex = -1;
      this.cdFromTab = false; // 用户手动输入，退出 Tab 自动补全模式
      this.cdEntries = this.cdAllDirs.filter((e: SftpEntry): boolean => e.name.startsWith(seg));
      return;
    }
    this.closeCdPopup();
  }

  // ── 多行粘贴确认弹窗（设置-输入：确认多行粘贴）────────────────────────
  @Builder
  pasteConfirmDialog() {
    Stack({ alignContent: Alignment.Center }) {
      Column()
        .width('100%')
        .height('100%')
        .onClick((): void => {
          this.pasteConfirmText = '';
        })
      Column({ space: 12 }) {
        Text('粘贴多行内容')
          .fontSize(FS_MD + 2)
          .fontColor(COL_FG)
        Text('即将发送 ' + (this.pasteConfirmText.split('\r').length) + ' 行内容，多行粘贴可能触发远端执行多条命令。')
          .fontSize(FS_SM)
          .fontColor(T_TEXT_SECONDARY)
        Column() {
          ForEach(this.pasteConfirmText.split('\r').slice(0, 4), (line: string, i: number) => {
            Text((i + 1) + '  ' + (line.length > 0 ? line : '（空行）'))
              .fontSize(FS_XS)
              .fontColor(T_TEXT_SECONDARY)
              .width('100%')
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }, (line: string, i: number): string => i + '|' + line)
          if (this.pasteConfirmText.split('\r').length > 4) {
            Text('…')
              .fontSize(FS_XS)
              .fontColor(COL_FG_DIM)
            }
          }
        .width('100%')
        .padding(8)
        .borderRadius(RADIUS_SM)
        .backgroundColor(T_TERM_BG)
        .border({ width: 1, color: T_BORDER_STRONG })
        Row({ space: 10 }) {
          Button('取消')
            .layoutWeight(1)
            .height(32)
            .fontSize(FS_SM)
            .backgroundColor(T_BG_ELEVATED)
            .fontColor(T_TEXT_PRIMARY)
            .onClick((): void => {
              this.pasteConfirmText = '';
            })
          Button('粘贴')
            .layoutWeight(1)
            .height(32)
            .fontSize(FS_SM)
            .backgroundColor(COL_ACCENT)
            .fontColor(Color.White)
            .onClick((): void => {
              this.confirmPaste();
            })
          }
        .width('100%')
      }
      .width(380)
      .padding(16)
      .backgroundColor(this.panelBlur(COL_PANEL))
      .backdropBlur(24)
      .borderRadius(RADIUS_LG)
      .border({ width: 1, color: T_BORDER_STRONG })
      .transition(TransitionEffect.scale({ x: 0.94, y: 0.94 })
        .combine(TransitionEffect.OPACITY)
        .animation({ duration: 230, curve: Curve.Friction }))
    }
    .width('100%')
    .height('100%')
  }

  // ── cd 目录补全弹窗（输入 cd <路径>/ 时贴着光标弹出）────────────────────
  @Builder
  cdPopup() {
    Column() {
      // 进入当前目录（执行当前已输入的 cd 命令；↑↓ 选择时此行高亮）
      Row() {
        SymbolGlyph($r('sys.symbol.chevron_right'))
          .fontSize(14)
          .fontColor([COL_ACCENT])
          .width(22)
        Text('进入当前目录')
          .fontSize(FS_SM)
          .fontColor(T_TEXT_SECONDARY)
          .layoutWeight(1)
      }
      .width('100%')
      .height(34)
      .padding({ left: 8, right: 8 })
      .borderRadius(RADIUS_SM)
      .backgroundColor(this.cdSelIndex < 0 ? '#4a90e255' : COL_PANEL)
      .alignItems(VerticalAlign.Center)
      .onClick((): void => {
        this.confirmCdEntry(-1);
      })
      List({ space: 0, scroller: this.cdScroller }) {
        ForEach(this.cdEntries, (e: SftpEntry, i: number) => {
          ListItem() {
            Row() {
              SymbolGlyph($r('sys.symbol.folder'))
                .fontSize(13)
                .fontColor(['#5b9bd5'])
                .width(22)
              Text(e.name + '/')
                .fontSize(FS_SM)
                .fontColor(COL_FG)
                .layoutWeight(1)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
              }
            .width('100%')
            .height(30)
            .padding({ left: 8, right: 8 })
            .borderRadius(RADIUS_SM)
            .backgroundColor(this.cdSelIndex === i ? '#4a90e255' : Color.Transparent)
            .onClick((): void => {
              this.confirmCdEntry(i);
            })
            }
        }, (e: SftpEntry): string => e.name)
      }
      .width('100%')
      .constraintSize({ maxHeight: 176 })
      .scrollBar(BarState.Off)
      .margin({ top: 4 })
    }
    .width(260)
    .padding(6)
    .backgroundColor(COL_SIDEBAR)
    .borderRadius(RADIUS_SM)
    .border({ width: 1, color: T_BORDER_STRONG })
    .shadow({ radius: 12, color: '#000000a0' })
    .position({
      x: TERM_PAD_L + this.frame.cursorCol * this.cellW,
      y: Math.min(
        TERM_PAD_T + (this.frame.cursorRow + 1) * this.cellH + 2,
        Math.max(TERM_PAD_T, this.canvasH - 260)
      ),
    })
  }

  // ── 终端清空 / 搜索 ────────────────────────────────────────────────────
  // 清空：发送 Ctrl+L（0x0C）触发 shell 清屏，不污染当前输入行（vi/less 下为重绘，同样安全）
  clearTerminal(): void {
    if (!this.isTerminalActive() || !this.activeTab.connected) {
      return;
    }
    this.sendTermBytes(Uint8Array.of(0x0c));
    promptAction.showToast({ message: '已清屏' });
  }

  // 终端搜索状态（命中行号由 Rust 在同一锁定内扫描并定位，坐标自洽）
  @State searchTerm: string = '';
  @State searchHitRows: number[] = [];   // 命中行（全局行号，0=最老）
  private termHitSm: number = 0;          // 快照时刻的 scrollMax（跳转基准，避免漂移）
  @State searchCur: number = -1;         // 当前命中索引
  @State showSearchBar: boolean = false; // 顶部内联搜索栏可见
  private searchDebounce: number = -1;    // 搜索输入防抖定时器

  // ── cd 目录补全弹窗（输入 cd <路径>/ 时列出下一级子目录）───────────────
  @State cdPopupOpen: boolean = false;
  @State cdEntries: SftpEntry[] = [];     // 补全列表（按已输入段过滤后）
  @State cdSelIndex: number = -1;         // 键盘选中项（-1 = 头行「进入当前目录」）
  private cdScroller: Scroller = new Scroller();
  private cdAllDirs: SftpEntry[] = [];    // 父目录全部子目录（未过滤，供前缀过滤）
  private cdPrefix: string = '';          // 已输入的未完成段（tail 替换基准）
  private cdFromTab: boolean = false;     // Tab 触发：唯一匹配时自动直接补全（shell 语义）
  private cdBuf: string = '';             // 当前命令行输入缓冲（可打印字符近似跟踪）
  private cdBaseDir: string = '';         // 当前补全目录（去重请求）
  private cdReqPath: string = '';         // 补全列目录请求路径（响应只喂补全，不动文件面板）

  // 搜索：Rust 扫描 + 定位视口到第一个命中（EVT_TERM_TEXT 回命中行，EVT_SCREEN 回定位帧）
  startTermSearch(q: string): void {
    q = q.trim();
    if (!this.isTerminalActive() || !this.activeTab.connected) {
      return;
    }
    this.searchTerm = q;
    this.searchHitRows = [];
    this.searchCur = -1;
    if (q.length === 0) {
      this.draw();
      return;
    }
    testNapi.termSearch(this.activeTab.sessionId, q);
  }

  // 打开顶部搜索栏（Ctrl+F）
  openSearchBar(): void {
    if (!this.isTerminalActive() || !this.activeTab.connected) {
      return;
    }
    this.showSearchBar = true;
    this.searchTerm = '';
    this.searchHitRows = [];
    this.searchCur = -1;
    this.draw();
    // 延迟聚焦：等搜索栏挂载完成后再把焦点移到输入框
    const ctx: UIContext = this.getUIContext();
    setTimeout((): void => {
      try {
        ctx.getFocusController().requestFocus('term_search_input');
      } catch (e) {
        // 搜索栏尚未挂载完成时忽略，避免未捕获异常崩溃
      }
    }, 60);
  }

  // 关闭搜索栏：清除命中与高亮
  closeSearchBar(): void {
    this.showSearchBar = false;
    this.searchTerm = '';
    this.searchHitRows = [];
    this.searchCur = -1;
    if (this.searchDebounce >= 0) {
      clearTimeout(this.searchDebounce);
      this.searchDebounce = -1;
    }
    this.draw();
    // 焦点还给终端键盘接收层
    const ctx: UIContext = this.getUIContext();
    setTimeout((): void => {
      try {
        ctx.getFocusController().requestFocus('terminal_area');
      } catch (e) {
        // 组件尚未挂载完成时忽略，避免未捕获异常崩溃
      }
    }, 60);
  }

  // 搜索框输入变化：防抖 250ms 触发扫描（每次跳到第一个匹配）
  onSearchInput(v: string): void {
    this.searchTerm = v;
    if (this.searchDebounce >= 0) {
      clearTimeout(this.searchDebounce);
    }
    this.searchDebounce = setTimeout((): void => {
      this.searchDebounce = -1;
      this.startTermSearch(this.searchTerm);
    }, 250);
  }

  // 回车 → 下一个命中；Shift+回车 → 上一个
  searchNext(): void {
    if (this.searchHitRows.length === 0) {
      return;
    }
    this.searchCur = (this.searchCur + 1) % this.searchHitRows.length;
    this.jumpToSearchHit();
  }

  searchPrev(): void {
    if (this.searchHitRows.length === 0) {
      return;
    }
    this.searchCur = (this.searchCur - 1 + this.searchHitRows.length) % this.searchHitRows.length;
    this.jumpToSearchHit();
  }

  private jumpToSearchHit(): void {
    if (this.searchCur < 0 || this.searchCur >= this.searchHitRows.length) {
      return;
    }
    const gi = this.searchHitRows[this.searchCur];
    // 用「当前」scrollMax 计算偏移（而非搜索快照 termHitSm），避免终端持续输出导致坐标系漂移；
    // 居中偏移 rows/2 让命中行落在视口中间，确保肉眼可见。
    const half = Math.floor(this.frame.rows / 2);
    const off = Math.max(0, Math.min(this.frame.scrollMax, this.frame.scrollMax - gi + half));
    if (off !== this.frame.viewOffset) {
      testNapi.viewTerminal(this.activeTab.sessionId, off);
    } else {
      this.draw();
    }
  }

  // 保存高亮规则并重算当前帧
  private saveHighlightRules(): void {
    if (!this.uiPrefStore) {
      return;
    }
    try {
      this.uiPrefStore.putSync('highlightRules', JSON.stringify(this.highlightRules));
      this.uiPrefStore.flush();
    } catch (e) {
    }
    this.recomputeHl();
  }

  // 对当前帧逐行计算高亮区间（规则启用数 > 0 时才跑正则）
  private recomputeHl(): void {
    this.hlCache = [];
    if (this.highlightRules.length === 0) {
      return;
    }
    const lines = this.frame.lines;
    for (let r = 0; r < lines.length; r++) {
      this.hlCache.push(lines[r].length > 0 ? computeHighlights(lines[r], this.highlightRules) : []);
    }
    this.draw();
  }

  // ── 滚轮回看 ───────────────────────────────────────────────────────────
  // 按像素滚动：dyPx>0 向下（向实时屏），<0 向上（向历史）
  // 本地设置回看视口（无远端往返，即时重绘）
  setViewOffset(off: number): void {
    const sm = this.activeTab.histSegs.length;
    const target = Math.max(0, Math.min(sm, Math.round(off)));
    if (target === this.frame.viewOffset) {
      this.draw();
      return;
    }
    this.frame.viewOffset = target;
    this.draw();
  }

  // 色相滑块 → 颜色（固定 S/L，拖动选色相）
  private hslToHex(h: number, s: number, l: number): string {
    const a = s * Math.min(l, 1 - l);
    const f = (n: number): number => {
      const k = (n + h / 30) % 12;
      return Math.round(255 * (l - a * Math.max(-1, Math.min(k - 3, 9 - k, 1))));
    };
    return '#' + [f(0), f(8), f(4)].map((x: number): string =>
      Math.round(x).toString(16).padStart(2, '0')).join('');
  }

  // 滚动条拖动/点击跳转：触点 y → 视口 offset（几何与 draw 的滚动条一致：
  // track 顶部 p=0 = 看最旧历史，track 底部 p=1 = 回到实时屏）
  private dragScrollbarTo(y: number): void {
    if (this.frame.scrollMax <= 0 || this.canvasH <= 0) {
      return;
    }
    const trackTop = TERM_PAD_T + 4;
    const trackH = this.canvasH - TERM_PAD_T * 2 - 8;
    if (trackH <= 0) {
      return;
    }
    const thumbH = Math.max(28, Math.floor(
      trackH * this.frame.rows / (this.frame.scrollMax + this.frame.rows)));
    const range = Math.max(1, trackH - thumbH);
    const p = Math.max(0, Math.min(1, (y - trackTop - thumbH / 2) / range));
    this.setViewOffset(Math.round(this.frame.scrollMax * (1 - p)));
  }

  scrollByPixel(dyPx: number): void {
    if (!this.isTerminalActive() || !this.activeTab.connected) {
      return;
    }
    const sm = this.activeTab.histSegs.length;
    hilog.info(DOMAIN, 'meatcore', 'scrollByPixel dy=%{public}f sm=%{public}d vo=%{public}d',
      dyPx, sm, this.frame.viewOffset);
    if (sm <= 0) {
      return;
    }
    // 像素位移折算行数；超出边界（顶部/底部）时转为回弹偏移，触发弹性衰减动画
    const cur = this.frame.viewOffset;
    const raw = cur - dyPx / this.cellH;
    const clamped = Math.max(0, Math.min(sm, raw));
    if (raw !== clamped) {
      // 一次连续滚动只在首次跨过边界时回弹一次；继续同向拉不再回弹，
      // 滑回界内后重置，再次跨边界才重新触发（否则反复重设偏移会抽动）
      if (!this.overscrollFired) {
        this.overscrollFired = true;
        this.overscrollY = Math.max(-60, Math.min(60, (raw - clamped) * this.cellH * 0.35));
        this.startOverscrollAnim();
      }
    } else {
      // 回到界内：清空回弹残影并重新允许回弹
      this.overscrollY = 0;
      this.overscrollFired = false;
    }
    this.setViewOffset(clamped);
  }

  // 启动回弹衰减动画（16ms/帧，指数衰减到 0）
  private startOverscrollAnim(): void {
    if (this.overscrollAnim >= 0) {
      return;
    }
    this.overscrollAnim = setInterval((): void => {
      this.overscrollY *= 0.82;
      if (Math.abs(this.overscrollY) < 0.5) {
        this.overscrollY = 0;
        clearInterval(this.overscrollAnim);
        this.overscrollAnim = -1;
      }
      this.draw();
    }, 16);
  }

  // 定位到指定回看 offset（键盘滚动等，clamp 到合法范围）
  private scrollToOffset(off: number): void {
    this.setViewOffset(off);
  }

  // 轴事件（鼠标滚轮 / 触摸板）→ 本地回看，方向对齐目录树 List：
  // 滚轮向后 / 触摸板下滑 → 看新输出（viewOffset 减小）；向前 / 上滑 → 看旧历史（增大）。
  // 滚轮按"格数 × 3 行"折算（终端惯例），触摸板 1:1 跟手，保证丝滑。
  onTermAxisEvent(event: AxisEvent): void {
    if (!this.isTerminalActive() || !this.activeTab.connected) {
      return;
    }
    const sm = this.activeTab.histSegs.length;
    if (sm <= 0) {
      return;
    }
    const axis = event.getVerticalAxisValue();
    const step = event.scrollStep;
    let dyPx: number;
    if (step !== undefined && step !== null && step > 0) {
      // 鼠标滚轮：axis 为像素位移，step 为每格像素。一格滚 1 行（系统常把 1 格
      // 上报为多个 step，×1 后一格约 3 行，手感适中，避免过快冲顶/冲底）
      dyPx = (axis / step) * this.cellH;
    } else {
      // 触摸板：axis 即像素位移，1:1 跟手
      dyPx = axis;
    }
    this.scrollByPixel(dyPx);
  }

  termTouch(e: TouchEvent): void {
    if (!this.isTerminalActive() || !this.activeTab.connected || e.touches.length === 0) {
      return;
    }
    if (e.touches.length > 1) {
      // 双指滚动中：不参与划选
      return;
    }
    const t = e.touches[0];
    const x = t.x;
    const y = t.y;
    const col = Math.max(0, Math.min(this.frame.cols - 1,
      Math.floor((x - TERM_PAD_L) / this.cellW)));
    const row = Math.max(0, Math.min(this.frame.rows - 1,
      Math.floor((y - TERM_PAD_T) / this.cellH)));
    if (e.type === TouchType.Down) {
      this.getUIContext().getFocusController().requestFocus('terminal_area');
      // 滚动条拖动/点击跳转：命中右缘 track 区域（26px 容差）直接进入拖动
      if (this.frame.scrollMax > 0 && x >= this.canvasW - 26) {
        this.scrollbarDragging = true;
        this.dragScrollbarTo(y);
        return;
      }
      // 双击选词（350ms 内、命中格相邻）
      const now = Date.now();
      if (now - this.lastTapTime < 350
        && Math.abs(row - this.lastTapRow) <= 1 && Math.abs(col - this.lastTapCol) <= 2) {
        this.lastTapTime = 0;
        this.selStartRow = -1;
        this.selEndRow = -1;
        this.selectWord(row, col);
        return;
      }
      this.lastTapTime = now;
      this.lastTapRow = row;
      this.lastTapCol = col;
      // 单击：清除旧选区并开始新的潜在划选
      this.selStartRow = row;
      this.selStartCol = col;
      this.selEndRow = row;
      this.selEndCol = col;
      this.selMoved = false;
      this.draw();
    } else if (e.type === TouchType.Move) {
      // 滚动条拖动中：触点 y 直接映射视口 offset
      if (this.scrollbarDragging) {
        this.dragScrollbarTo(y);
        return;
      }
      if (this.selStartRow < 0) {
        return;
      }
      if (row !== this.selEndRow || col !== this.selEndCol) {
        if (row !== this.selStartRow || col !== this.selStartCol) {
          this.selMoved = true;
          }
        this.selEndRow = row;
        this.selEndCol = col;
        this.draw();
      }
    } else if (e.type === TouchType.Up || e.type === TouchType.Cancel) {
      if (this.scrollbarDragging) {
        this.scrollbarDragging = false;
        return;
      }
      if (this.selMoved && this.hasActiveSelection()) {
        this.copySelection();
      } else if (!this.selMoved) {
        // 纯单击：清除选区
        this.selStartRow = -1;
        this.selStartCol = -1;
        this.selEndRow = -1;
        this.selEndCol = -1;
        this.draw();
      }
      this.selMoved = false;
    }
  }

  strBytes(s: string): Uint8Array {
    return this.encoder.encodeInto(s);
  }

  encodeKey(e: KeyEvent): Uint8Array {
    const kc = e.keyCode;
    if (this.ctrlDown) {
      if (kc >= KeyCode.KEYCODE_A && kc <= KeyCode.KEYCODE_Z) {
        return new Uint8Array([kc - KeyCode.KEYCODE_A + 1]);
      }
      return new Uint8Array([]);
    }
    if (kc >= KeyCode.KEYCODE_0 && kc <= KeyCode.KEYCODE_9) {
      const lower = '0123456789';
      const upper = ')!@#$%^&*(';
      const idx = kc - KeyCode.KEYCODE_0;
      return this.strBytes(this.shiftDown ? upper.charAt(idx) : lower.charAt(idx));
    }
    if (kc >= KeyCode.KEYCODE_A && kc <= KeyCode.KEYCODE_Z) {
      const base = String.fromCharCode(97 + (kc - KeyCode.KEYCODE_A));
      return this.strBytes(this.shiftDown ? base.toUpperCase() : base);
    }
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
    if (e.type === KeyType.Down && this.hasActiveSelection()) {
      // 任意按键清除划选（对齐 meatshell）
      this.clearSelection();
    }
    if (e.keyCode === KeyCode.KEYCODE_CTRL_LEFT || e.keyCode === KeyCode.KEYCODE_CTRL_RIGHT) {
      this.ctrlDown = (e.type === KeyType.Down);
      this.lastCtrlTime = Date.now();
      return;
    }
    if (e.type === KeyType.Down && this.isTerminalActive() && this.activeTab.connected) {
      // Ctrl+F → 打开顶部搜索栏（搜索已打印日志）
      if (this.ctrlDown && e.keyCode === KeyCode.KEYCODE_F) {
        this.openSearchBar();
        return;
      }
      // Ctrl+V → 粘贴剪贴板到终端
      if (this.ctrlDown && e.keyCode === KeyCode.KEYCODE_V) {
        this.pasteToTerminal();
        return;
      }
      // 额外粘贴快捷键（设置-输入）：Ctrl+Alt+V / Shift+Insert
      if (this.pasteExtraShortcuts && this.ctrlDown && this.altDown
        && e.keyCode === KeyCode.KEYCODE_V) {
        this.pasteToTerminal();
        return;
      }
      if (this.pasteExtraShortcuts && this.shiftDown && e.keyCode === KeyCode.KEYCODE_INSERT) {
        this.pasteToTerminal();
        return;
      }
    }
    if (e.keyCode === KeyCode.KEYCODE_ALT_LEFT || e.keyCode === KeyCode.KEYCODE_ALT_RIGHT) {
      this.altDown = (e.type === KeyType.Down);
      this.lastAltTime = Date.now();
      return;
    }
    if (e.keyCode === KeyCode.KEYCODE_SHIFT_LEFT || e.keyCode === KeyCode.KEYCODE_SHIFT_RIGHT) {
      this.shiftDown = (e.type === KeyType.Down);
      this.lastShiftTime = Date.now();
      return;
    }
    // Shift+PageUp/PageDown 翻页、Shift+↑/↓ 按行 → 终端回看滚动（不发往 shell）。
    // 触摸板轴事件无方向信息（scrollStep 恒正）时的键盘回看通道
    if (e.type === KeyType.Down && this.shiftDown && this.isTerminalActive()
      && this.activeTab.connected && this.frame.scrollMax > 0) {
      if (e.keyCode === KeyCode.KEYCODE_PAGE_UP) {
        this.scrollToOffset(this.frame.viewOffset + this.frame.rows);
        return;
      }
      if (e.keyCode === KeyCode.KEYCODE_PAGE_DOWN) {
        this.scrollToOffset(this.frame.viewOffset - this.frame.rows);
        return;
      }
      if (e.keyCode === KeyCode.KEYCODE_DPAD_UP) {
        this.scrollToOffset(this.frame.viewOffset + 3);
        return;
      }
      if (e.keyCode === KeyCode.KEYCODE_DPAD_DOWN) {
        this.scrollToOffset(this.frame.viewOffset - 3);
        return;
      }
    }
    if (e.type !== KeyType.Down || !this.isTerminalActive() || !this.activeTab.connected) {
      return;
    }
    const bytes = this.encodeKey(e);
    if (bytes.length > 0) {
      this.sendTermBytes(bytes);
    }
  }

  onTerminalResize(): void {
    if (!this.isTerminalActive() || !this.activeTab.connected) {
      return;
    }
    const cols = Math.max(20, Math.floor((this.canvasW - TERM_PAD_L * 2) / this.cellW));
    const rows = Math.max(8, Math.floor((this.canvasH - TERM_PAD_T) / this.cellH));
    // 尺寸与已发送值相同：跳过（折叠/展开各触发两次 onAreaChange，
    // 若仅靠 300ms 时间节流，真正的高度变化帧会被第一次抢跑吞掉）
    if (cols === this.lastSentCols && rows === this.lastSentRows) {
      return;
    }
    const now = Date.now();
    if (now - this.lastResize < 300) {
      // 节流窗口内：安排补发，保证最终尺寸一定同步到 PTY
      if (this.pendingResizeTimer >= 0) {
        clearTimeout(this.pendingResizeTimer);
      }
      this.pendingResizeTimer = setTimeout((): void => {
        this.pendingResizeTimer = -1;
        this.onTerminalResize();
      }, 320);
      return;
    }
    this.lastResize = now;
    this.lastSentCols = cols;
    this.lastSentRows = rows;
    testNapi.resizeTerminal(this.activeTab.sessionId, cols, rows);
  }

  // ── UI Builders：终端工作区（终端 + SFTP 双栏）──────────────────────────
  @Builder
  terminalPanel() {
    Column() {
      Stack() {
        Canvas(this.context)
          .width('100%')
          .height('100%')
          .onReady((): void => {
            this.applyTermPrefs();
          })
          .onAreaChange((_o: Area, n: Area): void => {
            this.canvasW = n.width as number;
            this.canvasH = n.height as number;
            hilog.info(DOMAIN, 'meatcore', 'canvas area w=%{public}d h=%{public}d collapsed=%{public}s',
              Math.round(this.canvasW), Math.round(this.canvasH), String(this.sftpCollapsed));
            this.draw();
            this.onTerminalResize();
          })
        // 透明键盘接收层 + 划选手势层
        Text('')
          .width('100%')
          .height('100%')
          .focusable(true)
          .defaultFocus(true)
          .id('terminal_area')
          .onTouch((e: TouchEvent): void => {
            this.termTouch(e);
          })
          .onMouse((e: MouseEvent): void => {
            // 鼠标右键 → 终端上下文菜单（复制选区/粘贴，对齐 meatshell 右键菜单）
            if (e.button === MouseButton.Right && e.action === MouseAction.Press) {
              this.menuOpenedAt = Date.now();
              this.setMenuPos(e.windowX, e.windowY);
              this.showTermMenu = true;
              }
            // 鼠标中键粘贴（设置-输入：额外粘贴快捷键，X11 惯例）
            if (e.button === MouseButton.Middle && e.action === MouseAction.Press
              && this.pasteExtraShortcuts) {
              this.pasteToTerminal();
              }
          })
          .gesture(LongPressGesture({ duration: 400 })
            .onAction((g: GestureEvent): void => {
              // 滚动条拖动中不触发长按菜单（拖动时长按计时可能先到）
              if (this.scrollbarDragging) {
                return;
                }
              // 长按终端 → 上下文菜单（对齐 meatshell 右键菜单：复制/粘贴）
              this.menuOpenedAt = Date.now();
              const p = this.gestureWindowPos(g);
              this.setMenuPos(p[0], p[1]);
              this.showTermMenu = true;
            }))
          .gesture(PanGesture({ fingers: 2, direction: PanDirection.Vertical, distance: 8 })
            .onActionStart((_e: GestureEvent): void => {
              this.scrollPanLast = 0;
            })
            .onActionUpdate((e: GestureEvent): void => {
              // 双指上滑 → 翻看历史；下滑 → 回到新输出
              this.scrollByPixel(-(e.offsetY - this.scrollPanLast));
              this.scrollPanLast = e.offsetY;
            }))
          .onKeyPreIme((e: KeyEvent): boolean => {
            this.onKey(e);
            return true;
          })
          .onAxisEvent((event: AxisEvent): void => {
            // 鼠标滚轮 / 触摸板轴事件 → 本地回看（对齐目录树 List 滚动手感）
            this.onTermAxisEvent(event);
          })
        // 顶部内联搜索栏（Ctrl+F 弹出）：搜索已打印日志，回车跳下一个
        if (this.showSearchBar) {
          Row({ space: 6 }) {
            TextInput({ text: this.searchTerm, placeholder: '搜索已打印日志' })
              .id('term_search_input')
              .layoutWeight(1)
              .height(34)
              .fontSize(14)
              .fontColor(COL_FG)
              .backgroundColor('#1b1d23')
              .placeholderColor(COL_FG_DIM)
              .defaultFocus(true)
              .onChange((v: string): void => {
                this.onSearchInput(v);
              })
              .onSubmit((_k: EnterKeyType, _e: SubmitEvent): void => {
                this.searchNext();
              })
              .onKeyEvent((e: KeyEvent): void => {
                if (e.type === KeyType.Down && e.keyCode === KeyCode.KEYCODE_ESCAPE) {
                  this.closeSearchBar();
                  }
              })
            Text(this.searchHitRows.length > 0
              ? (this.searchCur + 1) + '/' + this.searchHitRows.length
              : (this.searchTerm.length > 0 ? '0/0' : ''))
              .fontSize(13)
              .fontColor(COL_FG_DIM)
            Text('↑')
              .fontSize(16)
              .fontColor(COL_FG)
              .width(28)
              .height(28)
              .textAlign(TextAlign.Center)
              .borderRadius(4)
              .backgroundColor('#30333c')
              .onClick((): void => {
                this.searchPrev();
              })
            Text('↓')
              .fontSize(16)
              .fontColor(COL_FG)
              .width(28)
              .height(28)
              .textAlign(TextAlign.Center)
              .borderRadius(4)
              .backgroundColor('#30333c')
              .onClick((): void => {
                this.searchNext();
              })
            Text('×')
              .fontSize(16)
              .fontColor(COL_FG)
              .width(28)
              .height(28)
              .textAlign(TextAlign.Center)
              .borderRadius(4)
              .backgroundColor('#30333c')
              .onClick((): void => {
                this.closeSearchBar();
              })
            }
          .width('100%')
          .padding({ left: 10, right: 10, top: 6, bottom: 6 })
          .backgroundColor('#1e2026')
          .border({ width: { bottom: 1 }, color: COL_BORDER })
          .position({ x: 0, y: 0 })
          }
        // cd 目录补全弹窗（跟随终端光标位置）
        if (this.cdPopupOpen) {
          this.cdPopup()
          }
      }
      .width('100%')
      .layoutWeight(1)
    }
    .width('100%')
    // 文件模块折叠时终端画布向下扩展占满：内容保持顶部对齐，新日志继续向下滚动
    .height((this.sftpCollapsed ? 100 : this.terminalHeightPct) + '%')
    // 高度变化（折叠/展开/分隔条拖动收尾）平滑过渡
    .animation({ duration: 280, curve: Curve.Friction })
    .backgroundColor(Color.Transparent) // 壁纸模式下透出蒙层与壁纸（画布自绘半透明背景）
    .border({ width: { bottom: 1 }, color: COL_BORDER })
  }

  @Builder
  pathToolbar() {
    Row() {
      Text('Files')
        .fontSize(FS_MD)
        .fontColor(this.fileTab === 0 ? Color.White : COL_FG_DIM)
        .padding({ left: 12, right: 12, top: 5, bottom: 5 })
        .borderRadius(RADIUS_SM)
        .backgroundColor(this.fileTab === 0 ? COL_ACCENT : Color.Transparent)
        .hoverEffect(HoverEffect.None)
        .onClick((): void => {
          this.fileTab = 0;
        })
      Text('Tunnels')
        .fontSize(FS_MD)
        .fontColor(this.fileTab === 1 ? Color.White : COL_FG_DIM)
        .padding({ left: 12, right: 12, top: 5, bottom: 5 })
        .borderRadius(RADIUS_SM)
        .backgroundColor(this.fileTab === 1 ? COL_ACCENT : Color.Transparent)
        .margin({ left: 6 })
        .hoverEffect(HoverEffect.None)
        .onClick((): void => {
          this.fileTab = 1;
        })
      Text(this.sftpPath)
        .fontSize(FS_SM)
        .fontColor(COL_FG)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .layoutWeight(1)
        .margin({ left: 10 })
      SymbolGlyph($r('sys.symbol.plus_square_on_square'))
        .fontSize(15)
        .fontColor([COL_FG_DIM])
        .width(30)
        .hoverEffect(HoverEffect.None)
        .onClick((): void => {
          this.copySelected();
        })
      Text('📋')
        .fontSize(14)
        .fontColor(COL_FG_DIM)
        .width(30)
        .textAlign(TextAlign.Center)
        .hoverEffect(HoverEffect.None)
        .onClick((): void => {
          this.pasteAction();
        })
      Text('↑')
        .fontSize(15)
        .fontColor(COL_FG_DIM)
        .width(30)
        .textAlign(TextAlign.Center)
        .hoverEffect(HoverEffect.None)
        .onClick((): void => {
          this.sftpGoUp();
        })
      Button('上传')
        .height(28)
        .fontSize(FS_SM)
        .backgroundColor(COL_ACCENT)
        .fontColor(Color.White)
        .margin({ left: 2 })
        .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
        .onClick((): void => {
          this.uploadAction();
        })
      Button('记录')
        .height(28)
        .fontSize(FS_SM)
        .backgroundColor(T_BTN_SECONDARY)
        .fontColor(COL_FG)
        .border({ width: 1, color: COL_BORDER })
        .margin({ left: 4 })
        .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
        .onClick((): void => {
          this.openTransfers();
        })
      Button('刷新')
        .height(28)
        .fontSize(FS_SM)
        .backgroundColor(T_BTN_SECONDARY)
        .fontColor(COL_FG)
        .border({ width: 1, color: COL_BORDER })
        .margin({ left: 4 })
        .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
        .onClick((): void => {
          this.sftpList();
        })
      // 文件模块向下折叠（对齐快速连接/运行状态的折叠交互）
      SymbolGlyph($r('sys.symbol.arrow_down_to_line'))
        .fontSize(15)
        .fontColor([COL_FG_DIM])
        .width(28)
        .height(28)
        .borderRadius(RADIUS_SM)
        .margin({ left: 4 })
        .hoverEffect(HoverEffect.None)
        .onClick((): void => {
          this.sftpCollapsed = true;
          hilog.info(DOMAIN, 'meatcore', 'sftp panel collapse clicked');
        })
    }
    .width('100%')
    .height(40)
    .padding({ left: 8, right: 8 })
    .backgroundColor(Color.Transparent) // 壁纸模式下透出蒙层
    .alignItems(VerticalAlign.Center)
    .border({ width: { bottom: 1 }, color: COL_BORDER })
  }

  @Builder
  treePanel() {
    Column() {
      Text('目录树')
        .fontSize(FS_SM)
        .fontColor(COL_FG_DIM)
        .width('100%')
        .padding({ left: 12, top: 8, bottom: 6 })
      if (this.sftpTreeNodes.length === 0) {
        Text(this.isTerminalActive() && this.activeTab.connected ? '加载中...' : '连接后自动加载')
          .fontSize(FS_SM)
          .fontColor(COL_FG_DIM)
          .padding({ left: 12, top: 6 })
      } else {
        List({ space: 0 }) {
          ForEach(this.sftpTreeNodes, (node: SftpTreeNode) => {
            ListItem() {
              Row() {
                Row().width(node.depth * 16)
                // 根目录 / 不显示折叠三角（对齐用户要求），有子目录时用原生 chevron
                if (node.path !== '/' && node.hasChildren) {
                  SymbolGlyph(node.expanded ? $r('sys.symbol.chevron_down') : $r('sys.symbol.chevron_right'))
                    .fontSize(11)
                    .fontColor([COL_ACCENT])
                    .width(14)
                } else {
                  Row().width(14)
                  }
                SymbolGlyph($r('sys.symbol.folder'))
                  .fontSize(12)
                  .fontColor(['#e2c08d'])
                  .margin({ left: 2, right: 6 })
                Text(node.name)
                  .fontSize(FS_SM)
                  .fontColor(node.path === this.sftpPath ? Color.White : COL_FG)
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .layoutWeight(1)
                }
              .width('100%')
              .height(28)
              .padding({ left: 6, right: 6 })
              .borderRadius(RADIUS_SM)
              .backgroundColor(node.path === this.sftpPath
                ? '#4a90e233'
                : (this.hoveredTree === node.path ? COL_PANEL : Color.Transparent))
              .hoverEffect(HoverEffect.None)
              .onHover((isHover: boolean): void => {
                this.hoveredTree = isHover ? node.path : '';
              })
              .onClick((): void => {
                this.sftpTreeClick(node);
              })
              }
          }, (node: SftpTreeNode): string => node.path)
          }
        .layoutWeight(1)
        .width('100%')
        .scrollBar(BarState.Off)
      }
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
      .backgroundColor(Color.Transparent) // 壁纸模式下透出蒙层
      .border({ width: { top: 1 }, color: COL_BORDER })
      .alignItems(VerticalAlign.Center)
    }
    .width(this.sftpTreeWidth)
    .height('100%')
    .backgroundColor(Color.Transparent) // 壁纸模式下透出蒙层
    .border({ width: { right: 1 }, color: COL_BORDER })
  }

  @Builder
  filePanel() {
    Column() {
      if (this.fileTab === 0) {
        if (this.uploading) {
          // 上传进度条：文件名 + 百分比 + 取消
          Row() {
            Text('⇪')
              .fontSize(14)
              .fontColor(COL_ACCENT)
              .width(26)
            Column() {
              Text(this.uploadName)
                .fontSize(FS_XS)
                .fontColor(COL_FG)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .width('100%')
              Row() {
                Progress({ value: this.uploadTotal > 0 ? this.uploadDone : 0,
                  total: this.uploadTotal > 0 ? this.uploadTotal : 100,
                  type: ProgressType.Linear })
                  .width('100%')
                  .layoutWeight(1)
                  .color(COL_ACCENT)
                Text(this.uploadTotal > 0
                  ? Math.floor(this.uploadDone * 100 / this.uploadTotal) + '%'
                  : this.sftpFmtSize(this.uploadDone))
                  .fontSize(FS_XS)
                  .fontColor(COL_FG_DIM)
                  .width(44)
                  .textAlign(TextAlign.End)
                  .margin({ left: 6 })
                }
              .width('100%')
              .alignItems(VerticalAlign.Center)
              }
            .layoutWeight(1)
            .alignItems(HorizontalAlign.Start)
            Button('取消')
              .height(24)
              .fontSize(FS_XS)
              .backgroundColor(Color.Transparent)
              .fontColor(COL_RED)
              .border({ width: 1, color: COL_BORDER })
              .margin({ left: 6 })
              .onClick((): void => {
                this.cancelUpload();
              })
            }
          .width('100%')
          .height(44)
          .padding({ left: 6, right: 6 })
          .backgroundColor(Color.Transparent) // 融入毛玻璃文件面板
          .border({ width: { bottom: 1 }, color: COL_BORDER })
          .alignItems(VerticalAlign.Center)
          }
        if (this.downloading) {
          // 下载进度条：文件名 + 百分比 + 取消
          Row() {
            Text('⇣')
              .fontSize(14)
              .fontColor(COL_GREEN)
              .width(26)
            Column() {
              Text(this.downloadName)
                .fontSize(FS_XS)
                .fontColor(COL_FG)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .width('100%')
              Row() {
                Progress({ value: this.downloadTotal > 0 ? this.downloadDone : 0,
                  total: this.downloadTotal > 0 ? this.downloadTotal : 100,
                  type: ProgressType.Linear })
                  .width('100%')
                  .layoutWeight(1)
                  .color(COL_GREEN)
                Text(this.downloadTotal > 0
                  ? Math.floor(this.downloadDone * 100 / this.downloadTotal) + '%'
                  : this.sftpFmtSize(this.downloadDone))
                  .fontSize(FS_XS)
                  .fontColor(COL_FG_DIM)
                  .width(44)
                  .textAlign(TextAlign.End)
                  .margin({ left: 6 })
                }
              .width('100%')
              .alignItems(VerticalAlign.Center)
              }
            .layoutWeight(1)
            .alignItems(HorizontalAlign.Start)
            Button('取消')
              .height(24)
              .fontSize(FS_XS)
              .backgroundColor(Color.Transparent)
              .fontColor(COL_RED)
              .border({ width: 1, color: COL_BORDER })
              .margin({ left: 6 })
              .onClick((): void => {
                this.cancelDownload();
              })
            }
          .width('100%')
          .height(44)
          .padding({ left: 6, right: 6 })
          .backgroundColor(Color.Transparent) // 融入毛玻璃文件面板
          .border({ width: { bottom: 1 }, color: COL_BORDER })
          .alignItems(VerticalAlign.Center)
          }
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
            .fontSize(FS_SM)
            .fontColor(COL_FG_DIM)
            .layoutWeight(1)
          Text('大小')
            .fontSize(FS_SM)
            .fontColor(COL_FG_DIM)
            .width(70)
            .textAlign(TextAlign.End)
          Text('修改时间')
            .fontSize(FS_SM)
            .fontColor(COL_FG_DIM)
            .width(130)
            .textAlign(TextAlign.End)
          }
        .width('100%')
        .height(32)
        .padding({ left: 10, right: 12 })
        .backgroundColor(Color.Transparent) // 壁纸模式下透出蒙层
        .alignItems(VerticalAlign.Center)
        .border({ width: { bottom: 1 }, color: COL_BORDER })

        if (this.sftpEntries.length === 0 && !this.sftpLoading) {
          Column() {
            Text(this.isTerminalActive() && this.activeTab.connected ? '目录为空或加载失败' : '连接后自动加载文件')
              .fontSize(FS_MD)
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
                  SymbolGlyph(e.isDir ? $r('sys.symbol.folder') : $r('sys.symbol.doc_text'))
                    .fontSize(FS_MD)
                    .fontColor([this.entryIconColor(e)])
                    .margin({ right: 8 })
                  Text(e.name)
                    .fontSize(FS_MD)
                    .fontColor(this.selectedNames.indexOf(e.name) >= 0 || this.fileMenuEntry?.name === e.name
                      ? Color.White
                      : COL_FG)
                    .layoutWeight(1)
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                  Text(e.isDir ? '-' : this.sftpFmtSize(e.size))
                    .fontSize(FS_SM)
                    .fontColor(COL_FG_DIM)
                    .width(70)
                    .textAlign(TextAlign.End)
                  Text(this.fmtFullTime(e.mtime))
                    .fontSize(FS_SM)
                    .fontColor(COL_FG_DIM)
                    .width(130)
                    .textAlign(TextAlign.End)
                  }
                .width('100%')
                .height(34)
                .padding({ left: 10, right: 12 })
                .backgroundColor(this.selectedNames.indexOf(e.name) >= 0 || this.fileMenuEntry?.name === e.name
                  ? '#4a90e22e'
                  : (this.hoveredName === e.name ? COL_PANEL : Color.Transparent))
                .hoverEffect(HoverEffect.None)
                .onHover((isHover: boolean): void => {
                  this.hoveredName = isHover ? e.name : '';
                })
                .onClick((): void => {
                  // 单击选择 + 400ms 内再次点击同一行 = 双击（进入目录/下载文件）
                  this.entryTap(e);
                })
                .onMouse((e2: MouseEvent): void => {
                  // 鼠标右键 → 上下文菜单。兼容不同真机的事件序列差异（有的只在 Release
                  // 上报有效坐标），Press/Release 均处理；重复触发仅重设菜单位置，幂等无害
                  if (e2.button === MouseButton.Right &&
                    (e2.action === MouseAction.Press || e2.action === MouseAction.Release)) {
                    this.openFileMenu(e, e2.windowX, e2.windowY);
                    }
                })
                .gesture(LongPressGesture({ duration: 400 })
                  .onAction((g: GestureEvent): void => {
                    // 触屏长按 = 右键等价 → 上下文菜单（400ms，比默认 500ms 更灵敏）
                    const p = this.gestureWindowPos(g);
                    this.openFileMenu(e, p[0], p[1]);
                  }))
                }
            }, (e: SftpEntry): string => e.name)
            }
          .layoutWeight(1)
          .width('100%')
          .scrollBar(BarState.Off)
          }
      } else {
        // Tunnels 面板：隧道列表 + 添加/停止
        Column() {
          Row() {
            Text('隧道')
              .fontSize(FS_MD)
              .fontColor(COL_FG)
              .fontWeight(FontWeight.Medium)
              .layoutWeight(1)
            Button('添加')
              .height(26)
              .fontSize(FS_XS)
              .backgroundColor(COL_ACCENT)
              .fontColor(Color.White)
              .onClick((): void => {
                this.openTunnelDialog();
              })
            Button('全部停止')
              .height(26)
              .fontSize(FS_XS)
              .backgroundColor(Color.Transparent)
              .fontColor(COL_FG_DIM)
              .border({ width: 1, color: COL_BORDER })
              .margin({ left: 6 })
              .onClick((): void => {
                this.stopAllTunnels();
              })
            }
          .width('100%')
          .height(38)
          .padding({ left: 10, right: 10 })
          .alignItems(VerticalAlign.Center)
          .border({ width: { bottom: 1 }, color: COL_BORDER })

          if (this.tunnels.length === 0) {
            Column() {
              Text('暂无隧道')
                .fontSize(FS_MD)
                .fontColor(COL_FG_DIM)
              Text('添加本地(-L)/远程(-R)/动态(-D)端口转发')
                .fontSize(FS_SM)
                .fontColor(COL_FG_DIM)
                .margin({ top: 4 })
              }
            .layoutWeight(1)
            .width('100%')
            .justifyContent(FlexAlign.Center)
          } else {
            List() {
              ForEach(this.tunnels, (tun: TunnelInfo) => {
                ListItem() {
                  this.tunnelRow(tun)
                  }
              }, (tun: TunnelInfo): string => tun.key)
              }
            .layoutWeight(1)
            .width('100%')
            .scrollBar(BarState.Off)
          }
        }
        .layoutWeight(1)
        .width('100%')
      }
    }
    .layoutWeight(1)
    .height('100%')
    .backgroundColor(Color.Transparent) // 壁纸模式下透出蒙层
    .onMouse((e2: MouseEvent): void => {
      // 文件栏空白处右键 → 目录级菜单（条目自身的右键已先设置 fileMenuEntry，此处跳过）
      // 兼容只上报 Click 的真机：Press/Click 任一动作均处理
      if (this.fileTab !== 0 || this.fileMenuEntry !== null) {
        return;
      }
      if (e2.button === MouseButton.Right &&
        (e2.action === MouseAction.Press || e2.action === MouseAction.Release)) {
        this.openBlankMenu(e2.windowX, e2.windowY);
      }
    })
    .gesture(LongPressGesture({ duration: 400 })
      .onAction((g: GestureEvent): void => {
        // 文件栏空白处长按 = 右键等价（条目手势优先，不会误触）
        if (this.fileTab === 0 && this.fileMenuEntry === null) {
          const p = this.gestureWindowPos(g);
          this.openBlankMenu(p[0], p[1]);
          }
      }))
  }

  // 隧道类型徽标配色
  private tunnelKindColor(kind: string): string {
    if (kind === 'R') {
      return COL_GREEN;
    }
    if (kind === 'D') {
      return '#b07ce8';
    }
    return COL_ACCENT;
  }

  private tunnelStateColor(state: string): string {
    if (state === 'listening') {
      return COL_GREEN;
    }
    if (state === 'error') {
      return COL_RED;
    }
    return COL_FG_DIM;
  }

  private tunnelStateText(state: string): string {
    if (state === 'listening') {
      return '运行中';
    }
    if (state === 'error') {
      return '错误';
    }
    if (state === 'closed') {
      return '已关闭';
    }
    return '启动中';
  }

  // 单条隧道行
  @Builder
  tunnelRow(tun: TunnelInfo) {
    Column() {
      Row() {
        Text(tun.kind)
          .fontSize(FS_XS)
          .fontColor(Color.White)
          .fontWeight(FontWeight.Medium)
          .padding({ left: 6, right: 6, top: 2, bottom: 2 })
          .borderRadius(4)
          .backgroundColor(this.tunnelKindColor(tun.kind))
        Text(tun.name.length > 0 ? tun.name : `${tun.listen}:${tun.actualPort > 0 ? tun.actualPort : tun.listenPort}`)
          .fontSize(FS_MD)
          .fontColor(COL_FG)
          .margin({ left: 8 })
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)
        Text(this.tunnelStateText(tun.state))
          .fontSize(FS_SM)
          .fontColor(this.tunnelStateColor(tun.state))
        }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      Row() {
        Text(`${tun.listen}:${tun.actualPort > 0 ? tun.actualPort : tun.listenPort} → ${tun.target}:${tun.targetPort}`)
          .fontSize(FS_XS)
          .fontColor(COL_FG_DIM)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
      .width('100%')
      .margin({ top: 2, left: 26 })

      if (tun.msg.length > 0) {
        Text(tun.msg)
          .fontSize(FS_XS)
          .fontColor(COL_RED)
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .margin({ top: 2, left: 26 })
      }
    }
    .width('100%')
    .padding({ left: 10, right: 12, top: 7, bottom: 7 })
    .alignItems(HorizontalAlign.Start)
    .border({ width: { bottom: 1 }, color: COL_BORDER })
  }

  // 隧道添加对话框
  @Builder
  tunnelDialog() {
    Stack({ alignContent: Alignment.Center }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor('#000000E6')
        .onClick((): void => {
          this.showTunnelDialog = false;
        })
      Column({ space: 12 }) {
        Row() {
          Text('添加隧道')
            .fontSize(FS_MD)
            .fontWeight(FontWeight.Medium)
            .fontColor(COL_FG)
            .layoutWeight(1)
          SymbolGlyph($r('sys.symbol.xmark'))
            .fontSize(14)
            .fontColor([COL_FG_DIM])
            .width(24)
            .height(24)
            .onClick((): void => {
              this.showTunnelDialog = false;
            })
          }
        .width('100%')
        .alignItems(VerticalAlign.Center)

        Row({ space: 8 }) {
          Text('类型')
            .fontSize(FS_SM)
            .fontColor(T_TEXT_SECONDARY)
            .width(40)
          this.tunnelKindChip('L', '本地 -L', '转发到远端')
          this.tunnelKindChip('R', '远程 -R', '回连本地')
          this.tunnelKindChip('D', '动态 -D', 'SOCKS5')
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)

        Column() {
          Text('监听地址')
            .fontSize(FS_SM)
            .fontColor(T_TEXT_SECONDARY)
            .width('100%')
          TextInput({ text: this.tunnelListen, placeholder: this.tunnelKind === 'D' ? '例如 1080' : '例如 8080 或 0.0.0.0:8080' })
            .height(34)
            .borderRadius(RADIUS_SM)
            .backgroundColor('#33FFFFFF')
            .fontColor(COL_FG)
            .placeholderColor(COL_FG_DIM)
            .margin({ top: 4 })
            .onChange((v: string): void => {
              this.tunnelListen = v;
            })
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)

        if (this.tunnelKind !== 'D') {
          Column() {
            Text('目标地址')
              .fontSize(FS_SM)
              .fontColor(T_TEXT_SECONDARY)
              .width('100%')
            TextInput({ text: this.tunnelTarget, placeholder: '例如 localhost:80' })
              .height(34)
              .borderRadius(RADIUS_SM)
              .backgroundColor('#33FFFFFF')
              .fontColor(COL_FG)
              .placeholderColor(COL_FG_DIM)
              .margin({ top: 4 })
              .onChange((v: string): void => {
                this.tunnelTarget = v;
              })
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
        }

        Column() {
          Text('名称（可选）')
            .fontSize(FS_SM)
            .fontColor(T_TEXT_SECONDARY)
            .width('100%')
          TextInput({ text: this.tunnelName, placeholder: '例如 web-dev' })
            .height(34)
            .borderRadius(RADIUS_SM)
            .backgroundColor('#33FFFFFF')
            .fontColor(COL_FG)
            .placeholderColor(COL_FG_DIM)
            .margin({ top: 4 })
            .onChange((v: string): void => {
              this.tunnelName = v;
            })
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)

        Row({ space: 10 }) {
          Button('取消')
            .layoutWeight(1)
            .height(34)
            .fontSize(FS_SM)
            .backgroundColor(T_BTN_SECONDARY)
            .fontColor(COL_FG)
            .onClick((): void => {
              this.showTunnelDialog = false;
            })
          Button('启动')
            .layoutWeight(1)
            .height(34)
            .fontSize(FS_SM)
            .backgroundColor(COL_ACCENT)
            .fontColor(Color.White)
            .onClick((): void => {
              this.submitTunnel();
            })
          }
        .width('100%')
        .margin({ top: 4 })
      }
      .width(420)
      .constraintSize({ maxWidth: '92%' })
      .padding(16)
      .backgroundColor(this.panelBlur(COL_PANEL))
      .backdropBlur(24)
      .borderRadius(RADIUS_LG)
      .border({ width: 1, color: T_BORDER_STRONG })
      .transition(TransitionEffect.scale({ x: 0.94, y: 0.94 })
        .combine(TransitionEffect.OPACITY)
        .animation({ duration: 230, curve: Curve.Friction }))
    }
    .width('100%')
    .height('100%')
  }

  // 隧道类型选择 chip
  @Builder
  tunnelKindChip(kind: string, label: string, desc: string) {
    Column() {
      Text(label)
        .fontSize(FS_SM)
        .fontColor(this.tunnelKind === kind ? Color.White : COL_FG)
        .fontWeight(this.tunnelKind === kind ? FontWeight.Medium : FontWeight.Normal)
      Text(desc)
        .fontSize(FS_XS - 1)
        .fontColor(this.tunnelKind === kind ? '#ffffffcc' : COL_FG_DIM)
        .margin({ top: 2 })
    }
    .layoutWeight(1)
    .padding({ top: 8, bottom: 8, left: 6, right: 6 })
    .borderRadius(RADIUS_SM)
    .backgroundColor(this.tunnelKind === kind ? COL_ACCENT : '#33FFFFFF')
    .border({ width: 1, color: this.tunnelKind === kind ? COL_ACCENT : T_BORDER_STRONG })
    .onClick((): void => {
      this.tunnelKind = kind;
    })
  }

  @Builder
  mainArea() {
    Stack({ alignContent: Alignment.BottomEnd }) {
      Column() {
      if (this.showTerminal) {
        this.terminalPanel()
        // 终端与 SFTP 区之间的水平可拖分隔条（上下箭头光标）；文件模块折叠时隐藏
        if (!this.sftpCollapsed) {
        Row()
          .width('100%')
          .height(6)
          .hoverEffect(HoverEffect.None)
          .backgroundColor(this.termVDragHover ? '#4a90e255' : Color.Transparent)
          .onHover((isHover: boolean): void => {
            this.termVDragHover = isHover;
            if (isHover) {
              cursorControl.setCursor(pointer.PointerStyle.RESIZE_UP_DOWN);
            } else {
              cursorControl.restoreDefault();
              }
          })
          .gesture(PanGesture({ direction: PanDirection.Vertical, distance: 4 })
            .onActionStart((_e: GestureEvent): void => {
              this.termHStart = this.terminalHeightPct;
              cursorControl.setCursor(pointer.PointerStyle.RESIZE_UP_DOWN);
            })
            .onActionUpdate((e: GestureEvent): void => {
              if (this.mainAreaH <= 0) {
                return;
                }
              const pct = this.termHStart + e.offsetY / this.mainAreaH * 100;
              this.terminalHeightPct = Math.min(75, Math.max(15, pct));
            })
            .onActionEnd((_e: GestureEvent): void => {
              cursorControl.restoreDefault();
            })
            .onActionCancel((): void => {
              cursorControl.restoreDefault();
            }))
          }
      }
      if (!this.sftpCollapsed) {
        Column() {
          this.pathToolbar()
          Row() {
          this.treePanel()
          // 可拖动分隔条：横向拖动调整目录树宽度（对齐 meatshell 自由拖放）
          Row()
            .width(6)
            .height('100%')
            .hoverEffect(HoverEffect.None)
            .backgroundColor(this.treeDragHover ? '#4a90e255' : Color.Transparent)
            .onHover((isHover: boolean): void => {
              this.treeDragHover = isHover;
              // 鼠标悬停显示 Windows 风格左右箭头拖动光标
              if (isHover) {
                cursorControl.setCursor(pointer.PointerStyle.RESIZE_LEFT_RIGHT);
              } else {
                cursorControl.restoreDefault();
                }
            })
            .gesture(PanGesture({ direction: PanDirection.Horizontal, distance: 4 })
              .onActionStart((_e: GestureEvent): void => {
                this.treeWidthStart = this.sftpTreeWidth;
                cursorControl.setCursor(pointer.PointerStyle.RESIZE_LEFT_RIGHT);
              })
              .onActionUpdate((e: GestureEvent): void => {
                this.sftpTreeWidth = Math.min(420, Math.max(160, this.treeWidthStart + e.offsetX));
              })
              .onActionEnd((_e: GestureEvent): void => {
                cursorControl.restoreDefault();
              })
              .onActionCancel((): void => {
                cursorControl.restoreDefault();
              }))
          this.filePanel()
          }
        .width('100%')
        .layoutWeight(1)
          }
        .layoutWeight(1)
        .width('100%')
        // 显隐转场：向下滑出 / 从下方滑入
        .transition(TransitionEffect.translate({ y: 420 })
          .combine(TransitionEffect.OPACITY)
          .animation({ duration: 280, curve: Curve.Friction }))
      }
      }
      .width('100%')
      .height('100%')
      // 文件模块折叠：命令行右下角悬浮恢复图标（Stack 层 BottomEnd 对齐）
      Row() {
        SymbolGlyph($r('sys.symbol.arrow_up_to_line'))
          .fontSize(16)
          .fontColor([T_TEXT_SECONDARY])
      }
      .width(36)
      .height(36)
      .borderRadius(RADIUS_SM)
      .backgroundColor('#66000000')
      .margin(10)
      .justifyContent(FlexAlign.Center)
      .alignItems(VerticalAlign.Center)
      .visibility(this.sftpCollapsed ? Visibility.Visible : Visibility.None)
      // 出现/消失淡入淡出
      .transition(TransitionEffect.OPACITY
        .animation({ duration: 200, curve: Curve.EaseInOut }))
      .onClick((): void => {
        this.sftpCollapsed = false;
      })
    }
    .layoutWeight(1)
    .height('100%')
    .backgroundColor(Color.Transparent) // 壁纸模式下透出蒙层与壁纸
    .onAreaChange((_o: Area, n: Area): void => {
      // 记录主区高度（vp），用于水平分隔条拖动的百分比换算
      this.mainAreaH = n.height as number;
    })
  }

  // 状态行已删除（合并进标签栏状态灯：连接=绿 / 断开=黄），腾出高度给命令行区域

  // ── 导出/导入连接（JSON 文件，随会话持久化字段全量携带）────────────────
  exportSessions(): void {
    if (this.sessions.length === 0) {
      promptAction.showToast({ message: '没有可导出的会话' });
      return;
    }
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    const savePicker = new picker.DocumentViewPicker(ctx);
    const opts = new picker.DocumentSaveOptions();
    opts.newFileNames = ['quickterm_sessions.json'];
    savePicker.save(opts).then((uris: Array<string>): void => {
      if (uris.length === 0) {
        return; // 用户取消
      }
      const payload = JSON.stringify({
        version: 1,
        exportedAt: new Date().toISOString(),
        extraGroups: this.extraGroups,
        sessions: this.sessions,
      });
      const file = fs.openSync(uris[0], fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
      fs.writeSync(file.fd, payload);
      fs.closeSync(file.fd);
      promptAction.showToast({ message: '已导出 ' + this.sessions.length + ' 个会话' });
    }).catch((_e: BusinessError): void => {
      promptAction.showToast({ message: '导出失败' });
    });
  }

  importSessions(): void {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    const pk = new picker.DocumentViewPicker(ctx);
    const opts = new picker.DocumentSelectOptions();
    opts.fileSuffixFilters = ['.json'];
    pk.select(opts).then((uris: Array<string>): void => {
      if (uris.length === 0) {
        return; // 用户取消
      }
      const file = fs.openSync(uris[0], fs.OpenMode.READ_ONLY);
      const stat = fs.statSync(file.fd);
      const buf = new ArrayBuffer(stat.size);
      fs.readSync(file.fd, buf);
      fs.closeSync(file.fd);
      const text = this.decoder.decodeToString(new Uint8Array(buf));
      let parsed: Record<string, Object>;
      try {
        parsed = JSON.parse(text) as Record<string, Object>;
      } catch (e) {
        promptAction.showToast({ message: '文件不是有效的 JSON' });
        return;
      }
      // 兼容两种格式：{sessions:[...]} 或纯数组
      const rawList = Array.isArray(parsed)
        ? parsed as object[]
        : parsed['sessions'] as object[];
      if (!Array.isArray(rawList)) {
        promptAction.showToast({ message: '文件中没有会话数据' });
        return;
      }
      const incoming: Session[] = [];
      for (const item of rawList) {
        incoming.push(Session.fromObject(item as Record<string, Object>));
      }
      if (incoming.length === 0) {
        promptAction.showToast({ message: '文件中没有会话数据' });
        return;
      }
      // 合并：同 id 覆盖、新 id 追加；空分组（extraGroups）一并合并
      const merged = this.sessions.slice();
      let added = 0;
      let updated = 0;
      for (const s of incoming) {
        const idx = merged.findIndex((x: Session): boolean => x.id === s.id);
        if (idx >= 0) {
          merged[idx] = s;
          updated++;
        } else {
          merged.push(s);
          added++;
          }
        if (s.group !== '' && !this.extraGroups.includes(s.group)
          && !merged.some((x: Session): boolean => x.group === s.group)) {
          this.extraGroups.push(s.group);
          }
      }
      this.sessions = merged;
      this.saveAll();
      promptAction.showToast({ message: '导入完成：新增 ' + added + '，更新 ' + updated });
    }).catch((_e: BusinessError): void => {
      promptAction.showToast({ message: '导入失败' });
    });
  }

  // ── 设置-字体分类的内容表单（对齐原版：大小/行距/加粗/光标类型/颜色/预览）──
  @Builder
  prefRow(label: string, desc: string) {
    Column() {
      Text(label)
        .fontSize(FS_MD)
        .fontColor(COL_FG)
      Text(desc)
        .fontSize(FS_XS)
        .fontColor(COL_FG_DIM)
        .margin({ top: 3 })
    }
    .alignItems(HorizontalAlign.Start)
    .layoutWeight(1)
  }

  @Builder
  stepBox(value: string, onDec: () => void, onInc: () => void) {
    Row({ space: 8 }) {
      Text('−')
        .fontSize(16)
        .fontColor(COL_FG)
        .width(26)
        .height(26)
        .textAlign(TextAlign.Center)
        .borderRadius(4)
        .backgroundColor('#30333c')
        .onClick(onDec)
      Text(value)
        .fontSize(FS_SM)
        .fontColor(COL_FG)
        .constraintSize({ minWidth: 52 })
        .textAlign(TextAlign.Center)
      Text('+')
        .fontSize(16)
        .fontColor(COL_FG)
        .width(26)
        .height(26)
        .textAlign(TextAlign.Center)
        .borderRadius(4)
        .backgroundColor('#30333c')
        .onClick(onInc)
    }
    .alignItems(VerticalAlign.Center)
  }

  @Builder
  segChip(label: string, active: boolean, onClick: () => void) {
    Text(label)
      .fontSize(FS_SM)
      .fontColor(active ? COL_FG : T_TEXT_SECONDARY)
      .height(28)
      .padding({ left: 12, right: 12 })
      .borderRadius(RADIUS_SM)
      .border({ width: 1, color: active ? COL_ACCENT : T_BORDER_STRONG })
      .backgroundColor(active ? '#4a90e233' : Color.Transparent)
      .onClick(onClick)
  }

  // 光标颜色选择面板（对齐原版：当前色预览 + hex + 色块网格）
  @Builder
  cursorColorPopup() {
    Column({ space: 10 }) {
      Row({ space: 8 }) {
        Row()
          .width(20)
          .height(20)
          .borderRadius(4)
          .border({ width: 1, color: T_BORDER_STRONG })
          .backgroundColor(/^#[0-9a-fA-F]{6}$/.test(this.cursorColorHex) ? this.cursorColorHex : Color.Transparent)
        Text(this.cursorColorHex)
          .fontSize(FS_SM)
          .fontColor(COL_FG)
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.Start }) {
        ForEach(this.presetColors, (c: string) => {
          Row()
            .width(26)
            .height(26)
            .borderRadius(6)
            .margin(4)
            .backgroundColor(c)
            .border({ width: 2, color: this.cursorColorHex.toUpperCase() === c.toUpperCase() ? COL_FG : Color.Transparent })
            .onClick((): void => {
              this.cursorColorHex = c;
              this.saveTermPrefs();
              this.draw();
              this.cursorPickerOpen = false;
            })
        }, (c: string): string => c)
      }
      .width(212)
    }
    .padding(12)
    .width(230)
    .borderRadius(RADIUS_MD)
    .backgroundColor(COL_PANEL)
    .border({ width: 1, color: T_BORDER_STRONG })
  }

  @Builder
  fontPrefsContent() {
    Scroll() {
      Column({ space: 16 }) {
        // 终端字体大小（内联：@Builder 传值非响应式，直接绑定才能实时刷新）
        Row() {
          Column() {
            Text('终端字体大小')
              .fontSize(FS_MD)
              .fontColor(COL_FG)
            Text('终端文字的像素大小。')
              .fontSize(FS_XS)
              .fontColor(COL_FG_DIM)
              .margin({ top: 3 })
            }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)
          Row({ space: 8 }) {
            Text('−')
              .fontSize(16)
              .fontColor(COL_FG)
              .width(26)
              .height(26)
              .textAlign(TextAlign.Center)
              .borderRadius(4)
              .backgroundColor('#30333c')
              .onClick((): void => {
                this.termFontPx = Math.max(10, this.termFontPx - 1);
                this.applyTermPrefs();
              })
            Text(this.termFontPx + 'px')
              .fontSize(FS_SM)
              .fontColor(COL_FG)
              .constraintSize({ minWidth: 52 })
              .textAlign(TextAlign.Center)
            Text('+')
              .fontSize(16)
              .fontColor(COL_FG)
              .width(26)
              .height(26)
              .textAlign(TextAlign.Center)
              .borderRadius(4)
              .backgroundColor('#30333c')
              .onClick((): void => {
                this.termFontPx = Math.min(32, this.termFontPx + 1);
                this.applyTermPrefs();
              })
            }
          .alignItems(VerticalAlign.Center)
          }
        .width('100%')
        .alignItems(VerticalAlign.Center)

        // 终端行距
        Row() {
          Column() {
            Text('终端行距')
              .fontSize(FS_MD)
              .fontColor(COL_FG)
            Text('调整终端行距，可设置得更紧凑或更宽松。')
              .fontSize(FS_XS)
              .fontColor(COL_FG_DIM)
              .margin({ top: 3 })
            }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)
          Row({ space: 8 }) {
            Text('−')
              .fontSize(16)
              .fontColor(COL_FG)
              .width(26)
              .height(26)
              .textAlign(TextAlign.Center)
              .borderRadius(4)
              .backgroundColor('#30333c')
              .onClick((): void => {
                this.termLineSpacing = Math.max(50, this.termLineSpacing - 10);
                this.applyTermPrefs();
              })
            Text(this.termLineSpacing + '%')
              .fontSize(FS_SM)
              .fontColor(COL_FG)
              .constraintSize({ minWidth: 52 })
              .textAlign(TextAlign.Center)
            Text('+')
              .fontSize(16)
              .fontColor(COL_FG)
              .width(26)
              .height(26)
              .textAlign(TextAlign.Center)
              .borderRadius(4)
              .backgroundColor('#30333c')
              .onClick((): void => {
                this.termLineSpacing = Math.min(200, this.termLineSpacing + 10);
                this.applyTermPrefs();
              })
            }
          .alignItems(VerticalAlign.Center)
          }
        .width('100%')
        .alignItems(VerticalAlign.Center)

        // 终端字体加粗
        Row() {
          Column() {
            Text('终端字体加粗')
              .fontSize(FS_MD)
              .fontColor(COL_FG)
            Text('让普通终端输出使用加粗字重。')
              .fontSize(FS_XS)
              .fontColor(COL_FG_DIM)
              .margin({ top: 3 })
            }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)
          Toggle({ type: ToggleType.Switch, isOn: this.termBoldNormal })
            .selectedColor(COL_ACCENT)
            .onChange((on: boolean): void => {
              this.termBoldNormal = on;
              this.applyTermPrefs();
            })
          }
        .width('100%')
        .alignItems(VerticalAlign.Center)

        // 光标类型（内联）
        Column() {
          Column() {
            Text('光标类型')
              .fontSize(FS_MD)
              .fontColor(COL_FG)
            Text('选择终端输入光标的形状。')
              .fontSize(FS_XS)
              .fontColor(COL_FG_DIM)
              .margin({ top: 3 })
            }
          .alignItems(HorizontalAlign.Start)
          Row({ space: 6 }) {
            Text('块状')
              .fontSize(FS_SM)
              .fontColor(this.cursorStyle === 'block' ? COL_FG : T_TEXT_SECONDARY)
              .height(28)
              .padding({ left: 12, right: 12 })
              .borderRadius(RADIUS_SM)
              .border({ width: 1, color: this.cursorStyle === 'block' ? COL_ACCENT : T_BORDER_STRONG })
              .backgroundColor(this.cursorStyle === 'block' ? '#4a90e233' : Color.Transparent)
              .onClick((): void => {
                this.cursorStyle = 'block';
                this.saveTermPrefs();
                this.draw();
              })
            Text('竖线')
              .fontSize(FS_SM)
              .fontColor(this.cursorStyle === 'bar' ? COL_FG : T_TEXT_SECONDARY)
              .height(28)
              .padding({ left: 12, right: 12 })
              .borderRadius(RADIUS_SM)
              .border({ width: 1, color: this.cursorStyle === 'bar' ? COL_ACCENT : T_BORDER_STRONG })
              .backgroundColor(this.cursorStyle === 'bar' ? '#4a90e233' : Color.Transparent)
              .onClick((): void => {
                this.cursorStyle = 'bar';
                this.saveTermPrefs();
                this.draw();
              })
            Text('下划线')
              .fontSize(FS_SM)
              .fontColor(this.cursorStyle === 'underline' ? COL_FG : T_TEXT_SECONDARY)
              .height(28)
              .padding({ left: 12, right: 12 })
              .borderRadius(RADIUS_SM)
              .border({ width: 1, color: this.cursorStyle === 'underline' ? COL_ACCENT : T_BORDER_STRONG })
              .backgroundColor(this.cursorStyle === 'underline' ? '#4a90e233' : Color.Transparent)
              .onClick((): void => {
                this.cursorStyle = 'underline';
                this.saveTermPrefs();
                this.draw();
              })
            }
          .margin({ top: 6 })
          }
        .width('100%')
        .alignItems(HorizontalAlign.Start)

        // 光标颜色（内联）
        Column() {
          Column() {
            Text('光标颜色')
              .fontSize(FS_MD)
              .fontColor(COL_FG)
            Text('输入十六进制 RGB 颜色。')
              .fontSize(FS_XS)
              .fontColor(COL_FG_DIM)
              .margin({ top: 3 })
            }
          .alignItems(HorizontalAlign.Start)
          Row({ space: 8 }) {
            Row()
              .width(22)
              .height(22)
              .borderRadius(4)
              .border({ width: 1, color: T_BORDER_STRONG })
              .backgroundColor(/^#[0-9a-fA-F]{6}$/.test(this.cursorColorHex) ? this.cursorColorHex : Color.Transparent)
              .onClick((): void => {
                this.cursorPickerOpen = !this.cursorPickerOpen;
              })
              .bindPopup(this.cursorPickerOpen, {
                builder: this.cursorColorPopup(),
                placement: Placement.Bottom,
                popupColor: Color.Transparent,
                enableArrow: false,
                mask: { color: Color.Transparent },
                onStateChange: (e: PopupStateChangeParam): void => {
                  if (!e.isVisible) {
                    this.cursorPickerOpen = false;
                    }
                  }
              })
            TextInput({ text: this.cursorColorHex, placeholder: '#D4D4D4' })
              .width(140)
              .height(30)
              .fontSize(FS_SM)
              .borderRadius(RADIUS_SM)
              .backgroundColor(T_BG_ELEVATED)
              .fontColor(COL_FG)
              .placeholderColor(COL_FG_DIM)
              .onChange((v: string): void => {
                this.cursorColorHex = v;
                if (/^#[0-9a-fA-F]{6}$/.test(v)) {
                  this.saveTermPrefs();
                  this.draw();
                  }
              })
            }
          .margin({ top: 6 })
          .alignItems(VerticalAlign.Center)
          }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
    }
    .align(Alignment.Top)
    .layoutWeight(1)
    .width('100%')
    .scrollBar(BarState.Auto)
  }

  // ── 界面设置弹窗（对齐原版设置：左侧分类列表 + 右侧内容区，内容开发中）────
  @Builder
  UIPrefItemRow(icon: Resource, label: string, index: number) {
    Row() {
      SymbolGlyph(icon)
        .fontSize(15)
        .fontColor([this.uiPrefSel === index ? COL_FG : T_TEXT_SECONDARY])
        .width(24)
      Text(label)
        .fontSize(FS_MD)
        .fontColor(this.uiPrefSel === index ? COL_FG : T_TEXT_SECONDARY)
        .layoutWeight(1)
        .margin({ left: 8 })
    }
    .width('100%')
    .height(34)
    .padding({ left: 10, right: 10 })
    .borderRadius(RADIUS_SM)
    .backgroundColor(this.uiPrefSel === index ? T_BG_ELEVATED : Color.Transparent)
    .onClick((): void => {
      this.uiPrefSel = index;
    })
  }

  @Builder
  uiPrefsDialog() {
    Stack({ alignContent: Alignment.Center }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor('#000000E6')
        .onClick((): void => {
          this.showUIPrefs = false;
        })
        .transition(TransitionEffect.OPACITY.animation({ duration: 200, curve: Curve.EaseInOut }))
      Column() {
        // 标题栏（可拖动移动整个弹窗）
        Row() {
          Text('设置')
            .fontSize(FS_MD + 2)
            .fontWeight(FontWeight.Medium)
            .fontColor(COL_FG)
            .layoutWeight(1)
          SymbolGlyph($r('sys.symbol.xmark'))
            .fontSize(16)
            .fontColor([COL_FG_DIM])
            .onClick((): void => {
              this.showUIPrefs = false;
            })
          }
        .width('100%')
        .height(44)
        .padding({ left: 16, right: 12 })
        .border({ width: { bottom: 1 }, color: COL_BORDER })
        .alignItems(VerticalAlign.Center)
        .hoverEffect(HoverEffect.None)
        .gesture(PanGesture({ direction: PanDirection.All, distance: 3 })
          .onActionStart((_e: GestureEvent): void => {
            this.prefsDragStart = [this.prefsOffX, this.prefsOffY];
          })
          .onActionUpdate((e: GestureEvent): void => {
            this.prefsOffX = this.prefsDragStart[0] + e.offsetX;
            this.prefsOffY = this.prefsDragStart[1] + e.offsetY;
          }))

        Row() {
          // 左侧分类列表
          Column() {
            ForEach(this.uiPrefItems, (item: UIPrefItem, i: number) => {
              this.UIPrefItemRow(item.icon, item.label, i)
            }, (item: UIPrefItem): string => item.label)
            }
          .width(150)
          .height('100%')
          .padding({ top: 8, left: 6, right: 6 })
          // 不设背景：与右侧内容区同为面板毛玻璃底色，仅以竖线分隔
          .border({ width: { right: 1 }, color: COL_BORDER })

          // 右侧内容区
          Column() {
            if (this.uiPrefSel === 1) {
              // 输入分类（全内联绑定）
              Column({ space: 18 }) {
                Row() {
                  Column() {
                    Text('确认多行粘贴')
                      .fontSize(FS_MD)
                      .fontColor(COL_FG)
                    Text('发送多行内容前显示确认窗口。')
                      .fontSize(FS_XS)
                      .fontColor(COL_FG_DIM)
                      .margin({ top: 3 })
                    }
                  .alignItems(HorizontalAlign.Start)
                  .layoutWeight(1)
                  Toggle({ type: ToggleType.Switch, isOn: this.pasteConfirmMulti })
                    .selectedColor(COL_ACCENT)
                    .onChange((on: boolean): void => {
                      this.pasteConfirmMulti = on;
                      this.saveTermPrefs();
                    })
                  }
                .width('100%')
                .alignItems(VerticalAlign.Center)
                Row() {
                  Column() {
                    Text('额外粘贴快捷键')
                      .fontSize(FS_MD)
                      .fontColor(COL_FG)
                    Text('启用 Ctrl+Alt+V、Shift+Insert 和鼠标中键粘贴。')
                      .fontSize(FS_XS)
                      .fontColor(COL_FG_DIM)
                      .margin({ top: 3 })
                    }
                  .alignItems(HorizontalAlign.Start)
                  .layoutWeight(1)
                  Toggle({ type: ToggleType.Switch, isOn: this.pasteExtraShortcuts })
                    .selectedColor(COL_ACCENT)
                    .onChange((on: boolean): void => {
                      this.pasteExtraShortcuts = on;
                      this.saveTermPrefs();
                    })
                  }
                .width('100%')
                .alignItems(VerticalAlign.Center)
                }
              .width('100%')
              .alignItems(HorizontalAlign.Start)
            } else if (this.uiPrefSel === 0) {
              // 字体分类
              this.fontPrefsContent()
            } else if (this.uiPrefSel === 3) {
              // 壁纸分类：图片（内置 / 自定义）与纯色两类
              Scroll() {
                Column({ space: 16 }) {
                Column() {
                  Text('壁纸')
                    .fontSize(FS_MD)
                    .fontColor(COL_FG)
                  Text('选择一张壁纸，界面会沉浸式地适配它的颜色（强调色、面板、深浅）。')
                    .fontSize(FS_XS)
                    .fontColor(COL_FG_DIM)
                    .margin({ top: 3 })
                  }
                .width('100%')
                .alignItems(HorizontalAlign.Start)

                // ── 纯色壁纸 ──
                Text('纯色壁纸')
                  .fontSize(FS_MD)
                  .fontColor(COL_FG)
                Row({ space: 10 }) {
                  ForEach(['none', 'light', 'dark', 'fantasy', 'ms'], (wp: string) => {
                    Column({ space: 4 }) {
                      Stack({ alignContent: Alignment.TopEnd }) {
                        Row()
                          .width(78)
                          .height(48)
                          .borderRadius(RADIUS_SM)
                          .linearGradient({
                            angle: 135,
                            colors: this.wallpaperGradient(wp),
                          })
                          .border({ width: 2, color: this.wallpaper === wp ? COL_ACCENT : T_BORDER_STRONG })
                        if (wp === 'none') {
                          Text('✕')
                            .fontSize(14)
                            .fontColor(T_TEXT_SECONDARY)
                          }
                        if (this.wallpaper === wp) {
                          Text('✓')
                            .fontSize(11)
                            .fontColor(Color.White)
                            .width(16)
                            .height(16)
                            .textAlign(TextAlign.Center)
                            .borderRadius(8)
                            .backgroundColor(COL_ACCENT)
                            .margin({ top: 2, right: 2 })
                          }
                        }
                      .onClick((): void => {
                        this.wallpaper = wp;
                        this.saveTermPrefs();
                        this.syncWallpaperTint();
                        this.draw();
                      })
                      Text(wp === 'none' ? '无' : wp === 'light' ? '简约·浅' : wp === 'dark' ? '简约·暗'
                        : wp === 'fantasy' ? '幻想3048' : 'MS')
                        .fontSize(FS_XS)
                        .fontColor(COL_FG_DIM)
                      }
                    .alignItems(HorizontalAlign.Center)
                  }, (wp: string): string => wp)
                  }
                .width('100%')
                .alignItems(VerticalAlign.Top)

                // ── 图片壁纸 ──
                Text('图片壁纸')
                  .fontSize(FS_MD)
                  .fontColor(COL_FG)
                Row({ space: 10 }) {
                  // 内置 MS
                  Column({ space: 4 }) {
                    Stack({ alignContent: Alignment.TopEnd }) {
                      Image($r('app.media.wallpaper_ms'))
                        .width(78)
                        .height(48)
                        .borderRadius(RADIUS_SM)
                        .objectFit(ImageFit.Cover)
                        .border({ width: 2, color: this.wallpaper === 'img:ms' ? COL_ACCENT : T_BORDER_STRONG })
                      if (this.wallpaper === 'img:ms') {
                        Text('✓')
                          .fontSize(11)
                          .fontColor(Color.White)
                          .width(16)
                          .height(16)
                          .textAlign(TextAlign.Center)
                          .borderRadius(8)
                          .backgroundColor(COL_ACCENT)
                          .margin({ top: 2, right: 2 })
                        }
                      }
                    Text('MS')
                      .fontSize(FS_XS)
                      .fontColor(COL_FG_DIM)
                    }
                  .alignItems(HorizontalAlign.Center)
                  .onClick((): void => {
                    this.wallpaper = 'img:ms';
                    this.saveTermPrefs();
                    this.syncWallpaperTint();
                    this.draw();
                  })
                  // 内置 Miku
                  Column({ space: 4 }) {
                    Stack({ alignContent: Alignment.TopEnd }) {
                      Image($r('app.media.wallpaper_miku'))
                        .width(78)
                        .height(48)
                        .borderRadius(RADIUS_SM)
                        .objectFit(ImageFit.Cover)
                        .border({ width: 2, color: this.wallpaper === 'img:miku' ? COL_ACCENT : T_BORDER_STRONG })
                      if (this.wallpaper === 'img:miku') {
                        Text('✓')
                          .fontSize(11)
                          .fontColor(Color.White)
                          .width(16)
                          .height(16)
                          .textAlign(TextAlign.Center)
                          .borderRadius(8)
                          .backgroundColor(COL_ACCENT)
                          .margin({ top: 2, right: 2 })
                        }
                      }
                    Text('Miku')
                      .fontSize(FS_XS)
                      .fontColor(COL_FG_DIM)
                    }
                  .alignItems(HorizontalAlign.Center)
                  .onClick((): void => {
                    this.wallpaper = 'img:miku';
                    this.saveTermPrefs();
                    this.syncWallpaperTint();
                    this.draw();
                  })
                  // 内置 Miku 赛博朋克
                  Column({ space: 4 }) {
                    Stack({ alignContent: Alignment.TopEnd }) {
                      Image($r('app.media.wallpaper_miku_cyberpunk'))
                        .width(78)
                        .height(48)
                        .borderRadius(RADIUS_SM)
                        .objectFit(ImageFit.Cover)
                        .border({ width: 2, color: this.wallpaper === 'img:miku_cp' ? COL_ACCENT : T_BORDER_STRONG })
                      if (this.wallpaper === 'img:miku_cp') {
                        Text('✓')
                          .fontSize(11)
                          .fontColor(Color.White)
                          .width(16)
                          .height(16)
                          .textAlign(TextAlign.Center)
                          .borderRadius(8)
                          .backgroundColor(COL_ACCENT)
                          .margin({ top: 2, right: 2 })
                        }
                      }
                    Text('初音·赛博')
                      .fontSize(FS_XS)
                      .fontColor(COL_FG_DIM)
                    }
                  .alignItems(HorizontalAlign.Center)
                  .onClick((): void => {
                    this.wallpaper = 'img:miku_cp';
                    this.saveTermPrefs();
                    this.syncWallpaperTint();
                    this.draw();
                  })
                  // 内置 MS 青
                  Column({ space: 4 }) {
                    Stack({ alignContent: Alignment.TopEnd }) {
                      Image($r('app.media.wallpaper_ms_cyan'))
                        .width(78)
                        .height(48)
                        .borderRadius(RADIUS_SM)
                        .objectFit(ImageFit.Cover)
                        .border({ width: 2, color: this.wallpaper === 'img:ms_cyan' ? COL_ACCENT : T_BORDER_STRONG })
                      if (this.wallpaper === 'img:ms_cyan') {
                        Text('✓')
                          .fontSize(11)
                          .fontColor(Color.White)
                          .width(16)
                          .height(16)
                          .textAlign(TextAlign.Center)
                          .borderRadius(8)
                          .backgroundColor(COL_ACCENT)
                          .margin({ top: 2, right: 2 })
                        }
                      }
                    Text('MS·青')
                      .fontSize(FS_XS)
                      .fontColor(COL_FG_DIM)
                    }
                  .alignItems(HorizontalAlign.Center)
                  .onClick((): void => {
                    this.wallpaper = 'img:ms_cyan';
                    this.saveTermPrefs();
                    this.syncWallpaperTint();
                    this.draw();
                  })
                  // 内置 MS 紫
                  Column({ space: 4 }) {
                    Stack({ alignContent: Alignment.TopEnd }) {
                      Image($r('app.media.wallpaper_ms_purple'))
                        .width(78)
                        .height(48)
                        .borderRadius(RADIUS_SM)
                        .objectFit(ImageFit.Cover)
                        .border({ width: 2, color: this.wallpaper === 'img:ms_purple' ? COL_ACCENT : T_BORDER_STRONG })
                      if (this.wallpaper === 'img:ms_purple') {
                        Text('✓')
                          .fontSize(11)
                          .fontColor(Color.White)
                          .width(16)
                          .height(16)
                          .textAlign(TextAlign.Center)
                          .borderRadius(8)
                          .backgroundColor(COL_ACCENT)
                          .margin({ top: 2, right: 2 })
                        }
                      }
                    Text('MS·紫')
                      .fontSize(FS_XS)
                      .fontColor(COL_FG_DIM)
                    }
                  .alignItems(HorizontalAlign.Center)
                  .onClick((): void => {
                    this.wallpaper = 'img:ms_purple';
                    this.saveTermPrefs();
                    this.syncWallpaperTint();
                    this.draw();
                  })
                  // 内置 Windows
                  Column({ space: 4 }) {
                    Stack({ alignContent: Alignment.TopEnd }) {
                      Image($r('app.media.wallpaper_windows'))
                        .width(78)
                        .height(48)
                        .borderRadius(RADIUS_SM)
                        .objectFit(ImageFit.Cover)
                        .border({ width: 2, color: this.wallpaper === 'img:win' ? COL_ACCENT : T_BORDER_STRONG })
                      if (this.wallpaper === 'img:win') {
                        Text('✓')
                          .fontSize(11)
                          .fontColor(Color.White)
                          .width(16)
                          .height(16)
                          .textAlign(TextAlign.Center)
                          .borderRadius(8)
                          .backgroundColor(COL_ACCENT)
                          .margin({ top: 2, right: 2 })
                        }
                      }
                    Text('Windows')
                      .fontSize(FS_XS)
                      .fontColor(COL_FG_DIM)
                    }
                  .alignItems(HorizontalAlign.Center)
                  .onClick((): void => {
                    this.wallpaper = 'img:win';
                    this.saveTermPrefs();
                    this.syncWallpaperTint();
                    this.draw();
                  })
                  }
                .width('100%')
                .alignItems(VerticalAlign.Top)

                // ── 图片壁纸：自定义 ──
                Row({ space: 10 }) {
                  // 自定义
                  Column({ space: 4 }) {
                    Row() {
                      SymbolGlyph($r('sys.symbol.arrow_up'))
                        .fontSize(16)
                        .fontColor([T_TEXT_SECONDARY])
                      }
                    .width(78)
                    .height(48)
                    .borderRadius(RADIUS_SM)
                    .backgroundColor(T_BG_ELEVATED)
                    .border({ width: 2, color: this.wallpaper === 'custom' ? COL_ACCENT : T_BORDER_STRONG })
                    .alignItems(VerticalAlign.Center)
                    .justifyContent(FlexAlign.Center)
                    Text('自定义')
                      .fontSize(FS_XS)
                      .fontColor(COL_FG_DIM)
                    }
                  .alignItems(HorizontalAlign.Center)
                  .onClick((): void => {
                    this.pickWallpaper();
                  })
                  Button('选择文件...')
                    .height(30)
                    .fontSize(FS_SM)
                    .backgroundColor(COL_ACCENT)
                    .fontColor(Color.White)
                    .onClick((): void => {
                      this.pickWallpaper();
                    })
                  }
                .width('100%')
                .alignItems(VerticalAlign.Top)

                // 遮罩透明度（原版语义：越右壁纸越透出；纯色壁纸时无效果）
                Column() {
                  Text('遮罩')
                    .fontSize(FS_MD)
                    .fontColor(COL_FG)
                  Text('壁纸透过面板 / 终端背景的程度，越往右壁纸越透出。')
                    .fontSize(FS_XS)
                    .fontColor(COL_FG_DIM)
                    .margin({ top: 3 })
                  Row({ space: 10 }) {
                    Slider({
                      value: this.wallpaperOpacity,
                      min: 0,
                      max: 100,
                      step: 1,
                      style: SliderStyle.OutSet,
                    })
                      .selectedColor('#c76ae0')
                      .trackColor('#30333c')
                      .blockColor(Color.White)
                      .showTips(true)
                      .layoutWeight(1)
                      .onChange((v: number): void => {
                        this.wallpaperOpacity = Math.round(v);
                        this.saveTermPrefs();
                        this.syncWallpaperTint();
                        this.draw();
                      })
                    Text(this.wallpaperOpacity + '%')
                      .fontSize(FS_SM)
                      .fontColor(COL_FG)
                      .width(44)
                      .textAlign(TextAlign.End)
                    }
                  .width('100%')
                  .margin({ top: 10 })
                  .alignItems(VerticalAlign.Center)
                  }
                .width('100%')
                .alignItems(HorizontalAlign.Start)

                // 弹窗透明度（设置/关于/系统信息/新建会话弹窗面板的底色 alpha）
                Column() {
                  Text('弹窗透明度')
                    .fontSize(FS_MD)
                    .fontColor(COL_FG)
                  Text('弹窗面板底色的不透明度，越往左弹窗越透、壁纸越明显。')
                    .fontSize(FS_XS)
                    .fontColor(COL_FG_DIM)
                    .margin({ top: 3 })
                  Row({ space: 10 }) {
                    Slider({
                      value: this.dialogOpacity,
                      min: 0,
                      max: 100,
                      step: 1,
                      style: SliderStyle.OutSet,
                    })
                      .selectedColor('#c76ae0')
                      .trackColor('#30333c')
                      .blockColor(Color.White)
                      .showTips(true)
                      .layoutWeight(1)
                      .onChange((v: number): void => {
                        this.dialogOpacity = Math.round(v);
                        this.saveTermPrefs();
                        this.syncWallpaperTint();
                      })
                    Text(this.dialogOpacity + '%')
                      .fontSize(FS_SM)
                      .fontColor(COL_FG)
                      .width(44)
                      .textAlign(TextAlign.End)
                    }
                  .width('100%')
                  .margin({ top: 10 })
                  .alignItems(VerticalAlign.Center)
                  }
                .width('100%')
                .alignItems(HorizontalAlign.Start)
                }
              .width('100%')
              .alignItems(HorizontalAlign.Start)
              }
            .align(Alignment.Top)
            .layoutWeight(1)
            .width('100%')
            .scrollBar(BarState.Auto)
            } else if (this.uiPrefSel === 2) {
              // 渲染分类：鸿蒙无软件/GPU 渲染器切换（ArkUI 恒走 GPU 加速管线），
              // 提供实际可用的重绘帧率限制
              Column({ space: 18 }) {
                Column() {
                  Text('渲染器')
                    .fontSize(FS_MD)
                    .fontColor(COL_FG)
                  Text('鸿蒙版始终使用系统 GPU 加速渲染（ArkUI RenderService），无需选择渲染后端。')
                    .fontSize(FS_XS)
                    .fontColor(COL_FG_DIM)
                    .margin({ top: 3 })
                  }
                .width('100%')
                .alignItems(HorizontalAlign.Start)

                Column() {
                  Text('重绘帧率')
                    .fontSize(FS_MD)
                    .fontColor(COL_FG)
                  Text('限制终端重绘频率：高频日志输出时降低帧率可减少负载与耗电。')
                    .fontSize(FS_XS)
                    .fontColor(COL_FG_DIM)
                    .margin({ top: 3 })
                  Row({ space: 6 }) {
                    Text('自动')
                      .fontSize(FS_SM)
                      .fontColor(this.rendererFps === 0 ? COL_FG : T_TEXT_SECONDARY)
                      .height(28)
                      .padding({ left: 12, right: 12 })
                      .borderRadius(RADIUS_SM)
                      .border({ width: 1, color: this.rendererFps === 0 ? COL_ACCENT : T_BORDER_STRONG })
                      .backgroundColor(this.rendererFps === 0 ? '#4a90e233' : Color.Transparent)
                      .onClick((): void => {
                        this.rendererFps = 0;
                        this.saveTermPrefs();
                      })
                    Text('30 FPS')
                      .fontSize(FS_SM)
                      .fontColor(this.rendererFps === 30 ? COL_FG : T_TEXT_SECONDARY)
                      .height(28)
                      .padding({ left: 12, right: 12 })
                      .borderRadius(RADIUS_SM)
                      .border({ width: 1, color: this.rendererFps === 30 ? COL_ACCENT : T_BORDER_STRONG })
                      .backgroundColor(this.rendererFps === 30 ? '#4a90e233' : Color.Transparent)
                      .onClick((): void => {
                        this.rendererFps = 30;
                        this.saveTermPrefs();
                      })
                    Text('60 FPS')
                      .fontSize(FS_SM)
                      .fontColor(this.rendererFps === 60 ? COL_FG : T_TEXT_SECONDARY)
                      .height(28)
                      .padding({ left: 12, right: 12 })
                      .borderRadius(RADIUS_SM)
                      .border({ width: 1, color: this.rendererFps === 60 ? COL_ACCENT : T_BORDER_STRONG })
                      .backgroundColor(this.rendererFps === 60 ? '#4a90e233' : Color.Transparent)
                      .onClick((): void => {
                        this.rendererFps = 60;
                        this.saveTermPrefs();
                      })
                    }
                  .margin({ top: 6 })
                  }
                .width('100%')
                .alignItems(HorizontalAlign.Start)

                Column() {
                  Text('配色方案')
                    .fontSize(FS_MD)
                    .fontColor(COL_FG)
                  Text('终端 ANSI 16 色与默认前景色；终端背景仍由壁纸/遮罩控制。')
                    .fontSize(FS_XS)
                    .fontColor(COL_FG_DIM)
                    .margin({ top: 3 })
                  Column({ space: 6 }) {
                    ForEach(TERM_THEMES, (t: TermTheme): void => {
                      Row({ space: 8 }) {
                        // 色板预览：主题 16 色前 8 色
                        Row({ space: 2 }) {
                          ForEach(t.ansi16.slice(0, 8), (c: string): void => {
                            Row().width(8).height(20).backgroundColor(c)
                          }, (c: string): string => c)
                          }
                        .borderRadius(4)
                        .clip(true)
                        Text(t.name)
                          .fontSize(FS_SM)
                          .fontColor(this.termThemeKey === t.key ? COL_FG : T_TEXT_SECONDARY)
                          .layoutWeight(1)
                        if (this.termThemeKey === t.key) {
                          Text('✓')
                            .fontSize(FS_SM)
                            .fontColor(COL_ACCENT)
                          }
                        }
                      .width('100%')
                      .height(34)
                      .padding({ left: 10, right: 10 })
                      .borderRadius(RADIUS_SM)
                      .border({ width: 1, color: this.termThemeKey === t.key ? COL_ACCENT : T_BORDER_STRONG })
                      .backgroundColor(this.termThemeKey === t.key ? '#4a90e233' : Color.Transparent)
                      .alignItems(VerticalAlign.Center)
                      .onClick((): void => {
                        this.termThemeKey = t.key;
                        setTermThemeByKey(t.key);
                        this.saveTermPrefs();
                        this.draw();
                      })
                    }, (t: TermTheme): string => t.key)
                    }
                  .width('100%')
                  .margin({ top: 6 })
                  }
                .width('100%')
                .alignItems(HorizontalAlign.Start)

                Column() {
                  Text('命令完成通知')
                    .fontSize(FS_MD)
                    .fontColor(COL_FG)
                  Text('应用切到后台后，命令输出停止时发送系统通知提醒你回来。')
                    .fontSize(FS_XS)
                    .fontColor(COL_FG_DIM)
                    .margin({ top: 3 })
                  Row() {
                    Text('后台执行完成时通知我')
                      .fontSize(FS_SM)
                      .fontColor(T_TEXT_SECONDARY)
                      .layoutWeight(1)
                    Toggle({ type: ToggleType.Switch, isOn: this.notifyOnDone })
                      .selectedColor(COL_ACCENT)
                      .onChange((isOn: boolean): void => {
                        this.notifyOnDone = isOn;
                        this.saveTermPrefs();
                      })
                    }
                  .width('100%')
                  .margin({ top: 6 })
                  .alignItems(VerticalAlign.Center)
                  }
                .width('100%')
                .alignItems(HorizontalAlign.Start)
                }
              .width('100%')
                .alignItems(HorizontalAlign.Start)
            } else if (this.uiPrefSel === 4) {
              // 文本高亮分类：预设规则 + 自定义规则
              Column({ space: 18 }) {
                Text('文本高亮')
                  .fontSize(FS_MD)
                  .fontColor(COL_FG)
                Text('按规则自动为终端文本着色（IP、日志级别、时间戳等），规则随偏好保存。')
                  .fontSize(FS_XS)
                  .fontColor(COL_FG_DIM)
                  .margin({ top: 3 })

                Column() {
                  Row() {
                    Text('预设规则')
                      .fontSize(FS_MD)
                      .fontColor(COL_FG)
                      .layoutWeight(1)
                    Text('一键全关')
                      .fontSize(FS_SM)
                      .fontColor(COL_ACCENT)
                      .onClick((): void => {
                        this.highlightRules = this.highlightRules.map((r: HighlightRule): HighlightRule =>
                          r.builtin ? { id: r.id, name: r.name, pattern: r.pattern, color: r.color,
                            ignoreCase: r.ignoreCase, enabled: false, builtin: true } : r);
                        this.saveHighlightRules();
                      })
                    }
                  .width('100%')
                  Text('覆盖 IP、URL、日志等级、时间和路径')
                    .fontSize(FS_XS)
                    .fontColor(COL_FG_DIM)
                    .width('100%')
                    .margin({ top: 2 })
                  }
                .width('100%')
                .alignItems(HorizontalAlign.Start)

                Column({ space: 8 }) {
                  ForEach(this.highlightRules.filter((r: HighlightRule): boolean => r.builtin),
                    (r: HighlightRule): void => {
                      this.hlRuleCard(r)
                    }, (r: HighlightRule): string => r.id + r.enabled.toString())
                  }
                .width('100%')

                Row() {
                  Text('自定义规则')
                    .fontSize(FS_MD)
                    .fontColor(COL_FG)
                    .layoutWeight(1)
                  Text('一键全开')
                    .fontSize(FS_SM)
                    .fontColor(COL_ACCENT)
                    .onClick((): void => {
                      this.highlightRules = this.highlightRules.map((r: HighlightRule): HighlightRule =>
                        !r.builtin ? { id: r.id, name: r.name, pattern: r.pattern, color: r.color,
                          ignoreCase: r.ignoreCase, enabled: true, builtin: false } : r);
                      this.saveHighlightRules();
                    })
                  }
                .width('100%')
                .alignItems(VerticalAlign.Center)

                Column() {
                  Row({ space: 6 }) {
                    SymbolGlyph($r('sys.symbol.plus_circle'))
                      .fontSize(18)
                      .fontColor([T_TEXT_SECONDARY])
                    Text('添加规则')
                      .fontSize(FS_SM)
                      .fontColor(T_TEXT_SECONDARY)
                    }
                  .width('100%')
                  .height(44)
                  .justifyContent(FlexAlign.Center)
                  .borderRadius(RADIUS_SM)
                  .border({ width: 1, color: T_BORDER_STRONG })
                  .onClick((): void => {
                    this.hlEditId = '';
                    this.hlName = '';
                    this.hlPattern = '';
                    this.hlColor = '#FF5555';
                    this.hlIgnoreCase = true;
                    this.showHlDialog = true;
                  })
                  ForEach(this.highlightRules.filter((r: HighlightRule): boolean => !r.builtin),
                    (r: HighlightRule): void => {
                      this.hlRuleCard(r)
                    }, (r: HighlightRule): string => r.id + r.enabled.toString())
                  }
                .width('100%')
                .alignItems(HorizontalAlign.Start)
                }
              .width('100%')
              .alignItems(HorizontalAlign.Start)
            } else if (this.uiPrefSel === 5) {
              // 快捷键分类（原独立弹窗内容并入设置页）
              Scroll() {
                Column() {
                  ForEach(this.shortcutGroups, (g: ShortcutGroup) => {
                    Text(g.title)
                      .fontSize(FS_XS)
                      .fontColor(COL_FG_DIM)
                      .width('100%')
                      .margin({ top: g.title === '终端' ? 0 : 12, bottom: 4 })
                    ForEach(g.rows, (r: ShortcutRowData) => {
                      this.ShortcutRowItem(r.keys, r.desc)
                    }, (r: ShortcutRowData): string => g.title + '|' + r.keys)
                  }, (g: ShortcutGroup): string => g.title)
                  }
                .width('100%')
                .alignItems(HorizontalAlign.Start)
                }
              .align(Alignment.Top)
              .layoutWeight(1)
              .width('100%')
              .scrollBar(BarState.Auto)
            } else if (this.uiPrefSel === 6) {
              // 侧栏分类：快速连接 / 运行状态 / 文件系统的显示与隐藏
              Column({ space: 18 }) {
                Column() {
                  Text('快速连接')
                    .fontSize(FS_MD)
                    .fontColor(COL_FG)
                  Text('隐藏后点击标签栏最前面的图标可重新打开。')
                    .fontSize(FS_XS)
                    .fontColor(COL_FG_DIM)
                    .margin({ top: 3 })
                  }
                .width('100%')
                .alignItems(HorizontalAlign.Start)
                Row() {
                  Text('显示快速连接')
                    .fontSize(FS_SM)
                    .fontColor(T_TEXT_SECONDARY)
                    .layoutWeight(1)
                  Toggle({ type: ToggleType.Switch, isOn: !this.sidebarCollapsed })
                    .selectedColor(COL_ACCENT)
                    .onChange((isOn: boolean): void => {
                      this.sidebarCollapsed = !isOn;
                      this.saveTermPrefs();
                    })
                  }
                .width('100%')
                .alignItems(VerticalAlign.Center)

                Column() {
                  Text('运行状态')
                    .fontSize(FS_MD)
                    .fontColor(COL_FG)
                  Text('隐藏后点击设置齿轮右侧的图标可重新打开。')
                    .fontSize(FS_XS)
                    .fontColor(COL_FG_DIM)
                    .margin({ top: 3 })
                  }
                .width('100%')
                .alignItems(HorizontalAlign.Start)
                Row() {
                  Text('显示运行状态')
                    .fontSize(FS_SM)
                    .fontColor(T_TEXT_SECONDARY)
                    .layoutWeight(1)
                  Toggle({ type: ToggleType.Switch, isOn: !this.monitorCollapsed })
                    .selectedColor(COL_ACCENT)
                    .onChange((isOn: boolean): void => {
                      this.monitorCollapsed = !isOn;
                      this.saveTermPrefs();
                    })
                  }
                .width('100%')
                .alignItems(VerticalAlign.Center)

                Column() {
                  Text('文件系统')
                    .fontSize(FS_MD)
                    .fontColor(COL_FG)
                  Text('隐藏后点击命令行右下角的图标可重新打开。')
                    .fontSize(FS_XS)
                    .fontColor(COL_FG_DIM)
                    .margin({ top: 3 })
                  }
                .width('100%')
                .alignItems(HorizontalAlign.Start)
                Row() {
                  Text('显示文件系统')
                    .fontSize(FS_SM)
                    .fontColor(T_TEXT_SECONDARY)
                    .layoutWeight(1)
                  Toggle({ type: ToggleType.Switch, isOn: !this.sftpCollapsed })
                    .selectedColor(COL_ACCENT)
                    .onChange((isOn: boolean): void => {
                      this.sftpCollapsed = !isOn;
                      this.saveTermPrefs();
                    })
                  }
                .width('100%')
                .alignItems(VerticalAlign.Center)
                }
              .width('100%')
              .alignItems(HorizontalAlign.Start)
            } else if (this.uiPrefSel === 8) {
              // 下载分类：内容与文件模块传输记录一致
              Column() {
                this.transferHistoryBody()
                }
              .layoutWeight(1)
              .width('100%')
            } else if (this.uiPrefSel === 9) {
              // 关于分类：内容与关于弹窗一致
              Scroll() {
                Column() {
                  this.aboutContent()
                  }
                .width('100%')
                .alignItems(HorizontalAlign.Start)
                }
              .align(Alignment.Top)
              .layoutWeight(1)
              .width('100%')
              .scrollBar(BarState.Auto)
            } else {
              Text(this.uiPrefItems[this.uiPrefSel].label)
                .fontSize(FS_MD + 2)
                .fontColor(COL_FG)
              Text('该分类的设置项开发中，敬请期待')
                .fontSize(FS_SM)
                .fontColor(COL_FG_DIM)
                .margin({ top: 8 })
              }
            }
          .layoutWeight(1)
          .height('100%')
          .padding(20)
          .alignItems(HorizontalAlign.Start)
          }
        .layoutWeight(1)
        .width('100%')
      }
      .width(730)
      .height('86%')
      .constraintSize({ maxWidth: '94%' })
      .backgroundColor(this.panelBlur(this.dialogPanel))
      .backdropBlur(24)
      .borderRadius(RADIUS_LG)
      .border({ width: 1, color: T_BORDER_STRONG })
      .clip(true)
      // 标题栏拖拽偏移（相对居中位置）
      .translate({ x: this.prefsOffX, y: this.prefsOffY })
      // 弹窗转场：缩放 + 淡入淡出
      .transition(TransitionEffect.scale({ x: 0.94, y: 0.94 })
        .combine(TransitionEffect.OPACITY)
        .animation({ duration: 230, curve: Curve.Friction }))
    }
    .width('100%')
    .height('100%')
  }

  // 关于内容（logo + 名称/版本 + 介绍）：
  // 关于弹窗与设置页「关于」分类共用
  @Builder
  aboutContent() {
    Row() {
      // 应用 logo
      Column() {
        Image($r('app.media.layered_image'))
          .width(76)
          .height(76)
      }
      .justifyContent(FlexAlign.Center)
      Column() {
        Row() {
          Text('QuickShell')
            .fontSize(22)
            .fontWeight(FontWeight.Bold)
            .fontColor(COL_FG)
          Text('v1.0.0')
            .fontSize(FS_SM)
            .fontColor(COL_FG_DIM)
            .margin({ left: 8 })
          }
        .alignItems(VerticalAlign.Center)
        // 小红书风格介绍
        Text('📱 把 SSH 终端装进平板里！\n✨ Rust 内核轻量到飞起，连接稳如老狗\n🖥️ 多标签终端 / SFTP 文件管理 / 实时监控\n⚡ 密码秒连，摸鱼运维两不误～\n🧡 灵感来自于 FinalShell 和开源项目 meatshell，鸿蒙原味开发')
          .fontSize(FS_SM)
          .fontColor(T_TEXT_SECONDARY)
          .margin({ top: 8 })
          .lineHeight(20)
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      .margin({ left: 20 })
    }
    .alignItems(VerticalAlign.Center)
  }

  @Builder
  aboutDialog() {
    Stack({ alignContent: Alignment.Center }) {
      // 暗色遮罩（对齐原版 dim backdrop）
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor('#000000E6')
        .onClick((): void => {
          this.showAbout = false;
        })
        .transition(TransitionEffect.OPACITY.animation({ duration: 200, curve: Curve.EaseInOut }))
      Stack() {
        Column() {
          this.aboutContent()
          }
        .width(520)
        .padding(24)
        .backgroundColor(this.panelBlur(COL_PANEL))
        .backdropBlur(24)
        .borderRadius(RADIUS_LG)
        .border({ width: 1, color: T_BORDER_STRONG })
        .transition(TransitionEffect.scale({ x: 0.94, y: 0.94 })
          .combine(TransitionEffect.OPACITY)
          .animation({ duration: 230, curve: Curve.Friction }))
        // 卡片右上角关闭
        SymbolGlyph($r('sys.symbol.xmark'))
          .fontSize(14)
          .fontColor([COL_FG_DIM])
          .width(24)
          .height(24)
          .position({ x: 490, y: 6 })
          .onClick((): void => {
            this.showAbout = false;
          })
      }
    }
    .width('100%')
    .height('100%')
  }

  // ── 快捷键弹窗（对齐原版 keyboard-shortcuts dialog：键位 chip + 说明 + 分组）──
  // 仅列出鸿蒙版实际实现的快捷键（Index.onKey / encodeKey）
  private shortcutGroups: ShortcutGroup[] = [
    {
      title: '终端',
      rows: [
        { keys: 'Ctrl+F', desc: '查找终端内容' },
        { keys: 'Ctrl+V / Shift+Insert', desc: '粘贴到终端' },
        { keys: 'Ctrl+C', desc: '中断当前命令' },
        { keys: 'Shift+PageUp / PageDown', desc: '上 / 下翻页回看' },
        { keys: 'Shift+↑ / ↓', desc: '滚动回看' },
        { keys: '拖动选择', desc: '选中后复制' },
        { keys: '滚轮 / 拖动', desc: '滚动历史' },
      ],
    },
    {
      title: 'Shell 控制字符（Ctrl+字母直接发往远端）',
      rows: [
        { keys: 'Ctrl+A', desc: '移到行首' },
        { keys: 'Ctrl+E', desc: '移到行尾' },
        { keys: 'Ctrl+K', desc: '删除到行尾' },
        { keys: 'Ctrl+U', desc: '删除到行首' },
        { keys: 'Ctrl+W', desc: '删除前一个词' },
        { keys: 'Ctrl+L', desc: '清屏' },
        { keys: 'Ctrl+R', desc: '搜索历史命令' },
      ],
    },
    {
      title: '其他',
      rows: [
        { keys: 'Esc', desc: '关闭搜索栏' },
      ],
    },
  ];

  @Builder
  ShortcutRowItem(keys: string, desc: string) {
    Row() {
      Row() {
        Text(keys)
          .fontSize(FS_XS)
          .fontColor(COL_FG)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .constraintSize({ minWidth: 96, maxWidth: 190 })
      .padding({ left: 8, right: 8 })
      .height(22)
      .borderRadius(RADIUS_SM)
      .backgroundColor(T_BG_ROOT)
      .border({ width: 1, color: T_BORDER_STRONG })
      .alignItems(VerticalAlign.Center)
      .justifyContent(FlexAlign.Center)
      Text(desc)
        .fontSize(FS_SM)
        .fontColor(T_TEXT_SECONDARY)
        .layoutWeight(1)
        .margin({ left: 10 })
        .maxLines(2)
    }
    .width('100%')
    .height(30)
    .alignItems(VerticalAlign.Center)
  }

  // 右栏：运行状态监控（220px；折叠后完全隐藏，恢复入口在标签栏齿轮右侧）
  @Builder
  monitorRail() {
    if (!this.monitorCollapsed) {
      Row() {
        // 左缘拖拽手柄（与左侧快速连接栏分隔条同款交互）
        Row()
          .width(6)
          .height('100%')
          .hoverEffect(HoverEffect.None)
          .backgroundColor(this.monitorDragHover ? '#4a90e255' : Color.Transparent)
          .onHover((isHover: boolean): void => {
            this.monitorDragHover = isHover;
            if (isHover) {
              cursorControl.setCursor(pointer.PointerStyle.RESIZE_LEFT_RIGHT);
            } else {
              cursorControl.restoreDefault();
              }
          })
          .gesture(PanGesture({ direction: PanDirection.Horizontal, distance: 4 })
            .onActionStart((_e: GestureEvent): void => {
              this.monitorWidthStart = this.monitorWidth;
              cursorControl.setCursor(pointer.PointerStyle.RESIZE_LEFT_RIGHT);
            })
            .onActionUpdate((e: GestureEvent): void => {
              // 右栏向左拖 = 变宽
              this.monitorWidth = Math.min(480, Math.max(180, this.monitorWidthStart - e.offsetX));
            })
            .onActionEnd((_e: GestureEvent): void => {
              cursorControl.restoreDefault();
            })
            .onActionCancel((): void => {
              cursorControl.restoreDefault();
            }))
        Column() {
          MonitorPanel({
            tab: this.activeTab,
            onCollapse: (): void => {
              this.monitorCollapsed = true;
            },
            onSysInfo: (): void => {
              this.openSysInfo();
            },
            onAbout: (): void => {
              this.showAbout = true;
            },
          })
          }
        .layoutWeight(1)
        .height('100%')
        .padding(2)
      }
      .width(this.monitorWidth)
      .height('100%')
      // 显隐转场：向右滑出 / 从右滑入
      .transition(TransitionEffect.translate({ x: this.monitorWidth })
        .combine(TransitionEffect.OPACITY)
        .animation({ duration: 280, curve: Curve.Friction }))
    }
  }

  // 文件/目录右键菜单（对齐 meatshell：下载/查看/编辑/重命名/复制路径/删除 + 新建/刷新）
  @Builder
  MenuRow(label: string, color: ResourceColor, action: () => void) {
    Row() {
      Text(label)
        .fontSize(FS_MD)
        .fontColor(color)
        .width('100%')
        .height(34)
        .padding({ left: 12 })
        .borderRadius(RADIUS_SM)
        .onClick(() => {
          this.blankMenuOpen = false;
          action();
        })
    }
  }

  // 传输记录单行（名称/状态/大小/时间/保存位置）
  @Builder
  TransferRow(t: TransferItem) {
    Row() {
      Column() {
        Text(t.name)
          .fontSize(FS_SM)
          .fontColor(COL_FG)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
        Text((t.dir === '上传' ? '↑ ' : '↓ ') + t.status +
          (t.size > 0 ? ' · ' + this.sftpFmtSize(t.size) : '') + ' · ' + t.time +
          (t.path.length > 0 ? ' · ' + t.path : ''))
          .fontSize(FS_XS)
          .fontColor(COL_FG_DIM)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
          .margin({ top: 2 })
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
      Text(t.status === '已完成' ? '✓' : (t.status === '已取消' ? '⦸' : '✗'))
        .fontSize(14)
        .fontColor(t.status === '已完成' ? COL_GREEN : COL_RED)
        .margin({ left: 8 })
    }
    .width('100%')
    .padding({ top: 8, bottom: 8, left: 12, right: 12 })
    .border({ width: { bottom: 1 }, color: COL_BORDER })
    .alignItems(VerticalAlign.Center)
  }

  // 高亮规则卡片：名称 + 色点 | 正则 | 开关 | （自定义）删除
  @Builder
  hlRuleCard(r: HighlightRule) {
    Row() {
      Circle({ width: 8, height: 8 })
        .fill(r.color)
        .margin({ right: 8 })
      Column() {
        Row({ space: 6 }) {
          Text(r.name)
            .fontSize(FS_SM)
            .fontColor(COL_FG)
          if (r.ignoreCase) {
            Text('忽略大小写')
              .fontSize(FS_XS)
              .fontColor(COL_FG_DIM)
            }
          }
        .alignItems(VerticalAlign.Center)
        Text(r.pattern)
          .fontSize(FS_XS)
          .fontColor(COL_FG_DIM)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
          .margin({ top: 2 })
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
      .onClick((): void => {
        // 点击卡片：编辑该规则（预设也可改色/正则）
        this.hlEditId = r.id;
        this.hlName = r.name;
        this.hlPattern = r.pattern;
        this.hlColor = r.color;
        this.hlIgnoreCase = r.ignoreCase;
        this.showHlDialog = true;
      })
      Toggle({ type: ToggleType.Switch, isOn: r.enabled })
        .selectedColor(COL_ACCENT)
        .onChange((isOn: boolean): void => {
          this.highlightRules = this.highlightRules.map((x: HighlightRule): HighlightRule =>
            x.id === r.id ? { id: x.id, name: x.name, pattern: x.pattern, color: x.color,
              ignoreCase: x.ignoreCase, enabled: isOn, builtin: x.builtin } : x);
          this.saveHighlightRules();
        })
      if (!r.builtin) {
        Text('✕')
          .fontSize(13)
          .fontColor(COL_FG_DIM)
          .width(24)
          .height(28)
          .textAlign(TextAlign.Center)
          .onClick((): void => {
            this.highlightRules = this.highlightRules.filter((x: HighlightRule): boolean => x.id !== r.id);
            this.saveHighlightRules();
          })
      }
    }
    .width('100%')
    .padding({ top: 10, bottom: 10, left: 12, right: 8 })
    .borderRadius(RADIUS_SM)
    .backgroundColor('#26FFFFFF')
    .alignItems(VerticalAlign.Center)
  }

  // 高亮规则编辑弹窗（新增/编辑）
  @Builder
  hlRuleDialog() {
    Stack({ alignContent: Alignment.Center }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor('#000000E6')
        .onClick((): void => {
          this.showHlDialog = false;
        })
        .transition(TransitionEffect.OPACITY.animation({ duration: 200, curve: Curve.EaseInOut }))
      Column({ space: 12 }) {
        Row() {
          Text(this.hlEditId.length > 0 ? '编辑高亮规则' : '添加高亮规则')
            .fontSize(FS_MD)
            .fontWeight(FontWeight.Medium)
            .fontColor(COL_FG)
            .layoutWeight(1)
          SymbolGlyph($r('sys.symbol.xmark'))
            .fontSize(14)
            .fontColor([COL_FG_DIM])
            .width(24)
            .height(24)
            .onClick((): void => {
              this.showHlDialog = false;
            })
          }
        .width('100%')
        .alignItems(VerticalAlign.Center)

        Column() {
          Text('规则名称')
            .fontSize(FS_SM)
            .fontColor(T_TEXT_SECONDARY)
            .width('100%')
          TextInput({ text: this.hlName, placeholder: '例如：业务错误码' })
            .height(34)
            .borderRadius(RADIUS_SM)
            .backgroundColor('#33FFFFFF')
            .fontColor(COL_FG)
            .placeholderColor(COL_FG_DIM)
            .margin({ top: 4 })
            .onChange((v: string): void => {
              this.hlName = v;
            })
          }
        .width('100%')
        .alignItems(HorizontalAlign.Start)

        Column() {
          Text('正则表达式')
            .fontSize(FS_SM)
            .fontColor(T_TEXT_SECONDARY)
            .width('100%')
          TextInput({ text: this.hlPattern, placeholder: '例如：\\bERROR\\b' })
            .height(34)
            .borderRadius(RADIUS_SM)
            .backgroundColor('#33FFFFFF')
            .fontColor(COL_FG)
            .placeholderColor(COL_FG_DIM)
            .margin({ top: 4 })
            .onChange((v: string): void => {
              this.hlPattern = v;
            })
          }
        .width('100%')
        .alignItems(HorizontalAlign.Start)

        Row() {
          Text('高亮颜色')
            .fontSize(FS_SM)
            .fontColor(T_TEXT_SECONDARY)
            .layoutWeight(1)
          Row({ space: 6 }) {
            Row()
              .width(20)
              .height(20)
              .borderRadius(4)
              .backgroundColor(this.hlColor)
              .border({ width: 1, color: T_BORDER_STRONG })
              .onClick((): void => {
                this.showHlPicker = !this.showHlPicker;
              })
            TextInput({ text: this.hlColor })
              .width(90)
              .height(30)
              .borderRadius(RADIUS_SM)
              .backgroundColor('#33FFFFFF')
              .fontColor(COL_FG)
              .onChange((v: string): void => {
                const v2 = v.startsWith('#') ? v : '#' + v;
                if (/^#[0-9a-fA-F]{6}$/.test(v2)) {
                  this.hlColor = v2;
                  }
              })
            }
          .alignItems(VerticalAlign.Center)
          }
        .width('100%')
        .alignItems(VerticalAlign.Center)

        // 颜色选择器（点击色块展开）：预设色板 + 色相滑块 + Hex 输入
        if (this.showHlPicker) {
          Column({ space: 8 }) {
            Text('系统预设颜色')
              .fontSize(FS_XS)
              .fontColor(COL_FG_DIM)
              .width('100%')
            Grid() {
              ForEach(this.hlPresets, (c: string): void => {
                GridItem() {
                  Row()
                    .height(22)
                    .borderRadius(4)
                    .backgroundColor(c)
                    .border({ width: this.hlColor === c ? 2 : 0.5,
                      color: this.hlColor === c ? Color.White : '#4a4e59' })
                    .onClick((): void => {
                      this.hlColor = c;
                    })
                  }
              }, (c: string): string => c)
              }
            .columnsTemplate('1fr 1fr 1fr 1fr 1fr 1fr 1fr 1fr')
            .columnsGap(6)
            .rowsGap(6)
            .height(96)

            Row({ space: 8 }) {
              Text('色相')
                .fontSize(FS_XS)
                .fontColor(COL_FG_DIM)
                .width(30)
              Slider({ value: this.hlHue, min: 0, max: 360, step: 1 })
                .layoutWeight(1)
                .trackColor('#30333c')
                .selectedColor(Color.Transparent)
                .blockColor(Color.White)
                .linearGradient({
                  angle: 90,
                  colors: [['#FF0000', 0], ['#FFFF00', 0.17], ['#00FF00', 0.33], ['#00FFFF', 0.5],
                    ['#0000FF', 0.67], ['#FF00FF', 0.83], ['#FF0000', 1]]
                })
                .onChange((v: number): void => {
                  this.hlColor = this.hslToHex(v, 0.72, 0.55);
                })
              }
            .width('100%')
            .alignItems(VerticalAlign.Center)
            }
          .width('100%')
          .padding(10)
          .borderRadius(RADIUS_SM)
          .backgroundColor('#26262B')
          .border({ width: 1, color: T_BORDER_STRONG })
          }

        Row() {
          Text('忽略大小写')
            .fontSize(FS_SM)
            .fontColor(T_TEXT_SECONDARY)
            .layoutWeight(1)
          Toggle({ type: ToggleType.Switch, isOn: this.hlIgnoreCase })
            .selectedColor(COL_ACCENT)
            .onChange((isOn: boolean): void => {
              this.hlIgnoreCase = isOn;
            })
          }
        .width('100%')
        .alignItems(VerticalAlign.Center)

        Row({ space: 10 }) {
          Button('取消')
            .layoutWeight(1)
            .height(34)
            .fontSize(FS_SM)
            .backgroundColor(T_BTN_SECONDARY)
            .fontColor(COL_FG)
            .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
            .onClick((): void => {
              this.showHlDialog = false;
            })
          Button('确定')
            .layoutWeight(1)
            .height(34)
            .fontSize(FS_SM)
            .backgroundColor(COL_ACCENT)
            .fontColor(Color.White)
            .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
            .onClick((): void => {
              this.saveHlDialog();
            })
          }
        .width('100%')
        .margin({ top: 4 })
      }
      .width(400)
      .constraintSize({ maxWidth: '92%' })
      .padding(16)
      .backgroundColor(this.panelBlur(COL_PANEL))
      .backdropBlur(24)
      .borderRadius(RADIUS_LG)
      .border({ width: 1, color: T_BORDER_STRONG })
      .transition(TransitionEffect.scale({ x: 0.94, y: 0.94 })
        .combine(TransitionEffect.OPACITY)
        .animation({ duration: 230, curve: Curve.Friction }))
    }
    .width('100%')
    .height('100%')
  }

  // 确定保存高亮规则（新增或更新）
  saveHlDialog(): void {
    if (this.hlPattern.trim().length === 0) {
      promptAction.showToast({ message: '请输入正则表达式' });
      return;
    }
    try {
      // 校验正则合法性
      new RegExp(this.hlPattern, this.hlIgnoreCase ? 'i' : '');
    } catch (e) {
      promptAction.showToast({ message: '正则表达式无效' });
      return;
    }
    const name = this.hlName.trim().length > 0 ? this.hlName.trim() : this.hlPattern;
    if (this.hlEditId.length > 0) {
      this.highlightRules = this.highlightRules.map((x: HighlightRule): HighlightRule =>
        x.id === this.hlEditId ? { id: x.id, name: name, pattern: this.hlPattern,
          color: this.hlColor, ignoreCase: this.hlIgnoreCase, enabled: true, builtin: x.builtin } : x);
    } else {
      this.highlightRules = this.highlightRules.concat({ id: 'hl-' + Date.now().toString(),
        name: name, pattern: this.hlPattern, color: this.hlColor,
        ignoreCase: this.hlIgnoreCase, enabled: true, builtin: false });
    }
    this.showHlDialog = false;
    this.saveHighlightRules();
  }

  // 批量命令执行弹窗：服务器多选 + 命令 + 执行结果
  @Builder
  batchExecDialog() {
    Stack({ alignContent: Alignment.Center }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor('#000000E6')
        .onClick((): void => {
          if (!this.batchRunning) {
            this.showBatchExec = false;
            }
        })
        .transition(TransitionEffect.OPACITY.animation({ duration: 200, curve: Curve.EaseInOut }))
      Column() {
        Row() {
          Text('批量命令执行')
            .fontSize(FS_MD)
            .fontWeight(FontWeight.Medium)
            .fontColor(COL_FG)
            .layoutWeight(1)
          SymbolGlyph($r('sys.symbol.xmark'))
            .fontSize(14)
            .fontColor([COL_FG_DIM])
            .width(24)
            .height(24)
            .onClick((): void => {
              if (!this.batchRunning) {
                this.showBatchExec = false;
                }
            })
          }
        .width('100%')
        .padding({ left: 12, right: 8, top: 8, bottom: 6 })
        .border({ width: { bottom: 1 }, color: COL_BORDER })
        .alignItems(VerticalAlign.Center)

        if (!this.batchRunning) {
          // 服务器多选列表（按分组）
          Row() {
            Text('选择服务器')
              .fontSize(FS_SM)
              .fontColor(T_TEXT_SECONDARY)
              .layoutWeight(1)
            Text(this.allOnlineSelected() ? '全不选' : '全选')
              .fontSize(FS_SM)
              .fontColor(COL_ACCENT)
              .onClick((): void => {
                this.batchSelectAll(!this.allOnlineSelected());
              })
            }
          .width('100%')
          .padding({ left: 12, right: 12, top: 6 })
          .alignItems(VerticalAlign.Center)

          Scroll() {
            Column({ space: 8 }) {
              ForEach(this.sessionGroups(), (g: string): void => {
                Column({ space: 4 }) {
                  Row({ space: 6 }) {
                    Text(g)
                      .fontSize(FS_SM)
                      .fontColor(T_TEXT_SECONDARY)
                      .layoutWeight(1)
                    Text(this.groupBatchAllSelected(g) ? '取消全组' : '全组选择')
                      .fontSize(FS_XS)
                      .fontColor(COL_ACCENT)
                      .onClick((): void => {
                        this.toggleGroupBatchSel(g);
                      })
                  }
                  .width('100%')
                  .padding({ left: 4, right: 4 })
                  .alignItems(VerticalAlign.Center)

                  ForEach(this.sessionsOfGroup(g), (s: Session): void => {
                    Row({ space: 8 }) {
                      Text(this.batchSelected.includes(s.id) ? '☑' : '☐')
                        .fontSize(15)
                        .fontColor(this.batchSelected.includes(s.id) ? COL_ACCENT : COL_FG_DIM)
                      Text(s.displayName())
                        .fontSize(FS_SM)
                        .fontColor(s.online === 0 ? T_DANGER : COL_FG)
                        .maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                        .layoutWeight(1)
                      Circle({ width: 7, height: 7 })
                        .fill(s.online === 1 ? T_SUCCESS : (s.online === 0 ? T_DANGER : T_TEXT_MUTED))
                    }
                    .width('100%')
                    .height(36)
                    .padding({ left: 12, right: 12 })
                    .onClick((): void => {
                      this.toggleBatchSel(s.id);
                    })
                  }, (s: Session): string => s.id)
                }
                .width('100%')
              }, (g: string): string => g)
            }
            .width('100%')
            .padding({ left: 8, right: 8, bottom: 4 })
          }
          .width('100%')
          .height(240)
          .scrollBar(BarState.Auto)
          .align(Alignment.Top)

          TextInput({ text: this.batchCmd, placeholder: '输入命令，将对所有选中服务器执行' })
            .height(38)
            .margin({ left: 12, right: 12, top: 8 })
            .borderRadius(RADIUS_SM)
            .backgroundColor('#33FFFFFF')
            .fontColor(COL_FG)
            .placeholderColor(COL_FG_DIM)
            .onChange((v: string): void => {
              this.batchCmd = v;
            })
          Button('执 行')
            .width('calc(100% - 24px)')
            .height(36)
            .margin({ top: 10, left: 12, right: 12 })
            .fontSize(FS_MD)
            .backgroundColor(COL_ACCENT)
            .fontColor(Color.White)
            .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
            .onClick((): void => {
              this.execBatch();
            })
        } else {
          // 执行中：结果列表
          Text(`正在对 ${this.batchResults.length} 台服务器执行…`)
            .fontSize(FS_SM)
            .fontColor(T_TEXT_SECONDARY)
            .width('100%')
            .padding({ left: 12, top: 8 })
          List() {
            ForEach(this.batchResults, (r: BatchResult): void => {
              ListItem() {
                Row({ space: 8 }) {
                  if (r.state === 'connecting') {
                    LoadingProgress().width(16).height(16).color(COL_ACCENT)
                  } else if (r.state === 'ok') {
                    Text('✓').fontSize(15).fontColor(T_SUCCESS)
                  } else {
                    Text('✕').fontSize(15).fontColor(T_DANGER)
                    }
                  Text(r.name)
                    .fontSize(FS_SM)
                    .fontColor(COL_FG)
                    .layoutWeight(1)
                    .maxLines(1)
                  Text(r.state === 'ok' ? '已发送' :
                    (r.state === 'fail' ? '失败' : '连接中'))
                    .fontSize(FS_XS)
                    .fontColor(COL_FG_DIM)
                  }
                .width('100%')
                .height(36)
                .padding({ left: 12, right: 12 })
                .alignItems(VerticalAlign.Center)
                }
            }, (r: BatchResult): string => r.tabId)
            }
          .width('100%')
          .layoutWeight(1)
          .scrollBar(BarState.Auto)

          Text('命令已在各标签页执行，可切换标签查看完整输出')
            .fontSize(FS_XS)
            .fontColor(COL_FG_DIM)
            .width('100%')
            .textAlign(TextAlign.Center)
            .padding(8)
          Button('完 成')
            .width('calc(100% - 24px)')
            .height(34)
            .margin({ left: 12, right: 12, bottom: 10 })
            .fontSize(FS_SM)
            .backgroundColor(T_BTN_SECONDARY)
            .fontColor(COL_FG)
            .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
            .onClick((): void => {
              this.batchRunning = false;
              this.showBatchExec = false;
            })
          }
      }
      .width(460)
      .constraintSize({ maxWidth: '94%', maxHeight: '86%' })
      .height(this.batchRunning ? 480 : 560)
      .backgroundColor(this.panelBlur(COL_PANEL))
      .backdropBlur(24)
      .borderRadius(RADIUS_LG)
      .border({ width: 1, color: T_BORDER_STRONG })
      .clip(true)
      .transition(TransitionEffect.scale({ x: 0.94, y: 0.94 })
        .combine(TransitionEffect.OPACITY)
        .animation({ duration: 230, curve: Curve.Friction }))
    }
    .width('100%')
    .height('100%')
  }

  // 服务器监控大盘：聚合所有会话的在线状态与监控指标
  @Builder

  dashboardDialog() {
    Stack({ alignContent: Alignment.Center }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor('#000000E6')
        .onClick((): void => {
          this.showDashboard = false;
        })
        .transition(TransitionEffect.OPACITY.animation({ duration: 200, curve: Curve.EaseInOut }))
      Column() {
        Row() {
          Text('服务器监控大盘')
            .fontSize(FS_MD)
            .fontWeight(FontWeight.Medium)
            .fontColor(COL_FG)
            .layoutWeight(1)
          SymbolGlyph($r('sys.symbol.xmark'))
            .fontSize(14)
            .fontColor([COL_FG_DIM])
            .width(24)
            .height(24)
            .onClick((): void => {
              this.showDashboard = false;
            })
        }
        .width('100%')
        .padding({ left: 12, right: 8, top: 8, bottom: 6 })
        .border({ width: { bottom: 1 }, color: COL_BORDER })
        .alignItems(VerticalAlign.Center)

        Scroll() {
          Column({ space: 14 }) {
            ForEach(this.sessionGroups(), (g: string): void => {
              Column({ space: 8 }) {
                Row({ space: 6 }) {
                  SymbolGlyph($r('sys.symbol.folder'))
                    .fontSize(13)
                    .fontColor(['#e2c08d'])
                  Text(g)
                    .fontSize(FS_SM)
                    .fontColor(COL_FG)
                  Text('(' + this.sessionsOfGroup(g).length.toString() + ')')
                    .fontSize(FS_XS)
                    .fontColor(COL_FG_DIM)
                }
                .width('100%')
                .alignItems(VerticalAlign.Center)

                Grid() {
                  ForEach(this.sessionsOfGroup(g), (s: Session): void => {
                    GridItem() {
                      Column({ space: 6 }) {
                        Row({ space: 6 }) {
                          Circle({ width: 8, height: 8 })
                            .fill(s.online === 1 ? T_SUCCESS : (s.online === 0 ? T_DANGER : T_TEXT_MUTED))
                          Text(s.displayName())
                            .fontSize(FS_SM)
                            .fontColor(COL_FG)
                            .maxLines(1)
                            .textOverflow({ overflow: TextOverflow.Ellipsis })
                            .layoutWeight(1)
                        }
                        .width('100%')
                        .alignItems(VerticalAlign.Center)
                        if (this.isSessionConnected(s)) {
                          Text('CPU ' + this.sessionCpu(s) + '% · 内存 ' + this.sessionMem(s) + '%')
                            .fontSize(FS_XS)
                            .fontColor(COL_FG_DIM)
                            .maxLines(1)
                            .textOverflow({ overflow: TextOverflow.Ellipsis })
                        } else if (s.online === 0) {
                          Text('离线')
                            .fontSize(FS_XS)
                            .fontColor(T_DANGER)
                        } else {
                          Text('未连接')
                            .fontSize(FS_XS)
                            .fontColor(COL_FG_DIM)
                        }
                      }
                      .width('100%')
                      .padding(10)
                      .borderRadius(RADIUS_SM)
                      .backgroundColor('#1AFFFFFF')
                      .alignItems(HorizontalAlign.Start)
                      .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.97 })
                      .onClick((): void => {
                        if (s.online !== 0) {
                          this.showDashboard = false;
                          this.connectSession(s);
                        }
                      })
                    }
                  }, (s: Session): string => s.id + '#' + s.online.toString())
                }
                .columnsTemplate('1fr 1fr')
                .columnsGap(8)
                .rowsGap(8)
                .width('100%')
              }
              .width('100%')
            }, (g: string): string => g)
          }
          .width('100%')
          .padding({ left: 12, right: 12, top: 8, bottom: 12 })
        }
        .layoutWeight(1)
        .scrollBar(BarState.Auto)
        .align(Alignment.Top)
      }
      .width(560)
      .constraintSize({ maxWidth: '94%', maxHeight: '86%' })
      .height(560)
      .backgroundColor(this.panelBlur(COL_PANEL))
      .backdropBlur(24)
      .borderRadius(RADIUS_LG)
      .border({ width: 1, color: T_BORDER_STRONG })
      .clip(true)
      .transition(TransitionEffect.scale({ x: 0.94, y: 0.94 })
        .combine(TransitionEffect.OPACITY)
        .animation({ duration: 230, curve: Curve.Friction }))
    }
    .width('100%')
    .height('100%')
  }
  // 大盘辅助：分组显示名（default/空 → 默认）
  private groupDisplayName(g: string): string {
    return (g === '' || g === 'default') ? '默认' : g;
  }

  // 大盘辅助：按首次出现顺序的分组列表
  private sessionGroups(): string[] {
    const groups: string[] = [];
    for (const s of this.sessions) {
      const g = this.groupDisplayName(s.group);
      if (!groups.includes(g)) {
        groups.push(g);
      }
    }
    return groups;
  }

  private sessionsOfGroup(g: string): Session[] {
    return this.sessions.filter((s: Session): boolean => this.groupDisplayName(s.group) === g);
  }

  // 大盘辅助：会话是否已连接（有对应标签且 connected）
  private isSessionConnected(s: Session): boolean {
    return this.tabs.some((t: TermTab): boolean =>
      t.session !== null && t.session.id === s.id && t.connected);
  }

  private tabOfSession(s: Session): TermTab | null {
    const t = this.tabs.find((t: TermTab): boolean =>
      t.session !== null && t.session.id === s.id);
    return t ?? null;
  }

  private sessionCpu(s: Session): string {
    const tab = this.tabOfSession(s);
    return tab ? tab.cpuUsage.toFixed(1) : '0';
  }

  private sessionMem(s: Session): string {
    const tab = this.tabOfSession(s);
    return tab ? tab.memUsage.toFixed(1) : '0';
  }

  private sessionNetUp(s: Session): string {
    const tab = this.tabOfSession(s);
    return tab ? tab.netUp : '0 KB/s';
  }

  private sessionNetDown(s: Session): string {
    const tab = this.tabOfSession(s);
    return tab ? tab.netDown : '0 KB/s';
  }

  // 连接状态弹窗：连接中（Spinner 动画 + 取消）/ 连接失败（错误信息 + 确定）
  @Builder
  connectingDialog() {
    Stack({ alignContent: Alignment.Center }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor('#000000E6')
        .transition(TransitionEffect.OPACITY.animation({ duration: 200, curve: Curve.EaseInOut }))
      Column({ space: 14 }) {
        if (this.showConnecting) {
          LoadingProgress()
            .width(52)
            .height(52)
            .color(T_ACCENT)
          Text('正在连接 ' + this.connectingName)
            .fontSize(FS_MD)
            .fontColor(COL_FG)
          Text('最长等待 20 秒，超时将提示失败')
            .fontSize(FS_XS)
            .fontColor(COL_FG_DIM)
          Button('取消连接')
            .height(32)
            .fontSize(FS_SM)
            .backgroundColor(T_BTN_SECONDARY)
            .fontColor(COL_FG)
            .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
            .onClick((): void => {
              testNapi.disconnect(this.activeTab.sessionId);
              this.showConnecting = false;
              if (this.activeTab.kind === 'terminal') {
                this.activeTab.status = '已取消';
                this.status = '已取消';
                }
              this.tabs = this.tabs.slice();
            })
        } else {
          Text('✕')
            .fontSize(26)
            .fontColor(T_DANGER)
            .width(52)
            .height(52)
            .textAlign(TextAlign.Center)
            .borderRadius(26)
            .backgroundColor('#33FF5555')
          Text('连接失败')
            .fontSize(FS_MD)
            .fontWeight(FontWeight.Medium)
            .fontColor(COL_FG)
          Text(this.connectFailMsg)
            .fontSize(FS_SM)
            .fontColor(T_TEXT_SECONDARY)
            .maxLines(3)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')
            .textAlign(TextAlign.Center)
          Button('确定')
            .width(120)
            .height(34)
            .fontSize(FS_SM)
            .backgroundColor(T_BTN_SECONDARY)
            .fontColor(COL_FG)
            .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
            .onClick((): void => {
              this.showConnectFail = false;
            })
          }
      }
      .width(340)
      .constraintSize({ maxWidth: '90%' })
      .padding(20)
      .backgroundColor(this.panelBlur(COL_PANEL))
      .backdropBlur(24)
      .borderRadius(RADIUS_LG)
      .border({ width: 1, color: T_BORDER_STRONG })
      .transition(TransitionEffect.scale({ x: 0.92, y: 0.92 })
        .combine(TransitionEffect.OPACITY)
        .animation({ duration: 230, curve: Curve.Friction }))
      .alignItems(HorizontalAlign.Center)
    }
    .width('100%')
    .height('100%')
  }

  // 传输管理弹窗（对齐原版：下载/上传时自动弹出，当前任务进度 + 网速 + 记录）
  @Builder
  transferManagerDialog() {
    Stack({ alignContent: Alignment.Center }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor('#000000E6')
        .onClick((): void => {
          this.showTransferManager = false; // 仅关闭弹窗，传输继续
        })
      Column() {
        Row() {
          Text('传输管理')
            .fontSize(FS_MD)
            .fontWeight(FontWeight.Medium)
            .fontColor(COL_FG)
            .layoutWeight(1)
          SymbolGlyph($r('sys.symbol.xmark'))
            .fontSize(14)
            .fontColor([COL_FG_DIM])
            .width(24)
            .height(24)
            .onClick((): void => {
              this.showTransferManager = false;
            })
          }
        .width('100%')
        .padding({ left: 12, right: 8, top: 8, bottom: 6 })
        .border({ width: { bottom: 1 }, color: COL_BORDER })
        .alignItems(VerticalAlign.Center)
        .hoverEffect(HoverEffect.None)
        .gesture(PanGesture({ direction: PanDirection.All, distance: 3 })
          .onActionStart((_e: GestureEvent): void => {
            this.tmDragStart = [this.tmOffX, this.tmOffY];
          })
          .onActionUpdate((e: GestureEvent): void => {
            this.tmOffX = this.tmDragStart[0] + e.offsetX;
            this.tmOffY = this.tmDragStart[1] + e.offsetY;
          }))

        // 当前任务（下载 / 上传互斥进行）
        if (this.downloading) {
          Column({ space: 4 }) {
            Row({ space: 6 }) {
              Text('↓ ' + this.downloadName)
                .fontSize(FS_SM)
                .fontColor(COL_FG)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .layoutWeight(1)
              Text(this.transferSpeed.length > 0 ? this.transferSpeed : '--')
                .fontSize(FS_XS)
                .fontColor(T_ACCENT)
              Button('取消')
                .height(24)
                .fontSize(FS_XS)
                .backgroundColor(T_BTN_SECONDARY)
                .fontColor(COL_RED)
                .border({ width: 1, color: COL_BORDER })
                .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
                .onClick((): void => {
                  this.cancelDownload();
                })
              }
            .width('100%')
            .alignItems(VerticalAlign.Center)
            Progress({ value: this.downloadTotal > 0 ? this.downloadDone : 0,
              total: this.downloadTotal > 0 ? this.downloadTotal : 100,
              type: ProgressType.Linear })
              .color(COL_ACCENT)
              .backgroundColor('#30333c')
              .width('100%')
              .height(12)
            Text((this.downloadTotal > 0
              ? Math.floor(this.downloadDone * 100 / this.downloadTotal) + '% · '
              : '') + this.sftpFmtSize(this.downloadAcc) +
              (this.downloadTotal > 0 ? ' / ' + this.sftpFmtSize(this.downloadTotal) : ''))
              .fontSize(FS_XS)
              .fontColor(COL_FG_DIM)
              .width('100%')
            }
          .width('100%')
          .padding({ left: 12, right: 12, top: 10 })
          .alignItems(HorizontalAlign.Start)
        } else if (this.uploading) {
          Column({ space: 4 }) {
            Row({ space: 6 }) {
              Text('↑ ' + this.uploadName)
                .fontSize(FS_SM)
                .fontColor(COL_FG)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .layoutWeight(1)
              Text(this.transferSpeed.length > 0 ? this.transferSpeed : '--')
                .fontSize(FS_XS)
                .fontColor(T_ACCENT)
              Button('取消')
                .height(24)
                .fontSize(FS_XS)
                .backgroundColor(T_BTN_SECONDARY)
                .fontColor(COL_RED)
                .border({ width: 1, color: COL_BORDER })
                .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
                .onClick((): void => {
                  this.cancelUpload();
                })
              }
            .width('100%')
            .alignItems(VerticalAlign.Center)
            Progress({ value: this.uploadTotal > 0 ? this.uploadDone : 0,
              total: this.uploadTotal > 0 ? this.uploadTotal : 100,
              type: ProgressType.Linear })
              .color(COL_ACCENT)
              .backgroundColor('#30333c')
              .width('100%')
              .height(12)
            Text((this.uploadTotal > 0
              ? Math.floor(this.uploadDone * 100 / this.uploadTotal) + '% · '
              : '') + this.sftpFmtSize(this.uploadAcc) +
              (this.uploadTotal > 0 ? ' / ' + this.sftpFmtSize(this.uploadTotal) : ''))
              .fontSize(FS_XS)
              .fontColor(COL_FG_DIM)
              .width('100%')
            }
          .width('100%')
          .padding({ left: 12, right: 12, top: 10 })
          .alignItems(HorizontalAlign.Start)
        } else {
          Text('当前没有进行中的传输')
            .fontSize(FS_SM)
            .fontColor(COL_FG_DIM)
            .width('100%')
            .textAlign(TextAlign.Center)
            .padding({ top: 14, bottom: 8 })
          }

        // 传输记录（与文件模块 / 设置-下载一致）
        Text('传输记录')
          .fontSize(FS_SM)
          .fontColor(COL_FG_DIM)
          .width('100%')
          .padding({ left: 12, top: 10, bottom: 2 })
        List() {
          ForEach(this.transfers, (t: TransferItem): void => {
            ListItem() {
              this.TransferRow(t)
              }
          }, (t: TransferItem, i: number): string => i + ':' + t.name + ':' + t.time + ':' + t.status)
          }
        .width('100%')
        .layoutWeight(1)
        .scrollBar(BarState.Auto)
      }
      .width(420)
      .constraintSize({ maxWidth: '92%', maxHeight: '80%' })
      .height(480)
      .backgroundColor(this.panelBlur(COL_PANEL))
      .backdropBlur(24)
      .borderRadius(RADIUS_SM)
      .border({ width: 1, color: T_BORDER_STRONG })
      .clip(true)
      // 标题栏拖拽偏移（相对居中位置）
      .translate({ x: this.tmOffX, y: this.tmOffY })
      .transition(TransitionEffect.scale({ x: 0.94, y: 0.94 })
        .combine(TransitionEffect.OPACITY)
        .animation({ duration: 230, curve: Curve.Friction }))
    }
    .width('100%')
    .height('100%')
  }

  // 命令片段面板：内联添加 + 片段列表（点击发送执行、✕ 删除）
  @Builder
  snippetsDialog() {
    Stack({ alignContent: Alignment.Center }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor('#000000E6')
        .onClick((): void => {
          this.showSnippets = false;
        })
        .transition(TransitionEffect.OPACITY.animation({ duration: 200, curve: Curve.EaseInOut }))
      Column() {
        Row() {
          Text('命令片段')
            .fontSize(FS_MD)
            .fontWeight(FontWeight.Medium)
            .fontColor(COL_FG)
            .layoutWeight(1)
          SymbolGlyph($r('sys.symbol.xmark'))
            .fontSize(14)
            .fontColor([COL_FG_DIM])
            .width(24)
            .height(24)
            .onClick((): void => {
              this.showSnippets = false;
            })
          }
        .width('100%')
        .padding({ left: 12, right: 8, top: 8, bottom: 6 })
        .border({ width: { bottom: 1 }, color: COL_BORDER })
        .alignItems(VerticalAlign.Center)
        .hoverEffect(HoverEffect.None)
        .gesture(PanGesture({ direction: PanDirection.All, distance: 3 })
          .onActionStart((_e: GestureEvent): void => {
            this.tmDragStart = [this.tmOffX, this.tmOffY];
          })
          .onActionUpdate((e: GestureEvent): void => {
            this.tmOffX = this.tmDragStart[0] + e.offsetX;
            this.tmOffY = this.tmDragStart[1] + e.offsetY;
          }))

        // 内联表单：新增 / 编辑（点条目 ✎ 进入编辑）
        Column({ space: 6 }) {
          TextInput({ text: this.snippetName,
            placeholder: (this.snippetEditId.length > 0 ? '编辑中：' : '') + '名称（可选，留空取命令前缀）' })
            .height(34)
            .borderRadius(RADIUS_SM)
            .backgroundColor('#33FFFFFF')
            .fontColor(COL_FG)
            .placeholderColor(COL_FG_DIM)
            .onChange((v: string): void => {
              this.snippetName = v;
            })
          TextInput({ text: this.snippetCmd, placeholder: '命令内容，如 docker logs -f web' })
            .id('snippet_cmd_input')
            .height(34)
            .borderRadius(RADIUS_SM)
            .backgroundColor('#33FFFFFF')
            .fontColor(COL_FG)
            .placeholderColor(COL_FG_DIM)
            .onChange((v: string): void => {
              this.snippetCmd = v;
            })
            .onSubmit((): void => {
              if (this.snippetEditId.length > 0) {
                this.updateSnippetEdit();
              } else {
                this.addSnippet();
                }
            })
          Row({ space: 6 }) {
            Button(this.snippetEditId.length > 0 ? '保存修改' : '保存片段')
              .layoutWeight(1)
              .height(30)
              .fontSize(FS_SM)
              .backgroundColor(COL_ACCENT)
              .fontColor(Color.White)
              .onClick((): void => {
                if (this.snippetEditId.length > 0) {
                  this.updateSnippetEdit();
                } else {
                  this.addSnippet();
                  }
              })
            if (this.snippetEditId.length > 0) {
              Button('取消')
                .height(30)
                .fontSize(FS_SM)
                .backgroundColor(T_BTN_SECONDARY)
                .fontColor(COL_FG)
                .border({ width: 1, color: COL_BORDER })
                .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
                .onClick((): void => {
                  this.snippetEditId = '';
                  this.snippetName = '';
                  this.snippetCmd = '';
                })
              }
            // 导出/导入（图标对齐快速连接的导出/导入连接）
            Button() {
              SymbolGlyph($r('sys.symbol.upload'))
                .fontSize(14)
                .fontColor([COL_FG])
              }
            .height(30)
            .width(40)
            .backgroundColor(T_BTN_SECONDARY)
            .border({ width: 1, color: COL_BORDER })
            .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
            .onClick((): void => {
              this.exportSnippets();
            })
            Button() {
              SymbolGlyph($r('sys.symbol.square_and_arrow_down'))
                .fontSize(14)
                .fontColor([COL_FG])
              }
            .height(30)
            .width(40)
            .backgroundColor(T_BTN_SECONDARY)
            .border({ width: 1, color: COL_BORDER })
            .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
            .onClick((): void => {
              this.importSnippets();
            })
            }
          .width('100%')
          .alignItems(VerticalAlign.Center)
          }
        .width('100%')
        .padding({ left: 12, right: 12, top: 10 })

        if (this.snippets.length === 0) {
          Text('暂无片段，先在上方添加一条吧')
            .fontSize(FS_SM)
            .fontColor(COL_FG_DIM)
            .width('100%')
            .textAlign(TextAlign.Center)
            .padding(24)
        } else {
          List() {
            ForEach(this.snippets, (s: Snippet): void => {
              ListItem() {
                Row() {
                  Column() {
                    Text(s.name)
                      .fontSize(FS_SM)
                      .fontColor(COL_FG)
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                      .width('100%')
                    Text(s.command)
                      .fontSize(FS_XS)
                      .fontColor(COL_FG_DIM)
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                      .width('100%')
                      .margin({ top: 2 })
                    }
                  .layoutWeight(1)
                  .alignItems(HorizontalAlign.Start)
                  .onClick((): void => {
                    this.sendSnippet(s.command);
                  })
                  // 编辑（✎ 填充表单）+ 上下排序（▲▼）
                  Text('✎')
                    .fontSize(13)
                    .fontColor(COL_FG_DIM)
                    .width(26)
                    .height(28)
                    .textAlign(TextAlign.Center)
                    .onClick((): void => {
                      this.editSnippet(s.id);
                    })
                  Column({ space: 2 }) {
                    Text('▲')
                      .fontSize(9)
                      .fontColor(COL_FG_DIM)
                      .width(18)
                      .height(13)
                      .textAlign(TextAlign.Center)
                      .onClick((): void => {
                        this.moveSnippet(s.id, -1);
                      })
                    Text('▼')
                      .fontSize(9)
                      .fontColor(COL_FG_DIM)
                      .width(18)
                      .height(13)
                      .textAlign(TextAlign.Center)
                      .onClick((): void => {
                        this.moveSnippet(s.id, 1);
                      })
                    }
                  SymbolGlyph($r('sys.symbol.xmark'))
                    .fontSize(12)
                    .fontColor([COL_FG_DIM])
                    .width(28)
                    .height(28)
                    .onClick((): void => {
                      this.removeSnippet(s.id);
                    })
                  }
                .width('100%')
                .padding({ top: 8, bottom: 8, left: 12, right: 6 })
                .border({ width: { bottom: 1 }, color: COL_BORDER })
                .alignItems(VerticalAlign.Center)
                }
            }, (s: Snippet): string => s.id)
            }
          .width('100%')
          .layoutWeight(1)
          .scrollBar(BarState.Auto)
          }
      }
      .width(420)
      .constraintSize({ maxWidth: '92%', maxHeight: '80%' })
      .height(480)
      .backgroundColor(this.panelBlur(COL_PANEL))
      .backdropBlur(24)
      .borderRadius(RADIUS_SM)
      .border({ width: 1, color: T_BORDER_STRONG })
      .clip(true)
      .translate({ x: this.tmOffX, y: this.tmOffY })
      .transition(TransitionEffect.scale({ x: 0.94, y: 0.94 })
        .combine(TransitionEffect.OPACITY)
        .animation({ duration: 230, curve: Curve.Friction }))
    }
    .width('100%')
    .height('100%')
  }

  // 传输记录内容（标题 + 清空 + 记录列表）：文件模块传输面板与设置-下载分类共用
  @Builder
  transferHistoryBody() {
    Row() {
      Text('传输记录')
        .fontSize(FS_MD)
        .fontColor(COL_FG)
        .layoutWeight(1)
      Button('清空')
        .height(26)
        .fontSize(FS_XS)
        .backgroundColor(T_BTN_SECONDARY)
        .fontColor(COL_RED)
        .border({ width: 1, color: COL_BORDER })
        .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
        .onClick((): void => {
          this.clearTransfers();
        })
    }
    .width('100%')
    .padding({ left: 12, right: 12, top: 10, bottom: 10 })
    .border({ width: { bottom: 1 }, color: COL_BORDER })
    .alignItems(VerticalAlign.Center)
    if (this.transfers.length === 0) {
      Text('暂无传输记录')
        .fontSize(FS_SM)
        .fontColor(COL_FG_DIM)
        .width('100%')
        .textAlign(TextAlign.Center)
        .padding(30)
    } else {
      List() {
        ForEach(this.transfers, (t: TransferItem): void => {
          ListItem() {
            this.TransferRow(t)
            }
        }, (t: TransferItem, i: number): string => i + ':' + t.name + ':' + t.time + ':' + t.status)
      }
      .width('100%')
      .layoutWeight(1)
      .scrollBar(BarState.Auto)
    }
  }

  // ── 详细系统信息（对齐 meatshell 系统信息窗口：Overview/CPU/GPU 三卡）────

  // 由 KEY=VALUE 构建弹窗表格数据（缺失/空一律 "-"，对齐 meatshell sys_value）
  private buildSysInfoViews(kv: Record<string, string>): void {
    const v = (k: string): string => {
      const x = kv[k];
      return (x === undefined || x === '') ? '-' : x;
    };
    this.sysOverviewRows = [
      ['操作系统', v('OS'), '内核版本', v('KERNEL_RELEASE')],
      ['主机名称', v('HOSTNAME'), 'IP', v('IPS')],
      ['负载', v('LOAD'), '内核', v('KERNEL')],
      ['硬件架构', v('ARCH'), '连接', v('IPS')],
      ['运行', v('UPTIME'), '', ''],
    ];
    this.sysCpuCells = Object.keys(kv).length > 0
      ? [v('CPU_MODEL'), v('CPU_CORES'), '-', v('CPU_CACHE'), v('CPU_BOGO')]
      : [];
    this.sysGpuCells = (kv['GPU'] !== undefined && kv['GPU'] !== '')
      ? [kv['GPU'], '-', '-', '-']
      : [];
  }

  // 打开弹窗：优先用已缓存详情，否则触发一次性采集（对齐 meatshell 延迟 probe）
  openSysInfo(): void {
    const t = this.activeTab;
    if (t.kind !== 'terminal' || !t.connected) {
      return;
    }
    this.showSysInfo = true;
    if (Object.keys(t.sysKv).length > 0) {
      this.syncSysInfo(t);
      return;
    }
    this.sysInfoKv = {};
    this.sysOverviewRows = [];
    this.sysCpuCells = [];
    this.sysGpuCells = [];
    this.sysInfoCpu = null;
    this.sysInfoMem = null;
    this.sysInfoSwap = null;
    this.sysInfoNets = [];
    this.sysInfoFss = [];
    this.sysInfoLoading = true;
    testNapi.sysinfoQuery(t.sessionId);
  }

  // 标签缓存 → 弹窗 @State（整体重赋值触发刷新）
  private syncSysInfo(t: TermTab): void {
    this.sysInfoKv = t.sysKv;
    this.buildSysInfoViews(t.sysKv);
    this.sysInfoCpu = t.sysCpu;
    this.sysInfoMem = t.sysMem;
    this.sysInfoSwap = t.sysSwap;
    this.sysInfoNets = t.sysNets;
    this.sysInfoFss = t.sysFss;
    this.sysInfoLoading = false;
  }

  // 解析 EVT_SYSINFO 全量输出（对齐 meatshell parse_monitor_block 分节）：
  // __SYS__ 之前为轻量样本（cpu/meminfo/net/dev/df），之后为 KEY=VALUE 详情。
  private parseSysInfo(tab: TermTab, text: string): void {
    const sysIdx = text.indexOf('__SYS__');
    const topText = sysIdx >= 0 ? text.substring(0, sysIdx) : text;
    const sysText = sysIdx >= 0 ? text.substring(sysIdx + 7) : '';

    let cpu: number[] = [];
    const mem: Map<string, number> = new Map();
    const nets: SysNetRow[] = [];
    const fss: SysFsRow[] = [];
    let inDf = false;
    for (const raw of topText.split('\n')) {
      const line = raw.trim();
      if (line.length === 0) {
        continue;
      }
      if (line === '__DF__') {
        inDf = true;
        continue;
      }
      if (line.startsWith('cpu ') || line.startsWith('cpu\t')) {
        cpu = line.split(/\s+/).slice(1).map((s: string): number => parseInt(s) || 0);
        continue;
      }
      if (inDf) {
        const parts = line.split(/\s+/);
        if (parts.length >= 6 && /^\d+$/.test(parts[1])) {
          fss.push({
            name: parts[0],
            size: this.fmtSize((parseInt(parts[1]) || 0) * 1024),
            used: this.fmtSize((parseInt(parts[2]) || 0) * 1024),
            avail: this.fmtSize((parseInt(parts[3]) || 0) * 1024),
            mount: parts[parts.length - 1],
          });
          }
        continue;
      }
      const colon = line.indexOf(':');
      if (colon <= 0) {
        continue;
      }
      const key = line.substring(0, colon).trim();
      const rest = line.substring(colon + 1).trim();
      if (key.startsWith('Mem') || key.startsWith('Swap') || key === 'Buffers' || key === 'Cached') {
        mem.set(key, parseInt(rest.split(/\s+/)[0]) || 0);
      } else {
        // /proc/net/dev 数据行（header 行无冒号不会进来）
        const kv = rest.split(/\s+/).map((s: string): number => parseInt(s) || 0);
        if (kv.length >= 9) {
          nets.push({
            name: key,
            sent: this.fmtSize(kv[8]),
            recv: this.fmtSize(kv[0]),
            sentRate: '-',
            recvRate: '-',
          });
          }
      }
    }

    // CPU 占用：一次性 jiffies 快照各分项占比（对齐 meatshell cpu_usage_rows）
    if (cpu.length >= 5) {
      const total = cpu.reduce((a: number, b: number): number => a + b, 0);
      const pct = (i: number): string =>
        total > 0 ? (cpu[i] / total * 100).toFixed(1) + '%' : '-';
      tab.sysCpu = {
        user: pct(0),
        nice: pct(1),
        system: pct(2),
        idle: pct(3),
        other: 'IO ' + pct(4) + ' / 硬件中断 ' + pct(5) + ' / 软件中断 ' + pct(6) +
          ' / 实时 ' + (cpu.length > 7 ? pct(7) : '-'),
      };
    }
    const memTotal = mem.get('MemTotal') || 0;
    const memAvail = mem.get('MemAvailable') || mem.get('MemFree') || 0;
    if (memTotal > 0) {
      tab.sysMem = {
        total: this.fmtSize(memTotal * 1024),
        used: this.fmtSize((memTotal - memAvail) * 1024),
        free: this.fmtSize((mem.get('MemFree') || 0) * 1024),
        usage: Math.round((memTotal - memAvail) / memTotal * 1000) / 10 + '%',
        cache: this.fmtSize(((mem.get('Buffers') || 0) + (mem.get('Cached') || 0)) * 1024),
      };
    }
    const swapTotal = mem.get('SwapTotal') || 0;
    const swapFree = mem.get('SwapFree') || 0;
    if (swapTotal > 0) {
      tab.sysSwap = {
        total: this.fmtSize(swapTotal * 1024),
        used: this.fmtSize((swapTotal - swapFree) * 1024),
        free: this.fmtSize(swapFree * 1024),
        usage: Math.round((swapTotal - swapFree) / swapTotal * 1000) / 10 + '%',
      };
    }
    tab.sysNets = nets;
    tab.sysFss = fss;

    // KEY=VALUE 详情（同 KEY 后值覆盖前值，对齐 meatshell sys_kv HashMap）
    const kv: Record<string, string> = {};
    sysText.split('\n').forEach((line: string): void => {
      const l = line.trim();
      const eq = l.indexOf('=');
      if (eq > 0) {
        kv[l.substring(0, eq)] = l.substring(eq + 1).trim();
      }
    });
    tab.sysKv = kv;
  }

  @Builder
  sysInfoCardHead(title: string) {
    Text(title)
      .fontSize(FS_SM)
      .fontWeight(FontWeight.Bold)
      .fontColor(COL_FG)
      .width('100%')
      .padding({ left: 12, right: 12, top: 8, bottom: 8 })
      .backgroundColor(T_BG_ROOT)
      .border({ width: { bottom: 1 }, color: COL_BORDER })
  }

  // Overview 双栏单元格：灰色标签 + 白色值（长值最多两行省略）
  @Builder
  sysInfoPairCell(k: string, v: string) {
    Row() {
      Text(k)
        .fontSize(FS_XS)
        .fontColor(COL_FG_DIM)
        .width(60)
      Text(v)
        .fontSize(FS_XS)
        .fontColor(COL_FG)
        .layoutWeight(1)
        .maxLines(2)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    .alignItems(VerticalAlign.Top)
    .layoutWeight(1)
  }

  @Builder
  sysInfoOverviewRow(k1: string, v1: string, k2: string, v2: string) {
    Row() {
      this.sysInfoPairCell(k1, v1)
      this.sysInfoPairCell(k2, v2)
    }
    .width('100%')
    .padding({ left: 12, right: 12, top: 6, bottom: 6 })
    .border({ width: { bottom: 1 }, color: COL_BORDER })
    .alignItems(VerticalAlign.Center)
  }

  // 表格行：cells 值数组 + weights 列权重（首列左对齐，其余居中）
  @Builder
  sysInfoTableRow(cells: string[], weights: number[], header: boolean) {
    Row() {
      ForEach(cells, (c: string, i: number) => {
        Text(c)
          .fontSize(FS_XS)
          .fontColor(header ? COL_FG_DIM : COL_FG)
          .maxLines(2)
          .textAlign(i === 0 ? TextAlign.Start : TextAlign.Center)
          .layoutWeight(weights[i] > 0 ? weights[i] : 1)
          .padding({ right: i === 0 ? 6 : 2 })
      }, (c: string, i: number): string => i + '|' + c)
    }
    .width('100%')
    .padding({ left: 12, right: 12, top: 6, bottom: 6 })
    .backgroundColor(header ? T_BG_ROOT : Color.Transparent)
    .border({ width: { bottom: 1 }, color: COL_BORDER })
  }

  @Builder
  sysInfoOverviewCard() {
    Column() {
      this.sysInfoCardHead('Overview')
      ForEach(this.sysOverviewRows, (r: string[]) => {
        this.sysInfoOverviewRow(r[0], r[1], r[2], r[3])
      }, (r: string[]): string => 'ov|' + r[0])
    }
    .width('100%')
    .backgroundColor(Color.Transparent)
    .borderRadius(RADIUS_SM)
    .border({ width: 1, color: COL_BORDER })
    .clip(true)
  }

  @Builder
  sysInfoCpuCard() {
    Column() {
      this.sysInfoCardHead('CPU')
      this.sysInfoTableRow(['名称', '核心数', '频率', '缓存', 'BogoMips'], [4, 1, 1, 1.5, 1.5], true)
      ForEach(this.sysCpuCells.length > 0 ? [this.sysCpuCells] : [], (cells: string[]) => {
        this.sysInfoTableRow(cells, [4, 1, 1, 1.5, 1.5], false)
      }, (cells: string[]): string => 'cpu|' + cells.join('|'))
    }
    .width('100%')
    .margin({ top: 10 })
    .backgroundColor(Color.Transparent)
    .borderRadius(RADIUS_SM)
    .border({ width: 1, color: COL_BORDER })
    .clip(true)
  }

  @Builder
  sysInfoGpuCard() {
    Column() {
      this.sysInfoCardHead('GPU')
      if (this.sysGpuCells.length === 0) {
        Text('暂无数据')
          .fontSize(FS_XS)
          .fontColor(COL_FG_DIM)
          .width('100%')
          .padding(12)
      } else {
        this.sysInfoTableRow(['名称', '厂商', '驱动', '内存'], [4, 2, 2, 2], true)
        ForEach([this.sysGpuCells], (cells: string[]) => {
          this.sysInfoTableRow(cells, [4, 2, 2, 2], false)
        }, (cells: string[]): string => 'gpu|' + cells.join('|'))
      }
    }
    .width('100%')
    .margin({ top: 10 })
    .backgroundColor(Color.Transparent)
    .borderRadius(RADIUS_SM)
    .border({ width: 1, color: COL_BORDER })
    .clip(true)
  }

  @Builder
  sysInfoCpuUsageRows(c: SysCpuUsage) {
    this.sysInfoTableRow([c.user, c.system, c.nice, c.idle, c.other], [1, 1, 1, 1, 3], false)
  }

  // CPU 占用分项（一次性 jiffies 快照，对齐 meatshell CPU usage 卡）
  @Builder
  sysInfoCpuUsageCard() {
    Column() {
      this.sysInfoCardHead('CPU 占用')
      this.sysInfoTableRow(['用户', 'System', 'Nice', 'Idle', 'IO / IRQ / SoftIRQ / Steal'], [1, 1, 1, 1, 3], true)
      if (this.sysInfoCpu !== null) {
        this.sysInfoCpuUsageRows(this.sysInfoCpu as SysCpuUsage)
      }
    }
    .width('100%')
    .margin({ top: 10 })
    .backgroundColor(Color.Transparent)
    .borderRadius(RADIUS_SM)
    .border({ width: 1, color: COL_BORDER })
    .clip(true)
  }

  @Builder
  sysInfoMemRows(m: SysMemRow) {
    this.sysInfoTableRow([m.total, m.used, m.free, m.usage, m.cache], [1, 1, 1, 1, 1], false)
  }

  @Builder
  sysInfoSwapRows(s: SysSwapRow) {
    this.sysInfoTableRow([s.total, s.used, s.free, s.usage], [1, 1, 1, 1], false)
  }

  // 内存 + 交换：双列并排（对齐 meatshell 两张并排 TableCard）
  @Builder
  sysInfoMemSwapCard() {
    Row() {
      Column() {
        this.sysInfoCardHead('内存')
        this.sysInfoTableRow(['总计', '已用', '空闲', '占用', '缓存'], [1, 1, 1, 1, 1], true)
        if (this.sysInfoMem !== null) {
          this.sysInfoMemRows(this.sysInfoMem as SysMemRow)
          }
      }
      .layoutWeight(1)
      .backgroundColor(Color.Transparent)
      .borderRadius(RADIUS_SM)
      .border({ width: 1, color: COL_BORDER })
      .clip(true)
      Column() {
        this.sysInfoCardHead('交换')
        this.sysInfoTableRow(['总计', '已用', '空闲', '占用'], [1, 1, 1, 1], true)
        if (this.sysInfoSwap !== null) {
          this.sysInfoSwapRows(this.sysInfoSwap as SysSwapRow)
          }
      }
      .layoutWeight(1)
      .margin({ left: 10 })
      .backgroundColor(Color.Transparent)
      .borderRadius(RADIUS_SM)
      .border({ width: 1, color: COL_BORDER })
      .clip(true)
    }
    .width('100%')
    .alignItems(VerticalAlign.Top)
    .margin({ top: 10 })
  }

  // 网络接口：全部网卡收发累计（一次性快照无速率，速率列 '-'）
  @Builder
  sysInfoNetCard() {
    Column() {
      this.sysInfoCardHead('网络接口')
      this.sysInfoTableRow(['名称', '发送', '接收', '发送速率', '接收速率'], [1.5, 1, 1, 1, 1], true)
      ForEach(this.sysInfoNets, (n: SysNetRow) => {
        this.sysInfoTableRow([n.name, n.sent, n.recv, n.sentRate, n.recvRate], [1.5, 1, 1, 1, 1], false)
      }, (n: SysNetRow): string => 'net|' + n.name)
      if (this.sysInfoNets.length === 0 && !this.sysInfoLoading) {
        Text('暂无数据')
          .fontSize(FS_XS)
          .fontColor(COL_FG_DIM)
          .width('100%')
          .padding(12)
      }
    }
    .width('100%')
    .margin({ top: 10 })
    .backgroundColor(Color.Transparent)
    .borderRadius(RADIUS_SM)
    .border({ width: 1, color: COL_BORDER })
    .clip(true)
  }

  // 文件系统：df 全量行（设备 / 大小 / 已用 / 可用 / 挂载点）
  @Builder
  sysInfoFsCard() {
    Column() {
      this.sysInfoCardHead('文件系统')
      this.sysInfoTableRow(['名称', '大小', '已用', '可用', '挂载点'], [2, 1, 1, 1, 1.5], true)
      ForEach(this.sysInfoFss, (f: SysFsRow) => {
        this.sysInfoTableRow([f.name, f.size, f.used, f.avail, f.mount], [2, 1, 1, 1, 1.5], false)
      }, (f: SysFsRow): string => 'fs|' + f.name + '|' + f.mount)
      if (this.sysInfoFss.length === 0 && !this.sysInfoLoading) {
        Text('暂无数据')
          .fontSize(FS_XS)
          .fontColor(COL_FG_DIM)
          .width('100%')
          .padding(12)
      }
    }
    .width('100%')
    .margin({ top: 10 })
    .backgroundColor(Color.Transparent)
    .borderRadius(RADIUS_SM)
    .border({ width: 1, color: COL_BORDER })
    .clip(true)
  }

  @Builder
  sysInfoDialog() {
    Stack({ alignContent: Alignment.Center }) {
      Column()
        .width('100%')
        .height('100%')
        .onClick((): void => {
          this.showSysInfo = false;
        })
      Column() {
        Row() {
          Text('系统信息' +
            (this.activeTab.session ? ' - ' + this.activeTab.session.displayHost() : ''))
            .fontSize(FS_SM)
            .fontColor(COL_FG_DIM)
            .layoutWeight(1)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          SymbolGlyph($r('sys.symbol.xmark'))
            .fontSize(14)
            .fontColor([COL_FG_DIM])
            .width(24)
            .height(24)
            .onClick((): void => {
              this.showSysInfo = false;
            })
          }
        .width('100%')
        .padding({ left: 14, right: 10, top: 10, bottom: 8 })

        Scroll() {
          Column() {
            this.sysInfoOverviewCard()
            this.sysInfoCpuCard()
            this.sysInfoGpuCard()
            this.sysInfoCpuUsageCard()
            this.sysInfoMemSwapCard()
            this.sysInfoNetCard()
            this.sysInfoFsCard()
            if (this.sysInfoLoading) {
              Text('采集中...')
                .fontSize(FS_XS)
                .fontColor(COL_FG_DIM)
                .width('100%')
                .textAlign(TextAlign.Center)
                .padding(12)
            } else if (Object.keys(this.sysInfoKv).length === 0) {
              Text('获取失败')
                .fontSize(FS_XS)
                .fontColor(COL_FG_DIM)
                .width('100%')
                .textAlign(TextAlign.Center)
                .padding(12)
              }
            }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
          .padding(12)
          }
        .align(Alignment.Top)
        .layoutWeight(1)
        .width('100%')
        .scrollBar(BarState.Auto)
      }
      .constraintSize({ maxWidth: 720 })
      .width('88%')
      .height('82%')
      .backgroundColor(this.panelBlur(this.dialogPanel))
      .backdropBlur(24)
      .borderRadius(RADIUS_MD)
      .border({ width: 1, color: T_BORDER_STRONG })
      .clip(true)
      .transition(TransitionEffect.scale({ x: 0.94, y: 0.94 })
        .combine(TransitionEffect.OPACITY)
        .animation({ duration: 230, curve: Curve.Friction }))
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  fileCtxMenu() {
    Stack({ alignContent: Alignment.TopStart }) {
      Column()
        .width('100%')
        .height('100%')
        .onClick((): void => {
          // 防误关：右键 Press 打开菜单后，同一次操作的抬起/合成事件可能落到遮罩上
          // （ClickEvent 无按键信息无法区分），350ms 内的点击视为同一次操作直接忽略
          if (Date.now() - this.menuOpenedAt < 350) {
            return;
            }
          this.fileMenuEntry = null;
          this.blankMenuOpen = false;
        })
        .onAreaChange((_o: Area, n: Area): void => {
          // 全屏遮罩尺寸 ≈ 窗口尺寸（vp）；首次记录后按原始触发点重新钳制菜单位置
          this.menuAreaW = n.width as number;
          this.menuAreaH = n.height as number;
          this.clampMenuPos();
        })
      Column() {
        if (this.fileMenuEntry !== null) {
          if (this.fileMenuEntry?.isDir) {
          this.MenuRow('打开', T_TEXT_PRIMARY, (): void => {
            const e = this.fileMenuEntry;
            this.fileMenuEntry = null;
            if (e) {
              this.sftpEnterDir(e.name);
              }
          })
        } else {
          this.MenuRow('下载', T_TEXT_PRIMARY, (): void => {
            const e = this.fileMenuEntry;
            this.fileMenuEntry = null;
            if (e) {
              this.downloadEntry(e);
              }
          })
          this.MenuRow('查看', T_TEXT_PRIMARY, (): void => {
            const e = this.fileMenuEntry;
            this.fileMenuEntry = null;
            if (e) {
              this.sftpViewEntry(e);
              }
          })
          this.MenuRow('编辑', T_TEXT_PRIMARY, (): void => {
            const e = this.fileMenuEntry;
            this.fileMenuEntry = null;
            if (e) {
              this.sftpViewEntry(e);
              }
          })
          }
        this.MenuRow('重命名', T_TEXT_PRIMARY, (): void => {
          const e = this.fileMenuEntry;
          this.fileMenuEntry = null;
          if (e) {
            this.openTextInput('重命名', e.name, 'rename_sftp', e.name);
            }
        })
        this.MenuRow('复制路径', T_TEXT_PRIMARY, (): void => {
          const e = this.fileMenuEntry;
          this.fileMenuEntry = null;
          if (e) {
            this.sftpCopyPath(e);
            }
        })
        this.MenuRow('删除', T_DANGER, (): void => {
          const e = this.fileMenuEntry;
          this.fileMenuEntry = null;
          if (e) {
            this.sftpDelete(e);
            }
        })
        Divider().color(T_BORDER_SUBTLE).margin({ top: 3, bottom: 3 })
          }
        if (this.blankMenuOpen && this.selectedNames.length > 0) {
          this.MenuRow('删除选中 (' + this.selectedNames.length + ')', T_DANGER, (): void => {
            this.blankMenuOpen = false;
            this.deleteSelected();
          })
          Divider().color(T_BORDER_SUBTLE).margin({ top: 3, bottom: 3 })
          }
        this.MenuRow('新建文件夹', T_TEXT_PRIMARY, (): void => {
          this.fileMenuEntry = null;
          this.openTextInput('新建文件夹', '', 'new_sftp_dir', '');
        })
        this.MenuRow('新建文件', T_TEXT_PRIMARY, (): void => {
          this.fileMenuEntry = null;
          this.openTextInput('新建文件', '', 'new_sftp_file', '');
        })
        this.MenuRow('刷新', T_TEXT_PRIMARY, (): void => {
          this.fileMenuEntry = null;
          this.sftpList();
        })
      }
      .width(200)
      .padding(6)
      .backgroundColor(T_BG_PANEL)
      .borderRadius(RADIUS_SM)
      .border({ width: 1, color: T_BORDER_STRONG })
      .alignItems(HorizontalAlign.Start)
      .position({ x: this.menuX, y: this.menuY })
    }
    .width('100%')
    .height('100%')
    .backgroundColor('#000000E6')
  }

  // 终端长按菜单（对齐 meatshell 右键菜单的 粘贴/复制 项）
  @Builder
  termCtxMenu() {
    Stack({ alignContent: Alignment.TopStart }) {
      // 遮罩：点击关闭
      Column()
        .width('100%')
        .height('100%')
        .onClick((): void => {
          // 防误关：右键/长按打开菜单后，同一次操作的合成事件 350ms 内忽略
          if (Date.now() - this.menuOpenedAt < 350) {
            return;
            }
          this.showTermMenu = false;
        })
      Column() {
        Row() {
          Text('📋')
            .fontSize(FS_SM)
            .width(24)
          Text('粘贴到终端')
            .fontSize(FS_MD)
            .fontColor(T_TEXT_PRIMARY)
            .layoutWeight(1)
          }
        .width('100%')
        .height(38)
        .padding({ left: 10, right: 10 })
        .borderRadius(RADIUS_SM)
        .onClick((): void => {
          this.showTermMenu = false;
          this.pasteToTerminal();
        })
        if (this.hasActiveSelection()) {
          Row() {
            SymbolGlyph($r('sys.symbol.plus_square_on_square'))
              .fontSize(FS_SM)
              .fontColor([T_TEXT_SECONDARY])
              .width(24)
            Text('复制选区')
              .fontSize(FS_MD)
              .fontColor(T_TEXT_PRIMARY)
              .layoutWeight(1)
            }
          .width('100%')
          .height(38)
          .padding({ left: 10, right: 10 })
          .borderRadius(RADIUS_SM)
          .onClick((): void => {
            this.showTermMenu = false;
            this.copySelection();
          })
          }
        Row() {
          SymbolGlyph($r('sys.symbol.trash'))
            .fontSize(FS_SM)
            .fontColor([COL_FG_DIM])
            .width(24)
          Text('清空')
            .fontSize(FS_MD)
            .fontColor(T_TEXT_PRIMARY)
            .layoutWeight(1)
          }
        .width('100%')
        .height(38)
        .padding({ left: 10, right: 10 })
        .borderRadius(RADIUS_SM)
        .onClick((): void => {
          this.showTermMenu = false;
          this.clearTerminal();
        })
        Row() {
          Text('🔍')
            .fontSize(FS_SM)
            .width(24)
          Text('搜索')
            .fontSize(FS_MD)
            .fontColor(T_TEXT_PRIMARY)
            .layoutWeight(1)
          }
        .width('100%')
        .height(38)
        .padding({ left: 10, right: 10 })
        .borderRadius(RADIUS_SM)
        .onClick((): void => {
          this.showTermMenu = false;
          // 延迟打开：同一次点击的合成事件可能落在菜单遮罩上导致其立即关闭
          setTimeout((): void => {
            this.openSearchBar();
          }, 150);
        })
      }
      .width(220)
      .padding(6)
      .backgroundColor(T_BG_PANEL)
      .borderRadius(RADIUS_SM)
      .border({ width: 1, color: T_BORDER_STRONG })
      .position({ x: this.menuX, y: this.menuY })
    }
    .width('100%')
    .height('100%')
    .backgroundColor('#000000E6')
  }

  // 标签长按/右键上下文菜单覆盖层
  @Builder
  tabCtxMenu() {
    Stack({ alignContent: Alignment.TopStart }) {
      Column()
        .width('100%')
        .height('100%')
        .onClick((): void => {
          // 防误关：打开菜单的同一次合成点击不立即关闭
          if (Date.now() - this.menuOpenedAt < 350) {
            return;
            }
          this.ctxTabId = '';
        })
      Column() {
        Text('复制连接')
          .fontSize(FS_MD)
          .fontColor(T_TEXT_PRIMARY)
          .width('100%')
          .height(36)
          .padding({ left: 12 })
          .borderRadius(RADIUS_SM)
          .onClick((): void => {
            this.duplicateTab(this.ctxTabId);
            this.ctxTabId = '';
          })
        Divider().color(T_BORDER_SUBTLE).margin({ top: 2, bottom: 2 })
        Text('关闭')
          .fontSize(FS_MD)
          .fontColor(T_TEXT_PRIMARY)
          .width('100%')
          .height(36)
          .padding({ left: 12 })
          .borderRadius(RADIUS_SM)
          .onClick((): void => {
            const id = this.ctxTabId;
            this.ctxTabId = '';
            this.closeTab(id);
          })
        Text('关闭其他')
          .fontSize(FS_MD)
          .fontColor(T_TEXT_PRIMARY)
          .width('100%')
          .height(36)
          .padding({ left: 12 })
          .borderRadius(RADIUS_SM)
          .onClick((): void => {
            const id = this.ctxTabId;
            this.ctxTabId = '';
            this.closeOtherTabs(id);
          })
        Text('关闭右侧标签')
          .fontSize(FS_MD)
          .fontColor(T_TEXT_PRIMARY)
          .width('100%')
          .height(36)
          .padding({ left: 12 })
          .borderRadius(RADIUS_SM)
          .onClick((): void => {
            const id = this.ctxTabId;
            this.ctxTabId = '';
            this.closeRightTabs(id);
          })
        Divider().color(T_BORDER_SUBTLE).margin({ top: 2, bottom: 2 })
        Text('关闭全部')
          .fontSize(FS_MD)
          .fontColor(T_DANGER)
          .width('100%')
          .height(36)
          .padding({ left: 12 })
          .borderRadius(RADIUS_SM)
          .onClick((): void => {
            this.ctxTabId = '';
            this.closeAllTabs();
          })
      }
      .width(180)
      .padding(6)
      .backgroundColor(T_BG_PANEL)
      .borderRadius(RADIUS_SM)
      .border({ width: 1, color: T_BORDER_STRONG })
      // 跟随触发点弹出（右键=鼠标位置；长按=居中回退）
      .position({ x: this.menuX, y: this.menuY })
    }
    .width('100%')
    .height('100%')
    .backgroundColor('#00000001')
  }

  @Builder
  monitorDialog() {
    Column() {
      Column() {
        Row() {
          Text('系统监控')
            .fontSize(FS_MD + 2)
            .fontColor(COL_FG)
            .layoutWeight(1)
          SymbolGlyph($r('sys.symbol.xmark'))
            .fontSize(16)
            .fontColor([COL_FG_DIM])
            .onClick((): void => {
              this.showMonitor = false;
            })
          }
        .width('100%')
        Column() {
          MonitorPanel({
            tab: this.activeTab,
            onSysInfo: (): void => {
              this.openSysInfo();
            },
            onAbout: (): void => {
              this.showAbout = true;
            },
          })
          }
        .width('100%')
        .height(360)
      }
      .padding(16)
      .width(340)
      .backgroundColor(T_BG_PANEL)
      .borderRadius(RADIUS_LG)
      .border({ width: 1, color: T_BORDER_STRONG })
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .height('100%')
    .justifyContent(FlexAlign.Center)
    .backgroundColor('#00000088')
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
          SymbolGlyph($r('sys.symbol.xmark'))
            .fontSize(16)
            .fontColor([COL_FG_DIM])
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
          .fontSize(FS_MD)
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
      .backgroundColor(T_BG_PANEL)
      .borderRadius(RADIUS_LG)
      .border({ width: 1, color: T_BORDER_STRONG })
    }
    .width('100%')
    .height('100%')
    .justifyContent(FlexAlign.Center)
    .backgroundColor('#00000088')
  }

  build() {
    Stack() {
      // 壁纸层（全窗口底层：内置图片 / 自定义图片）。根 Stack 无 padding，
      // 壁纸天然覆盖含状态栏的全窗口；内容区自带状态栏避让
      if (this.wallpaper === 'img:ms') {
        Image($r('app.media.wallpaper_ms'))
          .width('100%')
          .height('100%')
          .objectFit(ImageFit.Cover)
      } else if (this.wallpaper === 'img:miku') {
        Image($r('app.media.wallpaper_miku'))
          .width('100%')
          .height('100%')
          .objectFit(ImageFit.Cover)
      } else if (this.wallpaper === 'img:miku_cp') {
        Image($r('app.media.wallpaper_miku_cyberpunk'))
          .width('100%')
          .height('100%')
          .objectFit(ImageFit.Cover)
      } else if (this.wallpaper === 'img:ms_cyan') {
        Image($r('app.media.wallpaper_ms_cyan'))
          .width('100%')
          .height('100%')
          .objectFit(ImageFit.Cover)
      } else if (this.wallpaper === 'img:ms_purple') {
        Image($r('app.media.wallpaper_ms_purple'))
          .width('100%')
          .height('100%')
          .objectFit(ImageFit.Cover)
      } else if (this.wallpaper === 'img:win') {
        Image($r('app.media.wallpaper_windows'))
          .width('100%')
          .height('100%')
          .objectFit(ImageFit.Cover)
      } else if (this.wallpaper === 'custom' && this.wallpaperPixelMap !== null) {
        Image(this.wallpaperPixelMap)
          .width('100%')
          .height('100%')
          .objectFit(ImageFit.Cover)
      } else if (this.wallpaper === 'custom' && this.customWallpaperPath !== '') {
        Image('file://' + this.customWallpaperPath)
          .width('100%')
          .height('100%')
          .objectFit(ImageFit.Cover)
      }
      // 全屏沉浸后内容整体避开状态栏；蒙层色 = 根色+alpha(遮罩%)，壁纸从其下透出
      // 三栏布局（对应桌面版 app.slint）：左快速连接侧栏 / 中标签+终端+SFTP / 右运行状态
      Row() {
        // ── 左：快速连接侧栏（折叠后完全隐藏，恢复入口在标签栏首位）──────────
        if (!this.sidebarCollapsed) {
          Column() {
            WelcomeView({
              sessions: $sessions,
              extraGroups: $extraGroups,
              collapsedGroups: $collapsedGroups,
              compact: true,
              onCollapse: (): void => {
                this.sidebarCollapsed = true;
              },
              onNewSession: (): void => {
                this.editingSession = null;
                this.showSessionDialog = true;
              },
              onImportSessions: (): void => {
                this.importSessions();
              },
              onExportSessions: (): void => {
                this.exportSessions();
              },
              onConnectSession: (s: Session): void => {
                this.connectSession(s);
              },
              onEditSession: (s: Session): void => {
                this.editingSession = s;
                this.showSessionDialog = true;
              },
              onDuplicateSession: (s: Session): void => {
                this.duplicateSession(s);
              },
              onRemoveSession: (s: Session): void => {
                this.removeSession(s);
              },
              onMoveSession: (s: Session, g: string): void => {
                this.moveSession(s, g);
              },
              onReorder: (id: string, dir: number): boolean => this.reorderSession(id, dir),
              onReorderEnd: (): void => {
                this.saveAll();
              },
              onToggleGroup: (g: string): void => {
                this.toggleGroup(g);
              },
              onNewGroup: (): void => {
                this.openTextInput('新建分组', '', 'new_group', '');
              },
              onEditGroup: (g: string): void => {
                this.openTextInput('重命名分组', g, 'rename_group', g);
              },
              onDeleteGroup: (g: string): void => {
                this.deleteGroup(g);
              },
            })
            }
          .width(this.sidebarWidth)
          .height('100%')
          // 显隐转场：向左滑出 / 从左滑入
          .transition(TransitionEffect.translate({ x: -this.sidebarWidth })
            .combine(TransitionEffect.OPACITY)
            .animation({ duration: 280, curve: Curve.Friction }))
          }

        // ── 左侧栏可拖动分隔条（仅展开时显示）─────────────────────────────
        if (!this.sidebarCollapsed) {
          Row()
            .width(6)
            .height('100%')
            .hoverEffect(HoverEffect.None)
            .backgroundColor(this.sidebarDragHover ? '#4a90e255' : Color.Transparent)
            .onHover((isHover: boolean): void => {
              this.sidebarDragHover = isHover;
              if (isHover) {
                cursorControl.setCursor(pointer.PointerStyle.RESIZE_LEFT_RIGHT);
              } else {
                cursorControl.restoreDefault();
                }
            })
            .gesture(PanGesture({ direction: PanDirection.Horizontal, distance: 4 })
              .onActionStart((_e: GestureEvent): void => {
                this.sidebarWidthStart = this.sidebarWidth;
                cursorControl.setCursor(pointer.PointerStyle.RESIZE_LEFT_RIGHT);
              })
              .onActionUpdate((e: GestureEvent): void => {
                this.sidebarWidth = Math.min(480, Math.max(180, this.sidebarWidthStart + e.offsetX));
              })
              .onActionEnd((_e: GestureEvent): void => {
                cursorControl.restoreDefault();
              })
              .onActionCancel((): void => {
                cursorControl.restoreDefault();
              }))
          }

        // ── 中：标签栏 + 状态行 + 主区 ─────────────────────────────────────
        Column() {
          TabBarView({
            tabs: $tabs,
            activeId: $activeTabId,
            onSelect: (id: string): void => {
              this.switchTab(id);
            },
            onClose: (id: string): void => {
              this.closeTab(id);
            },
            onSettings: (): void => {
              // 齿轮直接打开设置弹窗（下拉菜单已移除；快捷键并入设置页分类）
              this.prefsOffX = 0;
              this.prefsOffY = 0;
              this.showUIPrefs = true;
            },
            onContextMenu: (id: string, x: number, y: number): void => {
              this.menuOpenedAt = Date.now();
              this.setMenuPos(x, y - this.topAvoidVp);
              this.ctxTabId = id;
            },
            onReorder: (id: string, dir: number): boolean => this.reorderTab(id, dir),
            sidebarCollapsed: this.sidebarCollapsed,
            monitorCollapsed: this.monitorCollapsed,
            onShowSidebar: (): void => {
              this.sidebarCollapsed = false;
            },
            onShowMonitor: (): void => {
              this.monitorCollapsed = false;
            },
            onSnippets: (): void => {
              this.showSnippets = true;
            },
            onDashboard: (): void => {
              this.showDashboard = true;
            },
            onBatchExec: (): void => {
              // 打开弹窗时主动重探测一次，确保离线标红状态最新
              if (this.sessions.length > 0) {
                const list = this.sessions.map((s: Session): string => s.host + ':' + s.port).join(',');
                testNapi.probeHosts(list);
              }
              this.showBatchExec = true;
            },
          })
          if (this.isTerminalActive()) {
            this.mainArea()
          } else {
            // 空窗格：无标签时仅透出壁纸蒙层（提示文字已移除）
            Column() {
              }
            .layoutWeight(1)
            .width('100%')
            .backgroundColor(Color.Transparent) // 壁纸模式下透出蒙层
            }
          }
        .layoutWeight(1)
        .height('100%')
        .margin({ top: 2, bottom: 2, left: 2, right: 2 })
        .borderRadius(RADIUS_MD)
        .border({ width: 1, color: T_BORDER_SUBTLE })
        .clip(true)
        .backgroundColor(Color.Transparent) // SFTP 主区：壁纸模式下透出蒙层

        // ── 右：运行状态 ───────────────────────────────────────────────────
        this.monitorRail()
      }
      .width('100%')
      .height('100%')
      // 壁纸蒙层：有壁纸时为半透明根色（壁纸从其下透出），无壁纸时不透明
      .backgroundColor(this.wallpaperTint)
      .padding({ top: this.topAvoidVp })

      if (this.showSessionDialog) {
        SessionDialogView({
          editing: this.editingSession,
          groups: this.dialogGroups(),
          sessions: this.sessions,
          onSubmit: (s: Session): void => {
            this.submitSession(s);
          },
          onTest: (s: Session): Promise<string> => this.testSession(s),
          onCancel: (): void => {
            this.showSessionDialog = false;
            this.editingSession = null;
          },
        })
      }
      if (this.showTextInput) {
        TextInputDialog({
          title: this.textInputTitle,
          initial: this.textInputInitial,
          placeholder: this.textInputMode === 'new_group' ? '分组名称' : '名称',
          onOk: (v: string): void => {
            this.onTextInputOk(v);
          },
          onCancel: (): void => {
            this.showTextInput = false;
          },
        })
      }
      if (this.ctxTabId !== '') {
        this.tabCtxMenu()
      }
      if (this.showTermMenu) {
        this.termCtxMenu()
      }
      if (this.fileMenuEntry !== null || this.blankMenuOpen) {
        this.fileCtxMenu()
      }
      if (this.showMonitor) {
        this.monitorDialog()
      }
      if (this.showSftpTextEditor) {
        this.sftpTextEditorDialog()
      }
      if (this.showSysInfo) {
        this.sysInfoDialog()
      }
      if (this.showAbout) {
        this.aboutDialog()
      }
      if (this.showUIPrefs) {
        this.uiPrefsDialog()
      }
      if (this.pasteConfirmText !== '') {
        this.pasteConfirmDialog()
      }
      if (this.showTransferManager) {
        this.transferManagerDialog()
      }
      if (this.showConnecting || this.showConnectFail) {
        this.connectingDialog()
      }
      if (this.showSnippets) {
        this.snippetsDialog()
      }
      if (this.showHlDialog) {
        this.hlRuleDialog()
      }
      if (this.showDashboard) {
        this.dashboardDialog()
      }
      if (this.showBatchExec) {
        this.batchExecDialog()
      }
      if (this.showTunnelDialog) {
        this.tunnelDialog()
      }
    }
    .width('100%')
    .height('100%')
    // 有壁纸时根背景透明（壁纸层铺在 Stack 最底），蒙层色由内容 Row 提供
    .backgroundColor(this.wallpaper === 'none' ? T_BG_ROOT : Color.Transparent)
    .onAreaChange((_o: Area, n: Area): void => {
      // 常驻记录窗口 vp 尺寸：右键菜单位置钳制与手势坐标换算（首开即可用）
      this.menuAreaW = n.width as number;
      this.menuAreaH = n.height as number;
    })
  }
}
