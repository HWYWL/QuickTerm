// 远端性能监视悬浮面板（RDP / VNC 共用，移植自原版 RemoteDeskHarmonyOS 的 RdpDiagnosticsHud）。
// 贴在远端画面上的一小块可拖动指标卡：收起时显示画面状态 / 当前帧率 / 帧排队等待 / 画面距上次更新，
// 点击标题展开后追加丢帧、心跳、三个阶段耗时、尺寸与加速通道等指标。
// 每个指标都带一行通俗说明，避免直接抛 P95、swap、generation 这类术语；
// 展开内容放在可滚动区域内，窄屏也能看全。
// 面板只占自身矩形，不做全屏拦截，避免吞掉远端鼠标 / 触摸输入。

import { T_ACCENT, T_DANGER, T_BORDER_STRONG } from '../model/Theme';

// 与 libquick.d.ts 的 RdpRenderStats 字段一一对应（结构兼容，可直接赋值）。
export interface RdpRenderStats {
  paintCount: number;
  renderedPaintCount: number;
  lastRemoteUpdateAgeMs: number;
  eventLoopAgeMs: number;
  eventLoopBlockMaxUs: number;
  networkCheckFailures: number;
  inputPostFailures: number;
  lastRenderResult: number;
  presentationRejected: number;
  queueP95Us: number;
  uploadP95Us: number;
  drawP95Us: number;
  swapP95Us: number;
  pumpReplaced: number;
  pumpRejected: number;
  presentationWindowSamples: number;
  desktopWidth: number;
  desktopHeight: number;
  gfxChannelConnected: boolean;
  displayControlReady: boolean;
  displayControlDisabled: boolean;
  displayLastResult: string;
  graphicsMode: string;
}

export const EMPTY_RDP_RENDER_STATS: RdpRenderStats = {
  paintCount: 0,
  renderedPaintCount: 0,
  lastRemoteUpdateAgeMs: -1,
  eventLoopAgeMs: -1,
  eventLoopBlockMaxUs: 0,
  networkCheckFailures: 0,
  inputPostFailures: 0,
  lastRenderResult: 0,
  presentationRejected: 0,
  queueP95Us: 0,
  uploadP95Us: 0,
  drawP95Us: 0,
  swapP95Us: 0,
  pumpReplaced: 0,
  pumpRejected: 0,
  presentationWindowSamples: 0,
  desktopWidth: 0,
  desktopHeight: 0,
  gfxChannelConnected: false,
  displayControlReady: false,
  displayControlDisabled: false,
  displayLastResult: 'not_negotiated',
  graphicsMode: 'unknown'
};

// 面板尺寸：收起 4 项、展开 11 项，每项为「数值行 + 说明行」两行结构。
const PANEL_W_MAX: number = 236;
const PANEL_H_COLLAPSED: number = 164;
// 展开时的高度上限：内容不足则按内容收缩（避免底部留白），超出才由指标区内部滚动。
const PANEL_H_MAX: number = 356;
const HEADER_H: number = 32;
const PANEL_PADDING: number = 12;
const ROW_VALUE_H: number = 15;
const ROW_DESC_H: number = 12;
// 单个指标的固定高度：数值行 + 说明行。
const ROW_H: number = ROW_VALUE_H + ROW_DESC_H;
const LABEL_COLOR: string = 'rgba(255,255,255,0.62)';
const VALUE_COLOR: string = '#FFFFFF';
const DESC_COLOR: string = 'rgba(255,255,255,0.45)';

interface RdpDiagnosticMetric {
  label: string;
  value: string;
  desc: string;
}

/** 微秒 → 可读时长（千微秒以上换算成毫秒）。 */
function durationUs(value: number): string {
  if (!Number.isFinite(value) || value <= 0) {
    return '-';
  }
  return value >= 1000 ? (value / 1000).toFixed(1) + ' ms' : Math.round(value).toString() + ' µs';
}

/** 三个耗时共用单位：如「1.2 / 2.4 / 16.7 ms」，避免一行里重复三次单位。 */
function durationTriple(first: number, second: number, third: number): string {
  const values: number[] = [first, second, third];
  if (!values.some((v: number): boolean => Number.isFinite(v) && v > 0)) {
    return '-';
  }
  const useMs: boolean = values.some((v: number): boolean => Number.isFinite(v) && v >= 1000);
  const parts: string[] = values.map((v: number): string => {
    if (!Number.isFinite(v) || v <= 0) {
      return '-';
    }
    return useMs ? (v / 1000).toFixed(1) : Math.round(v).toString();
  });
  return parts.join(' / ') + (useMs ? ' ms' : ' µs');
}

