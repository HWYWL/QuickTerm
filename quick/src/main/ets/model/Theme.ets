import { curves } from '@kit.ArkUI';

// ═══════════════════════════════════════════════════════════════════════════
// 颜色 token（运行时可切换）
//
// 这些 token 一律声明为 `export let` 而不是 const：切换外观主题时由
// applyUiPalette() 在本模块内重新赋值，ESM 的实时绑定让所有 import 方的
// 下一次读取直接拿到新值 —— 于是全仓库 800+ 处 `T_TEXT_PRIMARY` 这类引用
// 一个字都不用改。
//
// ⚠️ 但"重新读取"只发生在组件重建时 —— 这是整套机制唯一的坑：
//    ArkUI 的重绘依赖是「build 里真正读过某个状态」才建立的，光声明一个
//    @StorageProp('themeVer') 而不读它，切主题时该组件根本不会重建，界面会停在
//    旧色（实测表现：浅色主题下背景已经是浅色，某些面板的边框/文字却还是深色旧值）。
//    因此 applyAppTheme() 递增 themeVer 后，由 Index.build 读它并翻转分支，
//    把整棵子树销毁重建（见 Index.build 的注释），所有组件随之重新 build。
//
//    新增组件无需任何额外声明；但如果将来要改成细粒度刷新，记得「声明了还要在
//    build 里读到」才算数。
//
// 视图文件一律从这里 import COL_* 别名，不要在自己文件里写
// `const COL_FG = T_TEXT_PRIMARY` —— 那是模块加载时的一次性快照，切主题不跟。
// ═══════════════════════════════════════════════════════════════════════════

/** 一套完整的 UI 调色板（一个外观主题对应一套） */
export interface UiPalette {
  key: string;
  bgRoot: string;             // --df-bg
  bgPanel: string;            // --df-bg-panel
  bgPanelAlt: string;         // --df-bg-section-header
  bgElevated: string;         // --df-bg-hover
  bgHover: string;
  bgActive: string;
  tabActiveBg: string;
  tabActiveBorder: string;
  borderSubtle: string;
  borderStrong: string;
  textPrimary: string;
  textSecondary: string;
  textMuted: string;
  btnSecondary: string;
  btnSecondaryPress: string;
  accent: string;
  accentHover: string;
  accentPressed: string;
  success: string;
  warning: string;
  danger: string;
  deleteRed: string;
  termBg: string;
  termFg: string;
  inputBg: string;
  btnNeutral: string;
}

/** 原有主题（GitHub Dark）—— 与历史常量值一一对应，不得改动 */
export const PALETTE_ORIGINAL: UiPalette = {
  key: 'quickterm-original',
  bgRoot: '#0d1117',
  bgPanel: '#161b22',
  bgPanelAlt: '#12171f',
  bgElevated: '#1c2128',
  bgHover: '#1c2128',
  bgActive: '#30363d',
  tabActiveBg: '#0d1117',
  tabActiveBorder: '#30363d',
  borderSubtle: '#30363d',
  borderStrong: '#3d444d',
  textPrimary: '#c9d1d9',
  textSecondary: '#8b949e',
  textMuted: '#6e7681',
  btnSecondary: '#21262d',
  btnSecondaryPress: '#30363d',
  accent: '#3b82f6',
  accentHover: '#2563eb',
  accentPressed: '#1d4ed8',
  success: '#3fb950',
  warning: '#d29922',
  danger: '#ff7b72',
  deleteRed: '#f85149',
  termBg: '#0d1117',
  termFg: '#c9d1d9',
  inputBg: '#1b1d23',
  btnNeutral: '#30333c',
};

/**
 * Apple（磨砂玻璃）—— 按 awesome-design-md 的 apple/DESIGN.md 取值：
 *   canvas #ffffff · canvas-parchment #f5f5f7 · surface-pearl #fafafc
 *   ink == body #1d1d1f · ink-muted-80 #333333 · ink-muted-48 #7a7a7a
 *   Action Blue #0066cc（全系统唯一交互色）· Focus Blue #0071e3
 *   hairline #e0e0e0 · divider-soft #f0f0f0 · translucent chip #d2d2d7
 *
 * 「Elevation & Depth」规定磨砂来自 backdrop-filter blur + 半透明底
 * （`sub-nav-frosted` = parchment 80% + `saturate(180%) blur(20px)`），
 * 故本主题的表面刻意带透明度，由 DialogShell 的 backdropBlur 出磨砂。
 * 「Don'ts」要求不引入第二个强调色、不给卡片加阴影 —— 沿用。
 */
