// 插件中心：所有可插拔功能的统一入口与总开关。
//
// 由顶部工具栏的 puzzle 图标打开（排在资产大盘之前）。内容全部由 model/Plugin.ets 的
// PLUGIN_LIST / PLUGIN_CATEGORIES 驱动 —— 新增插件不需要改本文件。
//
// 布局：顶部说明 → 分类条（点分类筛选）→ 方块网格（每个插件一块，像应用宫格）。
//
// 两个刻意的取舍：
//   1. 方块内分成「上半可点区」和「底部控制条」两段。上半只放图标/名称/说明并挂 onClick，
//      底部条放开关与状态文字 —— 开关不放进可点容器里，否则点开关会同时触发打开
//      （ArkUI 下父子点击的归属不值得赌，不如在结构上分开）。
//   2. 分类条只显示「有插件的分类」（pluginCategoriesInUse），空分类不露出，
//      免得出现点进去空无一物的入口；等 mini 地图那类插件落地，分类会自动出现。
import { FONT_XS, FONT_S, RAD_S, RAD_M, SP_XS, SP_S, SP_M, SP_L, withAlpha } from '../model/Theme';
import { PluginDef, PluginCategory, PLUGIN_LIST, PLUGIN_KIND_OPEN,
  PLUGIN_CAT_ALL, pluginCategoriesInUse, pluginsInCategory,
  pluginCategoryCount, pluginCanPin } from '../model/Plugin';
import { DialogShell } from './DialogShell';

// 颜色别名一律以别名导入 token（export let + 实时绑定），随外观主题切换
import { T_TEXT_PRIMARY as COL_FG, T_TEXT_MUTED as COL_FG_DIM,
  T_ACCENT as COL_ACCENT, T_BG_PANEL_ALT as COL_CARD,
  T_BG_ELEVATED as COL_PANEL } from '../model/Theme';

// 方块高度（vp）：让「图标在左 + 名称 + 两行说明 + 底部控制条」都放得下。
// 从 168 压到 108：横排之后图标不再独占一行，同样的内容量只需要这点高度，
// 一屏因此多放一整行插件（这是「方块扁一些、能放下更多插件」的全部实现）
const TILE_H: number = 108;

@Component
export struct PluginCenterDialog {
  // 当前启用中的插件 id（父组件持有并落盘）
  @Prop enabledIds: string[] = [];
  // 已固定到图标栏的插件 id（父组件按 PluginStore.pinnedIds() 算好传进来）
  @Prop pinnedIds: string[] = [];
  @Link dialogOpacity: number;
  onToggle: (id: string, on: boolean) => void = (_id: string, _on: boolean): void => {};
  onOpen: (id: string) => void = (_id: string): void => {};
  onPin: (id: string, on: boolean) => void = (_id: string, _on: boolean): void => {};
  onClose: () => void = (): void => {};

  // 当前分类（默认「全部」）
  @State catSel: string = PLUGIN_CAT_ALL;

  private isOn(id: string): boolean {
    return this.enabledIds.includes(id);
  }

  // 固定状态的**本地镜像**：点击「固定」时先改这里（@State 自变更必定重绘本组件），
  // 再回调父组件落盘。父组件传下来的 @Prop 只当初值 —— 弹窗内的即时反馈不走
  // 「父组件 → 子组件」那一趟，避免出现「回调通了但按钮看着没反应」。
  // 不需要反向同步：父组件那边的值只会因为这里的点击、或「插件被停用」而变，
  // 而插件被停用时这颗按钮本身就不显示（见下方 pluginCanPin && isOn 的条件）
  @State pinLocal: string[] = [];

  aboutToAppear(): void {
    this.pinLocal = this.pinnedIds.slice();
  }

  private isPinned(id: string): boolean {
    return this.pinLocal.includes(id);
  }

  // 切换固定：先更新本地镜像（界面立刻变），再把新状态交给父组件落盘
  private togglePin(id: string): void {
    const on = !this.pinLocal.includes(id);
    const next: string[] = this.pinLocal.filter((it: string): boolean => it !== id);
    if (on) {
      next.push(id);
    }
    this.pinLocal = next;
    this.onPin(id, on);
  }