/** 距今时长（-1 表示该事件还没发生过）。 */
function ageMs(value: number): string {
  if (!Number.isFinite(value) || value < 0) {
    return '-';
  }
  return Math.round(value).toString() + ' ms';
}

/** 当前帧率：native 的 presentationWindowSamples 就是最近 1 秒窗口内真正上屏的帧数。 */
function fpsLabel(samples: number): string {
  if (!Number.isFinite(samples) || samples < 0) {
    return '-';
  }
  return Math.round(samples).toString() + ' fps';
}

/** 最近一次送显结果：把原生错误码翻译成人能看懂的话。 */
function resultLabel(value: number, lastRemoteUpdateAgeMs: number): string {
  if (!Number.isFinite(lastRemoteUpdateAgeMs) || lastRemoteUpdateAgeMs < 0) {
    return '还未收到画面';
  }
  if (value >= 0) {
    return '正常';
  }
  if (value === -3) {
    return '画面重建中';
  }
  if (value === -4) {
    return '画面参数已切换';
  }
  return '送显恢复中';
}

/** 图形通道：GFX 为硬件加速管线，GDI 为软件位图更新（更耗 CPU、帧率更低）。 */
function channelLabel(connected: boolean): string {
  return connected ? 'GFX' : 'GDI';
}

/** 动态分辨率协商状态（取值保持一两字，避免与左侧标签挤在一行里）。 */
function layoutLabel(disabled: boolean, ready: boolean, result: string): string {
  if (disabled) {
    return '已回退';
  }
  if (!ready) {
    return '不支持';
  }
  return result === 'ok' ? '已启用' : '未协商';
}

@Component
export struct RdpDiagnosticsHud {
  @Prop stats: RdpRenderStats = EMPTY_RDP_RENDER_STATS;
  // VNC/RFB 没有 RDP 的送显与图形通道概念，面板据此切换标题与指标口径。
  @Prop vncMode: boolean = false;
  @Prop @Watch('onViewportChange') availableWidth: number = 360;
  @Prop @Watch('onViewportChange') availableHeight: number = 640;
  @Prop @Watch('onViewportChange') topInset: number = 0;
  @State private expanded: boolean = false;
  @State private panelX: number = 10;
  @State private panelY: number = 12;
  @State private dragX: number = 0;
  @State private dragY: number = 0;

  /** 当前可见指标条目数：收起 4 项；展开后 VNC 3 项、RDP 7 项。 */
  private visibleMetricCount(expanded: boolean = this.expanded): number {
    if (!expanded) {
      return 4;
    }
    return this.vncMode ? 7 : 11;
  }

  /** 指标区的自然高度（标题 + 内边距 + 各指标两行）。 */
  private contentHeight(expanded: boolean = this.expanded): number {
    return HEADER_H + PANEL_PADDING * 2 + this.visibleMetricCount(expanded) * ROW_H;
  }

  /** 面板高度跟随内容：展开后指标少（如 VNC）时自动收缩，底部不留空白。 */
  private panelHeight(expanded: boolean = this.expanded): number {
    if (!expanded) {
      return PANEL_H_COLLAPSED;
    }
    return Math.min(PANEL_H_MAX, Math.max(PANEL_H_COLLAPSED, this.contentHeight(true)));
  }

  private visiblePanelWidth(): number {
    return Math.max(44, Math.min(PANEL_W_MAX, this.availableWidth));
  }

  private visiblePanelHeight(expanded: boolean = this.expanded): number {
    return Math.max(44, Math.min(this.panelHeight(expanded), this.availableHeight));
  }

  /** 指标区高度（面板高去掉标题与内边距），内容超出时在区内滚动。 */
  private metricsHeight(): number {
    return Math.max(40, this.visiblePanelHeight() - HEADER_H - PANEL_PADDING * 2);
  }

  private canExpand(): boolean {
    return this.availableWidth >= PANEL_W_MAX && this.availableHeight >= PANEL_H_COLLAPSED;
  }

  private clampPosition(expanded: boolean = this.expanded): void {
    this.panelX = Math.max(0, Math.min(this.panelX,
      Math.max(0, this.availableWidth - this.visiblePanelWidth())));
    this.panelY = Math.max(0, Math.min(this.panelY,
      Math.max(0, this.availableHeight - this.visiblePanelHeight(expanded))));
  }

