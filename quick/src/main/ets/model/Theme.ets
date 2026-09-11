// nyaterm 设计系统 —— 默认主题 GitHub Dark 的 UI surface 色（--df-* token）
// 颜色值一比一来自 nyaterm src/lib/themes.ts 的 github-dark 主题。
// 保留原有常量名，现有 UI 无需改动引用即可获得 nyaterm 默认外观。
// 运行时主题切换见 NyaTheme.ets（UI surface + 终端 16 色一体）。

export const T_BG_ROOT: string = '#0d1117';            // --df-bg
export const T_BG_PANEL: string = '#161b22';           // --df-bg-panel
export const T_BG_PANEL_ALT: string = '#12171f';       // --df-bg-section-header
export const T_BG_ELEVATED: string = '#1c2128';        // --df-bg-hover
export const T_BG_HOVER: string = '#1c2128';           // --df-bg-hover
export const T_BG_ACTIVE: string = '#30363d';          // --df-border
export const T_TAB_ACTIVE_BG: string = '#0d1117';      // --df-bg-terminal
export const T_TAB_ACTIVE_BORDER: string = '#30363d';  // --df-border
export const T_BORDER_SUBTLE: string = '#30363d';      // --df-border
export const T_BORDER_STRONG: string = '#3d444d';      // 稍强边框
export const T_TEXT_PRIMARY: string = '#c9d1d9';       // --df-text
export const T_TEXT_SECONDARY: string = '#8b949e';     // --df-text-muted
export const T_TEXT_MUTED: string = '#6e7681';         // --df-text-dimmed
export const T_BTN_SECONDARY: string = '#21262d';      // 次级按钮
export const T_BTN_SECONDARY_PRESS: string = '#30363d';
export const T_ACCENT: string = '#3b82f6';             // --df-primary
export const T_ACCENT_HOVER: string = '#2563eb';       // --df-primary-hover
export const T_ACCENT_PRESSED: string = '#1d4ed8';
export const T_SUCCESS: string = '#3fb950';
export const T_WARNING: string = '#d29922';
export const T_DANGER: string = '#ff7b72';
export const T_DELETE_RED: string = '#f85149';
export const T_TERM_BG: string = '#0d1117';           // --df-bg-terminal
export const T_TERM_FG: string = '#c9d1d9';           // terminal.foreground

// 字号（nyaterm 基准，移动端略放大保证可读性）
export const FS_XS: number = 11;
export const FS_SM: number = 12;
export const FS_MD: number = 13;
export const FS_LG: number = 15;
export const FS_XL: number = 18;

// 圆角
export const RADIUS_SM: number = 4;
export const RADIUS_MD: number = 6;
export const RADIUS_LG: number = 10;
