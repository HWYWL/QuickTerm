// 容器日志弹窗：展示 docker logs --tail <N> 的结果，支持时间戳、跟随与关键字过滤。
//
// 关于「跟随」：这里刻意用**定时重取**（默认 2.5s）而不是 `docker logs -f` 流式追加。
// 流式方案要持续往 ArkUI 的 Text 里推数据，每推一次都要重排整段文本，长日志下肉眼可见掉帧；
// 而且 -f 是一次长连接，会和「单条在途」的命令通道互相占位。定时重取把重排频率压到 2.5s 一次，
// 对持续观察足够用，需要逐帧盯日志时仍建议「进入容器」走 ttyd/终端 —— 那条渲染路径扛得住。
import { T_TEXT_PRIMARY, T_TEXT_MUTED, T_BORDER_SUBTLE, T_ACCENT,
  T_DANGER, FONT_XS, RAD_XS, SP_XS, SP_S, SP_M } from '../model/Theme';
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
  // 是否在每行前带时间戳（等价 docker logs -t）。改动会触发父组件重新取一次日志。
  @Prop timestamps: boolean = false;
  // 是否跟随（定时重取）。由父组件持有定时器，弹窗只负责显示与切换。
  @Prop following: boolean = false;
  onRefresh: () => void = (): void => {};
  onClose: () => void = (): void => {};
  onToggleTimestamps: () => void = (): void => {};
  onToggleFollow: () => void = (): void => {};
  // 过滤词只影响本弹窗的显示，不需要父组件参与，因此留作本地状态。
  // 不绑 text 参数（只走 onChange）是为了避开受控 TextInput 的光标跳动。
  @State filter: string = '';

  private matchCount(): number {
    const q = this.filter.trim().toLowerCase();
    if (q === '') {
      return -1;
    }
    let n = 0;
    for (const line of this.text.split('\n')) {
      if (line.toLowerCase().indexOf(q) >= 0) {
        n++;
      }
    }
    return n;
  }

  // 过滤后的正文：无过滤词时原样返回，避免每帧都做一次 split（长日志下 split 不便宜）
  private shownText(): string {
    if (this.loading) {
      return '正在读取…';
    }
    const q = this.filter.trim().toLowerCase();
    if (q === '') {
      return this.text;
    }
    const hit: string[] = [];
    for (const line of this.text.split('\n')) {
      if (line.toLowerCase().indexOf(q) >= 0) {
        hit.push(line);
      }
    }
    return hit.length === 0 ? '（没有匹配「' + this.filter.trim() + '」的行）' : hit.join('\n');
  }

  @Builder
  Toolbar() {
    Row({ space: SP_S }) {
      this.Toggle('时间戳', this.timestamps, this.onToggleTimestamps)
      this.Toggle(this.following ? '跟随中' : '跟随', this.following, this.onToggleFollow)
      TextInput({ placeholder: '过滤关键字' })
        .fontSize(FONT_XS)
        .fontColor(T_TEXT_PRIMARY)
        .placeholderColor(T_TEXT_MUTED)
        .placeholderFont({ size: FONT_XS })
        .height(28)
        .layoutWeight(1)
        .backgroundColor('#1AFFFFFF')
        .borderRadius(RAD_XS)
        .padding({ left: SP_S, right: SP_S })
        .onChange((v: string): void => {
          this.filter = v;
        })
      // 命中行数：过滤后只剩几行时，一眼就知道是「确实少」还是「过滤词写错了」
      if (this.matchCount() >= 0) {
        Text(this.matchCount().toString() + ' 行')
          .fontSize(FONT_XS)
          .fontColor(this.matchCount() === 0 ? T_DANGER : T_TEXT_MUTED)
      }
    }
    .width('100%')
    .padding({ left: SP_M, right: SP_M, top: SP_S, bottom: SP_S })
    .alignItems(VerticalAlign.Center)
  }

  @Builder
  Toggle(label: string, on: boolean, onTap: () => void) {
    Text(label)
      .fontSize(FONT_XS)
      .fontColor(on ? T_ACCENT : T_TEXT_MUTED)
      .padding({ left: SP_M, right: SP_M, top: SP_XS, bottom: SP_XS })
      .borderRadius(RAD_XS)
      .border({ width: 1, color: on ? T_ACCENT : T_BORDER_SUBTLE })
      .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
      .onClick((): void => {
        onTap();
      })
  }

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
      this.Toolbar()
      Divider().color(T_BORDER_SUBTLE)
      Scroll() {
        Text(this.shownText())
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
