// 日志迷你地图的几何模型（IDE minimap 的终端版）。
//
// 核心约定：**条带始终代表整个回滚缓冲**。行数多于条带画得下的行数时，按均匀 stride
// 抽样画。这一条约定同时解决三件事，缺任何一件都会露出问题：
//
//   1. 拖动必须丝滑（本文件最重要的一条）。条带高度 → 缓冲行号必须是**绝对映射**，
//      与当前视口无关。早先的实现让条带只显示「视口附近的一窗口」，于是映射依赖当前
//      视口，化简后每次 Move 事件都在上一次结果上再位移一次
//      （新 offset = 旧 offset + lineCount × (0.5 - p)），单次可达几十上百行 ——
//      手感就是「一格一格跳」，手指不动画面还会自己跑。改成整缓冲映射后，拖动是
//      触点高度的纯函数：手指停在哪儿，视口就落在哪儿，且滑块精确落在手指下。
//   2. 条带内容与滑块所指位置一致（否则滑块指着的内容并不是它标注的那一段）。
//   3. 内容不随视口变化 —— 只有缓冲增长时才变，所以拖动过程中画的是同一批行。
//
// 两个物理约束决定了参数取值：
//   · 横向：宽度按「不看清字、只看颜色与版式」定（46px，见 Index.minimapW()）。
//     80 列压进 46px 约 0.5px/字符，字必然糊，但缩进空白与颜色分布仍可辨。
//   · 纵向：一行至少 ~4px 才有可辨的版式。放不下就抽样，于是 20000 行的上限也能
//     一屏尽收；代价是最末最多 stride 行不会出现在条带里（滑块仍指得准）。
import { ScreenSegment } from './Types';

// 一个槽位最少占多少像素。这个数直接决定**多少行能一对一地各画一个方块**：
// 条带高 ÷ 它 = 槽位数，行数一旦超过槽位数就开始抽样（被抽掉的行整条不出现）。
// 取 4 太粗：700px 高的条带只画得下 175 行，三四百行的正常日志就已经在丢行，
// 而且每块厚达 4px，看着就是一排胖方块 —— 「每一行都要有方块」和「方块太大」
// 这两条其实是同一个原因。
// 1.5 是实机观感的下限：700px 能一对一画下约 460 行，槽位 1.5px 高、色块 1px、
// 缝 0.5px（再往下压，色块就顶到 1px 下限、缝也没了，相邻行糊成一条色带，
// 同时每帧的 fillRect 数量成倍涨，拖动会重新变涩）。
const MIN_LINE_PX = 1.5;

export interface MinimapGrid {
  slots: number;    // 条带里画多少个槽位（每个槽位一行）
  stride: number;   // 每个槽位跨几行（>= 1；1 = 逐行不抽样）
  linePx: number;   // 每个槽位的高度（vp）
  total: number;    // 逻辑总行数（历史 + 实时屏）
}

/**
 * 算出条带的槽位几何。
 *
 * 抽样是「均匀分布」而不是「取最近的若干行」：均匀才能让槽位高度与缓冲行号成正比，
 * 也就是让拖动映射保持绝对、让滑块位置与内容一致 —— 这是本文件全部设计的支点。
 */
export function minimapGrid(total: number, stripH: number): MinimapGrid {
  const cap = Math.max(1, Math.floor(stripH / MIN_LINE_PX));
  const slots = Math.max(1, Math.min(Math.max(total, 1), cap));
  const g: MinimapGrid = {
    slots: slots,
    stride: total > 0 ? total / slots : 1,
    linePx: stripH / slots,
    total: total,
  };
  return g;
}

/** 第 slot 个槽位对应哪一行（全局行号，0 = 最旧）。行数多于槽位时即抽样 */
export function minimapLineOf(grid: MinimapGrid, slot: number): number {
  // 最后一行兜住：抽样时 floor(slot × stride) 可能越界（stride 是小数）
  return Math.max(0, Math.min(grid.total - 1, Math.floor(slot * grid.stride)));
}

/** 取全局行号的段数组：< scrollMax 走历史，否则走实时屏（与 drawHistoryView 同一坐标系） */
export function minimapLineAt(scrollback: ScreenSegment[][], liveSegs: ScreenSegment[][],
  scrollMax: number, gi: number): ScreenSegment[] {
  if (gi < scrollMax) {
    return gi < scrollback.length ? scrollback[gi] : [];
  }
  const r = gi - scrollMax;
  return r < liveSegs.length ? liveSegs[r] : [];
}