export const PALETTE_APPLE: UiPalette = {
  key: 'apple',
  bgRoot: '#ffffff',
  bgPanel: '#f5f5f7',
  bgPanelAlt: '#fafafc',
  bgElevated: '#ffffff',
  bgHover: '#f0f0f0',
  bgActive: '#e8e8ed',
  tabActiveBg: '#ffffff',
  tabActiveBorder: '#e0e0e0',
  borderSubtle: '#e0e0e0',
  borderStrong: '#d2d2d7',
  textPrimary: '#1d1d1f',
  textSecondary: '#333333',
  textMuted: '#7a7a7a',
  btnSecondary: '#f5f5f7',
  btnSecondaryPress: '#e8e8ed',
  accent: '#0066cc',
  accentHover: '#0071e3',
  accentPressed: '#0055b3',
  success: '#1d8a3f',
  warning: '#a86a00',
  danger: '#c9252d',
  deleteRed: '#d70015',
  termBg: '#ffffff',
  termFg: '#1d1d1f',
  inputBg: '#ffffff',
  btnNeutral: '#f0f0f0',
};

/**
 * Apple（液态玻璃）—— iOS 26 / macOS 26 的 Liquid Glass 观感。
 *
 * 与上面的「Apple 磨砂」共用同一套 Apple 色值来源（awesome-design-md 的
 * apple/DESIGN.md），差别在**材料**而非色相：
 *   磨砂 = 静态 backdrop-blur，表面偏 parchment（#f5f5f7），发丝描边；
 *   液态玻璃 = 更透亮的表面（近白、alpha 更低）+ 更活的氛围渐变底 +
 *              镜面高光描边（由 Index/DialogShell/ActivityBar 按 liquidGlass 标记叠加）。
 *
 * 文字仍取 ink/body 近黑（#0b1220，比 #1d1d1f 再冷一档）—— 玻璃面板透出的
 * 彩色氛围底会让纯黑更显脏，偏冷的中性近黑在彩色底上对比度最稳。
 * 描边取冷调蓝灰（#c9d6e6 系）而非中性灰，与玻璃的冷色高光同调。
 */
export const PALETTE_APPLE_LIQUID: UiPalette = {
  key: 'apple-liquid',
  bgRoot: '#eef3fa',
  bgPanel: '#ffffff',
  bgPanelAlt: '#f7faff',
  bgElevated: '#ffffff',
  bgHover: '#e9eef6',
  bgActive: '#dde5f0',
  tabActiveBg: '#ffffff',
  tabActiveBorder: '#c9d6e6',
  borderSubtle: '#c9d6e6',
  borderStrong: '#aec2d9',
  textPrimary: '#0b1220',
  textSecondary: '#2b3648',
  textMuted: '#6b7789',
  btnSecondary: '#eef3fa',
  btnSecondaryPress: '#dfe8f4',
  accent: '#0a84ff',
  accentHover: '#3399ff',
  accentPressed: '#0069d9',
  success: '#128a3f',
  warning: '#9a6300',
  danger: '#c9242c',
  deleteRed: '#d0021b',
  termBg: '#f7f9fc',
  termFg: '#0b1220',
  inputBg: '#ffffff',
  btnNeutral: '#e7edf6',
};

/**
 * 鸿蒙沉浸光感 · 浅色 —— 取自 HarmonyOS 系统资源（`sys.color.ohos_id_color_*`，非主观发挥）。
 *
 * 浅色模式取值对照：
 *   id_color_sub_background  #F1F3F5 → bgRoot（鸿蒙的页面底色，卡片垫在它上面）
 *   id_color_background      #FFFFFF → 表面（内容区 / 面板 / 侧栏，鸿蒙的卡片就是纯白）
 *   id_color_emphasize       #0A59F7 → accent（全系统唯一强调色）
 *   id_color_connected       #64BB5C → success
 *   id_color_alert           #ED6F21 → warning（橙）
 *   id_color_warning         #E84026 → danger / deleteRed（红）
 *   id_color_emphasize（深色档）#317AF7 → accentHover
 *   id_color_hover / click_effect 的 alpha → bgHover / bgActive
 *
 * 两处「规范未给、按规则派生」的情况，规则固定、不引入新色相：
 *   1. 文字与描边：规范给的是带 alpha 的值（text_primary #E5000000 / secondary #99000000
 *      / tertiary #66000000 / list_separator #33000000）。这里落成「合成到辅助背景色后的
 *      实色」—— 因为 T_TEXT_* 会直接当 fontColor 用，也可能被别的颜色函数取 substring，
 *      8 位 alpha 在那些路径上会出问题。黑色前景合成公式：c = (1 - a) × 背景色。
 *      故 90% 黑 → #181819，60% → #606162，40% → #919293，20% → #C1C2C4。
 *   2. 按下态 accentPressed：规范只给了 accent（#0A59F7）与深色档（#317AF7）两档，
 *      没有按下档，取 accent 降亮度约 12% 得 #0847C6（仍是同一色相）。
 */
