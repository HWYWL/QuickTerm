export interface WallpaperGlow {
  color: string;
  x: number;
  y: number;
  size: number;
}

export interface WallpaperPreset {
  id: string;
  label: string;
  base: string;
  stops: Array<[ResourceColor, number]>;
  glows: WallpaperGlow[];
}

export const WALLPAPER_PRESETS: WallpaperPreset[] = [
  { id: 'graphite', label: '石墨', base: '#1b1f26',
    stops: [['#2a2f38', 0], ['#181c23', 1]],
    glows: [{ color: '#8fa3c8', x: 30, y: 8, size: 150 }] },
  { id: 'midnight', label: '午夜', base: '#141c2b',
    stops: [['#1c2537', 0], ['#0a0e16', 1]],
    glows: [{ color: '#4f7fd8', x: 78, y: 12, size: 130 }] },
  { id: 'aurora', label: '极光', base: '#0f2530',
    stops: [['#14333c', 0], ['#0b1522', 1]],
    glows: [{ color: '#2bd4b0', x: 20, y: 82, size: 120 },
      { color: '#7a5cf0', x: 88, y: 18, size: 110 }] },
  { id: 'dusk', label: '暮色', base: '#1e1830',
    stops: [['#2d2040', 0], ['#120e1c', 1]],
    glows: [{ color: '#b45cf0', x: 22, y: 24, size: 115 },
      { color: '#f0728c', x: 84, y: 84, size: 105 }] },
  { id: 'ocean', label: '深海', base: '#0f2438',
    stops: [['#12314d', 0], ['#08131f', 1]],
    glows: [{ color: '#2f8fe0', x: 50, y: 28, size: 135 }] },
  { id: 'pine', label: '松林', base: '#0f2620',
    stops: [['#12332b', 0], ['#081511', 1]],
    glows: [{ color: '#28b98a', x: 44, y: 34, size: 130 }] },
  { id: 'violet', label: '罗兰', base: '#1e1637',
    stops: [['#2b1e4c', 0], ['#110c1e', 1]],
    glows: [{ color: '#8a5cf5', x: 54, y: 26, size: 130 }] },
  { id: 'ember', label: '余烬', base: '#251a13',
    stops: [['#33231a', 0], ['#140d09', 1]],
    glows: [{ color: '#e08a3c', x: 46, y: 30, size: 125 }] },
  // 唯一的亮色预设：白里透着樱桃红。整条渐变都压在近白区间（上端纯白 → 下端极淡的樱桃
  // 粉白），只有那团樱桃色光晕带一点颜色 —— 要的就是「白里透着红，红是淡淡的」。
  //   base 取偏白的一档而非最粉的停靠点：它是「壁纸主色」，同时用来派生弹窗面板色
  //   （derivePanel 保色相压亮度），取最粉的会让整栈表面偏红。
  //
  // 用它要先知道一件事（这是它和上面 8 个深色预设最大的不同）：渐变预设的遮罩默认给满
  // 100，此时内容层蒙层的 alpha 为 0，终端区域透出的就是壁纸本身。所以亮色预设会把终端底
  // 也带亮，而终端前景色来自所选的终端配色 —— 若当前是浅字深底那几套（GitHub Dark 等），
  // 会变成浅字浅底而看不清。配一套亮色终端配色即可：github-light / solarized-light /
  // catppuccin-latte / rose-pine-dawn / nord-light / apple-light 任选。
  //   浓淡只有色值这一个杠杆：光晕中心 alpha 在渲染层写死（壁纸层 0x33 = 20%、设置页缩略图
  //   0x44 = 27%，见 Index.gradientWallpaperLayer 与 UIPrefsDialog 的缩略图），预设里改不了。
  //   下面这几个是调过一轮的结果（首版下端 #F7DDE3、光晕 #E04A5F，偏红），现同样贴在近白区间，
  //   饱和度约为首版一半（下端 4%、光晕中心 6%），是「刚好看得出来」的下限 —— 别顺手加饱和。
  { id: 'cherry', label: '樱桃白', base: '#FDF5F6',
    stops: [['#FFFFFF', 0], ['#FBF0F2', 1]],
    glows: [{ color: '#F0A3B0', x: 68, y: 24, size: 118 }] },
];

