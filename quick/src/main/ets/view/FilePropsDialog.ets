// 文件/目录属性弹窗（从 Index.ets 抽出）
// 只读展示：名称 / 类型 / 完整路径 / 大小 / 修改时间
import { T_TEXT_PRIMARY, T_TEXT_MUTED, T_TEXT_SECONDARY, T_BORDER_STRONG, T_BORDER_SUBTLE,
  T_ACCENT, T_BG_ELEVATED, FS_SM, FS_MD, RADIUS_MD } from '../model/Theme';
import { SftpEntry } from '../model/Types';
import { FormatUtil } from '../model/FormatUtil';

const COL_FG: string = T_TEXT_PRIMARY;
const COL_FG_DIM: string = T_TEXT_MUTED;
const COL_ACCENT: string = T_ACCENT;
const COL_PANEL: string = T_BG_ELEVATED;
const COL_BORDER: string = T_BORDER_SUBTLE;

@Component
export struct FilePropsDialog {
  // 展示目标（打开时确定，无需响应式）
  entry: SftpEntry | null = null;
  path: string = '';
  @Link dialogOpacity: number;
  onClose: () => void = (): void => {};

  // 面板底色：按全局弹窗透明度合成 alpha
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
        .backgroundColor('#000000E6')
        .onClick((): void => {
          this.onClose();
        })
        .transition(TransitionEffect.OPACITY.animation({ duration: 200, curve: Curve.EaseInOut }))
      Column() {
        Row() {
          Text('属性')
            .fontSize(FS_MD)
            .fontColor(COL_FG)
            .fontWeight(FontWeight.Medium)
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
        .padding({ left: 14, right: 10, top: 10, bottom: 8 })
        .backgroundColor(this.panelBlur(COL_PANEL))
        .border({ width: { bottom: 1 }, color: COL_BORDER })

        Column() {
          this.propsRow('名称', this.entry ? this.entry.name : '')
          this.propsRow('类型', this.entry ? (this.entry.isDir ? '目录' : '文件') : '')
          this.propsRow('完整路径', this.entry ? FormatUtil.joinPath(this.path, this.entry.name) : '')
          this.propsRow('大小', this.entry ? (this.entry.isDir ? '-' : FormatUtil.fmtSize(this.entry.size)) : '')
          this.propsRow('修改时间', this.entry ? FormatUtil.fmtFullTime(this.entry.mtime) : '')
          }
        .width('100%')
        .padding(12)
      }
      .width(340)
      .backgroundColor(this.panelBlur(COL_PANEL))
      .backdropBlur(24)
      .borderRadius(RADIUS_MD)
      .border({ width: 1, color: T_BORDER_STRONG })
      .transition(TransitionEffect.scale({ x: 0.94, y: 0.94 })
        .combine(TransitionEffect.OPACITY)
        .animation({ duration: 230, curve: Curve.Friction }))
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  propsRow(label: string, value: string) {
    Row() {
      Text(label)
        .fontSize(FS_SM)
        .fontColor(COL_FG_DIM)
        .width(72)
      Text(value)
        .fontSize(FS_SM)
        .fontColor(COL_FG)
        .layoutWeight(1)
        .maxLines(2)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    .width('100%')
    .padding({ top: 6, bottom: 6 })
    .alignItems(VerticalAlign.Top)
  }
}
