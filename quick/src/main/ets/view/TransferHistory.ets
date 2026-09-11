// 传输记录（从 Index.ets 抽出）
// 传输历史列表被「传输管理」弹窗和「设置-传输」分类共用，故单独成组件。
import { T_TEXT_PRIMARY, T_TEXT_MUTED, T_BTN_SECONDARY, T_BORDER_SUBTLE, T_SUCCESS, T_DANGER,
  FS_XS, FS_SM, FS_MD } from '../model/Theme';
import { TransferItem } from '../model/Types';
import { FormatUtil } from '../model/FormatUtil';

const COL_FG: string = T_TEXT_PRIMARY;
const COL_FG_DIM: string = T_TEXT_MUTED;
const COL_BORDER: string = T_BORDER_SUBTLE;
const COL_GREEN: string = T_SUCCESS;
const COL_RED: string = T_DANGER;

@Component
export struct TransferRow {
  item: TransferItem = { name: '', size: 0, time: '', status: '', path: '', dir: '' };

  build() {
    Row() {
      Column() {
        Text(this.item.name)
          .fontSize(FS_SM)
          .fontColor(COL_FG)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
        Text((this.item.dir === '上传' ? '↑ ' : '↓ ') + this.item.status +
          (this.item.size > 0 ? ' · ' + FormatUtil.fmtSize(this.item.size) : '') + ' · ' +
          this.item.time + (this.item.path.length > 0 ? ' · ' + this.item.path : ''))
          .fontSize(FS_XS)
          .fontColor(COL_FG_DIM)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
          .margin({ top: 2 })
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
      Text(this.item.status === '已完成' ? '✓' : (this.item.status === '已取消' ? '⦸' : '✗'))
        .fontSize(14)
        .fontColor(this.item.status === '已完成' ? COL_GREEN : COL_RED)
        .margin({ left: 8 })
    }
    .width('100%')
    .padding({ top: 8, bottom: 8, left: 12, right: 12 })
    .border({ width: { bottom: 1 }, color: COL_BORDER })
    .alignItems(VerticalAlign.Center)
  }
}

@Component
export struct TransferHistoryBody {
  // @Prop：传输完成后记录会追加，需跟随父状态刷新
  @Prop transfers: TransferItem[] = [];
  onClear: () => void = (): void => {};

  build() {
    Column() {
      Row() {
        Text('传输记录')
          .fontSize(FS_MD)
          .fontColor(COL_FG)
          .layoutWeight(1)
        Button('清空')
          .height(26)
          .fontSize(FS_XS)
          .backgroundColor(T_BTN_SECONDARY)
          .fontColor(COL_RED)
          .border({ width: 1, color: COL_BORDER })
          .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
          .onClick((): void => {
            this.onClear();
          })
      }
      .width('100%')
      .padding({ left: 12, right: 12, top: 10, bottom: 10 })
      .border({ width: { bottom: 1 }, color: COL_BORDER })
      .alignItems(VerticalAlign.Center)
      if (this.transfers.length === 0) {
        Text('暂无传输记录')
          .fontSize(FS_SM)
          .fontColor(COL_FG_DIM)
          .width('100%')
          .textAlign(TextAlign.Center)
          .padding(30)
      } else {
        List() {
          ForEach(this.transfers, (t: TransferItem): void => {
            ListItem() {
              TransferRow({ item: t })
            }
          }, (t: TransferItem, i: number): string => i + ':' + t.name + ':' + t.time + ':' + t.status)
        }
        .width('100%')
        .layoutWeight(1)
        .scrollBar(BarState.Auto)
      }
    }
    .width('100%')
    .height('100%')
  }
}
