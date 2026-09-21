// AI 结果面板：展示多轮问答（提问 / 回答 / 思考过程），支持继续追问、复制、插入终端、重新生成。
// 面板只做展示与触发，网络请求与终端写入由父组件（Index.ets）负责。
import { hilog } from '@kit.PerformanceAnalysisKit';
import { T_TEXT_PRIMARY, T_TEXT_SECONDARY, T_TEXT_MUTED, T_BORDER_SUBTLE,
  T_ACCENT, T_DANGER, FONT_XS, RAD_XS, T_BG_ELEVATED, T_TERM_BG,
  BTN_TYPE, DIALOG_BLUR, SP_S, SP_M, SP_XL } from '../model/Theme';
import { AiTurn } from '../model/ai/AiTypes';
import { extractInsertableText, isMultiLineCommand } from '../model/ai/AiClient';
import { DialogShell } from './DialogShell';

// 颜色别名一律以别名导入 token（export let + 实时绑定），随外观主题切换
import { T_TEXT_PRIMARY as COL_FG, T_TEXT_MUTED as COL_FG_DIM,
  T_ACCENT as COL_ACCENT, T_DANGER as COL_RED, T_BG_ELEVATED as COL_PANEL } from '../model/Theme';
import { INPUT_EDGE } from './InputEdge';
// 流式过程中正文最多渲染这么多尾部字符（见 answerForDisplay）。
// ArkUI 的文本测量/断行成本与字符数成正比，且每次增量刷新都会全量重排一次；
// 回答涨到几万字后，单次重排就足以吃掉整帧预算，主线程被占满，整个弹窗
// （含停止生成 / 关闭 / X）都点不动。限制渲染长度后成本有上界，生成结束时
// 再一次性展示完整内容。
const STREAM_TAIL_CHARS: number = 4000;

// 操作按钮参数。
// 这里必须用「对象字面量」而不是几个标量参数：@Builder 按值传参时，参数在
// 构建那一刻就被固化，之后父组件的状态变化不会让 Builder 内部重新求值。
// 之前 label / disabled 都是按值传的，所以 aiBusy 变回 false 之后，
// 「停止生成」四个字一直挂着不变 —— 按钮看着还停在生成态。
// 改成按引用传递（传对象）后，Builder 会随传入的状态一起刷新。
interface AiActionBtnParam {
  label: string;
  primary: boolean;
  disabled: boolean;
  tap: () => void;
}

// 单个问答块的参数。同样走对象字面量：每个刷新周期都是新对象，
// 当前轮（busy=true）的流式增量才能推着它重排。
interface AiTurnBlockParam {
  question: string;
  answer: string;
  reasoning: string;
  error: string;
  busy: boolean;
  index: number;   // 思考过程折叠态的归属索引
}

@Component
export struct AiResultDialog {
  // 必须用 @Prop：无装饰器的普通成员只在创建时赋值一次，父组件把 aiBusy 置回 false、
  // 写入 aiAnswer 时不会同步过来，界面就会永远停在「正在生成…」。
  @Prop title: string = 'AI 助手';
  // 已完成的轮次。只在每轮结束时整体替换一次，流式期间不动 —— 否则每次增量
  // 都要对整段会话做一次深拷贝，长会话下比正文重排更贵。
  @Prop turns: AiTurn[] = [];
  @Prop @Watch('onTurnChanged') question: string = '';
  @Prop @Watch('onTurnChanged') answer: string = '';
  @Prop reasoning: string = '';
  @Prop error: string = '';
  @Prop modelLabel: string = '';
  @Prop busy: boolean = false;
  // 首轮将附带的终端选中行数（0 表示无）
  @Prop contextLines: number = 0;
  @Link dialogOpacity: number;
  onClose: () => void = (): void => {};
  onInsert: (text: string) => void = (_t: string): void => {};
  onRegenerate: () => void = (): void => {};
  onCopy: (text: string) => void = (_t: string): void => {};
  onStop: () => void = (): void => {};
  onAsk: (question: string) => void = (_q: string): void => {};

