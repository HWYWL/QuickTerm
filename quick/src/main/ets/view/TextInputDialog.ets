// 通用单行文本输入弹窗（新建分组 / 重命名分组 / 标签重命名）
import { T_BG_PANEL, T_BORDER_SUBTLE, T_TEXT_PRIMARY, T_TEXT_SECONDARY, T_ACCENT,
  FS_MD, RADIUS_LG } from '../model/Theme';

@Component
export struct TextInputDialog {
  title: string = '';
  initial: string = '';
  placeholder: string = '';
  onOk: (v: string) => void = (_v: string) => {};
  onCancel: () => void = () => {};

  @State text: string = '';

  aboutToAppear(): void {
    this.text = this.initial;
  }

  build() {
    Stack() {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor('#00000080')
        .onClick((): void => {
          this.onCancel();
        })
      Column({ space: 12 }) {
        Text(this.title)
          .fontSize(FS_MD + 2)
          .fontColor(T_TEXT_PRIMARY)
          .width('100%')
        TextInput({ text: this.text, placeholder: this.placeholder })
          .width('100%')
          .height(38)
          .borderRadius(6)
          .backgroundColor('#1b1d23')
          .fontColor(T_TEXT_PRIMARY)
          .placeholderColor(T_TEXT_SECONDARY)
          .defaultFocus(true)
          .onChange((v: string): void => {
            this.text = v;
          })
          .onSubmit((_k: EnterKeyType, _e: SubmitEvent): void => {
            if (this.text.trim() !== '') {
              this.onOk(this.text.trim());
            }
          })
        Row({ space: 10 }) {
          Button('取消')
            .layoutWeight(1)
            .height(34)
            .fontSize(FS_MD)
            .backgroundColor('#30333c')
            .fontColor(T_TEXT_PRIMARY)
            .onClick((): void => {
              this.onCancel();
            })
          Button('确定')
            .layoutWeight(1)
            .height(34)
            .fontSize(FS_MD)
            .backgroundColor(T_ACCENT)
            .fontColor(Color.White)
            .onClick((): void => {
              if (this.text.trim() !== '') {
                this.onOk(this.text.trim());
              }
            })
        }
        .width('100%')
      }
      .padding(18)
      .width('80%')
      .backgroundColor(T_BG_PANEL)
      .borderRadius(RADIUS_LG)
      .border({ width: 1, color: T_BORDER_SUBTLE })
      .transition(TransitionEffect.scale({ x: 0.94, y: 0.94 })
        .combine(TransitionEffect.OPACITY)
        .animation({ duration: 230, curve: Curve.Friction }))
    }
    .width('100%')
    .height('100%')
    .alignContent(Alignment.Center)
  }
}
