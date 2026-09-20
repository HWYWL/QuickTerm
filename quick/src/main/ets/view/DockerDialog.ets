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
  DockerNetworkRow, DockerComposeProjectRow, DockerComposeServiceRow,
  DockerComposeServiceContainerRow, DockerMountRow,
  DockerContainerNetworkRow, DockerContainerStatsRow, DockerContainerDetails,
  DockerKeyValueRow, DockerPortRow } from '../model/TermTab';
import { DialogShell } from './DialogShell';

// 颜色别名一律以别名导入 token（export let + 实时绑定），随外观主题切换
import { T_TEXT_PRIMARY as COL_FG, T_TEXT_MUTED as COL_FG_DIM,
  T_BORDER_SUBTLE as COL_BORDER, T_BG_ELEVATED as COL_PANEL } from '../model/Theme';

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

// 从 `docker ps` 的 STATUS 文本里提取健康检查状态。
// 该列形如 "Up 2 minutes (healthy)" / "Up 1 second (health: starting)" / "Up 3 minutes (unhealthy)"，
// 没有健康检查时括号不出现。之所以在本地解析而不新增一列采集，是因为
// docker ps 已经把这信息带回来了，再为它单独跑一次 inspect 不划算。
export function healthOf(status: string): string {
  if (status.indexOf('(unhealthy)') >= 0) {
    return 'unhealthy';
  }
  if (status.indexOf('(health: starting)') >= 0) {
    return 'starting';
  }
  if (status.indexOf('(healthy)') >= 0) {
    return 'healthy';
  }
  return '';
}

// 健康态提示文案（卡片与详情共用）
export function healthText(health: string): string {
  if (health === 'healthy') {
    return '健康';
  }
  if (health === 'unhealthy') {
    return '不健康';
  }
  if (health === 'starting') {
    return '健康检查启动中';
  }
  return '';
}

// 健康态 → 颜色。不健康压过一切（哪怕容器还在 running），这是最需要被看见的状态。
export function healthColor(health: string, fallback: string): string {
  if (health === 'unhealthy') {
    return T_DANGER;
  }
  if (health === 'starting') {
    return T_WARNING;
  }
  if (health === 'healthy') {
    return T_SUCCESS;
  }
  return fallback;
}

// 容器圆点颜色：状态色打底，健康态优先
export function containerColor(c: DockerContainerRow): string {
  return healthColor(healthOf(c.status), stateColor(c.state));
}

// 百分比保留一位小数：docker 回的是 "0.00%" 这类两位小数，直接铺在窄卡片上太吵
export function percentText(v: number): string {
  return (Math.round(v * 10) / 10).toFixed(1) + '%';
}

// 容器实时占用文案（CPU% + 内存）。占用段由容器列表那条脚本一并采集
// （见 docker_overview_script）：`docker stats` 不会列出已停止的容器，
// 因此 stats 为 null 时返回空串，调用方据此整行不渲染。
export function statsText(c: DockerContainerRow): string {
  if (c.stats === null) {
    return '';
  }
  return 'CPU ' + percentText(c.stats.cpu_percent) + ' · 内存 ' + c.stats.memory_usage;
}

// 容器行的 ForEach key。占用值必须并进 key：ArkUI 对 key 未变的表项会复用旧组件、
// 不重新渲染，不把 CPU/内存算进来，数字就会一直停在第一帧。
export function containerKey(c: DockerContainerRow): string {
  const s = c.stats;
  const stats = s === null ? '-' : percentText(s.cpu_percent) + '/' + s.memory_usage;
  return c.id + '#' + c.state + '#' + c.status + '#' + stats;
}

// 卡片上的内联动作
interface DockerCardAction {
  key: string;
  label: string;
  danger: boolean;
}

// Compose 项目上的内联动作。key 与 Index.onComposeAction 的语义一一对应
// （up 固定展开成 `up -d`，其余原样作为 compose 子命令）。
interface DockerComposeAction {
  key: string;
  label: string;
  danger: boolean;
}

