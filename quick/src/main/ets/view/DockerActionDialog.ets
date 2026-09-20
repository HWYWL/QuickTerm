// 容器动作面板：把「启动 / 停止 / 重启 / 暂停 / 删除 / 日志 / 进入 shell」收在一处。
//
// 为什么是独立弹窗而不是卡片上摊一排按钮：侧栏宽约 280vp，一排 4~6 个按钮既排不下、
// 触控热区也点不准；而容器卡片本身已经承担「点击进详情」。所以动作统一收进这个面板，
// 卡片上只留一个「⋯」入口 —— 与进程操作的 ProcActionDialog 是同一套取舍。
//
// 本组件不执行任何命令：它只产出「用户点了哪个动作」，命令拼装、执行、失败提示、
// 列表回拉全部留在 Index（见 runContainerAction / startDockerLogs / openContainerShell）。
import { T_TEXT_PRIMARY, T_TEXT_MUTED, T_TEXT_SECONDARY, T_DANGER,
  T_BG_ELEVATED, T_BORDER_SUBTLE, FONT_XS, FONT_S, RAD_XS, RAD_S, SP_S, SP_M, SP_L,
  DIALOG_W_S } from '../model/Theme';
import { DockerContainerRow } from '../model/TermTab';
import { DialogShell } from './DialogShell';

// 颜色别名一律以别名导入 token（export let + 实时绑定），随外观主题切换
import { T_TEXT_PRIMARY as COL_FG, T_TEXT_MUTED as COL_FG_DIM } from '../model/Theme';

interface DockerActionItem {
  key: string;
  label: string;
  desc: string;
  /** 破坏性动作：由父组件走二次确认 */
  danger: boolean;
}

function shortId(id: string): string {
  return id.length > 12 ? id.substring(0, 12) : id;
}

@Component
export struct DockerActionDialog {
  // 目标容器（值拷贝：弹窗生命周期内不再变化，避免执行中列表刷新把面板内容换掉）
  @Prop container: DockerContainerRow;
  @Prop dialogOpacity: number = 30;
  // 正在执行写操作的对象 id：非空时面板整体置为「执行中」并吞掉点击
  @Prop busyId: string = '';
  onAction: (key: string) => void = (key: string): void => {};
  onClose: () => void = (): void => {};

  // 动作清单按容器状态裁剪：给一个已停止的容器列「暂停」只会让人白点一次
  private actions(): DockerActionItem[] {
    const st = this.container.state;
    if (st === 'running') {
      return [
        { key: 'stop', label: '停止', desc: '发送 SIGTERM，等待容器自行退出', danger: false },
        { key: 'restart', label: '重启', desc: '停止后立即重新启动', danger: false },
        { key: 'pause', label: '暂停', desc: '冻结容器内所有进程', danger: false },
        { key: 'logs', label: '查看日志', desc: '最近 200 行，可在弹窗里刷新', danger: false },
        { key: 'shell', label: '进入容器', desc: '在新标签里开一个 sh 会话', danger: false },
        { key: 'rm', label: '删除', desc: '强制删除容器，不可恢复', danger: true },
      ];
    }
    if (st === 'paused') {
      return [
        { key: 'unpause', label: '恢复', desc: '解冻容器内所有进程', danger: false },
        { key: 'stop', label: '停止', desc: '停止这个容器', danger: false },
        { key: 'logs', label: '查看日志', desc: '最近 200 行', danger: false },
        { key: 'rm', label: '删除', desc: '强制删除容器，不可恢复', danger: true },
      ];
    }
    // exited / created / dead 等：能做的只有「起来」和「删掉」
    return [
      { key: 'start', label: '启动', desc: '启动这个容器', danger: false },
      { key: 'logs', label: '查看日志', desc: '最近 200 行', danger: false },
      { key: 'rm', label: '删除', desc: '删除容器，不可恢复', danger: true },
    ];
  }

  @Builder
  body() {
    Column() {
      // 目标标识：名字 + 短 id + 当前状态，避免在列表里点错对象
      Column() {
        Text(this.container.name)
          .fontSize(FONT_S)
          .fontColor(COL_FG)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(shortId(this.container.id) + ' · ' + this.container.status)
          .fontSize(FONT_XS)
          .fontColor(COL_FG_DIM)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .margin({ top: 2 })
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
      .padding({ left: SP_L, right: SP_L, top: SP_M, bottom: SP_S })

      Divider().color(T_BORDER_SUBTLE)

      if (this.busyId === this.container.id) {
        Text('正在执行，请稍候…')
          .fontSize(FONT_XS)
          .fontColor(COL_FG_DIM)
          .width('100%')
          .textAlign(TextAlign.Center)
          .padding(SP_L)
      } else {
        Column() {
          ForEach(this.actions(), (a: DockerActionItem) => {
            Row({ space: SP_M }) {
              Column({ space: 2 }) {
                Text(a.label)
                  .fontSize(FONT_S)
                  .fontColor(a.danger ? T_DANGER : COL_FG)
                Text(a.desc)
                  .fontSize(FONT_XS)
                  .fontColor(COL_FG_DIM)
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1)
            }
            .width('100%')
            .padding({ left: SP_L, right: SP_L, top: SP_M, bottom: SP_M })
            .borderRadius(RAD_S)
            .alignItems(VerticalAlign.Center)
            .stateStyles({
              pressed: {
                .backgroundColor(T_BG_ELEVATED)
              }
            })
            .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.98 })
            .onClick((): void => {
              this.onAction(a.key);
            })
          }, (a: DockerActionItem): string => a.key)
        }
        .width('100%')
        .padding({ left: SP_S, right: SP_S, top: SP_S, bottom: SP_S })
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  build() {
    DialogShell({
      title: '容器操作',
      panelWidth: DIALOG_W_S,
      dialogOpacity: this.dialogOpacity,
      onClose: (): void => {
        this.onClose();
      },
      content: (): void => {
        this.body()
      },
    })
  }
}
