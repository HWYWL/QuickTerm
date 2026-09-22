// 传输管理弹窗（从 Index.ets 抽出）
// 进度数据由父组件传入（普通属性，打开期间由事件驱动刷新），动作走回调；
// 标题栏拖拽由 DialogShell 承担，组件内不再持有偏移状态。
import { T_TEXT_PRIMARY, T_TEXT_MUTED, T_BORDER_SUBTLE,
  T_ACCENT, T_SUCCESS, T_DANGER, T_BTN_SECONDARY, FONT_XS,
  T_BG_ELEVATED, BTN_TYPE, SP_M, SP_S, SP_XS, SP_L } from '../model/Theme';
import { TransferItem } from '../model/Types';
import { FormatUtil } from '../model/FormatUtil';
import { TransferRow } from './TransferHistory';
import { DialogShell } from './DialogShell';

// 颜色别名一律以别名导入 token（export let + 实时绑定），随外观主题切换
import { T_TEXT_PRIMARY as COL_FG, T_TEXT_MUTED as COL_FG_DIM,
  T_BORDER_SUBTLE as COL_BORDER, T_ACCENT as COL_ACCENT,
  T_SUCCESS as COL_GREEN, T_DANGER as COL_RED,
  T_BG_ELEVATED as COL_PANEL } from '../model/Theme';

@Component
export struct TransferManagerDialog {
  // 下载进度（@Prop：父侧由 native 事件驱动持续更新，普通属性不会同步刷新）
  @Prop downloading: boolean = false;
  @Prop downloadName: string = '';
  @Prop downloadDone: number = 0;
  @Prop downloadTotal: number = 0;
  @Prop downloadAcc: number = 0;
  // 传输控制：暂停态 + 目录传输的"已传文件数"（均由父组件按 transfer-event 驱动）
  @Prop downloadPaused: boolean = false;
  @Prop downloadDirTotal: number = 0;
  @Prop downloadDirDone: number = 0;
  // 上传进度
  @Prop uploading: boolean = false;
  @Prop uploadName: string = '';
  @Prop uploadDone: number = 0;
  @Prop uploadTotal: number = 0;
  @Prop uploadAcc: number = 0;
  @Prop uploadPaused: boolean = false;
  // 排队等待开始的数量（父侧队列长度驱动）：下载与上传都是「一次一个 + 队列」，
  // 不显示队列长度的话，用户连点几个文件后看不到任何反馈，会以为后面几个被丢了
  @Prop downloadQueued: number = 0;
  @Prop uploadQueued: number = 0;
  @Prop transferSpeed: string = '';
  @Prop transfers: TransferItem[] = [];
  @Link dialogOpacity: number;
  onClose: () => void = (): void => {};
  onCancelDownload: () => void = (): void => {};
  onCancelUpload: () => void = (): void => {};
  onTogglePauseDownload: () => void = (): void => {};
  onTogglePauseUpload: () => void = (): void => {};
  /** 重试某条传输记录（失败/取消项才有按钮，见 TransferRow） */
  onRetryItem: (item: TransferItem) => void = (): void => {};

  // 进度描述：百分比 · 已传/总量（目录传输再追加"已完成/总数 个文件"）
  private progressText(done: number, total: number, acc: number,
    dirDone: number, dirTotal: number): string {
    const pct = total > 0 ? Math.floor(done * 100 / total) + '% · ' : '';
    const size = FormatUtil.fmtSize(acc) + (total > 0 ? ' / ' + FormatUtil.fmtSize(total) : '');
    if (dirTotal > 0) {
      return pct + size + ' · ' + dirDone + '/' + dirTotal + ' 个文件';
    }
    return pct + size;
  }

  build() {
    DialogShell({
      title: '传输管理',
      panelWidth: 420,
      widthRatio: '92%',
      maxHeightRatio: '80%',
      panelFixedHeight: 480,
      panelBase: COL_PANEL,
      panelDraggable: true,
      dialogOpacity: this.dialogOpacity,
      onClose: (): void => {
        // 仅关闭弹窗，传输继续
        this.onClose();
      },
      content: (): void => {
        this.body();
      },
    })
  }

