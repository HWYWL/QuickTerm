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

/** 百搭主题（GitHub Dark）—— 与历史常量值一一对应，不得改动 */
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

/**
 * Windows 98 —— 经典 3D 控件观感。取色来自 Win98 的控件配色（SystemColors）：
 *   COLOR_BTNFACE     #C0C0C0 → 根背景 / 面板 / 侧栏 / 按钮面（整个 UI 的底色）
 *   COLOR_WINDOW      #FFFFFF → 窗口客户区（本应用映射到输入框、终端以外的白底）
 *   COLOR_WINDOWTEXT  #000000 → 一级文字
 *   COLOR_GRAYTEXT    #808080 → 三级文字（原生的「禁用文字灰」）
 *   COLOR_BTNSHADOW   #808080 → 弱描边（浮雕的暗侧内圈）
 *   COLOR_BTNTEXT     #000000 → 强描边（浮雕最外圈的纯黑）
 *   COLOR_HIGHLIGHT   #000080 → accent（选中/标题栏深蓝，全系统唯一强调色）
 *   标题栏渐变         #000080 → #1084D0（活动窗口标题栏，accentHover 取下端）
 *
 * 语义色不在 Win98 的控件配色里（它是 16 色 VGA 时代），故取 VGA 调色板的对应色相：
 *   绿 #008000 / 暗黄 #808000 / 红 #C00000。红比 VGA 的 #800000 提亮一档 ——
 *   纯 #800000 在 #C0C0C0 上对比度不足，语义色需要可读。
 *
 * 这是唯一一个「形态」与色值同等重要的主题：它同时把全应用圆角清零
 * （见 applyUiPalette 的 radii 段），并在 DialogShell / ActivityBar 上绘制浮雕边。
 */
export const PALETTE_WIN98: UiPalette = {
  key: 'win98',
  bgRoot: '#C0C0C0',            // COLOR_BTNFACE
  bgPanel: '#C0C0C0',
  bgPanelAlt: '#C0C0C0',
  bgElevated: '#C0C0C0',
  bgHover: '#DFDFDF',           // 凸起面的高光色，兼作悬停底
  bgActive: '#A8A8A8',          // 按下态：面色压暗（原生靠凹陷边表达，这里再给一档色差）
  tabActiveBg: '#C0C0C0',
  tabActiveBorder: '#FFFFFF',   // 活动标签的上/左高光
  borderSubtle: '#808080',      // COLOR_BTNSHADOW
  borderStrong: '#000000',      // COLOR_BTNTEXT
  textPrimary: '#000000',       // COLOR_WINDOWTEXT
  textSecondary: '#404040',
  textMuted: '#808080',         // COLOR_GRAYTEXT
  btnSecondary: '#C0C0C0',
  btnSecondaryPress: '#A8A8A8',
  accent: '#000080',            // COLOR_HIGHLIGHT
  accentHover: '#1084D0',       // 标题栏渐变下端
  accentPressed: '#000060',
  success: '#008000',           // VGA green
  warning: '#808000',           // VGA dark yellow
  danger: '#C00000',
  deleteRed: '#C00000',
  termBg: '#000000',
  termFg: '#C0C0C0',            // 经典控制台：浅灰字压黑底
  inputBg: '#FFFFFF',           // COLOR_WINDOW
  btnNeutral: '#C0C0C0',
};

/**
 * Windows XP（Luna）—— 取 XP 的 SystemColors 与 Luna 视觉样式色值：
 *   COLOR_3DFACE        #ECE9D8 → 根背景 / 面板 / 按钮面（XP 的奶油面色，辨识度最高的一笔）
 *   COLOR_WINDOW        #FFFFFF → 客户区 / 输入框
 *   COLOR_WINDOWTEXT    #000000 → 一级文字
 *   COLOR_GRAYTEXT        #808080 → 三级文字（禁用灰）
 *   COLOR_3DSHADOW      #ACA899 → 按下态
 *   COLOR_HIGHLIGHT     #316AC5 → accent（XP 的选中蓝，比 Win9x 的 #000080 亮而柔）
 *   Luna 活动标题栏渐变   #0054E3 → #3F8CF3（accentHover 取下端深蓝，accentPressed 取窗口框深蓝）
 *   Luna 窗口外框         #003C74 → borderStrong
 *   XP 扁平输入框边框     #7F9DB9 → borderSubtle / 活动标签描边（这一条是 XP 最好认的细节之一）
 *   Luna 开始按钮绿       #3C9A00 → success
 *
 * 语义色不在 XP 的 SystemColors 里（那套只有系统控件色），取 XP 错误/警告图标一族：
 * 红 #CC0000、琥珀 #C97A00。
 * bgHover / bgActive 规范未给独立档位，按面色 ±8% 明度派生，不引入新色相。
 *
 * 注意 accent 被约束为「配白字可读」：库里 85+ 处按钮写死了 fontColor(Color.White) 配
 * 强调色底，所以强调色必须够深。XP 的 #316AC5 配白字约 5.3:1，达标。
 */
