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
  /** 是否支持壁纸 / 遮罩 / 面板透明度：仅「百搭」主题为 true */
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
   * 窗口装饰风格。DialogShell / ActivityBar 按 AppStorage 的 `themeChrome` 取值画
   * 标题栏与描边；全应用圆角由 model/Theme.ets 的 radiusScaleOfTheme 另管。
   * 取值：
   *   ''      = 无装饰（默认：面板描边走 T_BORDER_STRONG，标题栏不着色）
   *   'win98' = 双圈凹凸浮雕 + 深蓝渐变标题栏 + 白字加粗，且不投影
   *   'xp'    = Luna 蓝渐变标题栏 + 白字加粗，无浮雕
   *   'hc'    = 2px 纯白描边（高对比主题用描边而不是色彩表达边界）
   *
   * 用字符串而不是几个 bool：这几档互斥，且每加一个主题就多一种组合，
   * bool 会迅速退化成「同时为 true 时谁赢」的隐含规则。
   * 装饰风格之所以要单独成项：同色值下 Win98 的凹凸边与 XP 的蓝标题栏是这两套
   * UI 的辨识核心，只换色值会变成「同一套扁平圆角 + 不同配色」。
   */
  chrome: string;
  /**
   * 终端画布是否自铺不透明底色（T_TERM_BG）。
   *
   * 默认 false：画布保持透明，背景由背后内容区的 wallpaperTint（壁纸 / 玻璃 / 主题表面）
   * 透出来 —— 这是「画布为纯内容层」的既有设计，壁纸与磨砂都依赖它。
   *
   * 置 true 的主题必须同时满足：终端配色是为**该底色**设计的。Windows 98 就是这种情况 ——
   * 它的 VGA 16 色与浅灰前景色（#C0C0C0）都是为黑底选的，而它的主题表面（COLOR_BTNFACE
   * #C0C0C0）同样是浅灰，两者一叠就变成「浅灰字画在浅灰底上」，终端内容几乎不可见。
   * 让画布自己铺黑底，既恢复了 VGA 配色的可读性，也正是 Win98 里控制台窗口的形态
   * （灰窗口框 + 黑客户区）。
   */
  solidTerminal: boolean;
  /**
   * 主题自带的氛围背景层（非用户壁纸）。磨砂要靠「背后有可模糊的内容」才看得见，
   * 纯色根背景上做 backdrop-blur 等于什么都没发生，所以磨砂主题自带一层
   * 柔和渐晕垫在后面。为 null 表示不需要（百搭主题由壁纸层承担）。
   */
  backdrop: WallpaperPreset | null;
  /** 选中该主题时一并切换的终端配色（TERM_THEMES 的 key；空串 = 不动终端配色） */
  termThemeKey: string;
  /**
   * 弹窗蒙层色（'#AARRGGBB'）。缺省（不写）= DIALOG_MASK，即历史值 #000000E6（九成黑）。
   *
   * 玻璃主题为什么必须换掉它：弹窗面板是「基准色 + dialogOpacity + **backdropBlur**」，
   * 而模糊采样的是**它背后那一层** —— 蒙层若为九成黑，玻璃采样到的就是黑，面板随即
   * 退化成一张灰卡片：氛围底一点蓝都透不上来，「玻璃」在弹窗里完全不成立。
   * （实测症状：换主题后弹窗看不出变化，因为灰卡片 + 同一个蒙层与其它浅色玻璃主题同貌。）
   * 玻璃主题应给一档很淡的**同色系**蒙层：模态的遮挡语义仍在，但氛围色能穿上来。
   */
  mask?: string;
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

/**
 * Windows 11 亚克力的氛围底：宝蓝渐变 + 四团浅蓝弥散光晕（参考图里那片蓝）。
 *
 * 取色逻辑与 Apple 那两层不同：Win11 的亚克力是「一片饱和的蓝上浮着白玻璃」——
 * 底必须够饱、够蓝（玻璃才有东西可透），而玻璃本身取近白（见 PALETTE_WIN11），
 * 于是面板在蓝底上呈现为一块**被提亮的冷白**，正是参考图里那些卡片的样子。
 * 反过来若把底调淡，玻璃透出的就是灰白，观感立刻退化成普通浅色主题。
 *
 * 光晕一律取同色族的浅蓝（#CFE6FF 一族），**不掺第二色相**：亚克力的层次来自同一
 * 色族的明度差；掺入粉 / 薄荷会立刻变成 iOS 的观感，读不出是哪一家。
 */
const WIN11_BACKDROP: WallpaperPreset = {
  id: 'win11-acrylic',
  label: 'Windows 11 亚克力',
  base: '#3a7fd5',
  stops: [['#79b8f5', 0], ['#3a7fd5', 0.5], ['#1b4f9c', 1]],
  glows: [
    { color: '#cfe6ff', x: 20, y: 14, size: 92 },
    { color: '#8fc8ff', x: 84, y: 20, size: 86 },
    { color: '#5aa2ea', x: 62, y: 82, size: 94 },
    { color: '#eaf5ff', x: 12, y: 88, size: 74 },
  ],
};

