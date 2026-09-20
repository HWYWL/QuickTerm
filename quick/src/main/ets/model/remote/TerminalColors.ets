/**
 * 终端画布配色别名与内边距常量（沿用旧渲染代码中的命名）。
 * 由 pages/Index.ets 抽出（MVVM 整改 P0）。
 */

import { T_TERM_BG, T_TERM_FG, T_BG_PANEL_ALT, T_BG_ELEVATED,
  T_BORDER_SUBTLE, T_TEXT_PRIMARY, T_TEXT_MUTED,
  T_ACCENT, T_SUCCESS, T_DANGER } from '../Theme';

/** 深色主题别名（沿用旧渲染代码中的命名）。改由 Theme 转出 ——
 *  这些 token 是 export let，转出后仍随外观主题实时变化（本地 const 快照不跟）。 */
export { COL_BG, COL_SIDEBAR, COL_PANEL, COL_BORDER, COL_FG, COL_FG_DIM,
  COL_ACCENT, COL_GREEN, COL_RED } from '../Theme';

/** 终端专用：默认前景 = theme.slint term-fg；画布内边距左 10px / 顶 8px */
export const COL_TERM_FG = T_TERM_FG;
export const TERM_PAD_L = 10;
export const TERM_PAD_T = 8;
