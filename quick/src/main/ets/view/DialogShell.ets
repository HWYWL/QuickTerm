// 统一弹窗外壳（P2）
//
// 背景：P2 之前，全项目 25 个 *Dialog.ets 全部是自绘浮层（@CustomDialog 零使用），
// 每个都重复实现「蒙层 + 面板卡片 + 标题栏 + 关闭按钮 + 进场动效」，且细节互不一致
// （蒙层 4 种 alpha、进场 3 种 scale、圆角 2 种、宽度 4 种，统计见 Theme.ets 弹窗段）。
//
// 本组件把这套骨架收敛为唯一实现，弹窗组件只负责写「标题栏以下」的内容。
//
// 用法（沿用项目既有的 @BuilderParam 命名属性传 builder 约定）：
//   DialogShell({
//     title: '属性',
//     panelWidth: DIALOG_W_S,
//     dialogOpacity: this.dialogOpacity,
//     onClose: (): void => { this.onClose(); },
//     content: (): void => { this.body() },
//   })
//
// 需要注意的两点：
//   1. 面板底色由 dialogOpacity 经 withAlpha 合成，弹窗透明度偏好因此自动生效
//      （P2 之前只有一半弹窗接了这个偏好）；需要纯色面板就传 dialogOpacity: 100。
//   2. 内容超长时的滚动由各弹窗自己在 content 里包 Scroll —— 外壳不猜测内容结构。
import { T_TEXT_PRIMARY, T_TEXT_MUTED, T_BORDER_STRONG, T_BORDER_SUBTLE, T_BG_ELEVATED,
  FONT_L, SP_S, SP_M, SP_L, DUR_BASE, DUR_PANEL, CURVE_STD, CURVE_ENTER,
  DIALOG_MASK, DIALOG_RADIUS, DIALOG_BLUR, DIALOG_MAX_H, DIALOG_W_RATIO,
  DIALOG_ENTER_SCALE, withAlpha } from '../model/Theme';
import { PressableIcon } from './Pressable';

@Component
export struct DialogShell {
  // 面板标题；为空则不渲染标题栏（需要异形标题的弹窗走这条）
  @Prop title: string = '';
  // 面板宽度（vp）；为 0 时改用 widthRatio
  @Prop panelWidth: number = 0;
  @Prop widthRatio: string = DIALOG_W_RATIO;
  @Prop maxHeightRatio: string = DIALOG_MAX_H;
  // 宽度上限（vp）：用于「比例宽 + 数值封顶」形态（如 90% + 720）。0 表示不封顶、用 widthRatio 兜底
  @Prop maxWidthCap: number = 0;
  // 固定高度：number 视为 vp（如 520），string 视为占比（如 '82%'）；
  // 空串表示高度由内容撑开
  @Prop panelFixedHeight: number | string = '';
  // 点击蒙层是否关闭
  @Prop maskClosable: boolean = true;
  // 标题栏右侧关闭按钮（title 为空时标题栏不渲染，本项随之失效）
  @Prop showClose: boolean = true;
  // 面板可拖动。P2 之前有 7 个弹窗各自实现了一套 offX/offY + PanGesture，
  // 这里收进外壳：偏移由外壳自己持有，弹窗被条件渲染销毁时随之归零，
  // 调用方既不需要声明状态、也不需要重置。
  // 手势落点按「有没有标题栏」分流（见 buildDrag / noDrag）：
  //   有标题栏 → 绑标题栏，拖动只认标题栏，内容区的点击 / 滚动不受影响；
  //   无标题栏 → 绑卡片根容器，这类弹窗把关闭入口画在内容里、没有标题栏可抓。
  // 带标题栏的弹窗一律置 true；无标题栏且关闭入口在内容里的弹窗自行按需开启。
  // 注意：不能叫 draggable —— CustomComponent 基类已占用该名字（通用属性）。
  @Prop panelDraggable: boolean = false;
  // 面板根容器的组件 id，默认为空（即不额外指定 id，交给框架自动命名）。
  // 需要「按 id 截图」的弹窗（如资产大盘的分享）传入自己的唯一 id，配合
  // componentSnapshot 取图 —— id 必须全应用唯一，所以不给默认值：
  // 所有弹窗都叫同一个名字会让按 id 取组件取到不想要的那一个。
  // 不能叫 id —— CustomComponent 基类已占用该名字。
  @Prop panelId: string = '';
  @State offX: number = 0;
  @State offY: number = 0;
  // 本次拖拽起始时的偏移（拖动增量以它为准，避免逐帧累加误差）
  private dragFromX: number = 0;
  private dragFromY: number = 0;

  // 拖动面板：distance(5) 让小位移仍判为点击，避免和关闭 / 刷新按钮抢手势
  private buildDrag(): PanGestureInterface {
    return PanGesture({ distance: 5 })
      .onActionStart((): void => {
        this.dragFromX = this.offX;
        this.dragFromY = this.offY;
      })
      .onActionUpdate((e: GestureEvent): void => {
        if (!this.panelDraggable) {
          return;
        }
        this.offX = this.dragFromX + e.offsetX;
        this.offY = this.dragFromY + e.offsetY;
      });
  }

  // 空手势占位（PanDirection.None 永不识别）：不需要拖动的场景挂它，
  // 免得容器上多出一个 PanGesture 去和内容区的点击 / 滚动抢手势。
  private noDrag(): PanGestureInterface {
    return PanGesture({ direction: PanDirection.None });
  }

