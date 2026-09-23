/**
 * SFTP 文件面板：上传/下载进度条 + 文件列表（Files）/ 收藏夹 / 隧道 三页。
 * 由 pages/Index.ets 的 @Builder filePanel 抽出（MVVM 整改 P4）。
 *
 * 本组件是纯展示 + 事件上抛：所有会改动共享状态的动作（进入目录、右键、选择、
 * 取消传输、隧道启停等）都通过回调交给页面处理，组件自身只留下少量**纯视觉**状态：
 * 行悬停 hoveredName、正在拖拽的行 dragName、条目右键开菜单的时刻 rowMenuAt。
 * 悬停原先在页面上是 @State，鼠标每划过一行都会写一次，从而触发整页 build() 的 diff
 * （页面有 220 个状态、20+ 弹窗分支）；下沉到本组件后悬停只重绘本组件。
 *
 * 悬停态在「切换标签 / 目录变化」时必须复位，用 @Watch 监听两个入参实现，
 * 与页面原先在 loadActive / switchTab 里手动清空等价。
 */

import { TunnelInfo } from '../model/TermTab';
import { SftpEntry } from '../model/Types';
import { FormatUtil } from '../model/FormatUtil';
import { SftpEntryDataSource, SFTP_LIST_CACHED, entryIconColorOf } from '../model/remote/SftpFileTypes';
import { COL_ACCENT, COL_BORDER, COL_FG, COL_FG_DIM, COL_GREEN, COL_PANEL, COL_RED } from '../model/remote/TerminalColors';
import { FONT_S, FONT_XS, BTN_TYPE, SP_M, SP_S, SP_XS } from '../model/Theme';
import { TunnelRowView } from './TunnelRowView';

@Component
export struct SftpFilePanel {
  /** 0 = Files，1 = 收藏，2 = Tunnels（由页面持有，工具条也写它） */
  @Prop fileTab: number;
  @Prop sftpLoading: boolean;
  /** 条目总数（只用于空态与全选态判断，不必传整个数组） */
  @Prop entryCount: number;
  @Prop selectedCount: number;
  /** 右键目标条目名（用于行高亮）；配合 hasFileMenuEntry 区分「无菜单」与「空名字」 */
  @Prop menuEntryName: string;
  @Prop hasFileMenuEntry: boolean;
  /** 空列表时的提示文案（由页面按连接状态算好） */
  @Prop filesEmptyText: string;

  @Prop uploading: boolean;
  @Prop uploadName: string;
  @Prop uploadDone: number;
  @Prop uploadTotal: number;
  @Prop downloading: boolean;
  @Prop downloadName: string;
  @Prop downloadDone: number;
  @Prop downloadTotal: number;

  @Prop favorites: string[];
  @Prop tunnels: TunnelInfo[];

  /** 切换标签 / 切换目录时复位悬停高亮 */
  @Prop @Watch('resetHover') activeTabId: string;
  @Prop @Watch('resetHover') currentPath: string;

  /** 与页面共用同一个数据源实例（页面调 reload 驱动列表；非装饰成员：构造时取一次即可） */
  sftpDs: SftpEntryDataSource = new SftpEntryDataSource();

  isSelected: (name: string) => boolean = (): boolean => false;
  onEntryTap: (e: SftpEntry) => void = (): void => {};
  onOpenFileMenu: (e: SftpEntry, x: number, y: number) => void = (): void => {};
  onOpenBlankMenu: (x: number, y: number) => void = (): void => {};
  onToggleSelectAll: () => void = (): void => {};
  onCancelUpload: () => void = (): void => {};
  onCancelDownload: () => void = (): void => {};
  onOpenTunnelDialog: () => void = (): void => {};
  onStopAllTunnels: () => void = (): void => {};
  onOpenFavorite: (p: string) => void = (): void => {};
  onRemoveFavorite: (p: string) => void = (): void => {};
  // 拖拽到终端：phase 0=按下开始 / 1=移动 / 2=放下，x/y 为窗口 vp 坐标。
  // path 留空 = 由页面用当前目录拼（本面板只知道条目名，完整路径在页面手里）
  onSftpDrag: (phase: number, name: string, isDir: boolean, path: string,
    x: number, y: number) => void = (): void => {};
  /** 正在被拖的行名（纯本组件内的拖拽反馈） */
  @State dragName: string = '';

  /** 悬停高亮的行名（本组件独占，高频变化不外溢到页面） */
  @State hoveredName: string = '';

