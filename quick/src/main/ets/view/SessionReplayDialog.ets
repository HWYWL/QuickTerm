/**
 * 会话回放窗（时间机器）。
 *
 * 做法：把时间轴上的 OUT 记录按时间喂给一个独立的 `VtTerminal`（就是终端在用的那套解析器），
 * 再把它的屏幕文本画出来 —— 于是「当时屏幕长什么样」被真实重建：spinner 转、进度条爬、
 * vim 刷屏、`\r` 覆盖的进度行，都会按原样重演。IN 记录不进 VT（输入端由远端回显，
 * 喂进去会重复），而是拿来做「命令列表」，可一键跳到某条命令的位置。
 *
 * 几个刻意选择：
 *   - **空闲已压缩**：排障时动辄几分钟没人敲键盘，原样播放没人看得下去；解析阶段就把
 *     超过 1200ms 的空档压到 500ms（见 model/SessionReplay.ets）。所以这个回放是
 *     「节奏还原」，不是「墙钟还原」。
 *   - 跳转要重放：VT 是流式状态机，没法反向执行，因此 seek 一律从头重喂到目标时刻
 *     （拖动释放时才做，避免拖动过程中反复重建）。
 *   - 只画文本、不画颜色：v1 追求「看清过程」，不上色能省掉一整套段落渲染；
 *     要彩色可以后续把 segments 也画上。
 */
import { VtTerminal } from '../model/VtTerminal';
import { ReplayTimeline, ReplayRecord, replayClock } from '../model/SessionReplay';
import { T_TEXT_PRIMARY, T_TEXT_MUTED, T_BORDER_SUBTLE, T_ACCENT, T_SUCCESS,
  T_BG_ELEVATED, T_BTN_SECONDARY, FONT_S, FONT_XS, BTN_TYPE, SP_L, SP_M, SP_S, SP_XS, RAD_XS } from '../model/Theme';
import { DialogShell } from './DialogShell';

import { T_TEXT_PRIMARY as COL_FG, T_TEXT_MUTED as COL_FG_DIM,
  T_BORDER_SUBTLE as COL_BORDER, T_ACCENT as COL_ACCENT, T_SUCCESS as COL_GREEN,
  T_BG_ELEVATED as COL_PANEL } from '../model/Theme';

// 回放用的虚拟终端尺寸：比常见会话宽一些，避免历史行回绕（录不到当时的 cols/rows）
const REPLAY_COLS: number = 100;
const REPLAY_ROWS: number = 30;
const TICK_MS: number = 60;

@Component
export struct SessionReplayDialog {
  @Link dialogOpacity: number;
  /** 录制文件名（标题栏展示） */
  @Prop name: string = '';
  /** 已解析的时间轴（父组件构建，本组件只读） */
  timeline: ReplayTimeline | null = null;

  @State screen: string = '';
  @State playing: boolean = false;
  @State pos: number = 0;
  @State clock: string = '00:00';
  @State speed: number = 1;
  @State showCmds: boolean = false;

  vt: VtTerminal = new VtTerminal(REPLAY_COLS, REPLAY_ROWS);
  private timer: number = -1;
  private baseAt: number = 0;     // 本轮播放的起点（时间轴毫秒）
  private startedAt: number = 0;  // 对应的墙钟时刻

  onExport: () => void = (): void => {};
  onClose: () => void = (): void => {};

  aboutToAppear(): void {
    this.rebuild(0);
  }

  aboutToDisappear(): void {
    this.stopTimer();
  }

  private stopTimer(): void {
    if (this.timer !== -1) {
      clearInterval(this.timer);
      this.timer = -1;
    }
    this.playing = false;
  }

  private records(): ReplayRecord[] {
    return this.timeline !== null ? this.timeline.records : [];
  }

  /** 只喂 OUT / SYS：IN 是用户输入，远端回显已经在 OUT 里了 */
  private isVisible(kind: string): boolean {
    return kind !== 'IN';
  }

  private paint(): void {
    const lines = this.vt.getFrame().lines;
    let end = lines.length;
    while (end > 0 && lines[end - 1].trim().length === 0) {
      end--;
    }
    this.screen = lines.slice(0, end).join('\n');
  }

