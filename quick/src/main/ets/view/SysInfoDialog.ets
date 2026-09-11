// 详细系统信息弹窗（从 Index.ets 抽出）
// 数据整体封装在 SysInfoState（@Observed）中，由父组件以 @ObjectLink 传入。
// 注意：UI 中一律直接访问 this.info.xxx，不要再用方法包一层读取，否则 ArkUI
// 无法追踪依赖、数据到达后不会刷新。
import { T_TEXT_PRIMARY, T_TEXT_MUTED, T_TEXT_SECONDARY, T_BORDER_SUBTLE,
  T_BORDER_STRONG, T_ACCENT, T_SUCCESS, FS_XS, FS_SM, FS_MD, RADIUS_SM, RADIUS_MD,
  T_BG_ELEVATED } from '../model/Theme';
import { SysInfoState } from '../model/SysInfoState';
import { SysCpuUsage, SysMemRow, SysSwapRow, SysNetRow, SysFsRow } from '../model/TermTab';

const COL_FG: string = T_TEXT_PRIMARY;
const COL_FG_DIM: string = T_TEXT_MUTED;
const COL_ACCENT: string = T_ACCENT;
const COL_GREEN: string = T_SUCCESS;
const COL_BORDER: string = T_BORDER_SUBTLE;
const COL_PANEL: string = T_BG_ELEVATED;

@Component
export struct SysInfoDialog {
  @ObjectLink info: SysInfoState;
  // 标题栏主机名后缀（父组件由 activeTab 计算后传入）
  host: string = '';
  @Link dialogOpacity: number;
  @StorageProp('dialogPanel') dialogPanel: string = COL_PANEL;
  onClose: () => void = (): void => {};

  private panelBlur(hex: string): string {
    const a = Math.round(Math.min(100, Math.max(0, this.dialogOpacity)) * 2.55)
      .toString(16).padStart(2, '0');
    return '#' + a + hex.substring(1);
  }

  @Builder
  sysInfoCardHead(title: string) {
    Text(title)
      .fontSize(FS_SM)
      .fontWeight(FontWeight.Bold)
      .fontColor(COL_FG)
      .width('100%')
      .padding({ left: 12, right: 12, top: 8, bottom: 8 })
      .backgroundColor(this.panelBlur(this.dialogPanel))
      .border({ width: { bottom: 1 }, color: COL_BORDER })
  }