  // 分类胶囊。选中态一律用「强调色描边 + 淡化底 + 强调色文字」表达 ——
  // 这套在八套调色板下都成立，而「强调色底 + 白字」在 hc 那套（强调色本身是白色）会糊
  @Builder
  catChip(cat: string, name: string, count: number) {
    Text(name + ' ' + count.toString())
      .fontSize(FONT_XS)
      .fontColor(this.catSel === cat ? COL_ACCENT : COL_FG_DIM)
      .padding({ left: SP_M, right: SP_M, top: SP_XS + 2, bottom: SP_XS + 2 })
      .borderRadius(RAD_S)
      .backgroundColor(COL_CARD)
      .border({
        width: 1,
        color: this.catSel === cat ? COL_ACCENT : withAlpha(COL_ACCENT, 0)
      })
      .margin({ right: SP_S, bottom: SP_XS })
      .onClick((): void => {
        this.catSel = cat;
      })
  }

  // 单个插件方块
  @Builder
  pluginTile(p: PluginDef) {
    Column() {
      // ── 上半：可点区（不含 Toggle，见文件头取舍 1）──
      // 横排：图标在左、名称与说明在右。竖排（图标独占一行）会把方块顶得很高，
      // 一屏只放得下两行；横排后方块矮掉三分之一，一屏能多放一整行插件
      Row({ space: SP_M }) {
        // 图标有两种资源，**不能混用同一个组件**：自绘单色 SVG（app.media.*）必须走
        // Image + fillColor 上色，系统符号（sys.symbol.*）走 SymbolGlyph。
        // 把 media 资源塞给 SymbolGlyph 是运行期静默不显示（不报错也不提示）——
        // 「资产大盘 / 容器管理」两个方块一直是空白，原因就在这里
        if (p.svg) {
          Image(p.icon)
            .width(24)
            .height(24)
            .draggable(false)
            .fillColor(this.isOn(p.id) ? COL_ACCENT : COL_FG_DIM)
        } else {
          SymbolGlyph(p.icon)
            .fontSize(24)
            .fontColor([this.isOn(p.id) ? COL_ACCENT : COL_FG_DIM])
        }
        Column({ space: SP_XS }) {
          Text(p.name)
            .fontSize(FONT_S)
            .fontColor(this.isOn(p.id) ? COL_FG : COL_FG_DIM)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')
          // 说明最多两行：方块压矮之后靠它兜住最长的那几条描述
          Text(p.desc)
            .fontSize(FONT_XS)
            .fontColor(COL_FG_DIM)
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)
      }
      .width('100%')
      .layoutWeight(1)
      .alignItems(VerticalAlign.Top)
      .padding({ left: SP_M, right: SP_M, top: SP_M })
      .onClick((): void => {
        // 停用的插件不给打开：否则开关就只是个装饰
        if (p.kind === PLUGIN_KIND_OPEN && this.isOn(p.id)) {
          this.onOpen(p.id);
        }
      })

      // ── 下半：控制条（打开入口 + 固定 + 开关），不参与上面的打开动作 ──
      Row() {
        // 状态文字包一层 layoutWeight(1)：窄方块下先压它，绝不把右侧的固定按钮与开关
        // 挤出可视区（早先整行用 SpaceBetween，三方内容一多，末尾控件就会被顶出去，
        // 表现正是「那个按钮点不到 / 点了没反应」）
        Row() {
          // 这行字本身也接了 onClick：用户看到「打开 ›」会直接点这行字。
          // 上一版只给上半区挂了 onClick、这行只是个标签，于是「已启用却打不开」
          Text(this.isOn(p.id)
            ? (p.kind === PLUGIN_KIND_OPEN ? '打开 ›' : '已启用')
            : '已停用')
            .fontSize(FONT_XS)
            .fontColor(this.isOn(p.id) ? COL_ACCENT : COL_FG_DIM)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .padding({ left: SP_S, right: SP_S, top: SP_XS, bottom: SP_XS })
            .borderRadius(RAD_S)
            .backgroundColor(this.isOn(p.id) && p.kind === PLUGIN_KIND_OPEN
              ? withAlpha(COL_ACCENT, 30)
              : withAlpha(COL_ACCENT, 0))
            .onClick((): void => {
              if (p.kind === PLUGIN_KIND_OPEN && this.isOn(p.id)) {
                this.onOpen(p.id);
              }
            })
        }
        .layoutWeight(1)
        .alignItems(VerticalAlign.Center)
        // 固定 / 取消固定到左侧图标栏。只对「可打开」的插件出现，且要先开启 ——
        // panel 类插件（如日志迷你地图）没有可打开的界面，固定到图标栏无处可去，
        // 按需求只能在插件中心里启用 / 停用，所以这里连按钮都不给
        if (pluginCanPin(p.id) && this.isOn(p.id)) {
          Text(this.isPinned(p.id) ? '已固定' : '固定')
            .fontSize(FONT_XS)
            .fontColor(this.isPinned(p.id) ? COL_ACCENT : COL_FG_DIM)
            .padding({ left: SP_S, right: SP_S, top: SP_XS, bottom: SP_XS })
            .borderRadius(RAD_S)
            .border({ width: 1,
              color: this.isPinned(p.id) ? withAlpha(COL_ACCENT, 60) : withAlpha(COL_FG_DIM, 40) })
            // 与右侧开关之间留一点空：两个控件贴在一起容易被当成同一个
            .margin({ left: SP_S, right: SP_S })
            .onClick((): void => {
              this.togglePin(p.id);
            })
        }
        Toggle({ type: ToggleType.Switch, isOn: this.isOn(p.id) })
          .selectedColor(COL_ACCENT)
          .onChange((on: boolean): void => {
            this.onToggle(p.id, on);
          })
        }
      .width('100%')
      .padding({ left: SP_M, right: SP_S, bottom: SP_S })
      .alignItems(VerticalAlign.Center)
    }
    .width('100%')
    .height(TILE_H)
    .backgroundColor(COL_CARD)
    .borderRadius(RAD_M)
    // 启用中的方块加一层强调色描边：整屏方块里一眼能看出哪些是开着的
    .border({ width: 1, color: this.isOn(p.id) ? withAlpha(COL_ACCENT, 60) : withAlpha(COL_ACCENT, 0) })
    .clip(true)
  }

