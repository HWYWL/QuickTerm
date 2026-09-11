// 传输管理弹窗（从 Index.ets 抽出）
// 进度数据由父组件传入（普通属性，打开期间由事件驱动刷新），动作走回调；
// 弹窗拖拽偏移是其私有状态，故留在组件内。
import { T_TEXT_PRIMARY, T_TEXT_SECONDARY, T_TEXT_MUTED, T_BORDER_SUBTLE, T_BORDER_STRONG,
  T_ACCENT, T_SUCCESS, T_DANGER, T_BTN_SECONDARY, FS_XS, FS_SM, FS_MD, RADIUS_SM, RADIUS_MD,
  T_BG_ELEVATED } from '../model/Theme';
import { TransferItem } from '../model/Types';
import { FormatUtil } from '../model/FormatUtil';
import { TransferRow } from './TransferHistory';

const COL_FG: string = T_TEXT_PRIMARY;
const COL_FG_DIM: string = T_TEXT_MUTED;
const COL_BORDER: string = T_BORDER_SUBTLE;
const COL_ACCENT: string = T_ACCENT;
const COL_GREEN: string = T_SUCCESS;
const COL_RED: string = T_DANGER;
const COL_PANEL: string = T_BG_ELEVATED;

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
  @Prop transferSpeed: string = '';
  @Prop transfers: TransferItem[] = [];
  @Link dialogOpacity: number;
  onClose: () => void = (): void => {};
  onCancelDownload: () => void = (): void => {};
  onCancelUpload: () => void = (): void => {};
  onTogglePauseDownload: () => void = (): void => {};
  onTogglePauseUpload: () => void = (): void => {};
  // 弹窗私有：标题栏拖拽偏移
  @State tmOffX: number = 0;
  @State tmOffY: number = 0;
  private tmDragStart: number[] = [0, 0];

  private panelBlur(hex: string): string {
    const a = Math.round(Math.min(100, Math.max(0, this.dialogOpacity)) * 2.55)
      .toString(16).padStart(2, '0');
    return '#' + a + hex.substring(1);
  }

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
    Stack({ alignContent: Alignment.Center }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor('#000000E6')
        .onClick((): void => {
          this.onClose(); // 仅关闭弹窗，传输继续
        })
      Column() {
        Row() {
          Text('传输管理')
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
        .padding({ left: 12, right: 8, top: 8, bottom: 6 })
        .border({ width: { bottom: 1 }, color: COL_BORDER })
        .alignItems(VerticalAlign.Center)
        .hoverEffect(HoverEffect.None)
        .gesture(PanGesture({ direction: PanDirection.All, distance: 3 })
          .onActionStart((_e: GestureEvent): void => {
            this.tmDragStart = [this.tmOffX, this.tmOffY];
          })
          .onActionUpdate((e: GestureEvent): void => {
            this.tmOffX = this.tmDragStart[0] + e.offsetX;
            this.tmOffY = this.tmDragStart[1] + e.offsetY;
          }))

        // 当前任务（下载 / 上传互斥进行）
        if (this.downloading) {
          Column({ space: 4 }) {
            Row({ space: 6 }) {
              Text('↓ ' + this.downloadName)
                .fontSize(FS_SM)
                .fontColor(COL_FG)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .layoutWeight(1)
              Text(this.transferSpeed.length > 0 ? this.transferSpeed : '--')
                .fontSize(FS_XS)
                .fontColor(T_ACCENT)
              Button(this.downloadPaused ? '继续' : '暂停')
                .height(24)
                .fontSize(FS_XS)
                .backgroundColor(T_BTN_SECONDARY)
                .fontColor(COL_ACCENT)
                .border({ width: 1, color: COL_BORDER })
                .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
                .onClick((): void => {
                  this.onTogglePauseDownload();
                })
              Button('取消')
                .height(24)
                .fontSize(FS_XS)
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
              .fontSize(FS_XS)
              .fontColor(COL_FG_DIM)
              .width('100%')
            }
          .width('100%')
          .padding({ left: 12, right: 12, top: 10 })
          .alignItems(HorizontalAlign.Start)
        } else if (this.uploading) {
          Column({ space: 4 }) {
            Row({ space: 6 }) {
              Text('↑ ' + this.uploadName)
                .fontSize(FS_SM)
                .fontColor(COL_FG)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .layoutWeight(1)
              Text(this.transferSpeed.length > 0 ? this.transferSpeed : '--')
                .fontSize(FS_XS)
                .fontColor(T_ACCENT)
              Button(this.uploadPaused ? '继续' : '暂停')
                .height(24)
                .fontSize(FS_XS)
                .backgroundColor(T_BTN_SECONDARY)
                .fontColor(COL_ACCENT)
                .border({ width: 1, color: COL_BORDER })
                .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
                .onClick((): void => {
                  this.onTogglePauseUpload();
                })
              Button('取消')
                .height(24)
                .fontSize(FS_XS)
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
              .fontSize(FS_XS)
              .fontColor(COL_FG_DIM)
              .width('100%')
            }
          .width('100%')
          .padding({ left: 12, right: 12, top: 10 })
          .alignItems(HorizontalAlign.Start)
        } else {
          Text('当前没有进行中的传输')
            .fontSize(FS_SM)
            .fontColor(COL_FG_DIM)
            .width('100%')
            .textAlign(TextAlign.Center)
            .padding({ top: 14, bottom: 8 })
          }

        // 传输记录（与文件模块 / 设置-下载一致）
        Text('传输记录')
          .fontSize(FS_SM)
          .fontColor(COL_FG_DIM)
          .width('100%')
          .padding({ left: 12, top: 10, bottom: 2 })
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
      .width(420)
      .constraintSize({ maxWidth: '92%', maxHeight: '80%' })
      .height(480)
      .backgroundColor(this.panelBlur(COL_PANEL))
      .backdropBlur(24)
      .borderRadius(RADIUS_SM)
      .border({ width: 1, color: T_BORDER_STRONG })
      .clip(true)
      // 标题栏拖拽偏移（相对居中位置）
      .translate({ x: this.tmOffX, y: this.tmOffY })
      .transition(TransitionEffect.scale({ x: 0.94, y: 0.94 })
        .combine(TransitionEffect.OPACITY)
        .animation({ duration: 230, curve: Curve.Friction }))
    }
    .width('100%')
    .height('100%')
  }
}
