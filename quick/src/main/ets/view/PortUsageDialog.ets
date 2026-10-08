/**
 * 端口占用（插件中心 →「端口占用」→「打开」）。
 *
 * 界面形态：左列表 + 右详情。
 *   · 左侧「按端口」列出每条占用端口（端口号 / 协议 / 状态 / 进程 / 风险标），
 *     「按进程」则把同一 PID 的端口归成一组 —— 排查时常问的是「哪个程序开的」，
 *     按进程看比按端口翻更直接。
 *   · 右侧是选中项的详情：监听范围（全网可达 / 仅本机）、服务名、进程与 PID、
 *     原始行。看不到进程时明确说明是权限所致，而不是留一片空白。
 *   · 底部常驻操作条：刷新、复制全表、以及一键终止选中项占用的进程
 *     （SIGTERM / SIGKILL 两档，均需二次确认）。
 *
 * 本组件只渲染与发动作，采集与解析在 model/PortUsage.ets，命令下发在 Index
 * （它是唯一持有会话与 quick-exec 回执认领顺序的地方）。
 *
 * ── 响应式写法上的两条硬约束（踩过坑，别改回去）────────────────────────
 * 1. ArkUI 的依赖收集只认 **build / @Builder 里直接出现**的状态变量。凡是
 *    `this.xxx()` 方法里间接读到的状态（早先的 selRow() / viewRows() / sum()），
 *    编译器看不到 → 那块 UI 永远不刷新。所以这里把「筛选结果、选中项、统计」
 *    全部落成 @State，在 refreshDerived() 里一并重算，UI 直读这些状态。
 * 2. @Builder 的**值类型参数**不参与刷新（TCP/UDP 高亮曾经就卡在「全亮在全部」
 *    上）。所以凡是要随状态变色的片段都抽成 @Component，用 @Prop 传简单类型 ——
 *    @Prop 是标准的响应式通道，父组件传值变了子组件必定重绘。
 */

import { pasteboard } from '@kit.BasicServicesKit';
import { promptAction } from '@kit.ArkUI';
import {
  PortRow, PortHostOption, PortSummary, PortProcGroup,
  summarizePorts, filterPorts, sortPorts, groupPortsByProc, portKey, scopeText,
  formatPortsText, isExposedAddr, isLoopbackAddr, portClock,
} from '../model/PortUsage';
import {
  FONT_XS, FONT_S, FONT_M, FONT_L, RAD_XS, SP_XS, SP_S, SP_M, SP_L,
  BTN_TYPE, T_BTN_SECONDARY, withAlpha,
} from '../model/Theme';
// 颜色别名一律以别名导入 token（export let + 实时绑定），随外观主题切换
import {
  T_TEXT_PRIMARY as COL_FG, T_TEXT_MUTED as COL_FG_DIM, T_TEXT_SECONDARY as COL_FG_2,
  T_ACCENT as COL_ACCENT, T_DANGER as COL_RED, T_SUCCESS as COL_GREEN,
  T_WARNING as COL_WARN, T_BG_ELEVATED as COL_PANEL, T_BORDER_SUBTLE as COL_BORDER,
} from '../model/Theme';
import { DialogShell } from './DialogShell';

// 左侧列表宽度：比例宽 + 数值夹逼（窄窗口下不至于把详情挤没）
const LIST_W_RATIO: string = '42%';
const LIST_MIN_W: number = 168;
const LIST_MAX_W: number = 300;
const PANEL_MAX_W: number = 860;

// 空值兜底（详情子组件用）：@Prop 对象/字符串必须有初值
const EMPTY_PORT_ROW: PortRow = {
  proto: '', state: '', localAddr: '', port: 0, peerAddr: '',
  procName: '', pid: '', expose: false, risky: false, service: '', raw: '',
};

// ─────────────────────────────────────────────────────────────────────────────
// 小部件（独立 @Component：要随状态变色，@Builder 的值参数做不到）
// ─────────────────────────────────────────────────────────────────────────────

/** 过滤 / 切换类文字按钮：选中态由 @Prop on 驱动 */
@Component
struct PortChip {
  @Prop label: string = '';
  @Prop on: boolean = false;
  onTap: () => void = (): void => {};

  build() {
    Text(this.label)
      .fontSize(FONT_XS)
      .fontColor(this.on ? Color.White : COL_FG_2)
      .backgroundColor(this.on ? COL_ACCENT : withAlpha(COL_PANEL, 160))
      .borderRadius(RAD_XS)
      .border({ width: 1, color: this.on ? COL_ACCENT : COL_BORDER })
      .padding({ left: SP_S, right: SP_S, top: 4, bottom: 4 })
      .onClick((): void => {
        this.onTap();
      })
  }
}

/** 主机切换 chip（多台 SSH 连着时用） */
@Component
struct PortHostChip {
  @Prop label: string = '';
  @Prop on: boolean = false;
  onTap: () => void = (): void => {};

