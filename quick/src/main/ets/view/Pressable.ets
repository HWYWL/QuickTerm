// 统一的可按压元素基座（P1）
//
// 解决两个横切问题：
//   1. 全项目 320 处 .onClick 里只有 42 处配了 .clickEffect —— 点下去没有任何反馈；
//   2. 工具栏图标视觉盒只有 28vp，低于系统建议的最小触控热区 48vp，密集区容易误触。
//
// 用法：用 PressableIcon / PressableImageIcon 替代「裸 SymbolGlyph + onClick」的写法。
//       需要「悬停显示名称」时传 tip；留空则不挂载气泡（判定见 TipsEffect）。
// 注意：ArkUI 自定义组件不能从外部链式调用 .margin()，因此常用的右间距做成入参。
// 说明：本项目不做触觉反馈，因此不声明 ohos.permission.VIBRATE，
//       按压反馈全部由视觉（clickEffect）承担。
import { T_TEXT_SECONDARY, RAD_S } from '../model/Theme';

/**
 * 构造热区：元素视觉为 size×size，热区扩到 (size+2*padX)×(size+2*padY)。
 *
 * 为什么不直接无条件给到系统建议的 48vp：密集区域里热区一旦超过元素间距就会
 * 与相邻元素重叠，点击最终落到谁身上取决于绘制顺序，行为变得不可预测。
 * 因此 P1 采用「不越界、不重叠」的保守扩展；真正达到 48vp 需要先按 P3 放大
 * 工具栏本身的尺寸。
 */
export function hitRegion(size: number, padX: number, padY: number): Rectangle {
  return { x: -padX, y: -padY, width: size + padX * 2, height: size + padY * 2 };
}

@Component
export struct PressableIcon {
  @Prop icon: Resource = $r('sys.symbol.gearshape');
  @Prop glyph: number = 17;                            // 字形大小
  @Prop box: number = 28;                              // 视觉盒尺寸
  @Prop tint: string = T_TEXT_SECONDARY;               // 图标颜色
  @Prop level: ClickEffectLevel = ClickEffectLevel.LIGHT;
  // 热区扩展量：默认值对应「间距 32vp / 栏高 36vp」的工具栏，恰好不重叠也不越界
  @Prop padX: number = 2;
  @Prop padY: number = 4;
  @Prop marginRight: number = 4;
  @Prop iconId: string = '';
  @Prop tip: string = '';                              // 悬停名称气泡；留空 = 不显示
  onTap: () => void = (): void => {};

  build() {
    SymbolGlyph(this.icon)
      .fontSize(this.glyph)
      .fontColor([this.tint])
      .width(this.box)
      .height(this.box)
      .borderRadius(RAD_S)
      .margin({ right: this.marginRight })
      .id(this.iconId)
      .responseRegion(hitRegion(this.box, this.padX, this.padY))
      .clickEffect({ level: this.level })
      .onClick((): void => {
        this.onTap();
      })
      .attributeModifier(new TipsEffect(this.tip))
  }
}

/**
 * 位图 / 自绘 SVG 版的 PressableIcon。
 *
 * 系统符号库里没有能表达「容器」「资产」这类业务概念的图标，只能走 app.media 自绘，
 * 而 PressableIcon 只吃 SymbolGlyph，于是这些格子曾经是手写的 Image —— 盒尺寸、右间距、
 * 热区扩展量散落在各调用点，改一处忘一处就会出现「这个图标比旁边挤」的间距不一致。
 *
 * 这里把同一套尺寸约定收拢成组件，与 PressableIcon 的默认值保持一致：
 * 盒 box、右间距 marginRight、热区扩展 padX/padY 三者对齐，网格才均匀。
 *
 * 与 PressableIcon 的唯一差异是绘制方式：SymbolGlyph 是字形居中在 box 里（自带留白），
 * 而 Image 的宽高就是绘制尺寸，必须靠 inset 主动内缩，否则墨迹会贴满盒子显得偏大。
 */
@Component
export struct PressableImageIcon {
  @Prop icon: Resource = $r('app.media.ic_asset');
  @Prop box: number = 28;                              // 视觉盒尺寸
  @Prop inset: number = 5;                             // 盒内留白：28 - 2*5 = 18vp 墨迹
  @Prop tint: string = T_TEXT_SECONDARY;               // 覆盖 SVG 单色填充
  @Prop level: ClickEffectLevel = ClickEffectLevel.LIGHT;
  @Prop padX: number = 2;
  @Prop padY: number = 4;
  @Prop marginRight: number = 4;
  @Prop iconId: string = '';
  @Prop tip: string = '';                              // 悬停名称气泡；留空 = 不显示
  onTap: () => void = (): void => {};

  build() {
    Image(this.icon)
      .width(this.box)
      .height(this.box)
      .padding(this.inset)
      .fillColor(this.tint)
      .borderRadius(RAD_S)
      .margin({ right: this.marginRight })
      .id(this.iconId)
      .responseRegion(hitRegion(this.box, this.padX, this.padY))
      .clickEffect({ level: this.level })
      .onClick((): void => {
        this.onTap();
      })
      .attributeModifier(new TipsEffect(this.tip))
  }
}

/**
 * 单行接入的按压反馈修饰器。
 *
 * PressableIcon 只适合「裸 SymbolGlyph」这一类；存量里大量可点击元素是
 * Row / Column / Button，换成组件要重构结构、还要处理自定义组件无法外挂
 * margin 的问题，代价太高。AttributeModifier 可以在不改变元素结构的前提下，
 * 只往链式调用末尾追加一个 .attributeModifier(...) 就补上 clickEffect。
 */
export class PressEffect implements AttributeModifier<CommonAttribute> {
  private level: ClickEffectLevel;
  private scale: number;

  constructor(level: ClickEffectLevel, scale: number) {
    this.level = level;
    this.scale = scale;
  }

  applyNormalAttribute(instance: CommonAttribute): void {
    instance.clickEffect({ level: this.level, scale: this.scale });
  }
}

// 工具栏图标、菜单项、小按钮
export const PRESS_LIGHT: PressEffect = new PressEffect(ClickEffectLevel.LIGHT, 0.94);
// 会话卡片、文件行、大块可点区域
export const PRESS_HEAVY: PressEffect = new PressEffect(ClickEffectLevel.HEAVY, 0.96);

/**
 * 悬停名称气泡（bindTips）修饰器。
 *
 * 气泡文案每个调用点都不一样，做不成 PRESS_LIGHT 那样的共享常量，所以这里把
 * 「空文案不挂载」的判断收进 applyNormalAttribute：调用点只声明 tip 即可，
 * 没填 tip 的图标不会在悬停时弹出一个空气泡。
 *
 * 不用 bindPopup 替代：bindPopup 默认 autoCancel，气泡弹出期间落在气泡外的点击
 * 会被它消费用于关闭气泡，于是「悬停→单击」会点不动（见 ActivityBar 的同类踩坑）。
 * bindTooltip 在 HarmonyOS 26 的 SDK 里已移除，所以这里只能用 bindTips。
 */
export class TipsEffect implements AttributeModifier<CommonAttribute> {
  private message: string;

  constructor(message: string) {
    this.message = message;
  }

  applyNormalAttribute(instance: CommonAttribute): void {
    if (this.message.length > 0) {
      instance.bindTips(this.message);
    }
  }
}