  @Builder
  body() {
    Column({ space: SP_S }) {
      Text('插件都是内置功能，可随时启停。停用后它的入口（含工具栏图标）会一并隐藏，随时可以在这里重新启用。')
        .fontSize(FONT_XS)
        .fontColor(COL_FG_DIM)
        .width('100%')

      // 分类条：「全部」在最前，其余按 model/Plugin.ets 的分类表顺序
      Flex({ wrap: FlexWrap.Wrap }) {
        this.catChip(PLUGIN_CAT_ALL, '全部', PLUGIN_LIST.length)
        ForEach(pluginCategoriesInUse(), (c: PluginCategory): void => {
          this.catChip(c.id, c.name, pluginCategoryCount(c.id))
        }, (c: PluginCategory): string => c.id + (this.catSel === c.id ? '|1' : '|0'))
        }
      .width('100%')
      .margin({ top: SP_XS })

      // 用 Grid 而非「固定宽方块 + Flex 换行」：后者每行左侧对齐，而内容区比整行方块总宽
      // 宽不少（3×250 只占 786，内容区有 1008），右侧会留一条空白。1fr 列宽让方块
      // 跟着窗口自己伸缩，任何宽度下都铺满
      Grid() {
        // 键值带上开关状态：ArkUI 对键值没变的项会复用旧组件、不重跑 itemGenerator，
        // 开关驱动的图标/文字配色就刷不出来
        ForEach(pluginsInCategory(this.catSel), (p: PluginDef): void => {
          GridItem() {
            this.pluginTile(p)
          }
        }, (p: PluginDef): string =>
          p.id + (this.isOn(p.id) ? '|1' : '|0') + (this.isPinned(p.id) ? '|p' : ''))
        }
      .columnsTemplate('1fr 1fr 1fr 1fr')
      .columnsGap(SP_M)
      .rowsGap(SP_M)
      // Grid 自己就是滚动容器，不必再套 Scroll（套了会变成滚动里嵌滚动）
      .layoutWeight(1)
      .width('100%')
      .scrollBar(BarState.Auto)
    }
    .width('100%')
    .layoutWeight(1)
    .alignItems(HorizontalAlign.Start)
    // 内容槽本身不带内边距（见 DialogShell 的 this.content()），左右留白必须在这里给：
    // 给的是 SP_L，与标题栏的左内边距一致，弹窗左侧的文字才能对齐成一条
    .padding({ left: SP_L, right: SP_L, top: SP_M, bottom: SP_M })
  }

  build() {
    DialogShell({
      title: '插件中心',
      // 不传 panelWidth（默认 0 会回落到 widthRatio）：固定 900vp 在窄窗口会溢出，
      // 改用「比例宽 + 数值封顶」，与资产大盘同款
      widthRatio: '94%',
      maxWidthCap: 1040,
      maxHeightRatio: '92%',
      // 必须给固定高度：内容区的 Scroll 吃 layoutWeight(1)，父级高度不定时它会塌成 0
      panelFixedHeight: '82%',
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