  /** 从头重放到 targetAt（毫秒）；顺带把游标与画面同步到这个时刻 */
  private rebuild(targetAt: number): void {
    const recs = this.records();
    this.vt = new VtTerminal(REPLAY_COLS, REPLAY_ROWS);
    let i = 0;
    while (i < recs.length && recs[i].playAt <= targetAt) {
      if (this.isVisible(recs[i].kind)) {
        this.vt.write(recs[i].text);
      }
      i++;
    }
    this.pos = i;
    this.clock = replayClock(targetAt);
    this.paint();
  }

  private play(): void {
    const recs = this.records();
    if (recs.length === 0) {
      return;
    }
    if (this.pos >= recs.length) {
      this.rebuild(0);  // 播完了再点播放 = 从头再看一遍
    }
    const cur = this.pos > 0 ? recs[this.pos - 1].playAt : 0;
    this.baseAt = cur;
    this.startedAt = Date.now();
    this.playing = true;
    if (this.timer === -1) {
      this.timer = setInterval((): void => {
        this.tick();
      }, TICK_MS);
    }
  }

  private pause(): void {
    this.stopTimer();
  }

  private tick(): void {
    if (!this.playing || this.timeline === null) {
      return;
    }
    const recs = this.records();
    // 最快档：直接把剩下的全喂完
    const elapsed = this.speed === 0
      ? this.timeline.durationMs + 1
      : this.baseAt + (Date.now() - this.startedAt) * this.speed;
    let i = this.pos;
    while (i < recs.length && recs[i].playAt <= elapsed) {
      if (this.isVisible(recs[i].kind)) {
        this.vt.write(recs[i].text);
      }
      i++;
    }
    if (i !== this.pos) {
      this.pos = i;
      this.paint();
    }
    this.clock = replayClock(Math.min(elapsed, this.timeline.durationMs));
    if (i >= recs.length) {
      this.stopTimer();
      this.clock = replayClock(this.timeline.durationMs);
    }
  }

  /** 跳到某个时间点（拖动释放 / 点命令行）：重放 + 若在播则续播 */
  private seek(targetAt: number): void {
    const wasPlaying = this.playing;
    this.rebuild(targetAt);
    if (wasPlaying) {
      this.baseAt = targetAt;
      this.startedAt = Date.now();
      this.playing = true;
      if (this.timer === -1) {
        this.timer = setInterval((): void => {
          this.tick();
        }, TICK_MS);
      }
    }
  }

  build() {
    DialogShell({
      title: this.name.length > 0 ? '回放 · ' + this.name : '会话回放',
      panelWidth: 760,
      widthRatio: '96%',
      maxHeightRatio: '88%',
      panelFixedHeight: 560,
      panelBase: COL_PANEL,
      panelDraggable: true,
      dialogOpacity: this.dialogOpacity,
      onClose: (): void => {
        this.stopTimer();
        this.onClose();
      },
      content: (): void => {
        this.body();
      },
    })
  }

  @Builder
  controls() {
    Row({ space: SP_S }) {
      Button(this.playing ? '暂停' : '播放')
        .type(BTN_TYPE)
        .height(28)
        .fontSize(FONT_XS)
        .backgroundColor(COL_ACCENT)
        .fontColor(Color.White)
        .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
        .onClick((): void => {
          if (this.playing) {
            this.pause();
          } else {
            this.play();
          }
        })
      Text(this.clock + ' / ' + (this.timeline !== null ? replayClock(this.timeline.durationMs) : '00:00'))
        .fontSize(FONT_XS)
        .fontColor(COL_FG)
        .width(96)
      ForEach([[1, '1x'], [2, '2x'], [4, '4x'], [0, '最快']], (it: Array<Object>): void => {
        Text(it[1] as string)
          .fontSize(FONT_XS)
          .fontColor(this.speed === (it[0] as number) ? Color.White : COL_FG_DIM)
          .textAlign(TextAlign.Center)
          .height(26)
          .width(40)
          .borderRadius(RAD_XS)
          .backgroundColor(this.speed === (it[0] as number) ? COL_ACCENT : T_BTN_SECONDARY)
          .border({ width: 1, color: COL_BORDER })
          .onClick((): void => {
            this.speed = it[0] as number;
          })
      }, (it: Array<Object>): string => 'sp' + String(it[1]))
      Text(this.showCmds ? '看画面' : '命令(' + (this.timeline !== null
        ? this.timeline.cmdIndexes.length : 0) + ')')
        .fontSize(FONT_XS)
        .fontColor(COL_FG)
        .textAlign(TextAlign.Center)
        .height(26)
        .padding({ left: SP_S, right: SP_S })
        .borderRadius(RAD_XS)
        .backgroundColor(T_BTN_SECONDARY)
        .border({ width: 1, color: COL_BORDER })
        .onClick((): void => {
          this.showCmds = !this.showCmds;
        })
      Button('导出')
        .type(BTN_TYPE)
        .height(26)
        .fontSize(FONT_XS)
        .backgroundColor(T_BTN_SECONDARY)
        .fontColor(COL_GREEN)
        .border({ width: 1, color: COL_BORDER })
        .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
        .onClick((): void => {
          this.onExport();
        })
    }
    .width('100%')
    .alignItems(VerticalAlign.Center)
  }

