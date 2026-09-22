/**
 * SFTP 面板顶部工具条：Files / 收藏 / Tunnels 三页切换 + 当前路径 +
 * 复制·粘贴·上一级·上传·传输记录·刷新·折叠。
 * 由 pages/Index.ets 的 @Builder pathToolbar 抽出（MVVM 整改 P4）。
 *
 * fileTab / sftpCollapsed 用 @Link：工具条是这两项状态的唯一写入方（点击切换），
 * 走回调上抛会让「谁负责改」变模糊。
 */

import { hilog } from '@kit.PerformanceAnalysisKit';
import { DOMAIN } from '../common/AppConstants';
import { COL_ACCENT, COL_BORDER, COL_FG, COL_FG_DIM } from '../model/remote/TerminalColors';
import { FONT_S, FONT_XS, RAD_XS, BTN_TYPE, SP_M, SP_S, SP_XS, T_BTN_SECONDARY } from '../model/Theme';

@Component
export struct SftpPathToolbar {
  /** 0 = Files，1 = 收藏，2 = Tunnels */
  @Link fileTab: number;
  /** 文件模块向下折叠 */
  @Link sftpCollapsed: boolean;
  @Prop sftpPath: string;
  /** 文件面板当前勾选数：为 0 时「下载所选」不可用（避免点了才发现没选东西） */
  @Prop selectedCount: number = 0;

  onCopySelected: () => void = (): void => {};
  onPaste: () => void = (): void => {};
  onGoUp: () => void = (): void => {};
  onUpload: () => void = (): void => {};
  onDownloadSelected: () => void = (): void => {};
  onOpenTransfers: () => void = (): void => {};
  onRefresh: () => void = (): void => {};

  build() {
    Row() {
      Text('Files')
        .fontSize(FONT_S)
        .fontColor(this.fileTab === 0 ? Color.White : COL_FG_DIM)
        .padding({ left: SP_M, right: SP_M, top: 5, bottom: 5 })
        .borderRadius(RAD_XS)
        .backgroundColor(this.fileTab === 0 ? COL_ACCENT : Color.Transparent)
        .hoverEffect(HoverEffect.None)
        .onClick((): void => {
          this.fileTab = 0;
        })
      Text('收藏')
        .fontSize(FONT_S)
        .fontColor(this.fileTab === 1 ? Color.White : COL_FG_DIM)
        .padding({ left: SP_M, right: SP_M, top: 5, bottom: 5 })
        .borderRadius(RAD_XS)
        .backgroundColor(this.fileTab === 1 ? COL_ACCENT : Color.Transparent)
        .margin({ left: SP_S })
        .hoverEffect(HoverEffect.None)
        .onClick((): void => {
          this.fileTab = 1;
        })
      Text('Tunnels')
        .fontSize(FONT_S)
        .fontColor(this.fileTab === 2 ? Color.White : COL_FG_DIM)
        .padding({ left: SP_M, right: SP_M, top: 5, bottom: 5 })
        .borderRadius(RAD_XS)
        .backgroundColor(this.fileTab === 2 ? COL_ACCENT : Color.Transparent)
        .margin({ left: SP_S })
        .hoverEffect(HoverEffect.None)
        .onClick((): void => {
          this.fileTab = 2;
        })
      Text(this.sftpPath)
        .fontSize(FONT_XS)
        .fontColor(COL_FG)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .layoutWeight(1)
        .margin({ left: SP_M })
      SymbolGlyph($r('sys.symbol.plus_square_on_square'))
        .fontSize(15)
        .fontColor([COL_FG_DIM])
        .width(30)
        .hoverEffect(HoverEffect.None)
        .onClick((): void => {
          this.onCopySelected();
        })
      Text('📋')
        .fontSize(14)
        .fontColor(COL_FG_DIM)
        .width(30)
        .textAlign(TextAlign.Center)
        .hoverEffect(HoverEffect.None)
        .onClick((): void => {
          this.onPaste();
        })
      Text('↑')
        .fontSize(15)
        .fontColor(COL_FG_DIM)
        .width(30)
        .textAlign(TextAlign.Center)
        .hoverEffect(HoverEffect.None)
        .onClick((): void => {
          this.onGoUp();
        })
      Button('上传')
        .type(BTN_TYPE)
        .height(28)
        .fontSize(FONT_XS)
        .backgroundColor(COL_ACCENT)
        .fontColor(Color.White)
        .margin({ left: 2 })
        .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
        .onClick((): void => {
          this.onUpload();
        })
      // 下载所选：把勾选的文件/目录整体**入队**（下载与上传一样串行，见 Index.downloadStartNext），
      // 连点多个文件也会排队而不是互相打断。按钮上带勾选数，未勾选时置灰。
      Button(this.selectedCount > 0 ? '下载(' + this.selectedCount + ')' : '下载')
        .type(BTN_TYPE)
        .height(28)
        .fontSize(FONT_XS)
        .backgroundColor(T_BTN_SECONDARY)
        .fontColor(this.selectedCount > 0 ? COL_ACCENT : COL_FG_DIM)
        .border({ width: 1, color: COL_BORDER })
        .enabled(this.selectedCount > 0)
        .margin({ left: SP_XS })
        .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
        .onClick((): void => {
          this.onDownloadSelected();
        })
      Button('记录')
        .type(BTN_TYPE)
        .height(28)
        .fontSize(FONT_XS)
        .backgroundColor(T_BTN_SECONDARY)
        .fontColor(COL_FG)
        .border({ width: 1, color: COL_BORDER })
        .margin({ left: SP_XS })
        .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
        .onClick((): void => {
          this.onOpenTransfers();
        })
      Button('刷新')
        .type(BTN_TYPE)
        .height(28)
        .fontSize(FONT_XS)
        .backgroundColor(T_BTN_SECONDARY)
        .fontColor(COL_FG)
        .border({ width: 1, color: COL_BORDER })
        .margin({ left: SP_XS })
        .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
        .onClick((): void => {
          this.onRefresh();
        })
      // 文件模块向下折叠（对齐快速连接/运行状态的折叠交互）
      SymbolGlyph($r('sys.symbol.arrow_down_to_line'))
        .fontSize(15)
        .fontColor([COL_FG_DIM])
        .width(28)
        .height(28)
        .borderRadius(RAD_XS)
        .margin({ left: SP_XS })
        .hoverEffect(HoverEffect.None)
        .onClick((): void => {
          this.sftpCollapsed = true;
          hilog.info(DOMAIN, 'quickcore', 'sftp panel collapse clicked');
        })
    }
    .width('100%')
    .height(40)
    .padding({ left: SP_S, right: SP_S })
    .backgroundColor(Color.Transparent) // 壁纸模式下透出蒙层
    .alignItems(VerticalAlign.Center)
    .border({ width: { bottom: 1 }, color: COL_BORDER })
  }
}
