// 欢迎页
// 结构：标题区 + 快速连接卡片（新建按钮 + 搜索 + 分组会话列表）
// 交互：单击会话行连接；长按弹出上下文菜单（编辑/复制/删除/移动到分组）；
//       分组头单击折叠/展开、长按分组菜单（重命名/删除空分组/新建分组）；
//       垂直拖拽在分组内排序（行交换，松手持久化）；搜索过滤时禁用拖拽
import { hilog } from '@kit.PerformanceAnalysisKit';
import { Session, envLabel, envColor } from '../model/Session';
import { WelcomeRow } from '../model/Types';
import { T_BG_ROOT, T_BG_PANEL, T_BG_ELEVATED, T_BG_HOVER, T_BORDER_SUBTLE, T_BORDER_STRONG,
  T_TEXT_PRIMARY, T_TEXT_SECONDARY, T_TEXT_MUTED, T_ACCENT, T_DELETE_RED, T_SUCCESS, T_DANGER,
  FONT_XS, FONT_S, FONT_M, RAD_XS, RAD_S, BTN_TYPE, withAlpha, SP_XS, SP_XL, SP_M, SP_S } from '../model/Theme';
import { hitRegion } from './Pressable';

const ROW_H: number = 36;
const LOG_DOMAIN: number = 0x0000;

@Component
export struct WelcomeView {
  @Link sessions: Session[];
  @Link extraGroups: string[];
  @Link collapsedGroups: string[];
  // 回调（由 Index 实现）
  onNewSession: () => void = () => {};
  onImportSessions: () => void = () => {};
  onExportSessions: () => void = () => {};
  onConnectSession: (s: Session) => void = (_s: Session) => {};
  onEditSession: (s: Session) => void = (_s: Session) => {};
  onDuplicateSession: (s: Session) => void = (_s: Session) => {};
  onRemoveSession: (s: Session) => void = (_s: Session) => {};
  onMoveSession: (s: Session, group: string) => void = (_s: Session, _g: string) => {};
  onReorder: (id: string, dir: number) => boolean = (_id: string, _dir: number): boolean => false;
  onReorderEnd: () => void = () => {};
  onToggleGroup: (g: string) => void = (_g: string) => {};
  onNewGroup: () => void = () => {};
  onEditGroup: (g: string) => void = (_g: string) => {};
  onDeleteGroup: (g: string) => void = (_g: string) => {};
  // 侧栏模式（对应桌面版 welcome-as-sidebar）：隐藏大标题、双行紧凑条目、
  // 头部折叠按钮；Index 将本组件常驻在主界面左侧
  @Prop compact: boolean = false;
  onCollapse: () => void = () => {};

  // 长按上下文菜单目标
  @State ctxSession: Session | null = null;
  @State ctxGroup: string = '';
  // 菜单打开时刻：防右键 press 打开后同一次操作的合成点击立即关闭
  private menuOpenedAt: number = 0;
  // 壁纸蒙层色（Index 按壁纸/遮罩写入 AppStorage）
  @StorageProp('wallpaperTint') wallpaperTint: string = T_BG_ROOT;
  // 弹窗面板底色基准（由 Index syncWallpaperTint 下发壁纸派生色）与
  // 「弹窗透明度」设置；两者在此现场合成，不再依赖 Index 预合成的 dialogPanelBlur
  @StorageProp('dialogPanel') dialogPanel: string = T_BG_PANEL;
  @StorageProp('dialogOpacity') dialogOpacity: number = 30;
  // 菜单弹出位置（组件坐标，跟随鼠标；长按打开时保持居中）
  @StorageProp('topAvoidVp') topAvoidVp: number = 0;
  @State ctxMenuX: number = 8;
  @State ctxMenuY: number = 120;
  @State sidebarW: number = 0;
  @State sidebarH: number = 0;
  // 拖拽排序状态（行交换：卡片不跟随指针，与桌面一致）
  private dragId: string = '';
  private lastHop: number = 0;
  // 分组头按压高亮的组名（'' = 无高亮）。不用 stateStyles.pressed：
  // 单击分组头会同步折叠/展开，ForEach 数据源随之变更，框架在重排过程中
  // 不会复位 pressed，分组头会永久残留一块 T_BG_HOVER 黑底且无法恢复。
  @State pressGroup: string = '';

