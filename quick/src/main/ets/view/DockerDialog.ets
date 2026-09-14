// Docker 容器管理弹窗（从 Index.ets 抽出）
// 数据来自 Rust 侧 quick-docker / quick-docker-res / quick-docker-inspect 三个采集事件，
// 统一挂在 TermTab 上由 @ObjectLink 观察；采集动作走回调，弹窗本身不直接调 NAPI。
//
// 拉取策略：容器列表随监控轮询自动刷新，镜像/卷/网络/Compose 只在首次切到对应页时拉取
// （docker ps -a 带 Size 列，比资源列表慢一个量级）。
import { T_TEXT_PRIMARY, T_TEXT_MUTED, T_BORDER_SUBTLE, T_BORDER_STRONG,
  T_ACCENT, T_SUCCESS, T_WARNING, T_DANGER, FS_XS, FS_SM, FS_MD, RADIUS_SM, RADIUS_LG,
  T_BG_ELEVATED } from '../model/Theme';
import { TermTab, DockerContainerRow, DockerImageRow, DockerVolumeRow,
  DockerNetworkRow, DockerComposeProjectRow, DockerMountRow,
  DockerContainerNetworkRow, DockerContainerStatsRow, DockerContainerDetails } from '../model/TermTab';

const COL_FG: string = T_TEXT_PRIMARY;
const COL_FG_DIM: string = T_TEXT_MUTED;
const COL_BORDER: string = T_BORDER_SUBTLE;
const COL_PANEL: string = T_BG_ELEVATED;

// 页签顺序即下标，Index.ets 用同一组常量做初始页
export enum DockerTab {
  CONTAINERS = 0,
  IMAGES = 1,
  VOLUMES = 2,
  NETWORKS = 3,
  COMPOSE = 4
}

const TAB_LABELS: string[] = ['容器', '镜像', '卷', '网络', 'Compose'];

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

// 详情未到达时的占位值：避免在 @Builder 里对可能为 null 的对象做深层属性访问
const EMPTY_DETAILS: DockerContainerDetails = {
  stats: null,
  started_at: '',
  finished_at: '',
  restart_count: 0,
  entrypoint: '',
  command: '',
  mounts: [],
  networks: []
};

@Component
export struct DockerDialog {
  @ObjectLink tab: TermTab;
  @Link dialogOpacity: number;
  @Link pageIndex: number;
  onClose: () => void = (): void => {};
  // 重新拉取容器列表（含版本信息）
  onRefreshContainers: () => void = (): void => {};
  // 按需拉取镜像/卷/网络/Compose
  onLoadResources: () => void = (): void => {};
  // 拉取单个容器详情；containerId 为空表示退出详情视图（不发请求）
  onInspect: (containerId: string) => void = (containerId: string): void => {};

  private panelBlur(hex: string): string {
    const a = Math.round(Math.min(100, Math.max(0, this.dialogOpacity)) * 2.55)
      .toString(16).padStart(2, '0');
    return '#' + a + hex.substring(1);
  }

  // ── 数据视图（未采集时返回空数组，避免 undefined 参与渲染）────────────
  private docker(): boolean {
    return this.tab.docker !== null && this.tab.docker.available;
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
    const v = d.version === '' ? '未知版本' : d.version;
    return v + (d.compose_available ? ' · compose 可用' : '');
  }

  // 详情视图是否展开（containerId 非空即展开）
  private inspecting(): boolean {
    return this.tab.dockerInspectId !== '';
  }

  // 非空详情：@Builder 内不做 null 收窄，统一走此访问器
  private det(): DockerContainerDetails {
    return this.tab.dockerInspect === null ? EMPTY_DETAILS : this.tab.dockerInspect;
  }

  private emptyText(): string {
    if (this.tab.docker === null) {
      return '采集中...';
    }
    if (!this.docker()) {
      return '远端未检测到 Docker（未安装或当前用户无权限访问 docker.sock）';
    }
    if (this.pageIndex === DockerTab.CONTAINERS) {
      return '没有容器';
    }
    if (this.tab.dockerRes === null) {
      return '采集中...';
    }
    return '暂无数据';
  }

  private refresh(): void {
    if (this.pageIndex === DockerTab.CONTAINERS) {
      this.onRefreshContainers();
    } else {
      this.onLoadResources();
    }
  }

