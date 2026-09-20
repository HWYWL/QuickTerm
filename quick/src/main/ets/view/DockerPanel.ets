// 左侧功能栏的「容器」页 —— Docker 管理的一级入口。
//
// 这批能力原先只是监控栏底部一行约 20px 的摘要（`Docker 3/5 容器 ›`），而且还挂在
// MonitorPanel 的 accelVisible() 里：要求远端 docker 可用才渲染。结果是两拨人都用不上 ——
// 不看监控栏的人发现不了它，没装 docker 的人连入口都没有。所以把它拆成功能栏独立一项：
//   · 无论远端有没有 docker 都在，没有则给引导页（怎么装 / 怎么授权），而不是一片空白；
//   · 「容器监控」开关与这一页解耦：开关只管后台「每 10s 轮询」，关着时这一页按需取一次数
//     （进入页面 / 手点刷新 / 点重新检测都能取），照样能看能点，只是不自动刷新；
//   · 详情、日志、Compose 生命周期这些重操作仍留给「完整容器管理」弹窗（DockerDialog），
//     这一页只负责「一眼看全 + 快速跳转」。
// 数据仍来自 quick-docker / quick-docker-res 采集事件，统一挂在 TermTab 上由 @ObjectLink 观察。
import { T_TEXT_PRIMARY, T_TEXT_MUTED, T_BORDER_SUBTLE, T_BG_ELEVATED, T_BG_ROOT,
  T_ACCENT, T_SUCCESS, T_WARNING, T_DANGER, FONT_XS, FONT_S, RAD_XS, RAD_S,
  SP_XS, SP_S, SP_M, SP_L, SP_XXL } from '../model/Theme';
import { TermTab, DockerContainerRow, DockerImageRow, DockerVolumeRow,
  DockerNetworkRow, DockerComposeProjectRow, DockerComposeServiceRow,
  DockerComposeServiceContainerRow } from '../model/TermTab';
import { DockerTab, containerColor, healthOf, healthText, statsText, containerKey } from './DockerDialog';

// 颜色别名一律以别名导入 token（export let + 实时绑定），随外观主题切换
import { T_TEXT_PRIMARY as COL_FG, T_TEXT_MUTED as COL_FG_DIM,
  T_BORDER_SUBTLE as COL_BORDER } from '../model/Theme';

// 页签顺序与 DockerTab 下标一一对应
const TAB_LABELS: string[] = ['容器', '镜像', '卷', '网络', 'Compose'];

// 引导页动作标识（@Builder 只接原始类型参数，动作在这里区分）
const ACT_ENABLE: number = 0;
const ACT_REDETECT: number = 1;

// 容器状态 → 圆点颜色（docker ps 的 STATE 列是小写单词）
function stateColor(state: string): string {
  if (state === 'running') {
    return T_SUCCESS;
  }
  if (state === 'paused' || state === 'restarting' || state === 'created') {
    return T_WARNING;
  }
  return T_TEXT_MUTED;
}

function shortId(id: string): string {
  return id.length > 12 ? id.substring(0, 12) : id;
}

