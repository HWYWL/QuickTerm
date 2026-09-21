// 运行状态弹窗（从 Index.ets 抽出）
// 数据来自当前活动标签（@ObjectLink 观察 TermTab），动作走回调。
//
// 外壳统一走 DialogShell（P2）。迁移前的四处问题：
//   1. 蒙层是根 Column 的 backgroundColor，没有 onClick —— 点弹窗外侧关不掉；
//   2. 整个弹窗没有任何 transition，进出是硬切（其他弹窗都是 0.94 缩放淡入）；
//   3. 面板用不透明 T_BG_PANEL，导致「弹窗透明度」偏好对它完全无效；
//   4. 自带一份 panelBlur 副本（写了却没用上）。
import { SP_L, DIALOG_W_S } from '../model/Theme';
import { TermTab, ProcRow } from '../model/TermTab';
import { MonitorPanel } from './MonitorPanel';
import { DialogShell } from './DialogShell';

@Component
export struct MonitorDialog {
  @ObjectLink tab: TermTab;
  // 弹窗面板不透明度（%），由 Index 传入
  @Prop dialogOpacity: number = 30;
  // 加速卡 / 容器区块的显示开关（设置项 + 首轮能力嗅探结果，见 Index.accelCardsVisible）
  @Prop showAccel: boolean = true;
  @Prop showDocker: boolean = true;
  // Redis 指标卡（活动会话是 Redis 会话时才显示，见 Index.redisSectionVisible）
  @Prop showRedis: boolean = false;
  onClose: () => void = (): void => {};
  onSysInfo: () => void = (): void => {};
  onAbout: () => void = (): void => {};
  onDocker: () => void = (): void => {};
  // 点击进程行 → 交给 Index 弹「进程操作」浮层（浮层挂在页面浮层上，不随列表刷新消失）
  onProcTap: (p: ProcRow) => void = (): void => {};

  build() {
    DialogShell({
      title: '系统监控',
      panelWidth: DIALOG_W_S,
      // 面板可拖动
      panelDraggable: true,
      dialogOpacity: this.dialogOpacity,
      onClose: (): void => {
        this.onClose();
      },
      content: (): void => {
        this.body()
      },
    })
  }

  @Builder
  body() {
    // 内层保持 360 固定高度（含 padding 之外），与迁移前一致
    Column() {
      Column() {
        MonitorPanel({
          tab: this.tab,
          showRedis: this.showRedis,
          showAccel: this.showAccel,
          showDocker: this.showDocker,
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
    .width('100%')
    .padding(SP_L)
  }
}
