// 进程详情 / 操作弹窗（由监控栏的进程行点击唤起）
//
// 为什么不是进程行上的 bindMenu：进程行是 @ObjectLink 组件，监控每 3s 一轮回写数据
// 就会重绘本行，而重绘会重新挂载挂在该行上的 bindMenu —— 菜单刚展开就被刷新抹掉，
// 用户根本来不及点。弹窗挂在页面浮层（Index 根 Stack）里，与进程列表的刷新彻底解耦；
// 顺带还能把完整命令行铺开放下（行内只有单行，超长会被省略号截断）。
//
// 动作一律用已解析出的数字 PID 现场拼装命令，界面上没有任何自由输入能进到这里；
// 执行结果经 quick-exec 事件回到 Index 再写回 tab，本组件只负责发起与展示。
//
// P2：外壳交给 DialogShell。原实现的蒙层 Column 没设 backgroundColor，背后终端
// 完全不压暗；标题栏关闭按钮是裸 SymbolGlyph(24×24)，没有热区与点击反馈。二者一并修掉。
import { pasteboard } from '@kit.BasicServicesKit';
import { promptAction } from '@kit.ArkUI';
import testNapi from 'libquick.so';
import { TermTab, ProcRow, CausalityNode, CausalityWarning } from '../model/TermTab';
import { T_TEXT_PRIMARY, T_TEXT_MUTED, T_TEXT_SECONDARY, T_BORDER_SUBTLE,
  T_SUCCESS, T_DANGER, T_ACCENT, T_WARNING, FONT_XS, RAD_XS, T_BG_ELEVATED,
  T_BTN_SECONDARY, BTN_TYPE, withAlpha, SP_M, SP_S, SP_XS } from '../model/Theme';
import { DialogShell } from './DialogShell';

// 颜色别名一律以别名导入 token（export let + 实时绑定），随外观主题切换
import { T_TEXT_PRIMARY as COL_FG, T_TEXT_MUTED as COL_FG_DIM,
  T_BORDER_SUBTLE as COL_BORDER, T_BG_ELEVATED as COL_PANEL } from '../model/Theme';

// 结果回执的兜底解锁时长（ms）：远端掉线时可能收不到 quick-exec，
// 别让界面永远停在「执行中」，与 Index 中 execBusy 的处理保持一致。
const EXEC_FALLBACK_MS = 15000;

// 内容区最大高度：命令行与 ss 回执都可能很长，超出部分交给内部 Scroll
const BODY_MAX_H = 440;

// 面板宽度上限（vp）与原实现一致：比例宽 + 数值封顶
const PANEL_MAX_W = 520;

@Component
export struct ProcActionDialog {
  @ObjectLink row: ProcRow;
  @ObjectLink tab: TermTab;
  // 标题栏主机名后缀（父组件由 activeTab 计算后传入）
  host: string = '';
  // 卡片标题底色由外壳经 withAlpha 按本值合成，故改单向传值（原为 @Link）
  @Prop dialogOpacity: number = 30;
  @StorageProp('dialogPanel') dialogPanel: string = COL_PANEL;
  onClose: () => void = (): void => {};

  // 动作 → 远端命令；返回空串表示 PID 非法
  private buildCmd(action: string): string {
    const pid = parseInt(this.row.pid);
    if (isNaN(pid) || pid <= 0) {
      return '';
    }
    if (action === 'term') {
      return 'kill -TERM ' + pid;
    }
    if (action === 'kill') {
      return 'kill -KILL ' + pid;
    }
    if (action === 'nice') {
      return 'renice 10 -p ' + pid;
    }
    if (action === 'ports') {
      // ss 优先，busybox/老系统回退 netstat；两者都没有时明确告知，而不是静默空结果
      return '(ss -tulpn 2>/dev/null || netstat -tulpn 2>/dev/null) | grep -w "pid=' + pid
        + '" || echo "(未发现该进程占用的监听端口，或远端缺少 ss/netstat)"';
    }
    return '';
  }

