/**
 * RDP 证书预检确认内容体（主机 / 风险项 / SHA256 指纹 / 主体 + 接受·拒绝）。
 * 由 pages/Index.ets 的 @Builder rdpCertBody 抽出（MVVM 整改 P4）。
 * 纯展示组件：只接收已格式化好的字符串，不接触 RdpCertProbe 原始结构。
 */

import { COL_FG } from '../model/remote/TerminalColors';
import { FONT_S, FONT_XS, SP_L, SP_S, SP_XL,
  T_ACCENT, T_BTN_SECONDARY, BTN_TYPE, T_TEXT_MUTED, T_TEXT_SECONDARY } from '../model/Theme';

@Component
export struct RdpCertBodyView {
  /** "host:port"，空串表示无预检结果 */
  @Prop hostPort: string;
  /** 风险项拼接文案，空串表示无风险 */
  @Prop riskText: string;
  /** SHA256 指纹 */
  @Prop fingerprint: string;
  /** 证书主体，空串表示未提供 */
  @Prop subject: string;

  /** 用户对证书的裁决（true = 接受） */
  onRespond: (accept: boolean) => void = (): void => {};

  build() {
    Column({ space: SP_L }) {
      Text('远程桌面证书验证')
        .fontSize(FONT_S)
        .fontWeight(FontWeight.Medium)
        .fontColor(COL_FG)
      Text(this.hostPort)
        .fontSize(FONT_XS)
        .fontColor(T_TEXT_SECONDARY)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
      if (this.riskText.length > 0) {
        Text('风险: ' + this.riskText)
          .fontSize(FONT_XS)
          .fontColor('#E5A50A')
          .width('100%')
          .textAlign(TextAlign.Center)
          .maxLines(3)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      Text('SHA256 指纹\n' + this.fingerprint)
        .fontSize(FONT_XS)
        .fontColor(T_TEXT_MUTED)
        .maxLines(8)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .width('100%')
        .textAlign(TextAlign.Center)
      if (this.subject.length > 0) {
        Text('证书主体: ' + this.subject)
          .fontSize(FONT_XS)
          .fontColor(T_TEXT_MUTED)
          .width('100%')
          .textAlign(TextAlign.Center)
          .maxLines(3)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      Row({ space: SP_S }) {
        Button('拒绝')
          .type(BTN_TYPE)
          .layoutWeight(1)
          .height(34)
          .fontSize(FONT_XS)
          .backgroundColor(T_BTN_SECONDARY)
          .fontColor(COL_FG)
          .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
          .onClick((): void => {
            this.onRespond(false);
          })
        Button('接受')
          .type(BTN_TYPE)
          .layoutWeight(1)
          .height(34)
          .fontSize(FONT_XS)
          .backgroundColor(T_ACCENT)
          .fontColor(Color.White)
          .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
          .onClick((): void => {
            this.onRespond(true);
          })
      }
      .width('100%')
    }
    .width('100%')
    .padding(SP_XL)
    .alignItems(HorizontalAlign.Center)
  }
}
