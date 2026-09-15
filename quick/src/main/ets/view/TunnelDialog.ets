// 隧道添加对话框（从 Index.ets 抽出）
// 表单字段经 @Link 双向绑定回父组件，启动/关闭走回调。
import { T_TEXT_PRIMARY, T_TEXT_SECONDARY, T_TEXT_MUTED, T_ACCENT, T_BTN_SECONDARY,
  T_BORDER_STRONG, T_BG_ELEVATED, FS_XS, FS_SM, FS_MD, RADIUS_SM, SP_L, SP_M } from '../model/Theme';
import { DialogShell } from './DialogShell';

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
    DialogShell({
      title: '添加隧道',
      panelWidth: 420,
      widthRatio: '92%',
      panelBase: COL_PANEL,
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
    Column({ space: 12 }) {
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
    .width('100%')
    .padding({ left: SP_L, right: SP_L, bottom: SP_L, top: SP_M })
  }
}
