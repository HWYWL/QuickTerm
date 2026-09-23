/**
 * 应用内性能面板（插件中心 →「性能面板」→「打开」）。
 *
 * 为什么需要它：common/Observability.ets 早就挂上了「主线程单条消息超阈值」「冻屏」
 * 「未捕获异常 / rejection」「原生崩溃」这些观测器，但**只写 hilog** —— 得连着电脑或翻日志
 * 才看得到。于是「应用到底卡没卡、卡在哪、是不是应用自己的问题」在设备上答不了。
 * 这个面板把那套观测结果摆出来，回答三件事：
 *   1. 是不是应用的问题（主线程阻塞/顿挫次数、JS 异常、未捕获 rejection）；
 *   2. 是不是内存/CPU 的问题（PSS、ArkTS 堆水位、GC 次数与耗时、CPU 占用）；
 *   3. 具体什么时候出的（最近事件列表，带时刻与耗时）。
 *
 * 数据来源两处，界面上分别标注，别混：
 *   · 事件与计数 ← common/Observability.ets（系统观测器 + 自采样，见其文件头）；
 *   · 内存与 CPU ← model/PerfMemory.ets（hidebug）。
 * 本组件只渲染，不做任何判定。
 */
import { FONT_XS, FONT_S, FONT_M, RAD_S, SP_XS, SP_S, SP_M, SP_L, withAlpha,
  BTN_TYPE, T_BTN_SECONDARY } from '../model/Theme';
import { FormatUtil } from '../model/FormatUtil';
import { PerfSnapshot, PerfEvent } from '../common/Observability';
import { PerfMemInfo } from '../model/PerfMemory';
import { DialogShell } from './DialogShell';

// 颜色别名一律以别名导入 token（export let + 实时绑定），随外观主题切换
import { T_TEXT_PRIMARY as COL_FG, T_TEXT_MUTED as COL_FG_DIM,
  T_ACCENT as COL_ACCENT, T_BG_PANEL_ALT as COL_CARD, T_BG_ELEVATED as COL_PANEL,
  T_BORDER_SUBTLE as COL_BORDER, T_DANGER as COL_RED, T_SUCCESS as COL_GREEN,
  T_WARNING as COL_WARN } from '../model/Theme';

/** 卡顿/异常计数为 0 时这句就是面板的结论（用户最想看到的那一行） */
const VERDICT_CLEAN: string = '本次运行没有记录到卡顿、异常或崩溃 —— 界面不响应是别的原因造成的';

@Component
export struct PerfPanelDialog {
  snap: PerfSnapshot = {
    installed: false, installedAt: 0, loopCount: 0, loopThrottled: 0, loopWorstMs: 0, loopLastMs: 0,
    jankCount: 0, jankWorstMs: 0, jankLastMs: 0, jsErrorCount: 0, rejectCount: 0,
    globalErrCount: 0, freezeCount: 0, nativeFaultCount: 0, events: [], sampling: false,
    sampleCount: 0,
  };
  mem: PerfMemInfo = {
    ok: false, pssKb: -1, vssKb: -1, nativeHeapKb: -1, nativeAllocKb: -1, heapUsedKb: -1,
    heapTotalKb: -1, objUsedKb: -1, gcCount: -1, gcTimeMs: -1, fullGcCount: -1, cpuUsage: -1,
    sysFreeKb: -1, sysTotalKb: -1, samples: 0, error: '',
  };
  @Link dialogOpacity: number;
  onRefresh: () => void = (): void => {};
  onClearRecords: () => void = (): void => {};
  onCopy: () => void = (): void => {};
  onClose: () => void = (): void => {};

  /** 有没有「值得警惕」的记录（决定结论行的颜色与措辞） */
  private hasTrouble(): boolean {
    return this.snap.loopCount > 0 || this.snap.jankCount > 0 || this.snap.freezeCount > 0
      || this.snap.jsErrorCount > 0 || this.snap.rejectCount > 0
      || this.snap.globalErrCount > 0 || this.snap.nativeFaultCount > 0;
  }

