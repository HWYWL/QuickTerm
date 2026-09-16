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
import { T_TEXT_PRIMARY, T_TEXT_MUTED, T_TEXT_SECONDARY, T_BORDER_SUBTLE,
  T_SUCCESS, T_WARNING, T_DANGER, T_ACCENT, T_BG_ELEVATED,
  FONT_XS, RAD_XS, RAD_S, RAD_M, RAD_FULL, DIALOG_RADIUS,
  SP_XS, SP_S, SP_M, SP_L } from '../model/Theme';
import { AssetStatCounts, RangeOption, RANGE_OPTIONS, RANGE_ALL,
  HEAT_MAX_WEEKS } from '../model/AssetStats';
// 分享截图：取图（ArkUI）→ 圆角重绘（ArkGraphics2D）→ 位图交父组件编码分享
import { display } from '@kit.ArkUI';
import { image } from '@kit.ImageKit';
import { drawing, common2D, effectKit } from '@kit.ArkGraphics2D';
import { DialogShell } from './DialogShell';

const COL_FG: string = T_TEXT_PRIMARY;
const COL_FG_DIM: string = T_TEXT_MUTED;
const COL_PANEL: string = T_BG_ELEVATED;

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

// 磨砂：面板自身模糊半径（vp）。给得大是刻意的 —— 只留低频色光，不留内容轮廓
const GLASS_BLUR: number = 26;
// 磨砂颗粒：噪点边长（px）与单点透明度（0-255）。放大后被插值成雾面，
// 只加一层极淡的雾；alpha 超过 ~16 就开始显脏，别往上调
const GRAIN_SIZE: number = 96;
const GRAIN_ALPHA: number = 10;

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
  @State heatTop: number = 0;
  // 热力网格区实测高度（vp）：卡片高度定死后由它反算格子尺寸，
  // 与格子本身无关，因此不会形成「格子撑高 → 高度变大 → 格子更大」的回环
  @State heatGridH: number = 0;
  // 重置需二次确认：统计是累计值，误触不可恢复
  @State pendingReset: boolean = false;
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
  // 热力卡独占一整行（不受 chartCols 分列影响），宽度直接从内容区推：
  // 内容区宽 - 页面左右内边距 - 卡片内边距。用实测宽度而不是百分比，
  // 是因为热力格尺寸要预先算成具体数值，不能交给布局引擎。
  private fullCardW(): number {
    return Math.max(60, this.contentW - SP_L * 2 - SP_M * 2);
  }

  // 热力格可用宽度：整行宽 - 左侧星期标签列 - 右侧图例列 - 三个块之间的间距。
  // 这三块都是定宽（格子不吃 layoutWeight），漏减任何一项都会让整行溢出卡片被裁掉
  private heatAvailW(): number {
    return Math.max(40, this.fullCardW() - this.px(16) - this.px(16) - SP_S * 2);
  }

  // 纯宽度推算的展示周数：按「格宽不小于 px(11)」反推列数，再夹在
  // [6, HEAT_MAX_WEEKS]。宽屏多铺几周、窄屏少铺几周 —— 固定 12 周在 PC 上
  // 只会占掉中间一小条，两侧空着很难看
  private heatFitWeeks(): number {
    const fit = Math.floor((this.heatAvailW() + SP_XS) / (this.px(11) + SP_XS));
    return Math.max(6, Math.min(HEAT_MAX_WEEKS, fit));
  }

  // 纯宽度推算的格宽：由周数反算，7 行 × N 列正好吃满可用宽度
  private heatCellW(): number {
    const w = this.heatFitWeeks();
    return Math.max(this.px(9), Math.floor((this.heatAvailW() - SP_XS * (w - 1)) / w));
  }

  // 卡片头高估算（vp）：只在高度还没测到时兜底。图表头是「图标 + 标题 + 备注」
  // 一行，按其中最大字号 px(14) 的行盒再留一点余量
  private heatHeadH(): number {
    return this.px(14) * 2 + SP_S;
  }

  // 热力卡下限：至少要放得下一轮最小格子。再挤就交给滚动区去滚，
  // 而不是把格子继续缩小到看不见
  private heatMinH(): number {
    return this.heatHeadH() + 7 * this.px(9) + SP_XS * 6 + SP_M * 2;
  }

  // 热力卡可用高度 ＝ 滚动区视口 - 热力卡在滚动内容里的纵向偏移。
  // 偏移只由上方内容决定、与卡片自身高度无关，所以不会「卡片变高 → 空间变小」回环。
  // 尚未测得（首帧、或窗口刚变过）时返回 0，由 heatCardH 走兜底分支
  private heatSpaceH(): number {
    if (this.viewportH <= 0 || this.heatTop <= 0) {
      return 0;
    }
    return this.viewportH - this.heatTop;
  }

  // 卡片高度：测得剩余空间就吃满（底部剩多少填多少，不再按格子数撑高）；
  // 没测到时按宽度推一个自然高度兜底，保证首帧不会塌成一条线
  private heatCardH(): number {
    const minH = this.heatMinH();
    const space = this.heatSpaceH();
    if (space > 0) {
      return Math.max(minH, space);
    }
    return Math.max(minH, this.heatHeadH() + 7 * this.heatCellW() + SP_XS * 6 + SP_M * 2);
  }

  // 格子边长：高度测到之后以高度为准 —— 宽屏矮窗时高度才是瓶颈，
  // 继续按宽度铺满就会顶出弹窗；高度未测到（首帧）退回纯宽度推算
  private heatCell(): number {
    if (this.heatGridH > 0) {
      return Math.max(this.px(9), Math.floor((this.heatGridH - SP_XS * 6) / 7));
    }
    return this.heatCellW();
  }

  // 展示周数：高度受限时格子变小，按边长反算列数让横向也跟着吃满
  // （几何上保证 N*cell + (N-1)*gap <= 可用宽度，不会溢出）；
  // 高度未测到则沿用纯宽度推算的结果
  private heatWeeks(): number {
    if (this.heatGridH <= 0) {
      return this.heatFitWeeks();
    }
    const fit = Math.floor((this.heatAvailW() + SP_XS) / (this.heatCell() + SP_XS));
    return Math.max(6, Math.min(HEAT_MAX_WEEKS, fit));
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

  build() {
    DialogShell({
      title: '资产',
      // 宽度＝比例 + 封顶：平板竖屏吃到 94%，PC 宽屏停在 1320 不再拉伸；
      // 高度同理按比例，内容超高由内部 Scroll 消化。
      widthRatio: '94%',
      maxWidthCap: 1320,
      panelFixedHeight: '88%',
      panelBase: COL_PANEL,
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

        Text(this.pendingReset ? '确认重置' : '重置')
          .fontSize(FONT_XS)
          .fontColor(this.pendingReset ? T_DANGER : T_TEXT_SECONDARY)
          .padding({ left: SP_M, right: SP_M, top: 3, bottom: 3 })
          .borderRadius(RAD_XS)
          .border({ width: 1, color: this.pendingReset ? T_DANGER : T_BORDER_SUBTLE })
          .onClick((): void => {
            if (this.pendingReset) {
              this.pendingReset = false;
              this.onReset();
            } else {
              this.pendingReset = true;
            }
          })
      }
      .visibility(this.sharing ? Visibility.Hidden : Visibility.Visible)
    }
    .alignItems(VerticalAlign.Center)
    .padding({ right: SP_S })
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
          }, (it: DistItem, i: number): string => it.name + '#' + i.toString())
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
        }, (b: BarItem, i: number): string => b.name + '#' + i.toString())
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
  // 卡片高度由外部剩余空间决定（见 heatCardH），格子边长再按这个高度反算，
  // 因此宽屏上不会出现「格子被宽度撑大 → 卡片过高 → 顶出弹窗」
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
              .height(this.heatCell())
              .textAlign(TextAlign.Center)
          }, (r: number): string => 'hl' + r.toString())
        }
        .width(this.px(16))

        Column({ space: SP_XS }) {
          ForEach(HEAT_ROWS, (r: number): void => {
            Row({ space: SP_XS }) {
              ForEach(this.heatRow(r), (v: number, c: number): void => {
                Row()
                  .width(this.heatCell())
                  .height(this.heatCell())
                  .backgroundColor(this.heatColor(v))
                  .borderRadius(RAD_XS)
              }, (v: number, c: number): string => 'hc' + r.toString() + '-' + c.toString())
            }
          }, (r: number): string => 'hr' + r.toString())
        }
        // 网格区吃满卡片里「图表头」以下的全部高度，实测值用于反算格子边长。
        // 本区高度只由卡片高度决定、与格子大小无关，因此不会形成尺寸回环
        .layoutWeight(1)
        .height('100%')
        .onAreaChange((_o: Area, n: Area): void => {
          const h = n.height as number;
          if (h > 0) {
            this.heatGridH = h;
          }
        })

        // 图例：少 → 多
        Column({ space: SP_XS }) {
          Text('少')
            .fontSize(this.px(9))
            .fontColor(COL_FG_DIM)
          ForEach(HEAT_LEVELS, (lv: number): void => {
            Row()
              .width(this.px(9))
              .height(this.px(9))
              .backgroundColor(this.heatLevelColor(lv))
              .borderRadius(RAD_XS)
          }, (lv: number): string => 'hleg' + lv.toString())
          Text('多')
            .fontSize(this.px(9))
            .fontColor(COL_FG_DIM)
        }
        .alignItems(HorizontalAlign.Center)
      }
      .width('100%')
      .alignItems(VerticalAlign.Top)
      // 星期标签 + 网格 + 图例这一行吃满卡片内「图表头」以下的高度
      .layoutWeight(1)
    }
    .width('100%')
    // 高度＝滚动区底部剩下的空间（见 heatCardH）：剩多少填多少
    .height(this.heatCardH())
    .padding(SP_M)
    .borderRadius(RAD_M)
    .backgroundColor(CARD_BG)
    .alignItems(HorizontalAlign.Start)
    // 记录本卡在滚动内容里的纵向偏移：视口高度减掉它就是可用高度。
    // 该偏移只由上方内容决定、与卡片自身高度无关，所以不会来回抖动
    .onAreaChange((_o: Area, n: Area): void => {
      const top = n.position.y as number;
      if (top > 0) {
        this.heatTop = top;
      }
    })
  }

  // ── 分享：把整块面板截成一张圆角图片 ─────────────────────────────────────
  // 截图产物不能直接分享，有三处要补：
  //   1. 面板底色是 withAlpha(panelBase, dialogOpacity) 的半透明色，直接发出去
  //      会透出背后的桌面；所以先铺一层不透明面板色打底。
  //   2. 屏幕上的玻璃感来自 backdropBlur，位图里没有「背后」可模糊，于是把面板
  //      自身重度模糊后垫在底下 —— 半透明区域透出的是柔和色光而不是一块纯色板，
  //      最后再盖一层极轻的颗粒（详见 blurred / grainPixelMap）。
  //   3. 面板圆角是 clip 裁出来的透明区，若编码成 JPEG 会被填成黑角；
  //      所以按面板圆角重新裁一次，并交给父组件用 PNG 保 alpha。
  // 结果：不透明、四角真实为圆角、带磨砂质感的一张分享图。
  private async captureShareImage(): Promise<image.PixelMap | null> {
    try {
      const src = await this.getUIContext().getComponentSnapshot().get(PANEL_ID);
      const info = src.getImageInfoSync();
      const w = info.size.width;
      const h = info.size.height;
      if (w <= 0 || h <= 0) {
        return null;
      }
      // 目标位图要可写（editable）才能当绘图画布，且必须保留 alpha 通道
      const out = image.createPixelMapSync({
        size: { width: w, height: h },
        pixelFormat: image.PixelMapFormat.RGBA_8888,
        editable: true,
      });
      // 面板圆角是 vp、位图是 px，按屏幕密度换算；取不到密度就按 1:1 兜底
      let density = 1;
      try {
        density = Math.max(1, display.getDefaultDisplaySync().densityDPI / 160);
      } catch (e) {
      }
      const r = DIALOG_RADIUS * density;
      const box: common2D.Rect = { left: 0, top: 0, right: w, bottom: h };
      const canvas = new drawing.Canvas(out);
      // 裁剪之后的所有绘制都落在圆角内：铺底 → 磨砂光 → 截图 → 颗粒
      canvas.clipRoundRect(new drawing.RoundRect(box, r, r), drawing.ClipOp.INTERSECT, true);
      const rgb = this.rgbOf(COL_PANEL);
      canvas.drawColor(255, rgb[0], rgb[1], rgb[2]);
      const glow = await this.blurred(src, GLASS_BLUR * density);
      if (glow !== null) {
        canvas.drawImage(glow, 0, 0);
      }
      canvas.drawImage(src, 0, 0);
      const grain = this.grainPixelMap();
      if (grain !== null) {
        canvas.drawImageRect(grain, box);
      }
      return out;
    } catch (e) {
      return null;
    }
  }

  // 把位图整体模糊一份，充当「磨砂玻璃透出来的光」。半径小了会变成内容重影，
  // 看着像渲染故障而不是玻璃，所以只取低频色块。失败返回 null，
  // 分享图退化成「纯色底 + 颗粒」，不会因为副效果拿不到就整张失败。
  private async blurred(src: image.PixelMap, radius: number): Promise<image.PixelMap | null> {
    try {
      const filter = effectKit.createEffect(src);
      filter.blur(Math.max(1, Math.round(radius)));
      return await filter.getEffectPixelMap();
    } catch (e) {
      return null;
    }
  }

  // 磨砂颗粒：一张小尺寸随机噪点，拉伸铺满整张图。尺寸小是刻意的 ——
  // 逐像素随机在放大后被插值成柔和的雾面，正好是磨砂的手感，也省掉一份
  // w×h×4 的缓冲。色值取预乘 alpha（色值与 alpha 同值），避免被当成脏数据。
  private grainPixelMap(): image.PixelMap | null {
    try {
      const g = GRAIN_SIZE;
      const buf: ArrayBuffer = new ArrayBuffer(g * g * 4);
      const px = new Uint8Array(buf);
      for (let i = 0; i < g * g; i++) {
        const a = Math.random() < 0.5 ? GRAIN_ALPHA : 0;
        const o = i * 4;
        px[o] = a;
        px[o + 1] = a;
        px[o + 2] = a;
        px[o + 3] = a;
      }
      return image.createPixelMapSync(buf, {
        size: { width: g, height: g },
        srcPixelFormat: image.PixelMapFormat.RGBA_8888,
        pixelFormat: image.PixelMapFormat.RGBA_8888,
      });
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