  private onViewportChange(): void {
    if (!this.canExpand()) {
      this.expanded = false;
    }
    this.clampPosition();
  }

  private finishDrag(): void {
    this.panelX += this.dragX;
    this.panelY += this.dragY;
    this.dragX = 0;
    this.dragY = 0;
    this.clampPosition();
  }

  // 单项指标：上行「名称 + 数值」，下行一行说明这个数值到底在说什么。
  @Builder
  private metric(metric: RdpDiagnosticMetric) {
    Column() {
      Row({ space: 6 }) {
        // 标签与数值同处一行时，标签必须允许收缩并省略，否则长标签会直接压到数值上
        Text(metric.label).fontSize(10).fontColor(LABEL_COLOR)
          .layoutWeight(1).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(metric.value).fontSize(10).fontColor(VALUE_COLOR).fontFamily('monospace').maxLines(1)
          .flexShrink(0)
      }.width('100%').height(ROW_VALUE_H)

      Text(metric.desc).fontSize(9).fontColor(DESC_COLOR)
        .width('100%').height(ROW_DESC_H).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
    }.width('100%')
  }

  @Builder
  private metricList() {
    if (this.vncMode) {
      this.vncMetricList();
    } else {
      this.rdpMetricList();
    }
  }

  @Builder
  private rdpMetricList() {
    this.metric({
      label: '画面状态',
      value: resultLabel(this.stats.lastRenderResult, this.stats.lastRemoteUpdateAgeMs),
      desc: '远端画面当前能否正常显示到本机'
    })
    this.metric({
      label: '当前帧率',
      value: fpsLabel(this.stats.presentationWindowSamples),
      desc: '每秒真正画出多少帧；低于 20 会明显卡'
    })
    this.metric({
      label: '帧排队等待',
      value: durationUs(this.stats.queueP95Us),
      desc: '95% 的画面帧排队等上屏没超过这么久'
    })
    this.metric({
      label: '画面距上次更新',
      value: ageMs(this.stats.lastRemoteUpdateAgeMs),
      desc: '越小越流畅；画面静止不动时偏大属正常'
    })
    if (this.expanded) {
      this.metric({
        label: '丢帧 / 重建丢弃',
        value: this.stats.pumpReplaced.toString() + ' / ' +
          this.stats.pumpRejected.toString(),
        desc: '被新画面顶掉 / 画面重建时丢掉的帧数'
      })
      this.metric({
        label: '心跳间隔 / 最长卡顿',
        value: ageMs(this.stats.eventLoopAgeMs) + ' / ' + durationUs(this.stats.eventLoopBlockMaxUs),
        desc: '间隔变大＝远端或网络卡住；卡顿＝单次处理最久'
      })
      this.metric({
        label: '上传 / 绘制 / 换屏',
        value: durationTriple(this.stats.uploadP95Us, this.stats.drawP95Us, this.stats.swapP95Us),
        desc: '像素送进显卡 / 显卡画图 / 等屏幕刷新耗时'
      })
      this.metric({
        label: '送显被拒 / 输入失败',
        value: this.stats.presentationRejected.toString() + ' / ' +
          this.stats.inputPostFailures.toString(),
        desc: '画面参数切换时丢的帧 / 按键鼠标没送到的次数'
      })
      this.metric({
        label: '链路检查失败',
        value: this.stats.networkCheckFailures.toString(),
        desc: '非 0 且持续增长＝连接已不稳定'
      })
      this.metric({
        label: '远端画面尺寸',
        value: this.stats.desktopWidth.toString() + ' x ' + this.stats.desktopHeight.toString(),
        desc: '按本机窗口协商后的远端桌面分辨率'
      })
      this.metric({
        label: '加速通道 / 分辨率协商',
        value: channelLabel(this.stats.gfxChannelConnected) + ' / ' +
          layoutLabel(this.stats.displayControlDisabled, this.stats.displayControlReady,
            this.stats.displayLastResult),
        desc: 'GDI＝软件绘制；已回退＝不再自动改分辨率'
      })
    }
  }

