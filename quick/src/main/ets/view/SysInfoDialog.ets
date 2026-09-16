// 详细系统信息弹窗（从 Index.ets 抽出）
// 数据整体封装在 SysInfoState（@Observed）中，由父组件以 @ObjectLink 传入。
// 注意：UI 中一律直接访问 this.info.xxx，不要再用方法包一层读取，否则 ArkUI
// 无法追踪依赖、数据到达后不会刷新。
//
// P2：外壳（蒙层 / 面板 / 标题栏 / 关闭按钮 / 进场动效）交给 DialogShell，
// 本组件只保留「标题栏以下」的信息卡片。
// 原实现的两处问题随之修掉：
//   1. 蒙层 Column 没有设 backgroundColor，背后终端完全不压暗，视觉上不像模态；
//   2. 标题栏关闭按钮是裸 SymbolGlyph(24×24)，没有热区与点击反馈（与 P1 基线不符）。
import { T_TEXT_PRIMARY, T_TEXT_MUTED, T_TEXT_SECONDARY, T_BORDER_SUBTLE,
  T_ACCENT, T_SUCCESS, FONT_XS, RAD_XS, T_BG_ELEVATED, withAlpha, SP_M, SP_S } from '../model/Theme';
import { SysInfoState } from '../model/SysInfoState';
import { SysCpuUsage, SysMemRow, SysSwapRow, SysNetRow, SysFsRow } from '../model/TermTab';
import { DialogShell } from './DialogShell';

const COL_FG: string = T_TEXT_PRIMARY;
const COL_FG_DIM: string = T_TEXT_MUTED;
const COL_ACCENT: string = T_ACCENT;
const COL_GREEN: string = T_SUCCESS;
const COL_BORDER: string = T_BORDER_SUBTLE;
const COL_PANEL: string = T_BG_ELEVATED;

// 面板宽度上限（vp）与原实现一致：比例宽 + 数值封顶
const PANEL_MAX_W = 720;

@Component
export struct SysInfoDialog {
  @ObjectLink info: SysInfoState;
  // 标题栏主机名后缀（父组件由 activeTab 计算后传入）
  host: string = '';
  // 面板与卡片标题底色由外壳经 withAlpha 按本值合成，故改单向传值（原为 @Link）
  @Prop dialogOpacity: number = 30;
  @StorageProp('dialogPanel') dialogPanel: string = COL_PANEL;
  onClose: () => void = (): void => {};

  @Builder
  sysInfoCardHead(title: string) {
    Text(title)
      .fontSize(FONT_XS)
      .fontWeight(FontWeight.Bold)
      .fontColor(COL_FG)
      .width('100%')
      .padding({ left: SP_M, right: SP_M, top: SP_S, bottom: SP_S })
      .backgroundColor(withAlpha(this.dialogPanel, this.dialogOpacity))
      .border({ width: { bottom: 1 }, color: COL_BORDER })
  }

