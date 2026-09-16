// 资产大盘弹窗
//
// 从「服务器监控大盘」改造而来：原版是会话列表的另一种排法（每台一张卡片，逐台
// 看 CPU / 内存），答不出「我这一堆资产整体什么状况」。改版换成资产视角的汇总：
// 顶部 KPI + 六张分布图，回答「有多少、什么构成、有没有异常」。
//
// 数据全部由父组件预计算后传入（@Prop 只读快照），本组件不持有业务状态，只负责画。
// 唯一的视图状态是 contentW，仅服务于自适应缩放。
//
// 自适应：不依赖 GridRow 断点（项目无该用法），改为记录内容区实测宽度，按设计基准
// 1180vp 换算缩放系数，字号 / 图形 / 列数三者统一跟随。PC 拖动窗口、平板横竖屏切换
// 都会触发 onAreaChange，同一套布局即可覆盖两种设备。
import { T_TEXT_PRIMARY, T_TEXT_MUTED, T_TEXT_SECONDARY, T_BORDER_SUBTLE,
  T_SUCCESS, T_WARNING, T_DANGER, T_ACCENT, T_BG_ELEVATED,
  FONT_XS, RAD_XS, RAD_S, RAD_M, RAD_FULL,
  SP_XS, SP_S, SP_M, SP_L } from '../model/Theme';
import { AssetStatCounts, RangeOption, RANGE_OPTIONS, RANGE_ALL } from '../model/AssetStats';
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
  @Prop range: string = RANGE_ALL;
  @Link dialogOpacity: number;
  onRange: (key: string) => void = (key: string): void => {};
  onReset: () => void = (): void => {};
  onClose: () => void = (): void => {};

  // 内容区实测宽度（vp）：自适应缩放与列数的唯一依据
  @State contentW: number = DESIGN_W;
  // 重置需二次确认：统计是累计值，误触不可恢复
  @State pendingReset: boolean = false;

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
  // 命令风险：判定在 AssetStats.isRiskyCommand，这里只做减法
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

  // 标题栏右侧：当前区间 + 重置（二次点按确认，不另开弹窗）
  @Builder
  headerExtra() {
    Row({ space: SP_S }) {
      Text('区间：' + this.rangeLabel())
        .fontSize(FONT_XS)
        .fontColor(COL_FG_DIM)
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
        }
        .width('100%')
      }
      .layoutWeight(1)
      .scrollBar(BarState.Auto)
      .align(Alignment.Top)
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
}
