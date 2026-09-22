// 传输记录（从 Index.ets 抽出）
// 传输历史列表被「传输管理」弹窗和「设置-传输」分类共用，故单独成组件。
import { T_TEXT_PRIMARY, T_TEXT_MUTED, T_BTN_SECONDARY, T_BORDER_SUBTLE, T_SUCCESS, T_DANGER,
  FONT_XS, FONT_S, BTN_TYPE, SP_S, SP_M } from '../model/Theme';
import { TransferItem } from '../model/Types';
import { FormatUtil } from '../model/FormatUtil';

// 颜色别名一律以别名导入 token（export let + 实时绑定），随外观主题切换
import { T_TEXT_PRIMARY as COL_FG, T_TEXT_MUTED as COL_FG_DIM,
  T_BORDER_SUBTLE as COL_BORDER, T_SUCCESS as COL_GREEN,
  T_DANGER as COL_RED } from '../model/Theme';

/** 这条记录能不能重试：失败/取消，且记下了两端原始路径（老记录没有 → 不给按钮，避免猜错位置） */
export function transferRetryable(item: TransferItem): boolean {
  if (item.status === '已完成') {
    return false;
  }
  return item.src !== undefined && item.src.length > 0
    && item.dst !== undefined && item.dst.length > 0;
}

@Component
export struct TransferRow {
  item: TransferItem = { name: '', size: 0, time: '', status: '', path: '', dir: '' };
  onRetry: (item: TransferItem) => void = (): void => {};

  build() {
    Row() {
      Column() {
        Text(this.item.name)
          .fontSize(FONT_XS)
          .fontColor(COL_FG)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
        Text((this.item.dir === '上传' ? '↑ ' : '↓ ') + this.item.status +
          (this.item.size > 0 ? ' · ' + FormatUtil.fmtSize(this.item.size) : '') + ' · ' +
          this.item.time + (this.item.path.length > 0 ? ' · ' + this.item.path : ''))
          .fontSize(FONT_XS)
          .fontColor(COL_FG_DIM)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
          .margin({ top: 2 })
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
      // 失败/取消的记录：一键按原路径重来（不必回文件面板重新找一遍那个文件）
      if (transferRetryable(this.item)) {
        Text('重试')
          .fontSize(FONT_XS)
          .fontColor(COL_GREEN)
          .padding({ left: SP_S, right: SP_S, top: 2, bottom: 2 })
          .borderRadius(4)
          .border({ width: 1, color: COL_BORDER })
          .margin({ left: SP_S })
          .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
          .onClick((): void => {
            this.onRetry(this.item);
          })
      }
      Text(this.item.status === '已完成' ? '✓' : (this.item.status === '已取消' ? '⦸' : '✗'))
        .fontSize(14)
        .fontColor(this.item.status === '已完成' ? COL_GREEN : COL_RED)
        .margin({ left: SP_S })
    }
    .width('100%')
    .padding({ top: SP_S, bottom: SP_S, left: SP_M, right: SP_M })
    .border({ width: { bottom: 1 }, color: COL_BORDER })
    .alignItems(VerticalAlign.Center)
  }
}

@Component
export struct TransferHistoryBody {
  // @Prop：传输完成后记录会追加，需跟随父状态刷新
  @Prop transfers: TransferItem[] = [];
  onClear: () => void = (): void => {};
  /** 重试入口（由 Index 传入；不传则不留重试按钮） */
  onRetry: (item: TransferItem) => void = (): void => {};

  build() {
    Column() {
      Row() {
        Text('传输记录')
          .fontSize(FONT_S)
          .fontColor(COL_FG)
          .layoutWeight(1)
        Button('清空')
          .type(BTN_TYPE)
          .height(26)
          .fontSize(FONT_XS)
          .backgroundColor(T_BTN_SECONDARY)
          .fontColor(COL_RED)
          .border({ width: 1, color: COL_BORDER })
          .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
          .onClick((): void => {
            this.onClear();
          })
      }
      .width('100%')
      .padding({ left: SP_M, right: SP_M, top: SP_M, bottom: SP_M })
      .border({ width: { bottom: 1 }, color: COL_BORDER })
      .alignItems(VerticalAlign.Center)
      if (this.transfers.length === 0) {
        Text('暂无传输记录')
          .fontSize(FONT_XS)
          .fontColor(COL_FG_DIM)
          .width('100%')
          .textAlign(TextAlign.Center)
          .padding(30)
      } else {
        List() {
          ForEach(this.transfers, (t: TransferItem): void => {
            ListItem() {
              TransferRow({ item: t, onRetry: this.onRetry })
            }
          }, (t: TransferItem): string =>
            t.name + ':' + t.time + ':' + t.status + ':' + t.dir + ':' + t.path)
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
