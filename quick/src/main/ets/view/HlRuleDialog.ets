// 高亮规则编辑弹窗（从 Index.ets 抽出）
// 表单字段（name/pattern/color/ignoreCase）经 @Link 写回父组件；保存/关闭走回调。
import { T_TEXT_PRIMARY, T_TEXT_SECONDARY, T_TEXT_MUTED, T_BTN_SECONDARY, T_ACCENT,
  T_BORDER_SUBTLE, T_BORDER_STRONG, T_BG_ELEVATED, FS_XS, FS_SM, FS_MD, RADIUS_SM, RADIUS_LG } from '../model/Theme';

const COL_FG: string = T_TEXT_PRIMARY;
const COL_FG_DIM: string = T_TEXT_MUTED;
const COL_ACCENT: string = T_ACCENT;
const COL_PANEL: string = T_BG_ELEVATED;

@Component
export struct HlRuleDialog {
  @Prop editId: string = '';
  @Link name: string;
  @Link pattern: string;
  @Link color: string;
  @Link ignoreCase: boolean;
  @Link dialogOpacity: number;
  @State showPicker: boolean = false;
  @State hue: number = 0;
  private presets: string[] = [
    '#FFB3BA', '#FFDFBA', '#FFFFBA', '#BAFFC9', '#BAE1FF', '#D5BAFF', '#E2E2E2', '#FFFFFF',
    '#FF5555', '#FF7B72', '#FF6E6E', '#E50000', '#D29922', '#E5C07B', '#F1FA8C', '#E5E500',
    '#3FB950', '#50FA7B', '#00D900', '#58A6FF', '#79C0FF', '#BD93F9', '#FF79C6', '#BC8CFF',
    '#8B949E', '#C9D1D9', '#93A1A1', '#6E7681', '#39C5CF', '#8FBCBB', '#1F6FEB', '#000000',
  ];
  onSubmit: () => void = (): void => {};
  onClose: () => void = (): void => {};

  private panelBlur(hex: string): string {
    const a = Math.round(Math.min(100, Math.max(0, this.dialogOpacity)) * 2.55)
      .toString(16).padStart(2, '0');
    return '#' + a + hex.substring(1);
  }