  private runAction(action: string, title: string): void {
    const cmd = this.buildCmd(action);
    if (cmd === '') {
      this.getUIContext().getPromptAction().showToast({ message: '无效的 PID' });
      return;
    }
    if (this.tab.sessionId.length === 0) {
      this.getUIContext().getPromptAction().showToast({ message: '会话未连接' });
      return;
    }
    if (this.tab.execBusy) {
      this.getUIContext().getPromptAction().showToast({ message: '上一条命令还在执行' });
      return;
    }
    this.tab.execTitle = title + ' · ' + this.row.command;
    this.tab.execOut = '执行中...';
    this.tab.execOk = true;
    this.tab.execBusy = true;
    // 查端口不改进程状态，不参与「成功后摘除列表行」
    this.tab.execPid = action === 'ports' ? '' : this.row.pid;
    setTimeout((): void => {
      this.tab.execBusy = false;
    }, EXEC_FALLBACK_MS);
    testNapi.quickExecCommand(this.tab.sessionId, cmd);
  }

  // 危险操作二次确认（kill 会立刻中断远端的服务进程）
  private confirmAction(action: string, title: string, message: string): void {
    this.getUIContext().getPromptAction().showDialog({
      title: title,
      message: message,
      buttons: [
        { text: '取消', color: T_TEXT_SECONDARY },
        { text: '确认', color: T_DANGER }
      ]
    }).then((res: promptAction.ShowDialogSuccessResponse): void => {
      if (res.index === 1) {
        this.runAction(action, title);
      }
    }).catch((): void => {
    });
  }

