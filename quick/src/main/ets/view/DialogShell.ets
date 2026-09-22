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
//
// ⚠️ 手势必须内联创建（2026-09-17 真机排查结论）：
//   PanGesture 经由方法返回值挂到 .gesture() 后，识别器不会注册进手势仲裁 ——
//   表现为触摸事件流完整到达节点（onTouch 可见 250vp 位移），但 onActionStart
//   永不回调；同一节点上内联创建的 TapGesture 却能正常触发。对照组实验：
//   蒙层内联 Pan 可拖、卡片 / 标题栏经 buildDrag() 方法返回的 Pan 无响应。
//   9af75c3 把手势从 build() 内联重构进 buildDrag() 方法，正是「弹窗拖不动」的
//   起点。项目里其他能正常拖的组件（RdpDiagnosticsHud）手势也都是内联的。
//   改这里时务必保持手势链内联，不要再抽成方法或 Builder。
import { T_TEXT_PRIMARY, T_TEXT_MUTED, T_BORDER_STRONG, T_BORDER_SUBTLE, T_BG_ELEVATED,
  FONT_L, SP_S, SP_M, SP_L, RAD_L, DUR_BASE, DUR_PANEL, CURVE_STD, CURVE_ENTER,
  DIALOG_MASK, DIALOG_RADIUS, DIALOG_BLUR, DIALOG_MAX_H, DIALOG_W_RATIO,
  DIALOG_ENTER_SCALE, withAlpha } from '../model/Theme';
import { PressableIcon } from './Pressable';
import { image } from '@kit.ImageKit';
import { componentSnapshot } from '@kit.ArkUI';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { DOMAIN } from '../common/AppConstants';

/** 关闭动效里的一个粒子（都是 vp） */
interface DissolveParticle {
  left: number;   // 在窗口中的落点
  top: number;
  size: number;   // 粒子边长
  srcX: number;   // 从快照里取样的位置（把该点挪到粒子容器左上角）
  srcY: number;
  dx: number;     // 飞散位移
  dy: number;
  rot: number;    // 飞散时旋转角度
  delay: number;  // 起飞延迟，制造层次
}

