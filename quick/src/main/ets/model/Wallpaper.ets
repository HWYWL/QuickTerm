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
];

// 壁纸遮罩默认值（%）：渐变预设给满 100（渐变完全透出），图片壁纸给 50
// （图片细节多，遮罩压低一些才能保住面板 / 终端文字的可读性）
export const WALLPAPER_MASK_GRADIENT: number = 100;
export const WALLPAPER_MASK_IMAGE: number = 50;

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