  // VNC(RFB) 指标：没有送显/图形通道，改用 RFB 接收与上屏口径。
  @Builder
  private vncMetricList() {
    this.metric({
      label: '画面状态',
      value: resultLabel(this.stats.lastRenderResult, this.stats.lastRemoteUpdateAgeMs),
      desc: '远端画面当前能否正常显示到本机'
    })
    this.metric({
      label: '当前帧率',
      value: fpsLabel(this.stats.presentationWindowSamples),
      desc: '每秒真正画出多少帧；低于 20 会明显卡'
    })
    this.metric({
      label: '画面距上次更新',
      value: ageMs(this.stats.lastRemoteUpdateAgeMs),
      desc: '越小越流畅；画面静止不动时偏大属正常'
    })
    this.metric({
      label: '远端画面尺寸',
      value: this.stats.desktopWidth.toString() + ' x ' + this.stats.desktopHeight.toString(),
      desc: 'RFB 服务器当前 framebuffer 分辨率'
    })
    if (this.expanded) {
      this.metric({
        label: '画面编码',
        value: this.stats.graphicsMode.length > 0 ? this.stats.graphicsMode.toUpperCase() : '-',
        desc: 'RFB 压缩编码；raw 省 CPU，zrle 省带宽'
      })
      this.metric({
        label: '已接收画面帧',
        value: this.stats.paintCount.toString(),
        desc: '服务器推来并已画出的画面更新次数'
      })
      this.metric({
        label: '接收超时 / 输入失败',
        value: this.stats.networkCheckFailures.toString() + ' / ' +
          this.stats.inputPostFailures.toString(),
        desc: '空转重试次数 / 键鼠没送出去的次数'
      })
    }
  }

  build() {
    Column() {
      Row() {
        Column().width(7).height(7).borderRadius(4)
          .backgroundColor(this.stats.lastRemoteUpdateAgeMs < 0 ? '#A8B0BF' :
            (this.stats.lastRenderResult < 0 ? T_DANGER : '#66DD7A'))
        Text(this.vncMode ? 'VNC 性能监视' : 'RDP 性能监视')
          .fontSize(11).fontWeight(FontWeight.Medium).fontColor('#FFFFFF')
          .margin({ left: 7 })
        Blank().layoutWeight(1)
        Text(this.stats.graphicsMode.toUpperCase()).fontSize(9).fontColor(T_ACCENT)
          .fontWeight(FontWeight.Bold)
        SymbolGlyph(this.expanded ? $r('sys.symbol.chevron_up') : $r('sys.symbol.chevron_down'))
          .fontSize(12).fontColor(['rgba(255,255,255,0.72)']).margin({ left: 8 })
      }.width('100%').height(HEADER_H - 4).margin({ bottom: 4 })
        .onClick((): void => {
          const next: boolean = !this.expanded && this.canExpand();
          this.expanded = next;
          this.clampPosition(next);
        })
        .gesture(PanGesture({ fingers: 1, direction: PanDirection.All, distance: 4 })
          .onActionUpdate((event: GestureEvent): void => {
            this.dragX = event.offsetX;
            this.dragY = event.offsetY;
          })
          .onActionEnd((): void => {
            this.finishDrag();
          })
          .onActionCancel((): void => {
            this.dragX = 0;
            this.dragY = 0;
          }))

      // 指标区：内容超出面板高度时仅在区内滚动，不影响远端画面
      Scroll() {
        Column() {
          this.metricList()
        }.width('100%')
        // Scroll 会把高度小于视口的子组件垂直居中；让内容区至少撑满视口，
        // 指标才能始终自顶向下排列（VNC 展开项较少时尤其明显）。
        .constraintSize({ minHeight: this.metricsHeight() })
        .justifyContent(FlexAlign.Start)
      }
      .width('100%').height(this.metricsHeight())
      .scrollBar(BarState.Off)
      .edgeEffect(EdgeEffect.None)
    }
    .width(this.visiblePanelWidth()).height(this.visiblePanelHeight())
    .padding(PANEL_PADDING)
    .backgroundColor('rgba(12,16,24,0.78)').backdropBlur(18)
    .border({ width: 0.5, color: T_BORDER_STRONG })
    .borderRadius(16)
    .shadow({ radius: 16, color: '#66000000', offsetY: 4 })
    .position({ x: this.panelX, y: this.topInset + this.panelY })
    .translate({ x: this.dragX, y: this.dragY })
    .clip(true)
    // 必须用 Default：Block 会让自身拦截触摸而子节点收不到事件，
    // 标题行的点击（展开/收起）与拖动手势都会失效。
    .hitTestBehavior(HitTestMode.Default)
  }
}