  build() {
    Text(this.label)
      .fontSize(FONT_XS)
      .fontColor(this.on ? Color.White : COL_FG_2)
      .backgroundColor(this.on ? COL_ACCENT : withAlpha(COL_PANEL, 150))
      .borderRadius(RAD_XS)
      .border({ width: 1, color: this.on ? COL_ACCENT : COL_BORDER })
      .padding({ left: SP_S, right: SP_S, top: 4, bottom: 4 })
      .maxLines(1)
      .textOverflow({ overflow: TextOverflow.Ellipsis })
      .onClick((): void => {
        this.onTap();
      })
  }
}

/** 顶部统计小药丸 */
@Component
struct PortStatChip {
  @Prop text: string = '';
  @Prop tint: string = '';

  build() {
    Text(this.text)
      .fontSize(FONT_XS)
      .fontColor(this.tint)
      .backgroundColor(withAlpha(this.tint, 26))
      .borderRadius(RAD_XS)
      .padding({ left: SP_S, right: SP_S, top: 3, bottom: 3 })
  }
}

/** 风险标：高危（红底）/ 全网（黄描边）；两者都没有时不占位 */
@Component
struct PortRiskTag {
  @Prop risky: boolean = false;
  @Prop expose: boolean = false;

  build() {
    Row() {
      if (this.risky) {
        Text('高危')
          .fontSize(FONT_XS)
          .fontColor(Color.White)
          .backgroundColor(COL_RED)
          .borderRadius(RAD_XS)
          .padding({ left: 5, right: 5, top: 1, bottom: 1 })
      } else if (this.expose) {
        Text('全网')
          .fontSize(FONT_XS)
          .fontColor(COL_WARN)
          .borderRadius(RAD_XS)
          .border({ width: 1, color: withAlpha(COL_WARN, 120) })
          .padding({ left: 5, right: 5, top: 0, bottom: 0 })
      }
    }
  }
}

/** 左列表 · 按端口的一行 */
@Component
struct PortLineItem {
  @Prop port: number = 0;
  @Prop proto: string = '';
  @Prop procName: string = '';
  @Prop service: string = '';
  @Prop state: string = '';
  @Prop pid: string = '';
  @Prop risky: boolean = false;
  @Prop expose: boolean = false;
  @Prop selected: boolean = false;
  onPick: () => void = (): void => {};

  build() {
    Row() {
      Text(this.port.toString())
        .fontSize(FONT_M)
        .fontWeight(FontWeight.Bold)
        .fontColor(this.risky ? COL_RED : COL_FG)
        .width(54)
        .maxLines(1)
      Text(this.proto)
        .fontSize(FONT_XS)
        .fontColor(COL_FG_DIM)
        .width(34)
      Column() {
        Text(this.procName.length > 0 ? this.procName : this.service)
          .fontSize(FONT_XS)
          .fontColor(COL_FG)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
        Text(this.state + (this.pid.length > 0 ? ' · pid ' + this.pid : ' · 进程不可见'))
          .fontSize(FONT_XS)
          .fontColor(COL_FG_DIM)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
          .margin({ top: 1 })
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
      PortRiskTag({ risky: this.risky, expose: this.expose })
    }
    .width('100%')
    .alignItems(VerticalAlign.Center)
    .padding({ left: SP_S, right: SP_S, top: 5, bottom: 5 })
    .borderRadius(RAD_XS)
    .backgroundColor(this.selected ? withAlpha(COL_ACCENT, 30)
      : (this.risky ? withAlpha(COL_RED, 16) : Color.Transparent))
    .onClick((): void => {
      this.onPick();
    })
  }
}

/** 左列表 · 按进程的一行 */
@Component
struct ProcLineItem {
  @Prop name: string = '';
  @Prop pid: string = '';
  @Prop count: number = 0;
  @Prop selected: boolean = false;
  onPick: () => void = (): void => {};

  build() {
    Row() {
      Column() {
        Text(this.name)
          .fontSize(FONT_S)
          .fontColor(COL_FG)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
        Text(this.pid.length > 0 ? 'PID ' + this.pid : '（无权限查看进程）')
          .fontSize(FONT_XS)
          .fontColor(COL_FG_DIM)
          .width('100%')
          .margin({ top: 1 })
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
      Text(this.count.toString() + ' 个')
        .fontSize(FONT_XS)
        .fontColor(COL_ACCENT)
    }
    .width('100%')
    .alignItems(VerticalAlign.Center)
    .padding({ left: SP_S, right: SP_S, top: 6, bottom: 6 })
    .borderRadius(RAD_XS)
    .backgroundColor(this.selected ? withAlpha(COL_ACCENT, 30) : Color.Transparent)
    .onClick((): void => {
      this.onPick();
    })
  }
}

/** 详情卡片标题栏（@Builder 不做容器：@Builder 不能收 builder 参数，只画标题条） */
@Component
struct DetailCardHead {
  @Prop title: string = '';
  @Prop paneOpacity: number = 100;

