// 左侧功能栏（Activity Bar）
//
// 位置：窗口最左侧的窄图标条（56vp），**不随侧栏一起折叠** —— 它同时承担侧栏
//      折叠后的恢复入口（与 TabBarView 里那两个箭头图标的职责一致）。
// 形态：外侧留白 + 内侧半透明胶囊底座 + 投影的「悬浮 dock」，与壁纸下的蒙层叠加，
//      因此外轨保持透明、只有底座承担底色。底座不透明度取独立设置项「dock 活动栏透明度」
//      （AppStorage: dockOpacity，默认 65%），与弹窗透明度互不影响。
// 交互：单击切换左侧栏当前功能页；再次单击当前项 = 折叠侧栏（对齐 VS Code 活动栏）；
//      悬停高亮 + 名称气泡。
//      悬停气泡必须走 bindTips（API 19 起的原生提示，SDK 里 bindTooltip 已移除），
//      不能像早先那样用悬停驱动的 bindPopup：bindPopup 默认 autoCancel，气泡弹出期间
//      落在气泡外的点击会被它消费用于关闭气泡，于是鼠标「悬停→单击」只会放动画不动
//      onClick（触屏无 hover、气泡不弹，故一切正常）。
//      注：TipsOptions 没有 placement 字段，气泡位置由框架自适应，不要自己补 Placement。
// 图标：优先取系统符号库中本项目已在使用的名字（见各文件 sys.symbol.*），
//      不引入未被验证过的资源名，避免运行期图标缺失 / 构建期资源找不到。
//      例外：语义对不上的几项改用 app.media 里的单色 SVG，走 Image + fillColor，
//      颜色仍随选中态走（见 ActivityItem.svg 标记）。当前为：
//        会话 = ic_connect（symbol.pc 是台显示器，与「快速连接」无关）
//        监控 = ic_monitor（symbol.eye 只是只眼睛，表达不了「运行状态」）
//        AI  = ic_ai_sparkle（textformat 会变成「字体」的意思，UIPrefsDialog 已在用）
//      注：这些 SVG 来自 iconfont 导出，内部不含 fill 属性，故 fillColor 能整体接管；
//      若日后替换成自带 fill 的图，必须先删掉 fill，否则会与主题色打架。
import { T_TEXT_PRIMARY, T_TEXT_SECONDARY, T_TEXT_MUTED, T_BG_PANEL, T_BG_ELEVATED,
  T_BORDER_SUBTLE, T_ACCENT, RAD_M, RAD_FULL, SP_S, SP_XS, SP_XL,
  DUR_BASE, CURVE_STD, withAlpha } from '../model/Theme';

// 功能标识：父组件按它决定左侧栏渲染哪个面板
export const ACT_SESSION: string = 'session';
export const ACT_FILES: string = 'files';
export const ACT_MONITOR: string = 'monitor';
export const ACT_DOCKER: string = 'docker';
export const ACT_AI: string = 'ai';

interface ActivityItem {
  key: string;
  icon: Resource;
  label: string;
  // true = 资源是自绘 SVG，用 Image + fillColor 上色；否则当系统符号走 SymbolGlyph
  svg?: boolean;
}

// Dock 尺寸：整条轨道宽 / 单项胶囊边长
const RAIL_W: number = 56;
const ITEM: number = 44;