  @Builder
  body() {
    // 当前任务（下载 / 上传互斥进行）
    if (this.downloading) {
      Column({ space: SP_XS }) {
        Row({ space: SP_S }) {
          Text('↓ ' + this.downloadName)
            .fontSize(FONT_XS)
            .fontColor(COL_FG)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)
          Text(this.transferSpeed.length > 0 ? this.transferSpeed : '--')
            .fontSize(FONT_XS)
            .fontColor(T_ACCENT)
          Button(this.downloadPaused ? '继续' : '暂停')
            .type(BTN_TYPE)
            .height(24)
            .fontSize(FONT_XS)
            .backgroundColor(T_BTN_SECONDARY)
            .fontColor(COL_ACCENT)
            .border({ width: 1, color: COL_BORDER })
            .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
            .onClick((): void => {
              this.onTogglePauseDownload();
            })
          Button('取消')
            .type(BTN_TYPE)
            .height(24)
            .fontSize(FONT_XS)
            .backgroundColor(T_BTN_SECONDARY)
            .fontColor(COL_RED)
            .border({ width: 1, color: COL_BORDER })
            .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
            .onClick((): void => {
              this.onCancelDownload();
            })
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)
        Progress({ value: this.downloadTotal > 0 ? this.downloadDone : 0,
          total: this.downloadTotal > 0 ? this.downloadTotal : 100,
          type: ProgressType.Linear })
          .color(COL_ACCENT)
          .backgroundColor('#30333c')
          .width('100%')
          .height(12)
        Text(this.progressText(this.downloadDone, this.downloadTotal, this.downloadAcc,
          this.downloadDirDone, this.downloadDirTotal))
          .fontSize(FONT_XS)
          .fontColor(COL_FG_DIM)
          .width('100%')
        if (this.downloadQueued > 0) {
          Text('队列中还有 ' + this.downloadQueued.toString() + ' 个')
            .fontSize(FONT_XS)
            .fontColor(COL_FG_DIM)
            .width('100%')
        }
      }
      .width('100%')
      .padding({ left: SP_M, right: SP_M, top: SP_M })
      .alignItems(HorizontalAlign.Start)
    } else if (this.uploading) {
      Column({ space: SP_XS }) {
        Row({ space: SP_S }) {
          Text('↑ ' + this.uploadName)
            .fontSize(FONT_XS)
            .fontColor(COL_FG)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)
          Text(this.transferSpeed.length > 0 ? this.transferSpeed : '--')
            .fontSize(FONT_XS)
            .fontColor(T_ACCENT)
          Button(this.uploadPaused ? '继续' : '暂停')
            .type(BTN_TYPE)
            .height(24)
            .fontSize(FONT_XS)
            .backgroundColor(T_BTN_SECONDARY)
            .fontColor(COL_ACCENT)
            .border({ width: 1, color: COL_BORDER })
            .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
            .onClick((): void => {
              this.onTogglePauseUpload();
            })
          Button('取消')
            .type(BTN_TYPE)
            .height(24)
            .fontSize(FONT_XS)
            .backgroundColor(T_BTN_SECONDARY)
            .fontColor(COL_RED)
            .border({ width: 1, color: COL_BORDER })
            .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
            .onClick((): void => {
              this.onCancelUpload();
            })
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)
        Progress({ value: this.uploadTotal > 0 ? this.uploadDone : 0,
          total: this.uploadTotal > 0 ? this.uploadTotal : 100,
          type: ProgressType.Linear })
          .color(COL_ACCENT)
          .backgroundColor('#30333c')
          .width('100%')
          .height(12)
        Text(this.progressText(this.uploadDone, this.uploadTotal, this.uploadAcc, 0, 0))
          .fontSize(FONT_XS)
          .fontColor(COL_FG_DIM)
          .width('100%')
        if (this.uploadQueued > 0) {
          Text('队列中还有 ' + this.uploadQueued.toString() + ' 个')
            .fontSize(FONT_XS)
            .fontColor(COL_FG_DIM)
            .width('100%')
        }
      }
      .width('100%')
      .padding({ left: SP_M, right: SP_M, top: SP_M })
      .alignItems(HorizontalAlign.Start)
    } else {
      // 队列非空、但当前没有任务在跑：正常只在「等用户选保存位置」的这一小段里出现
      Text(this.downloadQueued + this.uploadQueued > 0
        ? '队列中 ' + (this.downloadQueued + this.uploadQueued).toString() + ' 个，等待开始'
        : '当前没有进行中的传输')
        .fontSize(FONT_XS)
        .fontColor(COL_FG_DIM)
        .width('100%')
        .textAlign(TextAlign.Center)
        .padding({ top: SP_L, bottom: SP_S })
    }

    // 传输记录（与文件模块 / 设置-下载一致）
    Text('传输记录')
      .fontSize(FONT_XS)
      .fontColor(COL_FG_DIM)
      .width('100%')
      .padding({ left: SP_M, top: SP_M, bottom: 2 })
    List() {
      ForEach(this.transfers, (t: TransferItem): void => {
        ListItem() {
          TransferRow({ item: t, onRetry: this.onRetryItem })
        }
      }, (t: TransferItem): string =>
        t.name + ':' + t.time + ':' + t.status + ':' + t.dir + ':' + t.path)
    }
    .width('100%')
    .layoutWeight(1)
    .scrollBar(BarState.Auto)
  }
}