  private switchTab(i: number): void {
    this.pageIndex = i;
    // 资源类页签首次进入时才拉取；容器页始终由监控轮询兜底
    if (i !== DockerTab.CONTAINERS && this.tab.dockerRes === null) {
      this.onLoadResources();
    }
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor('#000000E6')
        .onClick((): void => {
          this.onClose();
        })
        .transition(TransitionEffect.OPACITY.animation({ duration: 200, curve: Curve.EaseInOut }))

      Column() {
        this.Header()
        this.TabBar()
        Divider().color(COL_BORDER)

        Scroll() {
          Column() {
            if (this.inspecting()) {
              this.InspectBody()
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
          .width('100%')
          .padding({ left: 12, right: 12, top: 8, bottom: 12 })
        }
        .layoutWeight(1)
        .scrollBar(BarState.Auto)
        .align(Alignment.Top)
      }
      .width(560)
      .constraintSize({ maxWidth: '94%', maxHeight: '86%' })
      .height(560)
      .backgroundColor(this.panelBlur(COL_PANEL))
      .backdropBlur(24)
      .borderRadius(RADIUS_LG)
      .border({ width: 1, color: T_BORDER_STRONG })
      .clip(true)
      .transition(TransitionEffect.scale({ x: 0.94, y: 0.94 })
        .combine(TransitionEffect.OPACITY)
        .animation({ duration: 230, curve: Curve.Friction }))
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  Header() {
    Row({ space: 6 }) {
      Text('容器管理')
        .fontSize(FS_MD)
        .fontWeight(FontWeight.Medium)
        .fontColor(COL_FG)
      Text(this.versionText())
        .fontSize(FS_XS)
        .fontColor(COL_FG_DIM)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .layoutWeight(1)
      // 容器运行数快速概览（不占页签宽度）
      if (this.docker()) {
        Text(this.runningCount() + '/' + this.containers().length)
          .fontSize(FS_XS)
          .fontColor(T_SUCCESS)
      }
      SymbolGlyph($r('sys.symbol.arrow_clockwise'))
        .fontSize(15)
        .fontColor([COL_FG_DIM])
        .width(26)
        .height(26)
        .borderRadius(RADIUS_SM)
        .onClick((): void => {
          this.refresh();
        })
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
    .padding({ left: 12, right: 8, top: 8, bottom: 6 })
    .alignItems(VerticalAlign.Center)
  }

  @Builder
  TabBar() {
    Row() {
      ForEach(TAB_LABELS, (label: string, i: number) => {
        Column() {
          Text(label)
            .fontSize(FS_SM)
            .fontColor(this.pageIndex === i ? COL_FG : COL_FG_DIM)
          // 选中下划线
          Divider()
            .color(this.pageIndex === i ? T_ACCENT : Color.Transparent)
            .strokeWidth(2)
            .margin({ top: 4 })
        }
        .layoutWeight(1)
        .padding({ top: 6 })
        .onClick((): void => {
          this.switchTab(i);
        })
      }, (label: string, i: number): string => label + i)
    }
    .width('100%')
    .padding({ left: 8, right: 8 })
  }

  // ── 各页签内容 ────────────────────────────────────────────────────────

  @Builder
  ContainersBody() {
    if (this.containers().length === 0) {
      this.EmptyHint()
    } else {
      Column() {
        ForEach(this.containers(), (c: DockerContainerRow) => {
          Column() {
            Row({ space: 6 }) {
              Circle({ width: 8, height: 8 })
                .fill(stateColor(c.state))
              Text(c.name)
                .fontSize(FS_SM)
                .fontColor(COL_FG)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .layoutWeight(1)
              if (c.size !== '') {
                Text(c.size)
                  .fontSize(FS_XS)
                  .fontColor(COL_FG_DIM)
              }
            }
            .width('100%')
            .alignItems(VerticalAlign.Center)

            Text(c.image)
              .fontSize(FS_XS)
              .fontColor(COL_FG_DIM)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .width('100%')
              .margin({ top: 2 })
            // 状态与端口：端口可能为空（host 网络或未映射）
            Text(c.ports === '' ? c.status : c.status + ' · ' + c.ports)
              .fontSize(FS_XS)
              .fontColor(COL_FG_DIM)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .width('100%')
              .margin({ top: 2 })
          }
          .width('100%')
          .padding(10)
          .borderRadius(RADIUS_SM)
          .backgroundColor('#1AFFFFFF')
          .alignItems(HorizontalAlign.Start)
          .margin({ bottom: 8 })
          .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.98 })
          .onClick((): void => {
            this.onInspect(c.id);
          })
        }, (c: DockerContainerRow): string => c.id + '#' + c.state + '#' + c.status)
      }
      .width('100%')
    }
  }

  @Builder
  ImagesBody() {
    if (this.images().length === 0) {
      this.EmptyHint()
    } else {
      Column() {
        ForEach(this.images(), (m: DockerImageRow) => {
          Column() {
            Row({ space: 6 }) {
              Text(m.repository + (m.tag === '' ? '' : ':' + m.tag))
                .fontSize(FS_SM)
                .fontColor(COL_FG)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .layoutWeight(1)
              Text(m.size)
                .fontSize(FS_XS)
                .fontColor(COL_FG_DIM)
            }
            .width('100%')
            .alignItems(VerticalAlign.Center)
            Text(shortId(m.id) + ' · ' + m.created_since)
              .fontSize(FS_XS)
              .fontColor(COL_FG_DIM)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .width('100%')
              .margin({ top: 2 })
          }
          .width('100%')
          .padding(10)
          .borderRadius(RADIUS_SM)
          .backgroundColor('#1AFFFFFF')
          .alignItems(HorizontalAlign.Start)
          .margin({ bottom: 8 })
        }, (m: DockerImageRow): string => m.id + '#' + m.repository + '#' + m.tag)
      }
      .width('100%')
    }
  }

  @Builder
  VolumesBody() {
    if (this.volumes().length === 0) {
      this.EmptyHint()
    } else {
      Column() {
        ForEach(this.volumes(), (v: DockerVolumeRow) => {
          Row({ space: 6 }) {
            Text(v.name)
              .fontSize(FS_SM)
              .fontColor(COL_FG)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .layoutWeight(1)
            Text(v.driver)
              .fontSize(FS_XS)
              .fontColor(COL_FG_DIM)
          }
          .width('100%')
          .padding(10)
          .borderRadius(RADIUS_SM)
          .backgroundColor('#1AFFFFFF')
          .alignItems(VerticalAlign.Center)
          .margin({ bottom: 8 })
        }, (v: DockerVolumeRow): string => v.driver + '#' + v.name)
      }
      .width('100%')
    }
  }

  @Builder
  NetworksBody() {
    if (this.networks().length === 0) {
      this.EmptyHint()
    } else {
      Column() {
        ForEach(this.networks(), (n: DockerNetworkRow) => {
          Column() {
            Text(n.name)
              .fontSize(FS_SM)
              .fontColor(COL_FG)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .width('100%')
            Text(n.driver + ' · ' + n.scope + ' · ' + shortId(n.id))
              .fontSize(FS_XS)
              .fontColor(COL_FG_DIM)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .width('100%')
              .margin({ top: 2 })
          }
          .width('100%')
          .padding(10)
          .borderRadius(RADIUS_SM)
          .backgroundColor('#1AFFFFFF')
          .alignItems(HorizontalAlign.Start)
          .margin({ bottom: 8 })
        }, (n: DockerNetworkRow): string => n.id + '#' + n.name)
      }
      .width('100%')
    }
  }

  @Builder
  ComposeBody() {
    if (this.composeProjects().length === 0) {
      this.EmptyHint()
    } else {
      Column() {
        ForEach(this.composeProjects(), (p: DockerComposeProjectRow) => {
          Column() {
            Row({ space: 6 }) {
              Text(p.name)
                .fontSize(FS_SM)
                .fontColor(COL_FG)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .layoutWeight(1)
              Text(p.status)
                .fontSize(FS_XS)
                .fontColor(p.status === 'running' ? T_SUCCESS : COL_FG_DIM)
            }
            .width('100%')
            .alignItems(VerticalAlign.Center)
            if (p.config_files !== '') {
              Text(p.config_files)
                .fontSize(FS_XS)
                .fontColor(COL_FG_DIM)
                .maxLines(2)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .width('100%')
                .margin({ top: 2 })
            }
          }
          .width('100%')
          .padding(10)
          .borderRadius(RADIUS_SM)
          .backgroundColor('#1AFFFFFF')
          .alignItems(HorizontalAlign.Start)
          .margin({ bottom: 8 })
        }, (p: DockerComposeProjectRow): string => p.name + '#' + p.status)
      }
      .width('100%')
    }
  }

  // ── 容器详情（点容器后整页替换，返回按钮退出）──────────────────────────

  @Builder
  InspectBody() {
    Column() {
      Row({ space: 6 }) {
        SymbolGlyph($r('sys.symbol.chevron_left'))
          .fontSize(14)
          .fontColor([T_ACCENT])
          .width(20)
          .height(20)
          .onClick((): void => {
            this.onInspect('');
          })
        Text(shortId(this.tab.dockerInspectId))
          .fontSize(FS_SM)
          .fontColor(COL_FG)
          .layoutWeight(1)
          .maxLines(1)
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
      .margin({ bottom: 6 })

      if (this.tab.dockerInspectQuerying || this.tab.dockerInspect === null) {
        Text('读取容器详情中...')
          .fontSize(FS_XS)
          .fontColor(COL_FG_DIM)
          .width('100%')
          .padding({ top: 8 })
      } else {
        this.StatsBlock(this.det().stats)
        this.Kv('启动时间', this.det().started_at)
        if (this.det().finished_at !== '') {
          this.Kv('退出时间', this.det().finished_at)
        }
        this.Kv('重启次数', this.det().restart_count.toString())
        this.Kv('入口', this.det().entrypoint)
        this.Kv('命令', this.det().command)

        Text('挂载')
          .fontSize(FS_SM)
          .fontColor(COL_FG)
          .width('100%')
          .margin({ top: 10, bottom: 4 })
        if (this.det().mounts.length === 0) {
          Text('无 bind / volume 挂载')
            .fontSize(FS_XS)
            .fontColor(COL_FG_DIM)
            .width('100%')
        }
        ForEach(this.det().mounts, (m: DockerMountRow) => {
          Column() {
            Text(m.source + ' → ' + m.destination)
              .fontSize(FS_XS)
              .fontColor(COL_FG)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .width('100%')
            Text(m.kind + (m.mode === '' ? '' : ' · ' + m.mode) + (m.rw ? ' · rw' : ' · ro'))
              .fontSize(FS_XS)
              .fontColor(COL_FG_DIM)
              .maxLines(1)
              .width('100%')
          }
          .width('100%')
          .padding({ left: 8, top: 4, bottom: 4 })
          .border({ width: { left: 2 }, color: COL_BORDER })
          .margin({ bottom: 4 })
          .alignItems(HorizontalAlign.Start)
        }, (m: DockerMountRow): string => m.destination + '#' + m.source)

        if (this.det().networks.length > 0) {
          Text('网络')
            .fontSize(FS_SM)
            .fontColor(COL_FG)
            .width('100%')
            .margin({ top: 10, bottom: 4 })
          ForEach(this.det().networks, (n: DockerContainerNetworkRow) => {
            this.Kv(n.name, n.ip_address)
          }, (n: DockerContainerNetworkRow): string => n.name)
        }
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  // 实时资源占用（docker stats 单次快照）
  @Builder
  StatsBlock(s: DockerContainerStatsRow | null) {
    if (s === null) {
      Text('资源统计不可用')
        .fontSize(FS_XS)
        .fontColor(COL_FG_DIM)
        .width('100%')
        .margin({ bottom: 6 })
    } else {
      Column({ space: 3 }) {
        Row({ space: 8 }) {
          this.Metric('CPU', s.cpu_percent.toString() + '%')
          this.Metric('内存', s.memory_percent.toString() + '%')
        }
        .width('100%')
        Row({ space: 8 }) {
          this.Metric('用量', s.memory_usage)
          this.Metric('进程数', s.pids)
        }
        .width('100%')
        Row({ space: 8 }) {
          this.Metric('网络', s.net_io)
          this.Metric('磁盘', s.block_io)
        }
        .width('100%')
      }
      .width('100%')
      .padding(10)
      .borderRadius(RADIUS_SM)
      .backgroundColor('#1AFFFFFF')
      .margin({ bottom: 6 })
    }
  }

  @Builder
  Metric(label: string, value: string) {
    Column() {
      Text(label)
        .fontSize(FS_XS)
        .fontColor(COL_FG_DIM)
      Text(value)
        .fontSize(FS_SM)
        .fontColor(COL_FG)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    .layoutWeight(1)
    .alignItems(HorizontalAlign.Start)
  }

  // 详情键值行：值为空时显示 '-'，避免出现空白行看不出字段存在
  @Builder
  Kv(label: string, value: string) {
    Row({ space: 8 }) {
      Text(label)
        .fontSize(FS_XS)
        .fontColor(COL_FG_DIM)
        .width(64)
      Text(value === '' ? '-' : value)
        .fontSize(FS_XS)
        .fontColor(COL_FG)
        .layoutWeight(1)
        .maxLines(2)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    .width('100%')
    .padding({ top: 2, bottom: 2 })
    .alignItems(VerticalAlign.Top)
  }

  @Builder
  EmptyHint() {
    Text(this.emptyText())
      .fontSize(FS_XS)
      .fontColor(this.tab.docker !== null && !this.docker() ? T_DANGER : COL_FG_DIM)
      .width('100%')
      .padding({ top: 16 })
      .textAlign(TextAlign.Center)
  }
}

// 容器/镜像 ID 展示：12 位短 ID 即可区分，完整 ID 在详情页可复制场景下无必要
function shortId(id: string): string {
  return id.length > 12 ? id.substring(0, 12) : id;
}