export const PALETTE_WINXP: UiPalette = {
  key: 'winxp',
  bgRoot: '#ECE9D8',            // COLOR_3DFACE
  bgPanel: '#ECE9D8',
  bgPanelAlt: '#ECE9D8',
  bgElevated: '#ECE9D8',
  bgHover: '#F5F3E8',           // 面色提亮一档（派生）
  bgActive: '#D6D2C0',          // 面色压暗一档（派生）
  tabActiveBg: '#FFFFFF',
  tabActiveBorder: '#7F9DB9',   // XP 扁平输入框边框
  borderSubtle: '#7F9DB9',
  borderStrong: '#003C74',      // Luna 窗口外框深蓝
  textPrimary: '#000000',
  textSecondary: '#333333',
  textMuted: '#808080',         // COLOR_GRAYTEXT
  btnSecondary: '#ECE9D8',
  btnSecondaryPress: '#D6D2C0',
  accent: '#316AC5',            // COLOR_HIGHLIGHT（配白字 5.3:1）
  accentHover: '#0054E3',       // Luna 活动标题栏左端
  accentPressed: '#003C74',     // Luna 窗口外框
  success: '#3C9A00',           // Luna 开始按钮绿
  warning: '#C97A00',
  danger: '#CC0000',
  deleteRed: '#CC0000',
  termBg: '#000000',            // XP 自带控制台是黑底（配 solidTerminal）
  termFg: '#CCCCCC',
  inputBg: '#FFFFFF',
  btnNeutral: '#D6D2C0',
};

/**
 * Windows 11（亚克力 / Acrylic）—— Win11「云母 + 亚克力」观感的**亮色玻璃**档。
 *
 * 玻璃的原理与 Apple 液态玻璃相同（半透明表面 + backdrop-blur + 彩色氛围底），
 * 差别在**玻璃的颜色倾向与几何**：Apple 是中性近白 + 胶囊圆角；Win11 是**冷蓝调的近白**，
 * 表面圆角 8 / 控件圆角 4（Fluent 的圆角档位），描边取冷蓝灰而非中性灰。
 *
 * 取色按 Windows 11 / Fluent 的系统色：
 *   SystemAccentColor         #0078D4 → accentHover（悬停档）
 *   Communication blue 深档   #005FB8 → accent（配白字 6.4:1，满足库内「白字按钮」的约束）
 *   同族再深一档              #004E96 → accentPressed
 *   SystemSuccessColor（浅色） #0F7B0F → success
 *   SystemCautionColor（浅色） #9D5D00 → warning
 *   SystemCriticalColor（浅色）#C42B1C → danger / deleteRed
 * 紫 / 青不在系统色里，取 Fluent 共享色板（#8764B8 / #038387）。
 *
 * 表面取纯白：玻璃透出的蓝由氛围底 + 62% alpha 现算（见 Index.syncWallpaperTint），
 * 面板色只提供「玻璃本身是什么颜色」，不掺氛围色。
 * 文字取由系统中性色派生的**冷调近黑** #0f1b2d —— 理由同 apple-liquid：玻璃透出的蓝会让
 * 纯黑发闷，略带蓝的近黑在彩色底上对比最稳。
 * 描边取冷蓝灰：亚克力的边界靠「受光的那条白线」表现，那条线由 liquidGlass 标记叠加
 * （#B3FFFFFF），这里的冷蓝灰是它的暗侧搭档 —— 一亮一暗成对，才像一块有厚度的玻璃。
 *
 * bgHover / bgActive 规范未给独立档位，按白面掺入 accent 的极低比例派生，不引入新色相。
 */