  // ── 列表行计算（对齐桌面版 build_session_rows）─────────────────────────
  // 未分组会话归入 "default" 组并置顶；命名分组（含空文件夹）按字母序排列；
  // 空文件夹仅显示占位头
  buildRows(): WelcomeRow[] {
    const rows: WelcomeRow[] = [];

    // default 组：未分组会话（group === ''）
    const ungrouped = this.sessions.filter((s: Session): boolean => s.group === '');

    // 命名分组：有会话的分组 ∪ 空文件夹，字母序去重
    const named: string[] = [];
    for (const s of this.sessions) {
      if (s.group !== '' && !named.includes(s.group)) {
        named.push(s.group);
      }
    }
    for (const g of this.extraGroups) {
      if (g !== '' && !named.includes(g)) {
        named.push(g);
      }
    }
    named.sort((a: string, b: string): number =>
      a.toLowerCase() < b.toLowerCase() ? -1 : 1);

    if (ungrouped.length > 0) {
      rows.push(this.headerRow('default', false));
      if (!this.collapsedGroups.includes('default')) {
        for (const s of ungrouped) {
          rows.push(this.sessionRow(s));
        }
      }
    }
    for (const g of named) {
      const members = this.sessions.filter((s: Session): boolean => s.group === g);
      rows.push(this.headerRow(g, members.length === 0));
      if (!this.collapsedGroups.includes(g)) {
        for (const s of members) {
          rows.push(this.sessionRow(s));
        }
      }
    }
    return rows;
  }

  private headerRow(group: string, emptyFolder: boolean): WelcomeRow {
    const r = new WelcomeRow();
    r.isHeader = true;
    r.group = group;
    r.emptyFolder = emptyFolder;
    return r;
  }

  private sessionRow(s: Session): WelcomeRow {
    const r = new WelcomeRow();
    r.isHeader = false;
    r.group = s.group;
    r.session = s;
    return r;
  }

  // 协议缩写徽标文字
  private protoLabel(proto: string): string {
    if (proto === 'redis') {
      return 'RDS';
    }
    if (proto === 'telnet') {
      return 'TEL';
    }
    if (proto === 'serial') {
      return 'SER';
    }
    if (proto === 'rdp') {
      return 'RDP';
    }
    if (proto === 'vnc') {
      return 'VNC';
    }
    return 'SSH';
  }

  // 协议徽标配色
  private protoColor(proto: string): string {
    if (proto === 'redis') {
      return '#dc382d';   // Redis 官方红
    }
    if (proto === 'telnet') {
      return '#34c759';
    }
    if (proto === 'serial') {
      return '#ff9f0a';
    }
    if (proto === 'rdp') {
      return '#ff375f';
    }
    if (proto === 'vnc') {
      return '#bf5af2';
    }
    return '#0a84ff';
  }

  // "移动到"目标列表：default（未分组，group=''）置顶 + 命名分组，排除当前分组
  // （对应桌面版："default" maps to the empty (ungrouped) group）
  moveTargets(exclude: string): string[] {
    const targets: string[] = [];
    if (exclude !== '') {
      targets.push('');
    }
    for (const s of this.sessions) {
      if (s.group !== '' && !targets.includes(s.group)) {
        targets.push(s.group);
      }
    }
    for (const g of this.extraGroups) {
      if (g !== '' && !targets.includes(g)) {
        targets.push(g);
      }
    }
    return targets.filter((g: string): boolean => g !== exclude);
  }

  groupLabel(g: string): string {
    return (g === '' || g === 'default') ? '默认' : g;
  }

  rowKey(r: WelcomeRow): string {
    if (r.isHeader) {
      return '#hdr#' + r.group;
    }
    if (r.session === null) {
      return '';
    }
    const s = r.session;
    // 键必须**含所有会影响这一行外观的字段**。ForEach 靠键判断「行组件能否复用」：
    // 键不变就不重跑 item builder，行里读到的仍是编辑前的旧对象 —— 表现就是
    // 「改了名字点保存，列表要折叠一下或重启应用才显示新名字」。
    // 原先键里只有 id#online（为红绿点加的），改名 / 改地址 / 改用户名都不在键里，所以全都不刷新。
    // 现在把行上真正渲染的那几项都并进来：online（红绿点）、proto（协议徽标）、
    // name、host:port、user、envTag（环境色条）。代价只是这些字段变化时该行重建一次。
    return s.id + '#' + s.online + '#' + s.proto + '#' + s.name + '#' + s.host + '#' + s.port
      + '#' + s.user + '#' + s.envTag;
  }