  // Overview 双栏单元格：灰色标签 + 白色值（长值最多两行省略）
  @Builder
  sysInfoPairCell(k: string, v: string) {
    Row() {
      Text(k)
        .fontSize(FS_XS)
        .fontColor(COL_FG_DIM)
        .width(60)
      Text(v)
        .fontSize(FS_XS)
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
    .padding({ left: 12, right: 12, top: 6, bottom: 6 })
    .border({ width: { bottom: 1 }, color: COL_BORDER })
    .alignItems(VerticalAlign.Center)
  }

  // 表格行：cells 值数组 + weights 列权重（首列左对齐，其余居中）
  @Builder
  sysInfoTableRow(cells: string[], weights: number[], header: boolean) {
    Row() {
      ForEach(cells, (c: string, i: number) => {
        Text(c)
          .fontSize(FS_XS)
          .fontColor(header ? COL_FG_DIM : COL_FG)
          .maxLines(2)
          .textAlign(i === 0 ? TextAlign.Start : TextAlign.Center)
          .layoutWeight(weights[i] > 0 ? weights[i] : 1)
          .padding({ right: i === 0 ? 6 : 2 })
      }, (c: string, i: number): string => i + '|' + c)
    }
    .width('100%')
    .padding({ left: 12, right: 12, top: 6, bottom: 6 })
    .backgroundColor(header ? this.panelBlur(this.dialogPanel) : Color.Transparent)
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
    .borderRadius(RADIUS_SM)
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
    .margin({ top: 10 })
    .backgroundColor(Color.Transparent)
    .borderRadius(RADIUS_SM)
    .border({ width: 1, color: COL_BORDER })
    .clip(true)
  }

  @Builder
  sysInfoGpuCard() {
    Column() {
      this.sysInfoCardHead('GPU')
      if (this.info.gpuCells.length === 0) {
        Text('暂无数据')
          .fontSize(FS_XS)
          .fontColor(COL_FG_DIM)
          .width('100%')
          .padding(12)
      } else {
        this.sysInfoTableRow(['名称', '厂商', '驱动', '内存'], [4, 2, 2, 2], true)
        ForEach([this.info.gpuCells], (cells: string[]) => {
          this.sysInfoTableRow(cells, [4, 2, 2, 2], false)
        }, (cells: string[]): string => 'gpu|' + cells.join('|'))
      }
    }
    .width('100%')
    .margin({ top: 10 })
    .backgroundColor(Color.Transparent)
    .borderRadius(RADIUS_SM)
    .border({ width: 1, color: COL_BORDER })
    .clip(true)
  }

  @Builder
  sysInfoCpuUsageRows(c: SysCpuUsage) {
    this.sysInfoTableRow([c.user, c.system, c.nice, c.idle, c.other], [1, 1, 1, 1, 3], false)
  }

  // CPU 占用分项（一次性 jiffies 快照，对齐 meatshell CPU usage 卡）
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
    .margin({ top: 10 })
    .backgroundColor(Color.Transparent)
    .borderRadius(RADIUS_SM)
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

  // 内存 + 交换：双列并排（对齐 meatshell 两张并排 TableCard）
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
      .borderRadius(RADIUS_SM)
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
      .margin({ left: 10 })
      .backgroundColor(Color.Transparent)
      .borderRadius(RADIUS_SM)
      .border({ width: 1, color: COL_BORDER })
      .clip(true)
    }
    .width('100%')
    .alignItems(VerticalAlign.Top)
    .margin({ top: 10 })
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
          .fontSize(FS_XS)
          .fontColor(COL_FG_DIM)
          .width('100%')
          .padding(12)
      }
    }
    .width('100%')
    .margin({ top: 10 })
    .backgroundColor(Color.Transparent)
    .borderRadius(RADIUS_SM)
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
          .fontSize(FS_XS)
          .fontColor(COL_FG_DIM)
          .width('100%')
          .padding(12)
      }
    }
    .width('100%')
    .margin({ top: 10 })
    .backgroundColor(Color.Transparent)
    .borderRadius(RADIUS_SM)
    .border({ width: 1, color: COL_BORDER })
    .clip(true)
  }


  build() {
    Stack({ alignContent: Alignment.Center }) {
      Column()
        .width('100%')
        .height('100%')
        .onClick((): void => {
          this.onClose();
        })
      Column() {
        Row() {
          Text('系统信息' +
            this.host)
            .fontSize(FS_SM)
            .fontColor(COL_FG_DIM)
            .layoutWeight(1)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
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
        .padding({ left: 14, right: 10, top: 10, bottom: 8 })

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
                .fontSize(FS_XS)
                .fontColor(COL_FG_DIM)
                .width('100%')
                .textAlign(TextAlign.Center)
                .padding(12)
            } else if (Object.keys(this.info.kv).length === 0) {
              Text('获取失败')
                .fontSize(FS_XS)
                .fontColor(COL_FG_DIM)
                .width('100%')
                .textAlign(TextAlign.Center)
                .padding(12)
              }
            }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
          .padding(12)
          }
        .align(Alignment.Top)
        .layoutWeight(1)
        .width('100%')
        .scrollBar(BarState.Auto)
      }
      .constraintSize({ maxWidth: 720 })
      .width('88%')
      .height('82%')
      .backgroundColor(this.panelBlur(this.dialogPanel))
      .backdropBlur(24)
      .borderRadius(RADIUS_MD)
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
