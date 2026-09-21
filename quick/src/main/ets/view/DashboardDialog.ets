// 资产大盘弹窗
//
// 从「服务器监控大盘」改造而来：原版是会话列表的另一种排法（每台一张卡片，逐台
// 看 CPU / 内存），答不出「我这一堆资产整体什么状况」。改版换成资产视角的汇总：
// 顶部 KPI + 六张分布图 + 活跃度热力图，
// 依次回答「有多少、什么构成、什么时候在用」。
//
// 数据全部由父组件预计算后传入（@Prop 只读快照），本组件不持有业务状态，只负责画。
// 视图状态只有两个：contentW 服务自适应缩放，sharing 服务「分享」截图。
//
// 自适应：不依赖 GridRow 断点（项目无该用法），改为记录内容区实测宽度，按设计基准
// 1180vp 换算缩放系数，字号 / 图形 / 列数三者统一跟随。PC 拖动窗口、平板横竖屏切换
// 都会触发 onAreaChange，同一套布局即可覆盖两种设备。
import { T_TEXT_PRIMARY, T_TEXT_MUTED, T_TEXT_SECONDARY, T_BORDER_SUBTLE, T_BORDER_STRONG,
  T_SUCCESS, T_WARNING, T_DANGER, T_ACCENT, T_BG_ELEVATED,
  FONT_XS, RAD_XS, RAD_S, RAD_M, RAD_FULL, DIALOG_RADIUS,
  SP_XS, SP_S, SP_M, SP_L } from '../model/Theme';
import { AssetStatCounts, RangeOption, RANGE_OPTIONS, RANGE_ALL,
  HEAT_MAX_WEEKS } from '../model/AssetStats';
// 分享截图：取图（ArkUI）→ 圆角重绘（ArkGraphics2D）→ 位图交父组件编码分享
import { display, promptAction } from '@kit.ArkUI';
import { image } from '@kit.ImageKit';
import { drawing, common2D } from '@kit.ArkGraphics2D';
import { DialogShell } from './DialogShell';

// 颜色别名一律以别名导入 token（export let + 实时绑定），随外观主题切换
import { T_TEXT_PRIMARY as COL_FG, T_TEXT_MUTED as COL_FG_DIM,
  T_BG_ELEVATED as COL_PANEL } from '../model/Theme';

// 卡片 / 进度槽底色
const CARD_BG: string = '#14FFFFFF';
const TRACK_BG: string = '#1AFFFFFF';

// 数据系列色（区别于 Theme 的界面语义色）
const C_BLUE: string = '#3b82f6';
const C_CYAN: string = '#39c5cf';
const C_PURPLE: string = '#a371f7';
const C_ORANGE: string = '#e3b341';

// 热力图固定的 7 行（周一到周日）。写成常量是为了让 ForEach 有稳定的数据源，
// 直接用 [0,1,...] 字面量会在每次 build 时重建数组、触发无谓的 diff
const HEAT_ROWS: number[] = [0, 1, 2, 3, 4, 5, 6];

// 热力图色阶（与 heatColor 的档位一一对应），仅用于右下角图例
const HEAT_LEVELS: number[] = [0, 1, 2, 3, 4];

// 分享截图用到的两个 id：面板交给 componentSnapshot 取图，
// 按钮 id 交给系统分享面板做锚点（平板 / PC 上没锚点面板位置会飘）
const PANEL_ID: string = 'assetDashboardPanel';
export const SHARE_BTN_ID: string = 'assetShareBtn';

// 点分享后等一拍再截图：同一帧内状态还没落到画面上，立刻截会把
// 藏起来的操作区一起截进去
const SHARE_SETTLE_MS: number = 120;

// 设计基准宽度（vp）：内容区为该宽度时缩放系数为 1
const DESIGN_W: number = 1180;
const MIN_SCALE: number = 0.72;   // 平板竖屏下限
const MAX_SCALE: number = 1.35;   // PC 宽屏上限

// 环形图一段：名称 + 数量 + 颜色
export interface DistItem {
  name: string;
  value: number;
  color: string;
}

// 横向条形一项
export interface BarItem {
  name: string;
  value: number;
  color: string;
}

// KPI 卡片
interface KpiItem {
  label: string;
  value: number;
  unit: string;
  icon: Resource;
  tone: string;
}

// 环形图一段的绘制参数（dash 与偏移预先算好，@Builder 里不再做数学）
interface RingSeg {
  color: string;
  dash: number[];
  offset: number;
}

// 协议显示名（Index 组装数据时调用）
export function protoLabel(p: string): string {
  if (p === 'ssh') {
    return 'SSH';
  }
  if (p === 'rdp') {
    return 'RDP';
  }
  if (p === 'vnc') {
    return 'VNC';
  }
  if (p === 'telnet') {
    return 'Telnet';
  }
  if (p === 'serial') {
    return '串口';
  }
  return p === '' ? '其他' : p;
}

// 协议系列色（环形图用）
export function protoColor(p: string): string {
  if (p === 'ssh') {
    return C_PURPLE;
  }
  if (p === 'rdp') {
    return C_BLUE;
  }
  if (p === 'vnc') {
    return C_CYAN;
  }
  if (p === 'telnet') {
    return C_ORANGE;
  }
  if (p === 'serial') {
    return '#e2c08d';
  }
  return T_TEXT_MUTED;
}

