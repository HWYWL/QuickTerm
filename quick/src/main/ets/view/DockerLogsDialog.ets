// 容器日志弹窗：展示 docker logs --tail 200 的结果。
//
// 刻意做成「只读 + 手动刷新」而不是 follow：follow 会持续往这个文本区推数据，而
// ArkUI 的 Text 每推一次都要重排整段文本，长日志下会肉眼可见地掉帧。需要持续观察
// 就走「进入容器」在终端里 tail -f —— 那是终端渲染路径，本身是按帧合成的，扛得住。
import { T_TEXT_PRIMARY, T_TEXT_MUTED, T_BORDER_SUBTLE, T_ACCENT,
  FONT_XS, FONT_S, RAD_XS, SP_S, SP_M } from '../model/Theme';
import { DockerContainerRow } from '../model/TermTab';
import { DialogShell } from './DialogShell';

function shortId(id: string): string {
  return id.length > 12 ? id.substring(0, 12) : id;
}

@Component
export struct DockerLogsDialog {
  @Prop container: DockerContainerRow;
  @Prop text: string = '';
  @Prop loading: boolean = false;
  @Prop dialogOpacity: number = 30;
  onRefresh: () => void = (): void => {};
  onClose: () => void = (): void => {};

  // 标题栏右侧的刷新入口（DialogShell 的 headerExtra 槽位）
  @Builder
  headerExtra() {
    Text(this.loading ? '读取中…' : '刷新')
      .fontSize(FONT_XS)
      .fontColor(this.loading ? T_TEXT_MUTED : T_ACCENT)
      .padding({ left: SP_M, right: SP_M, top: SP_S, bottom: SP_S })
      .onClick((): void => {
        if (!this.loading) {
          this.onRefresh();
        }
      })
  }

  @Builder
  body() {
    Column() {
      // 目标标识：日志框里也标清楚是谁的日志，避免对着错误对象排查
      Text(shortId(this.container.id) + ' · ' + this.container.name)
        .fontSize(FONT_XS)
        .fontColor(T_TEXT_MUTED)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .width('100%')
        .padding({ left: SP_M, right: SP_M, top: SP_S, bottom: SP_S })
      Divider().color(T_BORDER_SUBTLE)
      Scroll() {
        Text(this.loading ? '正在读取…' : this.text)
          .fontSize(FONT_XS)
          .fontFamily('monospace')
          .fontColor(T_TEXT_PRIMARY)
          .width('100%')
          .textAlign(TextAlign.Start)
          .padding(SP_M)
      }
      .layoutWeight(1)
      .width('100%')
      .align(Alignment.TopStart)
      .scrollBar(BarState.Auto)
    }
    .width('100%')
    .height('100%')
    .alignItems(HorizontalAlign.Start)
  }

  build() {
    DialogShell({
      title: '容器日志',
      panelWidth: 0,
      widthRatio: '90%',
      maxWidthCap: 720,
      // 定高：日志长度完全不可预期，交给内容撑开会把面板拉满整屏
      panelFixedHeight: '72%',
      dialogOpacity: this.dialogOpacity,
      onClose: (): void => {
        this.onClose();
      },
      headerExtra: (): void => {
        this.headerExtra()
      },
      content: (): void => {
        this.body()
      },
    })
  }
}
