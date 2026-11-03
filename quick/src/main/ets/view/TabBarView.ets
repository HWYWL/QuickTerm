// 标签栏
// 标签：状态灯（welcome=muted / connected=success / 状态含「失败」「错误」=danger /
// 其余 connecting 一类=warning）+ 标题 + 关闭按钮
// 交互：单击选中；长按上下文菜单（由 Index 渲染覆盖层，onContextMenu 回调）；
//       水平拖拽重排序（welcome 固定首位）
// 反馈：工具栏图标统一走 PressableIcon（clickEffect + 热区扩展），
//       标签项与关闭按钮补 clickEffect。热区扩展量受「不重叠、不越界」约束：
//       图标间距 32vp、标签栏高 36vp、标签行高 28vp，故取 padX=2 / padY=4。
import { TermTab } from '../model/TermTab';
import { T_TEXT_PRIMARY, T_TEXT_SECONDARY, T_TEXT_MUTED,
  T_ACCENT, T_SUCCESS, T_WARNING, T_DANGER, T_TAB_ACTIVE_BG, withAlpha,
  RAD_XS, DUR_BASE, CURVE_STD, SP_S, SP_XS, SP_M } from '../model/Theme';
import { PressableIcon, PressableImageIcon, hitRegion } from './Pressable';
// 工具栏上的插件图标由「已固定」驱动，清单只有一份（model/Plugin.ets）
import { PluginDef, PLUGIN_LIST } from '../model/Plugin';

@Component
export struct TabBarView {
  @Link tabs: TermTab[];
  @Link activeId: string;
  // 正在录制的标签 id（标签上显示红点提示，避免切走后无从察觉）
  @Prop recordingIds: string[] = [];
  onSelect: (id: string) => void = (_id: string) => {};
  onClose: (id: string) => void = (_id: string) => {};
  onSettings: () => void = () => {};
  // 分屏开关：当前是否处于分屏 + 切换回调。
  // 入口放在工具栏而不是标签右键菜单 —— 分屏是「视图形态」而不是某个标签的属性，
  // 用户想找它时会先看工具栏。
  @Prop splitOn: boolean = false;
  onToggleSplit: () => void = () => {};
  // 专注模式：进入后本组件连同两侧面板一起隐藏，退出入口由终端区的浮标提供
  @Prop focusMode: boolean = false;
  onToggleFocus: () => void = () => {};
  // 资产大盘 / 容器管理 / 命令片段 / SSH 密钥这四个插件的入口回调已合并成上面的
  // onOpenPlugin（按插件 id 分派）—— 它们现在都只是「固定在工具栏上的一个插件图标」，
  // 不再各占一个专用回调，新增可打开的插件才不用再改这里
  // 插件中心（原「批量命令执行」图标的位置）：批量命令执行、命令片段、SSH 密钥等
  // 都已收进插件中心，工具栏只留这一个统一入口
  onPlugins: () => void = () => {};
  // 已固定到工具栏的插件 id（父组件按 PluginStore.pinnedIds() 算好：已固定 + 已启用 + 可打开）
  @Prop pinnedPluginIds: string[] = [];
  // 点工具栏上的插件图标：按 id 分派打开（父组件的 openPlugin）
  onOpenPlugin: (id: string) => void = (_id: string): void => {};

  // 工具栏上要显示哪些插件图标。顺序按插件清单，稳定不跳。
  // **注意这里判的是「已固定」而不是「已启用」**：早先工具栏是四个写死的
  // if (xxxEnabled)，于是「启用即出现」，与固定无关 —— 用户看到的就是
  // 「一开启就自动固定、点取消也拿不掉」。现在启用只是让插件生效，
  // 要不要在这一排露头由固定决定（PluginStore.pinnedIds 已经把停用的过滤掉了）
  private pinnedPlugins(): PluginDef[] {
    return PLUGIN_LIST.filter((p: PluginDef): boolean => this.pinnedPluginIds.includes(p.id));
  }
  onContextMenu: (id: string, x: number, y: number) => void =
    (_id: string, _x: number, _y: number) => {};
  onReorder: (id: string, dir: number) => boolean = (_id: string, _dir: number): boolean => false;
  // 折叠状态与恢复回调：快速连接折叠 → 标签首位 arrow_right_to_line；运行状态折叠 → 齿轮后 arrow_left_to_line
  @Prop sidebarCollapsed: boolean = false;
  @Prop monitorCollapsed: boolean = false;
  onShowSidebar: () => void = () => {};
  onShowMonitor: () => void = () => {};

  private tabW: number = 120;
  private lastHop: number = 0;

  // 标签在窗口中的锚点（vp）：[左边缘 x, 下沿 y]
  // 长按没有鼠标坐标、右键只有鼠标坐标，都拿不到标签自身位置，故直接查渲染树矩形。
  private tabAnchor(id: string): number[] {
    try {
      const ui = this.getUIContext();
      const rect = ui.getComponentUtils().getRectangleById('qterm_tab_' + id);
      const x = ui.px2vp(rect.windowOffset.x);
      const y = ui.px2vp(rect.windowOffset.y + rect.size.height);
      if (!Number.isFinite(x) || !Number.isFinite(y)) {
        return [];
      }
      return [x, y];
    } catch (err) {
      // 组件尚未上树 / 已销毁：返回空数组，由调用方回退到触发点
      return [];
    }
  }

