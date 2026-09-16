// 左侧功能栏（Activity Bar）
//
// 位置：窗口最左侧的窄图标条（56vp），**不随侧栏一起折叠** —— 它同时承担侧栏
//      折叠后的恢复入口（与 TabBarView 里那两个箭头图标的职责一致）。
// 形态：外侧留白 + 内侧半透明胶囊底座 + 投影的「悬浮 dock」，与壁纸下的蒙层叠加，
//      因此外轨保持透明、只有底座承担底色。底座不透明度取独立设置项「dock 活动栏透明度」
//      （AppStorage: dockOpacity，默认 65%），与弹窗透明度互不影响。
// 交互：单击切换左侧栏当前功能页；再次单击当前项 = 折叠侧栏（对齐 VS Code 活动栏）；
//      悬停高亮 + 名称气泡。
// 图标：优先取系统符号库中本项目已在使用的名字（见各文件 sys.symbol.*），
//      不引入未被验证过的资源名，避免运行期图标缺失 / 构建期资源找不到。
//      例外：AI 与容器两项的系统符号里没有语义合适的 —— AI 用 textformat 会变成
//      「字体」的意思（UIPrefsDialog 已在用），容器的 square_grid_2x2 只是个方格，
//      看不出是 Docker。故各自绘单色 SVG（app.media.ic_ai_sparkle / ic_docker），
//      走 Image + fillColor，颜色仍随选中态走。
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
  onSelect: (key: string) => void = (_k: string): void => {};
  onToggleSidebar: () => void = (): void => {};
  // 悬停项 key（''=无）；同一条目同时驱动背景高亮与名称气泡
  @State hoverKey: string = '';
  // 底座不透明度：设置里「dock 活动栏透明度」的 AppStorage 副本，滑条一动这里跟着变
  @StorageProp('dockOpacity') dockOpacity: number = 65;

  // 功能项：数组顺序即栏内自上而下的顺序
  // 容器页从「监控」里拆出来单列：它原先只是监控栏底部一行 20px 的摘要（还要求
  // docker 可用才渲染），不看监控栏的人根本发现不了；单列成一级入口后，未装 Docker
  // 也有引导页，不再依赖监控栏的显隐。
  private items: ActivityItem[] = [
    { key: ACT_SESSION, icon: $r('sys.symbol.pc'), label: '会话' },
    { key: ACT_FILES, icon: $r('sys.symbol.folder'), label: '文件' },
    { key: ACT_MONITOR, icon: $r('sys.symbol.eye'), label: '监控' },
    { key: ACT_DOCKER, icon: $r('app.media.ic_docker'), label: '容器', svg: true },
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
    .bindPopup(this.hoverKey === it.key, {
      message: it.label,
      placement: Placement.Right,
    })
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
    .bindPopup(this.hoverKey === 'collapse', {
      message: this.collapsed ? '展开侧栏' : '收起侧栏',
      placement: Placement.Right,
    })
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
      .backgroundColor(withAlpha(T_BG_PANEL, this.dockOpacity))
      .shadow({ radius: RAD_M, color: withAlpha('#000000', 45), offsetX: 0, offsetY: SP_XS })
    }
    .width(RAIL_W)
    .height('100%')
    .padding({ top: SP_S, bottom: SP_S, left: SP_XS, right: SP_XS })
    .alignItems(HorizontalAlign.Center)
    .backgroundColor(Color.Transparent)
  }
}