  // 追问输入框内容（$$ 双向绑定）
  @State draft: string = '';
  // 思考过程折叠态：同一时刻最多展开一个（手风琴），-1 表示全部收起。
  // 全部展开既遮挡正文，也让多段超长文本同时参与重排。
  @State openReasoning: number = -1;
  private scrollPending: boolean = false;
  private scroller: Scroller = new Scroller();
  // extractInsertableText 的解析成本随文本增大，按内容缓存一次
  private insertCacheKey: string = '';
  private insertCache: string = '';

  // 流式追加时自动跟到底部；生成结束后不再打扰，方便用户往上翻看。
  // scrollPending 用于合并请求：上一次滚动还没落地时不再排队新的滚动。
  onTurnChanged(): void {
    if (!this.busy) {
      return;
    }
    if (this.scrollPending) {
      return;
    }
    this.scrollPending = true;
    setTimeout((): void => {
      this.scrollPending = false;
      this.scroller.scrollEdge(Edge.Bottom);
    }, 0);
  }

  // 插入终端的内容：优先代码块，避免把整段解释敲进 shell
  private insertable(): string {
    if (this.insertCacheKey !== this.answer) {
      this.insertCacheKey = this.answer;
      this.insertCache = extractInsertableText(this.answer);
    }
    return this.insertCache;
  }

  // 流式过程中只渲染尾部片段，把单次重排成本钉在上界内（见 STREAM_TAIL_CHARS）。
  // 生成结束后 busy 归 false，这里自动切回完整文本。正文与思考过程共用。
  private clipStream(text: string, busy: boolean): string {
    if (!busy || text.length <= STREAM_TAIL_CHARS) {
      return text;
    }
    return text.substring(text.length - STREAM_TAIL_CHARS);
  }

  // 流式期间前面被折叠掉的字数（0 表示没有折叠）
  private foldedChars(text: string, busy: boolean): number {
    if (!busy || text.length <= STREAM_TAIL_CHARS) {
      return 0;
    }
    return text.length - STREAM_TAIL_CHARS;
  }

  private canSend(): boolean {
    return !this.busy && this.draft.trim().length > 0;
  }

  private submit(): void {
    hilog.info(0x0000, 'aidlg', '[AIQ] submit busy=%{public}s draftLen=%{public}d', this.busy, this.draft.length);
    if (this.busy) {
      hilog.info(0x0000, 'aidlg', '[AIQ] submit DROP busy=true');
      return;
    }
    const q = this.draft.trim();
    if (q.length === 0) {
      hilog.info(0x0000, 'aidlg', '[AIQ] submit DROP empty');
      return;
    }
    this.draft = '';
    this.onAsk(q);
  }

  aboutToAppear(): void {
    hilog.info(0x0000, 'aidlg', '[AIQ] dialog aboutToAppear');
  }

  aboutToDisappear(): void {
    hilog.info(0x0000, 'aidlg', '[AIQ] dialog aboutToDisappear');
  }

  @Builder
  actionButton(p: AiActionBtnParam) {
    Button(p.label)
      .type(BTN_TYPE)
      .layoutWeight(1)
      .height(32)
      .fontSize(FONT_XS)
      .backgroundColor(p.primary ? COL_ACCENT : T_BG_ELEVATED)
      .fontColor(p.primary ? Color.White : COL_FG)
      .opacity(p.disabled ? 0.45 : 1)
      .enabled(!p.disabled)
      .onClick((): void => {
        if (!p.disabled) {
          p.tap();
        }
      })
  }