export const PALETTE_HARMONY_LIGHT: UiPalette = {
  key: 'harmony-light',
  bgRoot: '#F1F3F5',            // id_color_sub_background
  bgPanel: '#FFFFFF',           // id_color_background
  bgPanelAlt: '#FFFFFF',
  bgElevated: '#FFFFFF',
  bgHover: '#DEE0E1',           // id_color_hover #0C000000 合成到 sub_background
  bgActive: '#D9DBDC',          // id_color_click_effect #19000000 合成到 sub_background
  tabActiveBg: '#FFFFFF',
  tabActiveBorder: '#C1C2C4',   // id_color_list_separator #33000000 合成
  borderSubtle: '#C1C2C4',
  borderStrong: '#A9AAAB',      // 30% 黑，在分隔线(20%)与四级(40%)之间插值
  textPrimary: '#181819',       // id_color_text_primary #E5000000 合成
  textSecondary: '#606162',     // id_color_text_secondary #99000000 合成
  textMuted: '#919293',         // id_color_text_tertiary #66000000 合成
  btnSecondary: '#D9DBDC',      // id_color_component_normal
  btnSecondaryPress: '#B5B6B8', // 25% 黑
  accent: '#0A59F7',            // id_color_emphasize
  accentHover: '#317AF7',       // id_color_emphasize 深色档
  accentPressed: '#0847C6',     // accent 降亮度 12%
  success: '#64BB5C',           // id_color_connected
  warning: '#ED6F21',           // id_color_alert
  danger: '#E84026',            // id_color_warning
  deleteRed: '#E84026',
  termBg: '#FFFFFF',            // id_color_background
  termFg: '#181819',
  inputBg: '#FFFFFF',
  btnNeutral: '#D9DBDC',
};

/**
 * 鸿蒙沉浸光感 · 深色 —— 同一套系统资源的深色模式档，全部有官方出处：
 *   id_color_background / sub_background 深色 #000000 → bgRoot 与各表面（纯黑）
 *   id_color_emphasize 深色 #317AF7 → accent；id_color_activated 深色 #5291FF → accentHover
 *   id_color_connected 深色 #5BA854 → success；id_color_alert 深色 #DB6B42 → warning
 *   id_color_warning 深色 #D94838 → danger / deleteRed
 *   id_color_text_primary/secondary/tertiary 深色 #DBFFFFFF / #99FFFFFF / #66FFFFFF
 *     → 合成到黑底得 #DBDBDB / #999999 / #666666（白色前景合成公式：c = a × 255）
 *   id_color_list_separator 深色 #33FFFFFF → #333333
 *   id_color_hover / click_effect 深色 #19FFFFFF / #26FFFFFF → #191919 / #262626
 * accentPressed 同浅色主题的理由，取官方强调色浅色档 #0A59F7（比深色档更沉）。
 *
 * 表面取纯黑而非深灰：鸿蒙深色模式的 background 就是 #000000，玻璃层靠
 * Index 压到 62%~68% 的 alpha 透出背后的弥散光晕 —— 这正是「沉浸光感」的观感来源。
 */