  build() {
    Text(this.title)
      .fontSize(FONT_XS)
      .fontWeight(FontWeight.Bold)
      .fontColor(COL_FG)
      .width('100%')
      .padding({ left: SP_S, right: SP_S, top: SP_S, bottom: SP_S })
      .backgroundColor(withAlpha(COL_PANEL, this.paneOpacity))
      .border({ width: { bottom: 1 }, color: COL_BORDER })
  }
}

/**
 * 右详情 · 按端口。
 * 参数刻意摊成简单类型而非传整个 PortRow：简单类型的 @Prop 是 ArkUI 最稳的
 * 响应式通道，不涉及对象深拷贝的边界行为。
 */
@Component
struct PortDetailView {
  @Prop port: number = 0;
  @Prop proto: string = '';
  @Prop state: string = '';
  @Prop localAddr: string = '';
  @Prop peerAddr: string = '';
  @Prop service: string = '';
  @Prop procName: string = '';
  @Prop pid: string = '';
  @Prop raw: string = '';
  @Prop risky: boolean = false;
  @Prop expose: boolean = false;
  @Prop paneOpacity: number = 100;
  onCopy: () => void = (): void => {};
  // 结束占用进程（与底栏「终止进程」同一个动作，确认弹窗在父组件里统一弹）
  onKill: () => void = (): void => {};

  @Builder
  kv(k: string, v: string, color: string) {
    Row() {
      Text(k)
        .fontSize(FONT_XS)
        .fontColor(COL_FG_DIM)
        .width(66)
      Text(v)
        .fontSize(FONT_XS)
        .fontColor(color)
        .layoutWeight(1)
        .copyOption(CopyOptions.LocalDevice)
    }
    .width('100%')
    .alignItems(VerticalAlign.Top)
    .padding({ top: 4, bottom: 4 })
  }

  build() {
    Scroll() {
      Column() {
        // ── 抬头 ──
        Row() {
          Text(this.port.toString())
            .fontSize(28)
            .fontWeight(FontWeight.Bold)
            .fontColor(this.risky ? COL_RED : COL_FG)
          Column() {
            Text(this.service)
              .fontSize(FONT_S)
              .fontColor(COL_FG)
              .maxLines(1)
            Text(this.proto + ' · ' + this.state)
              .fontSize(FONT_XS)
              .fontColor(COL_FG_DIM)
              .margin({ top: 2 })
          }
          .layoutWeight(1)
          .alignItems(HorizontalAlign.Start)
          .margin({ left: SP_M })
          PortRiskTag({ risky: this.risky, expose: this.expose })
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)
        .padding({ bottom: SP_S })

        // ── 风险结论（只在有问题时出现，避免满屏提示冲淡重点）──
        if (this.risky) {
          Text('该端口是「不该暴露在公网」的典型服务，且正监听在所有网卡上 —— '
            + '公网可达即可被扫到并被尝试爆破/未授权访问。建议改绑 127.0.0.1、'
            + '或加防火墙规则只放行可信来源。')
            .fontSize(FONT_XS)
            .fontColor(COL_RED)
            .width('100%')
            .padding(SP_S)
            .backgroundColor(withAlpha(COL_RED, 22))
            .borderRadius(RAD_XS)
            .margin({ bottom: SP_S })
        } else if (this.expose) {
          Text('监听在所有网卡上（0.0.0.0），同一网络内的其它主机可直接访问。')
            .fontSize(FONT_XS)
            .fontColor(COL_WARN)
            .width('100%')
            .padding(SP_S)
            .backgroundColor(withAlpha(COL_WARN, 22))
            .borderRadius(RAD_XS)
            .margin({ bottom: SP_S })
        }

        // ── 监听 ──
        Column() {
          DetailCardHead({ title: '监听', paneOpacity: this.paneOpacity })
          Column() {
            this.kv('地址', this.localAddr + ':' + this.port.toString(), COL_FG)
            this.kv('范围', scopeText(this.localAddr), COL_FG)
            if (!isExposedAddr(this.localAddr) && !isLoopbackAddr(this.localAddr)) {
              this.kv('提示', '只绑定在这个具体地址上，换网卡/换 IP 后该服务会连不上', COL_FG_DIM)
            }
            this.kv('协议', this.proto + ' / ' + this.state, COL_FG)
            this.kv('对端', this.peerAddr, COL_FG_DIM)
            this.kv('服务', this.service, COL_FG)
          }
          .width('100%')
          .padding(SP_S)
        }
        .width('100%')
        .borderRadius(RAD_XS)
        .border({ width: 1, color: COL_BORDER })
        .clip(true)

        // ── 进程 ──
        Column() {
          DetailCardHead({ title: '占用进程', paneOpacity: this.paneOpacity })
          Column() {
            if (this.pid.length > 0) {
              this.kv('名称', this.procName, COL_FG)
              this.kv('PID', this.pid, COL_ACCENT)
            } else {
              Text('远端没有返回进程信息。\n\n'
                + 'ss / netstat 的 -p 在非 root 账号下只能看到属于自己的进程，其余端口会列出'
                + '但进程列为空 —— 想看清是谁占的，用 root 或 sudo 登录后再看。')
                .fontSize(FONT_XS)
                .fontColor(COL_FG_DIM)
                .width('100%')
            }
          }
          .width('100%')
          .padding(SP_S)
        }
        .width('100%')
        .borderRadius(RAD_XS)
        .border({ width: 1, color: COL_BORDER })
        .clip(true)
        .margin({ top: SP_S })

        // ── 原始行 ──
        Column() {
          DetailCardHead({ title: '原始行', paneOpacity: this.paneOpacity })
          Column() {
            Text(this.raw)
              .fontSize(FONT_XS)
              .fontColor(COL_FG_2)
              .copyOption(CopyOptions.LocalDevice)
              .width('100%')
          }
          .width('100%')
          .padding(SP_S)
        }
        .width('100%')
        .borderRadius(RAD_XS)
        .border({ width: 1, color: COL_BORDER })
        .clip(true)
        .margin({ top: SP_S })

        // ── 操作 ──
        Button('复制这条')
          .type(BTN_TYPE)
          .width('100%')
          .height(34)
          .fontSize(FONT_XS)
          .backgroundColor(T_BTN_SECONDARY)
          .fontColor(COL_FG)
          .margin({ top: SP_S })
          .onClick((): void => {
            this.onCopy();
          })
        // 结束进程：与底栏「终止进程」是同一个动作（SIGTERM + 二次确认）。
        // 放在详情里是为了「看着详情就地处理」—— 排查时视线在右侧，
        // 还要把眼睛挪回底栏再确认一次目标是谁，多一层认知负担。
        Button('结束进程')
          .type(BTN_TYPE)
          .width('100%')
          .height(34)
          .fontSize(FONT_XS)
          .backgroundColor(this.pid.length > 0 ? COL_RED : withAlpha(COL_RED, 70))
          .fontColor(Color.White)
          .enabled(this.pid.length > 0)
          .margin({ top: SP_XS })
          .onClick((): void => {
            this.onKill();
          })
        if (this.pid.length === 0) {
          Text('这条没有可用的 PID —— 远端未返回进程信息（-p 需要 root 才能看到别人的进程），无法终止。')
            .fontSize(FONT_XS)
            .fontColor(COL_FG_DIM)
            .width('100%')
            .margin({ top: SP_XS })
        }
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
      .padding(SP_M)
    }
    .align(Alignment.Top)
    .width('100%')
    .height('100%')
    .scrollBar(BarState.Auto)
  }
}

/** 右详情 · 按进程。端口清单用预格式化文本传入（列表在左侧，这里只要看全） */
@Component
struct ProcDetailView {
  @Prop name: string = '';
  @Prop pid: string = '';
  @Prop portCount: number = 0;
  @Prop portsText: string = '';
  @Prop paneOpacity: number = 100;
  // 结束占用进程（与底栏「终止进程」同一个动作，确认弹窗在父组件里统一弹）
  onKill: () => void = (): void => {};