  private copyCommand(): void {
    const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN,
      this.row.pid + ' ' + this.row.command);
    pasteboard.getSystemPasteboard().setData(data);
    this.getUIContext().getPromptAction().showToast({ message: '已复制' });
  }

  // 卡片标题栏（与系统信息弹窗同款：底色随弹窗透明度、下边细线）
  @Builder
  procCardHead(title: string) {
    Text(title)
      .fontSize(FONT_XS)
      .fontWeight(FontWeight.Bold)
      .fontColor(COL_FG)
      .width('100%')
      .padding({ left: SP_M, right: SP_M, top: SP_S, bottom: SP_S })
      .backgroundColor(withAlpha(this.dialogPanel, this.dialogOpacity))
      .border({ width: { bottom: 1 }, color: COL_BORDER })
  }

  // 键值行：灰色标签 + 白色值
  @Builder
  procKvRow(k: string, v: string) {
    Row() {
      Text(k)
        .fontSize(FONT_XS)
        .fontColor(COL_FG_DIM)
        .width(52)
      Text(v)
        .fontSize(FONT_XS)
        .fontColor(COL_FG)
        .layoutWeight(1)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    .width('100%')
    .padding({ left: SP_M, right: SP_M, top: 5, bottom: 5 })
    .alignItems(VerticalAlign.Center)
  }

  // ── 因果链（进程溯源）────────────────────────────────────────────────
  // 数据由 Index 在打开本弹窗时一次性拉取（quick-causality 事件），本组件只读不请求。
  // 未采集 / 采集中 / 失败一律走下面这几个取值函数，避免 null 参与渲染表达式。
  private chainNodes(): CausalityNode[] {
    return this.tab.causality === null ? [] : this.tab.causality.nodes;
  }

  private chainWarnings(): CausalityWarning[] {
    return this.tab.causality === null ? [] : this.tab.causality.warnings;
  }

  private chainHint(): string {
    if (this.tab.causalityQuerying) {
      return '正在回溯父进程（读取远端 /proc）…';
    }
    if (this.tab.causality === null) {
      return '未发起溯源：会话未连接或进程号不可用';
    }
    if (!this.tab.causality.found) {
      return this.tab.causality.reason;
    }
    return '';
  }

  private chainLoaded(): boolean {
    return this.tab.causality !== null && this.tab.causality.found;
  }

  private chainCwd(): string {
    return this.tab.causality === null ? '' : this.tab.causality.cwd;
  }

  private chainExe(): string {
    return this.tab.causality === null ? '' : this.tab.causality.exe;
  }

  // 告警配色：危险红 / 提示黄 / 其余用次级文字色
  private warnColor(level: string): string {
    if (level === 'danger') {
      return T_DANGER;
    }
    if (level === 'warn') {
      return T_WARNING;
    }
    return T_TEXT_SECONDARY;
  }

  // 链上单个节点：自上而下由「最早出现的祖先」到「目标」，靠左侧缩进体现层级
  @Builder
  chainRow(n: CausalityNode, depth: number) {
    Column() {
      Row() {
        Text(n.is_target ? '▸' : '•')
          .fontSize(FONT_XS)
          .fontColor(n.is_target ? T_ACCENT : COL_FG_DIM)
          .width(12)
        Text(n.pid.toString())
          .fontSize(FONT_XS)
          .fontWeight(FontWeight.Bold)
          .fontColor(n.is_target ? T_ACCENT : COL_FG)
        Text(n.kind_text)
          .fontSize(FONT_XS)
          .fontColor(COL_FG_DIM)
          .margin({ left: SP_XS })
        Blank()
        Text(n.state_text)
          .fontSize(FONT_XS)
          .fontColor(COL_FG_DIM)
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      Text(n.command)
        .fontSize(FONT_XS)
        .fontColor(COL_FG)
        .maxLines(2)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .copyOption(CopyOptions.LocalDevice)
        .width('100%')
        .margin({ top: 2, left: 12 })

      Text(n.user + ' · 父 ' + n.ppid.toString() + ' · ' + n.age_text + ' · ' + n.rss_text)
        .fontSize(FONT_XS)
        .fontColor(COL_FG_DIM)
        .width('100%')
        .margin({ top: 2, left: 12 })
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .padding({ left: SP_M + depth * 10, right: SP_M, top: SP_XS, bottom: SP_XS })
    .backgroundColor(n.is_target ? withAlpha(T_ACCENT, 14) : Color.Transparent)
  }

  @Builder
  chainWarnRow(w: CausalityWarning) {
    Row() {
      Text('·')
        .fontSize(FONT_XS)
        .fontColor(this.warnColor(w.level))
        .width(12)
      Text(w.text)
        .fontSize(FONT_XS)
        .fontColor(this.warnColor(w.level))
        .layoutWeight(1)
    }
    .width('100%')
    .alignItems(VerticalAlign.Top)
    .padding({ left: SP_XS, right: SP_M, top: 3, bottom: 3 })
  }

  @Builder
  causalityBody() {
    Column() {
      this.procCardHead('因果链（进程溯源）')

      if (this.chainHint().length > 0) {
        Text(this.chainHint())
          .fontSize(FONT_XS)
          .fontColor(COL_FG_DIM)
          .width('100%')
          .padding(SP_M)
      } else {
        ForEach(this.chainNodes(), (n: CausalityNode, idx: number): void => {
          this.chainRow(n, idx)
        }, (n: CausalityNode): string => 'node-' + n.pid)
      }

      if (this.chainWarnings().length > 0) {
        Divider()
          .color(COL_BORDER)
          .margin({ top: SP_XS })
        ForEach(this.chainWarnings(), (w: CausalityWarning): void => {
          this.chainWarnRow(w)
        }, (w: CausalityWarning, idx: number): string => 'warn-' + idx + '|' + w.level + '|' + w.text)
      }

      if (this.chainLoaded() && this.chainCwd().length > 0) {
        this.procKvRow('工作目录', this.chainCwd())
      }
      if (this.chainLoaded() && this.chainExe().length > 0) {
        this.procKvRow('可执行', this.chainExe())
      }
    }
    .width('100%')
    .margin({ top: SP_M })
    .backgroundColor(Color.Transparent)
    .borderRadius(RAD_XS)
    .border({ width: 1, color: COL_BORDER })
    .clip(true)
  }

  @Builder
  procBody() {
    Scroll() {
      Column() {
        // ── 进程信息 ──
        Column() {
          this.procCardHead('进程')
          this.procKvRow('PID', this.row.pid)
          this.procKvRow('用户', this.row.user)
          this.procKvRow('CPU', this.row.cpu + '%')
          this.procKvRow('内存', this.row.mem + '%')
        }
        .width('100%')
        .backgroundColor(Color.Transparent)
        .borderRadius(RAD_XS)
        .border({ width: 1, color: COL_BORDER })
        .clip(true)

        // ── 因果链（从 init 一路回溯到目标进程，以及风险提示）──
        this.causalityBody()

        // ── 命令行（完整铺开；行内只有单行会截断，这里可读可选中复制）──
        Column() {
          this.procCardHead('命令行')
          Text(this.row.command)
            .fontSize(FONT_XS)
            .fontColor(COL_FG)
            .copyOption(CopyOptions.LocalDevice)
            .width('100%')
            .padding(SP_M)
        }
        .width('100%')
        .margin({ top: SP_M })
        .backgroundColor(Color.Transparent)
        .borderRadius(RAD_XS)
        .border({ width: 1, color: COL_BORDER })
        .clip(true)

        // ── 操作（与原先行菜单一一对应，危险动作靠右红色）──
        Column() {
          this.procCardHead('操作')
          Column({ space: SP_S }) {
            Button('复制命令行')
              .type(BTN_TYPE)
              .width('100%')
              .height(34)
              .fontSize(FONT_XS)
              .backgroundColor(T_BTN_SECONDARY)
              .fontColor(COL_FG)
              .onClick((): void => {
                this.copyCommand();
              })
            Button('查看监听端口')
              .type(BTN_TYPE)
              .width('100%')
              .height(34)
              .fontSize(FONT_XS)
              .backgroundColor(T_BTN_SECONDARY)
              .fontColor(COL_FG)
              .onClick((): void => {
                this.runAction('ports', '监听端口');
              })
            Button('降低优先级 (nice 10)')
              .type(BTN_TYPE)
              .width('100%')
              .height(34)
              .fontSize(FONT_XS)
              .backgroundColor(T_BTN_SECONDARY)
              .fontColor(COL_FG)
              .onClick((): void => {
                this.runAction('nice', '降低优先级');
              })
            Button('终止进程 (SIGTERM)')
              .type(BTN_TYPE)
              .width('100%')
              .height(34)
              .fontSize(FONT_XS)
              .backgroundColor(T_DANGER)
              .fontColor(Color.White)
              .onClick((): void => {
                this.confirmAction('term', '终止进程',
                  '向 PID ' + this.row.pid + ' 发送 SIGTERM，进程可自行清理后退出。\n\n'
                    + this.row.command);
              })
            Button('强制终止 (SIGKILL)')
              .type(BTN_TYPE)
              .width('100%')
              .height(34)
              .fontSize(FONT_XS)
              .backgroundColor(T_DANGER)
              .fontColor(Color.White)
              .onClick((): void => {
                this.confirmAction('kill', '强制终止',
                  '向 PID ' + this.row.pid + ' 发送 SIGKILL，进程无法拦截，可能丢失未落盘数据。\n\n'
                    + this.row.command);
              })
          }
          .width('100%')
          .padding(SP_M)
        }
        .width('100%')
        .margin({ top: SP_M })
        .backgroundColor(Color.Transparent)
        .borderRadius(RAD_XS)
        .border({ width: 1, color: COL_BORDER })
        .clip(true)

        // ── 回执：查端口 / kill 的输出就地显示，不必再回监控栏找 ──
        if (this.tab.execOut.length > 0) {
          Column() {
            Row() {
              Text(this.tab.execTitle.length > 0 ? this.tab.execTitle : '执行结果')
                .fontSize(FONT_XS)
                .fontWeight(FontWeight.Bold)
                .fontColor(this.tab.execOk ? T_SUCCESS : T_DANGER)
                .layoutWeight(1)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
              SymbolGlyph($r('sys.symbol.xmark'))
                .fontSize(12)
                .fontColor([COL_FG_DIM])
                .width(22)
                .height(22)
                .onClick((): void => {
                  this.tab.execOut = '';
                  this.tab.execTitle = '';
                })
            }
            .width('100%')
            .padding({ left: SP_M, right: SP_S, top: SP_S, bottom: SP_S })
            .alignItems(VerticalAlign.Center)
            .backgroundColor(withAlpha(this.dialogPanel, this.dialogOpacity))
            .border({ width: { bottom: 1 }, color: COL_BORDER })

            Text(this.tab.execOut)
              .fontSize(FONT_XS)
              .fontColor(T_TEXT_SECONDARY)
              .copyOption(CopyOptions.LocalDevice)
              .width('100%')
              .padding(SP_M)
          }
          .width('100%')
          .margin({ top: SP_M })
          .backgroundColor(Color.Transparent)
          .borderRadius(RAD_XS)
          .border({ width: 1, color: COL_BORDER })
          .clip(true)
        }
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
      .padding(SP_M)
    }
    .align(Alignment.Top)
    .width('100%')
    .constraintSize({ maxHeight: BODY_MAX_H })
    .scrollBar(BarState.Auto)
  }

  build() {
    DialogShell({
      title: '进程详情' + this.host,
      maxWidthCap: PANEL_MAX_W,
      panelBase: this.dialogPanel,
      dialogOpacity: this.dialogOpacity,
      onClose: (): void => {
        this.onClose();
      },
      // 面板可拖动
      panelDraggable: true,
      content: (): void => {
        this.procBody()
      },
    })
  }
}