// 按项目状态裁剪动作：给一个已经停掉的项目列「停止」只会让人白点一次。
function composeActions(status: string): DockerComposeAction[] {
  // compose ps 的 status 常带计数（running(2) / exited(1)），所以用包含判断而不是相等
  const running = status.indexOf('running') >= 0;
  if (running) {
    return [
      { key: 'stop', label: '停止', danger: false },
      { key: 'restart', label: '重启', danger: false },
      // up -d 对已运行项目是「按当前 compose 文件重建有变化的服务」，故叫更新
      { key: 'up', label: '更新', danger: false },
      { key: 'down', label: '删除', danger: true },
    ];
  }
  return [
    { key: 'up', label: '启动', danger: false },
    { key: 'down', label: '删除', danger: true },
  ];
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
  health: '',
  restart_policy: '',
  entrypoint: '',
  command: '',
  env: [],
  labels: [],
  ports: [],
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
  // 展开 / 收起某个 Compose 项目（按需拉取该项目的服务与容器）
  onToggleCompose: (p: DockerComposeProjectRow) => void =
    (p: DockerComposeProjectRow): void => {};
  // Compose 项目生命周期动作（key ∈ up | stop | restart | down）。
  // 命令拼装、down 的确认、执行与回拉都在 Index —— 弹窗不接触命令串与风险文案。
  onComposeAction: (p: DockerComposeProjectRow, key: string) => void =
    (p: DockerComposeProjectRow, key: string): void => {};
  // 正在执行生命周期动作的项目名（'' = 空闲）：该行按钮换成「执行中…」
  @Prop composeBusy: string = '';
  // 删除镜像 / 卷 / 网络。kind ∈ image | volume | network，
  // label 用于依赖检查与确认文案（镜像用 repo:tag，卷/网络用名字）。
  onRemoveRes: (kind: string, id: string, label: string) => void =
    (kind: string, id: string, label: string): void => {};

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

  // 已展开项目的服务列表（未展开 / 拉取中时为空数组，避免 null 参与渲染）
  private composeServices(): DockerComposeServiceRow[] {
    return this.tab.dockerComposeServices === null ? [] : this.tab.dockerComposeServices;
  }

  // 该项目是否处于展开态。同一时刻只展开一个，故直接比名字即可。
  private isComposeOpen(p: DockerComposeProjectRow): boolean {
    return this.tab.dockerComposeProject === p.name;
  }

  // ForEach 的 key：把展开态与执行态并进去，状态变化时该行才会重建
  //（ArkUI 对 key 未变的表项复用旧组件、不重新渲染，见 containerKey 的同类说明）。
  private composeKey(p: DockerComposeProjectRow): string {
    return p.name + '#' + p.status + '#' + (this.isComposeOpen(p) ? '1' : '0')
      + '#' + (this.composeBusy === p.name ? '1' : '0');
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

  // 卡片第二行：状态 + 健康态 + 端口，缺项直接不出现（不留空分隔符）
  private statusLine(c: DockerContainerRow): string {
    const parts: string[] = [c.status];
    const health = healthText(healthOf(c.status));
    if (health !== '') {
      parts.push(health);
    }
    if (c.ports !== '') {
      parts.push(c.ports);
    }
    return parts.join(' · ');
  }

  // 端口行转成通用的键值结构，复用 KeyValueBlock 渲染
  private portItems(): DockerKeyValueRow[] {
    const items: DockerKeyValueRow[] = [];
    for (const p of this.det().ports) {
      items.push({ key: p.container_port, value: this.portText(p) });
    }
    return items;
  }

  // 端口映射一行文案：未发布到宿主机的端口只显示容器侧
  private portText(p: DockerPortRow): string {
    if (p.host_port === '') {
      return p.container_port + ' (仅容器内)';
    }
    const host = p.host_ip === '' || p.host_ip === '0.0.0.0' || p.host_ip === '::'
      ? p.host_port
      : p.host_ip + ':' + p.host_port;
    return host + ' → ' + p.container_port;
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
                .fill(containerColor(c))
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
            // 状态 + 健康态 + 端口：健康/端口都可能缺（未配 HEALTHCHECK、host 网络或未映射）
            Row({ space: SP_S }) {
              Text(this.statusLine(c))
                .fontSize(FONT_XS)
                .fontColor(COL_FG_DIM)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .layoutWeight(1)
              // 不健康单独染红：混在灰色状态串里等于没提示
              if (healthOf(c.status) === 'unhealthy') {
                Text('不健康')
                  .fontSize(FONT_XS)
                  .fontColor(T_DANGER)
              }
            }
            .width('100%')
            .alignItems(VerticalAlign.Center)
            .margin({ top: 2 })

            // 实时占用：随容器列表轮询刷新（停止状态的容器取不到统计值，整行不出现）
            if (statsText(c) !== '') {
              Text(statsText(c))
                .fontSize(FONT_XS)
                .fontColor(T_ACCENT)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .width('100%')
                .margin({ top: 2 })
            }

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
        }, (c: DockerContainerRow): string => containerKey(c))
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
              this.RemoveAction('image', m.id, m.repository + (m.tag === '' ? '' : ':' + m.tag))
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
            this.RemoveAction('volume', v.name, v.name)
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
            Row({ space: SP_S }) {
              Text(n.name)
                .fontSize(FONT_XS)
                .fontColor(COL_FG)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .layoutWeight(1)
              this.RemoveAction('network', n.name, n.name)
            }
            .width('100%')
            .alignItems(VerticalAlign.Center)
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
            // 生命周期动作：行内直接下发，不必先展开再找按钮。
            // 按钮的 onClick 不冒泡到外层，所以点操作不会误触「展开/收起」。
            if (this.composeBusy === p.name) {
              Text('正在执行…')
                .fontSize(FONT_XS)
                .fontColor(T_ACCENT)
                .width('100%')
                .margin({ top: SP_S })
            } else {
              Row({ space: SP_S }) {
                ForEach(composeActions(p.status), (a: DockerComposeAction) => {
                  Text(a.label)
                    .fontSize(FONT_XS)
                    .fontColor(a.danger ? T_DANGER : COL_FG)
                    .padding({ left: SP_M, right: SP_M, top: SP_XS, bottom: SP_XS })
                    .borderRadius(RAD_XS)
                    .border({ width: 1, color: a.danger ? T_DANGER : COL_BORDER })
                    .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
                    .onClick((): void => {
                      this.onComposeAction(p, a.key);
                    })
                }, (a: DockerComposeAction): string => p.name + '#' + a.key)
              }
              .width('100%')
              .margin({ top: SP_S })
            }
            // 展开区：服务 → 该服务下的容器。
            // 数据统一从 TermTab 取而不给 @Builder 传对象 —— 同一时刻只展开一个项目，
            // 没必要引入 ArkUI 里「@Builder 传引用对象不随状态刷新」的坑。
            if (this.isComposeOpen(p)) {
              this.ComposeServicesBlock()
            }
          }
          .width('100%')
          .padding(SP_M)
          .borderRadius(RAD_XS)
          .backgroundColor('#1AFFFFFF')
          .alignItems(HorizontalAlign.Start)
          .margin({ bottom: SP_S })
          .stateStyles({
            pressed: {
              .backgroundColor(T_BG_ELEVATED)
            }
          })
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
                  .fontColor(c.state === 'running' ? T_SUCCESS : COL_FG_DIM)
              }
              .width('100%')
              .padding({ left: SP_L, top: SP_XS, bottom: SP_XS })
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
        // 健康态 / 重启策略都只在配置了才显示：多数容器两者皆无，硬占两行反而稀释有效信息
        if (this.det().health !== '') {
          Row({ space: SP_S }) {
            Text('健康检查')
              .fontSize(FONT_XS)
              .fontColor(COL_FG_DIM)
              .width(64)
            Circle({ width: 6, height: 6 })
              .fill(healthColor(this.det().health, T_TEXT_MUTED))
            Text(healthText(this.det().health))
              .fontSize(FONT_XS)
              .fontColor(healthColor(this.det().health, COL_FG))
              .layoutWeight(1)
          }
          .width('100%')
          .padding({ top: 2, bottom: 2 })
          .alignItems(VerticalAlign.Center)
        }
        if (this.det().restart_policy !== '') {
          this.Kv('重启策略', this.det().restart_policy)
        }
        this.Kv('入口', this.det().entrypoint)
        this.Kv('命令', this.det().command)

        if (this.det().ports.length > 0) {
          this.SectionTitle('端口', this.det().ports.length)
          this.KeyValueBlock(this.portItems(), 'port')
        }

        this.SectionTitle('挂载', this.det().mounts.length)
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
          this.SectionTitle('网络', this.det().networks.length)
          ForEach(this.det().networks, (n: DockerContainerNetworkRow) => {
            this.Kv(n.name, n.ip_address)
          }, (n: DockerContainerNetworkRow): string => n.name)
        }

        // 环境变量与标签：排障时最常要看的两项，放在最后（内容可能很长，不挤占前面的关键信息）
        if (this.det().env.length > 0) {
          this.SectionTitle('环境变量', this.det().env.length)
          this.KeyValueBlock(this.det().env, 'env')
        }
        if (this.det().labels.length > 0) {
          this.SectionTitle('标签', this.det().labels.length)
          this.KeyValueBlock(this.det().labels, 'label')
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

  // 详情内的小节标题（可带条目数），统一间距，免得各段落各写一份 margin
  @Builder
  SectionTitle(title: string, count: number) {
    Row({ space: SP_XS }) {
      Text(title)
        .fontSize(FONT_XS)
        .fontColor(COL_FG)
      if (count > 0) {
        Text(count.toString())
          .fontSize(FONT_XS)
          .fontColor(COL_FG_DIM)
      }
    }
    .width('100%')
    .margin({ top: SP_M, bottom: SP_XS })
    .alignItems(VerticalAlign.Center)
  }

  // 环境变量 / 标签 / 端口共用：左键右键的紧凑两列，超长值截断
  @Builder
  KeyValueBlock(items: DockerKeyValueRow[], prefix: string) {
    ForEach(items, (item: DockerKeyValueRow) => {
      Row({ space: SP_S }) {
        Text(item.key)
          .fontSize(FONT_XS)
          .fontColor(COL_FG_DIM)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width(120)
        Text(item.value === '' ? '-' : item.value)
          .fontSize(FONT_XS)
          .fontColor(COL_FG)
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)
      }
      .width('100%')
      .padding({ top: 2, bottom: 2 })
      .alignItems(VerticalAlign.Top)
    }, (item: DockerKeyValueRow): string => prefix + '#' + item.key)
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

  // 资源（镜像/卷/网络）的删除入口。这里只负责触发：
  // 真正的「先查依赖占用、再弹确认」在 Index 侧完成，因为要用 shell 回执才能知道谁在用它。
  @Builder
  RemoveAction(kind: string, id: string, label: string) {
    if (this.busyId === id) {
      Text('处理中…')
        .fontSize(FONT_XS)
        .fontColor(T_ACCENT)
    } else {
      Text('删除')
        .fontSize(FONT_XS)
        .fontColor(T_DANGER)
        .padding({ left: SP_M, right: SP_M, top: SP_XS, bottom: SP_XS })
        .borderRadius(RAD_XS)
        .border({ width: 1, color: T_DANGER })
        .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
        .onClick((): void => {
          this.onRemoveRes(kind, id, label);
        })
    }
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
