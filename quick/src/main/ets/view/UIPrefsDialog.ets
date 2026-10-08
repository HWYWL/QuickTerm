// 界面设置弹窗（从 Index.ets 抽出）
// 弹窗私有状态（分类选中、拖拽偏移、颜色面板）留在组件内；
// 与终端/壁纸/全局外观共享的设置项由父组件以 @Link 传入，动作走回调。
import { T_BG_ROOT, T_BG_PANEL_ALT, T_BG_ELEVATED, T_BORDER_SUBTLE,
  T_BORDER_STRONG, T_TEXT_PRIMARY, T_TEXT_SECONDARY, T_TEXT_MUTED,
  T_ACCENT, T_SUCCESS, T_DANGER, FONT_XS, FONT_S, RAD_XS, RAD_S,
  T_TERM_BG, BTN_TYPE, SP_M, SP_XS, SP_S, SP_L, SP_XL, DUR_BASE, CURVE_STD } from '../model/Theme';
import { HighlightRule, TERM_THEMES, TermTheme, ShortcutGroup, ShortcutRowData, UIPrefItem,
  setTermThemeByKey } from '../model/Types';
import { AboutContent } from './AboutDialog';
import { CloudSyncPanel } from './CloudSyncPanel';
import { MigrationPanel } from './MigrationPanel';
import { AiPanel } from './AiPanel';
import { Session } from '../model/Session';
import { SyncPayload } from '../model/cloud/CloudSyncEngine';
import { DialogShell } from './DialogShell';
import { WallpaperGlow, WallpaperPreset, wallpaperPresetOf, WALLPAPER_PRESETS,
  WALLPAPER_MASK_GRADIENT, WALLPAPER_MASK_IMAGE, WALLPAPER_SOLIDS,
  WallpaperSolid, isLightSolid } from '../model/Wallpaper';
import { AppTheme, APP_THEMES, appThemeOf } from '../model/AppTheme';
import { INPUT_EDGE } from './InputEdge';

// 颜色别名一律以别名导入 token（export let + 实时绑定），随外观主题切换
import { T_TERM_BG as COL_BG, T_BG_PANEL_ALT as COL_SIDEBAR,
  T_BG_ELEVATED as COL_PANEL, T_BORDER_SUBTLE as COL_BORDER,
  T_TEXT_PRIMARY as COL_FG, T_TEXT_MUTED as COL_FG_DIM,
  T_ACCENT as COL_ACCENT, T_SUCCESS as COL_GREEN, T_DANGER as COL_RED } from '../model/Theme';
// 分类切换时右侧内容区的入场位移（vp）：新分类从列表移动方向的那一侧滑入
const PREF_PAGE_SLIDE: number = 8;
// 左侧分类行高（vp）：选中高亮条靠它算纵向落点，改行高时必须同步这里
const PREF_ROW_H: number = 34;

@Component
export struct UIPrefsDialog {
  // ── 与全局共享的设置项（父组件 @Link 传入）──────────────────────────
  @Link termFontPx: number;
  @Link termLineSpacing: number;
  @Link termBoldNormal: boolean;
  @Link cursorStyle: string;
  @Link cursorColorHex: string;
  @Link rendererFps: number;
  @Link pasteConfirmMulti: boolean;
  @Link pasteExtraShortcuts: boolean;
  @Link notifyOnDone: boolean;
  // ── 监控阈值告警（设置 → 通知分类）──────────────────────────────────
  @Link alertEnabled: boolean;
  @Link alertCpu: number;
  @Link alertMem: number;
  @Link alertDisk: number;
  @Link dialogOpacity: number;
  // dock 活动栏不透明度（%，独立设置项，不再与弹窗透明度共用一份值）
  @Link dockOpacity: number;
  @Link wallpaper: string;
  @Link wallpaperOpacity: number;
  @Link termThemeKey: string;
  // 外观主题 key（设置 → 主题）。只有「百搭」主题支持壁纸/遮罩/透明度，
  // 其余主题的「壁纸」分类只显示一行说明，不展示那几项设置。
  @Link appThemeKey: string;
  @Link monitorCollapsed: boolean;
  // ── 监控采集开关（设置 → 侧栏分类）──────────────────────────────────
  // 这两个开关决定「采不采」而非「画不画」：关掉后对应探测整轮都不发，
  // 打开的服务器首轮会做一次能力嗅探，远端没有对应硬件时区块不显示（见 Index.accelSections）。
  @Link accelMonitorEnabled: boolean;
  @Link containerMonitorEnabled: boolean;
  // 回写开关由父组件负责（要一并清零嗅探状态以触发重新探测），故走回调而非直接改 @Link
  onSetAccelMonitor: (on: boolean) => void = (on: boolean): void => {};
  onSetContainerMonitor: (on: boolean) => void = (on: boolean): void => {};
  @Link sftpCollapsed: boolean;
  @Link sidebarCollapsed: boolean;
  // ── 配置迁移（设置 →「配置迁移」分类）──────────────────────────────────
  // 口令与状态都放在页面侧（Index）：Share Kit 的收发、持久化都在那里做，
  // 本组件只负责显示与转达用户动作
  @Link migrationPass: string;
  @Prop migrationCanGesture: boolean = false;
  @Prop migrationPackReady: boolean = false;
  @Prop migrationPackInfo: string = '';
  @Prop migrationSendActive: boolean = false;
  @Prop migrationRecvActive: boolean = false;
  @Prop migrationBusy: boolean = false;
  @Prop migrationStatus: string = '';
  @Prop migrationReport: string = '';
  @Prop migrationHasLastReceived: boolean = false;
  @Prop migrationGrabGlobal: boolean = false;
  onBuildMigrationPack: () => void = (): void => {};
  onToggleMigrationSend: () => void = (): void => {};
  onToggleMigrationRecv: () => void = (): void => {};
  onImportMigrationFile: () => void = (): void => {};
  onImportLastMigrationFile: () => void = (): void => {};
  onToggleMigrationGrab: (on: boolean) => void = (_on: boolean): void => {};
  onArmMigration: () => void = (): void => {};
  onDisarmMigration: () => void = (): void => {};
  onMigrationPassChanged: () => void = (): void => {};
  @Link highlightRules: HighlightRule[];
  @Link showHlDialog: boolean;
  @Link hlName: string;
  @Link hlPattern: string;
  @Link hlColor: string;
  @Link hlIgnoreCase: boolean;
  @Link hlEditId: string;
  // ── 会话录制（设置 → 录制分类）──────────────────────────────────────
  @Link recAutoStart: boolean;
  @Link recRawMode: boolean;
  @Link recTimestamps: boolean;
  @Link recIoLabels: boolean;
  @Link recSessionMeta: boolean;
  @Link recRotation: string;
  @Link recRotationMb: number;
  @Link recPathTemplate: string;
  // 打开录制文件管理面板（实现在父组件，共用沙箱文件系统访问）
  onOpenRecManager: () => void = (): void => {};
  // ── 动作回调（实现留在父组件，涉及持久化与终端重绘）────────────────
  onClose: () => void = (): void => {};
  onSaveTermPrefs: () => void = (): void => {};
  onApplyTermPrefs: () => void = (): void => {};
  onDraw: () => void = (): void => {};
  onPickWallpaper: () => void = (): void => {};
  onSaveHlRules: () => void = (): void => {};
  onSyncWallpaperTint: () => void = (): void => {};
  // 切换外观主题（父组件负责：强制/恢复透明度 + 重算表面阶梯色 + 落盘）
  onApplyAppTheme: () => void = (): void => {};
  // ── 会话同步（设置 → 会话同步分类，由父组件提供数据与回写）────────────
  provideSyncPayload: () => SyncPayload = (): SyncPayload => {
    return { sessions: [], extraGroups: [], collapsedGroups: [] };
  };
  onApplySyncedSessions: (sessions: Session[], extraGroups: string[], collapsed: string[]) => void =
    (): void => {};
  onSyncUnlocked: () => void = (): void => {};
  // 复用父组件的 builder（传输历史 / 高亮规则卡片）
  @BuilderParam transferBody: () => void;
  @BuilderParam hlRuleCardBuilder: (r: HighlightRule) => void;
  // ── 弹窗私有状态 ───────────────────────────────────────────────────
  @State uiPrefSel: number = 0;
  // 右侧内容区的切换过渡状态：先瞬时归零（旧内容在这一帧就被换掉，看不到跳变），
  // 再由 animateTo 淡入 + 位移归位，构成「换页」过渡
  @State prefFade: number = 1;
  @State prefShift: number = 0;
  @State cursorPickerOpen: boolean = false;
  @StorageProp('dialogPanel') dialogPanel: string = COL_PANEL;
  // 打开时定位到的分类（-1 = 默认「字体」）。侧栏 AI 面板的「设置」入口传 11（AI 助手），
  // 省去用户在分类列表里翻找；从别处打开时不传，走默认分类。
  @Prop initialPrefSel: number = -1;

  private presetColors: string[] = [
    '#9E9E9E', '#FFFFFF', '#F44336', '#FF9800', '#FFEB3B', '#4CAF50',
    '#00BCD4', '#2196F3', '#3F51B5', '#9C27B0', '#E91E63', '#FF5722',
    '#F48FB1', '#FF8A65', '#FFF176', '#A5D6A7', '#81D4FA', '#B39DDB',
    '#BDBDBD', '#E0E0E0', '#CDDC39', '#AED581', '#80DEEA', '#B0BEC5',
    '#795548', '#9FA8DA', '#CE93D8', '#A1887F', '#78909C', '#37474F',
  ];

  // 壁纸分类：'none' + 全部渐变预设
  private gradientIds: string[] =
    ['none'].concat(WALLPAPER_PRESETS.map((p: WallpaperPreset): string => p.id));

  // 渐变预设的线性渐变停靠点（面板缩略图用；'none' 用中性底色示意「不设壁纸」）
  private presetStops(wpId: string): Array<[ResourceColor, number]> {
    const p = wallpaperPresetOf(wpId);
    return p !== null ? p.stops : [['#1a2233', 0], ['#10141c', 1]];
  }

  private presetGlows(wpId: string): WallpaperGlow[] {
    const p = wallpaperPresetOf(wpId);
    return p !== null ? p.glows : [];
  }

  // 光晕色带 alpha（ArkUI 颜色为 #AARRGGBB）
  private glowHex(g: WallpaperGlow, alpha: string): string {
    return '#' + alpha + g.color.substring(1);
  }

  private wallpaperLabel(wpId: string): string {
    if (wpId === 'none') {
      return '无';
    }
    const p = wallpaperPresetOf(wpId);
    return p !== null ? p.label : wpId;
  }

  // 当前外观主题；仅它支持壁纸/遮罩/透明度（其余主题固定不透明表面）
  private activeTheme(): AppTheme {
    return appThemeOf(this.appThemeKey);
  }

  private themeSupportsWallpaper(): boolean {
    return this.activeTheme().supportsWallpaper;
  }