/**
 * 应用默认主题：首次启动、以及 appThemeKey 缺失 / 失效时的取值。
 *
 * 取值现在与「百搭」（APP_THEME_VERSATILE）一致，理由是只有它支持壁纸体系 ——
 * 默认壁纸是纯色「极光」，落在别的主题上壁纸根本不渲染，开箱第一眼就少了那层底色。
 * 这里写字面量而不是引用常量：APP_THEME_VERSATILE 定义在下方，
 * 顶层 const 不能前向引用（会走到 TDZ）。
 */
export const APP_THEME_DEFAULT: string = 'quickterm-original';

/**
 * 「百搭」主题的 key：唯一支持壁纸 / 遮罩 / 面板透明度的内置外观，列表首项。
 *
 * 与 APP_THEME_DEFAULT 仍是两个不同的概念，只是当前取值相同：
 *   百搭     =「配任何壁纸都不打架的那套外观」；
 *   默认主题 =「应用开箱默认选中的那套」。
 * 将来若要换默认主题，只动 APP_THEME_DEFAULT 即可，别反过来改这里 ——
 * 百搭是壁纸族的锚点，改掉它会让存量用户的壁纸设置无处安放。
 */
export const APP_THEME_VERSATILE: string = 'quickterm-original';

export const APP_THEMES: AppTheme[] = [
  {
    key: APP_THEME_VERSATILE,
    name: '百搭',
    desc: 'QuickTerm 自带外观：GitHub Dark 表面色，支持壁纸、遮罩与面板透明度。',
    source: '内置',
    canvas: T_BG_ROOT,
    // 百搭主题的三个表面色由 syncWallpaperTint 按壁纸实时派生（见 Index.ets）；
    // 这里的值只在「关掉壁纸」时兜底，保持历史外观不变。
    surface: T_BG_PANEL,
    panel: T_BG_ELEVATED,
    sidebar: T_BG_PANEL_ALT,
    ladder: [T_BG_ROOT, T_BG_PANEL, T_BG_PANEL_ALT, T_BG_ELEVATED],
    supportsWallpaper: true,
    frosted: false,
    liquidGlass: false,
    chrome: '',
    solidTerminal: false,
    backdrop: null,
    // 必须显式给出终端配色，不能留空。留空 =「不动终端配色」（见 applyAppTheme 里
    // syncTermPalette && termThemeKey.length > 0 的分支），于是本主题会**继承上一个
    // 主题留下的配色**：从 Apple / 鸿蒙浅色档切回来时，终端前景会停在近黑
    // （#1d1d1f / #181819），而百搭是暗色终端 —— 结果就是日志的白色文字变成黑色。
    // 这是全项目唯一一个留空的主题，补上之后终端配色这条轴完全由主题驱动，不再有残留。
    termThemeKey: 'github-dark',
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
    chrome: '',
    solidTerminal: false,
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
    chrome: '',
    solidTerminal: false,
    backdrop: HARMONY_DARK_BACKDROP,
    termThemeKey: 'harmony-dark',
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
    chrome: '',
    solidTerminal: false,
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
    chrome: '',
    solidTerminal: false,
    backdrop: APPLE_LIQUID_BACKDROP,
    termThemeKey: 'apple-liquid-light',
  },
  {
    key: 'win98',
    name: 'Windows 98',
    desc: '经典 3D 控件：直角 + 双圈凹凸边 + 深蓝标题栏，全部表面为不透明按钮灰。',
    // 与鸿蒙那几个主题同理：Win98 不在 awesome-design-md 里，出处置为「经典 UI 配色」，
    // 取色对照见 model/Theme.ets 的 PALETTE_WIN98 注释（SystemColors 常量名）。
    source: '经典 UI / SystemColors',
    canvas: '#C0C0C0',          // COLOR_BTNFACE
    surface: '#C0C0C0',
    panel: '#C0C0C0',
    sidebar: '#C0C0C0',
    // 预览色块按「面色 → 高光 → 阴影 → 最暗」排，正好是浮雕边的四级
    ladder: ['#C0C0C0', '#DFDFDF', '#808080', '#000000'],
    supportsWallpaper: false,
    frosted: false,
    liquidGlass: false,
    chrome: 'win98',
    // 终端画布自铺黑底：本主题的面色是 #C0C0C0，与终端前景色同值，
    // 不铺黑底的话终端内容会「浅灰字画在浅灰底上」而几乎不可见
    solidTerminal: true,
    backdrop: null,
    termThemeKey: 'win98',
  },
  {
    key: 'winxp',
    name: 'Windows XP',
    desc: 'Luna 奶油面色 + 蓝渐变标题栏 + 柔和小圆角；控制台仍是黑底。',
    source: '经典 UI / SystemColors + Luna',
    canvas: '#ECE9D8',          // COLOR_3DFACE
    surface: '#ECE9D8',
    panel: '#ECE9D8',
    sidebar: '#ECE9D8',
    // 预览色块：面色 → 客户区白 → XP 输入框边框 → Luna 窗口外框
    ladder: ['#ECE9D8', '#FFFFFF', '#7F9DB9', '#003C74'],
    supportsWallpaper: false,
    frosted: false,
    liquidGlass: false,
    chrome: 'xp',
    // XP 的控制台是黑底，而面色是浅奶油色 —— 与 Win98 同一处坑（见下方 win98 的说明）
    solidTerminal: true,
    backdrop: null,
    termThemeKey: 'winxp',
  },
  {
    key: 'win11-acrylic',
    name: 'Windows 11 亚克力',
    desc: '宝蓝氛围底 + 白色亚克力玻璃表面（backdrop-blur），Fluent 的 8/4 圆角与冷调描边；强调色取 Windows 蓝。',
    // 与鸿蒙同理：Win11 在 awesome-design-md 里没有条目，故引 Fluent 的系统色
    // （SystemAccentColor / System*Color 一族）作为取色出处，取值对照见
    // model/Theme.ets 的 PALETTE_WIN11 注释。
    source: 'Windows 11 / Fluent 系统色',
    canvas: '#dbe7f8',          // 氛围底未覆盖到处（如强光下关掉氛围层）的兜底根色
    surface: '#ffffff',         // 内容区 / 终端底：白玻璃（alpha 由 Index 压到 62）
    // 面板 / 侧栏取**冷白**而非纯白：面板底色 = 「本项 + dialogOpacity + backdropBlur」，
    // 取 #FFFFFF 就与鸿蒙主题逐字节相同，弹窗会看不出换过主题（缘由见 mask 的注释）
    panel: '#eaf3fe',           // 弹窗面板：冷白玻璃（alpha 68），透出宝蓝氛围底
    sidebar: '#e6f0fd',         // 侧栏 / 活动栏底座
    // 阶梯预览：宝蓝根色 → 白玻璃 → 冷白面板 → 玻璃暗侧描边
    ladder: ['#dbe7f8', '#ffffff', '#eaf3fe', '#8dabcf'],
    // 蒙层换成 42% 的深宝蓝，替代默认的九成黑：玻璃要能采到氛围底的蓝，采样对象才不是
    // 一块黑（缘由见 AppTheme.mask 的注释）。模态遮挡语义仍在，只是不再「黑屏」。
    mask: '#6B0D3B73',
    supportsWallpaper: false,
    // 与 Apple 液态玻璃同一档玻璃强度：更透 + 半透明白高光描边（那圈白线正是
    // 亚克力的边界表现），而不是普通磨砂
    frosted: true,
    liquidGlass: true,
    chrome: '',
    // 画布不自铺底色：终端底由透出的氛围层承担，这才是「玻璃」而不是「白板」
    solidTerminal: false,
    backdrop: WIN11_BACKDROP,
    termThemeKey: 'win11-acrylic',
  },
  {
    key: 'hc',
    name: '无障碍高对比',
    desc: '纯黑表面 + 近纯白文字 + 纯白描边；无圆角无投影，对比拉到最大。',
    source: '无障碍规范（Windows HC Black 一族）',
    canvas: '#000000',
    surface: '#000000',
    panel: '#000000',
    sidebar: '#000000',
    ladder: ['#000000', '#333333', '#FFFFFF', '#FFD400'],
    supportsWallpaper: false,
    frosted: false,
    liquidGlass: false,
    chrome: 'hc',
    // 表面本身就是纯黑，终端画布透出的就是黑底，不需要自铺
    solidTerminal: false,
    backdrop: null,
    // 复用仓库里已有的高对比终端配色，不新增一套
    termThemeKey: 'quick-high-contrast',
  },
];

/** 按 key 取主题（未匹配时回退应用默认主题，保证调用方拿到的一定是合法主题） */
export function appThemeOf(key: string): AppTheme {
  const hit = APP_THEMES.find((t: AppTheme): boolean => t.key === key);
  // 回退目标刻意取 APP_THEME_DEFAULT 而不是列表首项：首项是「百搭」，
  // 默认主题是鸿蒙沉浸光感，两者已解耦（过去是同一个）。
  // 末尾的 ?? APP_THEMES[0] 只是防止将来默认主题被删掉时拿到 undefined。
  return hit ?? APP_THEMES.find((t: AppTheme): boolean => t.key === APP_THEME_DEFAULT)
    ?? APP_THEMES[0];
}
