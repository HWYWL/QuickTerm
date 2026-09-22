/**
 * 连接诊断面板（终端右键菜单 → 连接诊断）。
 *
 * 为什么需要它：连不上 / 老断线时，排查要看的三样东西此前散在三处 ——
 *   1. 连接参数（会话属性里，但要翻设置）；
 *   2. 「现在到底通不通、多快」（只能靠主观感觉：敲一下看回显快不快）；
 *   3. 诊断日志（Rust 侧写的 logs/ssh-diag.log，只落沙盒文件，过去只能 hdc 倒或在断线时
 *      转写进 hilog，用户在设备上根本看不到）。
 * 这里把三者收进一个面板，并让日志可读（tail），不必再连电脑。
 *
 * 所有数据由父组件传普通属性（打开期间由「测延迟」/「刷新」驱动刷新），动作走回调。
 */
import { T_TEXT_PRIMARY, T_TEXT_MUTED, T_BORDER_SUBTLE, T_ACCENT, T_SUCCESS, T_DANGER,
  T_BG_ELEVATED, T_BTN_SECONDARY, FONT_XS, FONT_S, FONT_L, BTN_TYPE, SP_L, SP_M, SP_S, SP_XS,
  RAD_XS } from '../model/Theme';
import { DialogShell } from './DialogShell';

import { T_TEXT_PRIMARY as COL_FG, T_TEXT_MUTED as COL_FG_DIM,
  T_BORDER_SUBTLE as COL_BORDER, T_ACCENT as COL_ACCENT, T_SUCCESS as COL_GREEN,
  T_DANGER as COL_RED, T_BG_ELEVATED as COL_PANEL } from '../model/Theme';

@Component
export struct ConnDiagnosticsDialog {
  @Link dialogOpacity: number;
  // ── 连接信息（会话 + 当前状态）──
  @Prop sessionName: string = '';
  @Prop proto: string = '';
  @Prop host: string = '';
  @Prop port: string = '';
  @Prop user: string = '';
  @Prop connState: string = '';
  // ── 延迟实测：-1 = 未测 / 失败；rttHist 为最近几次（看抖动）──
  @Prop rttMs: number = -1;
  @Prop rttBusy: boolean = false;
  @Prop rttHist: number[] = [];
  // ── 诊断日志尾部（logs/ssh-diag.log 的最后若干行）──
  @Prop logTail: string = '';

  onProbe: () => void = (): void => {};
  onRefreshLog: () => void = (): void => {};
  onCopy: () => void = (): void => {};
  onClose: () => void = (): void => {};

  /** 延迟配色：<80ms 绿、<200ms 常规、其余橙红 —— 与直觉一致，不必记阈值 */
  private rttColor(): string {
    if (this.rttMs < 0) {
      return COL_FG_DIM;
    }
    if (this.rttMs < 80) {
      return COL_GREEN;
    }
    return this.rttMs < 200 ? COL_FG : COL_RED;
  }

  private rttText(): string {
    if (this.rttBusy) {
      return '测量中…';
    }
    return this.rttMs < 0 ? '未测' : this.rttMs.toString() + ' ms';
  }

  /** 抖动：最近几次的最小/最大（少于 2 次不显示） */
  private jitterText(): string {
    if (this.rttHist.length < 2) {
      return '';
    }
    let lo = this.rttHist[0];
    let hi = this.rttHist[0];
    for (const v of this.rttHist) {
      lo = Math.min(lo, v);
      hi = Math.max(hi, v);
    }
    return '最近 ' + this.rttHist.length.toString() + ' 次：' + lo.toString() +
      '–' + hi.toString() + ' ms';
  }

