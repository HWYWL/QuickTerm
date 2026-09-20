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
    backdrop: APPLE_BACKDROP,
    termThemeKey: 'apple-light',
  },
];

/** 按 key 取主题（未匹配时回退默认主题，保证调用方拿到的一定是合法主题） */
export function appThemeOf(key: string): AppTheme {
  return APP_THEMES.find((t: AppTheme): boolean => t.key === key) ?? APP_THEMES[0];
}