  @Builder
  kv(k: string, v: string, color: string) {
    Row() {
      Text(k)
        .fontSize(FONT_XS)
        .fontColor(COL_FG_DIM)
        .width(66)
      Text(v)
        .fontSize(FONT_XS)
        .fontColor(color)
        .layoutWeight(1)
        .copyOption(CopyOptions.LocalDevice)
    }
    .width('100%')
    .alignItems(VerticalAlign.Top)
    .padding({ top: 4, bottom: 4 })
  }

  build() {
    Scroll() {
      Column() {
        Row() {
          Text(this.name)
            .fontSize(FONT_L)
            .fontWeight(FontWeight.Bold)
            .fontColor(COL_FG)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)
          Text(this.portCount.toString() + ' 个端口')
            .fontSize(FONT_XS)
            .fontColor(COL_ACCENT)
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)
        .padding({ bottom: SP_S })

        Column() {
          DetailCardHead({ title: '进程', paneOpacity: this.paneOpacity })
          Column() {
            if (this.pid.length > 0) {
              this.kv('PID', this.pid, COL_ACCENT)
            } else {
              Text('远端没有返回进程信息（-p 需要 root 才能看到别人的进程）。')
                .fontSize(FONT_XS)
                .fontColor(COL_FG_DIM)
                .width('100%')
            }
          }
          .width('100%')
          .padding(SP_S)
        }
        .width('100%')
        .borderRadius(RAD_XS)
        .border({ width: 1, color: COL_BORDER })
        .clip(true)

        Column() {
          DetailCardHead({ title: '占用的端口', paneOpacity: this.paneOpacity })
          Column() {
            Text(this.portsText)
              .fontSize(FONT_XS)
              .fontColor(COL_FG_2)
              .copyOption(CopyOptions.LocalDevice)
              .width('100%')
          }
          .width('100%')
          .padding(SP_S)
        }
        .width('100%')
        .borderRadius(RAD_XS)
        .border({ width: 1, color: COL_BORDER })
        .clip(true)
        .margin({ top: SP_S })

        // 结束进程：与底栏「终止进程」同一动作（SIGTERM + 二次确认）
        Button('结束进程')
          .type(BTN_TYPE)
          .width('100%')
          .height(34)
          .fontSize(FONT_XS)
          .backgroundColor(this.pid.length > 0 ? COL_RED : withAlpha(COL_RED, 70))
          .fontColor(Color.White)
          .enabled(this.pid.length > 0)
          .margin({ top: SP_S })
          .onClick((): void => {
            this.onKill();
          })
        if (this.pid.length === 0) {
          Text('这组端口没有可用的 PID —— 远端未返回进程信息（-p 需要 root 才能看到别人的进程），无法终止。')
            .fontSize(FONT_XS)
            .fontColor(COL_FG_DIM)
            .width('100%')
            .margin({ top: SP_XS })
        }
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
      .padding(SP_M)
    }
    .align(Alignment.Top)
    .width('100%')
    .height('100%')
    .scrollBar(BarState.Auto)
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// 主弹窗
// ─────────────────────────────────────────────────────────────────────────────

@Component
export struct PortUsageDialog {
  // ── 由 Index 持有的数据（单向流入）──
  // rows 带 @Watch：宿主每轮采集都会整表替换，选中项要跟着重新解析
  @Prop @Watch('onRowsChanged') rows: PortRow[] = [];
  @Prop hosts: PortHostOption[] = [];
  @Prop hostSel: string = '';
  @Prop hostLabel: string = '';
  @Prop busy: boolean = false;
  @Prop err: string = '';
  @Prop opMsg: string = '';
  @Prop collectedAt: number = 0;
  @Link dialogOpacity: number;

  // ── 上抛的动作 ──
  onPickHost: (sid: string) => void = (): void => {};
  onRefresh: () => void = (): void => {};
  onKill: (pid: string, force: boolean) => void = (): void => {};
  onClose: () => void = (): void => {};

  // ── 组件内的视图状态（不属于业务数据，换主机/刷新时保留）──
  @State selKey: string = '';
  @State kw: string = '';
  @State protoFilter: string = 'all';   // all | tcp | udp
  @State exposeOnly: boolean = false;
  @State viewMode: string = 'port';     // port | proc

  // ── 派生数据（一律落成 @State，理由见文件头）──
  @State viewRowsArr: PortRow[] = [];
  @State viewGroupsArr: PortProcGroup[] = [];
  @State selRowObj: PortRow | null = null;
  @State selGroupObj: PortProcGroup | null = null;
  @State selPortsText: string = '';
  @State killPidStr: string = '';
  @State killName: string = '';
  @State sumTotal: number = 0;
  @State sumListening: number = 0;
  @State sumExpose: number = 0;
  @State sumRisky: number = 0;

  aboutToAppear(): void {
    this.refreshDerived();
  }

  onRowsChanged(): void {
    this.refreshDerived();
  }

  /**
   * 重算全部派生状态。任何会影响列表/选中/统计的改动（筛选、搜索、切换视图、
   * 点击列表、宿主回填新数据）之后都要走一次。
   */
  private refreshDerived(): void {
    const rows = sortPorts(filterPorts(this.rows, this.kw, this.protoFilter, this.exposeOnly));
    const groups = groupPortsByProc(
      filterPorts(this.rows, this.kw, this.protoFilter, this.exposeOnly));
    this.viewRowsArr = rows;
    this.viewGroupsArr = groups;

    // 选中项：selKey 命不中时**回落到列表第一条**而不是留空 ——
    // 刷新后端口可能消失（比如刚被杀掉）、或用户改了筛选条件，
    // 这时详情区应该跟着落到新列表的第一条，而不是显示一片「未选中」。
    let row: PortRow | null = rows.length > 0 ? rows[0] : null;
    for (const r of rows) {
      if (portKey(r) === this.selKey) {
        row = r;
        break;
      }
    }
    let grp: PortProcGroup | null = groups.length > 0 ? groups[0] : null;
    for (const g of groups) {
      if (g.key === this.selKey) {
        grp = g;
        break;
      }
    }
    this.selRowObj = row;
    this.selGroupObj = grp;

    if (grp !== null) {
      // 端口清单预格式化成文本：高危行带标记，保住「一眼看出哪个口子危险」
      const lines: string[] = [];
      for (const r of grp.rows) {
        const flag = r.risky ? '⚠ 高危  ' : (r.expose ? '· 全网  ' : '        ');
        lines.push(flag + r.port.toString() + '  ' + r.proto + '  ' + scopeText(r.localAddr));
      }
      this.selPortsText = lines.join('\n');
    } else {
      this.selPortsText = '';
    }

    if (this.viewMode === 'proc') {
      this.killPidStr = grp === null ? '' : grp.pid;
      this.killName = grp === null ? '' : grp.name;
    } else {
      this.killPidStr = row === null ? '' : row.pid;
      this.killName = row === null ? '' : (row.procName.length > 0
        ? row.procName : ('端口 ' + row.port.toString()));
    }

    const s: PortSummary = summarizePorts(this.rows);
    this.sumTotal = s.total;
    this.sumListening = s.listening;
    this.sumExpose = s.expose;
    this.sumRisky = s.risky;
  }

  /** 选中一条（列表点击走这里） */
  private pick(key: string): void {
    if (this.selKey === key) {
      return;
    }
    this.selKey = key;
    this.refreshDerived();
  }

  private setProto(p: string): void {
    if (this.protoFilter === p) {
      return;
    }
    this.protoFilter = p;
    this.refreshDerived();
  }

  private toggleExposeOnly(): void {
    this.exposeOnly = !this.exposeOnly;
    this.refreshDerived();
  }

  private toggleViewMode(): void {
    this.viewMode = this.viewMode === 'port' ? 'proc' : 'port';
    // 两种视图的 key 语义不同（一条端口 vs 一个进程），旧选中项在新视图里无意义
    this.selKey = '';
    this.refreshDerived();
  }

  // ── 动作 ──────────────────────────────────────────────────────────────
  private toast(msg: string): void {
    this.getUIContext().getPromptAction().showToast({ message: msg });
  }

  private copyAll(): void {
    if (this.rows.length === 0) {
      this.toast('当前没有可复制的内容');
      return;
    }
    const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN,
      formatPortsText(this.rows, this.hostLabel));
    pasteboard.getSystemPasteboard().setData(data);
    this.toast('已复制 ' + this.rows.length.toString() + ' 条端口信息');
  }

  private copyRow(r: PortRow): void {
    const proc = r.pid.length > 0 ? r.procName + ' (PID ' + r.pid + ')' : '未知（权限不足）';
    const txt = r.localAddr + ':' + r.port.toString() + '  ' + r.proto + ' ' + r.state
      + '\n服务：' + r.service
      + '\n监听范围：' + scopeText(r.localAddr)
      + '\n进程：' + proc
      + '\n原始：' + r.raw;
    const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, txt);
    pasteboard.getSystemPasteboard().setData(data);
    this.toast('已复制');
  }