// 壁纸遮罩默认值（%）：渐变预设给满 100（渐变完全透出），图片壁纸给 50
// （图片细节多，遮罩压低一些才能保住面板 / 终端文字的可读性）
export const WALLPAPER_MASK_GRADIENT: number = 100;
export const WALLPAPER_MASK_IMAGE: number = 50;

/**
 * 纯色壁纸备选。
 *
 * 色号刻意取自上面几个渐变预设的 base：切成纯色时色系不跳，只是把渐变与光晕
 * 收掉，变成一整块安静的底色。label 都带「·纯色」后缀，免得与渐变预设同名混淆。
 *
 * 存储值就是 `color:#RRGGBB`（见 Index.syncWallpaperTint 的 color: 分支）。
 */
export interface WallpaperSolid {
  id: string;
  label: string;
  hex: string;
  /**
   * 浅色底。会连带把终端区域也带亮 —— 终端画布只按 wallpaperOpacity 往深里压
   * （纯色壁纸下「遮罩」滑条影响的就是它），浅底下面压不住，于是浅字深底那几套
   * 终端配色会变得难认。设置页据此给提示，别删这个字段。
   */
  light: boolean;
}

export const WALLPAPER_SOLIDS: WallpaperSolid[] = [
  // 深色系：色号取自上面几个渐变预设的 base，切成纯色时色系不跳
  { id: 'color:#0f2530', label: '极光·纯色', hex: '#0f2530', light: false },
  { id: 'color:#141c2b', label: '午夜·纯色', hex: '#141c2b', light: false },
  { id: 'color:#1b1f26', label: '石墨·纯色', hex: '#1b1f26', light: false },
  { id: 'color:#0f2438', label: '深海·纯色', hex: '#0f2438', light: false },
  { id: 'color:#0f2620', label: '松林·纯色', hex: '#0f2620', light: false },
  { id: 'color:#251a13', label: '余烬·纯色', hex: '#251a13', light: false },
  // 浅色系：中国传统色·青色系里最淡的两支（取自色卡，非自调）。
  //   影青 #bdcbd2 —— 淡灰蓝，整张色卡里最浅的一格；
  //   沧浪 #99bcac —— 淡青绿，与影青一蓝一绿拉开区分度。
  // 刻意排在末尾：这样整列呈「由深到浅」的连续谱，深色那组也不被打散。
  { id: 'color:#bdcbd2', label: '影青·纯色', hex: '#bdcbd2', light: true },
  { id: 'color:#99bcac', label: '沧浪·纯色', hex: '#99bcac', light: true },
];

/** 该纯色壁纸是不是浅色底（设置页据此提示终端配色/遮罩的事） */
export function isLightSolid(id: string): boolean {
  for (const s of WALLPAPER_SOLIDS) {
    if (s.id === id) {
      return s.light;
    }
  }
  return false;
}

/**
 * 开箱默认壁纸：**纯色**版的「极光」。
 *
 * 取极光预设的基色（#0f2530）而不是它的 id：按 id 走的是渐变 + 双光晕那套渲染，
 * 而这里要的是「一整块安静的单色底」。纯色壁纸在渲染链上不铺壁纸层，
 * 只把内容区蒙层染成这个色（见 Index.syncWallpaperTint 的 color: 分支），
 * 所以它也不吃遮罩透明度 —— 纯色没有「透出多少」可言。
 *
 * 与默认主题「百搭」是配套的：只有百搭支持壁纸体系，换掉主题这份默认就不生效了。
 */
export const WALLPAPER_DEFAULT: string = 'color:#0f2530';

export function wallpaperPresetOf(id: string): WallpaperPreset | null {
  for (const p of WALLPAPER_PRESETS) {
    if (p.id === id) {
      return p;
    }
  }
  return null;
}

// 旧纯色预设 id → 新渐变预设 id
export function migrateWallpaperId(id: string): string {
  if (id === 'light') {
    return 'graphite';
  }
  if (id === 'dark') {
    return 'midnight';
  }
  if (id === 'fantasy') {
    return 'violet';
  }
  if (id === 'ms') {
    return 'ocean';
  }
  return id;
}