  /**
   * 行的窗口锚点（vp）。PanGesture 给的 offset 是「相对按下点的位移」，
   * 必须配一个绝对起点才能得到窗口坐标；而行的位置会随列表滚动变化，
   * 所以查渲染树矩形，不自己累加布局尺寸。
   */
  private rowAnchor(id: string): number[] {
    try {
      const ui = this.getUIContext();
      const rect = ui.getComponentUtils().getRectangleById(id);
      return [ui.px2vp(rect.windowOffset.x), ui.px2vp(rect.windowOffset.y)];
    } catch (err) {
      return [0, 0];
    }
  }

  private resetHover(): void {
    this.hoveredName = '';
  }

  /** 该行是否处于「被右键选中」态 */
  private isMenuRow(name: string): boolean {
    return this.hasFileMenuEntry && this.menuEntryName === name;
  }

  /** 取长按手势在窗口内的坐标（与页面原实现逐行一致，勿改写取值来源） */
  private gestureWindowPos(g: GestureEvent): number[] {
    const f = g.fingerList.length > 0 ? g.fingerList[0] : null;
    if (f && f.globalDisplayX !== undefined && f.globalDisplayY !== undefined) {
      return [f.globalDisplayX, f.globalDisplayY];
    }
    return [0, 0];
  }

  /** 鼠标右键判定。button 必须兼容枚举与裸值 2：实测鼠标右键运行时上报 2，
   *  只比 MouseButton.Right 会整个不响应（WelcomeView / TabBarView 里是同样写法）。
   *  action 兼容 Press / Release：有的真机只在 Release 上报有效坐标。 */
  private isRightClick(e: MouseEvent): boolean {
    const isRight: boolean = e.button === MouseButton.Right || e.button === 2;
    return isRight && (e.action === MouseAction.Press || e.action === MouseAction.Release);
  }

  /** 条目右键已开菜单的时刻。用普通成员而非 @Prop：@Prop 要等父组件下一帧才同步，
   *  同一次右键冒泡到空白区处理器时读到的还是旧值，靠 hasFileMenuEntry 会让
   *  条目菜单被空白菜单顶掉。 */
  private rowMenuAt: number = 0;

  /** 距上次条目菜单是否仍在「刚开」窗口内（用于让空白区处理器让位） */
  private justOpenedRowMenu(): boolean {
    return Date.now() - this.rowMenuAt < 200;
  }

