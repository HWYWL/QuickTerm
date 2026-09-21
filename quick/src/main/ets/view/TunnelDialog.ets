// 隧道添加对话框（从 Index.ets 抽出）
// 表单字段经 @Link 双向绑定回父组件，启动/关闭走回调。
import { T_TEXT_PRIMARY, T_TEXT_SECONDARY, T_TEXT_MUTED, T_ACCENT, T_BTN_SECONDARY,
  T_BORDER_STRONG, T_BG_ELEVATED, FONT_XS, RAD_XS, BTN_TYPE, SP_L, SP_M, SP_S, SP_XS } from '../model/Theme';
import { T_INPUT_BG } from '../model/Theme';
import { DialogShell } from './DialogShell';
import { INPUT_EDGE } from './InputEdge';

// 颜色别名一律以别名导入 token（export let + 实时绑定），随外观主题切换
import { T_TEXT_PRIMARY as COL_FG, T_TEXT_MUTED as COL_FG_DIM,
  T_ACCENT as COL_ACCENT, T_BG_ELEVATED as COL_PANEL } from '../model/Theme';

@Component
export struct TunnelDialog {
  @Link tunnelKind: string;
  @Link tunnelListen: string;
  @Link tunnelTarget: string;
  @Link tunnelName: string;
  @Link dialogOpacity: number;
  onClose: () => void = (): void => {};
  onSubmit: () => void = (): void => {};

  @Builder
  tunnelKindChip(kind: string, label: string, desc: string) {
    Column() {
      Text(label)
        .fontSize(FONT_XS)
        .fontColor(this.tunnelKind === kind ? Color.White : COL_FG)
        .fontWeight(this.tunnelKind === kind ? FontWeight.Medium : FontWeight.Normal)
      Text(desc)
        .fontSize(FONT_XS - 1)
        .fontColor(this.tunnelKind === kind ? '#ffffffcc' : COL_FG_DIM)
        .margin({ top: 2 })
    }
    .layoutWeight(1)
    .padding({ top: SP_S, bottom: SP_S, left: SP_S, right: SP_S })
    .borderRadius(RAD_XS)
    .backgroundColor(this.tunnelKind === kind ? COL_ACCENT : '#33FFFFFF')
    .border({ width: 1, color: this.tunnelKind === kind ? COL_ACCENT : T_BORDER_STRONG })
    .onClick((): void => {
      this.tunnelKind = kind;
    })
  }

  build() {
    DialogShell({
      title: '添加隧道',
      panelWidth: 420,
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
        Row({ space: SP_S }) {
          Text('类型')
            .fontSize(FONT_XS)
            .fontColor(T_TEXT_SECONDARY)
            .width(40)
          this.tunnelKindChip('L', '本地 -L', '转发到远端')
          this.tunnelKindChip('R', '远程 -R', '回连本地')
          this.tunnelKindChip('D', '动态 -D', 'SOCKS5')
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)

        Column() {
          Text('监听地址')
            .fontSize(FONT_XS)
            .fontColor(T_TEXT_SECONDARY)
            .width('100%')
          TextInput({ text: this.tunnelListen, placeholder: this.tunnelKind === 'D' ? '例如 1080' : '例如 8080 或 0.0.0.0:8080' })
            .height(34)
            .borderRadius(RAD_XS)
            .backgroundColor(T_INPUT_BG)
            .attributeModifier(INPUT_EDGE)
            .fontColor(COL_FG)
            .placeholderColor(COL_FG_DIM)
            .margin({ top: SP_XS })
            .onChange((v: string): void => {
              this.tunnelListen = v;
            })
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)

        if (this.tunnelKind !== 'D') {
          Column() {
            Text('目标地址')
              .fontSize(FONT_XS)
              .fontColor(T_TEXT_SECONDARY)
              .width('100%')
            TextInput({ text: this.tunnelTarget, placeholder: '例如 localhost:80' })
              .height(34)
              .borderRadius(RAD_XS)
              .backgroundColor(T_INPUT_BG)
              .attributeModifier(INPUT_EDGE)
              .fontColor(COL_FG)
              .placeholderColor(COL_FG_DIM)
              .margin({ top: SP_XS })
              .onChange((v: string): void => {
                this.tunnelTarget = v;
              })
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
        }

        Column() {
          Text('名称（可选）')
            .fontSize(FONT_XS)
            .fontColor(T_TEXT_SECONDARY)
            .width('100%')
          TextInput({ text: this.tunnelName, placeholder: '例如 web-dev' })
            .height(34)
            .borderRadius(RAD_XS)
            .backgroundColor(T_INPUT_BG)
            .attributeModifier(INPUT_EDGE)
            .fontColor(COL_FG)
            .placeholderColor(COL_FG_DIM)
            .margin({ top: SP_XS })
            .onChange((v: string): void => {
              this.tunnelName = v;
            })
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)

        Row({ space: SP_M }) {
          Button('取消')
            .type(BTN_TYPE)
            .layoutWeight(1)
            .height(34)
            .fontSize(FONT_XS)
            .backgroundColor(T_BTN_SECONDARY)
            .fontColor(COL_FG)
            .onClick((): void => {
              this.onClose();
            })
          Button('启动')
            .type(BTN_TYPE)
            .layoutWeight(1)
            .height(34)
            .fontSize(FONT_XS)
            .backgroundColor(COL_ACCENT)
            .fontColor(Color.White)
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
