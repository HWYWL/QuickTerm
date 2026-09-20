/**
 * 应用外观主题注册表。
 *
 * 与「终端配色主题」（model/Types.ets 的 TERM_THEMES，只换 ANSI 16 色与默认前景）不同，
 * 这里换的是整个界面的**表面色**：根背景 → 内容区（含终端底）→ 弹窗面板 → 侧栏，
 * 并可附带一套与之匹配的终端配色。
 *
 * 取值规则来自 awesome-design-md（Google Stitch DESIGN.md 格式），每个主题严格按对应
 * 站点 DESIGN.md 的 `colors` 段取色，不做主观发挥：
 *
 *  1. 只取文档「Surface」小节里的色，按 canvas → surface → surface-elevated →
 *     surface-card 的阶梯，映射到本应用的 根背景 → 内容区 → 弹窗面板 → 侧栏；
 *  2. 文档里属于「扩展图标 / 插图」的饱和强调色（accent-*）不进 UI 表面 ——
 *     终端是唯一允许出现饱和色的表面，所以它们只进该主题的 ANSI 色板；
 *  3. 文档「Elevation & Depth」如声明无阴影、层级靠表面阶梯，则该主题的面板一律
 *     不透明（100%），不做毛玻璃 —— 这类主题同时也不支持壁纸（supportsWallpaper=false，
 *     由 Index.applyAppTheme 把面板/活动栏透明度强制为 100，设置页不再暴露透明度项）。
 *     例外：文档明确要求 backdrop-filter 的主题（Apple）走 frosted/liquidGlass ——
 *     它们同样不支持壁纸，但面板保持半透明并叠加 backdrop-blur；
 *     liquidGlass 再加强为「更透 + 半透明白描边 + 冷调柔光」的液态玻璃观感。
 *
 * 新增主题：往 APP_THEMES 里加一条即可，设置页会自动列出；
 * 终端配色在 TERM_THEMES（model/Types.ets）里同步加一条同名 key。
 */
import { T_BG_ROOT, T_BG_PANEL, T_BG_PANEL_ALT, T_BG_ELEVATED } from './Theme';
import { WallpaperPreset } from './Wallpaper';

export interface AppTheme {
  key: string;
  /** 主题名（设置页卡片标题） */
  name: string;
  /** 一句话说明（取自 DESIGN.md 的 Visual Theme & Atmosphere 摘要） */
  desc: string;
  /** 来源（DESIGN.md 出处，设置页展示，便于溯源） */
  source: string;
  /** 根背景 = canvas */
  canvas: string;
  /** 内容区 / 终端底 = surface */
  surface: string;
  /** 弹窗面板 = surface-elevated */
  panel: string;
  /** 侧栏 = surface-card */
  sidebar: string;
  /** 表面阶梯预览色（设置页卡片上的 4 个色块，按 canvas→surface→elevated→card 顺序） */
  ladder: string[];
  /** 是否支持壁纸 / 遮罩 / 面板透明度：仅「原有」主题为 true */
  supportsWallpaper: boolean;
  /** 磨砂玻璃主题：表面半透明 + 背景模糊（DESIGN.md 的 backdrop-filter blur 规则） */
  frosted: boolean;
  /**
   * 液态玻璃主题（Apple Liquid Glass）：在 frosted 的基础上再叠一层镜面高光 ——
   * 表面更透（alpha 更低）、描边改为半透明白、外加一圈冷色柔光，模拟玻璃边缘受光。
   * 仅当 frosted 也为 true 时有意义；由 AppStorage 的 `themeLiquidGlass` 广播给
   * Index / DialogShell / ActivityBar 三处表面。
   */
  liquidGlass: boolean;
  /**
   * 主题自带的氛围背景层（非用户壁纸）。磨砂要靠「背后有可模糊的内容」才看得见，
   * 纯色根背景上做 backdrop-blur 等于什么都没发生，所以磨砂主题自带一层
   * 柔和渐晕垫在后面。为 null 表示不需要（原有主题由壁纸层承担）。
   */
  backdrop: WallpaperPreset | null;
  /** 选中该主题时一并切换的终端配色（TERM_THEMES 的 key；空串 = 不动终端配色） */
  termThemeKey: string;
}

/**
 * Apple 主题的氛围底：羊毛纸（parchment）基调 + 两团柔和渐晕。
 * 只取 DESIGN.md 的中性表面色与 Action Blue 的极低饱和回响，避免引入第二强调色。
 */