// DialogShell 实例序号：panelId 为空时用它兜底生成唯一 id（截图取组件要求 id 全应用唯一）
let DIALOG_SHELL_SEQ: number = 1;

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
  // 拖动手势统一绑在卡片根容器上（见 build() 末尾），有 / 无标题栏一视同仁，
  // 抓标题栏或内容区未被滚动容器消费的空白处都能拖。
  // 内容区的点击由 distance 阈值保住：手指落在色块 / 按钮上的轻微抖动
  // （小于 distance）仍判为点击；内容区滚动由子滚动容器按子优先级自然接管。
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

  // 面板素色，经 withAlpha 按 dialogOpacity 合成
  @Prop panelBase: string = T_BG_ELEVATED;
  // 主题是否接管表面色（AppStorage: themeOwnsSurfaces，Index.syncWallpaperTint 写入）。
  // 置 1（非「百搭」主题）时忽略上面传入的 panelBase，统一取该主题的面板色 ——
  // 有一批弹窗传的是内置常数 COL_PANEL，不这样覆盖它们会停在内置配色上，
  // 与新主题的其余表面（内容区/侧栏/活动栏）不一致。
  @StorageProp('themeOwnsSurfaces') themeOwnsSurfaces: number = 0;
  @StorageProp('dialogPanel') themePanel: string = T_BG_ELEVATED;
  // 液态玻璃主题（1 = 开）：描边换成半透明白（玻璃边缘受光）、投影转冷调
  @StorageProp('themeLiquidGlass') themeLiquidGlass: number = 0;
  // 窗口装饰风格：'' / 'win98' / 'xp' / 'hc'（取值见 AppTheme 的 chrome 字段）
  @StorageProp('themeChrome') themeChrome: string = '';
  // 弹窗蒙层色（Index.syncWallpaperTint 按主题写入；主题未指定时即历史值 #000000E6）。
  // 玻璃主题会传一档同色系的淡蒙层 —— 面板的 backdropBlur 采样的正是蒙层这一层，
  // 蒙层若是九成黑，面板就退化成灰卡片（缘由见 AppTheme.mask 的注释）
  @StorageProp('themeMask') themeMask: string = DIALOG_MASK;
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

  // ── 关闭动效：面板快照碎成粒子飞散 ──────────────────────────────────────
  // 兼容性：只用 componentSnapshot.getSync（API 12+）与基础动画属性，不碰高版本 API，
  // 因此鸿蒙 6（本项目 compatibleSdkVersion 6.1.0(23)）上同样可用；
  // 快照失败 / 取不到尺寸时**直接关闭**，不引入任何「弹窗关不掉」的风险。
  //
  // 为什么用快照切片、而不是 Particle 组件：Particle 只能另撒一把粒子，面板本体还在原地，
  // 看起来是「旁边冒火花」；把面板自己的像素切成小块飞散，才是鸿蒙 7 那种「面板化粒子消失」。
  @State dissolving: boolean = false;
  @State dispersed: boolean = false;   // false→true 触发飞散动画
  @State particles: DissolveParticle[] = [];
  @State hidePanel: boolean = false;   // 粒子出现后藏掉真面板（保留占位，避免布局跳动）
  private dissolvePm: image.PixelMap | null = null;
  // panelId 由调用方传、可能为空；为空时用实例序号兜底，保证「按 id 取组件」唯一
  private dissolveId: string = 'dlgshell_' + (DIALOG_SHELL_SEQ++).toString();

  /** 统一关闭入口：先播飞散动画，再真正关（任何一步失败都立刻关，绝不卡住弹窗） */
  private requestClose(): void {
    if (this.dissolving) {
      return;
    }
    this.dissolving = true;
    this.prepareDissolve().then((ok: boolean): void => {
      if (!ok) {
        this.onClose();
        return;
      }
      // 硬兜底：无论动画是否跑完，620ms 后一定关掉 —— 关闭的可靠性优先于观感
      setTimeout((): void => {
        this.releaseDissolve();
        this.onClose();
      }, 620);
      // 先渲染一帧粒子的初始态（与原面板重合），下一帧再置 dispersed，动画才有起点
      setTimeout((): void => {
        this.dispersed = true;
      }, 24);
    }).catch((): void => {
      this.onClose();
    });
  }

  /** 取快照并切粒子；返回 false 表示不做动效（调用方直接关） */
  private async prepareDissolve(): Promise<boolean> {
    const id = this.panelId.length > 0 ? this.panelId : this.dissolveId;
    let rect: number[] = [];
    let pm: image.PixelMap | null = null;
    try {
      rect = this.panelRectVp(id);
      pm = componentSnapshot.getSync(id);
    } catch (e) {
      hilog.error(DOMAIN, 'quickcore', 'dissolve snapshot err');
      return false;
    }
    if (pm === null || rect.length < 4 || rect[2] <= 1 || rect[3] <= 1) {
      return false;
    }
    let imgW = 0;
    let imgH = 0;
    try {
      const info = await pm.getImageInfo();
      imgW = info.size.width;
      imgH = info.size.height;
    } catch (e) {
      return false;
    }
    if (imgW <= 0 || imgH <= 0) {
      return false;
    }
    this.dissolvePm = pm;
    this.particles = this.buildParticles(rect[0], rect[1], rect[2], rect[3]);
    if (this.particles.length === 0) {
      return false;
    }
    this.hidePanel = true;
    hilog.info(DOMAIN, 'quickcore', 'dissolve start particles=%{public}d rect=%{public}d,%{public}d',
      this.particles.length, Math.round(rect[2]), Math.round(rect[3]));
    return true;
  }

  /** 面板矩形（窗口 vp）：left/top/width/height */
  private panelRectVp(id: string): number[] {
    const ui = this.getUIContext();
    const r = ui.getComponentUtils().getRectangleById(id);
    return [ui.px2vp(r.windowOffset.x), ui.px2vp(r.windowOffset.y),
      ui.px2vp(r.size.width), ui.px2vp(r.size.height)];
  }

  /**
   * 把面板切成网格粒子：每个粒子是一小块「从面板随机位置取样」的像素。
   * 网格 12×6 + 随机抖动，尺寸与位移都带随机，避免看出整齐的行列。
   */
  private buildParticles(left: number, top: number, w: number, h: number): DissolveParticle[] {
    const cols = 12;
    const rows = 6;
    const tile = Math.max(6, Math.round(w / cols));
    const out: DissolveParticle[] = [];
    for (let r = 0; r < rows; r++) {
      for (let c = 0; c < cols; c++) {
        // 取样点：该格中心再随机偏移，让粒子内容看起来是「碎的」
        const jx = (Math.random() - 0.5) * tile;
        const jy = (Math.random() - 0.5) * tile;
        const px = c * (w / cols);
        const py = r * (h / rows);
        // 位移：以面板中心为原点朝外飞，越靠外飞得越远；再叠加一点随机
        const cx = px + tile / 2 - w / 2;
        const cy = py + tile / 2 - h / 2;
        const dist = Math.max(1, Math.sqrt(cx * cx + cy * cy));
        const spread = 26 + Math.random() * 54;
        out.push({
          left: left + px,
          top: top + py,
          size: tile,
          srcX: left + px + jx,
          srcY: top + py + jy,
          dx: (cx / dist) * spread,
          dy: (cy / dist) * spread - 18 - Math.random() * 26,
          rot: (Math.random() - 0.5) * 90,
          delay: Math.round(Math.random() * 90),
        });
      }
    }
    return out;
  }

  /** 释放快照位图（不释放会一直占着整屏大小的内存） */
  private releaseDissolve(): void {
    const pm = this.dissolvePm;
    this.dissolvePm = null;
    if (pm !== null) {
      pm.release().catch((): void => {
      });
    }
    this.particles = [];
  }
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

  // ── 装饰风格（chrome）的三个语义判断，避免属性链里堆 && / ?: ─────────────
  // 已有标题栏着色的两档：Win98 深蓝、XP Luna 蓝。两者都是「标题栏染色 + 白字加粗」，
  // 差别只在渐变两端色，故合成一个判断 + 一个取色函数。
  private chromeTitles(): boolean {
    return this.themeChrome === 'win98' || this.themeChrome === 'xp';
  }

  // 标题栏渐变；（Win98: #000080 → #1084D0，XP Luna: #0054E3 → #3F8CF3）
  private titleBarGradient(): LinearGradientOptions {
    if (this.themeChrome === 'xp') {
      return { angle: 90, colors: [['#0054E3', 0], ['#3F8CF3', 1]] };
    }
    return { angle: 90, colors: [['#000080', 0], ['#1084D0', 1]] };
  }

  // 无装饰档：透明渐变占位。ArkUI 属性链没法整段省略，用 alpha 0 的同色渐变
  // 当「什么都不画」，这样不会盖掉下面面板自己的底色与毛玻璃。
  private noGradient(): LinearGradientOptions {
    return { angle: 90, colors: [['#00000000', 0], ['#00000000', 1]] };
  }

  // 面板描边（内圈）
  private panelBorder(): BorderOptions {
    if (this.themeChrome === 'win98') {
      // 抬升浮雕的内圈：上/左白高光，下/右灰阴影
      return { width: 1,
        color: { top: '#FFFFFF', left: '#FFFFFF', bottom: '#808080', right: '#808080' } };
    }
    if (this.themeChrome === 'hc') {
      // 高对比：2px 纯白实边。border 画在组件内部，加宽不改变外框尺寸
      return { width: 2, color: '#FFFFFF' };
    }
    return { width: 1, color: this.themeLiquidGlass === 1 ? '#B3FFFFFF' : T_BORDER_STRONG };
  }

  // 面板描边（Win98 浮浮雕的外圈）。用 outline 而不是第二层 border：outline 画在
  // 边框外侧且**不占布局** —— 换成 border 会让卡片比其它主题宽出 2vp，破坏宽度档位。
  private panelOutline(): OutlineOptions {
    if (this.themeChrome === 'win98') {
      return { width: 1, style: OutlineStyle.SOLID, radius: 0,
        color: { top: '#DFDFDF', left: '#DFDFDF', bottom: '#000000', right: '#000000' } };
    }
    return { width: 0, style: OutlineStyle.SOLID, radius: 0, color: '#00000000' };
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      // ── 蒙层：色值统一，点击关闭可开关 ──
      // 即使 maskClosable 为 false 也保留 onClick，用于吞掉点击、避免穿透到下层
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor(this.themeMask)
        .onClick((): void => {
          if (this.maskClosable) {
            this.requestClose();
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
              // Win98 / XP 活动窗口：标题白字加粗（深蓝底上必须换白，否则读不出来）
              .fontColor(this.chromeTitles() ? '#FFFFFF' : T_TEXT_PRIMARY)
              .fontWeight(this.chromeTitles() ? FontWeight.Bold : FontWeight.Medium)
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
                tint: this.chromeTitles() ? '#FFFFFF' : T_TEXT_MUTED,
                // 视觉盒 28 → 热区 40，向标题栏内侧扩展不与其他可点元素重叠
                padX: 6,
                padY: 6,
                marginRight: 0,
                onTap: (): void => {
                  this.requestClose();
                },
              })
            }
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)
          .padding({ left: SP_L, right: SP_S, top: SP_M, bottom: SP_S })
          // 活动窗口标题栏的横向渐变（Win98 深蓝 / XP Luna 蓝）；无装饰档走透明占位
          .linearGradient(this.chromeTitles() ? this.titleBarGradient() : this.noGradient())
          .border({ width: { bottom: 1 },
            color: this.themeChrome === 'win98' ? '#808080' : T_BORDER_SUBTLE })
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
        : withAlpha(this.themeOwnsSurfaces === 1 ? this.themePanel : this.panelBase,
          this.dialogOpacity))
      .backdropBlur(this.panelBlurAmount)
      .borderRadius(DIALOG_RADIUS)
      // 组件 id：供调用方按 id 取组件（截图等），默认值见 panelId 声明；
      // 调用方没传时用自己的实例 id 兜底 —— 关闭动效要按 id 取快照，没 id 就取不到
      .id(this.panelId.length > 0 ? this.panelId : this.dissolveId)
      // 飞散期间藏掉真面板：粒子已经在原地接管画面，两份同时出现会重影。
      // 用 Visibility.Hidden（保留占位）而不是条件渲染：一旦移出布局树，
      // Stack 的中心会重新算，粒子坐标（按旧面板矩形算的）立刻错位
      .visibility(this.hidePanel ? Visibility.Hidden : Visibility.Visible)
      // 描边：Win98 双圈浮雕 / 高对比 2px 白 / 液态玻璃镜面高光 / 其余常规强描边
      .border(this.panelBorder())
      .outline(this.panelOutline())
      // 液态玻璃的投影取冷调：玻璃浮在彩色氛围底上，纯黑影会显脏
      .shadow(this.themeLiquidGlass === 1
        ? { radius: RAD_L, color: withAlpha('#1a3a6b', 34), offsetX: 0, offsetY: SP_S }
        : { radius: 0, color: '#00000000', offsetX: 0, offsetY: 0 })
      // 拖拽偏移（相对居中位置）；panelDraggable 关闭时恒为 0
      .translate({ x: this.offX, y: this.offY })
      // 拖动手势：统一绑在卡片根容器上，标题栏是卡片的一部分，抓标题栏即可拖动。
      // 手势链必须内联（原因见文件头「⚠️ 手势必须内联创建」），不可抽方法。
      // distance 取 10（框架默认 5）偏高：内容区（设置页壁纸色块、各类按钮）全是
      // onClick，阈值太小会把落点抖动判成拖动、点击失效。不需要拖动的弹窗
      // （未传 panelDraggable）识别后由 onActionUpdate 空转兜住，位移恒为 0。
      .gesture(PanGesture({ distance: 10 })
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
        }))
      .transition(TransitionEffect.scale({ x: DIALOG_ENTER_SCALE, y: DIALOG_ENTER_SCALE })
        .combine(TransitionEffect.OPACITY)
        .animation({ duration: DUR_PANEL, curve: CURVE_ENTER }))

      // ── 关闭动效的粒子层 ──
      // 每个粒子是一小块「从面板快照取样」的像素：外层容器裁成 tile 大小，
      // 内层整图用负偏移把要取的那块挪进容器。整层压在真面板之上（同级后置即在上），
      // hitTestBehavior(None) 保证它不吃点击 —— 否则动画那 600ms 里蒙层点不动。
      if (this.dissolving && this.particles.length > 0 && this.dissolvePm !== null) {
        // 外层 Stack 只是给 ForEach 一个可挂属性的容器（ForEach 本身不是组件）
        Stack() {
          ForEach(this.particles, (p: DissolveParticle, idx: number): void => {
          Stack() {
            Image(this.dissolvePm)
              .objectFit(ImageFit.None)
              .translate({ x: p.srcX - p.left, y: p.srcY - p.top })
          }
          .width(p.size)
          .height(p.size)
          .clip(true)
          .position({ x: p.left, y: p.top })
          .translate({ x: this.dispersed ? p.dx : 0, y: this.dispersed ? p.dy : 0 })
          .rotate({ angle: this.dispersed ? p.rot : 0 })
          .scale({ x: this.dispersed ? 0.55 : 1, y: this.dispersed ? 0.55 : 1 })
          .opacity(this.dispersed ? 0 : 1)
          // Friction：起步快、末端收住，像被撒出去而不是匀速平移
          .animation({ duration: 520, curve: Curve.Friction, delay: p.delay })
        }, (p: DissolveParticle, idx: number): string => idx.toString() + '_' + p.left)
        }
        .width('100%')
        .height('100%')
        // 粒子层不能吃点击：否则动画那 600ms 内蒙层点不动（关闭的最后一拍反而卡住）
        .hitTestBehavior(HitTestMode.None)
      }
    }
    .width('100%')
    .height('100%')
  }
}
