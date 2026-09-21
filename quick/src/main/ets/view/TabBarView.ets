// 标签栏
// 标签：状态灯（welcome=muted / connected=success / 否则 warning）+ 标题 + 关闭按钮
// 交互：单击选中；长按上下文菜单（由 Index 渲染覆盖层，onContextMenu 回调）；
//       水平拖拽重排序（welcome 固定首位）
// 反馈：工具栏图标统一走 PressableIcon（clickEffect + 热区扩展），
//       标签项与关闭按钮补 clickEffect。热区扩展量受「不重叠、不越界」约束：
//       图标间距 32vp、标签栏高 36vp、标签行高 28vp，故取 padX=2 / padY=4。
import { TermTab } from '../model/TermTab';
import { T_TEXT_PRIMARY, T_TEXT_SECONDARY, T_TEXT_MUTED,
  T_ACCENT, T_SUCCESS, T_WARNING, T_DANGER, RAD_XS, DUR_BASE, CURVE_STD, SP_S, SP_XS, SP_M } from '../model/Theme';
import { PressableIcon, PressableImageIcon, hitRegion } from './Pressable';

@Component
export struct TabBarView {
  @Link tabs: TermTab[];
  @Link activeId: string;
  // 正在录制的标签 id（标签上显示红点提示，避免切走后无从察觉）
  @Prop recordingIds: string[] = [];
  onSelect: (id: string) => void = (_id: string) => {};
  onClose: (id: string) => void = (_id: string) => {};
  onSettings: () => void = () => {};
  onSnippets: () => void = () => {};
  onKeys: () => void = () => {};
  onDashboard: () => void = () => {};
  // 容器管理（原先挂在最左侧功能栏，现移到工具栏资产图标右侧）
  onDocker: () => void = () => {};
  // 插件中心（原「批量命令执行」图标的位置）：批量命令执行、命令片段、SSH 密钥等
  // 都已收进插件中心，工具栏只留这一个统一入口
  onPlugins: () => void = () => {};
  // 插件开关：被停用的插件连工具栏图标一起隐藏 —— 否则插件中心里的开关只是个装饰。
  // 默认 true，老配置不变
  @Prop dashboardEnabled: boolean = true;
  @Prop dockerEnabled: boolean = true;
  @Prop snippetsEnabled: boolean = true;
  @Prop keysEnabled: boolean = true;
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
    .backgroundColor(tab.id === this.activeId ? '#00000055' : Color.Transparent)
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

      // 服务器监控大盘按钮（聚合所有会话的在线状态与监控指标）
      // 用自绘 SVG（app.media.ic_asset）而非系统符号：symbol.pc 只是一台显示器，
      // 表达不了「资产」这层业务含义。走 PressableImageIcon 以共用同一套尺寸约定。
      // 已纳入插件中心（默认开启），显隐由插件开关控制
      if (this.dashboardEnabled) {
        PressableImageIcon({
          icon: $r('app.media.ic_asset'),
          tip: '资产大盘',
          onTap: (): void => {
            this.onDashboard();
          },
        })
      }

      // 容器管理（Docker）：从最左侧功能栏挪来的 —— 它是低频的「按需查看」，
      // 占着左侧常驻的一级入口不划算，放在资产右侧的手动操作区更合适。
      // 已纳入插件中心（默认开启），显隐由插件开关控制
      if (this.dockerEnabled) {
        PressableImageIcon({
          icon: $r('app.media.ic_docker'),
          tip: '容器管理',
          onTap: (): void => {
            this.onDocker();
          },
        })
      }

      // 命令片段按钮（点击弹出片段面板：发送常用命令到当前终端）
      // 由插件中心的开关键控制显隐（停用 → 入口一并收起，避免开关形同装饰）
      if (this.snippetsEnabled) {
        PressableIcon({
          icon: $r('sys.symbol.keyboard'),
          tip: '命令片段',
          onTap: (): void => {
            this.onSnippets();
          },
        })
      }

      // SSH 密钥管理按钮（生成 / 导入 / 查看公钥 / 装到服务器）
      if (this.keysEnabled) {
        PressableIcon({
          icon: $r('sys.symbol.key'),
          tip: 'SSH 密钥',
          onTap: (): void => {
            this.onKeys();
          },
        })
      }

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