  private doKill(force: boolean): void {
    const pid = this.killPidStr;
    if (pid.length === 0) {
      this.toast('选中的条目没有可用的 PID');
      return;
    }
    const name = this.killName;
    const sig = force ? 'SIGKILL' : 'SIGTERM';
    const tail = force
      ? '进程无法拦截，可能丢失未落盘数据。'
      : '进程可自行清理后退出（推荐先试这一档）。';
    this.getUIContext().getPromptAction().showDialog({
      title: force ? '强制终止进程' : '终止进程',
      message: '向 PID ' + pid + (name.length > 0 ? '（' + name + '）' : '')
        + ' 发送 ' + sig + '。\n\n' + tail
        + '\n\n该进程占用的端口会一并释放；若它是被其它服务拉起的，可能立刻被重新拉起。',
      buttons: [
        { text: '取消', color: COL_FG_2 },
        { text: '终止', color: COL_RED },
      ],
    }).then((res: promptAction.ShowDialogSuccessResponse): void => {
      if (res.index === 1) {
        this.onKill(pid, force);
      }
    }).catch((): void => {
    });
  }

  // ── 左列表 ────────────────────────────────────────────────────────────
  @Builder
  listBody() {
    if (this.viewMode === 'proc') {
      List({ space: 2 }) {
        ForEach(this.viewGroupsArr, (g: PortProcGroup): void => {
          ListItem() {
            ProcLineItem({
              name: g.name,
              pid: g.pid,
              count: g.rows.length,
              selected: this.selKey === g.key,
              onPick: (): void => {
                this.pick(g.key);
              },
            })
          }
        }, (g: PortProcGroup): string => 'g-' + g.key)
      }
      .width('100%')
      .layoutWeight(1)
      .scrollBar(BarState.Auto)
      .padding(SP_XS)
    } else {
      List({ space: 2 }) {
        ForEach(this.viewRowsArr, (r: PortRow): void => {
          ListItem() {
            PortLineItem({
              port: r.port,
              proto: r.proto,
              procName: r.procName,
              service: r.service,
              state: r.state,
              pid: r.pid,
              risky: r.risky,
              expose: r.expose,
              selected: this.selKey === portKey(r),
              onPick: (): void => {
                this.pick(portKey(r));
              },
            })
          }
        }, (r: PortRow): string => portKey(r))
      }
      .width('100%')
      .layoutWeight(1)
      .scrollBar(BarState.Auto)
      .padding(SP_XS)
    }
  }

