// 服务器监控大盘弹窗（从 Index.ets 抽出）
// 数据为父组件预计算的只读快照（@Prop cards），连接动作走回调。
import { T_TEXT_PRIMARY, T_TEXT_SECONDARY, T_TEXT_MUTED, T_BORDER_SUBTLE, T_BORDER_STRONG,
  T_BG_ELEVATED, T_SUCCESS, T_WARNING, T_DANGER, FS_XS, FS_SM, FS_MD, RADIUS_SM, RADIUS_LG } from '../model/Theme';
import { envLabel, envColor } from '../model/Session';

const COL_FG: string = T_TEXT_PRIMARY;
const COL_FG_DIM: string = T_TEXT_MUTED;
const COL_BORDER: string = T_BORDER_SUBTLE;
const COL_PANEL: string = T_BG_ELEVATED;
// 卡片内迷你趋势条展示的采样点数（父组件传入的已裁好的最近 N 点）
const CARD_TREND_H = 12;

// 大盘卡片（父组件预计算：displayName / 连接状态 / CPU / 内存 / 趋势 / 环境标记）
export interface DashboardCard {
  id: string;
  name: string;
  online: number;     // -1 未知 / 0 离线 / 1 在线
  connected: boolean; // 是否已有已连接标签
  cpu: string;
  mem: string;
  group: string;      // display group name
  cpuHist: number[];  // CPU 历史（0-100）
  memHist: number[];  // 内存历史（0-100）
  envTag: string;     // '' | 'prod' | 'stage' | 'test'
}

@Component
export struct DashboardDialog {
  @Prop cards: DashboardCard[] = [];
  @Link dialogOpacity: number;
  onConnect: (id: string) => void = (id: string): void => {};
  onClose: () => void = (): void => {};

  private panelBlur(hex: string): string {
    const a = Math.round(Math.min(100, Math.max(0, this.dialogOpacity)) * 2.55)
      .toString(16).padStart(2, '0');
    return '#' + a + hex.substring(1);
  }

  private groups(): string[] {
    const gs: string[] = [];
    for (const c of this.cards) {
      if (!gs.includes(c.group)) {
        gs.push(c.group);
      }
    }
    return gs;
  }

  private cardsOf(g: string): DashboardCard[] {
    return this.cards.filter((c: DashboardCard): boolean => c.group === g);
  }

  // 趋势条柱高：与面板一致按 0-100% 固定刻度归一，避免被窗口峰值放大失真
  private barH(v: number): number {
    return Math.max(1, Math.min(CARD_TREND_H, v / 100 * CARD_TREND_H));
  }

  // 趋势条颜色：与面板 loadColor 同一套阈值（<70 绿 / ≥70 黄 / ≥90 红）
  private barC(v: number): string {
    return v >= 90 ? T_DANGER : (v >= 70 ? T_WARNING : T_SUCCESS);
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor('#000000E6')
        .onClick((): void => {
          this.onClose();
        })
        .transition(TransitionEffect.OPACITY.animation({ duration: 200, curve: Curve.EaseInOut }))
      Column() {
        Row() {
          Text('服务器监控大盘')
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
              this.onClose();
            })
        }
        .width('100%')
        .padding({ left: 12, right: 8, top: 8, bottom: 6 })
        .border({ width: { bottom: 1 }, color: COL_BORDER })
        .alignItems(VerticalAlign.Center)