  build() {
    DialogShell({
      title: '连接诊断',
      panelWidth: 460,
      widthRatio: '94%',
      maxHeightRatio: '82%',
      panelFixedHeight: 520,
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

  @Builder
  infoRow(label: string, value: string) {
    Row() {
      Text(label)
        .fontSize(FONT_XS)
        .fontColor(COL_FG_DIM)
        .width(64)
      Text(value.length > 0 ? value : '—')
        .fontSize(FONT_XS)
        .fontColor(COL_FG)
        .layoutWeight(1)
        .maxLines(2)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    .width('100%')
    .alignItems(VerticalAlign.Top)
  }

  @Builder
  body() {
    Column({ space: SP_S }) {
      // ── 连接信息 ──
      this.infoRow('会话', this.sessionName)
      this.infoRow('协议', this.proto.toUpperCase())
      this.infoRow('地址', this.host + (this.port.length > 0 ? ':' + this.port : ''))
      this.infoRow('用户', this.user)
      this.infoRow('状态', this.connState)

      Divider().color(COL_BORDER).margin({ top: SP_XS, bottom: SP_XS })

      // ── 延迟实测 ──
      Row({ space: SP_S }) {
        Text('延迟')
          .fontSize(FONT_XS)
          .fontColor(COL_FG_DIM)
          .width(64)
        Text(this.rttText())
          .fontSize(FONT_L)
          .fontColor(this.rttColor())
          .layoutWeight(1)
        Button('测延迟')
          .type(BTN_TYPE)
          .height(28)
          .fontSize(FONT_XS)
          .backgroundColor(T_BTN_SECONDARY)
          .fontColor(COL_ACCENT)
          .border({ width: 1, color: COL_BORDER })
          .enabled(!this.rttBusy)
          .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
          .onClick((): void => {
            this.onProbe();
          })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      Text(this.jitterText().length > 0
        ? this.jitterText()
        : '数值 = 一条远端命令的完整往返（含命令通道排队），反映的是「敲下去多久有反应」。')
        .fontSize(FONT_XS)
        .fontColor(COL_FG_DIM)
        .width('100%')

      Divider().color(COL_BORDER).margin({ top: SP_XS, bottom: SP_XS })

      // ── 诊断日志（tail）──
      Row({ space: SP_S }) {
        Text('诊断日志')
          .fontSize(FONT_S)
          .fontColor(COL_FG)
          .layoutWeight(1)
        Button('刷新')
          .type(BTN_TYPE)
          .height(26)
          .fontSize(FONT_XS)
          .backgroundColor(T_BTN_SECONDARY)
          .fontColor(COL_FG)
          .border({ width: 1, color: COL_BORDER })
          .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
          .onClick((): void => {
            this.onRefreshLog();
          })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      Text('logs/ssh-diag.log 尾部：握手阶段、断开原因、重连决策（只在断线/失败时写入）')
        .fontSize(FONT_XS)
        .fontColor(COL_FG_DIM)
        .width('100%')

      Scroll() {
        Text(this.logTail)
          .fontSize(FONT_XS)
          .fontColor(COL_FG)
          .width('100%')
          .textAlign(TextAlign.Start)
      }
      .width('100%')
      .layoutWeight(1)
      .scrollBar(BarState.Auto)
      .backgroundColor('#33000000')
      .borderRadius(RAD_XS)
      .padding(SP_S)
      .align(Alignment.TopStart)

      // ── 复制全部（贴给同事排查，比口述「什么现象」有效得多）──
      Row({ space: SP_S }) {
        Button('复制诊断')
          .type(BTN_TYPE)
          .height(30)
          .fontSize(FONT_XS)
          .layoutWeight(1)
          .backgroundColor(T_BTN_SECONDARY)
          .fontColor(COL_ACCENT)
          .border({ width: 1, color: COL_BORDER })
          .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
          .onClick((): void => {
            this.onCopy();
          })
        Button('关闭')
          .type(BTN_TYPE)
          .height(30)
          .fontSize(FONT_XS)
          .layoutWeight(1)
          .backgroundColor(T_BTN_SECONDARY)
          .fontColor(COL_FG)
          .border({ width: 1, color: COL_BORDER })
          .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
          .onClick((): void => {
            this.onClose();
          })
      }
      .width('100%')
    }
    .width('100%')
    .padding({ left: SP_M, right: SP_M, top: SP_M, bottom: SP_M })
    .alignItems(HorizontalAlign.Start)
  }
}