  // ── 上下文菜单项 ────────────────────────────────────────────────────────
  @Builder
  MenuItemRow(label: string, glyph: Resource, color: string, action: () => void) {
    Row() {
      SymbolGlyph(glyph)
        .fontSize(FONT_XS)
        .fontColor([color === T_DELETE_RED ? T_DELETE_RED : T_TEXT_SECONDARY])
        .width(22)
      Text(label)
        .fontSize(FONT_S)
        .fontColor(color)
        .layoutWeight(1)
    }
    .width('100%')
    .height(36)
    .padding({ left: SP_M, right: SP_M })
    .borderRadius(RAD_XS)
    // 菜单项按压态：整行底色高亮。这里用 stateStyles 而非 clickEffect ——
    // 36vp 高、整行宽的元素做整体缩放会明显抖动，高亮才符合系统的列表/菜单语义。
    .stateStyles({
      pressed: {
        .backgroundColor(T_BG_HOVER)
      }
    })
    .onClick(() => {
      action();
      this.closeCtx();
    })
  }

  @Builder
  ctxMenuOverlay() {
    // Stack 层叠布局：此前用 Column，遮罩占满 100% 高度后菜单卡片被排挤到可视区外
    Stack({ alignContent: Alignment.Center }) {
      // 遮罩：点击关闭（防误关：打开菜单的同一次合成点击不立即关闭）
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor('#00000080')
        .onClick(() => {
          hilog.info(LOG_DOMAIN, 'quickcore', 'welcome ctx overlay clicked');
          if (Date.now() - this.menuOpenedAt < 350) {
            return;
          }
          this.closeCtx();
        })
      Column() {
        if (this.ctxSession !== null) {
          this.MenuItemRow('编辑', $r('sys.symbol.square_and_pencil'), T_TEXT_PRIMARY, (): void => {
            this.onEditSession(this.ctxSession as Session);
          })
          this.MenuItemRow('复制副本', $r('sys.symbol.plus_square_on_square'), T_TEXT_PRIMARY, (): void => {
            this.onDuplicateSession(this.ctxSession as Session);
          })
          this.MenuItemRow('删除', $r('sys.symbol.trash'), T_DELETE_RED, (): void => {
            this.onRemoveSession(this.ctxSession as Session);
          })
          Divider().color(T_BORDER_SUBTLE).margin({ top: 2, bottom: 2 })
          // "移动到" + 分组列表
          Row() {
            SymbolGlyph($r('sys.symbol.folder'))
              .fontSize(FONT_XS)
              .fontColor([T_TEXT_SECONDARY])
              .width(22)
            Text('移动到')
              .fontSize(FONT_XS)
              .fontColor(T_TEXT_MUTED)
              .layoutWeight(1)
          }
          .width('100%')
          .height(24)
          .padding({ left: SP_M })
          Scroll() {
            Column() {
              ForEach(this.moveTargets(this.ctxSession ? this.ctxSession.group : ''),
                (g: string) => {
                  Row() {
                    SymbolGlyph($r('sys.symbol.folder'))
                      .fontSize(FONT_XS)
                      .fontColor([T_TEXT_SECONDARY])
                      .width(22)
                    Text(this.groupLabel(g))
                      .fontSize(FONT_S)
                      .fontColor(T_TEXT_PRIMARY)
                      .layoutWeight(1)
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                  }
                  .width('100%')
                  .height(36)
                  .padding({ left: SP_M, right: SP_M })
                  .borderRadius(RAD_XS)
                  .onClick(() => {
                    if (this.ctxSession) {
                      this.onMoveSession(this.ctxSession, g);
                    }
                    this.closeCtx();
                  })
                }, (g: string): string => 'mv#' + g)
            }
          }
          .constraintSize({ maxHeight: 160 })
          .width('100%')
        } else if (this.ctxGroup !== '') {
          this.MenuItemRow('重命名分组', $r('sys.symbol.square_and_pencil'), T_TEXT_PRIMARY, (): void => {
            this.onEditGroup(this.ctxGroup);
          })
          if (this.isGroupEmpty(this.ctxGroup)) {
            this.MenuItemRow('删除分组', $r('sys.symbol.trash'), T_DELETE_RED, (): void => {
              this.onDeleteGroup(this.ctxGroup);
            })
          }
          Divider().color(T_BORDER_SUBTLE).margin({ top: 2, bottom: 2 })
          this.MenuItemRow('新建分组', $r('sys.symbol.folder_badge_plus'), T_TEXT_PRIMARY, (): void => {
            this.onNewGroup();
          })
        }
      }
      .width(220)
      .padding(SP_S)
      .backgroundColor(withAlpha(this.dialogPanel, this.dialogOpacity))
      .backdropBlur(24)
      .borderRadius(RAD_XS)
      .border({ width: 1, color: T_BORDER_STRONG })
      // 跟随鼠标位置弹出（右键）；长按打开时为居中位置
      .position({ x: this.ctxMenuX, y: this.ctxMenuY })
    }
    .width('100%')
    .height('100%')
  }

