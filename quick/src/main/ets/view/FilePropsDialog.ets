// 文件/目录属性弹窗（从 Index.ets 抽出）
// 只读展示：名称 / 类型 / 完整路径 / 大小 / 修改时间
// 外壳统一走 DialogShell（P2）：原先自带一份 panelBlur 副本 + 手写蒙层与进场动效
import { T_TEXT_PRIMARY, T_TEXT_MUTED, FONT_XS, SP_M, DIALOG_W_S, SP_S } from '../model/Theme';
import { SftpEntry } from '../model/Types';
import { FormatUtil } from '../model/FormatUtil';
import { DialogShell } from './DialogShell';

@Component
export struct FilePropsDialog {
  // 展示目标（打开时确定，无需响应式）
  entry: SftpEntry | null = null;
  path: string = '';
  // 弹窗面板不透明度（%），由 Index 传入
  @Prop dialogOpacity: number = 30;
  onClose: () => void = (): void => {};

  build() {
    DialogShell({
      title: '属性',
      panelWidth: DIALOG_W_S,
      // 面板可拖动
      panelDraggable: true,
      dialogOpacity: this.dialogOpacity,
      onClose: (): void => {
        this.onClose();
      },
      content: (): void => {
        this.body()
      },
    })
  }

  @Builder
  body() {
    Column() {
      this.propsRow('名称', this.entry ? this.entry.name : '')
      this.propsRow('类型', this.entry ? (this.entry.isDir ? '目录' : '文件') : '')
      this.propsRow('完整路径', this.entry ? FormatUtil.joinPath(this.path, this.entry.name) : '')
      this.propsRow('大小', this.entry ? (this.entry.isDir ? '-' : FormatUtil.fmtSize(this.entry.size)) : '')
      this.propsRow('修改时间', this.entry ? FormatUtil.fmtFullTime(this.entry.mtime) : '')
    }
    .width('100%')
    .padding(SP_M)
  }

  @Builder
  propsRow(label: string, value: string) {
    Row() {
      Text(label)
        .fontSize(FONT_XS)
        .fontColor(T_TEXT_MUTED)
        .width(72)
      Text(value)
        .fontSize(FONT_XS)
        .fontColor(T_TEXT_PRIMARY)
        .layoutWeight(1)
        .maxLines(2)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    .width('100%')
    .padding({ top: SP_S, bottom: SP_S })
    .alignItems(VerticalAlign.Top)
  }
}
