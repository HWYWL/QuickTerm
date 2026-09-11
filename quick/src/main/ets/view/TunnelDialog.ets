// 隧道添加对话框（从 Index.ets 抽出）
// 表单字段经 @Link 双向绑定回父组件，启动/关闭走回调。
import { T_TEXT_PRIMARY, T_TEXT_SECONDARY, T_TEXT_MUTED, T_ACCENT, T_BTN_SECONDARY,
  T_BORDER_STRONG, T_BG_ELEVATED, FS_XS, FS_SM, FS_MD, RADIUS_SM, RADIUS_LG } from '../model/Theme';

const COL_FG: string = T_TEXT_PRIMARY;
const COL_FG_DIM: string = T_TEXT_MUTED;
const COL_ACCENT: string = T_ACCENT;
const COL_PANEL: string = T_BG_ELEVATED;

@Component
export struct TunnelDialog {
  @Link tunnelKind: string;
  @Link tunnelListen: string;
  @Link tunnelTarget: string;
  @Link tunnelName: string;
  @Link dialogOpacity: number;
  onClose: () => void = (): void => {};
  onSubmit: () => void = (): void => {};

  private panelBlur(hex: string): string {
    const a = Math.round(Math.min(100, Math.max(0, this.dialogOpacity)) * 2.55)
      .toString(16).padStart(2, '0');
    return '#' + a + hex.substring(1);
  }

  @Builder
  tunnelKindChip(kind: string, label: string, desc: string) {
    Column() {
      Text(label)
        .fontSize(FS_SM)
        .fontColor(this.tunnelKind === kind ? Color.White : COL_FG)
        .fontWeight(this.tunnelKind === kind ? FontWeight.Medium : FontWeight.Normal)
      Text(desc)
        .fontSize(FS_XS - 1)
        .fontColor(this.tunnelKind === kind ? '#ffffffcc' : COL_FG_DIM)
        .margin({ top: 2 })
    }
    .layoutWeight(1)
    .padding({ top: 8, bottom: 8, left: 6, right: 6 })
    .borderRadius(RADIUS_SM)
    .backgroundColor(this.tunnelKind === kind ? COL_ACCENT : '#33FFFFFF')
    .border({ width: 1, color: this.tunnelKind === kind ? COL_ACCENT : T_BORDER_STRONG })
    .onClick((): void => {
      this.tunnelKind = kind;
    })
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
      Column({ space: 12 }) {
        Row() {
          Text('添加隧道')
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

        Row({ space: 8 }) {
          Text('类型')
            .fontSize(FS_SM)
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
            .fontSize(FS_SM)
            .fontColor(T_TEXT_SECONDARY)
            .width('100%')
          TextInput({ text: this.tunnelListen, placeholder: this.tunnelKind === 'D' ? '例如 1080' : '例如 8080 或 0.0.0.0:8080' })
            .height(34)
            .borderRadius(RADIUS_SM)
            .backgroundColor('#33FFFFFF')
            .fontColor(COL_FG)
            .placeholderColor(COL_FG_DIM)
            .margin({ top: 4 })
            .onChange((v: string): void => {
              this.tunnelListen = v;
            })
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)

        if (this.tunnelKind !== 'D') {
          Column() {
            Text('目标地址')
              .fontSize(FS_SM)
              .fontColor(T_TEXT_SECONDARY)
              .width('100%')
            TextInput({ text: this.tunnelTarget, placeholder: '例如 localhost:80' })
              .height(34)
              .borderRadius(RADIUS_SM)
              .backgroundColor('#33FFFFFF')
              .fontColor(COL_FG)
              .placeholderColor(COL_FG_DIM)
              .margin({ top: 4 })
              .onChange((v: string): void => {
                this.tunnelTarget = v;
              })
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
        }

        Column() {
          Text('名称（可选）')
            .fontSize(FS_SM)
            .fontColor(T_TEXT_SECONDARY)
            .width('100%')
          TextInput({ text: this.tunnelName, placeholder: '例如 web-dev' })
            .height(34)
            .borderRadius(RADIUS_SM)
            .backgroundColor('#33FFFFFF')
            .fontColor(COL_FG)
            .placeholderColor(COL_FG_DIM)
            .margin({ top: 4 })
            .onChange((v: string): void => {
              this.tunnelName = v;
            })
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)

        Row({ space: 10 }) {
          Button('取消')
            .layoutWeight(1)
            .height(34)
            .fontSize(FS_SM)
            .backgroundColor(T_BTN_SECONDARY)
            .fontColor(COL_FG)
            .onClick((): void => {
              this.onClose();
            })
          Button('启动')
            .layoutWeight(1)
            .height(34)
            .fontSize(FS_SM)
            .backgroundColor(COL_ACCENT)
            .fontColor(Color.White)
            .onClick((): void => {
              this.onSubmit();
            })
          }
        .width('100%')
        .margin({ top: 4 })
      }
      .width(420)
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
