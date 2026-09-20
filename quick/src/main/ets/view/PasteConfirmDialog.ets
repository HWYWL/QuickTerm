// 多行粘贴确认弹窗（从 Index.ets 抽出）
// 展示待粘贴内容并让用户确认，避免多行内容被误发到 shell。
//
// 外壳统一走 DialogShell（P2）。迁移前的三处问题：
//   1. 蒙层 Column 完全没有设底色 —— 终端内容直接透出、背后不压暗；
//   2. 自带一份 panelBlur 副本 + 手写蒙层与进场动效；
//   3. 代码块 Column 未指定 alignItems，ArkUI 默认居中，行尾的 '…' 被渲染到了中间。
import { T_TEXT_PRIMARY, T_TEXT_SECONDARY, T_TEXT_MUTED, T_BORDER_STRONG,
  T_ACCENT, T_BG_ELEVATED, T_TERM_BG, FONT_XS,
  RAD_XS, BTN_TYPE, SP_S, SP_M, SP_L, DIALOG_W_M } from '../model/Theme';
import { DialogShell } from './DialogShell';

@Component
export struct PasteConfirmDialog {
  @Prop text: string = '';
  // 弹窗面板不透明度（%），由 Index 传入
  @Prop dialogOpacity: number = 30;
  onConfirm: () => void = (): void => {};
  onCancel: () => void = (): void => {};

  build() {
    DialogShell({
      title: '粘贴多行内容',
      panelWidth: DIALOG_W_M,
      // 面板可拖动
      panelDraggable: true,
      dialogOpacity: this.dialogOpacity,
      onClose: (): void => {
        this.onCancel();
      },
      content: (): void => {
        this.body()
      },
    })
  }

  @Builder
  body() {
    Column({ space: SP_M }) {
      Text('即将发送 ' + (this.text.split('\r').length) + ' 行内容，多行粘贴可能触发远端执行多条命令。')
        .fontSize(FONT_XS)
        .fontColor(T_TEXT_SECONDARY)
      Column() {
        ForEach(this.text.split('\r').slice(0, 4), (line: string, i: number) => {
          Text((i + 1) + '  ' + (line.length > 0 ? line : '（空行）'))
            .fontSize(FONT_XS)
            .fontColor(T_TEXT_SECONDARY)
            .width('100%')
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }, (line: string, i: number): string => i + '|' + line)
        if (this.text.split('\r').length > 4) {
          Text('…')
            .fontSize(FONT_XS)
            .fontColor(T_TEXT_MUTED)
        }
      }
      .width('100%')
      .padding(SP_S)
      .borderRadius(RAD_XS)
      .backgroundColor(T_TERM_BG)
      .border({ width: 1, color: T_BORDER_STRONG })
      // 左对齐：行号与 '…' 应与首行起始位置对齐，而非居中
      .alignItems(HorizontalAlign.Start)
      Row({ space: SP_S }) {
        Button('取消')
          .type(BTN_TYPE)
          .layoutWeight(1)
          .height(32)
          .fontSize(FONT_XS)
          .backgroundColor(T_BG_ELEVATED)
          .fontColor(T_TEXT_PRIMARY)
          .onClick((): void => {
            this.onCancel();
          })
        Button('粘贴')
          .type(BTN_TYPE)
          .layoutWeight(1)
          .height(32)
          .fontSize(FONT_XS)
          .backgroundColor(T_ACCENT)
          .fontColor(Color.White)
          .onClick((): void => {
            this.onConfirm();
          })
      }
      .width('100%')
    }
    .width('100%')
    .padding(SP_L)
    .alignItems(HorizontalAlign.Start)
  }
}