  private hslToHex(h: number, s: number, l: number): string {
    const a = s * Math.min(l, 1 - l);
    const f = (n: number): number => {
      const k = (n + h / 30) % 12;
      return Math.round(255 * (l - a * Math.max(-1, Math.min(k - 3, 9 - k, 1))));
    };
    return '#' + [f(0), f(8), f(4)].map((x: number): string =>
      Math.round(x).toString(16).padStart(2, '0')).join('');
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor('#000000E6')
        .onClick((): void => {
          this.onClose();
        })
        .transition(TransitionEffect.OPACITY.animation({ duration: 200, curve: Curve.EaseInOut }))
      Column({ space: 12 }) {
        Row() {
          Text(this.editId.length > 0 ? '编辑高亮规则' : '添加高亮规则')
            .fontSize(FS_MD)
            .fontWeight(FontWeight.Medium)
            .fontColor(COL_FG)
            .layoutWeight(1)
          SymbolGlyph($r('sys.symbol.xmark'))
            .fontSize(14)
            .fontColor([COL_FG_DIM])
            .width(24)
            .height(24)
            .onClick((): void => {
              this.onClose();
            })
          }
        .width('100%')
        .alignItems(VerticalAlign.Center)

        Column() {
          Text('规则名称')
            .fontSize(FS_SM)
            .fontColor(T_TEXT_SECONDARY)
            .width('100%')
          TextInput({ text: this.name, placeholder: '例如：业务错误码' })
            .height(34)
            .borderRadius(RADIUS_SM)
            .backgroundColor('#33FFFFFF')
            .fontColor(COL_FG)
            .placeholderColor(COL_FG_DIM)
            .margin({ top: 4 })
            .onChange((v: string): void => {
              this.name = v;
            })
          }
        .width('100%')
        .alignItems(HorizontalAlign.Start)

        Column() {
          Text('正则表达式')
            .fontSize(FS_SM)
            .fontColor(T_TEXT_SECONDARY)
            .width('100%')
          TextInput({ text: this.pattern, placeholder: '例如：\\bERROR\\b' })
            .height(34)
            .borderRadius(RADIUS_SM)
            .backgroundColor('#33FFFFFF')
            .fontColor(COL_FG)
            .placeholderColor(COL_FG_DIM)
            .margin({ top: 4 })
            .onChange((v: string): void => {
              this.pattern = v;
            })
          }
        .width('100%')
        .alignItems(HorizontalAlign.Start)

        Row() {
          Text('高亮颜色')
            .fontSize(FS_SM)
            .fontColor(T_TEXT_SECONDARY)
            .layoutWeight(1)
          Row({ space: 6 }) {
            Row()
              .width(20)
              .height(20)
              .borderRadius(4)
              .backgroundColor(this.color)
              .border({ width: 1, color: T_BORDER_STRONG })
              .onClick((): void => {
                this.showPicker = !this.showPicker;
              })
            TextInput({ text: this.color })
              .width(90)
              .height(30)
              .borderRadius(RADIUS_SM)
              .backgroundColor('#33FFFFFF')
              .fontColor(COL_FG)
              .onChange((v: string): void => {
                const v2 = v.startsWith('#') ? v : '#' + v;
                if (/^#[0-9a-fA-F]{6}$/.test(v2)) {
                  this.color = v2;
                  }
              })
            }
          .alignItems(VerticalAlign.Center)
          }
        .width('100%')
        .alignItems(VerticalAlign.Center)

        // 颜色选择器（点击色块展开）：预设色板 + 色相滑块 + Hex 输入
        if (this.showPicker) {
          Column({ space: 8 }) {
            Text('系统预设颜色')
              .fontSize(FS_XS)
              .fontColor(COL_FG_DIM)
              .width('100%')
            Grid() {
              ForEach(this.presets, (c: string): void => {
                GridItem() {
                  Row()
                    .height(22)
                    .borderRadius(4)
                    .backgroundColor(c)
                    .border({ width: this.color === c ? 2 : 0.5,
                      color: this.color === c ? Color.White : '#4a4e59' })
                    .onClick((): void => {
                      this.color = c;
                    })
                  }
              }, (c: string): string => c)
              }
            .columnsTemplate('1fr 1fr 1fr 1fr 1fr 1fr 1fr 1fr')
            .columnsGap(6)
            .rowsGap(6)
            .height(96)

            Row({ space: 8 }) {
              Text('色相')
                .fontSize(FS_XS)
                .fontColor(COL_FG_DIM)
                .width(30)
              Slider({ value: this.hue, min: 0, max: 360, step: 1 })
                .layoutWeight(1)
                .trackColor('#30333c')
                .selectedColor(Color.Transparent)
                .blockColor(Color.White)
                .linearGradient({
                  angle: 90,
                  colors: [['#FF0000', 0], ['#FFFF00', 0.17], ['#00FF00', 0.33], ['#00FFFF', 0.5],
                    ['#0000FF', 0.67], ['#FF00FF', 0.83], ['#FF0000', 1]]
                })
                .onChange((v: number): void => {
                  this.color = this.hslToHex(v, 0.72, 0.55);
                })
              }
            .width('100%')
            .alignItems(VerticalAlign.Center)
            }
          .width('100%')
          .padding(10)
          .borderRadius(RADIUS_SM)
          .backgroundColor('#26262B')
          .border({ width: 1, color: T_BORDER_STRONG })
          }

        Row() {
          Text('忽略大小写')
            .fontSize(FS_SM)
            .fontColor(T_TEXT_SECONDARY)
            .layoutWeight(1)
          Toggle({ type: ToggleType.Switch, isOn: this.ignoreCase })
            .selectedColor(COL_ACCENT)
            .onChange((isOn: boolean): void => {
              this.ignoreCase = isOn;
            })
          }
        .width('100%')
        .alignItems(VerticalAlign.Center)

        Row({ space: 10 }) {
          Button('取消')
            .layoutWeight(1)
            .height(34)
            .fontSize(FS_SM)
            .backgroundColor(T_BTN_SECONDARY)
            .fontColor(COL_FG)
            .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
            .onClick((): void => {
              this.onClose();
            })
          Button('确定')
            .layoutWeight(1)
            .height(34)
            .fontSize(FS_SM)
            .backgroundColor(COL_ACCENT)
            .fontColor(Color.White)
            .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
            .onClick((): void => {
              this.onSubmit();
            })
          }
        .width('100%')
        .margin({ top: 4 })
      }
      .width(400)
      .constraintSize({ maxWidth: '92%' })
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