const APPLE_BACKDROP: WallpaperPreset = {
  id: 'apple-parchment',
  label: 'Apple 羊毛纸',
  base: '#eef0f4',
  stops: [['#f8f9fb', 0], ['#e4e8ee', 1]],
  glows: [
    { color: '#8fb6ff', x: 24, y: 16, size: 88 },
    { color: '#ffd9b0', x: 82, y: 80, size: 78 },
  ],
};

/**
 * Apple 液态玻璃的氛围底：比磨砂那层更「活」——多团高饱和弥散光晕铺在冷调
 * 渐变上，让玻璃面板透出可折射的彩色内容。液态玻璃的关键是「背后有内容」，
 * 纯色底上做 backdrop-blur 只会得到一块雾，看不出玻璃感。
 *
 * 色相仍克制在 Apple 的系统色轮内（蓝 / 粉 / 薄荷 / 暖黄），不引入品牌外的第二强调色
 * —— 那抹蓝只是氛围，交互强调色依旧只有 Action Blue / 系统蓝。
 */
const APPLE_LIQUID_BACKDROP: WallpaperPreset = {
  id: 'apple-liquid',
  label: 'Apple 液态玻璃',
  base: '#dfe9f7',
  stops: [['#eaf2ff', 0], ['#dbe7f8', 0.5], ['#e9e2f7', 1]],
  glows: [
    { color: '#6aa8ff', x: 16, y: 12, size: 96 },
    { color: '#ff9ec4', x: 86, y: 20, size: 84 },
    { color: '#8ee6d0', x: 64, y: 90, size: 92 },
    { color: '#ffd08a', x: 12, y: 80, size: 74 },
  ],
};

/**
 * 鸿蒙沉浸光感的氛围底（浅色）：「沉浸光感」的重点是**弥散光晕**而非硬边彩色 ——
 * 光晕取自鸿蒙多彩色板 id_color_palette1/2/3（#564AF7 紫 / #46B1E3 青 / #61CFBE 薄荷）
 * 与强调色 #0A59F7，四团大面积、低对比地铺在 id_color_sub_background 底色上。
 * 玻璃面板要透出这一层才成立，所以光晕位置刻意错开、覆盖面积大。
 */
const HARMONY_LIGHT_BACKDROP: WallpaperPreset = {
  id: 'harmony-light-glow',
  label: '鸿蒙沉浸光感',
  base: '#E8EEF7',
  stops: [['#F1F3F5', 0], ['#E6EEFA', 0.5], ['#EDEAF8', 1]],
  glows: [
    { color: '#0A59F7', x: 18, y: 16, size: 92 },
    { color: '#46B1E3', x: 82, y: 22, size: 86 },
    { color: '#61CFBE', x: 66, y: 88, size: 90 },
    { color: '#564AF7', x: 14, y: 82, size: 78 },
  ],
};

/**
 * 鸿蒙沉浸光感的氛围底（深色）：纯黑画布 + 同一组多彩色板光晕。
 * 深色下光晕要更亮才「有感」，故由 themeBackdropLayer 按 liquidGlass 标记整体提亮一档
 * （与 Apple 液态玻璃共用同一条规则）。
 */
const HARMONY_DARK_BACKDROP: WallpaperPreset = {
  id: 'harmony-dark-glow',
  label: '鸿蒙沉浸光感·深色',
  base: '#04070E',
  stops: [['#0A1526', 0], ['#05070C', 0.5], ['#000000', 1]],
  glows: [
    { color: '#0A59F7', x: 20, y: 14, size: 98 },
    { color: '#46B1E3', x: 84, y: 20, size: 88 },
    { color: '#61CFBE', x: 64, y: 88, size: 94 },
    { color: '#564AF7', x: 12, y: 80, size: 80 },
  ],
};

/** 默认主题（即历史外观：GitHub Dark 表面色 + 壁纸体系） */
export const APP_THEME_DEFAULT: string = 'quickterm-original';

