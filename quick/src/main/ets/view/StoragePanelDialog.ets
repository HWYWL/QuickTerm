/**
 * 存储占用与清理面板（插件中心 →「存储清理」→「打开」）。
 *
 * 解决的问题：应用把四类东西长期写在沙箱里，而界面上从来没有一处能看到**它们各占多少**，
 * 更没有清理入口。其中最要紧的是会话录像 —— 轮转只换新文件、从不过期删除，
 * 录几个月就是几百 MB，而用户此前唯一的办法是去文件管理器里猜。
 *
 * 数据全部来自 model/StorageUsage.ets（扫描 + 清理都在那里，本组件只渲染与上抛动作）。
 * 清理动作背后有三条安全边界（数据库本体不删、缓存只删白名单前缀、只删静置超过 10 分钟的
 * 临时文件），界面上的说明文字与它们是同一套口径 —— 改文案时别把它们说软化，
 * 用户是据此判断「按下去会不会丢东西」的。
 */
import { FONT_XS, FONT_S, RAD_S, SP_XS, SP_S, SP_M, SP_L, withAlpha,
  BTN_TYPE, T_BTN_SECONDARY } from '../model/Theme';
import { FormatUtil } from '../model/FormatUtil';
import { StorageReport, StorageItem, SK_RECORDINGS, CACHE_MIN_AGE_MS } from '../model/StorageUsage';
import { DialogShell } from './DialogShell';

// 颜色别名一律以别名导入 token（export let + 实时绑定），随外观主题切换
import { T_TEXT_PRIMARY as COL_FG, T_TEXT_MUTED as COL_FG_DIM,
  T_ACCENT as COL_ACCENT, T_BG_PANEL_ALT as COL_CARD, T_BG_ELEVATED as COL_PANEL,
  T_BORDER_SUBTLE as COL_BORDER, T_DANGER as COL_RED, T_SUCCESS as COL_GREEN,
  T_WARNING as COL_WARN } from '../model/Theme';

@Component
export struct StoragePanelDialog {
  report: StorageReport = {
    items: [], totalBytes: 0, cleanableBytes: 0, freeBytes: -1, partitionBytes: -1, scannedAt: 0,
  };
  /** 正在扫描 / 清理（此时禁用所有按钮，避免重复触发） */
  busy: boolean = false;
  /** 上一次清理的结果文案（空串 = 本次还没清过） */
  lastClean: string = '';
  @Link dialogOpacity: number;
  onRescan: () => void = (): void => {};
  /** 清某一行（key 见 StorageUsage 的 SK_*） */
  onClean: (key: string) => void = (): void => {};
  onCleanAll: () => void = (): void => {};
  /** 清录像：keepDays <= 0 表示全清 */
  onCleanRecordings: (keepDays: number) => void = (): void => {};
  onClose: () => void = (): void => {};

  private sizeText(bytes: number): string {
    return FormatUtil.fmtSize(bytes);
  }

  /** 分区占用比例（0~100）；拿不到 statfs 时返回 -1 */
  private usedPercent(): number {
    if (this.report.partitionBytes <= 0 || this.report.freeBytes < 0) {
      return -1;
    }
    const used = this.report.partitionBytes - this.report.freeBytes;
    return Math.max(0, Math.min(100, Math.round(used / this.report.partitionBytes * 100)));
  }