  // ── 右详情 ────────────────────────────────────────────────────────────
  @Builder
  emptyDetail() {
    Column() {
      Text(this.rows.length === 0
        ? '还没有采集到数据'
        : '左侧没有符合筛选条件的条目，右侧自然也没有详情 —— 试试放宽筛选或清空关键字')
        .fontSize(FONT_XS)
        .fontColor(COL_FG_DIM)
        .textAlign(TextAlign.Center)
        .width('100%')
    }
    .width('100%')
    .height('100%')
    .justifyContent(FlexAlign.Center)
    .padding(SP_L)
  }

  @Builder
  detailBody() {
    Column() {
      if (this.viewMode === 'proc') {
        if (this.selGroupObj !== null) {
          ProcDetailView({
            name: this.selGroupObj.name,
            pid: this.selGroupObj.pid,
            portCount: this.selGroupObj.rows.length,
            portsText: this.selPortsText,
            paneOpacity: this.dialogOpacity,
            onKill: (): void => {
              this.doKill(false);
            },
          })
        } else {
          this.emptyDetail()
        }
      } else {
        if (this.selRowObj !== null) {
          PortDetailView({
            port: this.selRowObj.port,
            proto: this.selRowObj.proto,
            state: this.selRowObj.state,
            localAddr: this.selRowObj.localAddr,
            peerAddr: this.selRowObj.peerAddr,
            service: this.selRowObj.service,
            procName: this.selRowObj.procName,
            pid: this.selRowObj.pid,
            raw: this.selRowObj.raw,
            risky: this.selRowObj.risky,
            expose: this.selRowObj.expose,
            paneOpacity: this.dialogOpacity,
            onCopy: (): void => {
              this.copyRow(this.curRowOrEmpty());
            },
            onKill: (): void => {
              this.doKill(false);
            },
          })
        } else {
          this.emptyDetail()
        }
      }
    }
    .layoutWeight(1)
    .height('100%')
    .border({ width: { left: 1 }, color: COL_BORDER })
  }

