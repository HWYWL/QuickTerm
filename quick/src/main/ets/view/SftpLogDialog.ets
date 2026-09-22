/**
 * SFTP 操作日志（tail 视图）。
 *
 * 记录的是这个 SFTP 通道上发生的事：列目录 / 新建 / 重命名 / 移动 / 删除 / 写文件 / 传输收尾。
 * 用途很具体：出现「点了没反应」「文件没删掉」「传完了目录里没看到」这类问题时，用户手上
 * 只有一句 toast 和结果画面，中间过程全在 hilog 里 —— 而设备上取不到 hilog。这里把那几分钟
 * 的流水摆在眼前。
 *
 * **最新的行在最上面**（新→旧）：这既省掉「打开就滚到底、新行还要跟着滚」的滚动手势，
 * 也让「刚才那一下到底发出去了没有」一眼可见。
 */
import { T_TEXT_PRIMARY, T_TEXT_MUTED, T_BORDER_SUBTLE, T_ACCENT,
  T_BG_ELEVATED, T_BTN_SECONDARY, FONT_XS, BTN_TYPE, SP_L, SP_M, SP_S, SP_XS, RAD_XS } from '../model/Theme';
import { DialogShell } from './DialogShell';

import { T_TEXT_PRIMARY as COL_FG, T_TEXT_MUTED as COL_FG_DIM,
  T_BORDER_SUBTLE as COL_BORDER, T_ACCENT as COL_ACCENT,
  T_BG_ELEVATED as COL_PANEL } from '../model/Theme';

@Component
export struct SftpLogDialog {
  @Link dialogOpacity: number;
  /** 日志行（时间升序）；渲染时倒序展示 */
  @Prop lines: string[] = [];

  onClear: () => void = (): void => {};
  onCopy: () => void = (): void => {};
  onClose: () => void = (): void => {};

  /** 新 → 旧：tail 视图先看最新那几行 */
  private recent(): string[] {
    const out: string[] = [];
    for (let i = this.lines.length - 1; i >= 0; i--) {
      out.push(this.lines[i]);
    }
    return out;
  }

  build() {
    DialogShell({
      title: 'SFTP 日志',
      panelWidth: 460,
      widthRatio: '94%',
      maxHeightRatio: '80%',
      panelFixedHeight: 480,
      panelBase: COL_PANEL,
      panelDraggable: true,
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
    Column({ space: SP_S }) {
      Row({ space: SP_S }) {
        Text(this.lines.length > 0 ? '共 ' + this.lines.length + ' 行（最新在上）' : '暂无记录')
          .fontSize(FONT_XS)
          .fontColor(COL_FG_DIM)
          .layoutWeight(1)
        Button('复制')
          .type(BTN_TYPE)
          .height(26)
          .fontSize(FONT_XS)
          .backgroundColor(T_BTN_SECONDARY)
          .fontColor(COL_ACCENT)
          .border({ width: 1, color: COL_BORDER })
          .enabled(this.lines.length > 0)
          .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
          .onClick((): void => {
            this.onCopy();
          })
        Button('清空')
          .type(BTN_TYPE)
          .height(26)
          .fontSize(FONT_XS)
          .backgroundColor(T_BTN_SECONDARY)
          .fontColor(COL_FG)
          .border({ width: 1, color: COL_BORDER })
          .enabled(this.lines.length > 0)
          .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
          .onClick((): void => {
            this.onClear();
          })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      Text('→ 下发　✓ 成功　✗ 失败。列目录 / 新建 / 重命名 / 移动 / 删除 / 写文件与传输收尾都在这里。')
        .fontSize(FONT_XS)
        .fontColor(COL_FG_DIM)
        .width('100%')

      List() {
        ForEach(this.recent(), (line: string, idx: number): void => {
          ListItem() {
            Text(line)
              .fontSize(FONT_XS)
              .fontColor(COL_FG)
              .width('100%')
              .textAlign(TextAlign.Start)
          }
          .width('100%')
        }, (line: string, idx: number): string => idx.toString() + '_' + line)
      }
      .width('100%')
      .layoutWeight(1)
      .scrollBar(BarState.Auto)
      .backgroundColor('#33000000')
      .borderRadius(RAD_XS)
      .padding(SP_S)

      Button('关闭')
        .type(BTN_TYPE)
        .height(30)
        .width('100%')
        .fontSize(FONT_XS)
        .backgroundColor(T_BTN_SECONDARY)
        .fontColor(COL_FG)
        .border({ width: 1, color: COL_BORDER })
        .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
        .onClick((): void => {
          this.onClose();
        })
    }
    .width('100%')
    .padding({ left: SP_M, right: SP_M, top: SP_M, bottom: SP_M })
    .alignItems(HorizontalAlign.Start)
  }
}
