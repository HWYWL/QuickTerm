// 左侧功能栏（Activity Bar）
//
// 位置：窗口最左侧的窄图标条（44vp），**不随侧栏一起折叠** —— 它同时承担侧栏
//      折叠后的恢复入口（与 TabBarView 里那两个箭头图标的职责一致）。
// 交互：单击切换左侧栏当前功能页；再次单击当前项 = 折叠侧栏（对齐 VS Code 活动栏）；
//      悬停高亮 + 名称气泡。
// 图标：一律取系统符号库中本项目已在使用的名字（见各文件 sys.symbol.*），
//      不引入未被验证过的资源名，避免运行期图标缺失 / 构建期资源找不到。
import { T_TEXT_PRIMARY, T_TEXT_SECONDARY, T_TEXT_MUTED, T_BG_PANEL, T_BORDER_SUBTLE,
  T_ACCENT, RAD_S, SP_S } from '../model/Theme';

// 功能标识：父组件按它决定左侧栏渲染哪个面板
export const ACT_SESSION: string = 'session';
export const ACT_FILES: string = 'files';
export const ACT_MONITOR: string = 'monitor';
export const ACT_AI: string = 'ai';

interface ActivityItem {
  key: string;
  icon: Resource;
  label: string;
}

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

  // 功能项：数组顺序即栏内自上而下的顺序
  private items: ActivityItem[] = [
    { key: ACT_SESSION, icon: $r('sys.symbol.pc'), label: '会话' },
    { key: ACT_FILES, icon: $r('sys.symbol.folder'), label: '文件' },
    { key: ACT_MONITOR, icon: $r('sys.symbol.eye'), label: '监控 / Docker' },
    { key: ACT_AI, icon: $r('sys.symbol.textformat'), label: 'AI 对话' },
  ];

  // 选中态：侧栏折叠时不再算「停留」在该功能上（避免栏里还亮着但右侧空着）
  private isOn(key: string): boolean {
    return this.active === key && !this.collapsed;
  }

  @Builder
  railItem(it: ActivityItem) {
    Row() {
      // 选中指示条：贴栏左缘（对齐 VS Code 活动栏）
      Row()
        .width(3)
        .height(20)
        .borderRadius(2)
        .backgroundColor(this.isOn(it.key) ? T_ACCENT : Color.Transparent)
      SymbolGlyph(it.icon)
        .fontSize(18)
        .fontColor([this.isOn(it.key) ? T_TEXT_PRIMARY : T_TEXT_SECONDARY])
        .layoutWeight(1)
      // 右侧占位：与指示条等宽，保证图标在 44 宽栏内水平居中
      Row().width(3)
    }
    .width('100%')
    .height(40)
    .borderRadius(RAD_S)
    .backgroundColor(this.hoverKey === it.key ? T_BG_PANEL : Color.Transparent)
    .alignItems(VerticalAlign.Center)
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

  build() {
    Column() {
      ForEach(this.items, (it: ActivityItem) => {
        this.railItem(it)
      }, (it: ActivityItem): string => it.key)

      // 撑开剩余高度，把折叠按钮压到底部
      Blank()

      // 底部：侧栏折叠 / 展开（「文件 / 监控 / AI」页没有各自的折叠钮，这里统一兜底）
      Column() {
        Row() {
          SymbolGlyph(this.collapsed ? $r('sys.symbol.arrow_right_to_line') : $r('sys.symbol.arrow_left_to_line'))
            .fontSize(16)
            .fontColor([T_TEXT_MUTED])
        }
        .width('100%')
        .height(40)
        .borderRadius(RAD_S)
        .justifyContent(FlexAlign.Center)
        .backgroundColor(this.hoverKey === 'collapse' ? T_BG_PANEL : Color.Transparent)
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
      .width('100%')
      .border({ width: { top: 1 }, color: T_BORDER_SUBTLE })
    }
    .width(44)
    .height('100%')
    .padding({ top: SP_S, bottom: SP_S })
    .alignItems(HorizontalAlign.Center)
    // 壁纸模式下透出蒙层（与三栏其余容器一致）
    .backgroundColor(Color.Transparent)
    .border({ width: { right: 1 }, color: T_BORDER_SUBTLE })
  }
}