export const PALETTE_WIN11: UiPalette = {
  key: 'win11-acrylic',
  bgRoot: '#dbe7f8',            // 根背景兜底（氛围底未覆盖到处）
  // 表面一律取**冷白**，不取 #FFFFFF —— 这是本主题与「鸿蒙沉浸光感」唯一必须拉开的地方：
  // 那套的 panel / panelAlt 也是纯白，两者在侧栏卡片、列表行、输入框里会完全同色，
  // 切主题时看上去「左右栏没变化」就是这么来的。亚克力的白本来就是冷白：表面带一点蓝，
  // 与背后的宝蓝氛围底同调，才像同一块材料切下来的。注意背景的 alpha 另由
  // liquidGlass / frosted 施加（Index.syncWallpaperTint），这里只定「玻璃本身是什么颜色」。
  bgPanel: '#eff6fe',           // 面板 / 卡片基底
  bgPanelAlt: '#e6f0fd',        // 侧栏（比面板再压一档，与卡片刻意分开）
  bgElevated: '#f8fbff',        // 抬升面：最亮的一档，但仍不是纯白
  bgHover: '#dceafa',           // 表面掺 accent 约 5%（派生）
  bgActive: '#c8dcf6',
  tabActiveBg: '#f8fbff',
  tabActiveBorder: '#aac6e8',   // 冷蓝灰描边
  borderSubtle: '#bcd0ea',
  borderStrong: '#8dabcf',      // 暗侧描边（与 liquidGlass 的白高光成对）
  textPrimary: '#0f1b2d',       // 冷调近黑（派生，理由见上）
  textSecondary: '#33445f',
  textMuted: '#5d6f8e',
  btnSecondary: '#eaf3fe',
  btnSecondaryPress: '#d6e6fa',
  accent: '#005fb8',            // 配白字 6.4:1
  accentHover: '#0078d4',       // SystemAccentColor
  accentPressed: '#004e96',
  success: '#0f7b0f',
  warning: '#9d5d00',
  danger: '#c42b1c',
  deleteRed: '#c42b1c',
  termBg: '#f6f9ff',
  termFg: '#0f1b2d',
  inputBg: '#ffffff',           // 输入框仍留纯白：打字时可读性优先于氛围
  btnNeutral: '#dbe8fa',
};

/**
 * 无障碍高对比 —— 目标不是好看，是「弱视 / 强光环境下也能读」。
 *
 * 取值规则与其它主题相反：不做层级柔化，全部拉到最大对比。
 *   表面一律纯黑 #000000，文字一律接近纯白（三级文字也保持 ≥14:1，不靠降透明度弱化层级）
 *   描边用纯白（1px 白线在纯黑上是全库最清晰的边界）
 *   圆角清零、按钮 Normal —— 圆角与投影都会削弱边界对比度
 *   警告黄 #FFD400、成功绿 #00E676、危险红 #FF5252，三个都是高亮档而非深色档
 *   悬停/按下用中性灰阶（#333333 / #595959），靠明度差而非色相差表达状态
 *
 * accent 仍受「配白字可读」约束，故不取高对比惯例里的亮黄（#FFD400 配白字只有 1.2:1）,
 * 而取深蓝 #0B5FFF（配白字 5.2:1）；黄色留给 warning —— 那个位置的字色由主题控制，
 * 不经过写死的白字路径。
 *
 * 终端配色复用仓库里已有的 quick-high-contrast（见 AppTheme 的 termThemeKey），不新增。
 */
