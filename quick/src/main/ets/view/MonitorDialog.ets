// 运行状态弹窗（从 Index.ets 抽出）
// 数据来自当前活动标签（@ObjectLink 观察 TermTab），动作走回调。
import { T_TEXT_PRIMARY, T_TEXT_SECONDARY, T_TEXT_MUTED, T_BORDER_SUBTLE, T_BORDER_STRONG,
  T_ACCENT, FS_XS, FS_SM, FS_MD, RADIUS_SM, RADIUS_MD, RADIUS_LG, T_BG_ELEVATED, T_TERM_BG,
  T_BTN_SECONDARY, T_SUCCESS, T_WARNING, T_DANGER, T_BG_PANEL } from '../model/Theme';
import { TermTab, ProcRow } from '../model/TermTab';
import { MonitorPanel } from './MonitorPanel';

const COL_FG: string = T_TEXT_PRIMARY;
const COL_FG_DIM: string = T_TEXT_MUTED;
const COL_BORDER: string = T_BORDER_SUBTLE;
const COL_ACCENT: string = T_ACCENT;
const COL_PANEL: string = T_BG_ELEVATED;

@Component
export struct MonitorDialog {
  @ObjectLink tab: TermTab;
  @Link dialogOpacity: number;
  onClose: () => void = (): void => {};
  onSysInfo: () => void = (): void => {};
  onAbout: () => void = (): void => {};
  onDocker: () => void = (): void => {};
  // 点击进程行 → 交给 Index 弹「进程操作」浮层（浮层挂在页面浮层上，不随列表刷新消失）
  onProcTap: (p: ProcRow) => void = (): void => {};

  private panelBlur(hex: string): string {
    const a = Math.round(Math.min(100, Math.max(0, this.dialogOpacity)) * 2.55)
      .toString(16).padStart(2, '0');
    return '#' + a + hex.substring(1);
  }

  build() {
    Column() {
      Column() {
        Row() {
          Text('系统监控')
            .fontSize(FS_MD + 2)
            .fontColor(COL_FG)
            .layoutWeight(1)
          SymbolGlyph($r('sys.symbol.xmark'))
            .fontSize(16)
            .fontColor([COL_FG_DIM])
            .onClick((): void => {
              this.onClose();
            })
          }
        .width('100%')
        Column() {
          MonitorPanel({
            tab: this.tab,
            onSysInfo: (): void => {
              this.onSysInfo();
            },
            onAbout: (): void => {
              this.onAbout();
            },
            onDocker: (): void => {
              this.onDocker();
            },
            onProcTap: (row: ProcRow): void => {
              this.onProcTap(row);
            },
          })
          }
        .width('100%')
        .height(360)
      }
      .padding(16)
      .width(340)
      .backgroundColor(T_BG_PANEL)
      .borderRadius(RADIUS_LG)
      .border({ width: 1, color: T_BORDER_STRONG })
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .height('100%')
    .justifyContent(FlexAlign.Center)
    .backgroundColor('#00000088')
  }
}
