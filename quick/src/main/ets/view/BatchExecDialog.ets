// 批量命令执行弹窗（从 Index.ets 抽出）
// 服务器多选逻辑操作 @Link selected，分组展示用只读 @Prop servers；执行走回调。
import { T_TEXT_PRIMARY, T_TEXT_SECONDARY, T_TEXT_MUTED, T_BTN_SECONDARY, T_ACCENT,
  T_BORDER_SUBTLE, T_BORDER_STRONG, T_BG_ELEVATED, T_SUCCESS, T_DANGER,
  FS_XS, FS_SM, FS_MD, RADIUS_SM, RADIUS_LG } from '../model/Theme';

const COL_FG: string = T_TEXT_PRIMARY;
const COL_FG_DIM: string = T_TEXT_MUTED;
const COL_BORDER: string = T_BORDER_SUBTLE;
const COL_ACCENT: string = T_ACCENT;
const COL_PANEL: string = T_BG_ELEVATED;

// 批量执行结果条目（每台服务器一行）
export interface BatchResult {
  tabId: string;   // 关联的标签 id（连接成功后用于精确定位）
  sid: string;     // 会话 id（连接成功后填充）
  name: string;    // 服务器显示名
  state: string;   // connecting | ok | fail
}

// 批量执行服务器条目（父组件预计算 displayName 后的纯数据）
export interface BatchServerItem {
  id: string;
  name: string;
  online: number;
  group: string;   // display group name
}

@Component
export struct BatchExecDialog {
  @Prop servers: BatchServerItem[] = [];
  @Link selected: string[];
  @Link cmd: string;
  @Prop running: boolean = false;
  @Prop results: BatchResult[] = [];
  @Link dialogOpacity: number;
  onExec: () => void = (): void => {};
  onClose: () => void = (): void => {};
  onDone: () => void = (): void => {};

  private panelBlur(hex: string): string {
    const a = Math.round(Math.min(100, Math.max(0, this.dialogOpacity)) * 2.55)
      .toString(16).padStart(2, '0');
    return '#' + a + hex.substring(1);
  }

  // 分组列表（按 servers 首次出现顺序）
  private groups(): string[] {
    const gs: string[] = [];
    for (const s of this.servers) {
      if (!gs.includes(s.group)) {
        gs.push(s.group);
      }
    }
    return gs;
  }

  private serversOf(g: string): BatchServerItem[] {
    return this.servers.filter((s: BatchServerItem): boolean => s.group === g);
  }

  private groupOnline(g: string): BatchServerItem[] {
    return this.serversOf(g).filter((s: BatchServerItem): boolean => s.online !== 0);
  }

  private allOnlineSelected(): boolean {
    const online = this.servers.filter((s: BatchServerItem): boolean => s.online !== 0);
    return online.length > 0 && online.every((s: BatchServerItem): boolean => this.selected.includes(s.id));
  }

  private groupBatchAllSelected(g: string): boolean {
    const online = this.groupOnline(g);
    return online.length > 0 && online.every((s: BatchServerItem): boolean => this.selected.includes(s.id));
  }

  private toggleBatchSel(id: string): void {
    if (this.selected.includes(id)) {
      this.selected = this.selected.filter((x: string): boolean => x !== id);
    } else {
      this.selected = this.selected.concat(id);
    }
  }

  private batchSelectAll(on: boolean): void {
    this.selected = on
      ? this.servers.filter((s: BatchServerItem): boolean => s.online !== 0)
        .map((s: BatchServerItem): string => s.id)
      : [];
  }