  // 切主题：写回 key 后交由父组件应用（强制/恢复透明度、重算表面色、切终端配色），
  // 再落盘并重绘终端（ANSI 色板可能随主题变了）
  private selectAppTheme(key: string): void {
    if (key === this.appThemeKey) {
      return;
    }
    this.appThemeKey = key;
    this.onApplyAppTheme();
    this.onSaveTermPrefs();
    this.onDraw();
  }

  // 选中一张壁纸，并把该类的默认遮罩一并写回：
  //   渐变预设 → 100%（渐变整体透出），图片壁纸 → 50%（保住面板/终端文字可读性）。
  // 遮罩随后仍可手动调；下次换壁纸时会再次回到该默认值。
  private selectWallpaper(id: string, mask: number): void {
    this.wallpaper = id;
    this.wallpaperOpacity = mask;
    this.onSaveTermPrefs();
    this.onSyncWallpaperTint();
    this.onDraw();
  }

  // 高亮规则卡片的 ForEach 键值：除 id 外还要带上会展示/影响渲染的字段。
  // 只写 id+enabled 时，改颜色或改正则后键值不变，ForEach 会复用旧卡片、界面不更新。
  private hlRuleKey(r: HighlightRule): string {
    return r.id + '|' + r.name + '|' + r.pattern + '|' + r.color +
      '|' + r.ignoreCase.toString() + '|' + r.enabled.toString();
  }

  // 是否「所有规则都开着」（预设 + 自定义一起看）。全开/全关这一个按钮的文案与动作
  // 都由它决定：全开 → 显示「一键全关」（点 = 全关）；否则 → 显示「一键全开」（点 = 全开）。
  // 部分开着也算「没全开」，点一下把所有规则打开 —— 比反过来更符合直觉。
  // 长度判空是防御：规则列表为空时 every 会返回 true，那时显示「一键全关」是错的。
  private allHlRulesOn(): boolean {
    return this.highlightRules.length > 0
      && this.highlightRules.every((r: HighlightRule): boolean => r.enabled);
  }

  private toggleAllHlRules(): void {
    const on = !this.allHlRulesOn();
    this.highlightRules = this.highlightRules.map((r: HighlightRule): HighlightRule => {
      return { id: r.id, name: r.name, pattern: r.pattern, color: r.color,
        ignoreCase: r.ignoreCase, enabled: on, builtin: r.builtin };
    });
    this.onSaveHlRules();
  }

  private uiPrefItems: UIPrefItem[] = [
    { icon: $r('sys.symbol.textformat'), label: '字体' },
    { icon: $r('sys.symbol.keyboard'), label: '输入' },
    { icon: $r('sys.symbol.eye'), label: '渲染' },
    { icon: $r('sys.symbol.exclamationmark_circle'), label: '通知' },
    { icon: $r('sys.symbol.paintbrush'), label: '壁纸' },
    { icon: $r('sys.symbol.paintbrush'), label: '主题' },
    { icon: $r('sys.symbol.paintbrush'), label: '文本高亮' },
    { icon: $r('sys.symbol.keyboard'), label: '快捷键' },
    { icon: $r('sys.symbol.square_grid_2x2'), label: '侧栏' },
    { icon: $r('sys.symbol.record_circle'), label: '录制' },
    { icon: $r('sys.symbol.icloud'), label: '会话同步' },
    // 紧跟「会话同步」：两者都是「把配置搬到别处」，放一起最顺手。
    // 注意分类索引被 Index 的 uiPrefSel 引用（12 = AI 助手），这里插一行就要同步改 Index
    { icon: $r('sys.symbol.doc_text'), label: '隔空传送' },
    { icon: $r('sys.symbol.square_and_pencil'), label: 'AI 助手' },
    { icon: $r('sys.symbol.arrow_down'), label: '下载' },
    { icon: $r('sys.symbol.info_circle'), label: '关于' },
  ];

  aboutToAppear(): void {
    if (this.initialPrefSel >= 0 && this.initialPrefSel < this.uiPrefItems.length) {
      this.uiPrefSel = this.initialPrefSel;
    }
  }

  // 切换设置分类：内容区「瞬隐 → 换页 → 淡入归位」，同一次 animateTo 里顺带让左侧
  // 列表的高亮在选中行之间过渡。
  //
  // 没有给右侧那 13 个 if/else 分支各挂 .transition()：一是「字体」分支是裸的
  // @Builder 调用（this.fontPrefsContent()），通用属性挂不上去；二是新旧两页会同时
  // 参与 Column 布局、把高度对半分，切换瞬间内容会跳一下。这里改驱动内容区自身的
  // opacity / translate，结构完全不动。
  private switchPref(index: number): void {
    if (index === this.uiPrefSel) {
      return;
    }
    // 位移方向跟随点击方向：往列表下方点 → 新内容从下方进来
    this.prefShift = index > this.uiPrefSel ? PREF_PAGE_SLIDE : -PREF_PAGE_SLIDE;
    // 归零必须放在 animateTo 外：这一步要瞬时生效，旧内容才不会被一边淡出一边替换
    this.prefFade = 0;
    this.getUIContext().animateTo({ duration: DUR_BASE, curve: CURVE_STD }, (): void => {
      this.uiPrefSel = index;
      this.prefFade = 1;
      this.prefShift = 0;
    });
  }

  // 录制轮转策略的分段选择按钮（设置 → 录制）
  @Builder
  recSegBtn(label: string, value: string) {
    Text(label)
      .fontSize(FONT_XS)
      .fontColor(this.recRotation === value ? COL_FG : T_TEXT_SECONDARY)
      .textAlign(TextAlign.Center)
      .padding({ top: SP_S, bottom: SP_S })
      .layoutWeight(1)
      .borderRadius(RAD_XS)
      .backgroundColor(this.recRotation === value ? T_BG_ELEVATED : T_BG_PANEL_ALT)
      .margin({ right: SP_S })
      .onClick((): void => {
        this.recRotation = value;
        this.onSaveTermPrefs();
      })
  }

  // ── 设置-字体分类的内容表单（大小/行距/加粗/光标类型/颜色/预览）──
  @Builder
  prefRow(label: string, desc: string) {
    Column() {
      Text(label)
        .fontSize(FONT_S)
        .fontColor(COL_FG)
      Text(desc)
        .fontSize(FONT_XS)
        .fontColor(COL_FG_DIM)
        .margin({ top: 3 })
    }
    .alignItems(HorizontalAlign.Start)
    .layoutWeight(1)
  }

  @Builder
  stepBox(value: string, onDec: () => void, onInc: () => void) {
    Row({ space: SP_S }) {
      Text('−')
        .fontSize(16)
        .fontColor(COL_FG)
        .width(26)
        .height(26)
        .textAlign(TextAlign.Center)
        .borderRadius(4)
        .backgroundColor('#30333c')
        .onClick(onDec)
      Text(value)
        .fontSize(FONT_XS)
        .fontColor(COL_FG)
        .constraintSize({ minWidth: 52 })
        .textAlign(TextAlign.Center)
      Text('+')
        .fontSize(16)
        .fontColor(COL_FG)
        .width(26)
        .height(26)
        .textAlign(TextAlign.Center)
        .borderRadius(4)
        .backgroundColor('#30333c')
        .onClick(onInc)
    }
    .alignItems(VerticalAlign.Center)
  }

  @Builder
  segChip(label: string, active: boolean, onClick: () => void) {
    Text(label)
      .fontSize(FONT_XS)
      .fontColor(active ? COL_FG : T_TEXT_SECONDARY)
      .height(28)
      .padding({ left: SP_M, right: SP_M })
      .borderRadius(RAD_XS)
      .border({ width: 1, color: active ? COL_ACCENT : T_BORDER_STRONG })
      .backgroundColor(active ? '#4a90e233' : Color.Transparent)
      .onClick(onClick)
  }

  // 光标颜色选择面板（当前色预览 + hex + 色块网格）
  @Builder
  cursorColorPopup() {
    Column({ space: SP_M }) {
      Row({ space: SP_S }) {
        Row()
          .width(20)
          .height(20)
          .borderRadius(4)
          .border({ width: 1, color: T_BORDER_STRONG })
          .backgroundColor(/^#[0-9a-fA-F]{6}$/.test(this.cursorColorHex) ? this.cursorColorHex : Color.Transparent)
        Text(this.cursorColorHex)
          .fontSize(FONT_XS)
          .fontColor(COL_FG)
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.Start }) {
        ForEach(this.presetColors, (c: string) => {
          Row()
            .width(26)
            .height(26)
            .borderRadius(6)
            .margin(SP_XS)
            .backgroundColor(c)
            .border({ width: 2, color: this.cursorColorHex.toUpperCase() === c.toUpperCase() ? COL_FG : Color.Transparent })
            .onClick((): void => {
              this.cursorColorHex = c;
              this.onSaveTermPrefs();
              this.onDraw();
              this.cursorPickerOpen = false;
            })
        }, (c: string): string => c)
      }
      .width(212)
    }
    .padding(SP_M)
    .width(230)
    .borderRadius(RAD_S)
    .backgroundColor(COL_PANEL)
    .border({ width: 1, color: T_BORDER_STRONG })
  }

  @Builder
  fontPrefsContent() {
    Scroll() {
      Column({ space: SP_L }) {
        // 终端字体大小（内联：@Builder 传值非响应式，直接绑定才能实时刷新）
        Row() {
          Column() {
            Text('终端字体大小')
              .fontSize(FONT_S)
              .fontColor(COL_FG)
            Text('终端文字的像素大小。')
              .fontSize(FONT_XS)
              .fontColor(COL_FG_DIM)
              .margin({ top: 3 })
            }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)
          Row({ space: SP_S }) {
            Text('−')
              .fontSize(16)
              .fontColor(COL_FG)
              .width(26)
              .height(26)
              .textAlign(TextAlign.Center)
              .borderRadius(4)
              .backgroundColor('#30333c')
              .onClick((): void => {
                this.termFontPx = Math.max(10, this.termFontPx - 1);
                this.onApplyTermPrefs();
              })
            Text(this.termFontPx + 'px')
              .fontSize(FONT_XS)
              .fontColor(COL_FG)
              .constraintSize({ minWidth: 52 })
              .textAlign(TextAlign.Center)
            Text('+')
              .fontSize(16)
              .fontColor(COL_FG)
              .width(26)
              .height(26)
              .textAlign(TextAlign.Center)
              .borderRadius(4)
              .backgroundColor('#30333c')
              .onClick((): void => {
                this.termFontPx = Math.min(32, this.termFontPx + 1);
                this.onApplyTermPrefs();
              })
            }
          .alignItems(VerticalAlign.Center)
          }
        .width('100%')
        .alignItems(VerticalAlign.Center)

        // 终端行距
        Row() {
          Column() {
            Text('终端行距')
              .fontSize(FONT_S)
              .fontColor(COL_FG)
            Text('调整终端行距，可设置得更紧凑或更宽松。')
              .fontSize(FONT_XS)
              .fontColor(COL_FG_DIM)
              .margin({ top: 3 })
            }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)
          Row({ space: SP_S }) {
            Text('−')
              .fontSize(16)
              .fontColor(COL_FG)
              .width(26)
              .height(26)
              .textAlign(TextAlign.Center)
              .borderRadius(4)
              .backgroundColor('#30333c')
              .onClick((): void => {
                this.termLineSpacing = Math.max(50, this.termLineSpacing - 10);
                this.onApplyTermPrefs();
              })
            Text(this.termLineSpacing + '%')
              .fontSize(FONT_XS)
              .fontColor(COL_FG)
              .constraintSize({ minWidth: 52 })
              .textAlign(TextAlign.Center)
            Text('+')
              .fontSize(16)
              .fontColor(COL_FG)
              .width(26)
              .height(26)
              .textAlign(TextAlign.Center)
              .borderRadius(4)
              .backgroundColor('#30333c')
              .onClick((): void => {
                this.termLineSpacing = Math.min(200, this.termLineSpacing + 10);
                this.onApplyTermPrefs();
              })
            }
          .alignItems(VerticalAlign.Center)
          }
        .width('100%')
        .alignItems(VerticalAlign.Center)

        // 终端字体加粗
        Row() {
          Column() {
            Text('终端字体加粗')
              .fontSize(FONT_S)
              .fontColor(COL_FG)
            Text('让普通终端输出使用加粗字重。')
              .fontSize(FONT_XS)
              .fontColor(COL_FG_DIM)
              .margin({ top: 3 })
            }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)
          Toggle({ type: ToggleType.Switch, isOn: this.termBoldNormal })
            .selectedColor(COL_ACCENT)
            .onChange((on: boolean): void => {
              this.termBoldNormal = on;
              this.onApplyTermPrefs();
            })
          }
        .width('100%')
        .alignItems(VerticalAlign.Center)