export const PALETTE_HC: UiPalette = {
  key: 'hc',
  bgRoot: '#000000',
  bgPanel: '#000000',
  bgPanelAlt: '#000000',
  bgElevated: '#000000',
  bgHover: '#333333',
  bgActive: '#595959',
  tabActiveBg: '#000000',
  tabActiveBorder: '#FFFFFF',
  borderSubtle: '#FFFFFF',
  borderStrong: '#FFFFFF',
  textPrimary: '#FFFFFF',
  textSecondary: '#F2F2F2',
  textMuted: '#D9D9D9',         // 三级文字仍有 14:1，不是「弱化」而是「略弱」
  btnSecondary: '#262626',
  btnSecondaryPress: '#4D4D4D',
  accent: '#0B5FFF',            // 配白字 5.2:1
  accentHover: '#2E7BFF',
  accentPressed: '#0047CC',
  success: '#00E676',
  warning: '#FFD400',
  danger: '#FF5252',
  deleteRed: '#FF5252',
  termBg: '#000000',
  termFg: '#FFFFFF',
  inputBg: '#000000',
  btnNeutral: '#333333',
};

/** 主题 key → 调色板（未知 key 回退默认） */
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
  if (key === PALETTE_WIN98.key) {
    return PALETTE_WIN98;
  }
  if (key === PALETTE_WINXP.key) {
    return PALETTE_WINXP;
  }
  if (key === PALETTE_WIN11.key) {
    return PALETTE_WIN11;
  }
  if (key === PALETTE_HC.key) {
    return PALETTE_HC;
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

  // ── 圆角与按钮形状也随主题走 ────────────────────────────────────────────
  // 与颜色同一套机制：RAD_* / BTN_TYPE 都是 export let，这里重新赋值后由调用方
  // 递增 themeVer 触发整棵子树重建，各组件重新 build 时读到的就是新值。
  // 形态是主题身份的一半 —— Win98 的双圈浮雕、XP 的柔和小圆角、高对比的硬直角：
  // 只换色值都会退化成「同一套圆角 + 不同配色」，读不出是哪一家。
  const r = radiusScaleOfTheme(p.key);
  RAD_XS = r.xs;
  RAD_S = r.s;
  RAD_M = r.m;
  RAD_L = r.l;
  RAD_XL = r.xl;
  RAD_FULL = r.full;
  DIALOG_RADIUS = RAD_M;
  BTN_TYPE = btnTypeOfTheme(p.key);
}

/**
 * 壁纸主色是否偏亮。
 *
 * 用感知亮度而非简单平均：人眼对绿最敏感、对蓝最钝，故按 0.299/0.587/0.114 加权。
 * 阈值 150 两侧余量都很宽，不必精调 —— 深色预设（极光 #0f2530 ≈ 32、
 * 午夜 #141c2b ≈ 27、石墨 #1b1f26 ≈ 31）都在下方很远；淡色纯色
 * （沧浪 #99bcac ≈ 176、影青 #bdcbd2 ≈ 200）与亮色渐变（樱桃白 #FDF5F6 ≈ 247）
 * 都在上方很远。
 */
export function isLightTone(hex: string): boolean {
  const h = hex.startsWith('#') ? hex.substring(1) : hex;
  if (h.length < 6) {
    return false;
  }
  const r = parseInt(h.substring(0, 2), 16);
  const g = parseInt(h.substring(2, 4), 16);
  const b = parseInt(h.substring(4, 6), 16);
  if (isNaN(r) || isNaN(g) || isNaN(b)) {
    return false;
  }
  return (0.299 * r + 0.587 * g + 0.114 * b) > 150;
}

/**
 * 按壁纸明暗，给「百搭」主题再套一层表面色阶。
 *
 * 为什么需要它：百搭是**深色**外观，它的表面 token（bgPanel / bgPanelAlt /
 * bgElevated / inputBg / 文字三阶…）全是深色常量，且**不透明**。壁纸一换成淡色，
 * 那些深色块就成坨压在浅背景上 —— 插件中心的卡片、各弹窗的输入框、设置里的
 * 按钮与分段控件、活动栏底座，看上去就是几块死黑。光调 `derivePanel` 不够：
 * 它只覆盖「随壁纸派生的那几种面板色」，而上面这些站点直接引用的就是 token。
 *
 *   · baseHex 为空（深色壁纸）→ 恢复 PALETTE_ORIGINAL，历史观感一字不差；
 *   · baseHex 为浅色壁纸主色 → 浅色表面 + 深色文字，表面由该主色**往白里插值**
 *     派生，保住色相（淡青壁纸得到的就是淡青调的卡片，而不是一套无关的灰白）。
 *
 * 刻意**不碰** T_TERM_BG / T_TERM_FG：终端底色归终端配色（termThemeKey）管，
 * 跟着壁纸变会把「浅色壁纸 + GitHub Dark」变成浅字浅底。也不碰 RAD_* / BTN_TYPE ——
 * 形态是主题身份，与壁纸无关。
 *
 * 调用方（Index.syncWallpaperTint）在**明暗档发生切换**时必须递增 AppStorage 的
 * themeVer，否则组件不重建、界面停在旧色 —— 与 applyUiPalette 同一个约束。
 */