  private curRowOrEmpty(): PortRow {
    return this.selRowObj === null ? EMPTY_PORT_ROW : this.selRowObj;
  }

  // ── 顶部：主机 + 统计 + 筛选 ──────────────────────────────────────────
  @Builder
  headArea() {
    Column() {
      if (this.hosts.length > 1) {
        Scroll() {
          Row({ space: SP_XS }) {
            ForEach(this.hosts, (o: PortHostOption): void => {
              PortHostChip({
                label: o.label,
                on: o.sid === this.hostSel,
                onTap: (): void => {
                  if (o.sid !== this.hostSel) {
                    this.selKey = '';
                    this.onPickHost(o.sid);
                  }
                },
              })
            }, (o: PortHostOption): string => 'h-' + o.sid)
          }
        }
        .scrollable(ScrollDirection.Horizontal)
        .scrollBar(BarState.Off)
        .width('100%')
        .margin({ bottom: SP_S })
      }

      Row({ space: SP_XS }) {
        PortStatChip({ text: '共 ' + this.sumTotal.toString(), tint: COL_FG_2 })
        PortStatChip({ text: '监听 ' + this.sumListening.toString(), tint: COL_GREEN })
        PortStatChip({ text: '全网 ' + this.sumExpose.toString(), tint: COL_WARN })
        if (this.sumRisky > 0) {
          PortStatChip({ text: '高危 ' + this.sumRisky.toString(), tint: COL_RED })
        }
        Blank()
        if (this.busy) {
          Text('采集中…')
            .fontSize(FONT_XS)
            .fontColor(COL_ACCENT)
        } else if (this.collectedAt > 0) {
          Text(portClock(this.collectedAt))
            .fontSize(FONT_XS)
            .fontColor(COL_FG_DIM)
        }
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      // ── 危险汇总：一句话讲清「要不要现在处理」──
      if (this.sumRisky > 0) {
        Text('发现 ' + this.sumRisky.toString() + ' 个高危端口正暴露在所有网卡上，'
          + '建议优先处理（左侧已标红并排在最前）。')
          .fontSize(FONT_XS)
          .fontColor(COL_RED)
          .width('100%')
          .padding(SP_S)
          .backgroundColor(withAlpha(COL_RED, 22))
          .borderRadius(RAD_XS)
          .margin({ top: SP_S })
      } else if (this.sumExpose > 0) {
        Text('有 ' + this.sumExpose.toString() + ' 个端口监听在所有网卡上（同网段可见），'
          + '其中没有命中常见高危服务。')
          .fontSize(FONT_XS)
          .fontColor(COL_FG_DIM)
          .width('100%')
          .margin({ top: SP_S })
      }

      // ── 搜索：独占一行。早先与 5 个筛选按钮挤在同一 Row 里，窄屏下输入框被压到
      //    只剩几十 vp，placeholder「端口 / 进程 / 服务」被截成半截 ──
      TextInput({ text: this.kw, placeholder: '端口 / 进程 / 服务' })
        .type(InputType.Normal)
        .fontSize(FONT_XS)
        .height(34)
        .width('100%')
        .padding({ left: SP_S, right: SP_S })
        .backgroundColor(withAlpha(COL_PANEL, 150))
        .borderRadius(RAD_XS)
        .margin({ top: SP_S })
        .onChange((v: string): void => {
          this.kw = v;
          this.refreshDerived();
        })

      // ── 筛选：另一行。协议三个靠左（它们改的是「看哪些行」），
      //    「仅全网」与视图切换靠右（它们改的是「怎么看」）—— 两组的语义不同，
      //    拉开距离后误按的概率也低一些。
      //    外层用 wrap + SpaceBetween 而不是 Row + Blank：窄屏放不下时第二组换行
      //    贴左，而不是被挤出边界裁掉。
      Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.SpaceBetween }) {
        Row({ space: SP_XS }) {
          PortChip({
            label: '全部', on: this.protoFilter === 'all',
            onTap: (): void => {
              this.setProto('all');
            },
          })
          PortChip({
            label: 'TCP', on: this.protoFilter === 'tcp',
            onTap: (): void => {
              this.setProto('tcp');
            },
          })
          PortChip({
            label: 'UDP', on: this.protoFilter === 'udp',
            onTap: (): void => {
              this.setProto('udp');
            },
          })
        }
        Row({ space: SP_XS }) {
          PortChip({
            label: '仅全网', on: this.exposeOnly,
            onTap: (): void => {
              this.toggleExposeOnly();
            },
          })
          PortChip({
            label: this.viewMode === 'port' ? '按进程' : '按端口', on: false,
            onTap: (): void => {
              this.toggleViewMode();
            },
          })
        }
      }
      .width('100%')
      .margin({ top: SP_S })
    }
    .width('100%')
    .padding({ left: SP_M, right: SP_M, top: SP_S, bottom: SP_S })
  }