  private toggleGroupBatchSel(g: string): void {
    const online = this.groupOnline(g);
    if (online.length === 0) {
      return;
    }
    const set = new Set(this.selected);
    if (this.groupBatchAllSelected(g)) {
      for (const s of online) {
        set.delete(s.id);
      }
    } else {
      for (const s of online) {
        set.add(s.id);
      }
    }
    this.selected = Array.from(set);
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor('#000000E6')
        .onClick((): void => {
          if (!this.running) {
            this.onClose();
            }
        })
        .transition(TransitionEffect.OPACITY.animation({ duration: 200, curve: Curve.EaseInOut }))
      Column() {
        Row() {
          Text('批量命令执行')
            .fontSize(FS_MD)
            .fontWeight(FontWeight.Medium)
            .fontColor(COL_FG)
            .layoutWeight(1)
          SymbolGlyph($r('sys.symbol.xmark'))
            .fontSize(14)
            .fontColor([COL_FG_DIM])
            .width(24)
            .height(24)
            .onClick((): void => {
              if (!this.running) {
                this.onClose();
                }
            })
          }
        .width('100%')
        .padding({ left: 12, right: 8, top: 8, bottom: 6 })
        .border({ width: { bottom: 1 }, color: COL_BORDER })
        .alignItems(VerticalAlign.Center)

        if (!this.running) {
          // 服务器多选列表（按分组）
          Row() {
            Text('选择服务器')
              .fontSize(FS_SM)
              .fontColor(T_TEXT_SECONDARY)
              .layoutWeight(1)
            Text(this.allOnlineSelected() ? '全不选' : '全选')
              .fontSize(FS_SM)
              .fontColor(COL_ACCENT)
              .onClick((): void => {
                this.batchSelectAll(!this.allOnlineSelected());
              })
            }
          .width('100%')
          .padding({ left: 12, right: 12, top: 6 })
          .alignItems(VerticalAlign.Center)

          Scroll() {
            Column({ space: 8 }) {
              ForEach(this.groups(), (g: string): void => {
                Column({ space: 4 }) {
                  Row({ space: 6 }) {
                    Text(g)
                      .fontSize(FS_SM)
                      .fontColor(T_TEXT_SECONDARY)
                      .layoutWeight(1)
                    Text(this.groupBatchAllSelected(g) ? '取消全组' : '全组选择')
                      .fontSize(FS_XS)
                      .fontColor(COL_ACCENT)
                      .onClick((): void => {
                        this.toggleGroupBatchSel(g);
                      })
                  }
                  .width('100%')
                  .padding({ left: 4, right: 4 })
                  .alignItems(VerticalAlign.Center)

                  ForEach(this.serversOf(g), (s: BatchServerItem): void => {
                    Row({ space: 8 }) {
                      Text(this.selected.includes(s.id) ? '☑' : '☐')
                        .fontSize(15)
                        .fontColor(this.selected.includes(s.id) ? COL_ACCENT : COL_FG_DIM)
                      Text(s.name)
                        .fontSize(FS_SM)
                        .fontColor(s.online === 0 ? T_DANGER : COL_FG)
                        .maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                        .layoutWeight(1)
                      Circle({ width: 7, height: 7 })
                        .fill(s.online === 1 ? T_SUCCESS : (s.online === 0 ? T_DANGER : T_TEXT_MUTED))
                    }
                    .width('100%')
                    .height(36)
                    .padding({ left: 12, right: 12 })
                    .onClick((): void => {
                      this.toggleBatchSel(s.id);
                    })
                  }, (s: BatchServerItem): string => s.id)
                }
                .width('100%')
              }, (g: string): string => g)
            }
            .width('100%')
            .padding({ left: 8, right: 8, bottom: 4 })
          }
          .width('100%')
          .height(240)
          .scrollBar(BarState.Auto)
          .align(Alignment.Top)

          TextInput({ text: this.cmd, placeholder: '输入命令，将对所有选中服务器执行' })
            .height(38)
            .margin({ left: 12, right: 12, top: 8 })
            .borderRadius(RADIUS_SM)
            .backgroundColor('#33FFFFFF')
            .fontColor(COL_FG)
            .placeholderColor(COL_FG_DIM)
            .onChange((v: string): void => {
              this.cmd = v;
            })
          Button('执 行')
            .width('calc(100% - 24px)')
            .height(36)
            .margin({ top: 10, left: 12, right: 12 })
            .fontSize(FS_MD)
            .backgroundColor(COL_ACCENT)
            .fontColor(Color.White)
            .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
            .onClick((): void => {
              this.onExec();
            })
        } else {
          // 执行中：结果列表
          Text(`正在对 ${this.results.length} 台服务器执行…`)
            .fontSize(FS_SM)
            .fontColor(T_TEXT_SECONDARY)
            .width('100%')
            .padding({ left: 12, top: 8 })
          List() {
            ForEach(this.results, (r: BatchResult): void => {
              ListItem() {
                Row({ space: 8 }) {
                  if (r.state === 'connecting') {
                    LoadingProgress().width(16).height(16).color(COL_ACCENT)
                  } else if (r.state === 'ok') {
                    Text('✓').fontSize(15).fontColor(T_SUCCESS)
                  } else {
                    Text('✕').fontSize(15).fontColor(T_DANGER)
                    }
                  Text(r.name)
                    .fontSize(FS_SM)
                    .fontColor(COL_FG)
                    .layoutWeight(1)
                    .maxLines(1)
                  Text(r.state === 'ok' ? '已发送' :
                    (r.state === 'fail' ? '失败' : '连接中'))
                    .fontSize(FS_XS)
                    .fontColor(COL_FG_DIM)
                  }
                .width('100%')
                .height(36)
                .padding({ left: 12, right: 12 })
                .alignItems(VerticalAlign.Center)
                }
            }, (r: BatchResult): string => r.tabId)
            }
          .width('100%')
          .layoutWeight(1)
          .scrollBar(BarState.Auto)

          Text('命令已在各标签页执行，可切换标签查看完整输出')
            .fontSize(FS_XS)
            .fontColor(COL_FG_DIM)
            .width('100%')
            .textAlign(TextAlign.Center)
            .padding(8)
          Button('完 成')
            .width('calc(100% - 24px)')
            .height(34)
            .margin({ left: 12, right: 12, bottom: 10 })
            .fontSize(FS_SM)
            .backgroundColor(T_BTN_SECONDARY)
            .fontColor(COL_FG)
            .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
            .onClick((): void => {
              this.onDone();
            })
          }
      }
      .width(460)
      .constraintSize({ maxWidth: '94%', maxHeight: '86%' })
      .height(this.running ? 480 : 560)
      .backgroundColor(this.panelBlur(COL_PANEL))
      .backdropBlur(24)
      .borderRadius(RADIUS_LG)
      .border({ width: 1, color: T_BORDER_STRONG })
      .clip(true)
      .transition(TransitionEffect.scale({ x: 0.94, y: 0.94 })
        .combine(TransitionEffect.OPACITY)
        .animation({ duration: 230, curve: Curve.Friction }))
    }
    .width('100%')
    .height('100%')
  }
}