export function applyWallpaperSurfaceTone(baseHex: string): void {
  if (baseHex.length < 7) {
    applyUiPalette(PALETTE_ORIGINAL.key);
    return;
  }
  const base = baseHex.substring(0, 7);
  // 往白里插值：t=0 是壁纸色本身，t=1 是纯白
  const lighten = (t: number): string => {
    const ch = (i: number): number =>
      Math.round(parseInt(base.substring(i, i + 2), 16) * (1 - t) + 255 * t);
    const h = (v: number): string => v.toString(16).padStart(2, '0');
    return '#' + h(ch(1)) + h(ch(3)) + h(ch(5));
  };

  // 表面阶梯：页面底就是壁纸色本身，越往上越白 —— 层次来自亮度差，
  // 而不是「深色卡片压在浅底上」，所以不会再有死黑块。
  T_BG_ROOT = base;
  T_BG_PANEL = lighten(0.50);
  T_BG_PANEL_ALT = lighten(0.60);
  T_BG_ELEVATED = lighten(0.72);
  T_BG_HOVER = lighten(0.44);
  T_BG_ACTIVE = lighten(0.34);
  // 激活标签取纯白：浅底上「白标签浮在淡底」是最省力的选中表达，
  // 半透明白在这种对比度下几乎看不出来。
  T_TAB_ACTIVE_BG = '#ffffff';
  // 描边走半透明黑：压在任何一档浅色上都成立，不必逐档配灰。
  T_TAB_ACTIVE_BORDER = '#00000026';
  T_BORDER_SUBTLE = '#00000026';
  T_BORDER_STRONG = '#00000045';
  // 文字三阶压在深端。用固定值而非派生：淡青底与淡灰底对文字对比度的要求
  // 几乎一样，跟着壁纸色相走反而会让字色发飘。
  T_TEXT_PRIMARY = '#1b1f24';
  T_TEXT_SECONDARY = '#4d5460';
  T_TEXT_MUTED = '#78808c';
  // 按钮 / 输入框：比所在表面再亮一档，「可点区域」才立得住。
  T_BTN_SECONDARY = lighten(0.34);
  T_BTN_SECONDARY_PRESS = lighten(0.18);
  T_BTN_NEUTRAL = lighten(0.30);
  T_INPUT_BG = lighten(0.88);
  // 强调色：百搭的 #3b82f6 在浅底上对比不足（当链接/选中态文字会发飘），
  // 换 GitHub Light 那套 —— 同一色相压深一档。
  T_ACCENT = '#0969da';
  T_ACCENT_HOVER = '#0860c4';
  T_ACCENT_PRESSED = '#0757ab';
  T_SUCCESS = '#1a7f37';
  T_WARNING = '#9a6700';
  T_DANGER = '#cf222e';
  // 危险按钮是「深底 + 白字」的组合，浅底上必须用足够深的红才托得住白字
  T_DELETE_RED = '#cf222e';

  // 视图别名同步（COL_BG / COL_TERM_FG 刻意不同步 —— 终端那两项不动）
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
// 注意：这些和颜色 token 一样是 export let，由 applyUiPalette 按主题重新赋值
// （Windows 98 主题全量清零）。别在模块顶层用它们做 const 快照 —— 那是加载时
// 的一次性取值，切主题不跟。DIALOG_RADIUS 就是这种派生的例子，已一并改为 let。
export let RAD_XS: number = 6;
export let RAD_S: number = 8;
export let RAD_M: number = 12;
export let RAD_L: number = 16;
export let RAD_XL: number = 24;
export let RAD_FULL: number = 999;

// ── 按钮形状（ButtonType）─────────────────────────────────────────────────
// 圆角 token 管不到 Button：ArkUI 的 Button 圆角来自**组件类型**而非 borderRadius
//   · ButtonType.Capsule：borderRadius 不生效，圆角恒为高度的一半
//   · ButtonType.ROUNDED_RECTANGLE：controlSize=NORMAL 时默认 20vp
//   · API 18 起不写 .type() 的默认值由 Capsule 改成了 ROUNDED_RECTANGLE
// 于是全项目 60+ 个 Button 的圆角完全在 token 体系之外 —— Windows 98 那种直角主题
// 就会露出一圈圈的圆角按钮。这里把类型也做成随主题走的 let，各 Button 显式写
// `.type(BTN_TYPE)`，取值按各主题设计规范的原始出处来定（见 btnTypeOfTheme）。
// 没有更省事的办法：@ohos.arkui.theme 的 CustomTheme 只有 colors，无形状项。
export let BTN_TYPE: ButtonType = ButtonType.ROUNDED_RECTANGLE;

/**
 * 各外观主题的按钮形状，逐个有出处（本仓库主题的一贯规矩：照规范取，不主观发挥）。
 *
 * Apple —— apple/DESIGN.md 明列两套按钮语法：
 *   · 胶囊 CTA：`rounded.pill` = 9999px，用于 button-primary / -focus / -active /
 *     -secondary-pill / -store-hero；文档 Key Characteristics 也把它列为两大语法之一。
 *   · 紧凑工具矩形：`rounded.sm` = 8px，用于 button-dark-utility。
 *   本项目的 Button 全是文字按钮（弹窗主/次操作、工具条动作），对应的是胶囊那一套，
 *   故取 Capsule。将来若要区分「工具矩形」，再加一个 token 即可。
 *   注：Capsule 下 borderRadius 不生效，圆角恒为高度的一半 —— 这正是 pill 的定义。
 *
 * 鸿蒙 —— 系统圆角资源的「等比放大组」只给了按钮两档：
 *   id_corner_radius_button = 20vp（大按钮）、id_corner_radius_small_button = 14vp（小按钮）。
 *   而 ArkUI 的 ROUNDED_RECTANGLE 默认值 controlSize=NORMAL → 20vp、SMALL → 14vp，
 *   与官方资源逐值一致（ArkUI 的默认圆角本来就取自这套资源）。
 *   本项目按钮高 24~34vp、未改 controlSize，对应「大按钮」档 → 20vp，即 ROUNDED_RECTANGLE。
 *   这里**显式写死**而不再依赖默认值：API 18 已经改过一次按钮默认类型
 *   （Capsule → ROUNDED_RECTANGLE），依赖默认值迟早会把鸿蒙主题带偏。
 *   未采用「小按钮」14vp 档：它要配合 controlSize=SMALL，而那会连字号一起改，
 *   且 24~34vp 高下 14vp 与 20vp 都会被裁到高度的一半、肉眼无差别。
 *
 * Windows 98 —— 3D 控件时代的按钮没有圆角，用 Normal（无圆角）。
 *
 * Windows XP —— XP 的按钮实际是 ≈3px 小圆角（Luna 的柔和感），但 ArkUI 只有四档类型
 * （Capsule / Circle / Normal / ROUNDED_RECTANGLE），没有「小圆角」这一档：ROUNDED_RECTANGLE
 * 在 controlSize=NORMAL 下是 20vp，28vp 高的按钮上会被裁成胶囊，比 3px 错得更远。
 * 要精确到 3px 得给 60+ 个 Button 站点逐个写 borderRadius，且 SDK 明确要求它必须写在
 * .border() 之后（否则被 border 样式里的默认圆角覆盖），逐个站的插入位置都得甄别。
 * 取舍：用 Normal（0px）。3px 与 0px 在 24~34vp 的按钮上肉眼几乎不可辨，而 XP 的辨识度
 * 主要由「奶油面色 + 蓝渐变标题栏 + #7F9DB9 输入框描边 + 蓝色选中」承担。
 *
 * 无障碍高对比 —— 描边即边界，不用圆角这种低对比的柔化手段，用 Normal。
 *
 * 其余（默认 / 鸿蒙）—— 维持 ArkUI 默认的圆角矩形，即改动前的观感。
 */
function btnTypeOfTheme(key: string): ButtonType {
  if (key === PALETTE_APPLE.key || key === PALETTE_APPLE_LIQUID.key) {
    return ButtonType.Capsule;
  }
  if (key === PALETTE_WIN98.key || key === PALETTE_WINXP.key || key === PALETTE_HC.key) {
    return ButtonType.Normal;
  }
  return ButtonType.ROUNDED_RECTANGLE;
}

/** 一套圆角档位（对应 UiPalette 的主题身份） */
interface RadiusScale {
  xs: number;
  s: number;
  m: number;
  l: number;
  xl: number;
  full: number;
}

/**
 * 各主题的圆角档位。
 *
 * 默认档（6/8/12/16/24/999）＝ 改动前的观感，未列出的主题一律用它。
 *
 * Windows 98 / 高对比 → 全量清零。两者理由不同但结论一致：
 *   Win98 是 3D 控件时代没有圆角；高对比主题不用圆角这种低对比柔化手段。
 * Windows XP → Luna 的柔和小圆角（窗口角 6、按钮 3 量级）。RAD_FULL 也压到 8，
 *   因为 XP 里没有胶囊形态：活动栏底座、圆形状态点都该收敛成小圆角矩形。
 * Windows 11 → Fluent 的圆角档位：表面 8、控件 4（规范里 ElevatedCard/对话框用 8）。
 *   比默认档更收敛，但保留胶囊 —— Win11 的圆形按钮/头像就是胶囊形态。
 */
function radiusScaleOfTheme(key: string): RadiusScale {
  if (key === PALETTE_WIN98.key || key === PALETTE_HC.key) {
    return { xs: 0, s: 0, m: 0, l: 0, xl: 0, full: 0 };
  }
  if (key === PALETTE_WINXP.key) {
    return { xs: 3, s: 4, m: 6, l: 8, xl: 12, full: 8 };
  }
  if (key === PALETTE_WIN11.key) {
    return { xs: 4, s: 6, m: 8, l: 12, xl: 16, full: 999 };
  }
  return { xs: 6, s: 8, m: 12, l: 16, xl: 24, full: 999 };
}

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

/**
 * 浅色壁纸档的弹窗蒙层。
 *
 * DIALOG_MASK 的九成黑是给深色表面配的；换成浅色表面（applyWallpaperSurfaceTone）
 * 后，九成黑会把弹窗外压成一片死黑，跟浅色面板撞得厉害。这里降到 35% 黑：
 * 底下的内容照样被压下去（弹窗仍是视觉焦点），但不至于黑得突兀。
 */
export const DIALOG_MASK_LIGHT: string = '#00000059';

// 输入框底色 / 中性按钮底色的声明已上移到颜色 token 区（随主题切换）

// 面板卡片（随主题变 —— export let，见上方圆角段的说明）
export let DIALOG_RADIUS: number = RAD_M;        // 12：替代旧 RADIUS_LG(10)/RADIUS_MD(6) 混用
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

/**
 * 把 top 按 t（0~1）的比例叠在 base 上，两个都是 '#RRGGBB'。
 *
 * 用途：一个单元格的可见颜色其实是「底色 + 字形墨迹」两层，条带/色块这类**按面积**取色的
 * 地方不能只取其中一层 —— 只取底色会把「深底白字」整行画成黑的（正文看起来明明是白的），
 * 只取字形色又会把「绿底黑字」画成黑的。这里按等宽字体大致的墨迹覆盖率把两层合成一色。
 * 长度不是 '#RRGGBB' 的返回值直接取 top（防呆：调用方可能拿到空串或带 alpha 的色）。
 */
export function blendHex(base: string, top: string, t: number): string {
  if (base.length < 7 || top.length < 7) {
    return top;
  }
  const ratio = Math.min(1, Math.max(0, t));
  const mix = (i: number): string => {
    const a = parseInt(base.substring(i, i + 2), 16);
    const b = parseInt(top.substring(i, i + 2), 16);
    return Math.round(a + (b - a) * ratio).toString(16).padStart(2, '0');
  };
  return '#' + mix(1) + mix(3) + mix(5);
}