  /** 结论行：先给用户最关心的一句判断，细节在下面 */
  private verdictText(): string {
    if (!this.snap.installed) {
      return '观测器未安装：本次运行的所有失败信号都没被采集（面板数据为空不代表没问题）';
    }
    if (!this.hasTrouble()) {
      return VERDICT_CLEAN;
    }
    const parts: string[] = [];
    if (this.snap.loopCount > 0) {
      parts.push('主线程阻塞 ' + this.snap.loopCount.toString() + ' 次（最差 '
        + this.snap.loopWorstMs.toString() + ' ms）');
    }
    if (this.snap.jankCount > 0) {
      parts.push('界面顿挫 ' + this.snap.jankCount.toString() + ' 次（最差 '
        + this.snap.jankWorstMs.toString() + ' ms）');
    }
    if (this.snap.freezeCount > 0) {
      parts.push('冻屏 ' + this.snap.freezeCount.toString() + ' 次');
    }
    if (this.snap.nativeFaultCount > 0) {
      parts.push('原生故障 ' + this.snap.nativeFaultCount.toString() + ' 次');
    }
    if (this.snap.jsErrorCount > 0 || this.snap.rejectCount > 0 || this.snap.globalErrCount > 0) {
      parts.push('异常 ' + (this.snap.jsErrorCount + this.snap.rejectCount
        + this.snap.globalErrCount).toString() + ' 条');
    }
    return '本次运行记录到：' + parts.join('，');
  }

  private verdictColor(): string {
    if (!this.snap.installed) {
      return COL_WARN;
    }
    if (this.snap.freezeCount > 0 || this.snap.nativeFaultCount > 0) {
      return COL_RED;
    }
    return this.hasTrouble() ? COL_FG : COL_GREEN;
  }

  /** 事件类别 → 中文（kind 是日志 tag 或 JANK，界面上不该出现英文常量） */
  private kindLabel(kind: string): string {
    if (kind === 'LOOP') {
      return '阻塞';
    }
    if (kind === 'JANK') {
      return '顿挫';
    }
    if (kind === 'JSERR' || kind === 'JSEXC') {
      return '异常';
    }
    if (kind === 'JSREJ') {
      return '未处理';
    }
    if (kind === 'GERR') {
      return '线程';
    }
    if (kind === 'FREEZE') {
      return '冻屏';
    }
    return '系统';
  }

  private kindColor(kind: string): string {
    if (kind === 'LOOP' || kind === 'FREEZE') {
      return COL_RED;
    }
    if (kind === 'JANK') {
      return COL_WARN;
    }
    if (kind === 'JSERR' || kind === 'JSEXC' || kind === 'JSREJ' || kind === 'GERR') {
      return COL_ACCENT;
    }
    return COL_RED;
  }

  private clockOf(ms: number): string {
    const d = new Date(ms);
    const h = d.getHours();
    const m = d.getMinutes();
    const s = d.getSeconds();
    return (h < 10 ? '0' : '') + h.toString() + ':' + (m < 10 ? '0' : '') + m.toString()
      + ':' + (s < 10 ? '0' : '') + s.toString();
  }

  private kbText(kb: number): string {
    if (kb < 0) {
      return '—';
    }
    return FormatUtil.fmtSize(kb * 1024);
  }

