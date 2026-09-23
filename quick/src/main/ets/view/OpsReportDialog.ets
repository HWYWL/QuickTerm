/**
 * 每日运维战报：今天连了几台机器、敲了多少命令、最常用命令、触发几次危险拦截，带近 7 日趋势。
 *
 * 数据全部来自 model/ops/OpsStore.report()（弹窗不做任何计算，只渲染）。
 * 可分享：把自己这张卡片截图成图片交给父组件走系统分享 —— 用**卡片自身**的 id 截图，
 * 而不是整个弹窗（弹窗壳带动效与遮罩，截进去会很难看；DashboardDialog 是截面板再裁剪，
 * 这里截图范围更小、也就不需要裁剪那一步）。
 *
 * 隐私：页面上显示的只有命令**名**（不含参数），与 OpsStore 的落盘边界一致。
 */
import { pasteboard } from '@kit.BasicServicesKit';
import { image } from '@kit.ImageKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { FONT_XS, FONT_S, FONT_M, RAD_S, RAD_M, SP_XS, SP_S, SP_M, SP_L, withAlpha } from '../model/Theme';
import { DOMAIN } from '../common/AppConstants';
import { OpsDailyReport, CmdCount, WeekBar, emptyOpsReport } from '../model/ops/OpsStore';
import { DialogShell } from './DialogShell';

// 颜色别名一律以别名导入 token（export let + 实时绑定），随外观主题切换
import { T_TEXT_PRIMARY as COL_FG, T_TEXT_MUTED as COL_FG_DIM,
  T_ACCENT as COL_ACCENT, T_BG_PANEL_ALT as COL_CARD, T_BG_ELEVATED as COL_PANEL,
  T_BORDER_SUBTLE as COL_BORDER, T_DANGER as COL_RED, T_SUCCESS as COL_GREEN,
  T_WARNING as COL_WARN } from '../model/Theme';

/** 战报卡片自身的截图 id（分享用） */
export const OPS_REPORT_PANEL_ID: string = 'opsReportPanel';
/** 分享按钮 id：系统分享面板的锚点（与 DashboardDialog 的 SHARE_BTN_ID 同一用途） */
export const OPS_REPORT_SHARE_ID: string = 'opsReportShare';

@Component
export struct OpsReportDialog {
  report: OpsDailyReport = emptyOpsReport();
  @Link dialogOpacity: number;
  onShare: (pm: image.PixelMap) => void = (): void => {};
  onClose: () => void = (): void => {};

  @State sharing: boolean = false;

  /** KPI 卡片（数值 + 说明 + 强调色） */
  @Builder
  kpi(value: string, label: string, tone: string) {
    Column({ space: 2 }) {
      Text(value)
        .fontSize(FONT_M)
        .fontColor(tone)
        .fontWeight(FontWeight.Bold)
      Text(label)
        .fontSize(FONT_XS)
        .fontColor(COL_FG_DIM)
    }
    .layoutWeight(1)
    .alignItems(HorizontalAlign.Start)
    .padding({ left: SP_M, right: SP_M, top: SP_S, bottom: SP_S })
    .borderRadius(RAD_S)
    .backgroundColor(COL_CARD)
    .border({ width: 1, color: COL_BORDER })
  }