@Component
export struct DockerPanel {
  @ObjectLink tab: TermTab;
  // 设置-侧栏里的「容器监控」开关：它只管「后台要不要每 10s 轮询」。
  // 关着时这一页仍然可用 —— 进页面 / 点刷新 / 点重新检测都会按需取一次数
  // （见 Index.probeDockerOnce），只是不再自动刷新，底部挂一条可点的提示说明这件事。
  // 命名避开 `enabled`：它是所有组件通用的属性（CommonAttribute.enabled），重名会编译不过。
  @Prop monitorEnabled: boolean = false;
  // 侧栏面板底色（Index 按壁纸/遮罩下发）：与 MonitorPanel 同一套面，壁纸模式下透出蒙层
  @StorageProp('wallpaperTint') wallpaperTint: string = T_BG_ROOT;
  // 页签状态仍存在 Index.dockerTab：左栏切到卷，弹窗打开时也停在卷；
  // 弹窗里切页签会回写同一个值，所以两侧始终一致（弹窗内部另持一份 @State，见 DockerDialog）
  @Link pageIndex: number;
  // 打开容器监控（落盘 + 重新探测），由 Index 实现
  onEnable: () => void = (): void => {};
  // 重新取一次数：远端可能刚装好 docker，或用户刚被加进 docker 组
  onRedetect: () => void = (): void => {};
  // 拉取容器列表（含版本信息）
  onRefresh: () => void = (): void => {};
  // 按需拉取镜像 / 卷 / 网络 / Compose
  onLoadResources: () => void = (): void => {};
  // 打开完整容器管理弹窗
  onOpenFull: () => void = (): void => {};
  // 打开单个容器详情（弹窗内展开）
  onInspect: (containerId: string) => void = (id: string): void => {};
  // 打开容器动作面板（启动/停止/重启/暂停/删除/日志/进入 shell）
  onContainerAction: (c: DockerContainerRow) => void = (c: DockerContainerRow): void => {};
  // 展开 / 收起某个 Compose 项目（按需拉取该项目的服务与容器）
  onToggleCompose: (p: DockerComposeProjectRow) => void =
    (p: DockerComposeProjectRow): void => {};
  // 正在执行写操作的容器 id（'' = 空闲）：该行置灰并显示「执行中」
  @Prop busyId: string = '';
  // 删除镜像 / 卷 / 网络（kind: 'image' | 'volume' | 'network'），确认与执行都在 Index
  onRemoveRes: (kind: string, id: string, label: string) => void =
    (kind: string, id: string, label: string): void => {};

  // ── 数据视图（未采集时返回空数组，避免 undefined 参与渲染）────────────
  private runtimeReady(): boolean {
    return this.tab.docker !== null && this.tab.docker.available;
  }

  // 页面主体可用：远端确实有 docker。这里**不**看监控开关 ——
  // 开关只影响「自动刷新」，数据本身是按需取的（见 Index.probeDockerOnce）。
  private ready(): boolean {
    return this.runtimeReady();
  }

  private containers(): DockerContainerRow[] {
    return this.tab.docker === null ? [] : this.tab.docker.containers;
  }

  private images(): DockerImageRow[] {
    return this.tab.dockerRes === null ? [] : this.tab.dockerRes.images;
  }

  private volumes(): DockerVolumeRow[] {
    return this.tab.dockerRes === null ? [] : this.tab.dockerRes.volumes;
  }

  private networks(): DockerNetworkRow[] {
    return this.tab.dockerRes === null ? [] : this.tab.dockerRes.networks;
  }

  private composeProjects(): DockerComposeProjectRow[] {
    return this.tab.dockerRes === null ? [] : this.tab.dockerRes.compose_projects;
  }

  // 已展开项目的服务列表（未展开 / 拉取中时为空数组，避免 null 参与渲染）
  private composeServices(): DockerComposeServiceRow[] {
    return this.tab.dockerComposeServices === null ? [] : this.tab.dockerComposeServices;
  }

  // 该项目是否处于展开态。同一时刻只展开一个，故直接比名字即可。
  private isComposeOpen(p: DockerComposeProjectRow): boolean {
    return this.tab.dockerComposeProject === p.name;
  }

  // ForEach 的 key：把展开态并进去，展开/收起时该行才会重建（增删展开区）。
  private composeKey(p: DockerComposeProjectRow): string {
    return p.name + '#' + p.status + '#' + (this.isComposeOpen(p) ? '1' : '0');
  }

  private runningCount(): number {
    let n = 0;
    for (const c of this.containers()) {
      if (c.state === 'running') {
        n++;
      }
    }
    return n;
  }

  private versionText(): string {
    const d = this.tab.docker;
    if (d === null) {
      return '';
    }
    return d.version === '' ? '版本未知' : d.version;
  }

  private refresh(): void {
    if (this.pageIndex === DockerTab.CONTAINERS) {
      this.onRefresh();
    } else {
      this.onLoadResources();
    }
  }

  private switchTab(i: number): void {
    this.pageIndex = i;
    // 资源类页签首次进入时才拉取；容器页由监控轮询（开关开着时）或按需取数兜底
    if (i !== DockerTab.CONTAINERS && this.tab.dockerRes === null) {
      this.onLoadResources();
    }
  }

