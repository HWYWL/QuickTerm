/**
 * 终端画布配色别名与内边距常量（沿用旧渲染代码中的命名）。
 * 由 pages/Index.ets 抽出（MVVM 整改 P0）。
 */

import { T_TERM_BG, T_TERM_FG, T_BG_PANEL_ALT, T_BG_ELEVATED,
  T_BORDER_SUBTLE, T_TEXT_PRIMARY, T_TEXT_MUTED,
  T_ACCENT, T_SUCCESS, T_DANGER } from '../Theme';

/** 深色主题别名（沿用旧渲染代码中的命名） */
export const COL_BG = T_TERM_BG;
export const COL_SIDEBAR = T_BG_PANEL_ALT;
export const COL_PANEL = T_BG_ELEVATED;
export const COL_BORDER = T_BORDER_SUBTLE;
export const COL_FG = T_TEXT_PRIMARY;
export const COL_FG_DIM = T_TEXT_MUTED;
export const COL_ACCENT = T_ACCENT;
export const COL_GREEN = T_SUCCESS;
export const COL_RED = T_DANGER;

/** 终端专用：默认前景 = theme.slint term-fg；画布内边距左 10px / 顶 8px */
export const COL_TERM_FG = T_TERM_FG;
export const TERM_PAD_L = 10;
export const TERM_PAD_T = 8;