  // 面板素色，经 withAlpha 按 dialogOpacity 合成
  @Prop panelBase: string = T_BG_ELEVATED;
  // 分享截图用：置 true 时面板底色完全透明 —— componentSnapshot 单独渲染节点时
  // 会把半透明底色渲染成不透明，弹窗透明度偏好在截图里失效；
  // 玻璃层改由分享图按同一 alpha 自己合成（见 DashboardDialog.captureShareImage）
  @Prop panelGlassHidden: boolean = false;
  // 弹窗面板不透明度（%），来自「设置-界面-弹窗透明度」；100 表示不透明
  @Prop dialogOpacity: number = 30;
  // 面板背景模糊半径。极少数弹窗需要按内容动态调整（如 AI 结果弹窗在流式生成
  // 期间传 0，省掉每次增量重绘都要做一遍的全屏高斯采样），默认即全局标准值。
  @Prop panelBlurAmount: number = DIALOG_BLUR;
  onClose: () => void = (): void => {};
  // 标题栏右侧、关闭按钮之前的附加操作区（如刷新）。
  // 缺省为空 builder —— 绝大多数弹窗没有附加操作，不传即可。
  @Builder
  emptyExtra() {}

  @BuilderParam headerExtra: () => void = this.emptyExtra;
  @BuilderParam content: () => void;

  // 面板宽度：数值优先，否则用占比（窄窗口兜底）
  private panelW(): number | string {
    return this.panelWidth > 0 ? this.panelWidth : this.widthRatio;
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      // ── 蒙层：色值统一，点击关闭可开关 ──
      // 即使 maskClosable 为 false 也保留 onClick，用于吞掉点击、避免穿透到下层
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor(DIALOG_MASK)
        .onClick((): void => {
          if (this.maskClosable) {
            this.onClose();
          }
        })
        .transition(TransitionEffect.OPACITY
          .animation({ duration: DUR_BASE, curve: CURVE_STD }))

      // ── 面板卡片 ──
      Column() {
        if (this.title !== '') {
          Row() {
            Text(this.title)
              .fontSize(FONT_L)
              .fontColor(T_TEXT_PRIMARY)
              .fontWeight(FontWeight.Medium)
              .layoutWeight(1)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
            // 调用方提供的标题栏附加操作（刷新等）；缺省为空 builder，渲染为空
            this.headerExtra()
            if (this.showClose) {
              PressableIcon({
                icon: $r('sys.symbol.xmark'),
                glyph: 15,
                box: 28,
                tint: T_TEXT_MUTED,
                // 视觉盒 28 → 热区 40，向标题栏内侧扩展不与其他可点元素重叠
                padX: 6,
                padY: 6,
                marginRight: 0,
                onTap: (): void => {
                  this.onClose();
                },
              })
            }
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)
          .padding({ left: SP_L, right: SP_S, top: SP_M, bottom: SP_S })
          .border({ width: { bottom: 1 }, color: T_BORDER_SUBTLE })
          // 有标题栏的弹窗：拖动只认标题栏。绑到卡片根容器会和内容区的
          // 点击 / 滚动抢手势（设置页的壁纸色块会点不动）。
          .gesture(this.panelDraggable ? this.buildDrag() : this.noDrag())
        }
        this.content()
      }
      .width(this.panelW())
      // maxWidth 兜底：固定宽度档位（340/380/520）在窄窗口下不得溢出屏幕
      .constraintSize({
        // 固定宽度档位（340/380/520）在窄窗口下不得溢出：用 widthRatio 兜底；
        // 「比例宽 + 数值封顶」形态（如 90% + 720）则由 maxWidthCap 覆盖
        maxWidth: this.maxWidthCap > 0 ? this.maxWidthCap : this.widthRatio,
        // 固定高度时令 min == max 得到精确高度；否则只封顶、由内容撑开
        minHeight: this.panelFixedHeight === '' ? 0 : this.panelFixedHeight,
        maxHeight: this.panelFixedHeight === '' ? this.maxHeightRatio : this.panelFixedHeight,
      })
      // 裁剪：内容区滚动时不得溢出圆角卡片（否则会渲染成直角、溢出到卡片外）
      .clip(true)
      .backgroundColor(this.panelGlassHidden ? Color.Transparent
        : withAlpha(this.panelBase, this.dialogOpacity))
      .backdropBlur(this.panelBlurAmount)
      .borderRadius(DIALOG_RADIUS)
      // 组件 id：供调用方按 id 取组件（截图等），默认值见 panelId 声明
      .id(this.panelId)
      .border({ width: 1, color: T_BORDER_STRONG })
      // 拖拽偏移（相对居中位置）；draggable 关闭时恒为 0
      .translate({ x: this.offX, y: this.offY })
      // 拖动手势的落点按「有没有标题栏」分流（见 buildDrag / noDrag）：
      //   有标题栏 → 绑标题栏（上面的 header 处），内容区完全不受影响；
      //   无标题栏 → 绑本卡片根容器，因为关闭入口画在内容里、没有标题栏可抓。
      // 其余情况用 noDrag 占位：父容器挂 PanGesture 会和子组件的点击 / 滚动
      // 抢手势，表现为「色块点不动、点了不切换」这类问题。
      .gesture(this.panelDraggable && this.title === '' ? this.buildDrag() : this.noDrag())
      .transition(TransitionEffect.scale({ x: DIALOG_ENTER_SCALE, y: DIALOG_ENTER_SCALE })
        .combine(TransitionEffect.OPACITY)
        .animation({ duration: DUR_PANEL, curve: CURVE_ENTER }))
    }
    .width('100%')
    .height('100%')
  }
}