  /** 近 7 日柱状：高度按当天命令数占比；今天的柱子用强调色标出来 */
  @Builder
  weekChart() {
    Column({ space: SP_XS }) {
      Text('近 7 日命令量')
        .fontSize(FONT_XS)
        .fontColor(COL_FG_DIM)
        .width('100%')
      Row({ space: SP_XS }) {
        ForEach(this.report.week, (b: WeekBar, i: number): void => {
          Column({ space: 2 }) {
            Column()
              .width('100%')
              .height(this.barH(b))
              .borderRadius(2)
              .backgroundColor(i === this.report.week.length - 1 ? COL_ACCENT : withAlpha(COL_ACCENT, 45))
            Text(b.d.length >= 10 ? b.d.substring(8) : b.d)
              .fontSize(9)
              .fontColor(COL_FG_DIM)
          }
          .layoutWeight(1)
          .justifyContent(FlexAlign.End)
          .height(64)
        }, (b: WeekBar): string => 'w' + b.d)
      }
      .width('100%')
      .alignItems(VerticalAlign.Bottom)
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .padding(SP_M)
    .borderRadius(RAD_S)
    .backgroundColor(COL_CARD)
    .border({ width: 1, color: COL_BORDER })
  }

  private barH(b: WeekBar): number {
    let max = 1;
    for (const x of this.report.week) {
      if (x.cm > max) {
        max = x.cm;
      }
    }
    // 最小 3vp：没有命令的那天也要留一条可见的底线，否则柱子忽隐忽现像是渲染错
    return Math.max(3, Math.round(b.cm / max * 44));
  }

  /** 最常用命令：名字 + 条形 + 次数 */
  @Builder
  topCommands() {
    Column({ space: SP_S }) {
      Text('最常用命令（只记命令名，不含参数）')
        .fontSize(FONT_XS)
        .fontColor(COL_FG_DIM)
        .width('100%')
      if (this.report.top.length === 0) {
        Text('今天还没有命令记录。')
          .fontSize(FONT_XS)
          .fontColor(COL_FG_DIM)
          .width('100%')
      }
      ForEach(this.report.top, (t: CmdCount): void => {
        Row({ space: SP_S }) {
          Text(t.n)
            .fontSize(FONT_XS)
            .fontColor(COL_FG)
            .width(120)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Column()
            .height(8)
            .width(this.barW(t))
            .borderRadius(4)
            .backgroundColor(withAlpha(COL_ACCENT, 80))
          Text(t.c.toString())
            .fontSize(FONT_XS)
            .fontColor(COL_FG_DIM)
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)
      }, (t: CmdCount): string => 't' + t.n)
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .padding(SP_M)
    .borderRadius(RAD_S)
    .backgroundColor(COL_CARD)
    .border({ width: 1, color: COL_BORDER })
  }

  private barW(t: CmdCount): number {
    const first = this.report.top.length > 0 ? this.report.top[0].c : 1;
    const max = first > 0 ? first : 1;
    return Math.max(12, Math.round(t.c / max * 180));
  }

  /** 文本版战报（复制给同事 / 贴群里） */
  private reportText(): string {
    const r = this.report;
    const lines: string[] = [];
    lines.push('【每日运维战报】' + r.day);
    lines.push('连接机器 ' + r.hostCount.toString() + ' 台（共 ' + r.connectCount.toString() + ' 次）');
    lines.push('执行命令 ' + r.cmd.toString() + ' 条');
    lines.push('危险命令拦截 ' + r.guard.toString() + ' 次' + (r.alert > 0
      ? '，资源告警 ' + r.alert.toString() + ' 次' : ''));
    if (r.top.length > 0) {
      const parts: string[] = [];
      for (const t of r.top) {
        parts.push(t.n + '×' + t.c.toString());
      }
      lines.push('最常用：' + parts.join('、'));
    }
    if (r.hostList.length > 0) {
      lines.push('今日机器：' + r.hostList.join('、'));
    }
    return lines.join('\n');
  }

  private copyText(): void {
    try {
      const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, this.reportText());
      pasteboard.getSystemPasteboard().setDataSync(data);
      this.getUIContext().getPromptAction().showToast({ message: '已复制战报文本' });
    } catch (e) {
      this.getUIContext().getPromptAction().showToast({ message: '复制失败' });
    }
  }

  /** 分享＝把卡片截成图交给父组件走系统分享（父组件负责编码与弹分享面板） */
  private doShare(): void {
    this.sharing = true;
    this.getUIContext().getComponentSnapshot().get(OPS_REPORT_PANEL_ID).then((pm: image.PixelMap): void => {
      this.sharing = false;
      this.onShare(pm);
    }).catch((e: Error): void => {
      this.sharing = false;
      hilog.error(DOMAIN, 'ops', 'snapshot err: %{public}s', JSON.stringify(e));
      this.getUIContext().getPromptAction().showToast({ message: '生成分享图失败' });
    });
  }

  @Builder
  body() {
    Column({ space: SP_S }) {
      // ① 卡片主体：分享时只截这一段（id 标在它上面）
      Column({ space: SP_S }) {
        Text('每日运维战报')
          .fontSize(FONT_S)
          .fontColor(COL_FG)
          .fontWeight(FontWeight.Medium)
          .width('100%')
        Text(this.report.day.length > 0 ? this.report.day : '今天')
          .fontSize(FONT_XS)
          .fontColor(COL_FG_DIM)
          .width('100%')

        Row({ space: SP_S }) {
          this.kpi(this.report.hostCount.toString(), '连接机器（台）', COL_ACCENT)
          this.kpi(this.report.cmd.toString(), '执行命令（条）', COL_GREEN)
        }
        .width('100%')

        Row({ space: SP_S }) {
          this.kpi(this.report.guard.toString(), '危险拦截（次）', COL_RED)
          this.kpi(this.report.alert.toString(), '资源告警（次）', COL_WARN)
        }
        .width('100%')

        this.weekChart()
        this.topCommands()

        if (this.report.hostList.length > 0) {
          Column({ space: SP_XS }) {
            Text('今日连过的机器')
              .fontSize(FONT_XS)
              .fontColor(COL_FG_DIM)
              .width('100%')
            Text(this.report.hostList.join('、'))
              .fontSize(FONT_XS)
              .fontColor(COL_FG)
              .width('100%')
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
          .padding(SP_M)
          .borderRadius(RAD_S)
          .backgroundColor(COL_CARD)
          .border({ width: 1, color: COL_BORDER })
        }
      }
      .id(OPS_REPORT_PANEL_ID)
      .width('100%')
      .alignItems(HorizontalAlign.Start)
      .padding(SP_M)
      .borderRadius(RAD_M)
      .backgroundColor(COL_PANEL)

      // ② 操作行（不参与截图）
      Row({ space: SP_S }) {
        Text('复制文本')
          .fontSize(FONT_XS)
          .fontColor(COL_ACCENT)
          .onClick((): void => {
            this.copyText();
          })
        Text('分享图片')
          .id(OPS_REPORT_SHARE_ID)
          .fontSize(FONT_XS)
          .fontColor(COL_ACCENT)
          .visibility(this.sharing ? Visibility.Hidden : Visibility.Visible)
          .onClick((): void => {
            this.doShare();
          })
        Text('只统计本机应用内的操作，不含远端系统日志。')
          .fontSize(FONT_XS)
          .fontColor(COL_FG_DIM)
          .layoutWeight(1)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
    }
    .width('100%')
    .layoutWeight(1)
    .alignItems(HorizontalAlign.Start)
    .padding({ left: SP_L, right: SP_L, top: SP_M, bottom: SP_M })
  }

  build() {
    DialogShell({
      title: '每日运维战报',
      widthRatio: '90%',
      maxWidthCap: 760,
      maxHeightRatio: '86%',
      // 必须给固定高度：内容区吃 layoutWeight(1)，父级高度不定时它会塌成 0（KeyBarDialog 踩过）
      panelFixedHeight: '76%',
      panelBase: COL_PANEL,
      panelDraggable: true,
      // 分享截图时藏掉玻璃与关闭键，避免截进按钮（与 DashboardDialog 同一处理）
      showClose: !this.sharing,
      dialogOpacity: this.dialogOpacity,
      onClose: (): void => {
        this.onClose();
      },
      content: (): void => {
        this.body();
      },
    })
  }
}