  // ── 底部操作条 ────────────────────────────────────────────────────────
  @Builder
  footArea() {
    Column() {
      if (this.opMsg.length > 0) {
        Text(this.opMsg)
          .fontSize(FONT_XS)
          .fontColor(COL_FG_2)
          .width('100%')
          .padding({ bottom: SP_S })
      }
      Row({ space: SP_S }) {
        Text(this.killPidStr.length > 0
          ? '目标：' + this.killName + ' (PID ' + this.killPidStr + ')'
          : '左侧选中一条后即可终止其占用进程')
          .fontSize(FONT_XS)
          .fontColor(COL_FG_DIM)
          .layoutWeight(1)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Button('刷新')
          .type(BTN_TYPE)
          .height(34)
          .fontSize(FONT_XS)
          .backgroundColor(T_BTN_SECONDARY)
          .fontColor(COL_FG)
          .onClick((): void => {
            this.onRefresh();
          })
        Button('复制全表')
          .type(BTN_TYPE)
          .height(34)
          .fontSize(FONT_XS)
          .backgroundColor(T_BTN_SECONDARY)
          .fontColor(COL_FG)
          .onClick((): void => {
            this.copyAll();
          })
        // 一键杀死占用进程：主入口按用户要求的「底部一个按钮」，SIGKILL 作为副档
        Button('终止进程')
          .type(BTN_TYPE)
          .height(34)
          .fontSize(FONT_XS)
          .backgroundColor(this.killPidStr.length > 0 ? COL_RED : withAlpha(COL_RED, 70))
          .fontColor(Color.White)
          .enabled(this.killPidStr.length > 0)
          .onClick((): void => {
            this.doKill(false);
          })
        Button('强制终止')
          .type(BTN_TYPE)
          .height(34)
          .fontSize(FONT_XS)
          .backgroundColor(withAlpha(COL_RED, this.killPidStr.length > 0 ? 90 : 50))
          .fontColor(Color.White)
          .enabled(this.killPidStr.length > 0)
          .onClick((): void => {
            this.doKill(true);
          })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
    }
    .width('100%')
    .padding({ left: SP_M, right: SP_M, top: SP_S, bottom: SP_M })
    .border({ width: { top: 1 }, color: COL_BORDER })
  }

  // ── 主体 ──────────────────────────────────────────────────────────────
  @Builder
  body() {
    Column() {
      this.headArea()

      // 采集失败的说明（远端掉线 / 缺工具都走这里，绝不静默给个空表）
      if (this.err.length > 0) {
        Text(this.err)
          .fontSize(FONT_XS)
          .fontColor(COL_RED)
          .width('100%')
          .padding(SP_S)
          .backgroundColor(withAlpha(COL_RED, 20))
          .borderRadius(RAD_XS)
          .margin({ left: SP_M, right: SP_M, bottom: SP_S })
      } else if (this.rows.length === 0 && this.collectedAt > 0 && !this.busy) {
        Text('采集完成，但没有解析到任何端口条目 —— 可能是远端缺少 ss / netstat，'
          + '也可能这台机器确实没有对外监听的端口。可点「刷新」重试，'
          + '或先在终端里直接执行 ss -tulpn 看看。')
          .fontSize(FONT_XS)
          .fontColor(COL_WARN)
          .width('100%')
          .padding(SP_S)
          .backgroundColor(withAlpha(COL_WARN, 20))
          .borderRadius(RAD_XS)
          .margin({ left: SP_M, right: SP_M, bottom: SP_S })
      }

      Row() {
        Column() {
          this.listBody()
        }
        .width(LIST_W_RATIO)
        .constraintSize({ minWidth: LIST_MIN_W, maxWidth: LIST_MAX_W })
        .height('100%')

        this.detailBody()
      }
      .width('100%')
      .layoutWeight(1)
      .alignItems(VerticalAlign.Top)

      this.footArea()
    }
    .width('100%')
    .height('100%')
  }

  build() {
    DialogShell({
      title: '端口占用' + (this.hostLabel.length > 0 ? ' · ' + this.hostLabel : ''),
      widthRatio: '96%',
      maxWidthCap: PANEL_MAX_W,
      panelFixedHeight: '84%',
      panelBase: COL_PANEL,
      dialogOpacity: this.dialogOpacity,
      panelDraggable: true,
      onClose: (): void => {
        this.onClose();
      },
      content: (): void => {
        this.body()
      },
    })
  }
}