export const PALETTE_HARMONY_DARK: UiPalette = {
  key: 'harmony-dark',
  bgRoot: '#000000',
  bgPanel: '#000000',
  bgPanelAlt: '#000000',
  bgElevated: '#000000',
  bgHover: '#191919',           // id_color_hover #19FFFFFF
  bgActive: '#262626',          // id_color_click_effect #26FFFFFF
  tabActiveBg: '#000000',
  tabActiveBorder: '#333333',   // id_color_list_separator #33FFFFFF
  borderSubtle: '#333333',
  borderStrong: '#4D4D4D',      // 30% 白，同上插值规则
  textPrimary: '#DBDBDB',       // id_color_text_primary #DBFFFFFF
  textSecondary: '#999999',     // id_color_text_secondary #99FFFFFF
  textMuted: '#666666',         // id_color_text_tertiary #66FFFFFF
  btnSecondary: '#191919',      // id_color_component_normal #19FFFFFF
  btnSecondaryPress: '#262626',
  accent: '#317AF7',            // id_color_emphasize 深色档
  accentHover: '#5291FF',       // id_color_activated 深色档
  accentPressed: '#0A59F7',     // 官方强调色浅色档，比深色档更沉
  success: '#5BA854',           // id_color_connected 深色档
  warning: '#DB6B42',           // id_color_alert 深色档
  danger: '#D94838',            // id_color_warning 深色档
  deleteRed: '#D94838',
  termBg: '#000000',
  termFg: '#DBDBDB',
  inputBg: '#191919',
  btnNeutral: '#262626',
};

/** 主题 key → 调色板（未知 key 回退原有） */
export function paletteOf(key: string): UiPalette {
  if (key === PALETTE_APPLE.key) {
    return PALETTE_APPLE;
  }
  if (key === PALETTE_APPLE_LIQUID.key) {
    return PALETTE_APPLE_LIQUID;
  }
  if (key === PALETTE_HARMONY_LIGHT.key) {
    return PALETTE_HARMONY_LIGHT;
  }
  if (key === PALETTE_HARMONY_DARK.key) {
    return PALETTE_HARMONY_DARK;
  }
  return PALETTE_ORIGINAL;
}

// ── 当前生效的颜色 token。export let：可被 applyUiPalette 重新赋值 ──────────
export let T_BG_ROOT: string = PALETTE_ORIGINAL.bgRoot;
export let T_BG_PANEL: string = PALETTE_ORIGINAL.bgPanel;
export let T_BG_PANEL_ALT: string = PALETTE_ORIGINAL.bgPanelAlt;
export let T_BG_ELEVATED: string = PALETTE_ORIGINAL.bgElevated;
export let T_BG_HOVER: string = PALETTE_ORIGINAL.bgHover;
export let T_BG_ACTIVE: string = PALETTE_ORIGINAL.bgActive;
export let T_TAB_ACTIVE_BG: string = PALETTE_ORIGINAL.tabActiveBg;
export let T_TAB_ACTIVE_BORDER: string = PALETTE_ORIGINAL.tabActiveBorder;
export let T_BORDER_SUBTLE: string = PALETTE_ORIGINAL.borderSubtle;
export let T_BORDER_STRONG: string = PALETTE_ORIGINAL.borderStrong;
export let T_TEXT_PRIMARY: string = PALETTE_ORIGINAL.textPrimary;
export let T_TEXT_SECONDARY: string = PALETTE_ORIGINAL.textSecondary;
export let T_TEXT_MUTED: string = PALETTE_ORIGINAL.textMuted;
export let T_BTN_SECONDARY: string = PALETTE_ORIGINAL.btnSecondary;
export let T_BTN_SECONDARY_PRESS: string = PALETTE_ORIGINAL.btnSecondaryPress;
export let T_ACCENT: string = PALETTE_ORIGINAL.accent;
export let T_ACCENT_HOVER: string = PALETTE_ORIGINAL.accentHover;
export let T_ACCENT_PRESSED: string = PALETTE_ORIGINAL.accentPressed;
export let T_SUCCESS: string = PALETTE_ORIGINAL.success;
export let T_WARNING: string = PALETTE_ORIGINAL.warning;
export let T_DANGER: string = PALETTE_ORIGINAL.danger;
export let T_DELETE_RED: string = PALETTE_ORIGINAL.deleteRed;
export let T_TERM_BG: string = PALETTE_ORIGINAL.termBg;
export let T_TERM_FG: string = PALETTE_ORIGINAL.termFg;
export let T_INPUT_BG: string = PALETTE_ORIGINAL.inputBg;
export let T_BTN_NEUTRAL: string = PALETTE_ORIGINAL.btnNeutral;

