/**
 * 危险命令防火墙的确认窗。
 *
 * 两档：
 *   block —— 高危（清盘 / 抹设备 / 删家目录 / fork 炸弹）：要求**逐字打出确认词**才放行。
 *            这类操作用「点一下」确认太轻了：手指在平板上很容易误触，而后果不可逆。
 *   warn  —— 影响面大但常见（停机、清库、强推、关防火墙）：一次确认即可。
 *
 * 「取消」不是简单丢弃：命令文本早已随用户输入送到远端 readline（终端就是这样工作的），
 * 只有回车才会让它执行 —— 所以取消时要额外给远端发一个 Ctrl+U 把那一行清掉，
 * 否则用户以为取消了，实际那行还挂在提示符上，下一次回车就执行了。这一步由父组件负责。
 */
import { T_TEXT_PRIMARY, T_TEXT_MUTED, T_BORDER_SUBTLE, T_ACCENT, T_DANGER,
  T_BG_ELEVATED, T_BTN_SECONDARY, FONT_S, FONT_XS, BTN_TYPE, SP_L, SP_M, SP_S, SP_XS, RAD_XS } from '../model/Theme';
import { DialogShell } from './DialogShell';

import { T_TEXT_PRIMARY as COL_FG, T_TEXT_MUTED as COL_FG_DIM,
  T_BORDER_SUBTLE as COL_BORDER, T_ACCENT as COL_ACCENT, T_DANGER as COL_RED,
  T_BG_ELEVATED as COL_PANEL } from '../model/Theme';

@Component
export struct DangerGuardDialog {
  @Link dialogOpacity: number;
  /** 被拦下的完整命令行 */
  @Prop command: string = '';
  /** 'block' | 'warn' */
  @Prop level: string = 'warn';
  /** 规则名（block 档即确认词） */
  @Prop ruleName: string = '';
  /** 为什么危险 */
  @Prop why: string = '';
  /** 本次运行累计拦截次数 */
  @Prop blockedCount: number = 0;
  /** 是否因为「命令行经行编辑、无法完整还原」而拦下（文案要区别对待） */
  @Prop inexact: boolean = false;

  /** 通过：把扣下的回车发出去 */
  onApprove: () => void = (): void => {};
  /** 取消：清掉远端那一行，什么都不执行 */
  onReject: () => void = (): void => {};

  @State typed: string = '';

  private isBlock(): boolean {
    return this.level === 'block';
  }

  private approved(): boolean {
    return !this.isBlock() || this.typed.trim() === this.ruleName;
  }

  build() {
    DialogShell({
      title: this.isBlock() ? '危险命令 · 需逐字确认' : '危险命令 · 请确认',
      panelWidth: 460,
      widthRatio: '94%',
      maxHeightRatio: '80%',
      panelBase: COL_PANEL,
      panelDraggable: true,
      dialogOpacity: this.dialogOpacity,
      onClose: (): void => {
        // 关窗等同取消：绝不能「关掉就当作执行」
        this.onReject();
      },
      content: (): void => {
        this.body();
      },
    })
  }

  @Builder
  body() {
    Column({ space: SP_S }) {
      Row() {
        Text(this.ruleName.length > 0 ? this.ruleName : '命中危险规则')
          .fontSize(FONT_S)
          .fontColor(COL_RED)
          .layoutWeight(1)
        Text('本次已拦截 ' + this.blockedCount.toString() + ' 次')
          .fontSize(FONT_XS)
          .fontColor(COL_FG_DIM)
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      Text(this.why)
        .fontSize(FONT_XS)
        .fontColor(COL_FG)
        .width('100%')

      // 命令原文（可能很长：横向滚动，不折行更利于看清参数）
      Scroll() {
        Text(this.command.length > 0 ? this.command : '（命令行无法完整还原）')
          .fontSize(FONT_XS)
          .fontColor(COL_ACCENT)
          .width('100%')
      }
      .scrollable(ScrollDirection.Horizontal)
      .scrollBar(BarState.Auto)
      .width('100%')
      .backgroundColor('#33000000')
      .borderRadius(RAD_XS)
      .padding(SP_S)

      if (this.inexact) {
        Text('注意：这一行用过方向键 / 行编辑，本地还原的内容可能与远端实际命令不一致 —— '
          + '确认远端提示符上真的是这条命令。')
          .fontSize(FONT_XS)
          .fontColor(COL_FG_DIM)
          .width('100%')
      }

      if (this.isBlock()) {
        Text('要执行请逐字打出：' + this.ruleName)
          .fontSize(FONT_XS)
          .fontColor(COL_FG_DIM)
          .width('100%')
        TextInput({ text: this.typed, placeholder: this.ruleName })
          .height(36)
          .fontSize(FONT_XS)
          .backgroundColor('#33FFFFFF')
          .onChange((v: string): void => {
            this.typed = v;
          })
      }

      Row({ space: SP_S }) {
        Button('取消并清空该行')
          .type(BTN_TYPE)
          .height(32)
          .fontSize(FONT_XS)
          .layoutWeight(1)
          .backgroundColor(T_BTN_SECONDARY)
          .fontColor(COL_FG)
          .border({ width: 1, color: COL_BORDER })
          .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
          .onClick((): void => {
            this.onReject();
          })
        Button(this.isBlock() ? '确认执行' : '仍要执行')
          .type(BTN_TYPE)
          .height(32)
          .fontSize(FONT_XS)
          .layoutWeight(1)
          .backgroundColor(COL_RED)
          .fontColor(Color.White)
          .enabled(this.approved())
          .opacity(this.approved() ? 1 : 0.4)
          .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
          .onClick((): void => {
            if (this.approved()) {
              this.onApprove();
            }
          })
      }
      .width('100%')
    }
    .width('100%')
    .padding({ left: SP_M, right: SP_M, top: SP_M, bottom: SP_M })
    .alignItems(HorizontalAlign.Start)
  }
}