  // 打开标签上下文菜单：优先贴在标签下沿，取不到锚点时回退到触发点
  private openTabMenu(tab: TermTab, fallbackX: number, fallbackY: number): void {
    const anchor: number[] = this.tabAnchor(tab.id);
    if (anchor.length === 2) {
      this.onContextMenu(tab.id, anchor[0], anchor[1] + 4);
      return;
    }
    this.onContextMenu(tab.id, fallbackX, fallbackY);
  }

  @Builder
  singleTab(tab: TermTab) {
    Row() {
      // 状态灯：绿=已连接 黄=连接中 红=连接失败/错误
      Circle({ width: 8, height: 8 })
        .fill(tab.kind === 'welcome' ? T_TEXT_MUTED : (tab.connected ? T_SUCCESS :
          ((tab.status.indexOf('失败') >= 0 || tab.status.indexOf('错误') >= 0) ? T_DANGER : T_WARNING)))
        .margin({ right: SP_S })
      Text(tab.title.length > 0 ? tab.title : (tab.kind === 'welcome' ? '欢迎' : '终端'))
        .fontSize(tab.title.length > 24 ? 10 : 12)
        .fontColor(tab.id === this.activeId ? T_TEXT_PRIMARY : T_TEXT_SECONDARY)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .layoutWeight(1)
      // 录制中：标题右侧红点（与状态灯区分，避免与"连接失败"红点混淆）
      if (this.recordingIds.includes(tab.id)) {
        Circle({ width: 7, height: 7 })
          .fill(T_DANGER)
          .margin({ right: SP_S })
      }
      // 关闭按钮（welcome 无）
      if (tab.kind !== 'welcome') {
        SymbolGlyph($r('sys.symbol.xmark'))
          .fontSize(12)
          .fontColor([T_TEXT_MUTED])
          .width(20)
          .height(20)
          .borderRadius(RAD_XS)
          .margin({ left: SP_XS })
          .responseRegion(hitRegion(20, 4, 4)) // 20→28：占满标签行高，不与相邻标签重叠
          .clickEffect({ level: ClickEffectLevel.LIGHT })
          .onClick((): void => {
            this.onClose(tab.id);
          })
      }
    }
    .width('100%')
    .height(28)
    .id('qterm_tab_' + tab.id) // 菜单定位用：按此 id 取标签矩形（见 tabAnchor）
    .padding({ left: SP_M, right: SP_S })
    .borderRadius(RAD_XS)
    .border({ width: 2, color: tab.id === this.activeId ? T_ACCENT : Color.Transparent })
    // 选中底不能用写死的半透明黑：浅色壁纸下那会变成一块脏灰（tabActiveBg 随
    // 壁纸明暗切换，见 Theme.applyWallpaperSurfaceTone）
    .backgroundColor(tab.id === this.activeId ? withAlpha(T_TAB_ACTIVE_BG, 150) : Color.Transparent)
    .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.97 }) // 选中反馈（切标签是高频操作，不加触感）
    .onClick((): void => {
      this.onSelect(tab.id);
    })
    // 鼠标右键弹标签菜单（关闭/关闭其他/关闭右侧/关闭全部；长按同款）
    .onMouse((event: MouseEvent): void => {
      const isRight = event.button === MouseButton.Right || event.button === 2;
      if (isRight && event.action === MouseAction.Press) {
        this.openTabMenu(tab, event.windowX, event.windowY);
      }
    })
    .gesture(LongPressGesture()
      .onAction((): void => {
        if (tab.kind !== 'welcome') {
          this.openTabMenu(tab, -1, -1);
        }
      }))
    .gesture(PanGesture({ direction: PanDirection.Horizontal, fingers: 1, distance: 5 })
      .onActionStart((_e: GestureEvent): void => {
        this.lastHop = 0;
      })
      .onActionUpdate((e: GestureEvent): void => {
        const dx = e.offsetX - this.lastHop;
        const half = (this.tabW + 2) / 2;
        if (dx > half) {
          if (this.onReorder(tab.id, 1)) {
            this.lastHop += this.tabW + 2;
          }
        } else if (-dx > half) {
          if (this.onReorder(tab.id, -1)) {
            this.lastHop -= this.tabW + 2;
          }
        }
      }))
  }

  build() {
    Row() {
      // 快速连接侧栏折叠后的恢复入口（标签最前面）
      // 保留裸 SymbolGlyph 而非 PressableIcon：这里的 .transition 是关键交互（折叠后淡入出现），
      // 自定义组件无法从外部挂 transition。
      if (this.sidebarCollapsed) {
        SymbolGlyph($r('sys.symbol.arrow_right_to_line'))
          .fontSize(16)
          .fontColor([T_TEXT_SECONDARY])
          .width(28)
          .height(28)
          .borderRadius(RAD_XS)
          .margin({ right: SP_XS })
          .responseRegion(hitRegion(28, 2, 4))
          .clickEffect({ level: ClickEffectLevel.LIGHT })
          .transition(TransitionEffect.OPACITY
            .animation({ duration: DUR_BASE, curve: CURVE_STD }))
          .onClick((): void => {
            this.onShowSidebar();
          })
          .bindTips('展开快速连接')
      }
      Scroll() {
        Row({ space: 2 }) {
          ForEach(this.tabs, (tab: TermTab) => {
            Column() {
              this.singleTab(tab)
            }
            .width(150)
            .onAreaChange((_o: Area, n: Area): void => {
              // 记录典型标签宽度用于拖拽步进
              const w = n.width as number;
              if (w > 0) {
                this.tabW = w;
              }
            })
          }, (tab: TermTab): string => tab.id + '|' + tab.status + (tab.connected ? '|c' : '|d')
            + (this.recordingIds.includes(tab.id) ? '|r' : ''))
        }
        .padding({ left: 2, right: 2 })
        // Scroll 默认居中：标签少时会水平居中导致左侧留白，固定从最左开始
        .constraintSize({ minWidth: '100%' })
      }
      .layoutWeight(1)
      .align(Alignment.Start)
      .scrollable(ScrollDirection.Horizontal)
      .scrollBar(BarState.Off)
      .edgeEffect(EdgeEffect.Spring)

      // 插件中心入口（原先「批量命令执行」图标的位置，现挪到资产大盘之前 ——
      // 它是「功能总入口」，排在手动的「按需查看」类图标前面）。
      // 用 puzzle 而非继续用 square_grid_2x2：后者是批量执行自己的图标（仍在插件中心里
      // 表示该插件），拼图块才是「插件」的通用隐喻。名字取自系统符号库实有清单。
      PressableIcon({
        icon: $r('sys.symbol.puzzle'),
        tip: '插件中心',
        onTap: (): void => {
          this.onPlugins();
        },
      })

      // 插件图标区：**由「已固定」驱动**（见 pinnedPlugins 的说明）。
      // 图标两种资源二选一：自绘 SVG（app.media.*）走 PressableImageIcon，
      // 系统符号（sys.symbol.*）走 PressableIcon —— 混用是运行期静默不显示。
      // 于是「资产大盘 / 容器管理 / 命令片段 / SSH 密钥」以及原先在工具栏没有图标的
      // 「批量命令执行」，都按用户是否固定来显隐；启用本身不再直接决定这一排
      ForEach(this.pinnedPlugins(), (p: PluginDef): void => {
        if (p.svg) {
          PressableImageIcon({
            icon: p.icon,
            tip: p.name,
            onTap: (): void => {
              this.onOpenPlugin(p.id);
            },
          })
        } else {
          PressableIcon({
            icon: p.icon,
            tip: p.name,
            onTap: (): void => {
              this.onOpenPlugin(p.id);
            },
          })
        }
      }, (p: PluginDef): string => p.id)

      // 专注模式：只留终端，其余 UI 全隐。图标用「收到一行」的展开语义
      PressableIcon({
        icon: $r('sys.symbol.arrow_up_to_line'),
        tip: '专注模式',
        onTap: (): void => {
          this.onToggleFocus();
        },
      })

      // 分屏开关：1x2 网格图标 = 左右两格，与当前形态自解释。
      // 只做形态切换，是否可用（要两个已连接的终端）由 Index 判断并给提示。
      PressableIcon({
        icon: $r('sys.symbol.rectangle_grid_1x2'),
        tip: this.splitOn ? '退出分屏' : '左右分屏',
        onTap: (): void => {
          this.onToggleSplit();
        },
      })

      // 设置按钮（顶部工具栏齿轮；菜单由 Index 按本按钮窗口坐标自绘定位）
      PressableIcon({
        icon: $r('sys.symbol.gearshape'),
        glyph: 18,
        tip: '设置',
        iconId: 'settings_gear',
        onTap: (): void => {
          this.onSettings();
        },
      })
      // 运行状态折叠后的恢复入口（齿轮右侧）
      if (this.monitorCollapsed) {
        SymbolGlyph($r('sys.symbol.arrow_left_to_line'))
          .fontSize(16)
          .fontColor([T_TEXT_SECONDARY])
          .width(28)
          .height(28)
          .borderRadius(RAD_XS)
          .margin({ right: SP_XS })
          .responseRegion(hitRegion(28, 2, 4))
          .clickEffect({ level: ClickEffectLevel.LIGHT })
          .transition(TransitionEffect.OPACITY
            .animation({ duration: DUR_BASE, curve: CURVE_STD }))
          .onClick((): void => {
            this.onShowMonitor();
          })
          .bindTips('展开运行状态')
      }
    }
    .width('100%')
    .height(36)
    .padding(3)
    .backgroundColor(Color.Transparent) // 壁纸模式下透出蒙层
    .alignItems(VerticalAlign.Center)
  }
}
