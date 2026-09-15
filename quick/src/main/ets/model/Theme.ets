import { curves } from '@kit.ArkUI';

// 设计系统 —— 默认主题 GitHub Dark 的 UI surface 色（--df-* token）
// 配色取自 GitHub Dark 主题。
// 保留原有常量名，现有 UI 无需改动引用即可获得默认外观。
// 运行时主题切换：UI surface + 终端 16 色一体切换。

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

// 字号（基准值，移动端略放大保证可读性）
export const FS_XS: number = 11;
export const FS_SM: number = 12;
export const FS_MD: number = 13;
export const FS_LG: number = 15;
export const FS_XL: number = 18;

// 圆角
export const RADIUS_SM: number = 4;
export const RADIUS_MD: number = 6;
export const RADIUS_LG: number = 10;

// ============================================================================
// 设计基座（P1）
// 上方颜色与 FS_/RADIUS_ 为既有常量，保持原值不动，避免影响现存 UI。
// 以下为新增 token，新代码一律引用这里；旧常量的迁移按 P4 分批进行。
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

// 输入框底色：弹窗输入框与终端搜索栏此前各自硬编码 '#1b1d23'
export const T_INPUT_BG: string = '#1b1d23';
// 中性按钮底色：弹窗取消键与搜索栏翻页键此前各自硬编码 '#30333c'
export const T_BTN_NEUTRAL: string = '#30333c';

// 面板卡片
export const DIALOG_RADIUS: number = RAD_M;      // 12：替代 RAADIUS_LG(10)/RADIUS_MD(6) 混用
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
