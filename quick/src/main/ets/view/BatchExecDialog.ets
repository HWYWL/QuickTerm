// 批量命令执行弹窗（从 Index.ets 抽出）
// 服务器多选逻辑操作 @Link selected，分组展示用只读 @Prop servers；执行走回调。
import { T_TEXT_PRIMARY, T_TEXT_SECONDARY, T_TEXT_MUTED, T_BTN_SECONDARY, T_ACCENT,
  T_BORDER_SUBTLE, T_BG_ELEVATED, T_SUCCESS, T_DANGER,
  FONT_XS, FONT_S, RAD_XS, BTN_TYPE, SP_M, SP_XS, SP_S } from '../model/Theme';
import { T_INPUT_BG } from '../model/Theme';
import { DialogShell } from './DialogShell';
import { INPUT_EDGE } from './InputEdge';

// 颜色别名一律以别名导入 token（export let + 实时绑定），随外观主题切换
import { T_TEXT_PRIMARY as COL_FG, T_TEXT_MUTED as COL_FG_DIM,
  T_BORDER_SUBTLE as COL_BORDER, T_ACCENT as COL_ACCENT,
  T_BG_ELEVATED as COL_PANEL } from '../model/Theme';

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
    DialogShell({
      title: '批量命令执行',
      panelWidth: 460,
      widthRatio: '94%',
      maxHeightRatio: '86%',
      panelFixedHeight: this.running ? 480 : 560,
      panelBase: COL_PANEL,
      // 面板可拖动
      panelDraggable: true,
      dialogOpacity: this.dialogOpacity,
      onClose: (): void => {
        // 原本蒙层与关闭按钮都带 !running 守卫，统一在这里收口
        if (!this.running) {
          this.onClose();
        }
      },
      content: (): void => {
        this.body();
      },
    })
  }

  @Builder
  body() {
    Column() {
        if (!this.running) {
          // 服务器多选列表（按分组）
          Row() {
            Text('选择服务器')
              .fontSize(FONT_XS)
              .fontColor(T_TEXT_SECONDARY)
              .layoutWeight(1)
            Text(this.allOnlineSelected() ? '全不选' : '全选')
              .fontSize(FONT_XS)
              .fontColor(COL_ACCENT)
              .onClick((): void => {
                this.batchSelectAll(!this.allOnlineSelected());
              })
            }
          .width('100%')
          .padding({ left: SP_M, right: SP_M, top: SP_S })
          .alignItems(VerticalAlign.Center)

          Scroll() {
            Column({ space: SP_S }) {
              ForEach(this.groups(), (g: string): void => {
                Column({ space: SP_XS }) {
                  Row({ space: SP_S }) {
                    Text(g)
                      .fontSize(FONT_XS)
                      .fontColor(T_TEXT_SECONDARY)
                      .layoutWeight(1)
                    Text(this.groupBatchAllSelected(g) ? '取消全组' : '全组选择')
                      .fontSize(FONT_XS)
                      .fontColor(COL_ACCENT)
                      .onClick((): void => {
                        this.toggleGroupBatchSel(g);
                      })
                  }
                  .width('100%')
                  .padding({ left: SP_XS, right: SP_XS })
                  .alignItems(VerticalAlign.Center)

                  ForEach(this.serversOf(g), (s: BatchServerItem): void => {
                    Row({ space: SP_S }) {
                      Text(this.selected.includes(s.id) ? '☑' : '☐')
                        .fontSize(15)
                        .fontColor(this.selected.includes(s.id) ? COL_ACCENT : COL_FG_DIM)
                      Text(s.name)
                        .fontSize(FONT_XS)
                        .fontColor(s.online === 0 ? T_DANGER : COL_FG)
                        .maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                        .layoutWeight(1)
                      Circle({ width: 7, height: 7 })
                        .fill(s.online === 1 ? T_SUCCESS : (s.online === 0 ? T_DANGER : T_TEXT_MUTED))
                    }
                    .width('100%')
                    .height(36)
                    .padding({ left: SP_M, right: SP_M })
                    .onClick((): void => {
                      this.toggleBatchSel(s.id);
                    })
                  }, (s: BatchServerItem): string => s.id)
                }
                .width('100%')
              }, (g: string): string => g)
            }
            .width('100%')
            .padding({ left: SP_S, right: SP_S, bottom: SP_XS })
          }
          .width('100%')
          .height(240)
          .scrollBar(BarState.Auto)
          .align(Alignment.Top)

          TextInput({ text: this.cmd, placeholder: '输入命令，将对所有选中服务器执行' })
            .height(38)
            .margin({ left: SP_M, right: SP_M, top: SP_S })
            .borderRadius(RAD_XS)
            .backgroundColor(T_INPUT_BG)
            .attributeModifier(INPUT_EDGE)
            .fontColor(COL_FG)
            .placeholderColor(COL_FG_DIM)
            .onChange((v: string): void => {
              this.cmd = v;
            })
          Button('执 行')
            .type(BTN_TYPE)
            .width('calc(100% - 24px)')
            .height(36)
            .margin({ top: SP_M, left: SP_M, right: SP_M })
            .fontSize(FONT_S)
            .backgroundColor(COL_ACCENT)
            .fontColor(Color.White)
            .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
            .onClick((): void => {
              this.onExec();
            })
        } else {
          // 执行中：结果列表
          Text(`正在对 ${this.results.length} 台服务器执行…`)
            .fontSize(FONT_XS)
            .fontColor(T_TEXT_SECONDARY)
            .width('100%')
            .padding({ left: SP_M, top: SP_S })
          List() {
            ForEach(this.results, (r: BatchResult): void => {
              ListItem() {
                Row({ space: SP_S }) {
                  if (r.state === 'connecting') {
                    LoadingProgress().width(16).height(16).color(COL_ACCENT)
                  } else if (r.state === 'ok') {
                    Text('✓').fontSize(15).fontColor(T_SUCCESS)
                  } else {
                    Text('✕').fontSize(15).fontColor(T_DANGER)
                    }
                  Text(r.name)
                    .fontSize(FONT_XS)
                    .fontColor(COL_FG)
                    .layoutWeight(1)
                    .maxLines(1)
                  Text(r.state === 'ok' ? '已发送' :
                    (r.state === 'fail' ? '失败' : '连接中'))
                    .fontSize(FONT_XS)
                    .fontColor(COL_FG_DIM)
                  }
                .width('100%')
                .height(36)
                .padding({ left: SP_M, right: SP_M })
                .alignItems(VerticalAlign.Center)
                }
            }, (r: BatchResult): string => r.tabId)
            }
          .width('100%')
          .layoutWeight(1)
          .scrollBar(BarState.Auto)

          Text('命令已在各标签页执行，可切换标签查看完整输出')
            .fontSize(FONT_XS)
            .fontColor(COL_FG_DIM)
            .width('100%')
            .textAlign(TextAlign.Center)
            .padding(SP_S)
          Button('完 成')
            .type(BTN_TYPE)
            .width('calc(100% - 24px)')
            .height(34)
            .margin({ left: SP_M, right: SP_M, bottom: SP_M })
            .fontSize(FONT_XS)
            .backgroundColor(T_BTN_SECONDARY)
            .fontColor(COL_FG)
            .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
            .onClick((): void => {
              this.onDone();
            })
          }
    }
    .width('100%')
  }
}