  /** 顶部分区条：总容量 / 已用 / 剩余 + 应用占用里可清理的部分 */
  @Builder
  partitionBar() {
    Column({ space: SP_XS }) {
      Row({ space: SP_S }) {
        Text('分区')
          .fontSize(FONT_XS)
          .fontColor(COL_FG_DIM)
          .width(56)
        Text(this.report.partitionBytes > 0
          ? (this.sizeText(this.report.partitionBytes - this.report.freeBytes) + ' 已用 / '
            + this.sizeText(this.report.partitionBytes) + '，剩余 '
            + this.sizeText(this.report.freeBytes))
          : '读不到分区容量（statvfs 不可用）')
          .fontSize(FONT_XS)
          .fontColor(COL_FG)
          .layoutWeight(1)
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      if (this.usedPercent() >= 0) {
        // 只用一条比例条：分区容量动辄几百 G，画成饼图没有信息量
        Row() {
          Row()
            .height('100%')
            .width(this.usedPercent().toString() + '%')
            .backgroundColor(this.usedPercent() > 90 ? COL_RED : COL_ACCENT)
        }
        .width('100%')
        .height(6)
        .borderRadius(3)
        .backgroundColor(withAlpha(COL_FG_DIM, 30))
      }

      Row({ space: SP_S }) {
        Text('应用')
          .fontSize(FONT_XS)
          .fontColor(COL_FG_DIM)
          .width(56)
        Text('沙箱数据 ' + this.sizeText(this.report.totalBytes)
          + '，其中可清理 ' + this.sizeText(this.report.cleanableBytes))
          .fontSize(FONT_XS)
          .fontColor(this.report.cleanableBytes > 0 ? COL_ACCENT : COL_FG)
          .layoutWeight(1)
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .padding(SP_M)
    .borderRadius(RAD_S)
    .backgroundColor(COL_CARD)
    .border({ width: 1, color: COL_BORDER })
  }

  /** 一行：名称 + 占用 + 文件数 + 说明 + 清理入口 */
  @Builder
  itemRow(item: StorageItem) {
    Column({ space: SP_XS }) {
      Row({ space: SP_S }) {
        Text(item.label)
          .fontSize(FONT_S)
          .fontColor(COL_FG)
          .layoutWeight(1)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(this.sizeText(item.bytes))
          .fontSize(FONT_S)
          .fontColor(item.bytes > 0 ? COL_FG : COL_FG_DIM)
        if (item.cleanable && item.key !== SK_RECORDINGS) {
          Text('清理')
            .fontSize(FONT_XS)
            .fontColor(this.busy ? COL_FG_DIM : COL_ACCENT)
            .padding({ left: SP_S, right: SP_S, top: SP_XS, bottom: SP_XS })
            .borderRadius(RAD_S)
            .border({ width: 1, color: COL_BORDER })
            .onClick((): void => {
              if (!this.busy) {
                this.onClean(item.key);
              }
            })
        }
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      Text(item.note)
        .fontSize(FONT_XS)
        .fontColor(COL_FG_DIM)
        .width('100%')

      // 录像不给「一键清」：删多少必须由人明确选保留期（下方三个按钮）。
      // 这是四类里唯一「删了会丢用户自己产生的内容」的一项
      if (item.key === SK_RECORDINGS && item.bytes > 0) {
        Text('录像请在下方选择保留天数后清理（不会并入「清理全部可清理项」）')
          .fontSize(FONT_XS)
          .fontColor(COL_WARN)
          .width('100%')
      }

      if (item.files > 0) {
        Text(item.files.toString() + ' 个文件'
          + (item.newestMs > 0
            ? '，最新 ' + this.fmtWhen(item.newestMs)
              + (item.oldestMs > 0 ? '，最早 ' + this.fmtWhen(item.oldestMs) : '')
            : ''))
          .fontSize(FONT_XS)
          .fontColor(COL_FG_DIM)
          .width('100%')
      }
      if (item.detail.length > 0) {
        Text(item.detail)
          .fontSize(FONT_XS)
          .fontColor(COL_FG_DIM)
          .width('100%')
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .padding({ left: SP_M, right: SP_M, top: SP_S, bottom: SP_S })
    .borderRadius(RAD_S)
    .backgroundColor(COL_CARD)
    .border({ width: 1, color: COL_BORDER })
  }

  /** 时间简述：多久以前（比绝对时间更能让人判断「这是不是老垃圾」） */
  private fmtWhen(ms: number): string {
    const diff = Date.now() - ms;
    if (diff < 0) {
      return '刚刚';
    }
    const min = Math.floor(diff / 60000);
    if (min < 60) {
      return min.toString() + ' 分钟前';
    }
    const hour = Math.floor(min / 60);
    if (hour < 24) {
      return hour.toString() + ' 小时前';
    }
    return Math.floor(hour / 24).toString() + ' 天前';
  }

  @Builder
  body() {
    Column({ space: SP_S }) {
      this.partitionBar()

      Scroll() {
        Column({ space: SP_S }) {
          ForEach(this.report.items, (item: StorageItem): void => {
            this.itemRow(item)
          }, (item: StorageItem): string => item.key + item.bytes.toString() + item.files.toString())
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
      }
      .width('100%')
      .layoutWeight(1)
      .align(Alignment.TopStart)
      .scrollBar(BarState.Auto)

      if (this.lastClean.length > 0) {
        Text(this.lastClean)
          .fontSize(FONT_XS)
          .fontColor(COL_GREEN)
          .width('100%')
      }

      // 录像是最容易失控的一项，单独给「按保留天数清理」的入口（不需要每次都全清）
      Row({ space: SP_S }) {
        Text('录像保留')
          .fontSize(FONT_XS)
          .fontColor(COL_FG_DIM)
        Text('最近 7 天')
          .fontSize(FONT_XS)
          .fontColor(this.busy ? COL_FG_DIM : COL_WARN)
          .padding({ left: SP_S, right: SP_S, top: 3, bottom: 3 })
          .borderRadius(RAD_S)
          .border({ width: 1, color: COL_BORDER })
          .onClick((): void => {
            if (!this.busy) {
              this.onCleanRecordings(7);
            }
          })
        Text('最近 30 天')
          .fontSize(FONT_XS)
          .fontColor(this.busy ? COL_FG_DIM : COL_WARN)
          .padding({ left: SP_S, right: SP_S, top: 3, bottom: 3 })
          .borderRadius(RAD_S)
          .border({ width: 1, color: COL_BORDER })
          .onClick((): void => {
            if (!this.busy) {
              this.onCleanRecordings(30);
            }
          })
        Text('全部清空')
          .fontSize(FONT_XS)
          .fontColor(this.busy ? COL_FG_DIM : COL_RED)
          .padding({ left: SP_S, right: SP_S, top: 3, bottom: 3 })
          .borderRadius(RAD_S)
          .border({ width: 1, color: COL_BORDER })
          .onClick((): void => {
            if (!this.busy) {
              this.onCleanRecordings(0);
            }
          })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      Row({ space: SP_S }) {
        Button(this.busy ? '处理中…' : '重新扫描')
          .type(BTN_TYPE)
          .height(30)
          .fontSize(FONT_XS)
          .layoutWeight(1)
          .backgroundColor(T_BTN_SECONDARY)
          .fontColor(COL_FG)
          .border({ width: 1, color: COL_BORDER })
          .enabled(!this.busy)
          .onClick((): void => {
            this.onRescan();
          })
        Button('清理全部可清理项')
          .type(BTN_TYPE)
          .height(30)
          .fontSize(FONT_XS)
          .layoutWeight(1)
          .backgroundColor(T_BTN_SECONDARY)
          .fontColor(this.report.cleanableBytes > 0 ? COL_ACCENT : COL_FG_DIM)
          .border({ width: 1, color: COL_BORDER })
          .enabled(!this.busy && this.report.cleanableBytes > 0)
          .onClick((): void => {
            this.onCleanAll();
          })
        Button('关闭')
          .type(BTN_TYPE)
          .height(30)
          .fontSize(FONT_XS)
          .layoutWeight(1)
          .backgroundColor(T_BTN_SECONDARY)
          .fontColor(COL_FG)
          .border({ width: 1, color: COL_BORDER })
          .onClick((): void => {
            this.onClose();
          })
      }
      .width('100%')

      Text('清理边界：数据库本体永不清理（会话与密码都在里面）；临时缓存只清白名单前缀、'
        + '且只清静置超过 ' + Math.round(CACHE_MIN_AGE_MS / 60000).toString()
        + ' 分钟的文件，进行中的传输不会被误删；日志清掉不影响使用。')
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
      title: '存储占用与清理',
      widthRatio: '92%',
      maxWidthCap: 820,
      maxHeightRatio: '88%',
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