  build() {
    Column() {
      this.Header()
      if (this.ready()) {
        this.TabBar()
        Divider().color(COL_BORDER)
      }
      Scroll() {
        Column() {
          this.Body()
        }
        .width('100%')
        // 横向留白交给外层面板统一的 SP_M，这里只管上下节奏
        .padding({ top: SP_S, bottom: SP_M })
      }
      .layoutWeight(1)
      .scrollBar(BarState.Auto)
      .align(Alignment.Top)

      if (this.ready()) {
        Divider().color(COL_BORDER)
        if (!this.monitorEnabled) {
          // 数据是按需取的：得让用户知道这是快照、不会自己刷新，并给一条开启实时刷新的路
          this.RealtimeHint()
          Divider().color(COL_BORDER)
        }
        this.Footer()
      }
    }
    .width('100%')
    .height('100%')
    // 面板底：与 MonitorPanel 同一套面（半透明面板底 + 圆角 + 细边）。
    // 此前这一页没有任何底色，只有卡片是不透明的色块浮在壁纸上 —— 那排「黑块」就是这么来的。
    .padding(SP_M)
    .backgroundColor(this.wallpaperTint)
    .borderRadius(RAD_S)
    .border({ width: 1, color: T_BORDER_SUBTLE })
    .alignItems(HorizontalAlign.Start)
  }

  // 顶部：运行概览 + 版本 + 刷新。未就绪时不摆这些空壳数字。
  @Builder
  Header() {
    Row({ space: SP_S }) {
      Text('容器')
        .fontSize(FONT_S)
        .fontColor(COL_FG)
        .layoutWeight(1)
      if (this.ready()) {
        Text(this.runningCount() + '/' + this.containers().length)
          .fontSize(FONT_XS)
          .fontColor(T_SUCCESS)
        SymbolGlyph($r('sys.symbol.arrow_clockwise'))
          .fontSize(14)
          .fontColor([COL_FG_DIM])
          .width(26)
          .height(26)
          .borderRadius(RAD_XS)
          .onClick((): void => {
            this.refresh();
          })
      }
    }
    .width('100%')
    .padding({ top: SP_S, bottom: SP_S })
    .alignItems(VerticalAlign.Center)
  }

  @Builder
  TabBar() {
    Row() {
      ForEach(TAB_LABELS, (label: string, i: number) => {
        Column() {
          Text(label)
            .fontSize(FONT_XS)
            .fontColor(this.pageIndex === i ? COL_FG : COL_FG_DIM)
            .maxLines(1)
          Divider()
            .color(this.pageIndex === i ? T_ACCENT : Color.Transparent)
            .strokeWidth(2)
            .margin({ top: SP_XS })
        }
        .layoutWeight(1)
        .padding({ top: SP_S })
        .onClick((): void => {
          this.switchTab(i);
        })
      }, (label: string): string => label)
    }
    .width('100%')
  }

  @Builder
  Body() {
    if (!this.runtimeReady()) {
      if (this.tab.docker !== null) {
        // 探测已回：远端没装 docker，或当前用户读不到 docker.sock
        this.NotInstalledGuide()
      } else if (this.monitorEnabled) {
        // 监控开着，轮询马上就到，先摆个「采集中」
        this.Waiting()
      } else {
        // 监控关着时不会自动轮询，一直停在「采集中...」会让人以为卡住了。
        // 进页面时通常已经自动取过一次，这里只是兜底给个显式入口。
        this.Guide('容器数据未加载',
          '这一页按需取数。点下面按钮拉取一次远端容器列表。',
          '加载', ACT_REDETECT)
      }
    } else if (this.pageIndex === DockerTab.CONTAINERS) {
      this.ContainersBody()
    } else if (this.pageIndex === DockerTab.IMAGES) {
      this.ImagesBody()
    } else if (this.pageIndex === DockerTab.VOLUMES) {
      this.VolumesBody()
    } else if (this.pageIndex === DockerTab.NETWORKS) {
      this.NetworksBody()
    } else {
      this.ComposeBody()
    }
  }

  @Builder
  Waiting() {
    Column() {
      Text('采集中...')
        .fontSize(FONT_XS)
        .fontColor(COL_FG_DIM)
    }
    .width('100%')
    .padding({ top: SP_XXL })
    .alignItems(HorizontalAlign.Center)
  }