        // 光标类型（内联）
        Column() {
          Column() {
            Text('光标类型')
              .fontSize(FONT_S)
              .fontColor(COL_FG)
            Text('选择终端输入光标的形状。')
              .fontSize(FONT_XS)
              .fontColor(COL_FG_DIM)
              .margin({ top: 3 })
            }
          .alignItems(HorizontalAlign.Start)
          Row({ space: SP_S }) {
            Text('块状')
              .fontSize(FONT_XS)
              .fontColor(this.cursorStyle === 'block' ? COL_FG : T_TEXT_SECONDARY)
              .height(28)
              .padding({ left: SP_M, right: SP_M })
              .borderRadius(RAD_XS)
              .border({ width: 1, color: this.cursorStyle === 'block' ? COL_ACCENT : T_BORDER_STRONG })
              .backgroundColor(this.cursorStyle === 'block' ? '#4a90e233' : Color.Transparent)
              .onClick((): void => {
                this.cursorStyle = 'block';
                this.onSaveTermPrefs();
                this.onDraw();
              })
            Text('竖线')
              .fontSize(FONT_XS)
              .fontColor(this.cursorStyle === 'bar' ? COL_FG : T_TEXT_SECONDARY)
              .height(28)
              .padding({ left: SP_M, right: SP_M })
              .borderRadius(RAD_XS)
              .border({ width: 1, color: this.cursorStyle === 'bar' ? COL_ACCENT : T_BORDER_STRONG })
              .backgroundColor(this.cursorStyle === 'bar' ? '#4a90e233' : Color.Transparent)
              .onClick((): void => {
                this.cursorStyle = 'bar';
                this.onSaveTermPrefs();
                this.onDraw();
              })
            Text('下划线')
              .fontSize(FONT_XS)
              .fontColor(this.cursorStyle === 'underline' ? COL_FG : T_TEXT_SECONDARY)
              .height(28)
              .padding({ left: SP_M, right: SP_M })
              .borderRadius(RAD_XS)
              .border({ width: 1, color: this.cursorStyle === 'underline' ? COL_ACCENT : T_BORDER_STRONG })
              .backgroundColor(this.cursorStyle === 'underline' ? '#4a90e233' : Color.Transparent)
              .onClick((): void => {
                this.cursorStyle = 'underline';
                this.onSaveTermPrefs();
                this.onDraw();
              })
            }
          .margin({ top: SP_S })
          }
        .width('100%')
        .alignItems(HorizontalAlign.Start)

