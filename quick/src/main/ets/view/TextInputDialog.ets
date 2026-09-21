// 通用单行文本输入弹窗（新建分组 / 重命名分组 / 标签重命名）
// 外壳（蒙层 + 面板 + 标题栏 + 进场动效 + 透明度合成）统一走 DialogShell（P2）
import { T_TEXT_PRIMARY, T_TEXT_SECONDARY, T_ACCENT, T_INPUT_BG, T_BTN_NEUTRAL,
  FONT_S, RAD_XS, BTN_TYPE, SP_S, SP_M, SP_L, DIALOG_W_S } from '../model/Theme';
import { DialogShell } from './DialogShell';
import { INPUT_EDGE } from './InputEdge';

@Component
export struct TextInputDialog {
  title: string = '';
  initial: string = '';
  placeholder: string = '';
  // 弹窗面板不透明度（%），由 Index 传入
  @Prop dialogOpacity: number = 30;
  onOk: (v: string) => void = (_v: string) => {};
  onCancel: () => void = () => {};

  @State text: string = '';

  aboutToAppear(): void {
    this.text = this.initial;
  }

  // 原实现在「确定按钮」和「回车提交」两处各写了一遍空值校验，合并为一处
  private submit(): void {
    const v = this.text.trim();
    if (v !== '') {
      this.onOk(v);
    }
  }

  build() {
    DialogShell({
      title: this.title,
      panelWidth: DIALOG_W_S,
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
      TextInput({ text: this.text, placeholder: this.placeholder })
        .width('100%')
        .height(38)
        .borderRadius(RAD_XS)
        .backgroundColor(T_INPUT_BG)
        .attributeModifier(INPUT_EDGE)
        .fontColor(T_TEXT_PRIMARY)
        .placeholderColor(T_TEXT_SECONDARY)
        .defaultFocus(true)
        .onChange((v: string): void => {
          this.text = v;
        })
        .onSubmit((_k: EnterKeyType, _e: SubmitEvent): void => {
          this.submit();
        })
      Row({ space: SP_S }) {
        Button('取消')
          .type(BTN_TYPE)
          .layoutWeight(1)
          .height(34)
          .fontSize(FONT_S)
          .backgroundColor(T_BTN_NEUTRAL)
          .fontColor(T_TEXT_PRIMARY)
          .onClick((): void => {
            this.onCancel();
          })
        Button('确定')
          .type(BTN_TYPE)
          .layoutWeight(1)
          .height(34)
          .fontSize(FONT_S)
          .backgroundColor(T_ACCENT)
          .fontColor(Color.White)
          .onClick((): void => {
            this.submit();
          })
      }
      .width('100%')
    }
    .padding(SP_L)
  }
}
