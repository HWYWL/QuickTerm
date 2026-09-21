// 左侧功能栏「AI」页：在侧栏里直接与模型对话的聊天面板。
//
// 定位：纯展示 + 收集输入。网络请求、上下文拼装、剪贴板、落盘都由父组件
//      （Index.ets）负责，所以这里与终端右键菜单的「AI 问答」共用同一份会话状态
//      —— 两处看到的是同一段对话，切换侧栏分页再回来也不会丢内容。
// 未就绪（未启用 / 服务商与 Key 没配全）时不隐藏面板，而是给出原因和「打开设置」
//      入口，避免点了图标什么都没有、用户不知道下一步该做什么。
// 性能约束与 AiResultDialog 同源：
//   1) 流式期间只渲染回答的尾部片段 —— Text 的断行成本与字符数成正比，
//      每次增量都全量重排会把主线程占满，整个面板（含输入框、停止）都点不动；
//   2) 历史轮次以 @Prop 整体替换，流式增量只推动「当前轮」这一个块重排。
import { T_BG_ELEVATED, T_BG_PANEL, T_BORDER_SUBTLE, T_TEXT_PRIMARY, T_TEXT_SECONDARY,
  T_TEXT_MUTED, T_ACCENT, T_DANGER, T_TERM_BG, FONT_XS, RAD_XS, SP_XS, SP_S, SP_M, SP_L } from '../model/Theme';
import { AiTurn } from '../model/ai/AiTypes';

// 颜色别名一律以别名导入 token（export let + 实时绑定），随外观主题切换；
// 本地 `const COL_X = T_X` 是模块加载时快照，切主题不会跟着变。
import { T_TEXT_PRIMARY as COL_FG, T_TEXT_SECONDARY as COL_FG_SECONDARY,
  T_TEXT_MUTED as COL_FG_DIM, T_ACCENT as COL_ACCENT, T_DANGER as COL_RED,
  T_BG_PANEL as COL_PANEL } from '../model/Theme';
import { INPUT_EDGE } from './InputEdge';

// 流式过程中最多渲染的尾部字符数（见文件头第 1 条）
const STREAM_TAIL_CHARS: number = 3000;

// 单个问答块的参数。必须用对象字面量而不是若干个标量：@Builder 按值传参时，
// 参数在构建那一刻就被固化，之后父组件（本组件）的状态变化不会让它重新求值，
// 流式增量就推不动这块重排了。
interface AiChatTurnParam {
  question: string;
  answer: string;
  reasoning: string;
  error: string;
  busy: boolean;
  incomplete: boolean;
  index: number;   // 思考过程折叠态的归属索引
}

// 底部文字动作的参数。同样是对象字面量而不是若干个标量：传标量时
// 「停止生成 / 重新生成」的文案和可点状态会卡在首次构建那一刻，
// 生成结束之后按钮仍然显示「停止生成」，看起来像还在生成。
interface AiChatActionParam {
  label: string;
  enabled: boolean;
  color: string;
  tap: () => void;
}

@Component
export struct AiChatPanel {
  // 已完成的轮次。只在每轮结束时整体替换一次，流式期间不动。
  @Prop turns: AiTurn[] = [];
  // 当前轮：流式期间只有这几个字段在变
  @Prop @Watch('onStreamChanged') question: string = '';
  @Prop @Watch('onStreamChanged') answer: string = '';
  @Prop reasoning: string = '';
  @Prop error: string = '';
  @Prop busy: boolean = false;
  // 当前生效的服务商 · 模型（未配置时为空）
  @Prop modelLabel: string = '';
  // 是否具备对话条件（已启用 + 服务商 / 模型 / Key 完整）
  @Prop ready: boolean = false;
  // 未就绪的原因（ready=false 时展示）
  @Prop hint: string = '';
  // 首轮将附带的终端选中行数（0 表示无）
  @Prop contextLines: number = 0;

  onAsk: (question: string) => void = (_q: string): void => {};
  onStop: () => void = (): void => {};
  onRegenerate: () => void = (): void => {};
  onClear: () => void = (): void => {};
  onSettings: () => void = (): void => {};
  // 回答中识别出的绝对路径被点击：由父组件切到 SFTP 页定位
  onOpenPath: (p: string) => void = (_p: string): void => {};