  // Overview 双栏单元格：灰色标签 + 白色值（长值最多两行省略）
  @Builder
  sysInfoPairCell(k: string, v: string) {
    Row() {
      Text(k)
        .fontSize(FONT_XS)
        .fontColor(COL_FG_DIM)
        .width(60)
      Text(v)
        .fontSize(FONT_XS)
        .fontColor(COL_FG)
        .layoutWeight(1)
        .maxLines(2)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    .alignItems(VerticalAlign.Top)
    .layoutWeight(1)
  }

  @Builder
  sysInfoOverviewRow(k1: string, v1: string, k2: string, v2: string) {
    Row() {
      this.sysInfoPairCell(k1, v1)
      this.sysInfoPairCell(k2, v2)
    }
    .width('100%')
    .padding({ left: SP_M, right: SP_M, top: SP_S, bottom: SP_S })
    .border({ width: { bottom: 1 }, color: COL_BORDER })
    .alignItems(VerticalAlign.Center)
  }

  // 表格行：cells 值数组 + weights 列权重（首列左对齐，其余居中）
  @Builder
  sysInfoTableRow(cells: string[], weights: number[], header: boolean) {
    Row() {
      ForEach(cells, (c: string, i: number) => {
        Text(c)
          .fontSize(FONT_XS)
          .fontColor(header ? COL_FG_DIM : COL_FG)
          .maxLines(2)
          .textAlign(i === 0 ? TextAlign.Start : TextAlign.Center)
          .layoutWeight(weights[i] > 0 ? weights[i] : 1)
          .padding({ right: i === 0 ? SP_S : 2 })
      }, (c: string, i: number): string => i + '|' + c)
    }
    .width('100%')
    .padding({ left: SP_M, right: SP_M, top: SP_S, bottom: SP_S })
    .backgroundColor(header ? withAlpha(this.dialogPanel, this.dialogOpacity) : Color.Transparent)
    .border({ width: { bottom: 1 }, color: COL_BORDER })
  }

  @Builder
  sysInfoOverviewCard() {
    Column() {
      this.sysInfoCardHead('Overview')
      ForEach(this.info.overviewRows, (r: string[]) => {
        this.sysInfoOverviewRow(r[0], r[1], r[2], r[3])
      }, (r: string[]): string => 'ov|' + r[0])
    }
    .width('100%')
    .backgroundColor(Color.Transparent)
    .borderRadius(RAD_XS)
    .border({ width: 1, color: COL_BORDER })
    .clip(true)
  }

  @Builder
  sysInfoCpuCard() {
    Column() {
      this.sysInfoCardHead('CPU')
      this.sysInfoTableRow(['名称', '核心数', '频率', '缓存', 'BogoMips'], [4, 1, 1, 1.5, 1.5], true)
      ForEach(this.info.cpuCells.length > 0 ? [this.info.cpuCells] : [], (cells: string[]) => {
        this.sysInfoTableRow(cells, [4, 1, 1, 1.5, 1.5], false)
      }, (cells: string[]): string => 'cpu|' + cells.join('|'))
    }
    .width('100%')
    .margin({ top: SP_M })
    .backgroundColor(Color.Transparent)
    .borderRadius(RAD_XS)
    .border({ width: 1, color: COL_BORDER })
    .clip(true)
  }

  @Builder
  sysInfoGpuCard() {
    Column() {
      this.sysInfoCardHead('GPU')
      if (this.info.gpuCells.length === 0) {
        Text('暂无数据')
          .fontSize(FONT_XS)
          .fontColor(COL_FG_DIM)
          .width('100%')
          .padding(SP_M)
      } else {
        this.sysInfoTableRow(['名称', '厂商', '驱动', '内存'], [4, 2, 2, 2], true)
        ForEach([this.info.gpuCells], (cells: string[]) => {
          this.sysInfoTableRow(cells, [4, 2, 2, 2], false)
        }, (cells: string[]): string => 'gpu|' + cells.join('|'))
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
  sysInfoCpuUsageRows(c: SysCpuUsage) {
    this.sysInfoTableRow([c.user, c.system, c.nice, c.idle, c.other], [1, 1, 1, 1, 3], false)
  }

  // CPU 占用分项（一次性 jiffies 快照）
  @Builder
  sysInfoCpuUsageCard() {
    Column() {
      this.sysInfoCardHead('CPU 占用')
      this.sysInfoTableRow(['用户', 'System', 'Nice', 'Idle', 'IO / IRQ / SoftIRQ / Steal'], [1, 1, 1, 1, 3], true)
      if (this.info.cpu !== null) {
        this.sysInfoCpuUsageRows(this.info.cpu as SysCpuUsage)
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
  sysInfoMemRows(m: SysMemRow) {
    this.sysInfoTableRow([m.total, m.used, m.free, m.usage, m.cache], [1, 1, 1, 1, 1], false)
  }

  @Builder
  sysInfoSwapRows(s: SysSwapRow) {
    this.sysInfoTableRow([s.total, s.used, s.free, s.usage], [1, 1, 1, 1], false)
  }

  // 内存 + 交换：双列并排
  @Builder
  sysInfoMemSwapCard() {
    Row() {
      Column() {
        this.sysInfoCardHead('内存')
        this.sysInfoTableRow(['总计', '已用', '空闲', '占用', '缓存'], [1, 1, 1, 1, 1], true)
        if (this.info.mem !== null) {
          this.sysInfoMemRows(this.info.mem as SysMemRow)
        }
      }
      .layoutWeight(1)
      .backgroundColor(Color.Transparent)
      .borderRadius(RAD_XS)
      .border({ width: 1, color: COL_BORDER })
      .clip(true)
      Column() {
        this.sysInfoCardHead('交换')
        this.sysInfoTableRow(['总计', '已用', '空闲', '占用'], [1, 1, 1, 1], true)
        if (this.info.swap !== null) {
          this.sysInfoSwapRows(this.info.swap as SysSwapRow)
        }
      }
      .layoutWeight(1)
      .margin({ left: SP_M })
      .backgroundColor(Color.Transparent)
      .borderRadius(RAD_XS)
      .border({ width: 1, color: COL_BORDER })
      .clip(true)
    }
    .width('100%')
    .alignItems(VerticalAlign.Top)
    .margin({ top: SP_M })
  }

  // 网络接口：全部网卡收发累计（一次性快照无速率，速率列 '-'）
  @Builder
  sysInfoNetCard() {
    Column() {
      this.sysInfoCardHead('网络接口')
      this.sysInfoTableRow(['名称', '发送', '接收', '发送速率', '接收速率'], [1.5, 1, 1, 1, 1], true)
      ForEach(this.info.nets, (n: SysNetRow) => {
        this.sysInfoTableRow([n.name, n.sent, n.recv, n.sentRate, n.recvRate], [1.5, 1, 1, 1, 1], false)
      }, (n: SysNetRow): string => 'net|' + n.name)
      if (this.info.nets.length === 0 && !this.info.loading) {
        Text('暂无数据')
          .fontSize(FONT_XS)
          .fontColor(COL_FG_DIM)
          .width('100%')
          .padding(SP_M)
      }
    }
    .width('100%')
    .margin({ top: SP_M })
    .backgroundColor(Color.Transparent)
    .borderRadius(RAD_XS)
    .border({ width: 1, color: COL_BORDER })
    .clip(true)
  }

  // 文件系统：df 全量行（设备 / 大小 / 已用 / 可用 / 挂载点）
  @Builder
  sysInfoFsCard() {
    Column() {
      this.sysInfoCardHead('文件系统')
      this.sysInfoTableRow(['名称', '大小', '已用', '可用', '挂载点'], [2, 1, 1, 1, 1.5], true)
      ForEach(this.info.fss, (f: SysFsRow) => {
        this.sysInfoTableRow([f.name, f.size, f.used, f.avail, f.mount], [2, 1, 1, 1, 1.5], false)
      }, (f: SysFsRow): string => 'fs|' + f.name + '|' + f.mount)
      if (this.info.fss.length === 0 && !this.info.loading) {
        Text('暂无数据')
          .fontSize(FONT_XS)
          .fontColor(COL_FG_DIM)
          .width('100%')
          .padding(SP_M)
      }
    }
    .width('100%')
    .margin({ top: SP_M })
    .backgroundColor(Color.Transparent)
    .borderRadius(RAD_XS)
    .border({ width: 1, color: COL_BORDER })
    .clip(true)
  }

  // 面板固定高度（原实现写死 82%），故内容区用 layoutWeight(1) 吃满剩余高度
  @Builder
  sysInfoBody() {
    Scroll() {
      Column() {
        this.sysInfoOverviewCard()
        this.sysInfoCpuCard()
        this.sysInfoGpuCard()
        this.sysInfoCpuUsageCard()
        this.sysInfoMemSwapCard()
        this.sysInfoNetCard()
        this.sysInfoFsCard()
        if (this.info.loading) {
          Text('采集中...')
            .fontSize(FONT_XS)
            .fontColor(COL_FG_DIM)
            .width('100%')
            .textAlign(TextAlign.Center)
            .padding(SP_M)
        } else if (Object.keys(this.info.kv).length === 0) {
          Text('获取失败')
            .fontSize(FONT_XS)
            .fontColor(COL_FG_DIM)
            .width('100%')
            .textAlign(TextAlign.Center)
            .padding(SP_M)
        }
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
      .padding(SP_M)
    }
    .align(Alignment.Top)
    .layoutWeight(1)
    .width('100%')
    .scrollBar(BarState.Auto)
  }

  build() {
    DialogShell({
      title: '系统信息' + this.host,
      maxWidthCap: PANEL_MAX_W,
      panelFixedHeight: '82%',
      panelBase: this.dialogPanel,
      dialogOpacity: this.dialogOpacity,
      onClose: (): void => {
        this.onClose();
      },
      // 面板可拖动
      panelDraggable: true,
      content: (): void => {
        this.sysInfoBody()
      },
    })
  }
}
