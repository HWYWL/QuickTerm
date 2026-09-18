// Docker 容器管理弹窗（从 Index.ets 抽出）
// 数据来自 Rust 侧 quick-docker / quick-docker-res / quick-docker-inspect 三个采集事件，
// 统一挂在 TermTab 上由 @ObjectLink 观察；采集动作走回调，弹窗本身不直接调 NAPI。
//
// 拉取策略：容器列表随监控轮询自动刷新，镜像/卷/网络/Compose 只在首次切到对应页时拉取
// （docker ps -a 带 Size 列，比资源列表慢一个量级）。
import { T_TEXT_PRIMARY, T_TEXT_MUTED, T_BORDER_SUBTLE,
  T_ACCENT, T_SUCCESS, T_WARNING, T_DANGER, FONT_XS, FONT_S, RAD_XS,
  T_BG_ELEVATED, SP_M, SP_S, SP_XS, SP_L } from '../model/Theme';
import { TermTab, DockerContainerRow, DockerImageRow, DockerVolumeRow,
  DockerNetworkRow, DockerComposeProjectRow, DockerMountRow,
  DockerContainerNetworkRow, DockerContainerStatsRow, DockerContainerDetails } from '../model/TermTab';
import { DialogShell } from './DialogShell';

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

// 卡片上的内联动作
interface DockerCardAction {
  key: string;
  label: string;
  danger: boolean;
}