  isGroupEmpty(g: string): boolean {
    return this.sessions.filter((s: Session): boolean => s.group === g).length === 0;
  }

  // 计算菜单卡片位置：右键时贴鼠标（右下偏移），长按等无坐标入口保持居中
  placeMenu(winX: number, winY: number): void {
    if (winX < 0 || winY < 0 || this.sidebarW <= 0) {
      this.ctxMenuX = this.sidebarW > 0 ? (this.sidebarW - 220) / 2 : 8;
      this.ctxMenuY = this.sidebarH > 260 ? (this.sidebarH - 260) / 2 : 120;
      return;
    }
    // 组件起点 = 窗口(0, topAvoidVp)，窗口坐标需换算为组件坐标
    let tx = winX + 6;
    let ty = winY - this.topAvoidVp + 6;
    tx = Math.max(2, Math.min(tx, this.sidebarW - 222));
    ty = Math.max(2, Math.min(ty, this.sidebarH - 250));
    this.ctxMenuX = tx;
    this.ctxMenuY = ty;
  }

  closeCtx(): void {
    this.ctxSession = null;
    this.ctxGroup = '';
  }

  // ── UI ─────────────────────────────────────────────────────────────────
  // 导入/导出连接：新建会话按钮下方的并排次级按钮（两种布局模式共用）
  @Builder
  importExportButtons(topMargin: number) {
    Row({ space: SP_S }) {
      Button() {
        Row({ space: SP_XS }) {
          SymbolGlyph($r('sys.symbol.square_and_arrow_down'))
            .fontSize(13)
            .fontColor([T_TEXT_SECONDARY])
          Text('导入连接')
            .fontSize(FONT_XS)
            .fontColor(T_TEXT_SECONDARY)
        }
        .alignItems(VerticalAlign.Center)
      }
      .type(BTN_TYPE)
      .layoutWeight(1)
      .height(30)
      .backgroundColor(T_BG_ELEVATED)
      .borderRadius(RAD_XS)
      .border({ width: 1, color: T_BORDER_STRONG })
      .onClick((): void => {
        this.onImportSessions();
      })
      Button() {
        Row({ space: SP_XS }) {
          SymbolGlyph($r('sys.symbol.upload'))
            .fontSize(13)
            .fontColor([T_TEXT_SECONDARY])
          Text('导出连接')
            .fontSize(FONT_XS)
            .fontColor(T_TEXT_SECONDARY)
        }
        .alignItems(VerticalAlign.Center)
      }
      .type(BTN_TYPE)
      .layoutWeight(1)
      .height(30)
      .backgroundColor(T_BG_ELEVATED)
      .borderRadius(RAD_XS)
      .border({ width: 1, color: T_BORDER_STRONG })
      .onClick((): void => {
        this.onExportSessions();
      })
    }
    .width('100%')
    .margin({ top: topMargin })
  }