  // 一个问答块：提问 + 思考过程（折叠）+ 错误 + 回答
  @Builder
  turnBlock(p: AiTurnBlockParam) {
    Column({ space: SP_M }) {
      // ── 提问 ────────────────────────────────────────────────
      Text(p.question)
        .fontSize(FONT_XS)
        .fontColor(T_TEXT_SECONDARY)
        .width('100%')
        .maxLines(6)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .padding(SP_S)
        .borderRadius(RAD_XS)
        .backgroundColor(T_TERM_BG)
        .border({ width: 1, color: T_BORDER_SUBTLE })

      // ── 思考过程（推理模型）：默认折叠 ──────────────────────
      if (p.reasoning.length > 0) {
        Column() {
          Row({ space: SP_S }) {
            Text(this.openReasoning === p.index ? '▾' : '▸')
              .fontSize(FONT_XS)
              .fontColor(COL_FG_DIM)
            Text(p.busy && p.answer.length === 0 ? '思考中…' : '思考过程')
              .fontSize(FONT_XS)
              .fontColor(COL_FG_DIM)
              .layoutWeight(1)
            Text(this.openReasoning === p.index ? '收起' : '展开')
              .fontSize(FONT_XS)
              .fontColor(COL_ACCENT)
          }
          .width('100%')
          .padding({ top: SP_S, bottom: SP_S })
          .onClick((): void => {
            this.openReasoning = this.openReasoning === p.index ? -1 : p.index;
          })

          if (this.openReasoning === p.index) {
            Text(this.clipStream(p.reasoning, p.busy))
              .fontSize(FONT_XS)
              .fontColor(COL_FG_DIM)
              .width('100%')
              .padding(SP_S)
              .borderRadius(RAD_XS)
              .backgroundColor(T_TERM_BG)
              .border({ width: 1, color: T_BORDER_SUBTLE })
              .copyOption(p.busy ? CopyOptions.None : CopyOptions.LocalDevice)
          }
        }
        .width('100%')
      }

      if (p.error.length > 0) {
        Text(p.error)
          .fontSize(FONT_XS)
          .fontColor(COL_RED)
          .width('100%')
      }
      if (p.answer.length > 0) {
        if (this.foldedChars(p.answer, p.busy) > 0) {
          Text('…已折叠前 ' + this.foldedChars(p.answer, p.busy) + ' 字，生成结束后展示完整回答')
            .fontSize(FONT_XS)
            .fontColor(COL_FG_DIM)
            .width('100%')
        }
        Text(this.clipStream(p.answer, p.busy))
          .fontSize(FONT_XS)
          .fontColor(COL_FG)
          .width('100%')
          // 流式期间关掉长按选择：开启后 Text 要为整段正文维护选区模型，
          // 每次增量刷新重建一次，代价随文本长度增长。生成结束后再打开。
          .copyOption(p.busy ? CopyOptions.None : CopyOptions.LocalDevice)
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  build() {
    DialogShell({
      title: this.title,
      panelWidth: 560,
      widthRatio: '92%',
      panelFixedHeight: '76%',
      panelBase: COL_PANEL,
      // 标题栏拖动（原组件自持的 offX/offY + PanGesture 收进外壳）
      panelDraggable: true,
      // 流式期间关掉背景模糊：backdropBlur 要对整块弹窗背后的内容做高斯采样，
      // 而流式刷新会让这块区域持续重绘，等于每次刷新都重算一遍全屏模糊。
      // 面板本身已经是带透明度的底色，关掉后观感差异很小。
      panelBlurAmount: this.busy ? 0 : DIALOG_BLUR,
      dialogOpacity: this.dialogOpacity,
      // 原实现点蒙层即关闭
      maskClosable: true,
      onClose: (): void => {
        hilog.info(0x0000, 'aidlg', '[AIQ] dialog close');
        this.onClose();
      },
      headerExtra: (): void => {
        this.HeaderExtra();
      },
      content: (): void => {
        this.body();
      },
    })
  }

  // 标题栏右侧：当前模型标签
  @Builder
  HeaderExtra() {
    if (this.modelLabel.length > 0) {
      Text(this.modelLabel)
        .fontSize(FONT_XS)
        .fontColor(COL_FG_DIM)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .constraintSize({ maxWidth: 160 })
    }
  }

  @Builder
  body() {
    Column({ space: SP_M }) {
        // ── 会话区（历史轮次 + 当前轮）───────────────────────────
        Scroll(this.scroller) {
          Column({ space: SP_XL }) {
            // 历史轮次不参与流式刷新，只在每轮结束时整体替换一次；
            // key 里带上折叠索引，切换展开态时才会重建对应块。
            ForEach(this.turns, (t: AiTurn, i: number) => {
              this.turnBlock({
                question: t.question,
                answer: t.answer,
                reasoning: t.reasoning,
                error: t.error,
                busy: false,
                index: i,
              })
            }, (_t: AiTurn, i: number): string => i + ':' + this.openReasoning)

            // 当前轮：流式内容只在这里变化
            if (this.question.length > 0) {
              this.turnBlock({
                question: this.question,
                answer: this.answer,
                reasoning: this.reasoning,
                error: this.error,
                busy: this.busy,
                index: this.turns.length,
              })
            }

            if (this.busy) {
              Row({ space: SP_S }) {
                LoadingProgress()
                  .width(18)
                  .height(18)
                  .color(COL_ACCENT)
                Text(this.answer.length > 0 ? '仍在生成…' : '正在生成…')
                  .fontSize(FONT_XS)
                  .fontColor(T_TEXT_SECONDARY)
              }
              .width('100%')
              .padding({ top: SP_M, bottom: SP_M })
            }

            if (this.turns.length === 0 && this.question.length === 0 && !this.busy) {
              Column({ space: SP_S }) {
                Text('直接提问，或从终端右键菜单选择预设动作。')
                  .fontSize(FONT_XS)
                  .fontColor(T_TEXT_SECONDARY)
                  .width('100%')
                Text('后续追问会连同前面的问答一起发给模型。')
                  .fontSize(FONT_XS)
                  .fontColor(COL_FG_DIM)
                  .width('100%')
              }
              .width('100%')
              .alignItems(HorizontalAlign.Start)
            }
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
        }
        .width('100%')
        .layoutWeight(1)
        .align(Alignment.Top)
        .scrollBar(BarState.Auto)

        // ── 追问输入区 ──────────────────────────────────────────
        Row({ space: SP_S }) {
          TextInput({ text: $$this.draft, placeholder: this.busy ? '生成中，请稍候…' : '输入问题，回车发送' })
            .onChange((v: string): void => {
              hilog.info(0x0000, 'aidlg', '[AIQ] onChange vLen=%{public}d draftLen=%{public}d busy=%{public}s enabled=%{public}s',
                v.length, this.draft.length, this.busy, !this.busy);
            })
            .enabled(!this.busy)
            .height(34)
            .fontSize(FONT_XS)
            .borderRadius(RAD_XS)
            .backgroundColor(T_TERM_BG)
            .attributeModifier(INPUT_EDGE)
            .fontColor(COL_FG)
            .placeholderColor(COL_FG_DIM)
            .enterKeyType(EnterKeyType.Send)
            .layoutWeight(1)
            .onSubmit((): void => {
              this.submit();
            })
          Button('发送')
            .type(BTN_TYPE)
            .height(34)
            .fontSize(FONT_XS)
            .padding({ left: SP_XL, right: SP_XL })
            .backgroundColor(COL_ACCENT)
            .fontColor(Color.White)
            .opacity(this.canSend() ? 1 : 0.45)
            .enabled(this.canSend())
            .onClick((): void => {
              this.submit();
            })
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)

        if (this.contextLines > 0 && this.turns.length === 0 && this.question.length === 0) {
          Text('首轮将附带 ' + this.contextLines + ' 行终端选中内容')
            .fontSize(FONT_XS)
            .fontColor(COL_FG_DIM)
            .width('100%')
        }

        // ── 操作区 ──────────────────────────────────────────────
        Row({ space: SP_S }) {
          this.actionButton({
            label: '复制',
            primary: false,
            disabled: this.busy || this.answer.length === 0,
            tap: (): void => {
              this.onCopy(this.answer);
            }
          })
          this.actionButton({
            label: '插入终端',
            primary: false,
            disabled: this.busy || this.answer.length === 0,
            tap: (): void => {
              this.onInsert(this.insertable());
            }
          })
          // 生成中变为「停止生成」，用于中断正在进行的流式请求
          this.actionButton({
            label: this.busy ? '停止生成' : '重新生成',
            primary: false,
            disabled: !this.busy && this.question.length === 0,
            tap: (): void => {
              if (this.busy) {
                this.onStop();
              } else {
                this.onRegenerate();
              }
            }
          })
          this.actionButton({
            label: '关闭',
            primary: true,
            disabled: false,
            tap: (): void => {
              this.onClose();
            }
          })
        }
        .width('100%')

        if (!this.busy && this.answer.length > 0 && isMultiLineCommand(this.insertable())) {
          Text('提示：「插入终端」将写入上面的多行内容，请确认后再回车执行。')
            .fontSize(FONT_XS)
            .fontColor(COL_FG_DIM)
            .width('100%')
        }
      }
      .width('100%')
      .padding(SP_XL)
  }
}