        Scroll() {
          Column({ space: 14 }) {
            ForEach(this.groups(), (g: string): void => {
              Column({ space: 8 }) {
                Row({ space: 6 }) {
                  SymbolGlyph($r('sys.symbol.folder'))
                    .fontSize(13)
                    .fontColor(['#e2c08d'])
                  Text(g)
                    .fontSize(FS_SM)
                    .fontColor(COL_FG)
                  Text('(' + this.cardsOf(g).length.toString() + ')')
                    .fontSize(FS_XS)
                    .fontColor(COL_FG_DIM)
                }
                .width('100%')
                .alignItems(VerticalAlign.Center)

                Grid() {
                  ForEach(this.cardsOf(g), (s: DashboardCard): void => {
                    GridItem() {
                      Column({ space: 6 }) {
                        Row({ space: 6 }) {
                          Circle({ width: 8, height: 8 })
                            .fill(s.online === 1 ? T_SUCCESS : (s.online === 0 ? T_DANGER : T_TEXT_MUTED))
                          Text(s.name)
                            .fontSize(FS_SM)
                            .fontColor(COL_FG)
                            .maxLines(1)
                            .textOverflow({ overflow: TextOverflow.Ellipsis })
                            .layoutWeight(1)
                          if (s.envTag !== '') {
                            Text(envLabel(s.envTag))
                              .fontSize(10)
                              .fontColor('#000000')
                              .backgroundColor(envColor(s.envTag))
                              .borderRadius(3)
                              .padding({ left: 4, right: 4, top: 1, bottom: 1 })
                          }
                        }
                        .width('100%')
                        .alignItems(VerticalAlign.Center)
                        if (s.connected) {
                          Text('CPU ' + s.cpu + '% · 内存 ' + s.mem + '%')
                            .fontSize(FS_XS)
                            .fontColor(COL_FG_DIM)
                            .maxLines(1)
                            .textOverflow({ overflow: TextOverflow.Ellipsis })
                          // 迷你趋势：上 CPU 下内存，柱高即百分比，颜色随 70/90 阈值告警
                          Row() {
                            ForEach(s.cpuHist, (v: number, i: number): void => {
                              Column()
                                .layoutWeight(1)
                                .height(this.barH(v))
                                .backgroundColor(this.barC(v))
                                .borderRadius(1)
                                .margin({ right: 1 })
                                .alignSelf(ItemAlign.End)
                            }, (v: number, i: number): string => 'c' + i + '_' + v)
                          }
                          .width('100%')
                          .height(CARD_TREND_H)
                          .alignItems(VerticalAlign.Bottom)
                          Row() {
                            ForEach(s.memHist, (v: number, i: number): void => {
                              Column()
                                .layoutWeight(1)
                                .height(this.barH(v))
                                .backgroundColor(this.barC(v))
                                .borderRadius(1)
                                .margin({ right: 1 })
                                .alignSelf(ItemAlign.End)
                            }, (v: number, i: number): string => 'm' + i + '_' + v)
                          }
                          .width('100%')
                          .height(CARD_TREND_H)
                          .alignItems(VerticalAlign.Bottom)
                        } else if (s.online === 0) {
                          Text('离线')
                            .fontSize(FS_XS)
                            .fontColor(T_DANGER)
                        } else {
                          Text('未连接')
                            .fontSize(FS_XS)
                            .fontColor(COL_FG_DIM)
                        }
                      }
                      .width('100%')
                      .padding(10)
                      .borderRadius(RADIUS_SM)
                      .backgroundColor('#1AFFFFFF')
                      .alignItems(HorizontalAlign.Start)
                      .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.97 })
                      .onClick((): void => {
                        if (s.online !== 0) {
                          this.onConnect(s.id);
                        }
                      })
                    }
                  }, (s: DashboardCard): string =>
                    s.id + '#' + s.online.toString() + '#' + s.cpuHist.length.toString())
                }
                .columnsTemplate('1fr 1fr')
                .columnsGap(8)
                .rowsGap(8)
                .width('100%')
              }
              .width('100%')
            }, (g: string): string => g)
          }
          .width('100%')
          .padding({ left: 12, right: 12, top: 8, bottom: 12 })
        }
        .layoutWeight(1)
        .scrollBar(BarState.Auto)
        .align(Alignment.Top)
      }
      .width(560)
      .constraintSize({ maxWidth: '94%', maxHeight: '86%' })
      .height(560)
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