// ── 视图侧惯用别名。原先各文件各自 `const COL_X = T_X`（模块加载时快照，
//    切主题不跟随），现统一由此处以 export let 暴露，由 applyUiPalette 同步。
//    注意 COL_PANEL 的含义全应用统一为 T_BG_ELEVATED（AiChatPanel 曾用
//    T_BG_PANEL，已按统一语义改为从本模块导入）。                                ──
export let COL_BG: string = T_TERM_BG;
export let COL_SIDEBAR: string = T_BG_PANEL_ALT;
export let COL_PANEL: string = T_BG_ELEVATED;
export let COL_BORDER: string = T_BORDER_SUBTLE;
export let COL_BORDER_STRONG: string = T_BORDER_STRONG;
export let COL_FG: string = T_TEXT_PRIMARY;
export let COL_FG_SECONDARY: string = T_TEXT_SECONDARY;
export let COL_FG_DIM: string = T_TEXT_MUTED;
export let COL_ACCENT: string = T_ACCENT;
export let COL_GREEN: string = T_SUCCESS;
export let COL_RED: string = T_DANGER;
export let COL_TERM_FG: string = T_TERM_FG;

/**
 * 应用一套调色板：重新赋值全部颜色 token 与视图别名。
 *
 * 调用方（Index.applyAppTheme）随后必须递增 AppStorage 的 `themeVer`，
 * 否则各组件不会重建，界面上仍是旧色。
 */
export function applyUiPalette(key: string): void {
  const p = paletteOf(key);
  T_BG_ROOT = p.bgRoot;
  T_BG_PANEL = p.bgPanel;
  T_BG_PANEL_ALT = p.bgPanelAlt;
  T_BG_ELEVATED = p.bgElevated;
  T_BG_HOVER = p.bgHover;
  T_BG_ACTIVE = p.bgActive;
  T_TAB_ACTIVE_BG = p.tabActiveBg;
  T_TAB_ACTIVE_BORDER = p.tabActiveBorder;
  T_BORDER_SUBTLE = p.borderSubtle;
  T_BORDER_STRONG = p.borderStrong;
  T_TEXT_PRIMARY = p.textPrimary;
  T_TEXT_SECONDARY = p.textSecondary;
  T_TEXT_MUTED = p.textMuted;
  T_BTN_SECONDARY = p.btnSecondary;
  T_BTN_SECONDARY_PRESS = p.btnSecondaryPress;
  T_ACCENT = p.accent;
  T_ACCENT_HOVER = p.accentHover;
  T_ACCENT_PRESSED = p.accentPressed;
  T_SUCCESS = p.success;
  T_WARNING = p.warning;
  T_DANGER = p.danger;
  T_DELETE_RED = p.deleteRed;
  T_TERM_BG = p.termBg;
  T_TERM_FG = p.termFg;
  T_INPUT_BG = p.inputBg;
  T_BTN_NEUTRAL = p.btnNeutral;

  COL_BG = T_TERM_BG;
  COL_SIDEBAR = T_BG_PANEL_ALT;
  COL_PANEL = T_BG_ELEVATED;
  COL_BORDER = T_BORDER_SUBTLE;
  COL_BORDER_STRONG = T_BORDER_STRONG;
  COL_FG = T_TEXT_PRIMARY;
  COL_FG_SECONDARY = T_TEXT_SECONDARY;
  COL_FG_DIM = T_TEXT_MUTED;
  COL_ACCENT = T_ACCENT;
  COL_GREEN = T_SUCCESS;
  COL_RED = T_DANGER;
  COL_TERM_FG = T_TERM_FG;
}


// ============================================================================
// 设计基座（P1）
// 上方颜色为既有常量，保持原值不动，避免影响现存 UI。
// 以下为唯一 token 来源，新代码一律引用这里。
// 旧的 FS_/RADIUS_ 常量与散落的间距/圆角/动效数值已在 P4 全量迁移，定义已删除。
// ============================================================================

// ── 动效时长（对齐系统四档，不要自创数值）────────────────────────────────
export const DUR_MICRO: number = 100;   // 点按反馈、图标状态切换
export const DUR_BASE: number = 200;    // 淡入淡出、气泡、内容交叉
export const DUR_PANEL: number = 300;   // 弹窗 / 侧栏 / 抽屉进出
export const DUR_LARGE: number = 400;   // 全屏转场、大幅布局位移

