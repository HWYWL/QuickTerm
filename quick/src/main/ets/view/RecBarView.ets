/**
 * 录制状态条：任一会话在录制时常驻于标签栏下方。
 * 当前会话显示已录时长与停止入口；后台会话录制时给出计数提示
 * （否则切走标签后录制状态不可见）。
 * 由 pages/Index.ets 的 @Builder recBar 抽出（MVVM 整改 P3）。
 */

import { FONT_XS, RAD_XS, SP_M, SP_S, T_BG_ELEVATED, T_BORDER_SUBTLE,
  T_DANGER, T_TEXT_PRIMARY, T_TEXT_SECONDARY } from '../model/Theme';

@Component
export struct RecBarView {
  /** 当前活动标签是否在录制 */
  @Prop recording: boolean;
  /** 已录时长（仅活动标签在录制时有意义） */
  @Prop elapsed: string;
  /** 正在录制的会话数（后台录制提示用） */
  @Prop tabCount: number;
  /**
   * 录制文件的实时大小（每秒刷新）：活动标签在录时是它那个文件的大小，
   * 切到「后台录制中」分支时是全部在录文件之和。空串表示暂时取不到（文件刚建/老会话）。
   */
  @Prop sizeText: string = '';

  /** 停止当前会话录制（走既有流程：停止后自动弹出系统保存选择器） */
  onStop: () => void = (): void => {};
  /** 打开录制文件管理 */
  onOpenRecManager: () => void = (): void => {};

  build() {
    Row() {
      Circle({ width: 8, height: 8 })
        .fill(T_DANGER)
        .margin({ right: SP_S })
      Text(this.recording
        ? ('录制中 ' + this.elapsed + (this.sizeText.length > 0 ? ' · ' + this.sizeText : ''))
        : ('后台录制中 · ' + this.tabCount + ' 个会话'
          + (this.sizeText.length > 0 ? ' · ' + this.sizeText : '')))
        .fontSize(FONT_XS)
        .fontColor(T_TEXT_PRIMARY)
        .layoutWeight(1)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
      if (this.recording) {
        Text('停止')
          .fontSize(FONT_XS)
          .fontColor(T_DANGER)
          .padding({ left: SP_M, right: SP_M, top: 2, bottom: 2 })
          .borderRadius(RAD_XS)
          .border({ width: 1, color: T_DANGER })
          .onClick((): void => {
            this.onStop();
          })
      }
      Text('录制文件')
        .fontSize(FONT_XS)
        .fontColor(T_TEXT_SECONDARY)
        .padding({ left: SP_M, right: SP_M, top: 2, bottom: 2 })
        .margin({ left: SP_S })
        .borderRadius(RAD_XS)
        .border({ width: 1, color: T_BORDER_SUBTLE })
        .onClick((): void => {
          this.onOpenRecManager();
        })
    }
    .width('100%')
    .height(26)
    .padding({ left: SP_M, right: SP_S })
    .backgroundColor(T_BG_ELEVATED)
    .borderRadius(RAD_XS)
    .margin({ bottom: 2 })
    .alignItems(VerticalAlign.Center)
  }
}
