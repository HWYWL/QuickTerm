/**
 * ZMODEM 传输进度弹窗（终端内 rz / sz）。
 *
 * 只在有一次 ZMODEM 传输在跑（或正等用户决定）时出现，完成/失败/取消后由父组件收起。
 * 与「传输管理」弹窗的区别：那条路是应用发起的 SFTP，这条路是**远端命令行**发起的
 * （用户敲了 sz/rz），所以文案按「远端 ↔ 本机」来写，避免用户以为是自己在传文件。
 *
 * 收尾入口只有两个：右上角 × 与「中止」按钮；蒙层点击被刻意禁用（原因见 build()）。
 */
import { T_TEXT_PRIMARY, T_TEXT_MUTED, T_BORDER_SUBTLE, T_ACCENT, T_DANGER, T_BTN_SECONDARY,
  FONT_XS, FONT_S, BTN_TYPE, SP_M, SP_S } from '../model/Theme';
import { T_BG_ELEVATED } from '../model/Theme';
import { DialogShell } from './DialogShell';

import { T_TEXT_PRIMARY as COL_FG, T_TEXT_MUTED as COL_FG_DIM,
  T_BORDER_SUBTLE as COL_BORDER, T_DANGER as COL_RED, T_BG_ELEVATED as COL_PANEL } from '../model/Theme';

@Component
export struct ZmodemDialog {
  @Link dialogOpacity: number;
  /**
   * 'download'（远端 sz → 本机收）| 'upload'（远端 rz → 本机发）。
   * 注意：属性名**不能叫 direction** —— ArkUI 组件自带同名内建属性（布局方向），
   * 重名会被编译器判为「与基类 CustomComponent 的同名属性不兼容」。
   */
  @Prop flow: string = 'download';
  /** 进度/状态行：文件名 + 百分比，由父组件按原生事件刷新 */
  @Prop text: string = '';
  onCancel: () => void = (): void => {};

  build() {
    DialogShell({
      title: this.flow === 'upload' ? 'ZMODEM 发送' : 'ZMODEM 接收',
      panelWidth: 420,
      widthRatio: '92%',
      maxHeightRatio: '60%',
      panelFixedHeight: 200,
      panelBase: COL_PANEL,
      panelDraggable: true,
      // 蒙层点击**不许关窗**：这个窗口是本次传输唯一的收尾入口。窗口先消失、传输还在跑，
      // 用户就再没有中止的地方了 —— 真机上撞过一次：蒙层误触关窗 → 远端 rz 仍占着终端
      // （rz 把 tty 切进了 raw 模式），之后敲什么都不响应。
      maskClosable: false,
      dialogOpacity: this.dialogOpacity,
      onClose: (): void => {
        // × 与「中止」走同一条路：中止传输，由父组件发协议中止并复位远端终端
        this.onCancel();
      },
      content: (): void => {
        this.body();
      },
    })
  }

  @Builder
  body() {
    Column({ space: SP_S }) {
      Text(this.flow === 'upload'
        ? '远端执行了 rz，正在把你的文件发送过去。'
        : '远端执行了 sz，正在把文件接收下来。')
        .fontSize(FONT_XS)
        .fontColor(COL_FG_DIM)
        .width('100%')
      Text(this.text.length > 0 ? this.text : '准备中…')
        .fontSize(FONT_S)
        .fontColor(COL_FG)
        .maxLines(2)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .width('100%')
      Row() {
        Text('传输期间终端输入归协议使用；× 与「中止」都会结束传输并复位远端终端。')
          .fontSize(FONT_XS)
          .fontColor(COL_FG_DIM)
          .layoutWeight(1)
        Button('中止')
          .type(BTN_TYPE)
          .height(26)
          .fontSize(FONT_XS)
          .backgroundColor(T_BTN_SECONDARY)
          .fontColor(COL_RED)
          .border({ width: 1, color: COL_BORDER })
          .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
          .onClick((): void => {
            this.onCancel();
          })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
    }
    .width('100%')
    .padding({ left: SP_M, right: SP_M, top: SP_M })
    .alignItems(HorizontalAlign.Start)
  }
}