@Component
export struct DashboardDialog {
  // 当前区间内的登录 / 命令计数
  @Prop stats: AssetStatCounts = { login: 0, loginFail: 0, cmd: 0, risk: 0 };
  @Prop assets: number = 0;      // 资产总数
  @Prop online: number = 0;      // 在线会话数
  @Prop recordings: number = 0;  // 录像条数
  @Prop protoDist: DistItem[] = [];
  @Prop healthBars: BarItem[] = [];
  @Prop sessionState: DistItem[] = [];
  // 活跃度热力图：行主序扁平数组，长度 = 7 * HEAT_MAX_WEEKS
  @Prop heat: number[] = [];
  // 壁纸主色（Index 传 wallpaperBaseColor()）：分享图玻璃背后的背景色，
  // 让分享图的玻璃色调与屏上弹窗（透出壁纸）一致
  @Prop wallpaperBase: string = COL_PANEL;
  @Prop range: string = RANGE_ALL;
  @Link dialogOpacity: number;
  onRange: (key: string) => void = (key: string): void => {};
  onReset: () => void = (): void => {};
  onClose: () => void = (): void => {};
  // 分享：截图与圆角重绘留在本组件（面板是自己的，圆角半径也只有这里知道），
  // 编码 / 落盘 / 调起分享面板交给父组件
  onShare: (pm: image.PixelMap) => void = (pm: image.PixelMap): void => {};

  // 内容区实测宽度（vp）：自适应缩放与列数的唯一依据
  @State contentW: number = DESIGN_W;
  // 滚动区视口实测高度（vp）、热力卡相对滚动内容顶部的偏移（vp）。
  // 两者之差就是热力卡能用的高度 —— 它不再按格子数撑开，
  // 而是把底部剩下的空间吃满，避免宽屏上格子被宽度撑得过高、顶出弹窗。
  @State viewportH: number = 0;
  // 热力卡左上角的窗口坐标（vp，来自卡片 onAreaChange 的 globalPosition）。
  // 用它与面板真实底边相减，得到卡片真正能用的纵向空间（见 heatSpaceH）
  @State heatCardY: number = 0;
  // 热力网格区实测宽度（vp）：网格区吃 layoutWeight(1)，宽度只由
  // 「卡片内宽 - 星期标签列 - 图例列 - 两段间距」这个布局结果决定，与格子大小无关，
  // 所以这个实测值是可信的（见 heatAvailW）。
  // 高度反过来不实测：网格高度会被格子自身撑开，一实测就成「格子撑高 → 实测变大
  // → 格子更大」的回环，7 行于是溢出卡片、底边被滚动区裁掉（真机现象）。
  // 纵向改由剩余空间直接推算（见 heatRowsSpace / heatRowH / heatCardH）
  @State heatGridW: number = 0;
  // 热力卡布局稳定后才画格子：纵向可用空间依赖卡片自身位置的实测，
  // 首帧到稳定之间会回流，直接画会出现「扁 → 方 → 扁」的跳变（见 scheduleHeatSettle）
  @State heatReady: boolean = false;
  private heatSettleTimer: number = -1;
  // 生成分享图期间置 true：挡重复点击，并把标题栏操作区排除在截图外
  @State sharing: boolean = false;

  // ── 自适应 ───────────────────────────────────────────────────────────────
  // 名字不能叫 scale：CustomComponent 自带 scale() 通用属性，重名会导致类型冲突
  private uiScale(): number {
    const s = this.contentW / DESIGN_W;
    return Math.max(MIN_SCALE, Math.min(MAX_SCALE, s));
  }

  // 按缩放系数换算尺寸：字号 / 图形 / 间距共用一套，避免局部不跟手
  private px(v: number): number {
    return Math.round(v * this.uiScale() * 10) / 10;
  }

  // KPI 列数：宽屏 6 列（与参考图一致），平板竖屏降到 3 / 2 列
  private kpiCols(): number {
    if (this.contentW >= 1000) {
      return 6;
    }
    if (this.contentW >= 680) {
      return 3;
    }
    return 2;
  }

  private chartCols(): number {
    if (this.contentW >= 1000) {
      return 3;
    }
    if (this.contentW >= 660) {
      return 2;
    }
    return 1;
  }

  private colsTemplate(n: number): string {
    const arr: string[] = [];
    for (let i = 0; i < n; i++) {
      arr.push('1fr');
    }
    return arr.join(' ');
  }

  private chartH(): number {
    return this.px(178);
  }

  private ringD(): number {
    return this.px(100);
  }

  private ringW(): number {
    return this.px(13);
  }

  // 半透明叠加色：'#RRGGBB' → '#AARRGGBB'
  private tint(color: string, alpha: string): string {
    return '#' + alpha + color.substring(1);
  }

  // ── 热力图几何 ──────────────────────────────────────────────────────────
  // 热力卡独占一整行（不受 chartCols 分列影响）。热力格尺寸要预先算成具体
  // 数值、不能交给布局引擎，所以宽度取「内容区宽 - 页面左右内边距 - 卡片内边距」，
  // 仅作首帧兜底 —— 常态用网格区实测宽度（见 heatAvailW）
  private fullCardW(): number {
    return Math.max(60, this.contentW - SP_L * 2 - SP_M * 2);
  }

  // 热力格可用宽度：优先取网格区实测宽度 —— 那是布局引擎扣掉星期标签列、
  // 图例列与两段间距后真正留给格子的宽度，按它铺格子一定落回卡片内。
  // 首帧还没测到时才退回估算：估算要假设左右两列恰好等于 px(16)，而图例列
  // 实际由「少 / 多」文字撑开、宽度随字体度量浮动，估出来的值偏大 → 整行顶出卡片
  private heatAvailW(): number {
    if (this.heatGridW > 0) {
      return this.heatGridW;
    }
    return Math.max(40, this.fullCardW() - this.px(16) - this.px(16) - SP_S * 2);
  }

  // 展示周数：按「列宽不小于 px(11)」反推能铺下几周，再夹在 [6, HEAT_MAX_WEEKS]。
  // 宽屏多铺几周、窄屏少铺几周 —— 固定 12 周在 PC 上只占中间一小条，两侧空着很难看。
  // 只跟宽度有关：窗口高度怎么变都不动列数，格子横向尺寸因此是稳定的
  private heatWeeks(): number {
    const fit = Math.floor((this.heatAvailW() + SP_XS) / (this.px(11) + SP_XS));
    return Math.max(6, Math.min(HEAT_MAX_WEEKS, fit));
  }