  build() {
    Stack() {
      Column() {
        // 大标题区（仅独立欢迎页；侧栏模式隐藏，对应桌面版 !compact）
        if (!this.compact) {
          Column() {
            Text('QuickTerm')
              .fontSize(28)
              .fontWeight(FontWeight.Bold)
              .fontColor(T_TEXT_PRIMARY)
            Text('轻量级 Rust 内核 · HarmonyOS 原生终端')
              .fontSize(FONT_S)
              .fontColor(T_TEXT_SECONDARY)
              .margin({ top: SP_XS })
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
          .padding({ left: SP_XL, right: SP_XL, top: SP_XL })
        }

        // 快速连接卡片
        Column() {
          Row() {
            if (this.compact) {
              Text('快速连接')
                .fontSize(FONT_M)
                .fontWeight(FontWeight.Medium)
                .fontColor(T_TEXT_PRIMARY)
                .layoutWeight(1)
              // 折叠按钮（向左隐藏，隐藏后恢复入口在标签栏首位）
              SymbolGlyph($r('sys.symbol.arrow_left_to_line'))
                .fontSize(20)
                .fontColor([T_TEXT_SECONDARY])
                .width(24)
                .height(24)
                .borderRadius(RAD_XS)
                .responseRegion(hitRegion(24, 4, 4))
                .clickEffect({ level: ClickEffectLevel.LIGHT })
                .onClick((): void => {
                  this.onCollapse();
                })
            } else {
              Text('快速连接')
                .fontSize(FONT_M)
                .fontWeight(FontWeight.Medium)
                .fontColor(T_TEXT_PRIMARY)
                .layoutWeight(1)
              Button('+ 新建会话')
                .type(BTN_TYPE)
                .height(32)
                .fontSize(FONT_S)
                .backgroundColor(T_ACCENT)
                .fontColor(Color.White)
                .onClick((): void => {
                  this.onNewSession();
                })
            }
          }
          .width('100%')

          // 独立欢迎页：新建按钮在标题行右侧，导入/导出并排占一行
          if (!this.compact) {
            this.importExportButtons(12)
          }

          // 侧栏模式：新建按钮独立占满一行（对应桌面版 compact PrimaryButton）
          if (this.compact) {
            Button('+ 新建会话')
              .type(BTN_TYPE)
              .width('100%')
              .height(32)
              .fontSize(FONT_S)
              .backgroundColor(T_ACCENT)
              .fontColor(Color.White)
              .margin({ top: SP_M })
              .onClick((): void => {
                this.onNewSession();
              })
            this.importExportButtons(8)
          }

          // 空状态
          if (this.sessions.length === 0 && this.extraGroups.length === 0) {
            Column() {
              Text('暂无会话')
                .fontSize(FONT_S)
                .fontColor(T_TEXT_SECONDARY)
                .textAlign(TextAlign.Center)
                .width('100%')
              Text('使用上方「+ 新建会话」添加第一台服务器')
                .fontSize(FONT_XS)
                .fontColor(T_TEXT_MUTED)
                .textAlign(TextAlign.Center)
                .width('100%')
                .margin({ top: SP_S })
            }
            .layoutWeight(1)
            .width('100%')
            .justifyContent(FlexAlign.Center)
            .backgroundColor(T_BG_ROOT)
            .borderRadius(RAD_XS)
            .border({ width: 1, color: T_BORDER_SUBTLE })
            .margin({ top: SP_M })
          } else {
            // 会话列表
            Scroll() {
              Column() {
                ForEach(this.buildRows(), (row: WelcomeRow) => {
                  if (row.isHeader) {
                    this.groupHeader(row)
                  } else {
                    this.sessionLine(row)
                  }
                }, (row: WelcomeRow): string => this.rowKey(row))
                // HDC Shell 固定条目：本机 shell，不可删除
              }
              .width('100%')
              .alignItems(HorizontalAlign.Start)
              .padding({ top: 2, bottom: SP_S })
            }
            .layoutWeight(1)
            .width('100%')
            .align(Alignment.Top) // Scroll 默认居中对齐：会话少时上方会留大片空白
            .margin({ top: 2 })
            .scrollBar(BarState.Auto)
            .edgeEffect(EdgeEffect.Spring)
          }
        }
        .layoutWeight(1)
        .width('100%')
        .padding(this.compact ? 12 : 16)
        .backgroundColor(Color.Transparent) // 快速连接卡片：壁纸模式下透出蒙层
        .borderRadius(RAD_S)
        .border({ width: 1, color: T_BORDER_SUBTLE })
        .margin(this.compact
          ? { left: 2, right: 2, top: 2, bottom: 2 }
          : { left: 24, right: 24, top: 20, bottom: 24 })
      }
      .width('100%')
      .height('100%')
      .backgroundColor(this.wallpaperTint) // 半透明面板底：壁纸透出且文字可读
      .onAreaChange((_o: Area, n: Area): void => {
        // 记录侧栏尺寸：菜单弹出位置钳制用
        this.sidebarW = n.width as number;
        this.sidebarH = n.height as number;
      })

        if (this.ctxSession !== null || this.ctxGroup !== '') {
          this.ctxMenuOverlay()
        }
      }
      .width('100%')
      .height('100%')
      }

  // ── 分组头（chevron + 文件夹 + 名称；单击折叠；长按菜单）─────────────────
  @Builder
  groupHeader(row: WelcomeRow) {
    Row() {
      SymbolGlyph(this.collapsedGroups.includes(row.group) && !row.emptyFolder
        ? $r('sys.symbol.chevron_right') : $r('sys.symbol.chevron_down'))
        .fontSize(FONT_XS)
        .fontColor([T_TEXT_MUTED])
        .width(16)
      SymbolGlyph($r('sys.symbol.folder'))
        .fontSize(FONT_XS)
        .fontColor(['#e2c08d'])
      Text(this.groupLabel(row.group))
        .fontSize(FONT_XS)
        .fontWeight(FontWeight.Bold)
        .fontColor(T_TEXT_MUTED)
        .layoutWeight(1)
        .margin({ left: SP_XS })
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    .width('100%')
    .height(26)
    .padding({ left: SP_XS, right: SP_XS, top: SP_S })
    // 按压高亮显式管理（见 pressGroup 注释）：单击即折叠/展开，会同步改动
    // ForEach 的数据源，框架在重排过程中不会复位 stateStyles.pressed
    .backgroundColor(this.pressGroup === row.group ? T_BG_HOVER : Color.Transparent)
    .onTouch((e: TouchEvent): void => {
      if (e.type === TouchType.Down) {
        this.pressGroup = row.group;
      } else if (e.type === TouchType.Up || e.type === TouchType.Cancel) {
        this.pressGroup = '';
      }
    })
    .onClick((): void => {
      // 列表随即重排：先清高亮，避免行复用后残留
      this.pressGroup = '';
      this.onToggleGroup(row.group);
    })
    // 鼠标右键弹分组菜单（重命名/删除空分组/新建分组）
    .onMouse((event: MouseEvent): void => {
      const isRight = event.button === MouseButton.Right || event.button === 2;
      if (isRight && event.action === MouseAction.Press) {
        this.pressGroup = '';
        this.placeMenu(event.windowX, event.windowY);
        this.menuOpenedAt = Date.now();
        this.ctxSession = null;
        this.ctxGroup = row.group;
      }
    })
    .gesture(LongPressGesture()
      .onAction((): void => {
        this.pressGroup = '';
        this.placeMenu(-1, -1);
        this.menuOpenedAt = Date.now();
        this.ctxSession = null;
        this.ctxGroup = row.group;
      }))
  }

  // ── 会话行（图标 + 名称 + host:port + 用户；单击连接；长按菜单；拖拽排序）──
  @Builder
  sessionLine(row: WelcomeRow) {
    Row() {
      // 协议标识徽标（SSH/TEL/SER/RDP/VNC）+ 在线状态点（绿=在线 红=离线 灰=探测中/未知）
      Stack() {
        Text(this.protoLabel(row.session ? row.session.proto : 'ssh'))
          .fontSize(9)
          .fontWeight(FontWeight.Bold)
          .fontColor(Color.White)
          .textAlign(TextAlign.Center)
          .width(34)
          .height(18)
          .backgroundColor(this.protoColor(row.session ? row.session.proto : 'ssh'))
          .borderRadius(4)
        if (row.session && row.session.online >= 0) {
          Circle({ width: 8, height: 8 })
            .fill(row.session.online === 1 ? T_SUCCESS : T_DANGER)
            .position({ x: 28, y: -4 })
        }
      }
      .width(34)
      .height(20)

      if (this.compact) {
        // 侧栏模式：双行（名称 / user@host:port），对应桌面版 SessionRow compact
        Column() {
          Row() {
            Text(row.session ? row.session.displayName() : '')
              .fontSize(FONT_XS)
              .fontColor(T_TEXT_PRIMARY)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .layoutWeight(1)
            // 环境标记：选主机时就看得见「这台是生产」，不用连上才发现
            if (row.session && row.session.envTag !== '') {
              Text(envLabel(row.session.envTag))
                .fontSize(9)
                .fontColor('#000000')
                .backgroundColor(envColor(row.session.envTag))
                .borderRadius(3)
                .padding({ left: 3, right: 3, top: 1, bottom: 1 })
                .margin({ left: SP_XS })
            }
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)
          Text(row.session
            ? (row.session.user !== '' ? row.session.user + '@' : '') + row.session.displayHost()
            : '')
            .fontSize(FONT_XS)
            .fontColor(T_TEXT_MUTED)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
        .margin({ left: SP_S })
      } else {
        Text(row.session ? row.session.displayName() : '')
          .fontSize(FONT_S)
          .fontColor(T_TEXT_PRIMARY)
          .layoutWeight(3)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .margin({ left: SP_M })

        Text(row.session ? row.session.displayHost() : '')
          .fontSize(FONT_XS)
          .fontColor(T_TEXT_SECONDARY)
          .layoutWeight(3)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })

        Text(row.session ? row.session.user : '')
          .fontSize(FONT_XS)
          .fontColor(T_TEXT_SECONDARY)
          .layoutWeight(2)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
    }
    .width('100%')
    .height(this.compact ? 44 : ROW_H)
    .padding({ left: SP_M, right: SP_M })
    .margin({ top: 2 })
    .borderRadius(RAD_XS)
    .backgroundColor(this.dragId !== '' && row.session && this.dragId === row.session.id
      ? T_BG_ELEVATED : Color.Transparent)
    // 会话行是全应用点击最频繁的元素。用底色高亮而非缩放：该行高度 44vp、宽度整栏，
    // 整体缩放会带动文案一起抖动；高亮也与拖拽态（同样高亮）语义一致。
    .stateStyles({
      pressed: {
        .backgroundColor(T_BG_HOVER)
      }
    })
    .onClick((): void => {
      if (row.session) {
        this.onConnectSession(row.session);
      }
    })
    // 鼠标右键弹上下文菜单（编辑/复制副本/删除/移动到；触屏长按同款）
    // 注意：运行时 button 编码与 SDK 声明不一致（实测星闪鼠标右键=2、触摸板双指=1，
    // SDK 声明 RIGHT=1），因此兼容 1/2 两种编码，并只在 Press 时触发
    .onMouse((event: MouseEvent): void => {
      hilog.info(LOG_DOMAIN, 'quickcore', 'session mouse btn=%{public}d action=%{public}d',
        event.button, event.action);
      const isRight = event.button === MouseButton.Right || event.button === 2;
      if (isRight && event.action === MouseAction.Press && row.session) {
        this.placeMenu(event.windowX, event.windowY);
        this.menuOpenedAt = Date.now();
        this.ctxGroup = '';
        this.ctxSession = row.session;
        hilog.info(LOG_DOMAIN, 'quickcore', 'welcome ctx open (session)');
      }
    })
    .gesture(LongPressGesture()
      .onAction((): void => {
        if (row.session) {
          this.placeMenu(-1, -1);
          this.menuOpenedAt = Date.now();
          this.ctxGroup = '';
          this.ctxSession = row.session;
        }
      }))
    .gesture(PanGesture({ direction: PanDirection.Vertical, fingers: 1, distance: 5 })
      .onActionStart((_e: GestureEvent): void => {
        if (row.session) {
          this.dragId = row.session.id;
          this.lastHop = 0;
        }
      })
      .onActionUpdate((e: GestureEvent): void => {
        if (this.dragId === '' || !row.session) {
          return;
        }
        const dy = e.offsetY - this.lastHop;
        if (dy > (ROW_H + 2) / 2) {
          if (this.onReorder(this.dragId, 1)) {
            this.lastHop += ROW_H + 2;
          }
        } else if (-dy > (ROW_H + 2) / 2) {
          if (this.onReorder(this.dragId, -1)) {
            this.lastHop -= ROW_H + 2;
          }
        }
      })
      .onActionEnd((_e: GestureEvent): void => {
        if (this.dragId !== '') {
          this.dragId = '';
          this.onReorderEnd();
        }
      }))
  }
}
