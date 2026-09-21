// 高亮规则编辑弹窗（从 Index.ets 抽出）
// 表单字段（name/pattern/color/ignoreCase）经 @Link 写回父组件；保存/关闭走回调。
import { T_TEXT_PRIMARY, T_TEXT_SECONDARY, T_TEXT_MUTED, T_BTN_SECONDARY, T_ACCENT,
  T_BORDER_STRONG, T_BG_ELEVATED, FONT_XS, RAD_XS,
  SP_L, SP_M, SP_XS, SP_S, BTN_TYPE } from '../model/Theme';
import { T_INPUT_BG } from '../model/Theme';
import { DialogShell } from './DialogShell';
import { INPUT_EDGE } from './InputEdge';

// 颜色别名一律以别名导入 token（export let + 实时绑定），随外观主题切换
import { T_TEXT_PRIMARY as COL_FG, T_TEXT_MUTED as COL_FG_DIM,
  T_ACCENT as COL_ACCENT, T_BG_ELEVATED as COL_PANEL } from '../model/Theme';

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
    DialogShell({
      title: this.editId.length > 0 ? '编辑高亮规则' : '添加高亮规则',
      panelWidth: 400,
      widthRatio: '92%',
      panelBase: COL_PANEL,
      // 面板可拖动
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
  body() {
    Column({ space: SP_M }) {
        Column() {
          Text('规则名称')
            .fontSize(FONT_XS)
            .fontColor(T_TEXT_SECONDARY)
            .width('100%')
          TextInput({ text: this.name, placeholder: '例如：业务错误码' })
            .height(34)
            .borderRadius(RAD_XS)
            .backgroundColor(T_INPUT_BG)
            .attributeModifier(INPUT_EDGE)
            .fontColor(COL_FG)
            .placeholderColor(COL_FG_DIM)
            .margin({ top: SP_XS })
            .onChange((v: string): void => {
              this.name = v;
            })
          }
        .width('100%')
        .alignItems(HorizontalAlign.Start)

        Column() {
          Text('正则表达式')
            .fontSize(FONT_XS)
            .fontColor(T_TEXT_SECONDARY)
            .width('100%')
          TextInput({ text: this.pattern, placeholder: '例如：\\bERROR\\b' })
            .height(34)
            .borderRadius(RAD_XS)
            .backgroundColor(T_INPUT_BG)
            .attributeModifier(INPUT_EDGE)
            .fontColor(COL_FG)
            .placeholderColor(COL_FG_DIM)
            .margin({ top: SP_XS })
            .onChange((v: string): void => {
              this.pattern = v;
            })
          }
        .width('100%')
        .alignItems(HorizontalAlign.Start)

        Row() {
          Text('高亮颜色')
            .fontSize(FONT_XS)
            .fontColor(T_TEXT_SECONDARY)
            .layoutWeight(1)
          Row({ space: SP_S }) {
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
              .borderRadius(RAD_XS)
              .backgroundColor(T_INPUT_BG)
              .attributeModifier(INPUT_EDGE)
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
          Column({ space: SP_S }) {
            Text('系统预设颜色')
              .fontSize(FONT_XS)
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

            Row({ space: SP_S }) {
              Text('色相')
                .fontSize(FONT_XS)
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
          .padding(SP_M)
          .borderRadius(RAD_XS)
          .backgroundColor('#26262B')
          .border({ width: 1, color: T_BORDER_STRONG })
          }

        Row() {
          Text('忽略大小写')
            .fontSize(FONT_XS)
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

        Row({ space: SP_M }) {
          Button('取消')
            .type(BTN_TYPE)
            .layoutWeight(1)
            .height(34)
            .fontSize(FONT_XS)
            .backgroundColor(T_BTN_SECONDARY)
            .fontColor(COL_FG)
            .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
            .onClick((): void => {
              this.onClose();
            })
          Button('确定')
            .type(BTN_TYPE)
            .layoutWeight(1)
            .height(34)
            .fontSize(FONT_XS)
            .backgroundColor(COL_ACCENT)
            .fontColor(Color.White)
            .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
            .onClick((): void => {
              this.onSubmit();
            })
          }
        .width('100%')
        .margin({ top: SP_XS })
      }
    .width('100%')
    .padding({ left: SP_L, right: SP_L, bottom: SP_L, top: SP_M })
  }
}