  // 列宽：把可用宽度均分给 heatWeeks 列。不取整 —— 取整会让每列漏掉不足 1vp，
  // 30 列累计成一条肉眼可见的右侧空缝
  private heatColW(): number {
    const n = this.heatWeeks();
    return Math.max(this.px(6), (this.heatAvailW() - SP_XS * (n - 1)) / n);
  }

  // 卡片头高估算（vp）：图表头是「图标 + 标题 + 备注」一行，按其中最大字号
  // px(14) 的行盒再留一点余量。刻意估大：估大只是卡片底部多留一丝空，
  // 估小会让 7 行溢出去、被滚动区裁掉
  private heatHeadH(): number {
    return this.px(14) * 2 + SP_S;
  }

  // 布局稳定检测：卡片位置 / 高度每次变化都重置一拍（120ms）定时器，
  // 连续 120ms 不再变化才认为稳定，此时才把网格整体显示出来
  private scheduleHeatSettle(): void {
    if (this.heatSettleTimer >= 0) {
      clearTimeout(this.heatSettleTimer);
    }
    this.heatSettleTimer = setTimeout((): void => {
      this.heatSettleTimer = -1;
      this.heatReady = true;
    }, 120);
  }

  // 面板底边的窗口坐标（vp）。getRectangleById 返回的是 px，必须换算。
  // 取不到（首帧等）返回 0，由调用方走兜底
  private panelBottomY(): number {
    try {
      const r = this.getUIContext().getComponentUtils().getRectangleById(PANEL_ID);
      return this.getUIContext().px2vp(r.windowOffset.y + r.size.height);
    } catch (e) {
      return 0;
    }
  }

  // 热力卡可用高度 ＝ 面板真实底边 - 卡片真实顶边（都是屏幕坐标，含拖动偏移）。
  // 之所以不用「滚动区高度 - 卡片内容偏移」：面板高度是 constraintSize 撑出来的、
  // 不是 definite 高度，body 的 height('100%') 会向上解析到整窗高度，
  // 滚动区的高度上报因此偏大约 150vp（真机实测 893.5 / 实际 742.5），
  // 照它算卡片必然超出面板、底部被裁。这里改成直接量这段真实距离。
  // 量不到时返回 0，由 heatCardH 改走自然高度分支（内容交给滚动区去滚）
  private heatSpaceH(): number {
    if (this.heatCardY <= 0) {
      return 0;
    }
    const bottom = this.panelBottomY();
    if (bottom <= 0) {
      return 0;
    }
    // 底部留一条 SP_M 呼吸位：卡片底边不贴死面板圆角
    return Math.max(0, bottom - this.heatCardY - SP_M);
  }

  // 7 行能分到的高度：卡片可占高度扣掉上下内边距、图表头、6 条行间距。
  // 卡片高度由本函数反推、不是格子撑出来的，所以这里不会出现尺寸回环
  private heatRowsSpace(): number {
    const space = this.heatSpaceH();
    if (space <= 0) {
      return 0;
    }
    return space - this.heatHeadH() - SP_M * 2 - SP_XS * 6;
  }

  // 行高：纵向富余多少就吃多少，但不超过列宽 —— 格子允许扁，不允许瘦长。
  // 首帧还没测到剩余高度时按 px(14) 兜底（约等于设计尺寸下的一格），
  // 测到后立刻换成按剩余空间算的值
  private heatRowH(): number {
    const colW = this.heatColW();
    const avail = this.heatRowsSpace();
    if (avail <= 0) {
      return Math.min(colW, this.px(14));
    }
    return Math.max(this.px(6), Math.min(Math.floor(avail / 7), colW));
  }

  // 卡片高度 ＝ 网格自然高度（图表头 + 7 行 + 6 条间距 + 内边距）；
  // 剩余空间不够时才截到剩余空间 —— 行高本来就按剩余空间算过，截完 7 行仍装得下，
  // 所以怎么截都不会把最后一行挤出卡片。
  // 唯一例外：剩余空间连「7 行最小行高」都放不下，那就不再压缩（压下去必被裁），
  // 保持自然高度、交给滚动区去滚
  private heatCardH(): number {
    const space = this.heatSpaceH();
    const natural = this.heatHeadH() + 7 * this.heatRowH() + SP_XS * 6 + SP_M * 2;
    if (space <= 0 || this.heatRowsSpace() < 7 * this.px(6)) {
      return natural;
    }
    return Math.min(space, natural);
  }

  // ForEach 键值：ArkUI 只对「键值变化」的数据项重建组件，键值没变的项会复用旧组件、
  // 不重跑 itemGenerator。所以凡决定外观的量（色阶、列宽、行高）都必须进键值，
  // 否则拖动窗口改尺寸、或数据变了色阶跟着变，格子都不会刷新
  private heatCellKey(r: number, c: number, v: number): string {
    return 'hc' + r.toString() + '-' + c.toString() + '-' + this.heatColor(v)
      + '-' + this.heatColW().toFixed(1) + 'x' + this.heatRowH().toFixed(1);
  }

  private heatGroupKey(kind: string, r: number): string {
    return kind + r.toString() + '-' + this.heatColW().toFixed(1) + 'x'
      + this.heatRowH().toFixed(1);
  }

  // 取窗口内第 row 行、第 col 列（col 0 = 最旧一周）。data 恒为 HEAT_MAX_WEEKS 列，
  // 展示窗口只取尾部若干列，因此要按全年 stride 换算列号
  private heatAt(row: number, col: number): number {
    return this.heat[row * HEAT_MAX_WEEKS + (HEAT_MAX_WEEKS - this.heatWeeks() + col)] ?? 0;
  }

  private heatRow(row: number): number[] {
    const out: number[] = [];
    const w = this.heatWeeks();
    for (let c = 0; c < w; c++) {
      out.push(this.heatAt(row, c));
    }
    return out;
  }

