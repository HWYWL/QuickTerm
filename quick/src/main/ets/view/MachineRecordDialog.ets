/**
 * 服务器病历本：先列机器，点一台看它 30 天内的历史事件时间线。
 *
 * 为什么是「两级」而不是一个长列表：病历本的用法是「接一台新机器前，先看它这台机器发生过什么」——
 * 入口按机器组织才顺手；时间线是第二屏的事。数据来自 model/ops/OpsStore（机器列表与时间线
 * 都是纯函数算好的快照，本组件不做统计）。
 *
 * 数据保留 30 天（OPS_KEEP_DAYS），界面上也这么写，避免用户以为能看到全部历史。
 */
import { FONT_XS, FONT_S, RAD_S, SP_XS, SP_S, SP_M, SP_L, withAlpha } from '../model/Theme';
import { MachineRow, TimelineDay, OpsEvent, OPS_CONNECT, OPS_DISCONNECT, OPS_ALERT,
  OPS_GUARD, OPS_DEPLOY, OPS_REBOOT, OPS_KEEP_DAYS, clockOf, dayKeyOf } from '../model/ops/OpsStore';
import { DialogShell } from './DialogShell';

// 颜色别名一律以别名导入 token（export let + 实时绑定），随外观主题切换
import { T_TEXT_PRIMARY as COL_FG, T_TEXT_MUTED as COL_FG_DIM,
  T_ACCENT as COL_ACCENT, T_BG_PANEL_ALT as COL_CARD, T_BG_ELEVATED as COL_PANEL,
  T_BORDER_SUBTLE as COL_BORDER, T_DANGER as COL_RED, T_SUCCESS as COL_GREEN,
  T_WARNING as COL_WARN } from '../model/Theme';

@Component
export struct MachineRecordDialog {
  /** 机器列表（已按最近活动倒序，来自 OpsStore.machines()） */
  machines: MachineRow[] = [];
  /** 取某台机器的时间线（回调而不是入参：选中哪台由本组件决定，数据仍由页面持有） */
  load: (host: string) => TimelineDay[] = (): TimelineDay[] => [];
  @Link dialogOpacity: number;
  onClose: () => void = (): void => {};

  /** 空 = 正在看机器列表；非空 = 看这台机器的时间线 */
  @State selected: string = '';
  @State days: TimelineDay[] = [];

  /** 事件类型 → 中文标签（写全，避免界面上出现英文常量） */
  private kindLabel(k: string): string {
    if (k === OPS_CONNECT) {
      return '连接';
    }
    if (k === OPS_DISCONNECT) {
      return '断开';
    }
    if (k === OPS_ALERT) {
      return '告警';
    }
    if (k === OPS_GUARD) {
      return '拦截';
    }
    if (k === OPS_DEPLOY) {
      return '部署';
    }
    if (k === OPS_REBOOT) {
      return '重启';
    }
    return k;
  }

  private kindColor(k: string): string {
    if (k === OPS_CONNECT) {
      return COL_GREEN;
    }
    if (k === OPS_DISCONNECT) {
      return COL_FG_DIM;
    }
    if (k === OPS_ALERT) {
      return COL_WARN;
    }
    if (k === OPS_GUARD) {
      return COL_RED;
    }
    if (k === OPS_DEPLOY) {
      return COL_ACCENT;
    }
    return COL_RED;
  }

  /** 日期标题：今天 / 昨天 / YYYY-MM-DD（相对日期比一串数字好认） */
  private dayLabel(d: string): string {
    const now = Date.now();
    if (d === dayKeyOf(now)) {
      return '今天 · ' + d;
    }
    if (d === dayKeyOf(now - 86400000)) {
      return '昨天 · ' + d;
    }
    return d;
  }

  private pick(host: string): void {
    this.selected = host;
    this.days = this.load(host);
  }