@Component
export struct ActivityBar {
  // 当前功能（父组件持有，持久化恢复上次停留页）
  @Prop active: string = ACT_SESSION;
  // 左侧栏是否已折叠（决定底部按钮的图标与语义）
  @Prop collapsed: boolean = false;
  // 注：固定的插件**不**出现在这条竖条上，而是出现在标题栏那一排（见 TabBarView）。
  // 「图标栏」指的就是那排图标 —— 两处都放会让同一个入口在界面上出现两次
  onSelect: (key: string) => void = (_k: string): void => {};
  onToggleSidebar: () => void = (): void => {};
  // 悬停项 key（''=无）；同一条目同时驱动背景高亮与名称气泡
  @State hoverKey: string = '';
  // 底座不透明度：设置里「dock 活动栏透明度」的 AppStorage 副本，滑条一动这里跟着变
  @StorageProp('dockOpacity') dockOpacity: number = 65;
  // 底座底色：百搭主题 = T_BG_PANEL（历史外观）；非壁纸主题 = 该主题的侧栏表面色
  @StorageProp('themeDockBase') themeDockBase: string = T_BG_PANEL;
  // 磨砂主题（1 = 开）：底座对背后的氛围层做背景模糊
  @StorageProp('themeFrosted') themeFrosted: number = 0;
  // 液态玻璃主题（1 = 开）：在磨砂基础上再叠半透明白描边（玻璃受光的镜面高光）
  @StorageProp('themeLiquidGlass') themeLiquidGlass: number = 0;
  // 窗口装饰风格（'' / 'win98' / 'xp' / 'hc'）：决定底座的描边画法。
  // 形态（直角 / 小圆角）由 applyUiPalette 的圆角档位实现，不经这里
  @StorageProp('themeChrome') themeChrome: string = '';

  // 功能项：数组顺序即栏内自上而下的顺序
  // 容器（Docker）已移到标题栏工具栏、资产图标右侧：它是低频的「按需查看」，
  // 占着左侧常驻的一级入口不划算，而工具栏本来就是这类短时操作的归处。
  private items: ActivityItem[] = [
    { key: ACT_SESSION, icon: $r('app.media.ic_connect'), label: '会话', svg: true },
    { key: ACT_FILES, icon: $r('sys.symbol.folder'), label: '文件' },
    { key: ACT_MONITOR, icon: $r('app.media.ic_monitor'), label: '监控', svg: true },
    { key: ACT_AI, icon: $r('app.media.ic_ai_sparkle'), label: 'AI 对话', svg: true },
  ];

  // 选中态：侧栏折叠时不再算「停留」在该功能上（避免栏里还亮着但右侧空着）
  private isOn(key: string): boolean {
    return this.active === key && !this.collapsed;
  }

  @Builder
  railItem(it: ActivityItem) {
    // dock 风格单项：圆形胶囊底，选中淡蓝、悬停浅灰、其余透明
    Stack() {
      if (it.svg) {
        // 自绘 SVG：fillColor 注入单色，与系统符号同为「选中亮 / 常态暗」两档
        Image(it.icon)
          .width(20)
          .height(20)
          .draggable(false)
          .fillColor(this.isOn(it.key) ? T_TEXT_PRIMARY : T_TEXT_SECONDARY)
      } else {
        SymbolGlyph(it.icon)
          .fontSize(18)
          .fontColor([this.isOn(it.key) ? T_TEXT_PRIMARY : T_TEXT_SECONDARY])
      }
    }
    .width(ITEM)
    .height(ITEM)
    .borderRadius(RAD_FULL)
    .backgroundColor(this.isOn(it.key) ? withAlpha(T_ACCENT, 22)
      : (this.hoverKey === it.key ? T_BG_ELEVATED : Color.Transparent))
    .animation({ duration: DUR_BASE, curve: CURVE_STD })
    .hoverEffect(HoverEffect.None)
    .onHover((isHover: boolean): void => {
      this.hoverKey = isHover ? it.key : '';
    })
    .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
    .onClick((): void => {
      this.onSelect(it.key);
    })
    .bindTips(it.label)
  }

  @Builder
  collapseButton() {
    // 与功能项同尺寸，保证整条 dock 的节奏一致
    Stack() {
      SymbolGlyph(this.collapsed ? $r('sys.symbol.arrow_right_to_line') : $r('sys.symbol.arrow_left_to_line'))
        .fontSize(16)
        .fontColor([T_TEXT_MUTED])
    }
    .width(ITEM)
    .height(ITEM)
    .borderRadius(RAD_FULL)
    .backgroundColor(this.hoverKey === 'collapse' ? T_BG_ELEVATED : Color.Transparent)
    .animation({ duration: DUR_BASE, curve: CURVE_STD })
    .hoverEffect(HoverEffect.None)
    .onHover((isHover: boolean): void => {
      this.hoverKey = isHover ? 'collapse' : '';
    })
    .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
    .onClick((): void => {
      this.onToggleSidebar();
    })
    .bindTips(this.collapsed ? '展开侧栏' : '收起侧栏')
  }