  private heatMaxValue(): number {
    let m = 0;
    for (const v of this.heat) {
      if (v > m) {
        m = v;
      }
    }
    return m;
  }

  // 色阶：0 档为轨道底色，1~4 档是强调色由浅到深。图例与格子共用本函数，
  // 避免两处各写一套 alpha 之后对不上
  private heatLevelColor(lv: number): string {
    if (lv <= 0) {
      return TRACK_BG;
    }
    return this.tint(C_BLUE, ['40', '73', 'B3', 'FF'][Math.min(4, lv) - 1]);
  }

  // 当日格子配色：按命令数占峰值比例分四档
  private heatColor(v: number): string {
    if (v < 0) {
      return '#00000000';   // 未来：不画（本周内今天之后）
    }
    const mx = this.heatMaxValue();
    if (v <= 0 || mx <= 0) {
      return TRACK_BG;
    }
    return this.heatLevelColor(Math.ceil((v / mx) * 4));
  }

  // 只有周一/三/五/日标字：七行全标会挤成一片噪点，隔行标注够定位了
  private heatRowLabel(r: number): string {
    if (r === 0) {
      return '一';
    }
    if (r === 2) {
      return '三';
    }
    if (r === 4) {
      return '五';
    }
    return r === 6 ? '日' : '';
  }

  // ── KPI ──────────────────────────────────────────────────────────────────
  private kpiItems(): KpiItem[] {
    return [
      { label: '资产总数', value: this.assets, unit: '台', icon: $r('sys.symbol.pc'), tone: C_BLUE },
      { label: '在线会话', value: this.online, unit: '个', icon: $r('sys.symbol.square_grid_2x2'), tone: C_CYAN },
      { label: '录像记录', value: this.recordings, unit: '条', icon: $r('sys.symbol.record_circle'), tone: C_PURPLE },
      { label: '命令统计', value: this.stats.cmd, unit: '条', icon: $r('sys.symbol.keyboard'), tone: C_ORANGE },
      { label: '登录成功', value: this.stats.login, unit: '次', icon: $r('sys.symbol.arrow_right_to_line'), tone: T_SUCCESS },
      { label: '登录失败', value: this.stats.loginFail, unit: '次', icon: $r('sys.symbol.exclamationmark_circle'), tone: T_DANGER },
    ];
  }

  // ── 图表数据 ─────────────────────────────────────────────────────────────
  // 命令风险：判定在 AssetStats.riskyRuleIndex，这里只做减法
  private riskBars(): BarItem[] {
    const total = this.stats.cmd;
    const risk = Math.min(this.stats.risk, total);
    return [
      { name: '正常', value: total - risk, color: T_SUCCESS },
      { name: '高风险', value: risk, color: T_DANGER },
    ];
  }

  private loginDist(): DistItem[] {
    return [
      { name: '成功', value: this.stats.login, color: T_SUCCESS },
      { name: '失败', value: this.stats.loginFail, color: T_DANGER },
    ];
  }

  // 核心数据规模：四类存量横向对比
  private scaleBars(): BarItem[] {
    return [
      { name: '命令', value: this.stats.cmd, color: C_ORANGE },
      { name: '录像', value: this.recordings, color: C_PURPLE },
      { name: '在线会话', value: this.online, color: C_CYAN },
      { name: '资产', value: this.assets, color: C_BLUE },
    ];
  }

  private sum(items: DistItem[]): number {
    let n = 0;
    for (const it of items) {
      n += it.value;
    }
    return n;
  }

  private maxBar(items: BarItem[]): number {
    let n = 0;
    for (const it of items) {
      if (it.value > n) {
        n = it.value;
      }
    }
    return n;
  }

  // 条形宽度百分比：以本组最大值为满格；全 0 时退化为 0，避免除零
  private barPct(v: number, items: BarItem[]): string {
    const m = this.maxBar(items);
    if (m <= 0) {
      return '0%';
    }
    return ((v / m) * 100).toFixed(1) + '%';
  }

  // 环形分段：把占比换算成 dash 长度与起点偏移。空白段多给 0.5，
  // 避免浮点误差在段接缝处露出一条细缝。
  private ringSegs(items: DistItem[]): RingSeg[] {
    const c = Math.PI * this.ringD();
    const total = this.sum(items);
    const out: RingSeg[] = [];
    let acc = 0;
    for (const it of items) {
      const len = total > 0 ? (it.value / total) * c : 0;
      out.push({ color: it.color, dash: [len, c - len + 0.5], offset: -acc });
      acc += len;
    }
    return out;
  }

  // 环心文字：占比最大的那一段
  private ringCenter(items: DistItem[]): string {
    const total = this.sum(items);
    if (total <= 0) {
      return '暂无数据';
    }
    let top: DistItem = items[0];
    for (const it of items) {
      if (it.value > top.value) {
        top = it;
      }
    }
    return top.name + '\n' + top.value.toString() + ' (' + ((top.value / total) * 100).toFixed(1) + '%)';
  }

  private rangeLabel(): string {
    for (const o of RANGE_OPTIONS) {
      if (o.key === this.range) {
        return o.label;
      }
    }
    return '全部';
  }

  private tabsTotal(): number {
    return this.sum(this.sessionState);
  }

  aboutToDisappear(): void {
    if (this.heatSettleTimer >= 0) {
      clearTimeout(this.heatSettleTimer);
      this.heatSettleTimer = -1;
    }
  }

