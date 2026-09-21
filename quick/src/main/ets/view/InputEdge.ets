// 输入框统一描边。
//
// 背景：全项目 60 处输入框（55 个 TextInput + 5 个 TextArea）原先没有任何一处带 border，
// 边界只靠底色与面板的色差表达。而那批底色里 32 处是硬编码的 '#33FFFFFF'（20% 白）——
// 叠在暗面板上色差本就很小，切到浅色主题（Apple / 鸿蒙，面板纯白）后更是白叠白，
// 输入框完全看不出边界。这就是「很多输入框没有边框 / 颜色很模糊」的成因。
//
// 做法：把描边收成一个 AttributeModifier，调用点只追加一行 .attributeModifier(INPUT_EDGE)。
// 不改变元素结构、不碰各站点已有的底色与尺寸 —— 换成组件包装器的代价见 Pressable.ets 的说明
// （自定义组件无法从外部链式调用 .margin()，且 60 处全要改 props）。
//
// 颜色取主题 token 而不是写死 hex：写死一个值在浅色主题上必然失效，那正是本次要修的问题本身。
// 这里用 **T_TEXT_MUTED（中性文字色）而不是 T_BORDER_STRONG**：后者在浅色主题下很清晰
// （对面板 2.3~12.9:1），但在两套暗色主题里与面板只有 1.6~2.0:1 —— 因为暗色主题的
// 「输入框底（20% 白叠在暗面板上）比描边色本身还亮」，两者贴得太近。文字色是「在任意面板上
// 都必须可读」的档位，八套调色板下天然有对比度，正是描边需要的那条下限。
import { T_BORDER_SUBTLE, T_INPUT_BG, T_TEXT_MUTED } from '../model/Theme';

/**
 * 输入框描边，默认 1px T_TEXT_MUTED（八套调色板下都与面板有对比度，理由见文件头）。
 *
 * 浮雕主题（Windows 98）单独一支：那套 UI 里输入框是**凹陷**边 —— 上/左暗、下/右亮，
 * 与 DialogShell / ActivityBar 的凸起边正好相反（色值沿用 DialogShell 那套浮雕用色，
 * 保持同一套语言）。同时把底压成调色板的 inputBg（Win98 = COLOR_WINDOW 纯白）：
 * Win98 面板是 #C0C0C0，而多数站点给输入框的底是 20% 白（合成后 ≈ #CCCCCC），
 * 灰叠灰同样分不出边界，只描边不够。
 *
 * 只在浮雕主题下改底，是为了不动其余主题的现有观感 —— 它们的问题是不描边，不是底色。
 * 取 AppStorage 而非 @StorageProp：AppStorage 读值与颜色 token（export let）一样，
 * 依赖「切主题时整棵子树销毁重建」这一既有机制重新生效，不额外做响应式。
 */
export class InputEdgeEffect implements AttributeModifier<CommonAttribute> {
  applyNormalAttribute(instance: CommonAttribute): void {
    if (AppStorage.get<number>('themeBevel') === 1) {
      instance.border({
        width: 1,
        color: { top: T_BORDER_SUBTLE, left: T_BORDER_SUBTLE, bottom: '#FFFFFF', right: '#FFFFFF' }
      });
      instance.backgroundColor(T_INPUT_BG);
      return;
    }
    instance.border({ width: 1, color: T_TEXT_MUTED });
  }
}

export const INPUT_EDGE: InputEdgeEffect = new InputEdgeEffect();
