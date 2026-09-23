// 触屏按键栏的键位选择弹窗（插件中心 →「触屏按键栏」→「打开」）。
//
// 为什么单独一个弹窗：按键栏的**开关**是插件（插件中心里一拨即可），而「显示哪些键」
// 是 model/KeyBar.ets 里 KEYBAR_KEYS 全部 63 项的逐个勾选 —— 塞不进插件方块的尺寸，
// 也不该占设置页一个分类。
// 改完即时生效（按键栏直接从同一份 csv 渲染），关掉弹窗即落盘。
//
// 布局：说明一行 + 候选键网格（勾选态用强调色描边表达，与插件中心同一套语言）+ 底部操作。
import { FONT_XS, FONT_S, RAD_S, RAD_M, SP_XS, SP_S, SP_M, SP_L, withAlpha } from '../model/Theme';
import { KeyBarKey, KEYBAR_KEYS, KEYBAR_DEFAULT, keyBarHas, toggleKeyBarKey } from '../model/KeyBar';
import { DialogShell } from './DialogShell';

// 颜色别名一律以别名导入 token（export let + 实时绑定），随外观主题切换
import { T_TEXT_PRIMARY as COL_FG, T_TEXT_MUTED as COL_FG_DIM,
  T_ACCENT as COL_ACCENT, T_BG_PANEL_ALT as COL_CARD,
  T_BG_ELEVATED as COL_PANEL } from '../model/Theme';

@Component
export struct KeyBarDialog {
  // 当前显示哪些键（逗号分隔的 id）。@Link：勾选动作直接写回页面侧的真值，
  // 按键栏同时在用同一份数据渲染，所以改完立刻能看到效果
  @Link keysCsv: string;
  @Link dialogOpacity: number;
  onClose: () => void = (): void => {};

  private count(): number {
    let n = 0;
    for (const k of KEYBAR_KEYS) {
      if (keyBarHas(this.keysCsv, k.id)) {
        n++;
      }
    }
    return n;
  }

  @Builder
  keyChip(k: KeyBarKey) {
    Text(k.label)
      .fontSize(FONT_XS)
      .fontColor(keyBarHas(this.keysCsv, k.id) ? COL_ACCENT : COL_FG_DIM)
      .textAlign(TextAlign.Center)
      .padding({ left: SP_M, right: SP_M, top: SP_XS, bottom: SP_XS })
      .borderRadius(RAD_S)
      .backgroundColor(COL_CARD)
      .border({
        width: 1,
        color: keyBarHas(this.keysCsv, k.id) ? COL_ACCENT : withAlpha(COL_ACCENT, 0)
      })
      .margin({ right: SP_S, bottom: SP_S })
      .onClick((): void => {
        this.keysCsv = toggleKeyBarKey(this.keysCsv, k.id);
      })
  }

  @Builder
  body() {
    Column({ space: SP_S }) {
      Text('勾选要常驻在终端下方的按键（键位定义见 model/KeyBar.ets）。'
        + '按键栏横向可滑，多选几个也不会挤。')
        .fontSize(FONT_XS)
        .fontColor(COL_FG_DIM)
        .width('100%')

      Row() {
        Text('已选 ' + this.count().toString() + ' / ' + KEYBAR_KEYS.length.toString())
          .fontSize(FONT_XS)
          .fontColor(COL_FG_DIM)
          .layoutWeight(1)
        Text('恢复默认')
          .fontSize(FONT_XS)
          .fontColor(COL_ACCENT)
          .padding({ left: SP_S, right: SP_S, top: SP_XS, bottom: SP_XS })
          .borderRadius(RAD_S)
          .backgroundColor(withAlpha(COL_ACCENT, 30))
          .onClick((): void => {
            this.keysCsv = KEYBAR_DEFAULT;
          })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      // Grid 自己就是滚动容器，不再套 Scroll（套了会变成滚动里嵌滚动）
      Grid() {
        ForEach(KEYBAR_KEYS, (k: KeyBarKey): void => {
          GridItem() {
            this.keyChip(k)
          }
        }, (k: KeyBarKey): string =>
          k.id + (keyBarHas(this.keysCsv, k.id) ? '|1' : '|0'))
        }
      .columnsTemplate('1fr 1fr 1fr 1fr 1fr 1fr')
      .columnsGap(SP_S)
      .rowsGap(0)
      .layoutWeight(1)
      .width('100%')
      .scrollBar(BarState.Auto)
    }
    .width('100%')
    .layoutWeight(1)
    .alignItems(HorizontalAlign.Start)
    .padding({ left: SP_L, right: SP_L, top: SP_M, bottom: SP_M })
  }

  build() {
    DialogShell({
      title: '触屏按键栏',
      // 与插件中心同款「比例宽 + 数值封顶」：固定宽在窄窗口会溢出
      widthRatio: '88%',
      maxWidthCap: 760,
      maxHeightRatio: '80%',
      // 必须给固定高度：内容区的 Grid 吃 layoutWeight(1)，父级高度不定时它会塌成 0
      panelFixedHeight: '70%',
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
}
