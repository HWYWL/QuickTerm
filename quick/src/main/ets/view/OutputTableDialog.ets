/**
 * 输出表格化弹窗：把终端里 `ls -l` / `df -h` / `docker ps` / `kubectl get` 的原始输出
 * 摆成一张**可排序、可筛选、可导出 CSV** 的表，左边并排显示原文便于核对。
 *
 * 数据来源与识别规则在 model/remote/OutputTableParser.ets；本组件只负责展示与交互，
 * 不改任何东西 —— 表格是**只读视图**，终端里的原文一行不动（这是刻意的：
 * 谁也不敢让一个"美化"动作动到用户屏幕上的内容）。
 *
 * 排序/筛选/导出都作用于**当前视图**：导出的 CSV 与屏幕上看到的一致，
 * 否则「筛选后导出却是全部」会让人拿错数据。
 */
import { pasteboard } from '@kit.BasicServicesKit';
import { fileIo as fs, picker } from '@kit.CoreFileKit';
import { common } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { FONT_XS, RAD_S, SP_XS, SP_S, SP_M, SP_L, withAlpha } from '../model/Theme';
import { DOMAIN } from '../common/AppConstants';
import { OutputTable, compareCells, rowsToCsv } from '../model/remote/OutputTableParser';
import { DialogShell } from './DialogShell';

// 颜色别名一律以别名导入 token（export let + 实时绑定），随外观主题切换
import { T_TEXT_PRIMARY as COL_FG, T_TEXT_MUTED as COL_FG_DIM,
  T_ACCENT as COL_ACCENT, T_BG_PANEL_ALT as COL_CARD, T_BG_ELEVATED as COL_PANEL,
  T_BORDER_SUBTLE as COL_BORDER, T_TERM_BG as COL_MONO_BG } from '../model/Theme';

/** 单元格宽度钳制（vp）：太窄读不出、太宽浪费横向空间；超出靠横向滚动 */
const CELL_MIN_W: number = 64;
const CELL_MAX_W: number = 260;

@Component
export struct OutputTableDialog {
  /** 解析结果（由页面识别后传入） */
  table: OutputTable = {
    id: '', title: '', command: '', headers: [], rows: [], rawLines: [],
    startLine: 0, endLine: 0,
  };
  @Link dialogOpacity: number;
  onClose: () => void = (): void => {};

  @State filter: string = '';
  @State sortCol: number = -1;
  @State sortAsc: boolean = true;
  /** 左侧原文栏是否显示（窄屏可收起，把宽度全给表格） */
  @State showRaw: boolean = true;
  /** 各列显示宽度（按内容长度估算，见 aboutToAppear） */
  @State colW: number[] = [];
  /** 当前视图行（筛选 + 排序后）—— 存成状态而不是每次 build 现算：
   *  几千行时每帧重排会明显拖慢，而排序/筛选本来就是离散动作 */
  @State viewRows: string[][] = [];
  @State filteredCount: number = 0;

  aboutToAppear(): void {
    this.colW = this.measureColumns();
    this.applyView();
  }

  /** 列宽 = 该列「表头 + 所有行」里最长内容的估算宽度，钳制在 [CELL_MIN_W, CELL_MAX_W] */
  private measureColumns(): number[] {
    const out: number[] = [];
    for (let c = 0; c < this.table.headers.length; c++) {
      let len = this.table.headers[c].length;
      for (const r of this.table.rows) {
        if (c < r.length && r[c].length > len) {
          len = r[c].length;
        }
      }
      // 中文按 1.8 倍宽估算：表头常是中文、内容是英文，粗略够用
      const est = CELL_MIN_W + len * 7.6;
      out.push(Math.max(CELL_MIN_W, Math.min(CELL_MAX_W, est)));
    }
    return out;
  }

  /**
   * 重算视图行：筛选 → 排序。
   *
   * 排序用 compareCells（体积 / 百分比 / 时间 / 字符串逐级识别），不是字典序 ——
   * 否则大小列会出现 `1.2G < 4.0K` 这种结果，等于没排。
   */
  private applyView(): void {
    let rows = this.table.rows;
    const f = this.filter.trim().toLowerCase();
    if (f.length > 0) {
      rows = rows.filter((r: string[]): boolean => {
        for (const cell of r) {
          if (cell.toLowerCase().indexOf(f) >= 0) {
            return true;
          }
        }
        return false;
      });
    }
    this.filteredCount = rows.length;
    if (this.sortCol >= 0 && this.sortCol < this.table.headers.length) {
      const col = this.sortCol;
      const asc = this.sortAsc;
      rows = rows.slice().sort((a: string[], b: string[]): number => {
        const va = col < a.length ? a[col] : '';
        const vb = col < b.length ? b[col] : '';
        const v = compareCells(va, vb);
        return asc ? v : -v;
      });
    }
    this.viewRows = rows;
  }