  @Builder
  kpi(value: string, label: string, tone: string) {
    Column({ space: 2 }) {
      Text(value)
        .fontSize(FONT_M)
        .fontColor(tone)
        .fontWeight(FontWeight.Bold)
      Text(label)
        .fontSize(FONT_XS)
        .fontColor(COL_FG_DIM)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    .layoutWeight(1)
    .alignItems(HorizontalAlign.Start)
    .padding({ left: SP_M, right: SP_M, top: SP_S, bottom: SP_S })
    .borderRadius(RAD_S)
    .backgroundColor(COL_CARD)
    .border({ width: 1, color: COL_BORDER })
  }

  /** 结论 + 计数 */
  @Builder
  summary() {
    Column({ space: SP_S }) {
      Text(this.verdictText())
        .fontSize(FONT_XS)
        .fontColor(this.verdictColor())
        .width('100%')

      Row({ space: SP_S }) {
        this.kpi(this.snap.loopCount.toString(), '主线程阻塞', this.snap.loopCount > 0 ? COL_RED : COL_GREEN)
        this.kpi(this.snap.jankCount.toString(), '界面顿挫', this.snap.jankCount > 0 ? COL_WARN : COL_GREEN)
        this.kpi(this.snap.freezeCount.toString(), '冻屏', this.snap.freezeCount > 0 ? COL_RED : COL_GREEN)
      }
      .width('100%')

      Row({ space: SP_S }) {
        this.kpi(this.snap.jsErrorCount.toString(), 'JS 异常', this.snap.jsErrorCount > 0 ? COL_ACCENT : COL_GREEN)
        this.kpi(this.snap.rejectCount.toString(), '未捕获 rejection',
          this.snap.rejectCount > 0 ? COL_ACCENT : COL_GREEN)
        this.kpi(this.snap.nativeFaultCount.toString(), '原生故障',
          this.snap.nativeFaultCount > 0 ? COL_RED : COL_GREEN)
      }
      .width('100%')

      if (this.snap.installed) {
        Text('运行时长 ' + Math.floor((Date.now() - this.snap.installedAt) / 60000).toString()
          + ' 分钟 · 自采样 ' + this.snap.sampleCount.toString() + ' 拍'
          + (this.snap.sampling ? '' : '（未在采样）')
          + (this.snap.loopThrottled > 0
            ? ' · 其中 ' + this.snap.loopThrottled.toString() + ' 次阻塞只计数未打日志（5 秒节流）'
            : ''))
          .fontSize(FONT_XS)
          .fontColor(COL_FG_DIM)
          .width('100%')
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .padding(SP_M)
    .borderRadius(RAD_S)
    .backgroundColor(COL_CARD)
    .border({ width: 1, color: COL_BORDER })
  }

  /** 内存与 CPU（来源 hidebug，与上面那套观测器不是一回事） */
  @Builder
  memoryCard() {
    Column({ space: SP_XS }) {
      Row({ space: SP_S }) {
        Text('内存与 CPU')
          .fontSize(FONT_S)
          .fontColor(COL_FG)
          .layoutWeight(1)
        Text(this.mem.ok ? 'hidebug 采样' : (this.mem.error.length > 0 ? this.mem.error : '取样失败'))
          .fontSize(FONT_XS)
          .fontColor(this.mem.ok ? COL_FG_DIM : COL_WARN)
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      Row({ space: SP_S }) {
        Text('PSS')
          .fontSize(FONT_XS)
          .fontColor(COL_FG_DIM)
          .width(72)
        Text(this.kbText(this.mem.pssKb) + '　（系统可用 ' + this.kbText(this.mem.sysFreeKb)
          + ' / ' + this.kbText(this.mem.sysTotalKb) + '）')
          .fontSize(FONT_XS)
          .fontColor(COL_FG)
          .layoutWeight(1)
      }
      .width('100%')

      Row({ space: SP_S }) {
        Text('ArkTS 堆')
          .fontSize(FONT_XS)
          .fontColor(COL_FG_DIM)
          .width(72)
        Text(this.kbText(this.mem.heapUsedKb) + ' / ' + this.kbText(this.mem.heapTotalKb)
          + '　对象 ' + this.kbText(this.mem.objUsedKb))
          .fontSize(FONT_XS)
          .fontColor(COL_FG)
          .layoutWeight(1)
      }
      .width('100%')

      Row({ space: SP_S }) {
        Text('原生堆')
          .fontSize(FONT_XS)
          .fontColor(COL_FG_DIM)
          .width(72)
        Text(this.kbText(this.mem.nativeAllocKb) + ' / ' + this.kbText(this.mem.nativeHeapKb))
          .fontSize(FONT_XS)
          .fontColor(COL_FG)
          .layoutWeight(1)
      }
      .width('100%')

      Row({ space: SP_S }) {
        Text('GC')
          .fontSize(FONT_XS)
          .fontColor(COL_FG_DIM)
          .width(72)
        Text(this.mem.gcCount < 0
          ? '—'
          : (this.mem.gcCount.toString() + ' 次，累计 ' + this.mem.gcTimeMs.toString() + ' ms'
            + '（长耗时 ' + this.mem.fullGcCount.toString() + ' 次）'))
          .fontSize(FONT_XS)
          .fontColor(COL_FG)
          .layoutWeight(1)
      }
      .width('100%')

      Row({ space: SP_S }) {
        Text('CPU')
          .fontSize(FONT_XS)
          .fontColor(COL_FG_DIM)
          .width(72)
        Text(this.mem.cpuUsage < 0 ? '—'
          : (Math.round(this.mem.cpuUsage * 100).toString() + '%（应用自身占用）'))
          .fontSize(FONT_XS)
          .fontColor(this.mem.cpuUsage > 1 ? COL_WARN : COL_FG)
          .layoutWeight(1)
      }
      .width('100%')
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .padding(SP_M)
    .borderRadius(RAD_S)
    .backgroundColor(COL_CARD)
    .border({ width: 1, color: COL_BORDER })
  }

  @Builder
  eventList() {
    Column({ space: SP_XS }) {
      Text('最近事件（新 → 旧，最多 60 条）')
        .fontSize(FONT_XS)
        .fontColor(COL_FG_DIM)
        .width('100%')
      if (this.snap.events.length === 0) {
        Text('没有记录。')
          .fontSize(FONT_XS)
          .fontColor(COL_FG_DIM)
          .width('100%')
      }
      ForEach(this.snap.events.slice().reverse(), (e: PerfEvent): void => {
        Row({ space: SP_S }) {
          Text(this.clockOf(e.t))
            .fontSize(FONT_XS)
            .fontColor(COL_FG_DIM)
            .width(56)
          Text(this.kindLabel(e.kind))
            .fontSize(FONT_XS)
            .fontColor(this.kindColor(e.kind))
            .padding({ left: 5, right: 5, top: 1, bottom: 1 })
            .borderRadius(RAD_S)
            .backgroundColor(withAlpha(this.kindColor(e.kind), 20))
          Text(e.detail)
            .fontSize(FONT_XS)
            .fontColor(COL_FG)
            .layoutWeight(1)
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .width('100%')
        .alignItems(VerticalAlign.Top)
      }, (e: PerfEvent): string => e.t.toString() + e.kind)
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  body() {
    Column({ space: SP_S }) {
      Scroll() {
        Column({ space: SP_S }) {
          this.summary()
          this.memoryCard()
          this.eventList()
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
      }
      .width('100%')
      .layoutWeight(1)
      .align(Alignment.TopStart)
      .scrollBar(BarState.Auto)

      Row({ space: SP_S }) {
        Button('刷新采样')
          .type(BTN_TYPE)
          .height(30)
          .fontSize(FONT_XS)
          .layoutWeight(1)
          .backgroundColor(T_BTN_SECONDARY)
          .fontColor(COL_ACCENT)
          .border({ width: 1, color: COL_BORDER })
          .onClick((): void => {
            this.onRefresh();
          })
        Button('清空记录')
          .type(BTN_TYPE)
          .height(30)
          .fontSize(FONT_XS)
          .layoutWeight(1)
          .backgroundColor(T_BTN_SECONDARY)
          .fontColor(COL_FG)
          .border({ width: 1, color: COL_BORDER })
          .onClick((): void => {
            this.onClearRecords();
          })
        Button('复制诊断')
          .type(BTN_TYPE)
          .height(30)
          .fontSize(FONT_XS)
          .layoutWeight(1)
          .backgroundColor(T_BTN_SECONDARY)
          .fontColor(COL_ACCENT)
          .border({ width: 1, color: COL_BORDER })
          .onClick((): void => {
            this.onCopy();
          })
      }
      .width('100%')

      Text('口径：系统观测器只上报「单条消息执行超过 1000 ms」（连续卡顿时日志 5 秒节流，'
        + '计数不受影响）；低于该阈值的顿挫由自采样补上 —— 每秒一个定时器，迟到 ≥120 ms 记一次。'
        + '「清空记录」只清这里的计数，不动日志。')
        .fontSize(FONT_XS)
        .fontColor(COL_FG_DIM)
        .width('100%')
    }
    .width('100%')
    .layoutWeight(1)
    .alignItems(HorizontalAlign.Start)
    .padding({ left: SP_L, right: SP_L, top: SP_M, bottom: SP_M })
  }

  build() {
    DialogShell({
      title: '性能面板',
      widthRatio: '92%',
      maxWidthCap: 800,
      maxHeightRatio: '88%',
      // 固定高度：内容区吃 layoutWeight(1)，父级高度不定时会塌成 0
      panelFixedHeight: '78%',
      panelBase: COL_PANEL,
      panelDraggable: true,
      dialogOpacity: this.dialogOpacity,
      onClose: (): void => {
        this.onClose();
      },
      content: (): void => {
        this.body();
      },
    })
  }
}