// ── 动效曲线 ──────────────────────────────────────────────────────────────
export const CURVE_STD: Curve = Curve.FastOutSlowIn;      // 标准：多数状态过渡
export const CURVE_ENTER: Curve = Curve.FastOutLinearIn;  // 进场：先快后慢
export const CURVE_EXIT: Curve = Curve.LinearOutSlowIn;   // 退场：先慢后快
export const CURVE_SCROLL: Curve = Curve.Friction;        // 滑动 / 弹性滚动

// 弹簧曲线：折叠、拖拽吸附、开关等需要"物理感"的场景
export function curveSpring(response: number = 0.35, damping: number = 0.85): ICurve {
  return curves.springMotion(response, damping);
}

// ── 间距（8vp 栅格，替代满地的 2/3/4）────────────────────────────────────
export const SP_XS: number = 4;
export const SP_S: number = 8;
export const SP_M: number = 12;
export const SP_L: number = 16;
export const SP_XL: number = 24;
export const SP_XXL: number = 32;

// ── 圆角（平板档位，替代 4/6/10）─────────────────────────────────────────
export const RAD_XS: number = 6;
export const RAD_S: number = 8;
export const RAD_M: number = 12;
export const RAD_L: number = 16;
export const RAD_XL: number = 24;
export const RAD_FULL: number = 999;

// ── 字阶（对齐系统，替代 11/12/13）───────────────────────────────────────
// 注意：终端本身字号由 termFontPx 偏好独立控制，不在此列。
export const FONT_XS: number = 12;
export const FONT_S: number = 14;
export const FONT_M: number = 16;
export const FONT_L: number = 18;
export const FONT_XL: number = 20;
export const FONT_XXL: number = 24;
export const FONT_TITLE: number = 30;

// ── 触控 ──────────────────────────────────────────────────────────────────
export const TOUCH_MIN: number = 48;    // 最小触控热区（系统建议值）
export const TOUCH_ICON: number = 28;   // 工具栏图标视觉盒尺寸

// ============================================================================
// 弹窗 / 浮层（P2）
//
// P2 之前，弹窗的骨架在各文件里重复实现，且细节互不一致：
//   蒙层 34 处硬编码、4 种 alpha（#00000080 / 88 / E6 / 01）；
//   进场动画 25 处手写、3 种 scale（0.94 / 0.96 / 0.92）；
//   面板圆角 RADIUS_LG(10) 与 RADIUS_MD(6) 混用；
//   面板宽度 '80%' / 340 / 380 / 520 混用；
//   「面板底色按弹窗透明度合成」这段逻辑在 4 处各写了一份副本。
// 以下 token 与 withAlpha() 用于收敛上述分歧，新弹窗一律经 DialogShell 渲染。
// ============================================================================

// 蒙层：取历史用法中的多数派（15+ 文件），替代 #00000080 / #00000088 / #00000001
export const DIALOG_MASK: string = '#000000E6';

// 输入框底色 / 中性按钮底色的声明已上移到颜色 token 区（随主题切换）

// 面板卡片
export const DIALOG_RADIUS: number = RAD_M;      // 12：替代旧 RADIUS_LG(10)/RADIUS_MD(6) 混用
export const DIALOG_BLUR: number = 24;           // backdropBlur 半径（沿用既有值）
export const DIALOG_MAX_H: string = '88%';       // 面板最大高度占比

// 宽度档位：替代散落的 '80%' / 340 / 380 / 520
export const DIALOG_W_S: number = 340;           // 单列表单、属性查看
export const DIALOG_W_M: number = 380;           // 多行内容确认
export const DIALOG_W_L: number = 520;           // 图文并排（关于页）
export const DIALOG_W_RATIO: string = '90%';     // 随窗口自适应（窄屏兜底）

// 进场：缩放起点取历史多数派 0.94（个例 0.92 / 0.96 一并收敛）
export const DIALOG_ENTER_SCALE: number = 0.94;

/**
 * 面板 / 蒙层底色合成：把 '#RRGGBB' 按不透明度百分比（0-100）转成 '#AARRGGBB'。
 *
 * 收敛前这段逻辑在 Index.ets、PasteConfirmDialog、MonitorDialog、FilePropsDialog
 * 等 4 处各有一份同名 panelBlur() 副本，行为一致但维护分散。
 * 此处为唯一实现，弹窗透明度偏好统一经它生效。
 */
export function withAlpha(hex: string, opacityPct: number): string {
  const p = Math.min(100, Math.max(0, opacityPct));
  const a = Math.round(p * 2.55).toString(16).padStart(2, '0');
  return '#' + a + hex.substring(1);
}