  private sortBy(col: number): void {
    if (this.sortCol === col) {
      this.sortAsc = !this.sortAsc;
    } else {
      this.sortCol = col;
      this.sortAsc = true;
    }
    this.applyView();
  }

  private csvOfView(): string {
    return rowsToCsv(this.table.headers, this.viewRows);
  }

  private copyCsv(): void {
    const csv = this.csvOfView();
    try {
      const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, csv);
      pasteboard.getSystemPasteboard().setDataSync(data);
      this.getUIContext().getPromptAction().showToast({
        message: '已复制 CSV（' + this.viewRows.length.toString() + ' 行）',
      });
    } catch (e) {
      hilog.error(DOMAIN, 'quickcore', 'table csv copy err: %{public}s', JSON.stringify(e));
      this.getUIContext().getPromptAction().showToast({ message: '复制失败' });
    }
  }

  /** 导出 CSV 到用户选的位置：沿用「另存为 + 按 uri 写入」这条已验证通路 */
  private exportCsv(): void {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    const name = this.table.id + '_' + Date.now().toString() + '.csv';
    const savePicker = new picker.DocumentViewPicker(ctx);
    const opts = new picker.DocumentSaveOptions();
    opts.newFileNames = [name];
    savePicker.save(opts).then((uris: Array<string>): void => {
      if (uris.length === 0) {
        return;
      }
      try {
        const f = fs.openSync(uris[0],
          fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
        fs.writeSync(f.fd, this.csvOfView());
        fs.closeSync(f.fd);
        this.getUIContext().getPromptAction().showToast({ message: '已导出 ' + name });
      } catch (e) {
        hilog.error(DOMAIN, 'quickcore', 'table csv export err: %{public}s', JSON.stringify(e));
        this.getUIContext().getPromptAction().showToast({ message: '导出失败' });
      }
    }).catch((_e: Error): void => {
      // 用户取消保存：不是错误，不提示
    });
  }

  @Builder
  headerCell(label: string, col: number) {
    Row() {
      Text(label)
        .fontSize(FONT_XS)
        .fontColor(COL_FG)
        .fontWeight(FontWeight.Medium)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .layoutWeight(1)
      // 排序箭头只在当前排序列出现（点一次升序、再点降序，与表头点击同一入口）
      if (this.sortCol === col) {
        Text(this.sortAsc ? '▲' : '▼')
          .fontSize(FONT_XS)
          .fontColor(COL_ACCENT)
      }
    }
    .width(this.colW.length > col ? this.colW[col] : CELL_MIN_W)
    .padding({ left: SP_S, right: SP_S, top: SP_XS, bottom: SP_XS })
    .alignItems(VerticalAlign.Center)
    .onClick((): void => {
      this.sortBy(col);
    })
  }

  @Builder
  bodyCell(text: string, col: number) {
    Text(text)
      .fontSize(FONT_XS)
      .fontColor(COL_FG)
      .maxLines(1)
      .textOverflow({ overflow: TextOverflow.Ellipsis })
      .width(this.colW.length > col ? this.colW[col] : CELL_MIN_W)
      .padding({ left: SP_S, right: SP_S, top: SP_XS, bottom: SP_XS })
  }

  /** 表头行：固定不随纵向滚动（列多时与表体在同一个横向 Scroll 内，两侧一起滚动） */
  @Builder
  tableHead() {
    Row() {
      ForEach(this.table.headers, (h: string, i: number): void => {
        this.headerCell(h, i)
      }, (h: string, i: number): string => 'h' + i.toString() + '_' + h)
    }
    .backgroundColor(COL_CARD)
    .border({ width: { bottom: 1 }, color: COL_BORDER })
  }

  @Builder
  tableView() {
    Column() {
      Scroll() {
        Column() {
          this.tableHead()
          Scroll() {
            Column() {
              ForEach(this.viewRows, (r: string[], i: number): void => {
                Row() {
                  ForEach(r, (c: string, j: number): void => {
                    this.bodyCell(c, j)
                  }, (c: string, j: number): string => i.toString() + '_' + j.toString())
                }
                .backgroundColor(i % 2 === 1 ? withAlpha(COL_FG_DIM, 6) : withAlpha(COL_FG_DIM, 0))
              }, (r: string[], i: number): string => i.toString() + '_' + r.join('\u0001').substring(0, 40))
            }
            .alignItems(HorizontalAlign.Start)
          }
          .layoutWeight(1)
          .align(Alignment.TopStart)
          .scrollBar(BarState.Auto)
        }
        .alignItems(HorizontalAlign.Start)
      }
      .scrollable(ScrollDirection.Horizontal)
      .scrollBar(BarState.Auto)
      .width('100%')
      .height('100%')
    }
    .width('100%')
    .layoutWeight(1)
    .backgroundColor(COL_PANEL)
    .borderRadius(RAD_S)
    .border({ width: 1, color: COL_BORDER })
    .clip(true)
  }

  /** 原文栏：与表格并排，方便「这行到底是不是那行」当场核对 */
  @Builder
  rawView() {
    Column({ space: SP_XS }) {
      Text('原文（表格就是从这些行解析出来的）')
        .fontSize(FONT_XS)
        .fontColor(COL_FG_DIM)
        .width('100%')
      Scroll() {
        Column() {
          ForEach(this.table.rawLines, (l: string, i: number): void => {
            Text(l.length > 0 ? l : ' ')
              .fontSize(FONT_XS)
              .fontColor(COL_FG_DIM)
              .fontFamily('monospace')
              .width('100%')
          }, (l: string, i: number): string => 'r' + i.toString())
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
      }
      .layoutWeight(1)
      .align(Alignment.TopStart)
      .scrollBar(BarState.Auto)
      .width('100%')
    }
    .width('34%')
    .height('100%')
    .padding(SP_S)
    .backgroundColor(COL_MONO_BG)
    .borderRadius(RAD_S)
    .border({ width: 1, color: COL_BORDER })
  }

  @Builder
  body() {
    Column({ space: SP_S }) {
      // 第一行：身份 + 统计 + 视图操作
      Row({ space: SP_S }) {
        Text(this.table.title + '（' + this.table.command + '）')
          .fontSize(FONT_XS)
          .fontColor(COL_FG)
        Text(this.viewRows.length.toString() + ' / ' + this.table.rows.length.toString()
          + ' 行 · ' + this.table.headers.length.toString() + ' 列')
          .fontSize(FONT_XS)
          .fontColor(COL_FG_DIM)
          .layoutWeight(1)
        Text(this.showRaw ? '隐藏原文' : '显示原文')
          .fontSize(FONT_XS)
          .fontColor(COL_ACCENT)
          .onClick((): void => {
            this.showRaw = !this.showRaw;
          })
        Text('复制 CSV')
          .fontSize(FONT_XS)
          .fontColor(COL_ACCENT)
          .onClick((): void => {
            this.copyCsv();
          })
        Text('导出 CSV')
          .fontSize(FONT_XS)
          .fontColor(COL_ACCENT)
          .onClick((): void => {
            this.exportCsv();
          })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      // 第二行：筛选（对全部单元格做子串匹配，大小写不敏感）
      Row({ space: SP_S }) {
        TextInput({ text: this.filter, placeholder: '筛选：输入关键字，匹配任意单元格' })
          .fontSize(FONT_XS)
          .height(34)
          .layoutWeight(1)
          .onChange((v: string): void => {
            this.filter = v;
            this.applyView();
          })
        if (this.filter.length > 0) {
          Text('清除')
            .fontSize(FONT_XS)
            .fontColor(COL_ACCENT)
            .onClick((): void => {
              this.filter = '';
              this.applyView();
            })
        }
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      // 主体：原文 | 表格
      Row({ space: SP_S }) {
        if (this.showRaw) {
          this.rawView()
        }
        this.tableView()
      }
      .width('100%')
      .layoutWeight(1)
      .alignItems(VerticalAlign.Top)

      Text('点列名排序（再点一次反向）；表格与筛选只影响这里，终端原文不会被改动。')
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
      title: '表格视图',
      widthRatio: '94%',
      maxWidthCap: 1080,
      maxHeightRatio: '86%',
      // 固定高度：主体吃 layoutWeight(1)，父级高度不定时表格会塌成 0
      panelFixedHeight: '80%',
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
