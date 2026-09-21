/**
 * 右栏「运行状态」监控栏：左缘拖拽手柄 + MonitorPanel。
 * 由 pages/Index.ets 的 @Builder monitorRail 抽出（MVVM 整改 P4）。
 *
 * 栏宽的归属（状态就近持有）：
 *   - 「已定栏宽」由页面持有（private 非 @State 字段）—— 折叠后重建本组件时用它恢复原宽度，
 *     且拖动结束才回写，不参与响应式追踪；
 *   - 「拖动中的栏宽」是本组件私有 @State —— 拖动期间每帧只重绘本组件，
 *     不再像原先那样每帧写页面的 @State，触发整页 build() 的 diff（页面有 20+ 弹窗分支）。
 *
 * 折叠态 collapsed 仍由页面持有：标签栏的「显示运行状态」按钮与内置的折叠入口都要写它。
 */

import { pointer } from '@kit.InputKit';
import { ProcRow, TermTab } from '../model/TermTab';
import { CURVE_SCROLL, DUR_PANEL } from '../model/Theme';
import { MonitorPanel } from './MonitorPanel';

/** 右栏默认宽度（vp） */
export const MONITOR_RAIL_W: number = 228;
/** 拖动范围（与原实现一致） */
const MONITOR_RAIL_MIN: number = 180;
const MONITOR_RAIL_MAX: number = 480;

@Component
export struct MonitorRail {
  /** 折叠态：页面持有，标签栏的「显示运行状态」按钮也写它 */
  @Link collapsed: boolean;
  /** 直通 MonitorPanel（其内部同为 @ObjectLink，避免 TermTab 被深拷贝） */
  @ObjectLink tab: TermTab;
  @Prop showAccel: boolean;
  @Prop showDocker: boolean;
  /** Redis 指标卡：仅当活动会话是 Redis 会话（session.redisEnabled）时为 true */
  @Prop showRedis: boolean;

  /** 构造时的已定栏宽。非装饰成员：只取一次，之后由组件自治，避免与本地状态互相覆盖 */
  initialWidth: number = MONITOR_RAIL_W;
  /** 拖动结束回写已定栏宽（页面用非 @State 字段接，不触发 diff） */
  onWidthSettled: (w: number) => void = (): void => {};

  onProcTap: (p: ProcRow) => void = (): void => {};
  onCollapse: () => void = (): void => {};
  onSysInfo: () => void = (): void => {};
  onAbout: () => void = (): void => {};
  onDocker: () => void = (): void => {};

  @State railWidth: number = MONITOR_RAIL_W;
  @State dragHover: boolean = false;
  private dragStartWidth: number = MONITOR_RAIL_W;

  aboutToAppear(): void {
    this.railWidth = this.initialWidth;
    this.dragStartWidth = this.initialWidth;
  }

  build() {
    Row() {
      // 左缘拖拽手柄（与左侧快速连接栏分隔条同款交互）
      Row()
        .width(6)
        .height('100%')
        .hoverEffect(HoverEffect.None)
        .backgroundColor(this.dragHover ? '#4a90e255' : Color.Transparent)
        .onHover((isHover: boolean): void => {
          this.dragHover = isHover;
          if (isHover) {
            cursorControl.setCursor(pointer.PointerStyle.RESIZE_LEFT_RIGHT);
          } else {
            cursorControl.restoreDefault();
          }
        })
        .gesture(PanGesture({ direction: PanDirection.Horizontal, distance: 4 })
          .onActionStart((_e: GestureEvent): void => {
            this.dragStartWidth = this.railWidth;
            cursorControl.setCursor(pointer.PointerStyle.RESIZE_LEFT_RIGHT);
          })
          .onActionUpdate((e: GestureEvent): void => {
            // 右栏向左拖 = 变宽
            this.railWidth = Math.min(MONITOR_RAIL_MAX,
              Math.max(MONITOR_RAIL_MIN, this.dragStartWidth - e.offsetX));
          })
          .onActionEnd((_e: GestureEvent): void => {
            cursorControl.restoreDefault();
            this.onWidthSettled(this.railWidth);
          })
          .onActionCancel((): void => {
            cursorControl.restoreDefault();
            this.onWidthSettled(this.railWidth);
          }))
      Column() {
        MonitorPanel({
          tab: this.tab,
          showRedis: this.showRedis,
          showAccel: this.showAccel,
          showDocker: this.showDocker,
          // 右栏看板上点进程行 → 弹操作菜单（终止 / 降优先级 / 查端口）。
          // 这里原先漏传回调，所以点了没反应（弹窗那条路径有，右栏这条没有）。
          onProcTap: (p: ProcRow): void => {
            this.onProcTap(p);
          },
          onCollapse: (): void => {
            this.onCollapse();
          },
          onSysInfo: (): void => {
            this.onSysInfo();
          },
          onAbout: (): void => {
            this.onAbout();
          },
          onDocker: (): void => {
            this.onDocker();
          },
        })
        }
      .layoutWeight(1)
      .height('100%')
      .padding(2)
    }
    .width(this.railWidth)
    .height('100%')
    // 显隐转场：向右滑出 / 从右滑入
    .transition(TransitionEffect.translate({ x: this.railWidth })
      .combine(TransitionEffect.OPACITY)
      .animation({ duration: DUR_PANEL, curve: CURVE_SCROLL }))
  }
}