  @Builder
  NotInstalledGuide() {
    Column() {
      Image($r('app.media.ic_docker'))
        .width(34)
        .height(34)
        .fillColor(COL_FG_DIM)
      Text('未检测到容器运行时')
        .fontSize(FONT_S)
        .fontColor(COL_FG)
        .margin({ top: SP_M })
      Text('远端未安装 Docker，或当前用户无权访问 docker.sock。')
        .fontSize(FONT_XS)
        .fontColor(COL_FG_DIM)
        .textAlign(TextAlign.Center)
        .margin({ top: SP_S })
      // 三条最常见的原因各给一条可直接照抄的命令
      Text('1  确认已安装：docker --version')
        .fontSize(FONT_XS)
        .fontColor(COL_FG_DIM)
        .width('100%')
        .margin({ top: SP_M })
      Text('2  加入 docker 组：sudo usermod -aG docker $USER')
        .fontSize(FONT_XS)
        .fontColor(COL_FG_DIM)
        .width('100%')
        .margin({ top: SP_XS })
      Text('3  放开 socket：sudo chmod 666 /var/run/docker.sock')
        .fontSize(FONT_XS)
        .fontColor(COL_FG_DIM)
        .width('100%')
        .margin({ top: SP_XS })
      Text('重新检测')
        .fontSize(FONT_XS)
        .fontColor(COL_FG)
        .padding({ left: SP_L, right: SP_L, top: SP_S, bottom: SP_S })
        .borderRadius(RAD_XS)
        .backgroundColor(T_BG_ELEVATED)
        .margin({ top: SP_L })
        .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
        .onClick((): void => {
          this.onRedetect();
        })
    }
    .width('100%')
    .padding({ top: SP_L })
    .alignItems(HorizontalAlign.Center)
  }

  // 空/未就绪的统一引导块。actionId 区分动作，避免给 @Builder 传函数参数。
  @Builder
  Guide(title: string, desc: string, action: string, actionId: number) {
    Column() {
      Image($r('app.media.ic_docker'))
        .width(34)
        .height(34)
        .fillColor(COL_FG_DIM)
      Text(title)
        .fontSize(FONT_S)
        .fontColor(COL_FG)
        .margin({ top: SP_M })
      Text(desc)
        .fontSize(FONT_XS)
        .fontColor(COL_FG_DIM)
        .textAlign(TextAlign.Center)
        .margin({ top: SP_S })
      Text(action)
        .fontSize(FONT_XS)
        .fontColor(COL_FG)
        .padding({ left: SP_L, right: SP_L, top: SP_S, bottom: SP_S })
        .borderRadius(RAD_XS)
        .backgroundColor(T_BG_ELEVATED)
        .margin({ top: SP_L })
        .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
        .onClick((): void => {
          if (actionId === ACT_ENABLE) {
            this.onEnable();
          } else {
            this.onRedetect();
          }
        })
    }
    .width('100%')
    .padding({ top: SP_XXL })
    .alignItems(HorizontalAlign.Center)
  }

  @Builder
  Empty(text: string) {
    Column() {
      Text(text)
        .fontSize(FONT_XS)
        .fontColor(COL_FG_DIM)
    }
    .width('100%')
    .padding({ top: SP_XXL })
    .alignItems(HorizontalAlign.Center)
  }