export const APP_THEMES: AppTheme[] = [
  {
    key: APP_THEME_DEFAULT,
    name: '原有',
    desc: 'QuickTerm 自带外观：GitHub Dark 表面色，支持壁纸、遮罩与面板透明度。',
    source: '内置',
    canvas: T_BG_ROOT,
    // 原有主题的三个表面色由 syncWallpaperTint 按壁纸实时派生（见 Index.ets）；
    // 这里的值只在「关掉壁纸」时兜底，保持历史外观不变。
    surface: T_BG_PANEL,
    panel: T_BG_ELEVATED,
    sidebar: T_BG_PANEL_ALT,
    ladder: [T_BG_ROOT, T_BG_PANEL, T_BG_PANEL_ALT, T_BG_ELEVATED],
    supportsWallpaper: true,
    frosted: false,
    liquidGlass: false,
    backdrop: null,
    termThemeKey: '',
  },
  {
    key: 'raycast',
    name: 'Raycast',
    desc: '近黑画布 + 四级表面阶梯 + 1px 发丝描边，无阴影无透明；饱和色只出现在终端里。',
    source: 'awesome-design-md / raycast',
    canvas: '#07080a',          // colors.canvas
    surface: '#0d0d0d',         // colors.surface
    panel: '#101111',           // colors.surface-elevated
    sidebar: '#121212',         // colors.surface-card
    ladder: ['#07080a', '#0d0d0d', '#101111', '#121212'],
    supportsWallpaper: false,
    frosted: false,
    liquidGlass: false,
    backdrop: null,
    termThemeKey: 'raycast',
  },
  {
    key: 'apple',
    name: 'Apple 磨砂',
    desc: '羊毛纸底 + 白色磨砂玻璃面板（backdrop-blur），近黑墨文字，全系统唯一 Action Blue。',
    source: 'awesome-design-md / apple',
    canvas: '#ffffff',          // colors.canvas
    surface: '#f5f5f7',         // colors.canvas-parchment（磨砂玻璃下透出的基调）
    panel: '#f5f5f7',           // 弹窗面板：parchment 80% + backdropBlur = sub-nav-frosted
    sidebar: '#fafafc',         // colors.surface-pearl
    ladder: ['#ffffff', '#f5f5f7', '#fafafc', '#e0e0e0'],
    supportsWallpaper: false,
    frosted: true,
    liquidGlass: false,
    backdrop: APPLE_BACKDROP,
    termThemeKey: 'apple-light',
  },
  {
    key: 'apple-liquid',
    name: 'Apple 液态玻璃',
    desc: '彩色氛围底 + 高透玻璃表面，边缘带镜面高光；近黑墨文字，交互色仍只有系统蓝。',
    source: 'awesome-design-md / apple',
    canvas: '#eef3fa',          // 无氛围底时的兜底根色（冷调近白）
    surface: '#ffffff',         // 内容区 / 终端底：高透白玻璃（alpha 由 Index 压到 62）
    panel: '#ffffff',           // 弹窗面板：高透白玻璃（alpha 68），镜像高光描边
    sidebar: '#ffffff',         // 侧栏 / 活动栏底座
    ladder: ['#eef3fa', '#ffffff', '#f7faff', '#c9d6e6'],
    supportsWallpaper: false,
    frosted: true,
    liquidGlass: true,
    backdrop: APPLE_LIQUID_BACKDROP,
    termThemeKey: 'apple-liquid-light',
  },
  {
    key: 'harmony-light',
    name: '鸿蒙沉浸光感',
    desc: '鸿蒙辅助背景色 + 弥散光晕透过半透明玻璃；强调色只有鸿蒙蓝 #0A59F7。',
    // 本仓库其余主题都对应 awesome-design-md 里的一份 DESIGN.md；鸿蒙没有该条目，
    // 故直接引官方系统资源（sys.color.ohos_id_color_*）作为取色出处，取值对照见
    // model/Theme.ets 的 PALETTE_HARMONY_LIGHT 注释。
    source: 'HarmonyOS 系统资源',
    canvas: '#F1F3F5',          // id_color_sub_background
    surface: '#FFFFFF',         // id_color_background（内容区 / 终端底）
    panel: '#FFFFFF',
    sidebar: '#FFFFFF',
    ladder: ['#F1F3F5', '#FFFFFF', '#DEE0E1', '#C1C2C4'],
    supportsWallpaper: false,
    frosted: true,
    liquidGlass: true,
    backdrop: HARMONY_LIGHT_BACKDROP,
    termThemeKey: 'harmony-light',
  },
  {
    key: 'harmony-dark',
    name: '鸿蒙沉浸光感 · 深色',
    desc: '纯黑画布 + 弥散光晕透过深色玻璃；强调色用深色模式的鸿蒙蓝 #317AF7。',
    source: 'HarmonyOS 系统资源',
    canvas: '#000000',          // id_color_background 深色档
    surface: '#000000',
    panel: '#000000',
    sidebar: '#000000',
    ladder: ['#000000', '#191919', '#262626', '#333333'],
    supportsWallpaper: false,
    frosted: true,
    liquidGlass: true,
    backdrop: HARMONY_DARK_BACKDROP,
    termThemeKey: 'harmony-dark',
  },
];

/** 按 key 取主题（未匹配时回退默认主题，保证调用方拿到的一定是合法主题） */
export function appThemeOf(key: string): AppTheme {
  return APP_THEMES.find((t: AppTheme): boolean => t.key === key) ?? APP_THEMES[0];
}