  /** 机器列表：主机名 + 最近活动 + 各类事件计数（计数为 0 的不显示，行里不堆零） */
  @Builder
  machineRow(m: MachineRow): void {
    Column({ space: SP_XS }) {
      Row({ space: SP_S }) {
        Text(m.host)
          .fontSize(FONT_S)
          .fontColor(COL_FG)
          .layoutWeight(1)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(m.total.toString() + ' 条事件')
          .fontSize(FONT_XS)
          .fontColor(COL_FG_DIM)
        Text('›')
          .fontSize(FONT_S)
          .fontColor(COL_FG_DIM)
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      Row({ space: SP_S }) {
        Text('最近 ' + (m.lastTs > 0 ? clockOf(m.lastTs) : '—'))
          .fontSize(FONT_XS)
          .fontColor(COL_FG_DIM)
        if (m.connects > 0) {
          Text('连接 ' + m.connects.toString())
            .fontSize(FONT_XS)
            .fontColor(COL_GREEN)
        }
        if (m.alerts > 0) {
          Text('告警 ' + m.alerts.toString())
            .fontSize(FONT_XS)
            .fontColor(COL_WARN)
        }
        if (m.guards > 0) {
          Text('拦截 ' + m.guards.toString())
            .fontSize(FONT_XS)
            .fontColor(COL_RED)
        }
        if (m.deploys > 0) {
          Text('部署 ' + m.deploys.toString())
            .fontSize(FONT_XS)
            .fontColor(COL_ACCENT)
        }
        if (m.reboots > 0) {
          Text('重启 ' + m.reboots.toString())
            .fontSize(FONT_XS)
            .fontColor(COL_RED)
        }
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .padding({ left: SP_M, right: SP_M, top: SP_S, bottom: SP_S })
    .borderRadius(RAD_S)
    .backgroundColor(COL_CARD)
    .border({ width: 1, color: COL_BORDER })
    .onClick((): void => {
      this.pick(m.host);
    })
  }

  /** 时间线里的一条事件 */
  @Builder
  eventRow(e: OpsEvent): void {
    Row({ space: SP_S }) {
      Text(clockOf(e.t))
        .fontSize(FONT_XS)
        .fontColor(COL_FG_DIM)
        .width(44)
      Text(this.kindLabel(e.k))
        .fontSize(FONT_XS)
        .fontColor(this.kindColor(e.k))
        .padding({ left: 5, right: 5, top: 1, bottom: 1 })
        .borderRadius(RAD_S)
        .backgroundColor(withAlpha(this.kindColor(e.k), 20))
      Text(e.x)
        .fontSize(FONT_XS)
        .fontColor(COL_FG)
        .layoutWeight(1)
        .maxLines(2)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    .width('100%')
    .alignItems(VerticalAlign.Top)
    .padding({ left: SP_S, right: SP_S, top: SP_XS, bottom: SP_XS })
  }

  @Builder
  machineList() {
    Column({ space: SP_S }) {
      Text('按最近活动排序，只显示最近 ' + OPS_KEEP_DAYS.toString() + ' 天内有事件的机器。'
        + '事件来自本机的连接记录、监控告警、危险拦截与命令推断（部署/重启）。')
        .fontSize(FONT_XS)
        .fontColor(COL_FG_DIM)
        .width('100%')
      if (this.machines.length === 0) {
        Text('还没有记录。连一台机器、或触发一次告警/拦截之后再来看看。')
          .fontSize(FONT_XS)
          .fontColor(COL_FG_DIM)
          .width('100%')
      }
      ForEach(this.machines, (m: MachineRow): void => {
        this.machineRow(m)
      }, (m: MachineRow): string => 'm' + m.host + m.total.toString())
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  timeline() {
    Column({ space: SP_S }) {
      Row({ space: SP_S }) {
        Text('‹ 机器列表')
          .fontSize(FONT_XS)
          .fontColor(COL_ACCENT)
          .onClick((): void => {
            this.selected = '';
            this.days = [];
          })
        Text(this.selected)
          .fontSize(FONT_S)
          .fontColor(COL_FG)
          .layoutWeight(1)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      if (this.days.length === 0) {
        Text('这台机器在最近 ' + OPS_KEEP_DAYS.toString() + ' 天内没有留下事件。')
          .fontSize(FONT_XS)
          .fontColor(COL_FG_DIM)
          .width('100%')
      }
      ForEach(this.days, (d: TimelineDay): void => {
        Column({ space: SP_XS }) {
          Text(this.dayLabel(d.d) + '（' + d.items.length.toString() + '）')
            .fontSize(FONT_XS)
            .fontColor(COL_FG_DIM)
            .width('100%')
          ForEach(d.items, (e: OpsEvent): void => {
            this.eventRow(e)
          }, (e: OpsEvent): string => d.d + e.t.toString() + e.k)
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
        .padding({ left: SP_M, right: SP_M, top: SP_S, bottom: SP_S })
        .borderRadius(RAD_S)
        .backgroundColor(COL_CARD)
        .border({ width: 1, color: COL_BORDER })
      }, (d: TimelineDay): string => 'd' + d.d)
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  body() {
    Column({ space: SP_S }) {
      Scroll() {
        Column({ space: SP_S }) {
          if (this.selected.length === 0) {
            this.machineList()
          } else {
            this.timeline()
          }
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
      }
      .width('100%')
      .layoutWeight(1)
      .align(Alignment.TopStart)
      .scrollBar(BarState.Auto)

      Text('推测类事件（部署 / 重启）由命令名推断，不是权威观测；连接、断开、告警、拦截为直接记录。')
        .fontSize(FONT_XS)
        .fontColor(COL_FG_DIM)
        .width('100%')
    }
    .width('100%')
    .layoutWeight(1)
    .alignItems(HorizontalAlign.Start)
    .padding({ left: SP_L, right: SP_L, top: SP_M, bottom: SP_M })
  }

  build() {
    DialogShell({
      title: '服务器病历本',
      widthRatio: '90%',
      maxWidthCap: 820,
      maxHeightRatio: '86%',
      // 固定高度：内容区吃 layoutWeight(1)，父级高度不定时会塌成 0
      panelFixedHeight: '78%',
      panelBase: COL_PANEL,
      panelDraggable: true,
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