  // 资源卡片上的删除入口（镜像 / 卷 / 网络共用）。
  // 只产出意图，确认弹窗与命令下发都在 Index —— 组件手里不拼命令串。
  @Builder
  RemoveBtn(onTap: () => void) {
    Text('✕')
      .fontSize(FONT_XS)
      .fontColor(COL_FG_DIM)
      .padding({ left: SP_S, right: SP_S, top: 2, bottom: 2 })
      .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.9 })
      .onClick(onTap)
  }

  // ── 各页签内容（卡片样式对齐 DockerDialog，但收窄留白以适配侧栏宽度）────────

  @Builder
  ContainersBody() {
    if (this.containers().length === 0) {
      this.Empty('没有容器')
    } else {
      Column() {
        ForEach(this.containers(), (c: DockerContainerRow) => {
          Column() {
            Row({ space: SP_S }) {
              Circle({ width: 8, height: 8 })
                .fill(containerColor(c))
              Text(c.name)
                .fontSize(FONT_XS)
                .fontColor(this.busyId === c.id ? COL_FG_DIM : COL_FG)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .layoutWeight(1)
              // 动作入口：卡片本身点击是「进详情」，这个按钮单独开动作面板
              // （子元素的 onClick 不会冒泡到卡片）；执行中改显进度文案并吞掉点击
              if (this.busyId === c.id) {
                Text('执行中')
                  .fontSize(FONT_XS)
                  .fontColor(T_ACCENT)
              } else {
                Text('⋯')
                  .fontSize(FONT_S)
                  .fontColor(COL_FG_DIM)
                  .padding({ left: SP_S, right: SP_S })
                  .onClick((): void => {
                    this.onContainerAction(c);
                  })
              }
            }
            .width('100%')
            .alignItems(VerticalAlign.Center)

            Text(c.image)
              .fontSize(FONT_XS)
              .fontColor(COL_FG_DIM)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .width('100%')
              .margin({ top: 2 })
            // 状态与端口：端口可能为空（host 网络或未映射）
            Row({ space: SP_S }) {
              Text(c.ports === '' ? c.status : c.status + ' · ' + c.ports)
                .fontSize(FONT_XS)
                .fontColor(COL_FG_DIM)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .layoutWeight(1)
              // 不健康单独染红：混在灰色状态串里等于没提示
              if (healthOf(c.status) === 'unhealthy') {
                Text(healthText('unhealthy'))
                  .fontSize(FONT_XS)
                  .fontColor(T_DANGER)
              } else if (healthOf(c.status) === 'starting') {
                Text(healthText('starting'))
                  .fontSize(FONT_XS)
                  .fontColor(T_WARNING)
              }
            }
            .width('100%')
            .alignItems(VerticalAlign.Center)
            .margin({ top: 2 })

            // 实时占用：只有运行中且本轮采到值的容器才有这一行
            // （占用段与容器列表由同一条脚本采集，见 docker_overview_script）
            if (statsText(c) !== '') {
              Text(statsText(c))
                .fontSize(FONT_XS)
                .fontColor(T_ACCENT)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .width('100%')
                .margin({ top: 2 })
            }
          }
          .width('100%')
          .padding(SP_S)
          .borderRadius(RAD_XS)
          // 透明底 + 细边，而不是不透明色块：侧栏本身是半透明面板（壁纸/蒙层透出），
          // 实心卡片会变成浮在背景上的一排黑块；透明底让卡片底就是背景本身。
          .backgroundColor(Color.Transparent)
          .border({ width: 1, color: COL_BORDER })
          .alignItems(HorizontalAlign.Start)
          .margin({ bottom: SP_S })
          // 可点：按下时给出高亮反馈（原先的实心底色挪到这里，只在这一瞬间出现）
          .stateStyles({
            pressed: {
              .backgroundColor(T_BG_ELEVATED)
            }
          })
          .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.98 })
          .onClick((): void => {
            this.onInspect(c.id);
          })
        }, (c: DockerContainerRow): string => containerKey(c))
      }
      .width('100%')
    }
  }

  @Builder
  ImagesBody() {
    if (this.tab.dockerRes === null) {
      this.Empty('采集中...')
    } else if (this.images().length === 0) {
      this.Empty('没有镜像')
    } else {
      Column() {
        ForEach(this.images(), (m: DockerImageRow) => {
          Column() {
            Row({ space: SP_S }) {
              Text(m.repository + (m.tag === '' ? '' : ':' + m.tag))
                .fontSize(FONT_XS)
                .fontColor(COL_FG)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .layoutWeight(1)
              Text(m.size)
                .fontSize(FONT_XS)
                .fontColor(COL_FG_DIM)
              this.RemoveBtn((): void => {
                this.onRemoveRes('image', m.id, m.repository + (m.tag === '' ? '' : ':' + m.tag));
              })
            }
            .width('100%')
            .alignItems(VerticalAlign.Center)
            Text(shortId(m.id) + ' · ' + m.created_since)
              .fontSize(FONT_XS)
              .fontColor(COL_FG_DIM)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .width('100%')
              .margin({ top: 2 })
          }
          .width('100%')
          .padding(SP_S)
          .borderRadius(RAD_XS)
          .backgroundColor(Color.Transparent)
          .border({ width: 1, color: COL_BORDER })
          .alignItems(HorizontalAlign.Start)
          .margin({ bottom: SP_S })
        }, (m: DockerImageRow): string => m.id + '#' + m.repository + '#' + m.tag)
      }
      .width('100%')
    }
  }

  @Builder
  VolumesBody() {
    if (this.tab.dockerRes === null) {
      this.Empty('采集中...')
    } else if (this.volumes().length === 0) {
      this.Empty('没有数据卷')
    } else {
      Column() {
        ForEach(this.volumes(), (v: DockerVolumeRow) => {
          Row({ space: SP_S }) {
            Text(v.name)
              .fontSize(FONT_XS)
              .fontColor(COL_FG)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .layoutWeight(1)
            Text(v.driver)
              .fontSize(FONT_XS)
              .fontColor(COL_FG_DIM)
            this.RemoveBtn((): void => {
              this.onRemoveRes('volume', v.name, v.name);
            })
          }
          .width('100%')
          .padding(SP_S)
          .borderRadius(RAD_XS)
          .backgroundColor(Color.Transparent)
          .border({ width: 1, color: COL_BORDER })
          .alignItems(VerticalAlign.Center)
          .margin({ bottom: SP_S })
        }, (v: DockerVolumeRow): string => v.name + '#' + v.driver)
      }
      .width('100%')
    }
  }

  @Builder
  NetworksBody() {
    if (this.tab.dockerRes === null) {
      this.Empty('采集中...')
    } else if (this.networks().length === 0) {
      this.Empty('没有网络')
    } else {
      Column() {
        ForEach(this.networks(), (n: DockerNetworkRow) => {
          Row({ space: SP_S }) {
            Text(n.name)
              .fontSize(FONT_XS)
              .fontColor(COL_FG)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .layoutWeight(1)
            Text(n.driver)
              .fontSize(FONT_XS)
              .fontColor(COL_FG_DIM)
            this.RemoveBtn((): void => {
              this.onRemoveRes('network', n.id, n.name);
            })
          }
          .width('100%')
          .padding(SP_S)
          .borderRadius(RAD_XS)
          .backgroundColor(Color.Transparent)
          .border({ width: 1, color: COL_BORDER })
          .alignItems(VerticalAlign.Center)
          .margin({ bottom: SP_S })
        }, (n: DockerNetworkRow): string => n.id + '#' + n.name)
      }
      .width('100%')
    }
  }

  @Builder
  ComposeBody() {
    if (this.tab.dockerRes === null) {
      this.Empty('采集中...')
    } else if (this.composeProjects().length === 0) {
      this.Empty('没有 Compose 项目')
    } else {
      Column() {
        ForEach(this.composeProjects(), (p: DockerComposeProjectRow) => {
          Column() {
            Row({ space: SP_S }) {
              // 展开态箭头：收起时 ▸，展开时旋转成 ▾
              SymbolGlyph($r('sys.symbol.chevron_right'))
                .fontSize(11)
                .fontColor([COL_FG_DIM])
                .rotate({ angle: this.isComposeOpen(p) ? 90 : 0 })
              Text(p.name)
                .fontSize(FONT_XS)
                .fontColor(COL_FG)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .layoutWeight(1)
            }
            .width('100%')
            .alignItems(VerticalAlign.Center)
            Text(p.status === '' ? p.config_files : p.status)
              .fontSize(FONT_XS)
              .fontColor(COL_FG_DIM)
              .maxLines(2)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .width('100%')
              .margin({ top: 2 })
            // 展开区：服务 → 该服务下的容器。
            // 数据统一从 TermTab 取而不给 @Builder 传对象 —— 同一时刻只展开一个项目，
            // 没必要引入 ArkUI 里「@Builder 传引用对象不随状态刷新」的坑。
            if (this.isComposeOpen(p)) {
              this.ComposeServicesBlock()
            }
          }
          .width('100%')
          .padding(SP_S)
          .borderRadius(RAD_XS)
          .backgroundColor(Color.Transparent)
          .border({ width: 1, color: this.isComposeOpen(p) ? T_ACCENT : COL_BORDER })
          .alignItems(HorizontalAlign.Start)
          .margin({ bottom: SP_S })
          .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.98 })
          .onClick((): void => {
            this.onToggleCompose(p);
          })
        }, (p: DockerComposeProjectRow): string => this.composeKey(p))
      }
      .width('100%')
    }
  }

  // 展开项目的服务清单。两个层次共用一份数据：服务来自 compose config --services
  // （含尚未创建容器的服务），容器来自 compose ps -a。
  @Builder
  ComposeServicesBlock() {
    Divider().color(COL_BORDER).margin({ top: SP_S, bottom: SP_S })
    if (this.tab.dockerComposeQuerying) {
      Text('读取服务中...')
        .fontSize(FONT_XS)
        .fontColor(COL_FG_DIM)
        .width('100%')
    } else if (this.composeServices().length === 0) {
      Text('该项目没有服务')
        .fontSize(FONT_XS)
        .fontColor(COL_FG_DIM)
        .width('100%')
    } else {
      Column() {
        ForEach(this.composeServices(), (s: DockerComposeServiceRow) => {
          Column() {
            Row({ space: SP_S }) {
              Circle({ width: 6, height: 6 })
                .fill(s.status === 'running' ? T_SUCCESS : T_TEXT_MUTED)
              Text(s.name)
                .fontSize(FONT_XS)
                .fontColor(COL_FG)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .layoutWeight(1)
              // 状态为空 = 配置里声明了但从未创建过容器，这本身就是有用信息
              Text(s.status === '' ? '未创建' : s.status)
                .fontSize(FONT_XS)
                .fontColor(s.status === 'running' ? T_SUCCESS : COL_FG_DIM)
            }
            .width('100%')
            .alignItems(VerticalAlign.Center)

            ForEach(s.containers, (c: DockerComposeServiceContainerRow) => {
              Row({ space: SP_S }) {
                Text(shortId(c.id))
                  .fontSize(FONT_XS)
                  .fontColor(COL_FG_DIM)
                Text(c.name)
                  .fontSize(FONT_XS)
                  .fontColor(COL_FG)
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .layoutWeight(1)
                Text(c.state)
                  .fontSize(FONT_XS)
                  .fontColor(stateColor(c.state))
              }
              .width('100%')
              .padding({ left: SP_S, top: SP_XS, bottom: SP_XS })
              .border({ width: { left: 2 }, color: COL_BORDER })
              .alignItems(VerticalAlign.Center)
              .margin({ top: SP_XS })
            }, (c: DockerComposeServiceContainerRow): string => c.id + '#' + c.state)
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
          .margin({ bottom: SP_S })
        }, (s: DockerComposeServiceRow): string =>
          s.name + '#' + s.status + '#' + s.containers.length.toString())
      }
      .width('100%')
    }
  }

  // 开关关着时的提示条：这一页的数据是按需取的快照，不会自己刷新。
  // 顺带也让「容器监控」这个设置项在它唯一相关的页面里能被发现。
  @Builder
  RealtimeHint() {
    Row({ space: SP_S }) {
      Text('实时刷新已关闭')
        .fontSize(FONT_XS)
        .fontColor(COL_FG_DIM)
        .layoutWeight(1)
      Text('开启')
        .fontSize(FONT_XS)
        .fontColor(T_ACCENT)
    }
    .width('100%')
    .padding({ top: SP_S, bottom: SP_S })
    .alignItems(VerticalAlign.Center)
    .clickEffect({ level: ClickEffectLevel.LIGHT })
    .onClick((): void => {
      this.onEnable();
    })
  }

  // 底部：通往完整管理弹窗（详情/日志/生命周期这些精细操作不在侧栏里做）
  @Builder
  Footer() {
    Row({ space: SP_XS }) {
      Text('完整容器管理')
        .fontSize(FONT_XS)
        .fontColor(COL_FG_DIM)
        .layoutWeight(1)
      SymbolGlyph($r('sys.symbol.chevron_right'))
        .fontSize(13)
        .fontColor([COL_FG_DIM])
    }
    .width('100%')
    .padding({ top: SP_S, bottom: SP_S })
    .alignItems(VerticalAlign.Center)
    .clickEffect({ level: ClickEffectLevel.LIGHT })
    .onClick((): void => {
      this.onOpenFull();
    })
  }
}
