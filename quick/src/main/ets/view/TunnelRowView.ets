/**
 * 单条 SSH 隧道行（类型徽标 / 名称 / 状态 / 映射 / 错误信息）。
 * 由 pages/Index.ets 的 @Builder tunnelRow 抽出（MVVM 整改 P3）。
 * 只读展示组件：颜色与文案由 model/remote/TunnelProtocol.ets 的纯函数给出，组件自身无状态。
 */

import { TunnelInfo } from '../model/TermTab';
import { tunnelKindColorOf, tunnelStateColorOf, tunnelStateTextOf } from '../model/remote/TunnelProtocol';
import { COL_BORDER, COL_FG, COL_FG_DIM, COL_RED } from '../model/remote/TerminalColors';
import { FONT_S, FONT_XS, SP_M, SP_S } from '../model/Theme';

@Component
export struct TunnelRowView {
  @Prop tun: TunnelInfo;

  build() {
    Column() {
      Row() {
        Text(this.tun.kind)
          .fontSize(FONT_XS)
          .fontColor(Color.White)
          .fontWeight(FontWeight.Medium)
          .padding({ left: SP_S, right: SP_S, top: 2, bottom: 2 })
          .borderRadius(4)
          .backgroundColor(tunnelKindColorOf(this.tun.kind))
        Text(this.tun.name.length > 0 ? this.tun.name
          : `${this.tun.listen}:${this.tun.actualPort > 0 ? this.tun.actualPort : this.tun.listenPort}`)
          .fontSize(FONT_S)
          .fontColor(COL_FG)
          .margin({ left: SP_S })
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)
        Text(tunnelStateTextOf(this.tun.state))
          .fontSize(FONT_XS)
          .fontColor(tunnelStateColorOf(this.tun.state))
        }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      Row() {
        Text(`${this.tun.listen}:${this.tun.actualPort > 0 ? this.tun.actualPort : this.tun.listenPort} → ${this.tun.target}:${this.tun.targetPort}`)
          .fontSize(FONT_XS)
          .fontColor(COL_FG_DIM)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
      .width('100%')
      .margin({ top: 2, left: 26 })

      if (this.tun.msg.length > 0) {
        Text(this.tun.msg)
          .fontSize(FONT_XS)
          .fontColor(COL_RED)
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .margin({ top: 2, left: 26 })
      }
    }
    .width('100%')
    .padding({ left: SP_M, right: SP_M, top: 7, bottom: 7 })
    .alignItems(HorizontalAlign.Start)
    .border({ width: { bottom: 1 }, color: COL_BORDER })
  }
}