        // 光标颜色（内联）
        Column() {
          Column() {
            Text('光标颜色')
              .fontSize(FONT_S)
              .fontColor(COL_FG)
            Text('输入十六进制 RGB 颜色。')
              .fontSize(FONT_XS)
              .fontColor(COL_FG_DIM)
              .margin({ top: 3 })
            }
          .alignItems(HorizontalAlign.Start)
          Row({ space: SP_S }) {
            Row()
              .width(22)
              .height(22)
              .borderRadius(4)
              .border({ width: 1, color: T_BORDER_STRONG })
              .backgroundColor(/^#[0-9a-fA-F]{6}$/.test(this.cursorColorHex) ? this.cursorColorHex : Color.Transparent)
              .onClick((): void => {
                this.cursorPickerOpen = !this.cursorPickerOpen;
              })
              .bindPopup(this.cursorPickerOpen, {
                builder: this.cursorColorPopup(),
                placement: Placement.Bottom,
                popupColor: Color.Transparent,
                enableArrow: false,
                mask: { color: Color.Transparent },
                onStateChange: (e: PopupStateChangeParam): void => {
                  if (!e.isVisible) {
                    this.cursorPickerOpen = false;
                    }
                  }
              })
            TextInput({ text: this.cursorColorHex, placeholder: '#D4D4D4' })
              .width(140)
              .height(30)
              .fontSize(FONT_XS)
              .borderRadius(RAD_XS)
              .backgroundColor(T_BG_ELEVATED)
              .attributeModifier(INPUT_EDGE)
              .fontColor(COL_FG)
              .placeholderColor(COL_FG_DIM)
              .onChange((v: string): void => {
                this.cursorColorHex = v;
                if (/^#[0-9a-fA-F]{6}$/.test(v)) {
                  this.onSaveTermPrefs();
                  this.onDraw();
                  }
              })
            }
          .margin({ top: SP_S })
          .alignItems(VerticalAlign.Center)
          }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
    }
    .align(Alignment.Top)
    .layoutWeight(1)
    .width('100%')
    .scrollBar(BarState.Auto)
  }

  // ── 界面设置弹窗（左侧分类列表 + 右侧内容区，内容开发中）────
  @Builder
  UIPrefItemRow(icon: Resource, label: string, index: number) {
    Row() {
      SymbolGlyph(icon)
        .fontSize(15)
        .fontColor([this.uiPrefSel === index ? COL_FG : T_TEXT_SECONDARY])
        .width(24)
      Text(label)
        .fontSize(FONT_S)
        .fontColor(this.uiPrefSel === index ? COL_FG : T_TEXT_SECONDARY)
        .layoutWeight(1)
        .margin({ left: SP_S })
    }
    .width('100%')
    .height(PREF_ROW_H)
    .padding({ left: SP_M, right: SP_M })
    // 背景交给列表里的那条滑动高亮，本行只负责前景配色与点击
    .onClick((): void => {
      this.switchPref(index);
    })
  }

  // 阈值滑杆：50-99% 步进 1，拖动即写回设置（父组件负责持久化）
  @Builder
  alertRow(label: string, value: number, onChg: (v: number) => void) {
    Row() {
      Text(label)
        .fontSize(FONT_XS)
        .fontColor(T_TEXT_SECONDARY)
        .width(72)
      Slider({ value: value, min: 50, max: 99, step: 1, style: SliderStyle.OutSet })
        .layoutWeight(1)
        .selectedColor(COL_ACCENT)
        .onChange((v: number): void => {
          onChg(Math.round(v));
        })
      Text(Math.round(value) + '%')
        .fontSize(FONT_XS)
        .fontColor(COL_FG_DIM)
        .width(40)
        .textAlign(TextAlign.End)
    }
    .width('100%')
    .margin({ top: SP_S })
    .alignItems(VerticalAlign.Center)
  }

  build() {
    DialogShell({
      title: '设置',
      panelWidth: 730,
      widthRatio: '94%',
      panelFixedHeight: '86%',
      panelBase: this.dialogPanel,
      // 标题栏拖动（原组件自持的 prefsOffX/prefsOffY + PanGesture 收进外壳）
      panelDraggable: true,
      dialogOpacity: this.dialogOpacity,
      onClose: (): void => {
        this.onClose();
      },
      content: (): void => {
        this.body();
      },
    })
  }

  @Builder
  body() {
    Row() {
          // 左侧分类列表
          Column() {
            Stack({ alignContent: Alignment.TopStart }) {
              // 底层：整块选中高亮。落点由 uiPrefSel 换算，切换分类时它在
              // animateTo 里被补间，视觉上就是从上一行滑到下一行。
              Column()
                .width('100%')
                .height(PREF_ROW_H)
                .borderRadius(RAD_XS)
                .backgroundColor(T_BG_ELEVATED)
                .translate({ y: this.uiPrefSel * PREF_ROW_H })
              // 上层：分类行本身（背景透明，压在滑动高亮之上）
              Column() {
                ForEach(this.uiPrefItems, (item: UIPrefItem, i: number) => {
                  this.UIPrefItemRow(item.icon, item.label, i)
                }, (item: UIPrefItem): string => item.label)
              }
              .width('100%')
            }
            .width('100%')
          }
          .width(150)
          .height('100%')
          .padding({ top: SP_S, left: SP_S, right: SP_S })
          // 不设背景：与右侧内容区同为面板毛玻璃底色，仅以竖线分隔
          .border({ width: { right: 1 }, color: COL_BORDER })

          // 右侧内容区
          Column() {
            if (this.uiPrefSel === 1) {
              // 输入分类（全内联绑定）
              Column({ space: SP_XL }) {
                Row() {
                  Column() {
                    Text('确认多行粘贴')
                      .fontSize(FONT_S)
                      .fontColor(COL_FG)
                    Text('发送多行内容前显示确认窗口。')
                      .fontSize(FONT_XS)
                      .fontColor(COL_FG_DIM)
                      .margin({ top: 3 })
                    }
                  .alignItems(HorizontalAlign.Start)
                  .layoutWeight(1)
                  Toggle({ type: ToggleType.Switch, isOn: this.pasteConfirmMulti })
                    .selectedColor(COL_ACCENT)
                    .onChange((on: boolean): void => {
                      this.pasteConfirmMulti = on;
                      this.onSaveTermPrefs();
                    })
                  }
                .width('100%')
                .alignItems(VerticalAlign.Center)
                Row() {
                  Column() {
                    Text('额外粘贴快捷键')
                      .fontSize(FONT_S)
                      .fontColor(COL_FG)
                    Text('启用 Ctrl+Alt+V、Shift+Insert 和鼠标中键粘贴。')
                      .fontSize(FONT_XS)
                      .fontColor(COL_FG_DIM)
                      .margin({ top: 3 })
                    }
                  .alignItems(HorizontalAlign.Start)
                  .layoutWeight(1)
                  Toggle({ type: ToggleType.Switch, isOn: this.pasteExtraShortcuts })
                    .selectedColor(COL_ACCENT)
                    .onChange((on: boolean): void => {
                      this.pasteExtraShortcuts = on;
                      this.onSaveTermPrefs();
                    })
                  }
                .width('100%')
                .alignItems(VerticalAlign.Center)
                }
              .width('100%')
              .alignItems(HorizontalAlign.Start)
            } else if (this.uiPrefSel === 0) {
              // 字体分类
              this.fontPrefsContent()
            } else if (this.uiPrefSel === 4 && !this.themeSupportsWallpaper()) {
              // 非「百搭」主题不使用壁纸体系：整页只留说明，
              // 不展示壁纸选择 / 遮罩 / 弹窗与活动栏透明度（对该主题没有意义）
              Column({ space: SP_M }) {
                Column() {
                  Text('壁纸')
                    .fontSize(FONT_S)
                    .fontColor(COL_FG)
                  Text('当前主题不使用壁纸，如需调整壁纸、遮罩与透明度设置请切回【百搭】主题。')
                    .fontSize(FONT_XS)
                    .fontColor(COL_FG_DIM)
                    .margin({ top: 3 })
                }
                .width('100%')
                .alignItems(HorizontalAlign.Start)

                Text(this.activeTheme().frosted
                  ? '「' + this.activeTheme().name + '」使用半透明玻璃表面，描边取表面阶梯色：'
                  : '「' + this.activeTheme().name + '」固定使用不透明的表面阶梯：')
                  .fontSize(FONT_XS)
                  .fontColor(T_TEXT_SECONDARY)
                  .width('100%')
                Row({ space: 2 }) {
                  ForEach(this.activeTheme().ladder, (c: string): void => {
                    Column()
                      .layoutWeight(1)
                      .height(28)
                      .backgroundColor(c)
                  }, (c: string): string => c)
                }
                .width('100%')
                .borderRadius(RAD_XS)
                .clip(true)
                .border({ width: 1, color: T_BORDER_STRONG })

                Text('切回「百搭」主题即可继续使用壁纸、遮罩与透明度设置。')
                  .fontSize(FONT_XS)
                  .fontColor(COL_FG_DIM)
                  .width('100%')
              }
              .width('100%')
              .alignItems(HorizontalAlign.Start)
            } else if (this.uiPrefSel === 4) {
              // 壁纸分类（仅「百搭」主题）：图片（内置 / 自定义）与纯色两类
              Scroll() {
                Column({ space: SP_L }) {
                Column() {
                  Text('壁纸')
                    .fontSize(FONT_S)
                    .fontColor(COL_FG)
                  Text('选择一张壁纸，界面会沉浸式地适配它的颜色（强调色、面板、深浅）。')
                    .fontSize(FONT_XS)
                    .fontColor(COL_FG_DIM)
                    .margin({ top: 3 })
                  }
                .width('100%')
                .alignItems(HorizontalAlign.Start)

                // ── 纯色壁纸 ──
                // 开箱默认就是这里的「极光·纯色」，所以它必须有入口：否则用户改成
                // 别的壁纸之后，没有任何路径能切回来（渲染层只认 color:#hex 这个值）。
                Text('纯色壁纸')
                  .fontSize(FONT_S)
                  .fontColor(COL_FG)
                Flex({ wrap: FlexWrap.Wrap, alignItems: ItemAlign.Start }) {
                  ForEach(WALLPAPER_SOLIDS, (s: WallpaperSolid) => {
                    Column({ space: SP_XS }) {
                      Stack({ alignContent: Alignment.TopEnd }) {
                        Column()
                          .width(72)
                          .height(46)
                          .borderRadius(RAD_XS)
                          .backgroundColor(s.hex)
                          .border({ width: 2, color: this.wallpaper === s.id ? COL_ACCENT : T_BORDER_STRONG })
                        if (this.wallpaper === s.id) {
                          Text('✓')
                            .fontSize(11)
                            .fontColor(Color.White)
                            .width(16)
                            .height(16)
                            .textAlign(TextAlign.Center)
                            .borderRadius(8)
                            .backgroundColor(COL_ACCENT)
                            .margin({ top: 2, right: 2 })
                        }
                      }
                      .width(72)
                      .height(46)
                      .clip(true)
                      .onClick((): void => {
                        // 纯色壁纸的 tint 恒不透明，所以「壁纸透出多少」对它没意义 ——
                        // 但遮罩仍决定终端画布的压深。浅色底不拉满就是一片中灰，
                        // 于是浅色项交给 selectWallpaper 把遮罩重置成 100（终端保持标准深底）；
                        // 深色项不改用户的遮罩值，反正压深与否都不影响可读性。
                        if (s.light) {
                          this.selectWallpaper(s.id, 100);
                        } else {
                          this.wallpaper = s.id;
                          this.onSaveTermPrefs();
                          this.onSyncWallpaperTint();
                          this.onDraw();
                        }
                      })
                      Text(s.label)
                        .fontSize(FONT_XS)
                        .fontColor(COL_FG_DIM)
                    }
                    .alignItems(HorizontalAlign.Center)
                    .margin({ right: SP_M, bottom: SP_M })
                  }, (s: WallpaperSolid): string => s.id)
                }
                .width('100%')

                // 浅色底的真实后果：终端画布是按 wallpaperOpacity 往深里压的，浅底压不住，
                // 浅字深底那几套终端配色就会看不清。选中时已自动把遮罩拉满（见上面的 onClick），
                // 这里只把「为什么」和「想改回去该怎么办」讲清楚。
                if (isLightSolid(this.wallpaper)) {
                  Text('浅色壁纸下界面会自动换成浅色表面：面板、卡片、输入框、按钮与文字'
                    + '都跟着反过来，不用手动设置。\n\n'
                    + '另外浅色底会把终端区域一并带亮，所以选中它时已自动把「遮罩」拉满 —— '
                    + '终端因此保持标准深底。若你希望终端也透出这层淡色，把「遮罩」往左拉即可，'
                    + '但请同时换一套亮色终端配色（github-light / solarized-light / '
                    + 'catppuccin-latte 等），否则浅字深底会看不清。')
                    .fontSize(FONT_XS)
                    .fontColor(COL_FG_DIM)
                    .width('100%')
                }

                // ── 渐变壁纸 ──
                Text('渐变壁纸')
                  .fontSize(FONT_S)
                  .fontColor(COL_FG)
                Flex({ wrap: FlexWrap.Wrap, alignItems: ItemAlign.Start }) {
                  ForEach(this.gradientIds, (wp: string) => {
                    Column({ space: SP_XS }) {
                      Stack({ alignContent: Alignment.TopEnd }) {
                        Column()
                          .width(72)
                          .height(46)
                          .borderRadius(RAD_XS)
                          .linearGradient({ angle: 160, colors: this.presetStops(wp) })
                          .border({ width: 2, color: this.wallpaper === wp ? COL_ACCENT : T_BORDER_STRONG })
                        // 弥散光晕预览
                        ForEach(this.presetGlows(wp), (g: WallpaperGlow) => {
                          Column()
                            .width(g.size + '%')
                            .height(g.size + '%')
                            .borderRadius('50%')
                            .radialGradient({
                              center: ['50%', '50%'],
                              radius: '50%',
                              colors: [[this.glowHex(g, '44'), 0], [this.glowHex(g, '00'), 1]]
                            })
                            .position({ x: (g.x - g.size / 2) + '%', y: (g.y - g.size / 2) + '%' })
                        }, (g: WallpaperGlow) => g.color + g.x)
                        if (wp === 'none') {
                          Text('✕')
                            .fontSize(14)
                            .fontColor(T_TEXT_SECONDARY)
                          }
                        if (this.wallpaper === wp) {
                          Text('✓')
                            .fontSize(11)
                            .fontColor(Color.White)
                            .width(16)
                            .height(16)
                            .textAlign(TextAlign.Center)
                            .borderRadius(8)
                            .backgroundColor(COL_ACCENT)
                            .margin({ top: 2, right: 2 })
                          }
                        }
                      .width(72)
                      .height(46)
                      .clip(true)
                      .onClick((): void => {
                        if (wp === 'none') {
                          // 「无壁纸」是纯色底，没有遮罩概念，保持用户当前值
                          this.wallpaper = wp;
                          this.onSaveTermPrefs();
                          this.onSyncWallpaperTint();
                          this.onDraw();
                        } else {
                          this.selectWallpaper(wp, WALLPAPER_MASK_GRADIENT);
                        }
                      })
                      Text(this.wallpaperLabel(wp))
                        .fontSize(FONT_XS)
                        .fontColor(COL_FG_DIM)
                      }
                    .alignItems(HorizontalAlign.Center)
                    .margin({ right: SP_M, bottom: SP_M })
                  }, (wp: string): string => wp)
                  }
                .width('100%')

                // ── 图片壁纸 ──
                Text('图片壁纸')
                  .fontSize(FONT_S)
                  .fontColor(COL_FG)
                Row({ space: SP_M }) {
                  // 内置 MS
                  Column({ space: SP_XS }) {
                    Stack({ alignContent: Alignment.TopEnd }) {
                      Image($r('app.media.wallpaper_ms'))
                        .width(78)
                        .height(48)
                        .borderRadius(RAD_XS)
                        .objectFit(ImageFit.Cover)
                        .border({ width: 2, color: this.wallpaper === 'img:ms' ? COL_ACCENT : T_BORDER_STRONG })
                      if (this.wallpaper === 'img:ms') {
                        Text('✓')
                          .fontSize(11)
                          .fontColor(Color.White)
                          .width(16)
                          .height(16)
                          .textAlign(TextAlign.Center)
                          .borderRadius(8)
                          .backgroundColor(COL_ACCENT)
                          .margin({ top: 2, right: 2 })
                        }
                      }
                    Text('MS')
                      .fontSize(FONT_XS)
                      .fontColor(COL_FG_DIM)
                    }
                  .alignItems(HorizontalAlign.Center)
                  .onClick((): void => {
                    this.selectWallpaper('img:ms', WALLPAPER_MASK_IMAGE);
                  })
                  // 内置 Miku
                  Column({ space: SP_XS }) {
                    Stack({ alignContent: Alignment.TopEnd }) {
                      Image($r('app.media.wallpaper_miku'))
                        .width(78)
                        .height(48)
                        .borderRadius(RAD_XS)
                        .objectFit(ImageFit.Cover)
                        .border({ width: 2, color: this.wallpaper === 'img:miku' ? COL_ACCENT : T_BORDER_STRONG })
                      if (this.wallpaper === 'img:miku') {
                        Text('✓')
                          .fontSize(11)
                          .fontColor(Color.White)
                          .width(16)
                          .height(16)
                          .textAlign(TextAlign.Center)
                          .borderRadius(8)
                          .backgroundColor(COL_ACCENT)
                          .margin({ top: 2, right: 2 })
                        }
                      }
                    Text('Miku')
                      .fontSize(FONT_XS)
                      .fontColor(COL_FG_DIM)
                    }
                  .alignItems(HorizontalAlign.Center)
                  .onClick((): void => {
                    this.selectWallpaper('img:miku', WALLPAPER_MASK_IMAGE);
                  })
                  // 内置 Miku 赛博朋克
                  Column({ space: SP_XS }) {
                    Stack({ alignContent: Alignment.TopEnd }) {
                      Image($r('app.media.wallpaper_miku_cyberpunk'))
                        .width(78)
                        .height(48)
                        .borderRadius(RAD_XS)
                        .objectFit(ImageFit.Cover)
                        .border({ width: 2, color: this.wallpaper === 'img:miku_cp' ? COL_ACCENT : T_BORDER_STRONG })
                      if (this.wallpaper === 'img:miku_cp') {
                        Text('✓')
                          .fontSize(11)
                          .fontColor(Color.White)
                          .width(16)
                          .height(16)
                          .textAlign(TextAlign.Center)
                          .borderRadius(8)
                          .backgroundColor(COL_ACCENT)
                          .margin({ top: 2, right: 2 })
                        }
                      }
                    Text('初音·赛博')
                      .fontSize(FONT_XS)
                      .fontColor(COL_FG_DIM)
                    }
                  .alignItems(HorizontalAlign.Center)
                  .onClick((): void => {
                    this.selectWallpaper('img:miku_cp', WALLPAPER_MASK_IMAGE);
                  })
                  // 内置 MS 青
                  Column({ space: SP_XS }) {
                    Stack({ alignContent: Alignment.TopEnd }) {
                      Image($r('app.media.wallpaper_ms_cyan'))
                        .width(78)
                        .height(48)
                        .borderRadius(RAD_XS)
                        .objectFit(ImageFit.Cover)
                        .border({ width: 2, color: this.wallpaper === 'img:ms_cyan' ? COL_ACCENT : T_BORDER_STRONG })
                      if (this.wallpaper === 'img:ms_cyan') {
                        Text('✓')
                          .fontSize(11)
                          .fontColor(Color.White)
                          .width(16)
                          .height(16)
                          .textAlign(TextAlign.Center)
                          .borderRadius(8)
                          .backgroundColor(COL_ACCENT)
                          .margin({ top: 2, right: 2 })
                        }
                      }
                    Text('MS·青')
                      .fontSize(FONT_XS)
                      .fontColor(COL_FG_DIM)
                    }
                  .alignItems(HorizontalAlign.Center)
                  .onClick((): void => {
                    this.selectWallpaper('img:ms_cyan', WALLPAPER_MASK_IMAGE);
                  })
                  // 内置 MS 紫
                  Column({ space: SP_XS }) {
                    Stack({ alignContent: Alignment.TopEnd }) {
                      Image($r('app.media.wallpaper_ms_purple'))
                        .width(78)
                        .height(48)
                        .borderRadius(RAD_XS)
                        .objectFit(ImageFit.Cover)
                        .border({ width: 2, color: this.wallpaper === 'img:ms_purple' ? COL_ACCENT : T_BORDER_STRONG })
                      if (this.wallpaper === 'img:ms_purple') {
                        Text('✓')
                          .fontSize(11)
                          .fontColor(Color.White)
                          .width(16)
                          .height(16)
                          .textAlign(TextAlign.Center)
                          .borderRadius(8)
                          .backgroundColor(COL_ACCENT)
                          .margin({ top: 2, right: 2 })
                        }
                      }
                    Text('MS·紫')
                      .fontSize(FONT_XS)
                      .fontColor(COL_FG_DIM)
                    }
                  .alignItems(HorizontalAlign.Center)
                  .onClick((): void => {
                    this.selectWallpaper('img:ms_purple', WALLPAPER_MASK_IMAGE);
                  })
                  // 内置 Windows
                  Column({ space: SP_XS }) {
                    Stack({ alignContent: Alignment.TopEnd }) {
                      Image($r('app.media.wallpaper_windows'))
                        .width(78)
                        .height(48)
                        .borderRadius(RAD_XS)
                        .objectFit(ImageFit.Cover)
                        .border({ width: 2, color: this.wallpaper === 'img:win' ? COL_ACCENT : T_BORDER_STRONG })
                      if (this.wallpaper === 'img:win') {
                        Text('✓')
                          .fontSize(11)
                          .fontColor(Color.White)
                          .width(16)
                          .height(16)
                          .textAlign(TextAlign.Center)
                          .borderRadius(8)
                          .backgroundColor(COL_ACCENT)
                          .margin({ top: 2, right: 2 })
                        }
                      }
                    Text('Windows')
                      .fontSize(FONT_XS)
                      .fontColor(COL_FG_DIM)
                    }
                  .alignItems(HorizontalAlign.Center)
                  .onClick((): void => {
                    this.selectWallpaper('img:win', WALLPAPER_MASK_IMAGE);
                  })
                  }
                .width('100%')
                .alignItems(VerticalAlign.Top)

                // ── 图片壁纸：自定义 ──
                Row({ space: SP_M }) {
                  // 自定义
                  Column({ space: SP_XS }) {
                    Row() {
                      SymbolGlyph($r('sys.symbol.arrow_up'))
                        .fontSize(16)
                        .fontColor([T_TEXT_SECONDARY])
                      }
                    .width(78)
                    .height(48)
                    .borderRadius(RAD_XS)
                    .backgroundColor(T_BG_ELEVATED)
                    .border({ width: 2, color: this.wallpaper === 'custom' ? COL_ACCENT : T_BORDER_STRONG })
                    .alignItems(VerticalAlign.Center)
                    .justifyContent(FlexAlign.Center)
                    Text('自定义')
                      .fontSize(FONT_XS)
                      .fontColor(COL_FG_DIM)
                    }
                  .alignItems(HorizontalAlign.Center)
                  .onClick((): void => {
                    this.onPickWallpaper();
                  })
                  Button('选择文件...')
                    .type(BTN_TYPE)
                    .height(30)
                    .fontSize(FONT_XS)
                    .backgroundColor(COL_ACCENT)
                    .fontColor(Color.White)
                    .onClick((): void => {
                      this.onPickWallpaper();
                    })
                  }
                .width('100%')
                .alignItems(VerticalAlign.Top)

                // 遮罩透明度（越右壁纸越透出；纯色壁纸时无效果）
                Column() {
                  Text('遮罩')
                    .fontSize(FONT_S)
                    .fontColor(COL_FG)
                  Text('壁纸透过面板 / 终端背景的程度，越往右壁纸越透出。')
                    .fontSize(FONT_XS)
                    .fontColor(COL_FG_DIM)
                    .margin({ top: 3 })
                  Row({ space: SP_M }) {
                    Slider({
                      value: this.wallpaperOpacity,
                      min: 0,
                      max: 100,
                      step: 1,
                      style: SliderStyle.OutSet,
                    })
                      .selectedColor('#c76ae0')
                      .trackColor('#30333c')
                      .blockColor(Color.White)
                      .showTips(true)
                      .layoutWeight(1)
                      .onChange((v: number): void => {
                        this.wallpaperOpacity = Math.round(v);
                        this.onSaveTermPrefs();
                        this.onSyncWallpaperTint();
                        this.onDraw();
                      })
                    Text(this.wallpaperOpacity + '%')
                      .fontSize(FONT_XS)
                      .fontColor(COL_FG)
                      .width(44)
                      .textAlign(TextAlign.End)
                    }
                  .width('100%')
                  .margin({ top: SP_M })
                  .alignItems(VerticalAlign.Center)
                  }
                .width('100%')
                .alignItems(HorizontalAlign.Start)

                // 弹窗透明度（设置/关于/系统信息/新建会话弹窗面板的底色 alpha）
                Column() {
                  Text('弹窗透明度')
                    .fontSize(FONT_S)
                    .fontColor(COL_FG)
                  Text('弹窗面板底色的不透明度，越往左弹窗越透、壁纸越明显。与下面的活动栏透明度互不影响。')
                    .fontSize(FONT_XS)
                    .fontColor(COL_FG_DIM)
                    .margin({ top: 3 })
                  Row({ space: SP_M }) {
                    Slider({
                      value: this.dialogOpacity,
                      min: 0,
                      max: 100,
                      step: 1,
                      style: SliderStyle.OutSet,
                    })
                      .selectedColor('#c76ae0')
                      .trackColor('#30333c')
                      .blockColor(Color.White)
                      .showTips(true)
                      .layoutWeight(1)
                      .onChange((v: number): void => {
                        this.dialogOpacity = Math.round(v);
                        this.onSaveTermPrefs();
                        this.onSyncWallpaperTint();
                      })
                    Text(this.dialogOpacity + '%')
                      .fontSize(FONT_XS)
                      .fontColor(COL_FG)
                      .width(44)
                      .textAlign(TextAlign.End)
                    }
                  .width('100%')
                  .margin({ top: SP_M })
                  .alignItems(VerticalAlign.Center)
                  }
                .width('100%')
                .alignItems(HorizontalAlign.Start)

                // 活动栏透明度（最左侧 dock 功能栏底座的底色 alpha，独立设置项）
                Column() {
                  Text('活动栏透明度')
                    .fontSize(FONT_S)
                    .fontColor(COL_FG)
                  Text('最左侧功能栏底座的底色不透明度，越往左越透、壁纸越明显。与上面的弹窗透明度互不影响。')
                    .fontSize(FONT_XS)
                    .fontColor(COL_FG_DIM)
                    .margin({ top: 3 })
                  Row({ space: SP_M }) {
                    Slider({
                      value: this.dockOpacity,
                      min: 0,
                      max: 100,
                      step: 1,
                      style: SliderStyle.OutSet,
                    })
                      .selectedColor('#c76ae0')
                      .trackColor('#30333c')
                      .blockColor(Color.White)
                      .showTips(true)
                      .layoutWeight(1)
                      .onChange((v: number): void => {
                        this.dockOpacity = Math.round(v);
                        this.onSaveTermPrefs();
                        this.onSyncWallpaperTint();
                      })
                    Text(this.dockOpacity + '%')
                      .fontSize(FONT_XS)
                      .fontColor(COL_FG)
                      .width(44)
                      .textAlign(TextAlign.End)
                    }
                  .width('100%')
                  .margin({ top: SP_M })
                  .alignItems(VerticalAlign.Center)
                  }
                .width('100%')
                .alignItems(HorizontalAlign.Start)
                }
              .width('100%')
              .alignItems(HorizontalAlign.Start)
              }
            .align(Alignment.Top)
            .layoutWeight(1)
            .width('100%')
            .scrollBar(BarState.Auto)
            } else if (this.uiPrefSel === 2) {
              // 渲染分类：鸿蒙无软件/GPU 渲染器切换（ArkUI 恒走 GPU 加速管线），
              // 提供实际可用的重绘帧率限制
              Scroll() {
              Column({ space: SP_XL }) {
                Column() {
                  Text('渲染器')
                    .fontSize(FONT_S)
                    .fontColor(COL_FG)
                  Text('鸿蒙版始终使用系统 GPU 加速渲染（ArkUI RenderService），无需选择渲染后端。')
                    .fontSize(FONT_XS)
                    .fontColor(COL_FG_DIM)
                    .margin({ top: 3 })
                  }
                .width('100%')
                .alignItems(HorizontalAlign.Start)

                Column() {
                  Text('重绘帧率')
                    .fontSize(FONT_S)
                    .fontColor(COL_FG)
                  Text('限制终端重绘频率：高频日志输出时降低帧率可减少负载与耗电。')
                    .fontSize(FONT_XS)
                    .fontColor(COL_FG_DIM)
                    .margin({ top: 3 })
                  Row({ space: SP_S }) {
                    Text('自动')
                      .fontSize(FONT_XS)
                      .fontColor(this.rendererFps === 0 ? COL_FG : T_TEXT_SECONDARY)
                      .height(28)
                      .padding({ left: SP_M, right: SP_M })
                      .borderRadius(RAD_XS)
                      .border({ width: 1, color: this.rendererFps === 0 ? COL_ACCENT : T_BORDER_STRONG })
                      .backgroundColor(this.rendererFps === 0 ? '#4a90e233' : Color.Transparent)
                      .onClick((): void => {
                        this.rendererFps = 0;
                        this.onSaveTermPrefs();
                      })
                    Text('30 FPS')
                      .fontSize(FONT_XS)
                      .fontColor(this.rendererFps === 30 ? COL_FG : T_TEXT_SECONDARY)
                      .height(28)
                      .padding({ left: SP_M, right: SP_M })
                      .borderRadius(RAD_XS)
                      .border({ width: 1, color: this.rendererFps === 30 ? COL_ACCENT : T_BORDER_STRONG })
                      .backgroundColor(this.rendererFps === 30 ? '#4a90e233' : Color.Transparent)
                      .onClick((): void => {
                        this.rendererFps = 30;
                        this.onSaveTermPrefs();
                      })
                    Text('60 FPS')
                      .fontSize(FONT_XS)
                      .fontColor(this.rendererFps === 60 ? COL_FG : T_TEXT_SECONDARY)
                      .height(28)
                      .padding({ left: SP_M, right: SP_M })
                      .borderRadius(RAD_XS)
                      .border({ width: 1, color: this.rendererFps === 60 ? COL_ACCENT : T_BORDER_STRONG })
                      .backgroundColor(this.rendererFps === 60 ? '#4a90e233' : Color.Transparent)
                      .onClick((): void => {
                        this.rendererFps = 60;
                        this.onSaveTermPrefs();
                      })
                    }
                  .margin({ top: SP_S })
                  }
                .width('100%')
                .alignItems(HorizontalAlign.Start)

                Column() {
                  Text('配色方案')
                    .fontSize(FONT_S)
                    .fontColor(COL_FG)
                  Text('终端 ANSI 16 色与默认前景色；终端背景仍由壁纸/遮罩控制。')
                    .fontSize(FONT_XS)
                    .fontColor(COL_FG_DIM)
                    .margin({ top: 3 })
                  Column({ space: SP_S }) {
                    ForEach(TERM_THEMES, (t: TermTheme): void => {
                      Row({ space: SP_S }) {
                        // 色板预览：主题 16 色前 8 色
                        Row({ space: 2 }) {
                          ForEach(t.ansi16.slice(0, 8), (c: string): void => {
                            Row().width(8).height(20).backgroundColor(c)
                          }, (c: string): string => c)
                          }
                        .borderRadius(4)
                        .clip(true)
                        Text(t.name)
                          .fontSize(FONT_XS)
                          .fontColor(this.termThemeKey === t.key ? COL_FG : T_TEXT_SECONDARY)
                          .layoutWeight(1)
                        if (this.termThemeKey === t.key) {
                          Text('✓')
                            .fontSize(FONT_XS)
                            .fontColor(COL_ACCENT)
                          }
                        }
                      .width('100%')
                      .height(34)
                      .padding({ left: SP_M, right: SP_M })
                      .borderRadius(RAD_XS)
                      .border({ width: 1, color: this.termThemeKey === t.key ? COL_ACCENT : T_BORDER_STRONG })
                      .backgroundColor(this.termThemeKey === t.key ? '#4a90e233' : Color.Transparent)
                      .alignItems(VerticalAlign.Center)
                      .onClick((): void => {
                        this.termThemeKey = t.key;
                        setTermThemeByKey(t.key);
                        this.onSaveTermPrefs();
                        this.onDraw();
                      })
                    }, (t: TermTheme): string => t.key)
                    }
                  .width('100%')
                  .margin({ top: SP_S })
                  }
                .width('100%')
                .alignItems(HorizontalAlign.Start)
                }
              .width('100%')
              .alignItems(HorizontalAlign.Start)
              }
              .align(Alignment.Top)
              .layoutWeight(1)
              .width('100%')
              .scrollBar(BarState.Auto)
            } else if (this.uiPrefSel === 3) {
              // 通知分类：命令完成通知 + 监控阈值告警（原与「渲染」同一页，现独立成页）
              Scroll() {
              Column({ space: SP_XL }) {
                Column() {
                  Text('命令完成通知')
                    .fontSize(FONT_S)
                    .fontColor(COL_FG)
                  Text('应用切到后台后，命令输出停止时发送系统通知提醒你回来。')
                    .fontSize(FONT_XS)
                    .fontColor(COL_FG_DIM)
                    .margin({ top: 3 })
                  Row() {
                    Text('后台执行完成时通知我')
                      .fontSize(FONT_XS)
                      .fontColor(T_TEXT_SECONDARY)
                      .layoutWeight(1)
                    Toggle({ type: ToggleType.Switch, isOn: this.notifyOnDone })
                      .selectedColor(COL_ACCENT)
                      .onChange((isOn: boolean): void => {
                        this.notifyOnDone = isOn;
                        this.onSaveTermPrefs();
                      })
                    }
                  .width('100%')
                  .margin({ top: SP_S })
                  .alignItems(VerticalAlign.Center)
                  }
                .width('100%')
                .alignItems(HorizontalAlign.Start)

                Column() {
                  Text('监控告警')
                    .fontSize(FONT_S)
                    .fontColor(COL_FG)
                  Text('CPU / 内存 / 磁盘连续两次采样超过阈值时推送系统通知；仅应用在后台时提醒，同一指标 15 分钟内不重复。')
                    .fontSize(FONT_XS)
                    .fontColor(COL_FG_DIM)
                    .margin({ top: 3 })
                  Row() {
                    Text('启用阈值告警')
                      .fontSize(FONT_XS)
                      .fontColor(T_TEXT_SECONDARY)
                      .layoutWeight(1)
                    Toggle({ type: ToggleType.Switch, isOn: this.alertEnabled })
                      .selectedColor(COL_ACCENT)
                      .onChange((isOn: boolean): void => {
                        this.alertEnabled = isOn;
                        this.onSaveTermPrefs();
                      })
                    }
                  .width('100%')
                  .margin({ top: SP_S })
                  .alignItems(VerticalAlign.Center)
                  this.alertRow('CPU 阈值', this.alertCpu, (v: number): void => {
                    this.alertCpu = v;
                    this.onSaveTermPrefs();
                  })
                  this.alertRow('内存阈值', this.alertMem, (v: number): void => {
                    this.alertMem = v;
                    this.onSaveTermPrefs();
                  })
                  this.alertRow('磁盘阈值', this.alertDisk, (v: number): void => {
                    this.alertDisk = v;
                    this.onSaveTermPrefs();
                  })
                }
                .width('100%')
                .alignItems(HorizontalAlign.Start)
                .opacity(this.alertEnabled ? 1 : 0.45)
                }
              .width('100%')
              .alignItems(HorizontalAlign.Start)
              }
              .align(Alignment.Top)
              .layoutWeight(1)
              .width('100%')
              .scrollBar(BarState.Auto)
            } else if (this.uiPrefSel === 5) {
              // 主题分类：整体外观的表面色（根背景 / 内容区 / 弹窗面板 / 侧栏）。
              // 卡片上的 4 个色块即该主题的表面阶梯（canvas → surface → elevated → card）。
              Scroll() {
                Column({ space: SP_L }) {
                  Column() {
                    Text('主题')
                      .fontSize(FONT_S)
                      .fontColor(COL_FG)
                    Text('整体外观的表面色。除「百搭」外的主题不使用壁纸体系；磨砂与液态玻璃主题的表面是半透明的，其余主题固定使用不透明表面阶梯。')
                      .fontSize(FONT_XS)
                      .fontColor(COL_FG_DIM)
                      .margin({ top: 3 })
                  }
                  .width('100%')
                  .alignItems(HorizontalAlign.Start)

                  Column({ space: SP_S }) {
                    // 键里带上选中态：ForEach 复用旧卡片时，只靠 key 不变的话
                    // 边框/选中勾不会跟着 appThemeKey 重画
                    ForEach(APP_THEMES, (t: AppTheme): void => {
                      Row({ space: SP_M }) {
                        Row({ space: 2 }) {
                          ForEach(t.ladder, (c: string): void => {
                            Column()
                              .width(13)
                              .height(18)
                              .backgroundColor(c)
                          }, (c: string): string => c)
                        }
                        .padding(3)
                        .borderRadius(RAD_XS)
                        .backgroundColor(T_BG_ROOT)
                        .border({ width: 1, color: T_BORDER_STRONG })
                        Column({ space: 2 }) {
                          Text(t.name)
                            .fontSize(FONT_S)
                            .fontColor(this.appThemeKey === t.key ? COL_FG : T_TEXT_SECONDARY)
                          Text(t.desc)
                            .fontSize(FONT_XS)
                            .fontColor(COL_FG_DIM)
                            .maxLines(2)
                          // liquidGlass 是「玻璃 + 镜面高光」的统称，Apple 与鸿蒙两族都在用，
                          // 徽标取材质中性表述，不绑到某一族的叫法上
                          Text(t.source + (t.supportsWallpaper ? ' · 支持壁纸' : ' · 不使用壁纸')
                            + (t.liquidGlass ? ' · 玻璃表面' : ''))
                            .fontSize(FONT_XS)
                            .fontColor(COL_FG_DIM)
                        }
                        .layoutWeight(1)
                        .alignItems(HorizontalAlign.Start)
                        if (this.appThemeKey === t.key) {
                          Text('✓')
                            .fontSize(FONT_XS)
                            .fontColor(COL_ACCENT)
                        }
                      }
                      .width('100%')
                      .padding(SP_M)
                      .borderRadius(RAD_S)
                      .border({ width: 1, color: this.appThemeKey === t.key ? COL_ACCENT : T_BORDER_STRONG })
                      .backgroundColor(this.appThemeKey === t.key ? '#4a90e233' : Color.Transparent)
                      .alignItems(VerticalAlign.Top)
                      .onClick((): void => {
                        this.selectAppTheme(t.key);
                      })
                    }, (t: AppTheme): string =>
                      t.key + '|' + (this.appThemeKey === t.key ? '1' : '0'))
                  }
                  .width('100%')
                }
                .width('100%')
                .alignItems(HorizontalAlign.Start)
              }
              .align(Alignment.Top)
              .layoutWeight(1)
              .width('100%')
              .scrollBar(BarState.Auto)
            } else if (this.uiPrefSel === 6) {
              // 文本高亮分类：预设规则 + 自定义规则。
              // 必须包 Scroll：预设规则已有 12 条（见 Types.defaultHighlightRules），
              // 在常见窗口高度下必然超出内容区 —— 本页与其它分类一样是「可滚动长列表」。
              Scroll() {
                Column({ space: SP_XL }) {
                  Row() {
                    Text('文本高亮')
                      .fontSize(FONT_S)
                      .fontColor(COL_FG)
                      .layoutWeight(1)
                    // 一个按钮承担两个方向：文案随「是否所有规则都开着」翻转 ——
                    // 全开时显示「一键全关」（点它 = 全关），否则显示「一键全开」
                    Text(this.allHlRulesOn() ? '一键全关' : '一键全开')
                      .fontSize(FONT_XS)
                      .fontColor(COL_ACCENT)
                      .onClick((): void => {
                        this.toggleAllHlRules();
                      })
                  }
                  .width('100%')
                  .alignItems(VerticalAlign.Center)
                  Text('按规则自动为终端文本着色（IP、日志级别、时间、文件权限与大小等），规则随偏好保存。')
                    .fontSize(FONT_XS)
                    .fontColor(COL_FG_DIM)
                    .margin({ top: 3 })

                  Column() {
                    Row() {
                      Text('预设规则')
                        .fontSize(FONT_S)
                        .fontColor(COL_FG)
                        .layoutWeight(1)
                      }
                    .width('100%')
                    Text('覆盖 IP 与端口、日志等级、文件权限、时间、链接、文件大小、shell 语法与数字')
                      .fontSize(FONT_XS)
                      .fontColor(COL_FG_DIM)
                      .width('100%')
                      .margin({ top: 2 })
                    }
                  .width('100%')
                  .alignItems(HorizontalAlign.Start)

                  Column({ space: SP_S }) {
                    ForEach(this.highlightRules.filter((r: HighlightRule): boolean => r.builtin),
                      (r: HighlightRule): void => {
                        this.hlRuleCardBuilder(r)
                      }, (r: HighlightRule): string => this.hlRuleKey(r))
                    }
                  .width('100%')

                  Row() {
                    Text('自定义规则')
                      .fontSize(FONT_S)
                      .fontColor(COL_FG)
                      .layoutWeight(1)
                    }
                  .width('100%')
                  .alignItems(VerticalAlign.Center)

                  Column() {
                    Row({ space: SP_S }) {
                      SymbolGlyph($r('sys.symbol.plus_circle'))
                        .fontSize(18)
                        .fontColor([T_TEXT_SECONDARY])
                      Text('添加规则')
                        .fontSize(FONT_XS)
                        .fontColor(T_TEXT_SECONDARY)
                      }
                    .width('100%')
                    .height(44)
                    .justifyContent(FlexAlign.Center)
                    .borderRadius(RAD_XS)
                    .border({ width: 1, color: T_BORDER_STRONG })
                    .onClick((): void => {
                      this.hlEditId = '';
                      this.hlName = '';
                      this.hlPattern = '';
                      this.hlColor = '#FF5555';
                      this.hlIgnoreCase = true;
                      this.showHlDialog = true;
                    })
                    ForEach(this.highlightRules.filter((r: HighlightRule): boolean => !r.builtin),
                      (r: HighlightRule): void => {
                        this.hlRuleCardBuilder(r)
                      }, (r: HighlightRule): string => this.hlRuleKey(r))
                    }
                  .width('100%')
                  .alignItems(HorizontalAlign.Start)
                  }
                .width('100%')
                .alignItems(HorizontalAlign.Start)
              }
              .align(Alignment.Top)
              .layoutWeight(1)
              .width('100%')
              .scrollBar(BarState.Auto)
            } else if (this.uiPrefSel === 7) {
              // 快捷键分类（原独立弹窗内容并入设置页）
              Scroll() {
                Column() {
                  ForEach(this.shortcutGroups, (g: ShortcutGroup) => {
                    Text(g.title)
                      .fontSize(FONT_XS)
                      .fontColor(COL_FG_DIM)
                      .width('100%')
                      .margin({ top: g.title === '终端' ? 0 : SP_M, bottom: SP_XS })
                    ForEach(g.rows, (r: ShortcutRowData) => {
                      this.ShortcutRowItem(r.keys, r.desc)
                    }, (r: ShortcutRowData): string => g.title + '|' + r.keys)
                  }, (g: ShortcutGroup): string => g.title)
                  }
                .width('100%')
                .alignItems(HorizontalAlign.Start)
                }
              .align(Alignment.Top)
              .layoutWeight(1)
              .width('100%')
              .scrollBar(BarState.Auto)
            } else if (this.uiPrefSel === 8) {
              // 侧栏分类：快速连接 / 运行状态 / 文件系统的显示与隐藏
              Column({ space: SP_XL }) {
                Column() {
                  Text('快速连接')
                    .fontSize(FONT_S)
                    .fontColor(COL_FG)
                  Text('隐藏后点击标签栏最前面的图标可重新打开。')
                    .fontSize(FONT_XS)
                    .fontColor(COL_FG_DIM)
                    .margin({ top: 3 })
                  }
                .width('100%')
                .alignItems(HorizontalAlign.Start)
                Row() {
                  Text('显示快速连接')
                    .fontSize(FONT_XS)
                    .fontColor(T_TEXT_SECONDARY)
                    .layoutWeight(1)
                  Toggle({ type: ToggleType.Switch, isOn: !this.sidebarCollapsed })
                    .selectedColor(COL_ACCENT)
                    .onChange((isOn: boolean): void => {
                      this.sidebarCollapsed = !isOn;
                      this.onSaveTermPrefs();
                    })
                  }
                .width('100%')
                .alignItems(VerticalAlign.Center)

                Column() {
                  Text('运行状态')
                    .fontSize(FONT_S)
                    .fontColor(COL_FG)
                  Text('隐藏后点击设置齿轮右侧的图标可重新打开。')
                    .fontSize(FONT_XS)
                    .fontColor(COL_FG_DIM)
                    .margin({ top: 3 })
                  }
                .width('100%')
                .alignItems(HorizontalAlign.Start)
                Row() {
                  Text('显示运行状态')
                    .fontSize(FONT_XS)
                    .fontColor(T_TEXT_SECONDARY)
                    .layoutWeight(1)
                  Toggle({ type: ToggleType.Switch, isOn: !this.monitorCollapsed })
                    .selectedColor(COL_ACCENT)
                    .onChange((isOn: boolean): void => {
                      this.monitorCollapsed = !isOn;
                      this.onSaveTermPrefs();
                    })
                  }
                .width('100%')
                .alignItems(VerticalAlign.Center)

                Column() {
                  Text('文件系统')
                    .fontSize(FONT_S)
                    .fontColor(COL_FG)
                  Text('隐藏后点击命令行右下角的图标可重新打开。')
                    .fontSize(FONT_XS)
                    .fontColor(COL_FG_DIM)
                    .margin({ top: 3 })
                  }
                .width('100%')
                .alignItems(HorizontalAlign.Start)
                Row() {
                  Text('显示文件系统')
                    .fontSize(FONT_XS)
                    .fontColor(T_TEXT_SECONDARY)
                    .layoutWeight(1)
                  Toggle({ type: ToggleType.Switch, isOn: !this.sftpCollapsed })
                    .selectedColor(COL_ACCENT)
                    .onChange((isOn: boolean): void => {
                      this.sftpCollapsed = !isOn;
                      this.onSaveTermPrefs();
                    })
                  }
                .width('100%')
                .alignItems(VerticalAlign.Center)

                // 采集开关：关掉即停止探测（不是只隐藏渲染），这是「没用的功能还在耗流量」的解药
                Column() {
                  Text('监控采集')
                    .fontSize(FONT_S)
                    .fontColor(COL_FG)
                  Text('关闭后整轮都不再探测。开启时首轮自动探测一次，远端没有对应硬件的服务器不显示该区块。')
                    .fontSize(FONT_XS)
                    .fontColor(COL_FG_DIM)
                    .margin({ top: 3 })
                  }
                .width('100%')
                .alignItems(HorizontalAlign.Start)
                Row() {
                  Column() {
                    Text('加速卡监控')
                      .fontSize(FONT_XS)
                      .fontColor(T_TEXT_SECONDARY)
                    Text('GPU / NPU 利用率、显存与温度。重新打开开关可重新探测。')
                      .fontSize(FONT_XS)
                      .fontColor(COL_FG_DIM)
                      .margin({ top: 2 })
                  }
                  .layoutWeight(1)
                  .alignItems(HorizontalAlign.Start)
                  Toggle({ type: ToggleType.Switch, isOn: this.accelMonitorEnabled })
                    .selectedColor(COL_ACCENT)
                    .onChange((isOn: boolean): void => {
                      this.onSetAccelMonitor(isOn);
                    })
                  }
                .width('100%')
                .alignItems(VerticalAlign.Center)
                Row() {
                  Column() {
                    Text('容器监控')
                      .fontSize(FONT_XS)
                      .fontColor(T_TEXT_SECONDARY)
                    Text('容器运行状态与版本，随监控自动刷新。关闭后不自动刷新，左侧「容器」页仍按需取数照常使用。')
                      .fontSize(FONT_XS)
                      .fontColor(COL_FG_DIM)
                      .margin({ top: 2 })
                  }
                  .layoutWeight(1)
                  .alignItems(HorizontalAlign.Start)
                  Toggle({ type: ToggleType.Switch, isOn: this.containerMonitorEnabled })
                    .selectedColor(COL_ACCENT)
                    .onChange((isOn: boolean): void => {
                      this.onSetContainerMonitor(isOn);
                    })
                  }
                .width('100%')
                .alignItems(VerticalAlign.Center)
                }
              .width('100%')
              .alignItems(HorizontalAlign.Start)
            } else if (this.uiPrefSel === 9) {
              // 录制分类：启停时机、落盘格式、轮转策略与路径模板
              Scroll() {
                Column({ space: SP_L }) {
                  Row() {
                    Column() {
                      Text('连接后自动录制')
                        .fontSize(FONT_S)
                        .fontColor(COL_FG)
                      Text('会话连接成功后立即开始记录，无需手动开启')
                        .fontSize(FONT_XS)
                        .fontColor(COL_FG_DIM)
                        .margin({ top: 3 })
                    }
                    .alignItems(HorizontalAlign.Start)
                    .layoutWeight(1)
                    Toggle({ type: ToggleType.Switch, isOn: this.recAutoStart })
                      .selectedColor(T_ACCENT)
                      .onChange((v: boolean): void => {
                        this.recAutoStart = v;
                        this.onSaveTermPrefs();
                      })
                  }
                  .width('100%')

                  Row() {
                    Column() {
                      Text('原始字节流')
                        .fontSize(FONT_S)
                        .fontColor(COL_FG)
                      Text('保留 ANSI 转义序列，便于事后原样回放；关闭则记录纯文本')
                        .fontSize(FONT_XS)
                        .fontColor(COL_FG_DIM)
                        .margin({ top: 3 })
                    }
                    .alignItems(HorizontalAlign.Start)
                    .layoutWeight(1)
                    Toggle({ type: ToggleType.Switch, isOn: this.recRawMode })
                      .selectedColor(T_ACCENT)
                      .onChange((v: boolean): void => {
                        this.recRawMode = v;
                        this.onSaveTermPrefs();
                      })
                  }
                  .width('100%')

                  Row() {
                    Column() {
                      Text('每行时间戳')
                        .fontSize(FONT_S)
                        .fontColor(COL_FG)
                      Text('文本模式下为每行输出添加时间戳（原始字节流不使用）')
                        .fontSize(FONT_XS)
                        .fontColor(COL_FG_DIM)
                        .margin({ top: 3 })
                    }
                    .alignItems(HorizontalAlign.Start)
                    .layoutWeight(1)
                    Toggle({ type: ToggleType.Switch, isOn: this.recTimestamps })
                      .selectedColor(T_ACCENT)
                      .onChange((v: boolean): void => {
                        this.recTimestamps = v;
                        this.onSaveTermPrefs();
                      })
                  }
                  .width('100%')

                  Row() {
                    Column() {
                      Text('标注输入/输出方向')
                        .fontSize(FONT_S)
                        .fontColor(COL_FG)
                      Text('区分本机输入与远端输出，便于事后检索')
                        .fontSize(FONT_XS)
                        .fontColor(COL_FG_DIM)
                        .margin({ top: 3 })
                    }
                    .alignItems(HorizontalAlign.Start)
                    .layoutWeight(1)
                    Toggle({ type: ToggleType.Switch, isOn: this.recIoLabels })
                      .selectedColor(T_ACCENT)
                      .onChange((v: boolean): void => {
                        this.recIoLabels = v;
                        this.onSaveTermPrefs();
                      })
                  }
                  .width('100%')

                  Row() {
                    Column() {
                      Text('写入会话信息头')
                        .fontSize(FONT_S)
                        .fontColor(COL_FG)
                      Text('文件开头记录协议、主机、用户名等上下文')
                        .fontSize(FONT_XS)
                        .fontColor(COL_FG_DIM)
                        .margin({ top: 3 })
                    }
                    .alignItems(HorizontalAlign.Start)
                    .layoutWeight(1)
                    Toggle({ type: ToggleType.Switch, isOn: this.recSessionMeta })
                      .selectedColor(T_ACCENT)
                      .onChange((v: boolean): void => {
                        this.recSessionMeta = v;
                        this.onSaveTermPrefs();
                      })
                  }
                  .width('100%')

                  // 轮转策略：单文件 / 按天新建 / 超过大小后新建
                  Column({ space: SP_M }) {
                    Column() {
                      Text('文件轮转')
                        .fontSize(FONT_S)
                        .fontColor(COL_FG)
                      Text('长时间录制时自动切分文件，避免单文件过大')
                        .fontSize(FONT_XS)
                        .fontColor(COL_FG_DIM)
                        .margin({ top: 3 })
                    }
                    .alignItems(HorizontalAlign.Start)
                    .width('100%')
                    Row() {
                      this.recSegBtn('单文件', 'session')
                      this.recSegBtn('按天', 'daily')
                      this.recSegBtn('按大小', 'size')
                    }
                    .width('100%')
                    if (this.recRotation === 'size') {
                      Row() {
                        Text('单文件上限')
                          .fontSize(FONT_XS)
                          .fontColor(COL_FG)
                          .layoutWeight(1)
                        TextInput({ text: this.recRotationMb.toString() })
                          .type(InputType.Number)
                          .width(90)
                          .height(32)
                          .fontSize(FONT_XS)
                          .backgroundColor(T_BG_PANEL_ALT)
                          .attributeModifier(INPUT_EDGE)
                          .borderRadius(RAD_XS)
                          .onChange((v: string): void => {
                            const n = parseInt(v, 10);
                            if (!isNaN(n) && n > 0) {
                              this.recRotationMb = n;
                              this.onSaveTermPrefs();
                            }
                          })
                        Text('MB')
                          .fontSize(FONT_XS)
                          .fontColor(COL_FG_DIM)
                          .margin({ left: SP_S })
                      }
                      .width('100%')
                    }
                  }
                  .width('100%')

                  // 路径模板：留空则用内核内置模板
                  Column({ space: SP_S }) {
                    Column() {
                      Text('路径模板')
                        .fontSize(FONT_S)
                        .fontColor(COL_FG)
                      Text('留空使用内核默认模板；可用占位符 {group} {session} {yyyy} {MM} {dd} {HH} {mm} {ss} {SSS} {session_short_id}')
                        .fontSize(FONT_XS)
                        .fontColor(COL_FG_DIM)
                        .margin({ top: 3 })
                    }
                    .alignItems(HorizontalAlign.Start)
                    .width('100%')
                    TextInput({ text: this.recPathTemplate, placeholder: '留空使用默认模板' })
                      .width('100%')
                      .height(34)
                      .fontSize(FONT_XS)
                      .backgroundColor(T_BG_PANEL_ALT)
                      .attributeModifier(INPUT_EDGE)
                      .borderRadius(RAD_XS)
                      .onChange((v: string): void => {
                        this.recPathTemplate = v;
                        this.onSaveTermPrefs();
                      })
                  }
                  .width('100%')

                  Row() {
                    Text('管理录制文件（预览 / 重命名 / 删除 / 导出）')
                      .fontSize(FONT_XS)
                      .fontColor(COL_FG)
                      .layoutWeight(1)
                    Text('打开')
                      .fontSize(FONT_XS)
                      .fontColor(T_ACCENT)
                      .onClick((): void => {
                        this.onOpenRecManager();
                      })
                  }
                  .width('100%')
                  .padding({ top: SP_XS })
                }
                .width('100%')
                .alignItems(HorizontalAlign.Start)
              }
              .layoutWeight(1)
              .width('100%')
              .scrollBar(BarState.Auto)
            } else if (this.uiPrefSel === 10) {
              // 会话同步：主密码 / 远端通道 / 上传拉取 / 冲突 / 历史
              CloudSyncPanel({
                providePayload: this.provideSyncPayload,
                onApplySessions: this.onApplySyncedSessions,
                onUnlocked: this.onSyncUnlocked,
              })
            } else if (this.uiPrefSel === 11) {
              // 隔空传送：紧跟在「会话同步」之下（两者都是「把配置搬到别处」），
              // 「一抓一放」把工作配置送到另一台设备（只新增，不覆盖）
              MigrationPanel({
                canGesture: this.migrationCanGesture,
                packReady: this.migrationPackReady,
                packInfo: this.migrationPackInfo,
                sendActive: this.migrationSendActive,
                recvActive: this.migrationRecvActive,
                busy: this.migrationBusy,
                status: this.migrationStatus,
                report: this.migrationReport,
                hasLastReceived: this.migrationHasLastReceived,
                grabGlobal: this.migrationGrabGlobal,
                onToggleGrab: (on: boolean): void => {
                  this.onToggleMigrationGrab(on);
                },
                onToggleSend: (): void => {
                  this.onToggleMigrationSend();
                },
                onToggleRecv: (): void => {
                  this.onToggleMigrationRecv();
                },
                onImportFile: (): void => {
                  this.onImportMigrationFile();
                },
                onImportLastReceived: (): void => {
                  this.onImportLastMigrationFile();
                },
                onArm: (): void => {
                  this.onArmMigration();
                },
                onDisarm: (): void => {
                  this.onDisarmMigration();
                },
              })
            } else if (this.uiPrefSel === 12) {
              // AI 助手：服务商 / 模型 / 密钥 / 终端动作 / 参数 / 历史
              AiPanel()
            } else if (this.uiPrefSel === 13) {
              // 下载分类：内容与文件模块传输记录一致
              Column() {
                this.transferBody()
                }
              .layoutWeight(1)
              .width('100%')
            } else if (this.uiPrefSel === 14) {
              // 关于分类：内容与关于弹窗一致
              Scroll() {
                Column() {
                  AboutContent()
                  }
                .width('100%')
                .alignItems(HorizontalAlign.Start)
                }
              .align(Alignment.Top)
              .layoutWeight(1)
              .width('100%')
              .scrollBar(BarState.Auto)
            } else {
              Text(this.uiPrefItems[this.uiPrefSel].label)
                .fontSize(FONT_S + 2)
                .fontColor(COL_FG)
              Text('该分类的设置项开发中，敬请期待')
                .fontSize(FONT_XS)
                .fontColor(COL_FG_DIM)
                .margin({ top: SP_S })
              }
            }
          .layoutWeight(1)
          .height('100%')
          .padding(SP_XL)
          .alignItems(HorizontalAlign.Start)
          // 分类切换过渡：起点由 switchPref 设置，animateTo 再把它推到 1 / 0。
          // translate 是渲染层位移，不触发重排，内部 Scroll 不会因此抖动。
          .opacity(this.prefFade)
          .translate({ y: this.prefShift })
          }
        .layoutWeight(1)
        .width('100%')
  }

  // ── 快捷键弹窗（键位 chip + 说明 + 分组）──
  // 仅列出鸿蒙版实际实现的快捷键（Index.onKey / encodeKey）
  private shortcutGroups: ShortcutGroup[] = [
    {
      title: '终端',
      rows: [
        { keys: 'Ctrl+F', desc: '查找终端内容' },
        { keys: 'Ctrl+V / Shift+Insert', desc: '粘贴到终端' },
        { keys: 'Ctrl+C', desc: '中断当前命令' },
        { keys: 'Shift+PageUp / PageDown', desc: '上 / 下翻页回看' },
        { keys: 'Shift+↑ / ↓', desc: '滚动回看' },
        { keys: '拖动选择', desc: '选中后复制' },
        { keys: '滚轮 / 拖动', desc: '滚动历史' },
      ],
    },
    {
      title: 'Shell 控制字符（Ctrl+字母直接发往远端）',
      rows: [
        { keys: 'Ctrl+A', desc: '移到行首' },
        { keys: 'Ctrl+E', desc: '移到行尾' },
        { keys: 'Ctrl+K', desc: '删除到行尾' },
        { keys: 'Ctrl+U', desc: '删除到行首' },
        { keys: 'Ctrl+W', desc: '删除前一个词' },
        { keys: 'Ctrl+L', desc: '清屏' },
        { keys: 'Ctrl+R', desc: '搜索历史命令' },
      ],
    },
    {
      title: '其他',
      rows: [
        { keys: 'Esc', desc: '关闭搜索栏' },
      ],
    },
  ];

  @Builder
  ShortcutRowItem(keys: string, desc: string) {
    Row() {
      Row() {
        Text(keys)
          .fontSize(FONT_XS)
          .fontColor(COL_FG)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .constraintSize({ minWidth: 96, maxWidth: 190 })
      .padding({ left: SP_S, right: SP_S })
      .height(22)
      .borderRadius(RAD_XS)
      .backgroundColor(T_BG_ROOT)
      .border({ width: 1, color: T_BORDER_STRONG })
      .alignItems(VerticalAlign.Center)
      .justifyContent(FlexAlign.Center)
      Text(desc)
        .fontSize(FONT_XS)
        .fontColor(T_TEXT_SECONDARY)
        .layoutWeight(1)
        .margin({ left: SP_M })
        .maxLines(2)
    }
    .width('100%')
    .height(30)
    .alignItems(VerticalAlign.Center)
  }
}