// 按容器状态裁剪可执行的动作：给一个已停止的容器列「暂停」只会让人白点一次。
// key 的语义与 DockerActionDialog 完全一致，两者共用 Index.onContainerActionKey 的分发。
function cardActions(state: string): DockerCardAction[] {
  if (state === 'running') {
    return [
      { key: 'stop', label: '停止', danger: false },
      { key: 'restart', label: '重启', danger: false },
      { key: 'logs', label: '日志', danger: false },
      { key: 'shell', label: '进入', danger: false },
      { key: 'rm', label: '删除', danger: true },
    ];
  }
  if (state === 'paused') {
    return [
      { key: 'unpause', label: '恢复', danger: false },
      { key: 'stop', label: '停止', danger: false },
      { key: 'logs', label: '日志', danger: false },
      { key: 'rm', label: '删除', danger: true },
    ];
  }
  return [
    { key: 'start', label: '启动', danger: false },
    { key: 'logs', label: '日志', danger: false },
    { key: 'rm', label: '删除', danger: true },
  ];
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
  // 页签状态必须由弹窗自己持有（@State），不能直接 @Link 到 Index.dockerTab：
  // 组件写自己的 @Link 时，这次写入不会让**写入者本身**重新渲染 —— 左侧栏（另一个订阅者）
  // 会跟着切，弹窗自己的页签高亮和内容区却纹丝不动，正是「只有侧边栏变化」的成因。
  // 这里与设置弹窗的 uiPrefSel 用同一套路：本地 @State 负责刷新自己，回写交给 onTabChange。
  @State pageIndex: number = DockerTab.CONTAINERS;
  // 打开时定位到哪一页（Index.dockerTab，即左侧栏当前停在哪一页）；弹窗每次打开都是新实例
  @Prop initialTab: number = DockerTab.CONTAINERS;
  // 页签变更回写：Index 更新 dockerTab，左侧栏跟着切，两侧始终停在同一页
  onTabChange: (i: number) => void = (i: number): void => {};
  onClose: () => void = (): void => {};
  // 重新拉取容器列表（含版本信息）
  onRefreshContainers: () => void = (): void => {};
  // 按需拉取镜像/卷/网络/Compose
  onLoadResources: () => void = (): void => {};
  // 拉取单个容器详情；containerId 为空表示退出详情视图（不发请求）
  onInspect: (containerId: string) => void = (containerId: string): void => {};
  // 打开容器动作面板（启动/停止/重启/暂停/删除/日志/进入 shell）
  onContainerAction: (c: DockerContainerRow) => void = (c: DockerContainerRow): void => {};
  // 卡片内联动作：直接点某个按钮就下发（key 语义与 DockerActionDialog 一致）
  onContainerActionKey: (c: DockerContainerRow, key: string) => void =
    (c: DockerContainerRow, key: string): void => {};
  // 正在执行写操作的容器 id（'' = 空闲）
  @Prop busyId: string = '';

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
    // 先改本地状态（刷新弹窗自己），再回写父组件（同步左侧栏）
    this.pageIndex = i;
    this.onTabChange(i);
    // 资源类页签首次进入时才拉取；容器页由监控轮询（开着时）或按需取数兜底
    if (i !== DockerTab.CONTAINERS && this.tab.dockerRes === null) {
      this.onLoadResources();
    }
  }

  // 弹窗由 Index 的 if(this.showDocker) 条件渲染，每次打开都是新实例，
  // 所以这里直接用 initialTab 定位即可，不需要 @Watch 反向跟随。
  aboutToAppear(): void {
    this.pageIndex = this.initialTab;
    // 打开就停在资源类页签时，补一次拉取（否则会一直停在「采集中...」）
    if (this.pageIndex !== DockerTab.CONTAINERS && this.tab.dockerRes === null) {
      this.onLoadResources();
    }
  }

  build() {
    DialogShell({
      title: '容器管理',
      panelWidth: 560,
      widthRatio: '94%',
      maxHeightRatio: '86%',
      panelFixedHeight: 560,
      panelBase: COL_PANEL,
      // 面板可拖动
      panelDraggable: true,
      dialogOpacity: this.dialogOpacity,
      onClose: (): void => {
        this.onClose();
      },
      headerExtra: (): void => {
        this.HeaderExtra();
      },
      content: (): void => {
        this.body();
      },
    })
  }

  @Builder
  body() {
    // 进详情时整条页签栏收起：详情是「从某一页钻进去」的临时视图，页签留在上面
    // 既误导（点一下就会离开详情）又占掉本该留给详情的纵向空间。左三角返回后重新出现。
    if (!this.inspecting()) {
      this.TabBar()
      Divider().color(COL_BORDER)
    }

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
      .padding({ left: SP_M, right: SP_M, top: SP_S, bottom: SP_M })
    }
    .layoutWeight(1)
    .scrollBar(BarState.Auto)
    .align(Alignment.Top)
  }

  // 标题栏右侧附加区：版本号 + 运行概览 + 刷新（关闭按钮由外壳提供）
  @Builder
  HeaderExtra() {
    Row({ space: SP_S }) {
      Text(this.versionText())
        .fontSize(FONT_XS)
        .fontColor(COL_FG_DIM)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .constraintSize({ maxWidth: 180 })
      // 容器运行数快速概览（不占页签宽度）
      if (this.docker()) {
        Text(this.runningCount() + '/' + this.containers().length)
          .fontSize(FONT_XS)
          .fontColor(T_SUCCESS)
      }
      SymbolGlyph($r('sys.symbol.arrow_clockwise'))
        .fontSize(15)
        .fontColor([COL_FG_DIM])
        .width(26)
        .height(26)
        .borderRadius(RAD_XS)
        .onClick((): void => {
          this.refresh();
        })
    }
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
          // 选中下划线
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
    .padding({ left: SP_S, right: SP_S })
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
            Row({ space: SP_S }) {
              Circle({ width: 8, height: 8 })
                .fill(stateColor(c.state))
              Text(c.name)
                .fontSize(FONT_XS)
                .fontColor(COL_FG)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .layoutWeight(1)
              if (c.size !== '') {
                Text(c.size)
                  .fontSize(FONT_XS)
                  .fontColor(COL_FG_DIM)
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
            Text(c.ports === '' ? c.status : c.status + ' · ' + c.ports)
              .fontSize(FONT_XS)
              .fontColor(COL_FG_DIM)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .width('100%')
              .margin({ top: 2 })

            // 内联动作行：常用操作直接铺在卡片上，不必先点开菜单。
            // 按钮的 onClick 不会冒泡到卡片，所以点操作不会误触「进详情」。
            if (this.busyId === c.id) {
              Text('正在执行…')
                .fontSize(FONT_XS)
                .fontColor(T_ACCENT)
                .width('100%')
                .margin({ top: SP_S })
            } else {
              Row({ space: SP_S }) {
                ForEach(cardActions(c.state), (a: DockerCardAction) => {
                  Text(a.label)
                    .fontSize(FONT_XS)
                    .fontColor(a.danger ? T_DANGER : COL_FG)
                    .padding({ left: SP_M, right: SP_M, top: SP_XS, bottom: SP_XS })
                    .borderRadius(RAD_XS)
                    .border({ width: 1, color: a.danger ? T_DANGER : COL_BORDER })
                    .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
                    .onClick((): void => {
                      this.onContainerActionKey(c, a.key);
                    })
                }, (a: DockerCardAction): string => c.id + '#' + a.key)
              }
              .width('100%')
              .margin({ top: SP_S })
            }
          }
          .width('100%')
          .padding(SP_M)
          .borderRadius(RAD_XS)
          .backgroundColor('#1AFFFFFF')
          .alignItems(HorizontalAlign.Start)
          .margin({ bottom: SP_S })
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
          .padding(SP_M)
          .borderRadius(RAD_XS)
          .backgroundColor('#1AFFFFFF')
          .alignItems(HorizontalAlign.Start)
          .margin({ bottom: SP_S })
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
          }
          .width('100%')
          .padding(SP_M)
          .borderRadius(RAD_XS)
          .backgroundColor('#1AFFFFFF')
          .alignItems(VerticalAlign.Center)
          .margin({ bottom: SP_S })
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
              .fontSize(FONT_XS)
              .fontColor(COL_FG)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .width('100%')
            Text(n.driver + ' · ' + n.scope + ' · ' + shortId(n.id))
              .fontSize(FONT_XS)
              .fontColor(COL_FG_DIM)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .width('100%')
              .margin({ top: 2 })
          }
          .width('100%')
          .padding(SP_M)
          .borderRadius(RAD_XS)
          .backgroundColor('#1AFFFFFF')
          .alignItems(HorizontalAlign.Start)
          .margin({ bottom: SP_S })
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
            Row({ space: SP_S }) {
              Text(p.name)
                .fontSize(FONT_XS)
                .fontColor(COL_FG)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .layoutWeight(1)
              Text(p.status)
                .fontSize(FONT_XS)
                .fontColor(p.status === 'running' ? T_SUCCESS : COL_FG_DIM)
            }
            .width('100%')
            .alignItems(VerticalAlign.Center)
            if (p.config_files !== '') {
              Text(p.config_files)
                .fontSize(FONT_XS)
                .fontColor(COL_FG_DIM)
                .maxLines(2)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .width('100%')
                .margin({ top: 2 })
            }
          }
          .width('100%')
          .padding(SP_M)
          .borderRadius(RAD_XS)
          .backgroundColor('#1AFFFFFF')
          .alignItems(HorizontalAlign.Start)
          .margin({ bottom: SP_S })
        }, (p: DockerComposeProjectRow): string => p.name + '#' + p.status)
      }
      .width('100%')
    }
  }

  // ── 容器详情（点容器后整页替换，返回按钮退出）──────────────────────────

  @Builder
  InspectBody() {
    Column() {
      Row({ space: SP_S }) {
        SymbolGlyph($r('sys.symbol.chevron_left'))
          .fontSize(14)
          .fontColor([T_ACCENT])
          .width(20)
          .height(20)
          .onClick((): void => {
            this.onInspect('');
          })
        Text(shortId(this.tab.dockerInspectId))
          .fontSize(FONT_XS)
          .fontColor(COL_FG)
          .layoutWeight(1)
          .maxLines(1)
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
      .margin({ bottom: SP_S })

      if (this.tab.dockerInspectQuerying || this.tab.dockerInspect === null) {
        Text('读取容器详情中...')
          .fontSize(FONT_XS)
          .fontColor(COL_FG_DIM)
          .width('100%')
          .padding({ top: SP_S })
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
          .fontSize(FONT_XS)
          .fontColor(COL_FG)
          .width('100%')
          .margin({ top: SP_M, bottom: SP_XS })
        if (this.det().mounts.length === 0) {
          Text('无 bind / volume 挂载')
            .fontSize(FONT_XS)
            .fontColor(COL_FG_DIM)
            .width('100%')
        }
        ForEach(this.det().mounts, (m: DockerMountRow) => {
          Column() {
            Text(m.source + ' → ' + m.destination)
              .fontSize(FONT_XS)
              .fontColor(COL_FG)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .width('100%')
            Text(m.kind + (m.mode === '' ? '' : ' · ' + m.mode) + (m.rw ? ' · rw' : ' · ro'))
              .fontSize(FONT_XS)
              .fontColor(COL_FG_DIM)
              .maxLines(1)
              .width('100%')
          }
          .width('100%')
          .padding({ left: SP_S, top: SP_XS, bottom: SP_XS })
          .border({ width: { left: 2 }, color: COL_BORDER })
          .margin({ bottom: SP_XS })
          .alignItems(HorizontalAlign.Start)
        }, (m: DockerMountRow): string => m.destination + '#' + m.source)

        if (this.det().networks.length > 0) {
          Text('网络')
            .fontSize(FONT_XS)
            .fontColor(COL_FG)
            .width('100%')
            .margin({ top: SP_M, bottom: SP_XS })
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
        .fontSize(FONT_XS)
        .fontColor(COL_FG_DIM)
        .width('100%')
        .margin({ bottom: SP_S })
    } else {
      Column({ space: 3 }) {
        Row({ space: SP_S }) {
          this.Metric('CPU', s.cpu_percent.toString() + '%')
          this.Metric('内存', s.memory_percent.toString() + '%')
        }
        .width('100%')
        Row({ space: SP_S }) {
          this.Metric('用量', s.memory_usage)
          this.Metric('进程数', s.pids)
        }
        .width('100%')
        Row({ space: SP_S }) {
          this.Metric('网络', s.net_io)
          this.Metric('磁盘', s.block_io)
        }
        .width('100%')
      }
      .width('100%')
      .padding(SP_M)
      .borderRadius(RAD_XS)
      .backgroundColor('#1AFFFFFF')
      .margin({ bottom: SP_S })
    }
  }

  @Builder
  Metric(label: string, value: string) {
    Column() {
      Text(label)
        .fontSize(FONT_XS)
        .fontColor(COL_FG_DIM)
      Text(value)
        .fontSize(FONT_XS)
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
    Row({ space: SP_S }) {
      Text(label)
        .fontSize(FONT_XS)
        .fontColor(COL_FG_DIM)
        .width(64)
      Text(value === '' ? '-' : value)
        .fontSize(FONT_XS)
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
      .fontSize(FONT_XS)
      .fontColor(this.tab.docker !== null && !this.docker() ? T_DANGER : COL_FG_DIM)
      .width('100%')
      .padding({ top: SP_L })
      .textAlign(TextAlign.Center)
  }
}

// 容器/镜像 ID 展示：12 位短 ID 即可区分，完整 ID 在详情页可复制场景下无必要
function shortId(id: string): string {
  return id.length > 12 ? id.substring(0, 12) : id;
}