  build() {
    DialogShell({
      title: '资产',
      // 宽度＝比例 + 封顶：平板竖屏吃到 94%，PC 宽屏停在 1320 不再拉伸；
      // 高度同理按比例，内容超高由内部 Scroll 消化。
      widthRatio: '94%',
      maxWidthCap: 1320,
      panelFixedHeight: '88%',
      panelBase: COL_PANEL,
      // 截图期间面板底色透明：玻璃的透明度由分享图按设置值自己合成
      panelGlassHidden: this.sharing,
      panelDraggable: true,
      // 面板 id 供「分享」按 id 截图
      panelId: PANEL_ID,
      // 生成分享图期间连关闭按钮一起藏掉：分享图里不该出现 X 和操作按钮
      showClose: !this.sharing,
      dialogOpacity: this.dialogOpacity,
      onClose: (): void => {
        this.onClose();
      },
      headerExtra: (): void => {
        this.headerExtra();
      },
      content: (): void => {
        this.body();
      },
    })
  }

  // 标题栏右侧：当前区间 + 分享 + 重置（二次点按确认，不另开弹窗）
  @Builder
  headerExtra() {
    Row({ space: SP_S }) {
      Text('区间：' + this.rangeLabel())
        .fontSize(FONT_XS)
        .fontColor(COL_FG_DIM)

      // 两个操作按钮一起隐藏（Visibility 保留占位，截图期间不引起标题栏跳动）
      Row({ space: SP_S }) {
        Text('分享')
          .fontSize(FONT_XS)
          .fontColor(T_TEXT_SECONDARY)
          .padding({ left: SP_M, right: SP_M, top: 3, bottom: 3 })
          .borderRadius(RAD_XS)
          .border({ width: 1, color: T_BORDER_SUBTLE })
          .id(SHARE_BTN_ID)
          .onClick((): void => {
            this.doShare();
          })

        Text('重置')
          .fontSize(FONT_XS)
          .fontColor(T_TEXT_SECONDARY)
          .padding({ left: SP_M, right: SP_M, top: 3, bottom: 3 })
          .borderRadius(RAD_XS)
          .border({ width: 1, color: T_BORDER_SUBTLE })
          .onClick((): void => {
            this.confirmReset();
          })
      }
      .visibility(this.sharing ? Visibility.Hidden : Visibility.Visible)
    }
    .alignItems(VerticalAlign.Center)
    .padding({ right: SP_S })
  }

  // 重置统计：破坏性操作（清空全部历史，不可恢复），弹系统确认框做二次确认，
  // 防止误触。与 ProcActionDialog / SFTP 编辑器关闭确认同一套 showDialog 写法
  private confirmReset(): void {
    this.getUIContext().getPromptAction().showDialog({
      title: '重置统计数据',
      message: '将清空全部历史统计（含活跃度热力图），本次运行的计数会保留，操作不可恢复。确认重置？',
      buttons: [
        { text: '取消', color: T_TEXT_SECONDARY },
        { text: '确认重置', color: T_DANGER },
      ],
    }).then((res: promptAction.ShowDialogSuccessResponse): void => {
      if (res.index === 1) {
        this.onReset();
      }
    }).catch((_e: Object): void => {});
  }

  @Builder
  body() {
    Column({ space: SP_M }) {
      this.rangeBar()
      Scroll() {
        Column({ space: SP_M }) {
          // ── KPI 行 ──
          Grid() {
            ForEach(this.kpiItems(), (k: KpiItem): void => {
              GridItem() {
                this.kpiCard(k);
              }
            }, (k: KpiItem): string => k.label)
          }
          .columnsTemplate(this.colsTemplate(this.kpiCols()))
          .columnsGap(SP_M)
          .rowsGap(SP_M)
          .width('100%')

          // ── 图表区 ──
          Grid() {
            GridItem() {
              this.donutCard($r('sys.symbol.square_grid_2x2'), '资产协议分布',
                '共 ' + this.assets.toString() + ' 台', this.protoDist, C_BLUE);
            }
            GridItem() {
              this.barCard($r('sys.symbol.eye'), '资产健康状态',
                '最近一次连接', this.healthBars, T_SUCCESS);
            }
            GridItem() {
              this.donutCard($r('sys.symbol.pc'), '会话状态分布',
                '共 ' + this.tabsTotal().toString() + ' 个', this.sessionState, C_CYAN);
            }
            GridItem() {
              this.barCard($r('sys.symbol.exclamationmark_circle'), '命令风险分布',
                '共 ' + this.stats.cmd.toString() + ' 条', this.riskBars(), T_WARNING);
            }
            GridItem() {
              this.donutCard($r('sys.symbol.arrow_right_to_line'), '用户登录结果',
                '共 ' + (this.stats.login + this.stats.loginFail).toString() + ' 次',
                this.loginDist(), T_SUCCESS);
            }
            GridItem() {
              this.barCard($r('sys.symbol.square_grid_2x2'), '核心数据规模',
                '业务存量', this.scaleBars(), C_PURPLE);
            }
          }
          .columnsTemplate(this.colsTemplate(this.chartCols()))
          .columnsGap(SP_M)
          .rowsGap(SP_M)
          .width('100%')

          // ── 时间维度：活跃度（独占一整行，收尾）──
          // 放最后：前面几张回答"有什么、什么构成"，这里回答"什么时候在用"。
          // 高度不写死：由 heatCardH 吃满滚动区底部剩下的空间
          this.heatCard()
        }
        .width('100%')
      }
      .layoutWeight(1)
      .scrollBar(BarState.Auto)
      .align(Alignment.Top)
      // 视口实测高度：热力卡据此知道自己最多能长多高
      .onAreaChange((_o: Area, n: Area): void => {
        const h = n.height as number;
        if (h > 0) {
          this.viewportH = h;
        }
      })
    }
    .width('100%')
    .height('100%')
    .padding({ left: SP_L, right: SP_L, top: SP_M, bottom: SP_M })
    .onAreaChange((_o: Area, n: Area): void => {
      // 内容区实际宽度＝面板宽度；首帧为设计基准值，回调后立即校正
      const w = n.width as number;
      if (w > 0) {
        this.contentW = w;
      }
    })
  }
  // ── 区间筛选器 ───────────────────────────────────────────────────────────
  @Builder
  rangeBar() {
    Flex({ wrap: FlexWrap.Wrap }) {
      ForEach(RANGE_OPTIONS, (o: RangeOption): void => {
        Text(o.label)
          .fontSize(this.px(12))
          .fontColor(this.range === o.key ? '#FFFFFF' : COL_FG_DIM)
          .backgroundColor(this.range === o.key ? T_ACCENT : TRACK_BG)
          .padding({ left: SP_M, right: SP_M, top: this.px(4), bottom: this.px(4) })
          .borderRadius(RAD_FULL)
          .margin({ right: SP_S, bottom: SP_XS })
          .onClick((): void => {
            if (this.range !== o.key) {
              this.onRange(o.key);
            }
          })
      }, (o: RangeOption): string => o.key)
    }
    .width('100%')
  }