  build() {
    Column() {
      if (this.fileTab === 0) {
        if (this.uploading) {
          // 上传进度条：文件名 + 百分比 + 取消
          Row() {
            Text('⇪')
              .fontSize(14)
              .fontColor(COL_ACCENT)
              .width(26)
            Column() {
              Text(this.uploadName)
                .fontSize(FONT_XS)
                .fontColor(COL_FG)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .width('100%')
              Row() {
                Progress({ value: this.uploadTotal > 0 ? this.uploadDone : 0,
                  total: this.uploadTotal > 0 ? this.uploadTotal : 100,
                  type: ProgressType.Linear })
                  .width('100%')
                  .layoutWeight(1)
                  .color(COL_ACCENT)
                Text(this.uploadTotal > 0
                  ? Math.floor(this.uploadDone * 100 / this.uploadTotal) + '%'
                  : FormatUtil.fmtSize(this.uploadDone))
                  .fontSize(FONT_XS)
                  .fontColor(COL_FG_DIM)
                  .width(44)
                  .textAlign(TextAlign.End)
                  .margin({ left: SP_S })
                }
              .width('100%')
              .alignItems(VerticalAlign.Center)
              }
            .layoutWeight(1)
            .alignItems(HorizontalAlign.Start)
            Button('取消')
              .type(BTN_TYPE)
              .height(24)
              .fontSize(FONT_XS)
              .backgroundColor(Color.Transparent)
              .fontColor(COL_RED)
              .border({ width: 1, color: COL_BORDER })
              .margin({ left: SP_S })
              .onClick((): void => {
                this.onCancelUpload();
              })
            }
          .width('100%')
          .height(44)
          .padding({ left: SP_S, right: SP_S })
          .backgroundColor(Color.Transparent) // 融入毛玻璃文件面板
          .border({ width: { bottom: 1 }, color: COL_BORDER })
          .alignItems(VerticalAlign.Center)
          }
        if (this.downloading) {
          // 下载进度条：文件名 + 百分比 + 取消
          Row() {
            Text('⇣')
              .fontSize(14)
              .fontColor(COL_GREEN)
              .width(26)
            Column() {
              Text(this.downloadName)
                .fontSize(FONT_XS)
                .fontColor(COL_FG)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .width('100%')
              Row() {
                Progress({ value: this.downloadTotal > 0 ? this.downloadDone : 0,
                  total: this.downloadTotal > 0 ? this.downloadTotal : 100,
                  type: ProgressType.Linear })
                  .width('100%')
                  .layoutWeight(1)
                  .color(COL_GREEN)
                Text(this.downloadTotal > 0
                  ? Math.floor(this.downloadDone * 100 / this.downloadTotal) + '%'
                  : FormatUtil.fmtSize(this.downloadDone))
                  .fontSize(FONT_XS)
                  .fontColor(COL_FG_DIM)
                  .width(44)
                  .textAlign(TextAlign.End)
                  .margin({ left: SP_S })
                }
              .width('100%')
              .alignItems(VerticalAlign.Center)
              }
            .layoutWeight(1)
            .alignItems(HorizontalAlign.Start)
            Button('取消')
              .type(BTN_TYPE)
              .height(24)
              .fontSize(FONT_XS)
              .backgroundColor(Color.Transparent)
              .fontColor(COL_RED)
              .border({ width: 1, color: COL_BORDER })
              .margin({ left: SP_S })
              .onClick((): void => {
                this.onCancelDownload();
              })
            }
          .width('100%')
          .height(44)
          .padding({ left: SP_S, right: SP_S })
          .backgroundColor(Color.Transparent) // 融入毛玻璃文件面板
          .border({ width: { bottom: 1 }, color: COL_BORDER })
          .alignItems(VerticalAlign.Center)
          }
        Row() {
          Text(this.selectedCount === this.entryCount && this.entryCount > 0 ? '☑' : '☐')
            .fontSize(14)
            .fontColor(COL_ACCENT)
            .width(26)
            .hoverEffect(HoverEffect.None)
            .onClick((): void => {
              this.onToggleSelectAll();
            })
          Text('名称')
            .fontSize(FONT_XS)
            .fontColor(COL_FG_DIM)
            .layoutWeight(1)
          Text('大小')
            .fontSize(FONT_XS)
            .fontColor(COL_FG_DIM)
            .width(70)
            .textAlign(TextAlign.End)
          Text('修改时间')
            .fontSize(FONT_XS)
            .fontColor(COL_FG_DIM)
            .width(130)
            .textAlign(TextAlign.End)
          }
        .width('100%')
        .height(32)
        .padding({ left: SP_M, right: SP_M })
        .backgroundColor(Color.Transparent) // 壁纸模式下透出蒙层
        .alignItems(VerticalAlign.Center)
        .border({ width: { bottom: 1 }, color: COL_BORDER })

        if (this.entryCount === 0 && !this.sftpLoading) {
          Column() {
            Text(this.filesEmptyText)
              .fontSize(FONT_S)
              .fontColor(COL_FG_DIM)
            }
          .layoutWeight(1)
          .width('100%')
          .justifyContent(FlexAlign.Center)
        } else {
          List() {
            // 懒加载：只创建视口（含 cachedCount 缓冲）内的行。
            // 目录动辄上千条目，ForEach 会在一次渲染里把全部 ListItem 建出来。
            LazyForEach(this.sftpDs, (e: SftpEntry) => {
              ListItem() {
                Row() {
                  Text(this.isSelected(e.name) ? '☑' : '☐')
                    .fontSize(14)
                    .fontColor(COL_ACCENT)
                    .width(26)
                  SymbolGlyph(e.isDir ? $r('sys.symbol.folder') : $r('sys.symbol.doc_text'))
                    .fontSize(FONT_S)
                    .fontColor([entryIconColorOf(e)])
                    .margin({ right: SP_S })
                    .id('sftpent_' + e.name)
                    // 拖拽把手：**只有这个图标挂 PanGesture**，行本体不挂 ——
                    // 挂行上会与列表的触摸滚动抢手势（一划就变拖拽，列表再也滚不动）；
                    // 挂图标上则各走各的：想拖的人从图标按起，想滚的人从名字区划。
                    // 鼠标与触屏共用同一套 PanGesture，不区分来源，也不需要先长按
                    // （行的 400ms 长按菜单原样保留给「长按任意处」）
                    .gesture(PanGesture({ direction: PanDirection.All, distance: 5 })
                      .onActionStart((_g: GestureEvent): void => {
                        const a = this.rowAnchor('sftpent_' + e.name);
                        this.dragName = e.name;
                        this.onSftpDrag(0, e.name, e.isDir, '', a[0], a[1]);
                      })
                      .onActionUpdate((g: GestureEvent): void => {
                        if (this.dragName !== e.name) {
                          return;
                        }
                        const a = this.rowAnchor('sftpent_' + e.name);
                        this.onSftpDrag(1, e.name, e.isDir, '', a[0] + g.offsetX, a[1] + g.offsetY);
                      })
                      .onActionEnd((g: GestureEvent): void => {
                        if (this.dragName !== e.name) {
                          return;
                        }
                        const a = this.rowAnchor('sftpent_' + e.name);
                        this.dragName = '';
                        this.onSftpDrag(2, e.name, e.isDir, '', a[0] + g.offsetX, a[1] + g.offsetY);
                      }))
                  Text(e.name)
                    .fontSize(FONT_S)
                    .fontColor(this.isSelected(e.name) || this.isMenuRow(e.name)
                      ? Color.White
                      : COL_FG)
                    .layoutWeight(1)
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                  Text(e.isDir ? '-' : FormatUtil.fmtSize(e.size))
                    .fontSize(FONT_XS)
                    .fontColor(COL_FG_DIM)
                    .width(70)
                    .textAlign(TextAlign.End)
                  Text(FormatUtil.fmtFullTime(e.mtime))
                    .fontSize(FONT_XS)
                    .fontColor(COL_FG_DIM)
                    .width(130)
                    .textAlign(TextAlign.End)
                  }
                .width('100%')
                .height(34)
                .padding({ left: SP_M, right: SP_M })
                // 拖拽中的行保持选中态配色：拖到远端路径上时也能看见「正在拖哪一行」
                .backgroundColor(this.isSelected(e.name) || this.isMenuRow(e.name)
                  || this.dragName === e.name
                  ? '#4a90e22e'
                  : (this.hoveredName === e.name ? COL_PANEL : Color.Transparent))
                .hoverEffect(HoverEffect.None)
                .onHover((isHover: boolean): void => {
                  this.hoveredName = isHover ? e.name : '';
                })
                .onClick((): void => {
                  // 单击选择 + 400ms 内再次点击同一行 = 双击（进入目录/下载文件）
                  this.onEntryTap(e);
                })
                .onMouse((e2: MouseEvent): void => {
                  // 鼠标右键 → 上下文菜单；重复触发仅重设菜单位置，幂等无害
                  if (this.isRightClick(e2)) {
                    this.rowMenuAt = Date.now();
                    this.onOpenFileMenu(e, e2.windowX, e2.windowY);
                    }
                })
                .gesture(LongPressGesture({ duration: 400 })
                  .onAction((g: GestureEvent): void => {
                    // 触屏长按 = 右键等价 → 上下文菜单（400ms，比默认 500ms 更灵敏）
                    const p = this.gestureWindowPos(g);
                    this.rowMenuAt = Date.now();
                    this.onOpenFileMenu(e, p[0], p[1]);
                  }))
                }
              // 键值带上行内容：懒加载对「键不变」的条目会直接复用旧节点，
              // 只用文件名做键时，同名文件在不同目录间切换会显示上一个目录的大小/时间。
            }, (e: SftpEntry): string =>
              e.name + '|' + (e.isDir ? '1' : '0') + '|' + e.size.toString() + '|' + e.mtime.toString())
            }
          .layoutWeight(1)
          .width('100%')
          .scrollBar(BarState.Off)
          .cachedCount(SFTP_LIST_CACHED)
          }
      } else if (this.fileTab === 1) {
        // 收藏夹面板：点击跳转、右侧移除
        Column() {
          Row() {
            Text('收藏')
              .fontSize(FONT_S)
              .fontColor(COL_FG)
              .fontWeight(FontWeight.Medium)
              .layoutWeight(1)
          }
          .width('100%')
          .height(38)
          .padding({ left: SP_M, right: SP_M })
          .alignItems(VerticalAlign.Center)
          .border({ width: { bottom: 1 }, color: COL_BORDER })

          if (this.favorites.length === 0) {
            Column() {
              Text('暂无收藏')
                .fontSize(FONT_S)
                .fontColor(COL_FG_DIM)
              Text('在文件列表右键选择“添加到收藏夹”')
                .fontSize(FONT_XS)
                .fontColor(COL_FG_DIM)
                .margin({ top: SP_XS })
            }
            .layoutWeight(1)
            .width('100%')
            .justifyContent(FlexAlign.Center)
          } else {
            List() {
              ForEach(this.favorites, (p: string) => {
                ListItem() {
                  Row() {
                    SymbolGlyph($r('sys.symbol.folder'))
                      .fontSize(FONT_S)
                      .fontColor(['#e2c08d'])
                      .margin({ right: SP_S })
                    Text(p)
                      .fontSize(FONT_S)
                      .fontColor(COL_FG)
                      .layoutWeight(1)
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                    SymbolGlyph($r('sys.symbol.xmark'))
                      .fontSize(14)
                      .fontColor([COL_FG_DIM])
                      .width(26)
                      .height(26)
                      .onClick((): void => {
                        this.onRemoveFavorite(p);
                      })
                  }
                  .width('100%')
                  .height(34)
                  .padding({ left: SP_M, right: SP_S })
                  .onClick((): void => {
                    this.onOpenFavorite(p);
                  })
                }
              }, (p: string): string => p)
            }
            .layoutWeight(1)
            .width('100%')
            .scrollBar(BarState.Off)
          }
        }
        .layoutWeight(1)
        .width('100%')
      } else {
        // Tunnels 面板：隧道列表 + 添加/停止
        Column() {
          Row() {
            Text('隧道')
              .fontSize(FONT_S)
              .fontColor(COL_FG)
              .fontWeight(FontWeight.Medium)
              .layoutWeight(1)
            Button('添加')
              .type(BTN_TYPE)
              .height(26)
              .fontSize(FONT_XS)
              .backgroundColor(COL_ACCENT)
              .fontColor(Color.White)
              .onClick((): void => {
                this.onOpenTunnelDialog();
              })
            Button('全部停止')
              .type(BTN_TYPE)
              .height(26)
              .fontSize(FONT_XS)
              .backgroundColor(Color.Transparent)
              .fontColor(COL_FG_DIM)
              .border({ width: 1, color: COL_BORDER })
              .margin({ left: SP_S })
              .onClick((): void => {
                this.onStopAllTunnels();
              })
            }
          .width('100%')
          .height(38)
          .padding({ left: SP_M, right: SP_M })
          .alignItems(VerticalAlign.Center)
          .border({ width: { bottom: 1 }, color: COL_BORDER })

          if (this.tunnels.length === 0) {
            Column() {
              Text('暂无隧道')
                .fontSize(FONT_S)
                .fontColor(COL_FG_DIM)
              Text('添加本地(-L)/远程(-R)/动态(-D)端口转发')
                .fontSize(FONT_XS)
                .fontColor(COL_FG_DIM)
                .margin({ top: SP_XS })
              }
            .layoutWeight(1)
            .width('100%')
            .justifyContent(FlexAlign.Center)
          } else {
            List() {
              ForEach(this.tunnels, (tun: TunnelInfo) => {
                ListItem() {
                  TunnelRowView({ tun: tun })
                  }
              }, (tun: TunnelInfo): string => tun.key)
              }
            .layoutWeight(1)
            .width('100%')
            .scrollBar(BarState.Off)
          }
        }
        .layoutWeight(1)
        .width('100%')
      }
    }
    .layoutWeight(1)
    .height('100%')
    .backgroundColor(Color.Transparent) // 壁纸模式下透出蒙层
    .onMouse((e2: MouseEvent): void => {
      // 文件栏空白处右键 → 目录级菜单。条目自身的右键在同一轮事件冒泡里已经开过菜单，
      // 这里靠 justOpenedRowMenu() 让位：hasFileMenuEntry 是 @Prop，此刻还没同步过来。
      if (this.fileTab !== 0 || this.hasFileMenuEntry || this.justOpenedRowMenu()) {
        return;
      }
      if (this.isRightClick(e2)) {
        this.onOpenBlankMenu(e2.windowX, e2.windowY);
      }
    })
    .gesture(LongPressGesture({ duration: 400 })
      .onAction((g: GestureEvent): void => {
        // 文件栏空白处长按 = 右键等价（条目手势优先，不会误触）
        if (this.fileTab === 0 && !this.hasFileMenuEntry && !this.justOpenedRowMenu()) {
          const p = this.gestureWindowPos(g);
          this.onOpenBlankMenu(p[0], p[1]);
          }
      }))
  }
}