  @Builder
  body() {
    Column({ space: SP_S }) {
      this.controls()

      Slider({
        value: this.timeline !== null
          ? Math.round(this.timeline.durationMs * this.pos /
            Math.max(1, this.records().length)) : 0,
        min: 0,
        max: this.timeline !== null ? Math.max(1, this.timeline.durationMs) : 1,
        step: 50,
      })
        .width('100%')
        .trackColor('#33FFFFFF')
        .selectedColor(COL_ACCENT)
        .onChange((value: number, mode: SliderChangeMode): void => {
          // 只在松手时重放：拖动过程中重建 VT 会一顿一顿的
          if (mode === SliderChangeMode.End || mode === SliderChangeMode.Click) {
            this.seek(value);
          }
        })

      if (this.showCmds) {
        // 命令列表：跳到某条命令的位置（一眼看出「他是在哪一步开始出问题的」）
        List() {
          ForEach(this.timeline !== null ? this.timeline.cmdIndexes : [], (idx: number): void => {
            ListItem() {
              Row({ space: SP_S }) {
                Text(replayClock(this.timeline !== null
                  ? this.timeline.records[idx].playAt : 0))
                  .fontSize(FONT_XS)
                  .fontColor(COL_FG_DIM)
                  .width(52)
                Text(this.timeline !== null
                  ? this.timeline.records[idx].text.replace(/\n/g, ' ⏎ ')
                  : '')
                  .fontSize(FONT_XS)
                  .fontColor(COL_FG)
                  .layoutWeight(1)
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
              }
              .width('100%')
              .padding({ top: 4, bottom: 4 })
              .onClick((): void => {
                if (this.timeline !== null) {
                  this.seek(this.timeline.records[idx].playAt);
                }
              })
            }
          }, (idx: number): string => 'cmd' + idx.toString())
        }
        .width('100%')
        .layoutWeight(1)
        .scrollBar(BarState.Auto)
        .backgroundColor('#33000000')
        .borderRadius(RAD_XS)
        .padding(SP_S)
      } else {
        // 画面：等宽感的终端文本（保留空格缩进，不做折行美化）
        Scroll() {
          Text(this.screen.length > 0 ? this.screen : '（这一步屏幕上还没有输出）')
            .fontSize(FONT_XS)
            .fontColor(COL_FG)
            .width('100%')
            .textAlign(TextAlign.Start)
        }
        .width('100%')
        .layoutWeight(1)
        .scrollBar(BarState.Auto)
        .backgroundColor('#33000000')
        .borderRadius(RAD_XS)
        .padding(SP_S)
        .align(Alignment.TopStart)
      }

      Text('空闲已压缩：超过 1.2 秒的空档按 0.5 秒播放；跳转会从头重放到该时刻（VT 是流式状态机，无法反向执行）。')
        .fontSize(FONT_XS)
        .fontColor(COL_FG_DIM)
        .width('100%')
    }
    .width('100%')
    .padding({ left: SP_M, right: SP_M, top: SP_M, bottom: SP_M })
    .alignItems(HorizontalAlign.Start)
  }
}
