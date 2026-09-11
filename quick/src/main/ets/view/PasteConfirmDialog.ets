// 多行粘贴确认弹窗（从 Index.ets 抽出）
// 展示待粘贴内容并让用户确认，避免多行内容被误发到 shell。
import { T_TEXT_PRIMARY, T_TEXT_SECONDARY, T_TEXT_MUTED, T_BORDER_SUBTLE, T_BORDER_STRONG,
  T_ACCENT, T_BTN_SECONDARY, FS_XS, FS_SM, FS_MD, RADIUS_SM, RADIUS_MD, RADIUS_LG,
  T_BG_ELEVATED, T_TERM_BG } from '../model/Theme';

const COL_FG: string = T_TEXT_PRIMARY;
const COL_FG_DIM: string = T_TEXT_MUTED;
const COL_BORDER: string = T_BORDER_SUBTLE;
const COL_ACCENT: string = T_ACCENT;
const COL_PANEL: string = T_BG_ELEVATED;

@Component
export struct PasteConfirmDialog {
  @Prop text: string = '';
  @Link dialogOpacity: number;
  onConfirm: () => void = (): void => {};
  onCancel: () => void = (): void => {};

  private panelBlur(hex: string): string {
    const a = Math.round(Math.min(100, Math.max(0, this.dialogOpacity)) * 2.55)
      .toString(16).padStart(2, '0');
    return '#' + a + hex.substring(1);
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      Column()
        .width('100%')
        .height('100%')
        .onClick((): void => {
          this.onCancel();
        })
      Column({ space: 12 }) {
        Text('粘贴多行内容')
          .fontSize(FS_MD + 2)
          .fontColor(COL_FG)
        Text('即将发送 ' + (this.text.split('\r').length) + ' 行内容，多行粘贴可能触发远端执行多条命令。')
          .fontSize(FS_SM)
          .fontColor(T_TEXT_SECONDARY)
        Column() {
          ForEach(this.text.split('\r').slice(0, 4), (line: string, i: number) => {
            Text((i + 1) + '  ' + (line.length > 0 ? line : '（空行）'))
              .fontSize(FS_XS)
              .fontColor(T_TEXT_SECONDARY)
              .width('100%')
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }, (line: string, i: number): string => i + '|' + line)
          if (this.text.split('\r').length > 4) {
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
              this.onCancel();
            })
          Button('粘贴')
            .layoutWeight(1)
            .height(32)
            .fontSize(FS_SM)
            .backgroundColor(COL_ACCENT)
            .fontColor(Color.White)
            .onClick((): void => {
              this.onConfirm();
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
}
