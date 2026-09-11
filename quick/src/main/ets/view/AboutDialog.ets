// 关于弹窗（从 Index.ets 抽出）
// AboutContent 为纯展示块，关于弹窗与设置页「关于」分类共用；
// AboutDialog 只负责弹窗外壳（遮罩 + 卡片 + 关闭），背景色由父组件传入（依赖全局弹窗透明度）。
import { T_TEXT_PRIMARY, T_TEXT_MUTED, T_TEXT_SECONDARY, T_BORDER_STRONG, FS_SM, RADIUS_LG } from '../model/Theme';

@Component
export struct AboutContent {
  build() {
    Row() {
      // 应用 logo
      Column() {
        Image($r('app.media.layered_image'))
          .width(76)
          .height(76)
      }
      .justifyContent(FlexAlign.Center)
      Column() {
        Row() {
          Text('QuickShell')
            .fontSize(22)
            .fontWeight(FontWeight.Bold)
            .fontColor(T_TEXT_PRIMARY)
          Text('v1.0.0')
            .fontSize(FS_SM)
            .fontColor(T_TEXT_MUTED)
            .margin({ left: 8 })
        }
        .alignItems(VerticalAlign.Center)
        Text('📱 把 SSH 终端装进平板里！\n✨ Rust 内核轻量到飞起，连接稳如老狗\n🖥️ 多标签终端 / SFTP 文件管理 / 实时监控\n⚡ 密码秒连，摸鱼运维两不误～\n🧡 灵感来自于 FinalShell 和开源项目 meatshell，鸿蒙原味开发')
          .fontSize(FS_SM)
          .fontColor(T_TEXT_SECONDARY)
          .margin({ top: 8 })
          .lineHeight(20)
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      .margin({ left: 20 })
    }
    .alignItems(VerticalAlign.Center)
  }
}

@Component
export struct AboutDialog {
  // 卡片背景：由父组件按全局弹窗透明度预算好（this.panelBlur(COL_PANEL)）
  @Prop panelBg: string = '';
  onClose: () => void = (): void => {};

  build() {
    Stack({ alignContent: Alignment.Center }) {
      // 暗色遮罩
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor('#000000E6')
        .onClick((): void => {
          this.onClose();
        })
        .transition(TransitionEffect.OPACITY.animation({ duration: 200, curve: Curve.EaseInOut }))
      Stack() {
        Column() {
          AboutContent()
        }
        .width(520)
        .padding(24)
        .backgroundColor(this.panelBg)
        .backdropBlur(24)
        .borderRadius(RADIUS_LG)
        .border({ width: 1, color: T_BORDER_STRONG })
        .transition(TransitionEffect.scale({ x: 0.94, y: 0.94 })
          .combine(TransitionEffect.OPACITY)
          .animation({ duration: 230, curve: Curve.Friction }))
        // 卡片右上角关闭
        SymbolGlyph($r('sys.symbol.xmark'))
          .fontSize(14)
          .fontColor([T_TEXT_MUTED])
          .width(24)
          .height(24)
          .position({ x: 490, y: 6 })
          .onClick((): void => {
            this.onClose();
          })
      }
    }
    .width('100%')
    .height('100%')
  }
}
