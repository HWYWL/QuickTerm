// 关于弹窗（从 Index.ets 抽出）
// AboutContent 为纯展示块，关于弹窗与设置页「关于」分类共用；
// AboutDialog 只负责弹窗外壳（遮罩 + 卡片 + 关闭）。
//
// P2 起外壳统一走 DialogShell：底色与不透明度由外壳按 dialogOpacity 合成，
// 父组件不再预先算好 panelBg 传进来（那是「在 Index 合成」的旧管线）。
import { T_TEXT_PRIMARY, T_TEXT_MUTED, T_TEXT_SECONDARY, FONT_XS, DIALOG_W_L, SP_S, SP_XL } from '../model/Theme';
import { DialogShell } from './DialogShell';
import { hitRegion } from './Pressable';
import { APP_VERSION } from '../model/Version';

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
          Text('QuickTerm')
            .fontSize(22)
            .fontWeight(FontWeight.Bold)
            .fontColor(T_TEXT_PRIMARY)
          Text('v' + APP_VERSION)
            .fontSize(FONT_XS)
            .fontColor(T_TEXT_MUTED)
            .margin({ left: SP_S })
        }
        .alignItems(VerticalAlign.Center)
        Text('📱 把 SSH 终端装进平板里！\n✨ Rust 内核轻量到飞起，连接稳如老狗\n🖥️ 多标签终端 / SFTP 文件管理 / 实时监控\n⚡ 密码秒连，摸鱼运维两不误～\n🧡 鸿蒙原生开发，为平板远程运维而生')
          .fontSize(FONT_XS)
          .fontColor(T_TEXT_SECONDARY)
          .margin({ top: SP_S })
          .lineHeight(20)
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      .margin({ left: SP_XL })
    }
    .alignItems(VerticalAlign.Center)
  }
}

@Component
export struct AboutDialog {
  // 弹窗面板不透明度（%），由 Index 传入
  @Prop dialogOpacity: number = 30;
  onClose: () => void = (): void => {};

  build() {
    // 原实现是一张无标题栏的纯卡片 + 右上角浮动的关闭图标，
    // 因此传 title: '' 让外壳不渲染标题栏，关闭图标放进 content 自行定位。
    DialogShell({
      title: '',
      panelWidth: DIALOG_W_L,
      // 关闭图标浮动在内容右上角（外壳无标题栏）：拖面板任意处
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
    Stack({ alignContent: Alignment.TopEnd }) {
      Column() {
        AboutContent()
      }
      .width('100%')
      .padding(SP_XL)
      // 卡片右上角关闭：原实现用 position 绝对定位（x:490,y:6），
      // 这里改用 Stack 右上角对齐，避免耦合卡片固定宽度
      SymbolGlyph($r('sys.symbol.xmark'))
        .fontSize(14)
        .fontColor([T_TEXT_MUTED])
        .width(24)
        .height(24)
        .margin({ top: SP_S, right: SP_S })
        // 视觉盒 24 → 热区 40
        .responseRegion(hitRegion(24, 8, 8))
        .clickEffect({ level: ClickEffectLevel.LIGHT })
        .onClick((): void => {
          this.onClose();
        })
    }
    .width('100%')
  }
}