  // ── 装饰风格（chrome）的描边 / 投影取值，档位含义见 AppTheme 的 chrome 字段 ──
  private dockBorder(): BorderOptions {
    if (this.themeChrome === 'win98') {
      // 内圈浮雕：上/左白高光，下/右灰阴影
      return { width: 1,
        color: { top: '#FFFFFF', left: '#FFFFFF', bottom: '#808080', right: '#808080' } };
    }
    if (this.themeChrome === 'xp') {
      // Luna 工具条：上/左亮蓝高光 + 下/右深蓝阴影，凹凸比 Win98 浅一档
      return { width: 1,
        color: { top: '#6A9BE8', left: '#6A9BE8', bottom: '#003C74', right: '#003C74' } };
    }
    if (this.themeChrome === 'hc') {
      // 高对比：2px 纯白描边（border 画在组件内部，加宽不改外框尺寸）
      return { width: 2, color: '#FFFFFF' };
    }
    return { width: this.themeLiquidGlass === 1 ? 1 : 0,
      color: this.themeLiquidGlass === 1 ? '#B3FFFFFF' : '#00000000' };
  }

  private dockOutline(): OutlineOptions {
    if (this.themeChrome === 'win98') {
      return { width: 1, style: OutlineStyle.SOLID, radius: 0,
        color: { top: '#DFDFDF', left: '#DFDFDF', bottom: '#000000', right: '#000000' } };
    }
    return { width: 0, style: OutlineStyle.SOLID, radius: 0, color: '#00000000' };
  }

  // Win98 靠凹凸边、高对比靠描边表达层级，都不加投影
  private dockShadowRadius(): number {
    return (this.themeChrome === 'win98' || this.themeChrome === 'hc') ? 0 : RAD_M;
  }

  build() {
    // 外轨：透明占位 + 四周留白，把底座「托」起来
    Column() {
      // 底座：半透明面板胶囊 + 投影，壁纸模式下透出蒙层
      Column() {
        ForEach(this.items, (it: ActivityItem) => {
          this.railItem(it)
        }, (it: ActivityItem): string => it.key)

        // 撑开剩余高度，把折叠按钮压到底部
        Blank()

        // 分隔线：与底座等宽内缩，替代旧的整宽边框
        Row()
          .width(SP_XL)
          .height(1)
          .backgroundColor(T_BORDER_SUBTLE)
          .margin({ top: SP_XS, bottom: SP_XS })

        // 底部：侧栏折叠 / 展开（「文件 / 监控 / AI」页没有各自的折叠钮，这里统一兜底）
        this.collapseButton()
      }
      .width('100%')
      .layoutWeight(1)
      .padding({ top: SP_S, bottom: SP_S })
      .borderRadius(RAD_FULL)
      .backgroundColor(withAlpha(this.themeDockBase, this.dockOpacity))
      // 磨砂主题：底座对背后氛围层做背景模糊（与内容层/弹窗同一套磨砂规则）
      .backdropBlur(this.themeFrosted === 1 ? (this.themeLiquidGlass === 1 ? 34 : 28) : 0)
      // 描边：Win98 内圈浮雕 / XP Luna 轻浮雕（上左亮、下右暗）/ 高对比 2px 白 /
      // 液态玻璃镜面高光 / 其余不描边（不留 1px 占位）
      .border(this.dockBorder())
      // Win98 浮雕的外圈（与 DialogShell 同一套画法：outline 画在边框外且不占布局）
      .outline(this.dockOutline())
      // 投影：液态玻璃取冷调（玻璃浮在彩色氛围底上，纯黑影显脏）；
      // Win98 靠凹凸边表达层级、高对比靠描边，两者都不加阴影
      .shadow({
        radius: this.dockShadowRadius(),
        color: this.themeLiquidGlass === 1 ? withAlpha('#1a3a6b', 38) : withAlpha('#000000', 45),
        offsetX: 0, offsetY: SP_XS
      })
    }
    .width(RAIL_W)
    .height('100%')
    .padding({ top: SP_S, bottom: SP_S, left: SP_XS, right: SP_XS })
    .alignItems(HorizontalAlign.Center)
    .backgroundColor(Color.Transparent)
  }
}