  // 输入框内容（$$ 双向绑定），回车或点发送提交
  @State draft: string = '';
  // 思考过程折叠态：同一时刻最多展开一个（手风琴），-1 表示全部收起
  @State openReasoning: number = -1;
  private scrollPending: boolean = false;
  private scroller: Scroller = new Scroller();

  // 流式追加时自动跟到底部。scrollPending 合并请求：上一次滚动还没落地时不再排队。
  onStreamChanged(): void {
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

  private canSend(): boolean {
    return this.ready && !this.busy && this.draft.trim().length > 0;
  }

  private submit(): void {
    if (!this.canSend()) {
      return;
    }
    const q = this.draft.trim();
    this.draft = '';
    this.onAsk(q);
  }

  // 流式期间只渲染尾部片段，把单次重排成本钉在上界内；生成结束后自动切回全文
  private clipStream(text: string, busy: boolean): string {
    if (!busy || text.length <= STREAM_TAIL_CHARS) {
      return text;
    }
    return text.substring(text.length - STREAM_TAIL_CHARS);
  }

  private foldedChars(text: string, busy: boolean): number {
    if (!busy || text.length <= STREAM_TAIL_CHARS) {
      return 0;
    }
    return text.length - STREAM_TAIL_CHARS;
  }

  @Builder
  textAction(a: AiChatActionParam) {
    Text(a.label)
      .fontSize(FONT_XS)
      .fontColor(a.enabled ? a.color : COL_FG_DIM)
      .opacity(a.enabled ? 1 : 0.5)
      .flexShrink(0)
      .padding({ left: SP_XS, right: SP_XS, top: 2, bottom: 2 })
      .onClick((): void => {
        if (a.enabled) {
          a.tap();
        }
      })
  }

  // 从回答里提取绝对路径（去重、最多 5 个），逐个渲染成可点的路径 chip
  private extractPaths(text: string): string[] {
    const out: string[] = [];
    // 路径特征：以 / 开头，后接常见路径字符；前面必须是分隔或行首，避免吃进 URL 路径部分
    const re = /(?:^|[\s(`"'<>[])(\/[A-Za-z0-9._\-\/+@]{2,})/g;
    let m: RegExpExecArray | null = re.exec(text);
    while (m !== null && out.length < 5) {
      let p = m[1].replace(/[.,;:)\]]+$/, '');
      // 去掉尾部被误吞的行内代码标记
      p = p.replace(/`+$/, '');
      if (p.length >= 4 && out.indexOf(p) < 0) {
        out.push(p);
      }
      m = re.exec(text);
    }
    return out;
  }

  @Builder
  pathChips(answer: string) {
    ForEach(this.extractPaths(answer), (p: string) => {
      Row({ space: SP_XS }) {
        Text('📁')
          .fontSize(FONT_XS)
        Text(p)
          .fontSize(FONT_XS)
          .fontColor(COL_ACCENT)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)
      }
      .width('100%')
      .padding({ left: SP_S, right: SP_S, top: 4, bottom: 4 })
      .borderRadius(RAD_XS)
      .backgroundColor(COL_PANEL)
      .border({ width: 1, color: T_BORDER_SUBTLE })
      .onClick((): void => {
        this.onOpenPath(p);
      })
    }, (p: string): string => p)
  }

  // 一个问答块：提问 + 思考过程（折叠）+ 错误 + 回答
  @Builder
  turnBlock(p: AiChatTurnParam) {
    Column({ space: SP_XS }) {
      // ── 提问 ────────────────────────────────────────────────
      Text(p.question)
        .fontSize(FONT_XS)
        .fontColor(COL_FG_SECONDARY)
        .width('100%')
        .maxLines(6)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .padding(SP_S)
        .borderRadius(RAD_XS)
        .backgroundColor(T_BG_ELEVATED)

      // ── 思考过程（推理模型）：默认折叠 ──────────────────────
      if (p.reasoning.length > 0) {
        Column() {
          Row({ space: SP_XS }) {
            Text(this.openReasoning === p.index ? '▾' : '▸')
              .fontSize(FONT_XS)
              .fontColor(COL_FG_DIM)
            Text(p.busy && p.answer.length === 0 ? '思考中…' : '思考过程')
              .fontSize(FONT_XS)
              .fontColor(COL_FG_DIM)
              .layoutWeight(1)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
            Text(this.openReasoning === p.index ? '收起' : '展开')
              .fontSize(FONT_XS)
              .fontColor(COL_ACCENT)
          }
          .width('100%')
          .padding({ top: 3, bottom: 3 })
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
          Text('…已折叠前 ' + this.foldedChars(p.answer, p.busy) + ' 字，结束后展示完整回答')
            .fontSize(FONT_XS)
            .fontColor(COL_FG_DIM)
            .width('100%')
        }
        Text(this.clipStream(p.answer, p.busy))
          .fontSize(FONT_XS)
          .fontColor(COL_FG)
          .width('100%')
          .padding(SP_S)
          .borderRadius(RAD_XS)
          .backgroundColor(T_TERM_BG)
          // 流式期间关掉长按选择：开启后 Text 要为整段正文维护选区模型，
          // 每次增量刷新重建一次，代价随文本长度增长。生成结束后再打开。
          .copyOption(p.busy ? CopyOptions.None : CopyOptions.LocalDevice)
        // 回答里出现的绝对路径：点一下切到 SFTP 页定位（生成结束后才展示，避免流式抖动）
        if (!p.busy) {
          this.pathChips(p.answer)
        }
      }

      if (p.incomplete && !p.busy) {
        Text('（本轮已中断，不会作为上下文继续追问）')
          .fontSize(FONT_XS)
          .fontColor(COL_FG_DIM)
          .width('100%')
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  header() {
    Row({ space: SP_S }) {
      Text('AI 对话')
        .fontSize(FONT_XS)
        .fontColor(COL_FG)
        .flexShrink(0)
      // 当前模型：侧栏很窄，标题与「设置」都固定宽度，只让它吃剩余空间并省略
      Text(this.modelLabel.length > 0 ? this.modelLabel : '未配置模型')
        .fontSize(FONT_XS)
        .fontColor(COL_FG_DIM)
        .layoutWeight(1)
        .maxLines(1)
        .textAlign(TextAlign.End)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
      Text('设置')
        .fontSize(FONT_XS)
        .fontColor(COL_FG_DIM)
        .flexShrink(0)
        .padding({ left: SP_XS, right: SP_XS, top: 2, bottom: 2 })
        .onClick((): void => {
          this.onSettings();
        })
    }
    .width('100%')
    .height(36)
    .padding({ left: SP_M, right: SP_S })
    .alignItems(VerticalAlign.Center)
    .border({ width: { bottom: 1 }, color: T_BORDER_SUBTLE })
  }

  // 会话区为空时的引导：未就绪给原因 + 设置入口，已就绪给用法说明
  @Builder
  emptyState() {
    Column({ space: SP_S }) {
      if (!this.ready) {
        Text(this.hint.length > 0 ? this.hint : 'AI 助手尚未配置')
          .fontSize(FONT_XS)
          .fontColor(COL_FG_SECONDARY)
          .width('100%')
        Text('打开设置')
          .fontSize(FONT_XS)
          .fontColor(Color.White)
          .height(28)
          .padding({ left: SP_L, right: SP_L })
          .borderRadius(RAD_XS)
          .backgroundColor(COL_ACCENT)
          .onClick((): void => {
            this.onSettings();
          })
      } else {
        Text('直接输入问题开始对话。')
          .fontSize(FONT_XS)
          .fontColor(COL_FG_SECONDARY)
          .width('100%')
        Text('后续追问会连同前面的问答一起发给模型。')
          .fontSize(FONT_XS)
          .fontColor(COL_FG_DIM)
          .width('100%')
        if (this.contextLines > 0) {
          Text('首轮将附带 ' + this.contextLines + ' 行终端选中内容')
            .fontSize(FONT_XS)
            .fontColor(COL_FG_DIM)
            .width('100%')
        }
      }
    }
    .width('100%')
    .padding(SP_M)
    .borderRadius(RAD_XS)
    .backgroundColor(COL_PANEL)
    .alignItems(HorizontalAlign.Start)
  }

  build() {
    Column() {
      this.header()

      // ── 会话区（历史轮次 + 当前轮）───────────────────────────
      Scroll(this.scroller) {
        Column({ space: SP_M }) {
          if (this.turns.length === 0 && this.question.length === 0 && !this.busy) {
            this.emptyState()
          }

          // 历史轮次不参与流式刷新；key 里带上折叠索引，切换展开态才会重建对应块
          ForEach(this.turns, (t: AiTurn, i: number) => {
            this.turnBlock({
              question: t.question,
              answer: t.answer,
              reasoning: t.reasoning,
              error: t.error,
              busy: false,
              incomplete: t.incomplete,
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
              incomplete: false,
              index: this.turns.length,
            })
          }

          if (this.busy) {
            Row({ space: SP_S }) {
              LoadingProgress()
                .width(16)
                .height(16)
                .color(COL_ACCENT)
              Text(this.answer.length > 0 ? '仍在生成…' : '正在生成…')
                .fontSize(FONT_XS)
                .fontColor(COL_FG_SECONDARY)
                .layoutWeight(1)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
            }
            .width('100%')
          }
        }
        .width('100%')
        .padding({ left: SP_M, right: SP_M, top: SP_M, bottom: SP_M })
        .alignItems(HorizontalAlign.Start)
      }
      .width('100%')
      .layoutWeight(1)
      .align(Alignment.Top)
      .scrollBar(BarState.Auto)

      // ── 输入区 + 操作 ───────────────────────────────────────
      Column({ space: SP_XS }) {
        Row({ space: SP_S }) {
          // $$ 双向绑定：文本由组件自身维护，避免逐字符回写触发重建（中文组合输入会失焦）
          TextInput({ text: $$this.draft, placeholder: this.busy ? '生成中，可先停止' : '输入问题，回车发送' })
            .enabled(this.ready && !this.busy)
            .height(34)
            .fontSize(FONT_XS)
            .borderRadius(RAD_XS)
            .backgroundColor(T_BG_ELEVATED)
            .attributeModifier(INPUT_EDGE)
            .fontColor(COL_FG)
            .placeholderColor(COL_FG_DIM)
            .enterKeyType(EnterKeyType.Send)
            .layoutWeight(1)
            .onSubmit((): void => {
              this.submit();
            })
          // 生成中变「停止」：侧栏里也要能中断流式请求（键盘/触屏都够得着）
          Text(this.busy ? '停止' : '发送')
            .fontSize(FONT_XS)
            .fontColor(this.busy || this.canSend() ? Color.White : COL_FG_DIM)
            .height(34)
            .padding({ left: SP_M, right: SP_M })
            .borderRadius(RAD_XS)
            .backgroundColor(this.busy || this.canSend() ? COL_ACCENT : T_BG_ELEVATED)
            .textAlign(TextAlign.Center)
            .onClick((): void => {
              if (this.busy) {
                this.onStop();
              } else {
                this.submit();
              }
            })
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)

        // 没有会话时不占位：侧栏本来就窄，空行会把输入框往上顶、把「新对话」挤成竖排
        if (this.turns.length > 0 || this.question.length > 0) {
          Row({ space: SP_L }) {
            this.textAction({
              label: '新对话',
              enabled: true,
              color: COL_FG_SECONDARY,
              tap: (): void => {
                this.onClear();
              },
            })
            this.textAction({
              label: this.busy ? '停止生成' : '重新生成',
              enabled: this.busy || this.question.length > 0,
              color: COL_FG_SECONDARY,
              tap: (): void => {
                if (this.busy) {
                  this.onStop();
                } else {
                  this.onRegenerate();
                }
              },
            })
            Blank()
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)
        }
      }
      .width('100%')
      .padding({ left: SP_M, right: SP_M, top: SP_S, bottom: SP_S })
      .border({ width: { top: 1 }, color: T_BORDER_SUBTLE })
    }
    .width('100%')
    .height('100%')
  }
}