  // ── KPI 卡片 ─────────────────────────────────────────────────────────────
  @Builder
  kpiCard(k: KpiItem) {
    Row({ space: SP_M }) {
      Column() {
        SymbolGlyph(k.icon)
          .fontSize(this.px(17))
          .fontColor([k.tone])
      }
      .width(this.px(34))
      .height(this.px(34))
      .backgroundColor(this.tint(k.tone, '24'))
      .borderRadius(RAD_S)
      .justifyContent(FlexAlign.Center)
      .alignItems(HorizontalAlign.Center)

      Column({ space: 2 }) {
        Text(k.label)
          .fontSize(this.px(12))
          .fontColor(COL_FG_DIM)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Row({ space: 3 }) {
          Text(k.value.toString())
            .fontSize(this.px(22))
            .fontColor(COL_FG)
            .fontWeight(FontWeight.Medium)
          Text(k.unit)
            .fontSize(this.px(12))
            .fontColor(COL_FG_DIM)
            .margin({ bottom: this.px(3) })
        }
        .alignItems(VerticalAlign.Bottom)
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .height(this.px(64))
    .padding(SP_M)
    .borderRadius(RAD_M)
    .backgroundColor(CARD_BG)
    .alignItems(VerticalAlign.Center)
  }

  // ── 图表卡片头部：图标 + 标题 + 右侧备注 ─────────────────────────────────
  @Builder
  chartHead(icon: Resource, title: string, note: string, tone: string) {
    Row({ space: SP_S }) {
      SymbolGlyph(icon)
        .fontSize(this.px(14))
        .fontColor([tone])
      Text(title)
        .fontSize(this.px(13))
        .fontColor(COL_FG)
      Text(note)
        .fontSize(this.px(11))
        .fontColor(COL_FG_DIM)
        .layoutWeight(1)
        .textAlign(TextAlign.End)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    .width('100%')
    .alignItems(VerticalAlign.Center)
    .padding({ bottom: SP_S })
  }

  // ── 环形图卡片 ───────────────────────────────────────────────────────────
  // 分段用 Circle 的 strokeDashArray 实现（无第三方图表库）：每段一个圆，
  // 只显示属于自己的那截虚线，再按累计占比旋转起点。rotate(-90) 让起点落到 12 点。
  @Builder
  donutCard(icon: Resource, title: string, note: string, items: DistItem[], tone: string) {
    Column() {
      this.chartHead(icon, title, note, tone)
      Row({ space: SP_M }) {
        Stack({ alignContent: Alignment.Center }) {
          ForEach(this.ringSegs(items), (sg: RingSeg, i: number): void => {
            Circle({ width: this.ringD(), height: this.ringD() })
              .fill(Color.Transparent)
              .stroke(sg.color)
              .strokeWidth(this.ringW())
              .strokeDashArray(sg.dash)
              .strokeDashOffset(sg.offset)
              .rotate({ angle: -90 })
          }, (sg: RingSeg, i: number): string => sg.color + '#' + i.toString())
          Text(this.ringCenter(items))
            .fontSize(this.px(11))
            .fontColor(COL_FG)
            .textAlign(TextAlign.Center)
            .maxLines(3)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width(this.ringD() - this.ringW() * 2 - this.px(6))
        }
        // 外层留出 stroke 向路径外溢出的半个线宽，否则相邻卡片会压到环上
        .width(this.ringD() + this.ringW())
        .height(this.ringD() + this.ringW())

        Column({ space: SP_S }) {
          ForEach(items, (it: DistItem): void => {
            Row({ space: SP_XS }) {
              Circle({ width: this.px(7), height: this.px(7) })
                .fill(it.color)
              Text(it.name)
                .fontSize(this.px(11))
                .fontColor(COL_FG_DIM)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
              Text(it.value.toString())
                .fontSize(this.px(11))
                .fontColor(COL_FG)
            }
            .alignItems(VerticalAlign.Center)
          }, (it: DistItem): string => it.name)
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)
      }
      .width('100%')
      .layoutWeight(1)
      .alignItems(VerticalAlign.Center)
    }
    .width('100%')
    .height(this.chartH())
    .padding(SP_M)
    .borderRadius(RAD_M)
    .backgroundColor(CARD_BG)
    .alignItems(HorizontalAlign.Start)
  }

  // ── 横向条形卡片 ─────────────────────────────────────────────────────────
  // 条宽以本组最大值为满格（不是固定 100% 刻度）：命令数动辄上千、资产只有几台，
  // 固定刻度会让小量项完全看不见，相对刻度才能看出"谁多谁少"。
  @Builder
  barCard(icon: Resource, title: string, note: string, items: BarItem[], tone: string) {
    Column() {
      this.chartHead(icon, title, note, tone)
      Column({ space: SP_M }) {
        // 空区间很常见（比如一个高风险命令都没跑过），给一行提示而不是留一张空卡
        if (items.length === 0) {
          Text('区间内暂无数据')
            .fontSize(this.px(11))
            .fontColor(COL_FG_DIM)
            .width('100%')
            .textAlign(TextAlign.Center)
        }
        ForEach(items, (b: BarItem): void => {
          Row({ space: SP_S }) {
            Text(b.name)
              .fontSize(this.px(11))
              .fontColor(COL_FG_DIM)
              .width(this.px(54))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
            Stack({ alignContent: Alignment.Start }) {
              Row()
                .width('100%')
                .height(this.px(10))
                .backgroundColor(TRACK_BG)
                .borderRadius(RAD_FULL)
              Row()
                .width(this.barPct(b.value, items))
                .height(this.px(10))
                .backgroundColor(b.color)
                .borderRadius(RAD_FULL)
            }
            .layoutWeight(1)
            .height(this.px(10))
            Text(b.value.toString())
              .fontSize(this.px(11))
              .fontColor(COL_FG)
              .width(this.px(40))
              .textAlign(TextAlign.End)
              .maxLines(1)
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)
        }, (b: BarItem): string => b.name)
      }
      .width('100%')
      .layoutWeight(1)
      .justifyContent(FlexAlign.Center)
    }
    .width('100%')
    .height(this.chartH())
    .padding(SP_M)
    .borderRadius(RAD_M)
    .backgroundColor(CARD_BG)
    .alignItems(HorizontalAlign.Start)
  }

  // ── 活跃度热力图（独占一行）──────────────────────────────────────────────
  // 行=周一到周日，列=周（左旧右新）。列数按可用宽度自适应，
  // 所以卡片右上角要写清「近 N 周」，否则不同设备看到的窗口不一样。
  // 横向：列宽＝可用宽度均分给 N 列，两侧顶到边（宽度只来自布局实测，稳定）；
  // 纵向：行高＝剩余空间 / 7，卡片高度再由行高反推（见 heatRowH / heatCardH）。
  // 两者都不反过来依赖对方的实测值，所以既不会回环，也不会把格子挤出卡片
  @Builder
  heatCard() {
    Column() {
      this.chartHead($r('sys.symbol.square_grid_2x2'), '活跃度',
        '近 ' + this.heatWeeks().toString() + ' 周 · 按日命令数', C_CYAN)
      Row({ space: SP_S }) {
        // 左侧星期标签。行高与热力格严格一致，否则标签会和格子错位
        Column({ space: SP_XS }) {
          ForEach(HEAT_ROWS, (r: number): void => {
            Text(this.heatRowLabel(r))
              .fontSize(this.px(9))
              .fontColor(COL_FG_DIM)
              .height(this.heatRowH())
              .textAlign(TextAlign.Center)
          }, (r: number): string => this.heatGroupKey('hl', r))
        }
        .width(this.px(16))

        Column({ space: SP_XS }) {
          ForEach(HEAT_ROWS, (r: number): void => {
            Row({ space: SP_XS }) {
              ForEach(this.heatRow(r), (v: number, c: number): void => {
                Row()
                  .width(this.heatColW())
                  .height(this.heatRowH())
                  .backgroundColor(this.heatColor(v))
                  .borderRadius(RAD_XS)
                  // 描边：无命令的空格子（TRACK_BG = 10% 白）与浅色主题下的格子，
                  // 原本与卡片底几乎同色，整片网格看不出格子的边界，这里把每格框出来。
                  // 未来日不描：heatColor 对未来（v < 0）返回全透明表示「不画」，
                  // 描了会在本周右侧留一排空框，与「不画」的意图相悖。
                  // 也不必把它加进 heatCellKey：v < 0 与 v 正常取值在 heatColor 上
                  // 已经可区分（透明 vs 轨道色），键值不会误复用。
                  // border 画在格子尺寸之内（ArkUI 是 border-box），不会挤宽这一行。
                  .border(v >= 0
                    ? { width: 1, color: T_BORDER_STRONG }
                    : { width: 0, color: '#00000000' })
              }, (v: number, c: number): string => this.heatCellKey(r, c, v))
            }
          }, (r: number): string => this.heatGroupKey('hr', r))
        }
        // 网格区吃满卡片里「图表头」以下的宽度（layoutWeight 占位，与格子大小无关），
        // 实测宽度用于均分列宽。高度不取实测：那会被格子自身撑大，形成
        // 「格子撑高 → 实测变大 → 格子更大」的回环，7 行于是溢出卡片被裁
        .layoutWeight(1)
        .onAreaChange((_o: Area, n: Area): void => {
          const w = n.width as number;
          if (w > 0) {
            this.heatGridW = w;
          }
        })

        // 图例：少 → 多。它同样是 7 格（2 个文字 + 5 个色块），行高与间距都跟着
        // heatRowH 走，这样矮窗口里图例与网格同高，不会被挤出卡片外
        Column({ space: SP_XS }) {
          Text('少')
            .fontSize(this.px(9))
            .fontColor(COL_FG_DIM)
            .height(this.heatRowH())
          ForEach(HEAT_LEVELS, (lv: number): void => {
            Row()
              .width(this.px(9))
              .height(this.heatRowH())
              .backgroundColor(this.heatLevelColor(lv))
              .borderRadius(RAD_XS)
              // 与网格里的格子同一条描边：否则图例第 0 档（轨道色）在浅色主题下
              // 依然是隐形的，而网格那边却框着，两边对不上
              .border({ width: 1, color: T_BORDER_STRONG })
          }, (lv: number): string => this.heatGroupKey('hleg', lv))
          Text('多')
            .fontSize(this.px(9))
            .fontColor(COL_FG_DIM)
            .height(this.heatRowH())
        }
        .alignItems(HorizontalAlign.Center)
      }
      .width('100%')
      .alignItems(VerticalAlign.Top)
      // 星期标签 + 网格 + 图例这一行吃满卡片内「图表头」以下的高度
      .layoutWeight(1)
      // 布局稳定前先不显示（见 heatReady）：格子尺寸在首帧到稳定之间会跳，
      // 直接画会出现「扁 → 方 → 扁」的观感；稳定一拍后整体出现
      .opacity(this.heatReady ? 1 : 0)
    }
    .width('100%')
    // 高度＝网格自然高度，剩余空间不够时截到剩余空间（见 heatCardH）
    .height(this.heatCardH())
    .padding(SP_M)
    .borderRadius(RAD_M)
    .backgroundColor(CARD_BG)
    .alignItems(HorizontalAlign.Start)
    // 记录本卡在滚动内容里的纵向偏移：视口高度减掉它就是可用高度。
    // 该偏移只由上方内容决定、与卡片自身高度无关，所以不会来回抖动
    .onAreaChange((_o: Area, n: Area): void => {
      const gy = n.globalPosition.y as number;
      if (gy > 0) {
        this.heatCardY = gy;
      }
      if (!this.heatReady) {
        this.scheduleHeatSettle();
      }
    })
  }

  // ── 分享：把面板截成一张分享图 ───────────────────────────────────────────
  // componentSnapshot 按 id 抓到的是「整窗合成」（含状态栏 / 侧栏 / 蒙层背景），
  // 所以拿到快照后要按面板的真实像素边界（getRectangleById）把面板裁出来。
  // 裁出来就是屏幕上看到的样子：面板的半透明与 backdropBlur 都已合成在快照里，
  // 不需要再补磨砂 —— 之前额外叠的整幅模糊与噪点层（放大 30 倍铺满全图）
  // 正是分享图发糊的原因，已去掉。
  // 圆角外不再留透明像素：先铺一层不透明深色底，任何查看器（微信 / 相册）
  // 都不会垫成白角；快照里面板圆角以外的桌面像素落在裁剪之外，不会带进来。
  private async captureShareImage(): Promise<image.PixelMap | null> {
    try {
      const src = await this.getUIContext().getComponentSnapshot().get(PANEL_ID);
      const info = src.getImageInfoSync();
      const sw = info.size.width;
      const sh = info.size.height;
      if (sw <= 0 || sh <= 0) {
        return null;
      }
      // 面板的真实像素边界（窗口坐标）。与快照同坐标系（都是窗口 px）；
      // 对不上时退回整幅，至少不失败
      let px = 0;
      let py = 0;
      let pw = sw;
      let ph = sh;
      try {
        const r = this.getUIContext().getComponentUtils().getRectangleById(PANEL_ID);
        px = Math.round(r.windowOffset.x);
        py = Math.round(r.windowOffset.y);
        pw = Math.round(r.size.width);
        ph = Math.round(r.size.height);
        if (px < 0 || py < 0 || pw <= 0 || ph <= 0 || px + pw > sw || py + ph > sh) {
          px = 0;
          py = 0;
          pw = sw;
          ph = sh;
        }
      } catch (e) {
      }
      // 目标位图要可写（editable）才能当绘图画布
      const out = image.createPixelMapSync({
        size: { width: pw, height: ph },
        pixelFormat: image.PixelMapFormat.RGBA_8888,
        editable: true,
      });
      // 面板圆角是 vp、位图是 px，按屏幕密度换算；取不到密度就按 1:1 兜底
      let density = 1;
      try {
        density = Math.max(1, display.getDefaultDisplaySync().densityDPI / 160);
      } catch (e) {
      }
      const rad = DIALOG_RADIUS * density;
      const canvas = new drawing.Canvas(out);
      // 玻璃背后的背景：壁纸主色（与屏上弹窗透出的壁纸色调一致）；
      // 取不到壁纸色时退回面板色。不透明：圆角外不会垫出白角
      const baseHex = this.wallpaperBase.length >= 7 ? this.wallpaperBase : COL_PANEL;
      const rgb = this.rgbOf(baseHex);
      canvas.drawColor(255, rgb[0], rgb[1], rgb[2]);
      const box: common2D.Rect = { left: 0, top: 0, right: pw, bottom: ph };
      canvas.clipRoundRect(new drawing.RoundRect(box, rad, rad), drawing.ClipOp.INTERSECT, true);
      // 玻璃层：面板色按「设置-弹窗透明度」的 alpha 铺在底色上，与屏上弹窗一致
      // （快照单独渲染节点时半透明底色会变成不透明，所以玻璃必须自己画）
      const glass = this.rgbOf(COL_PANEL);
      canvas.drawColor(Math.round(this.dialogOpacity * 2.55), glass[0], glass[1], glass[2]);
      if (pw === sw && ph === sh) {
        // 快照本身就是面板：1:1 画
        canvas.drawImage(src, 0, 0);
      } else {
        // 快照是整窗合成：按面板边界把面板区域裁出来
        const sbox: common2D.Rect = { left: px, top: py, right: px + pw, bottom: py + ph };
        canvas.drawImageRect(src, sbox, box);
      }
      return out;
    } catch (e) {
      return null;
    }
  }

  // '#RRGGBB' / '#AARRGGBB' → [r, g, b]，drawColor 要的是分开的 0-255 分量
  private rgbOf(hex: string): number[] {
    const s = hex.charAt(0) === '#' ? hex.substring(1) : hex;
    const body = s.length > 6 ? s.substring(s.length - 6) : s;
    return [
      Number.parseInt(body.substring(0, 2), 16),
      Number.parseInt(body.substring(2, 4), 16),
      Number.parseInt(body.substring(4, 6), 16),
    ];
  }

  // 点分享：先收起标题栏操作区再截，分享图里不该出现「分享 / 重置 / 关闭」。
  // 等一拍是必须的 —— 同一帧内截图拿到的仍是改动前的画面。
  private doShare(): void {
    if (this.sharing) {
      return;
    }
    this.sharing = true;
    setTimeout((): void => {
      this.captureShareImage().then((pm: image.PixelMap | null): void => {
        this.sharing = false;
        if (pm === null) {
          this.getUIContext().getPromptAction().showToast({ message: '生成分享图失败' });
          return;
        }
        this.onShare(pm);
      });
    }, SHARE_SETTLE_MS);
  }
}
