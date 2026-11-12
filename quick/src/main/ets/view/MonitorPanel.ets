// 右侧"运行状态"监控边栏（220px 垂直停靠）
// 结构：状态头（圆点+标题+折叠钮 / host 行可点击复制）│服务器资源（CPU/内存/缓存/负载）
//      │网络（远端图表 + 本机图表）│磁盘（路径 + 可用/大小 + 用量底色）│版本号
// 状态观察：@ObjectLink 直读 TermTab；StatRow/NetGraph 子组件内直读属性，
// 避免父 @Builder 传值参数导致的刷新失效
import { pasteboard } from '@kit.BasicServicesKit';
import { DiskInfo } from '../model/Types';
import { TermTab, ProcRow, GpuRow, NpuRow } from '../model/TermTab';
import { RedisInfo, RedisClientRow } from '../model/remote/RedisProtocolParser';
import { T_BG_ROOT, T_BORDER_SUBTLE,
  T_TEXT_PRIMARY, T_TEXT_SECONDARY, T_TEXT_MUTED,
  T_ACCENT, T_SUCCESS, T_WARNING, T_DANGER, FONT_XS, FONT_S,
  RAD_XS, RAD_S, SP_XS, SP_S, SP_M, withAlpha } from '../model/Theme';
import { FormatUtil } from '../model/FormatUtil';
import { percentText } from './DockerDialog';
import { APP_VERSION } from '../model/Version';

// 加速卡面板最多同时铺开的卡片数（GPU / NPU 各一张，其余折叠为计数行）
const ACCEL_CARD_LIMIT: number = 1;

// MB → 紧凑容量文本（<1G 保留 MB，避免 "0.0G"）
function fmtMb(mb: number): string {
  return mb >= 1024 ? (Math.round(mb / 102.4) / 10).toFixed(1) + 'G' : mb + 'M';
}

// 百分比文本：null 表示该指标在本次采集中不可用（驱动版本差异）
function fmtPercent(v: number | null): string {
  return v === null ? '-' : Math.round(v) + '%';
}

function fmtTemp(v: number | null): string {
  return v === null ? '' : Math.round(v) + '°C';
}

// 加速卡内存文本：核显用的是共享系统内存，与独显的独立显存区分开；
// 核显拿不到内存计数时（Intel iGPU 无此导出）只提示是共享内存。
function fmtAccelMem(usedMb: number, totalMb: number, shared: boolean): string {
  if (shared) {
    return totalMb > 0 ? '共享 ' + fmtMb(usedMb) + '/' + fmtMb(totalMb) : '共享内存';
  }
  return fmtMb(usedMb) + '/' + fmtMb(totalMb);
}

// 负载配色：越高越告警
function loadColor(v: number | null): string {
  if (v === null) {
    return T_TEXT_MUTED;
  }
  return v >= 90 ? T_DANGER : (v >= 70 ? T_WARNING : T_SUCCESS);
}

// uname -m 的 ARM 取值集合：ARM 上的核显基本是 SoC 平台设备，
// sysfs 只能给出设备树名字，装了 inxi 才拿得到厂商型号/显存。
const ARM_ARCHS: string[] = ['aarch64', 'arm64', 'armv7l', 'armv6l', 'armv8l', 'arm'];

function isArmArch(arch: string): boolean {
  return ARM_ARCHS.indexOf(arch.trim().toLowerCase()) >= 0;
}

// 单行资源统计：标签 + 进度条（百分比叠在条上）+ 右侧用量
@Component
struct StatRow {
  @ObjectLink tab: TermTab;
  label: string = '';
  barColor: ResourceColor = T_ACCENT;
  mode: string = 'cpu'; // 'cpu' | 'mem' | 'cache'

  percent(): number {
    if (this.mode === 'mem') {
      return this.tab.memUsage;
    }
    if (this.mode === 'cache') {
      return this.tab.cacheUsage;
    }
    return this.tab.cpuUsage;
  }

  detail(): string {
    if (this.mode === 'mem') {
      return this.tab.memUsed + '/' + this.tab.memTotal;
    }
    if (this.mode === 'cache') {
      return this.tab.cacheUsed + '/' + this.tab.cacheTotal;
    }
    return '';
  }

  build() {
    Row() {
      Text(this.label)
        .fontSize(FONT_XS)
        .fontColor(T_TEXT_SECONDARY)
        .width(52)
        .maxLines(1)
      // 进度条（底 T_BG_ROOT + 填充色 + 百分比文字）
      Stack({ alignContent: Alignment.Start }) {
        Row()
          .width(Math.min(100, Math.max(0, this.percent())) + '%')
          .height('100%')
          .backgroundColor(this.barColor)
        Text(Math.round(this.percent()) + '%')
          .fontSize(FONT_XS)
          .fontColor(T_TEXT_PRIMARY)
          .margin({ left: SP_S })
      }
      .width('100%')
      .height(14)
      .borderRadius(2)
      .backgroundColor(Color.Transparent) // 壁纸模式下透出蒙层
      .layoutWeight(2)
      .clip(true)

      Text(this.detail())
        .fontSize(FONT_XS)
        .fontColor(T_TEXT_MUTED)
        .textAlign(TextAlign.End)
        .maxLines(1)
        .width(72)
        .margin({ left: SP_S })
    }
    .width('100%')
    .height(22)
    .alignItems(VerticalAlign.Center)
  }
}

// 千分位：命中次数这种大数不分组根本读不出量级
function fmtCount(n: number): string {
  if (n < 0) {
    return '—';
  }
  const s = String(n);
  let out = '';
  for (let i = 0; i < s.length; i++) {
    out = out + s.charAt(i);
    const fromEnd = s.length - i;
    if (fromEnd > 1 && (fromEnd - 1) % 3 === 0) {
      out = out + ',';
    }
  }
  return out;
}

// 字节 → 紧凑文本（系统内存总量 / 客户端输出缓冲等都要用；详情弹窗也用它）
export function fmtBytes(n: number): string {
  if (n < 0) {
    return '—';
  }
  if (n >= 1024 * 1024 * 1024) {
    return (Math.round(n / (1024 * 1024 * 1024) * 10) / 10) + 'G';
  }
  if (n >= 1024 * 1024) {
    return Math.round(n / (1024 * 1024)) + 'M';
  }
  if (n >= 1024) {
    return Math.round(n / 1024) + 'K';
  }
  return n + 'B';
}

/**
 * Redis 会话专用的「服务器资源」行：与 StatRow **同形**，但数据来自 redisInfo。
 *
 * 为什么单独成一个组件，而不是给 StatRow 加分支：StatRow 读的是 tab.cpuUsage /
 * memUsage / cacheUsed 这些**远端系统采集**字段，而 Redis 直连没有那些采集 ——
 * 把 Redis 的数值写进那些字段会把系统采集污染掉（SSH 会话就再也拿不到真数据了）。
 * 独立组件让 SSH 那条路一行都不动，各走各的数据源。
 */
@Component
struct RedisStatRow {
  label: string = '';
  barColor: ResourceColor = T_ACCENT;
  // 进度条占比（0~100）；-1 = 算不出来（只画底槽 + 内部文字显示「—」）
  @Prop percent: number = -1;
  @Prop innerText: string = '—';
  // 右侧明细（内存 = 已用/上限；缓存命中 = 命中次数）
  @Prop detail: string = '';

  build() {
    Row() {
      Text(this.label)
        .fontSize(FONT_XS)
        .fontColor(T_TEXT_SECONDARY)
        .width(52)
        .maxLines(1)
      Stack({ alignContent: Alignment.Start }) {
        Row()
          .width(Math.min(100, Math.max(0, this.percent < 0 ? 0 : this.percent)) + '%')
          .height('100%')
          .backgroundColor(this.barColor)
        Text(this.innerText)
          .fontSize(FONT_XS)
          .fontColor(T_TEXT_PRIMARY)
          .margin({ left: SP_S })
      }
      .width('100%')
      .height(14)
      .borderRadius(2)
      .backgroundColor(Color.Transparent) // 壁纸模式下透出蒙层（与 StatRow 一致）
      .layoutWeight(2)
      .clip(true)

      Text(this.detail)
        .fontSize(FONT_XS)
        .fontColor(T_TEXT_MUTED)
        .textAlign(TextAlign.End)
        .maxLines(1)
        .width(84)
        .margin({ left: SP_S })
    }
    .width('100%')
    .height(22)
    .alignItems(VerticalAlign.Center)
  }
}

/**
 * 客户端行（`CLIENT LIST` 的一行）：与进程行同形 —— 行底一条色块 + 三列。
 *
 * 色块表示 **omem（输出缓冲占用）**，宽度按本列表最大值归一化、颜色按绝对值分档。
 * 选它而不是 CPU%（进程行用的那个）有两个原因：CPU 在 Redis 里是全局指标（上面的
 * CPU 行已经画了），而 omem 是**每连接**唯一值得告警的量 —— 客户端不读数据时它会一路
 * 涨到几百 MB 把 Redis 内存吃爆（MONITOR/SUBSCRIBE 忘了关、慢消费者）。
 * omem 正常在几 KB 量级：上百 KB 该看一眼，上 MB 就是那条连接有问题了。
 */
@Component
struct RedisClientLine {
  @ObjectLink c: RedisClientRow;
  // 本列表里的最大 omem：用于把色块宽度归一化（都还是小值时也能看出相对大小）
  @Prop maxOmem: number = 0;
  // 点击整行：上报给父组件（父组件只广播选中的 id，页面据此弹详情）
  onTap: (c: RedisClientRow) => void = (): void => {};

  private barPct(): number {
    if (this.maxOmem <= 0 || this.c.omem <= 0) {
      return 0;
    }
    // 下限 2%：有值就画出一小截，免得看起来像「没有」
    return Math.min(100, Math.max(2, this.c.omem / this.maxOmem * 100));
  }

  private barColor(): string {
    if (this.c.omem >= 1024 * 1024) {
      return '#5acc3333';   // ≥1MB：红（与磁盘用量同一套色板）
    }
    if (this.c.omem >= 128 * 1024) {
      return '#5affff00';   // ≥128KB：黄
    }
    return '#334d9eff';     // 正常：蓝（与进程行一致）
  }

  build() {
    Stack({ alignContent: Alignment.Start }) {
      Row()
        .width(this.barPct() + '%')
        .height('100%')
        .backgroundColor(this.barColor())
      Row() {
        Text(String(this.c.idle))
          .fontSize(FONT_XS)
          .fontColor(T_TEXT_PRIMARY)
          .width(40)
          .textAlign(TextAlign.End)
          .maxLines(1)
        Text(this.c.addr)
          .fontSize(FONT_XS)
          .fontColor(T_TEXT_PRIMARY)
          .layoutWeight(1)
          .margin({ left: SP_S })
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(this.c.cmd)
          .fontSize(FONT_XS)
          .fontColor(T_TEXT_MUTED)
          .width(84)
          .textAlign(TextAlign.End)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .width('100%')
      .height('100%')
      .padding({ left: SP_S, right: SP_S })
    }
    .width('100%')
    .height(18)
    .onClick((): void => {
      this.onTap(this.c);
    })
  }
}

// 网络块（远端）：双折线卡片 —— 下载 / 上传分列，RX / TX 两条曲线共用刻度。
//
// 与旧版柱状图不只是外观差别：柱图只有一条序列（只有下载），上传方向根本看不出来，
// 「下载 10M、上传 10K」会被画成一条锯齿，读者无从判断是哪个方向。这里两条曲线
// 同一刻度叠画，量级对比一眼可见，右侧再给峰值与时间窗，解释窗口有多长。
//
// 曲线用 Polyline 而不是 Canvas：Canvas 是命令式绘制，数据变了不会自己重画，
// 还得挂定时器或 @Watch 去触发；Polyline 的点集直接由 @ObjectLink 的数据算出来，
// 每次重建就是最新状态，不额外持有绘制上下文。
@Component
struct NetGraph {
  @ObjectLink tab: TermTab;
  local: boolean = false;
  // 折线所在的像素宽度，由 onAreaChange 量出来：侧栏可折叠/可调宽，写死会错位
  @State chartW: number = 160;

  private chartH: number = 40;
  // 采样节奏：远端监控每 2s 一轮（见 Index 的 monitorTimer，查询间隔 2000ms）
  private sampleSec: number = 2;
  private sampleMax: number = 60;

  upText(): string {
    return this.local ? this.tab.localUp : this.tab.netUp;
  }

  downText(): string {
    return this.local ? this.tab.localDown : this.tab.netDown;
  }

  ifaceText(): string {
    return this.local ? '' : this.tab.netIface;
  }

  private downSeries(): number[] {
    return this.local ? this.tab.localHistory : this.tab.netHistory;
  }

  private upSeries(): number[] {
    return this.local ? this.tab.localHistoryUp : this.tab.netHistoryUp;
  }

  private peakRaw(): number {
    let m = 0;
    const down = this.downSeries();
    for (let i = 0; i < down.length; i++) {
      if (down[i] > m) {
        m = down[i];
      }
    }
    const up = this.upSeries();
    for (let i = 0; i < up.length; i++) {
      if (up[i] > m) {
        m = up[i];
      }
    }
    return m;
  }

  /** 归一化刻度：空载时也按 1 KB/s 撑开，否则几个字节的噪声会被放大成满屏锯齿 */
  private scaleMax(): number {
    const p = this.peakRaw();
    return p < 1024 ? 1024 : p;
  }

  private pointsOf(up: boolean): number[][] {
    const hist = up ? this.upSeries() : this.downSeries();
    const w = this.chartW > 0 ? this.chartW : 160;
    const h = this.chartH;
    const count = Math.min(this.sampleMax, hist.length);
    const pts: number[][] = [];
    if (count < 2) {
      // 一个点连不成线：给一条贴底的直线，免得 Polyline 拿到空数组
      return [[0, h - 1], [w, h - 1]];
    }
    const max = this.scaleMax();
    const stepX = w / (count - 1);
    const inner = h - 4;
    for (let i = 0; i < count; i++) {
      const v = hist[hist.length - count + i];
      pts.push([i * stepX, h - 2 - Math.min(1, v / max) * inner]);
    }
    return pts;
  }

  private peakText(): string {
    return FormatUtil.fmtRate(this.peakRaw());
  }

  private windowText(): string {
    const n = Math.min(this.sampleMax, this.downSeries().length);
    return (n * this.sampleSec / 60).toFixed(1) + ' 分钟';
  }

  private barH(v: number): number {
    const hist = this.downSeries();
    let max = 1024;
    for (const h of hist) {
      if (h > max) {
        max = h;
      }
    }
    return Math.max(2, Math.min(46, v / max * 46));
  }

  /** 本机块保持原样：它只有本机收发的粗略采样，没有「全部网卡」这种聚合语义 */
  @Builder
  localBars() {
    Column() {
      Row() {
        Text('↑')
          .fontSize(FONT_XS)
          .fontColor(T_SUCCESS)
        Text(this.upText())
          .fontSize(FONT_XS)
          .fontColor(T_TEXT_SECONDARY)
          .margin({ left: 2 })
        Text('↓')
          .fontSize(FONT_XS)
          .fontColor(T_ACCENT)
          .margin({ left: SP_S })
        Text(this.downText())
          .fontSize(FONT_XS)
          .fontColor(T_TEXT_SECONDARY)
          .margin({ left: 2 })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
      Row() {
        ForEach(this.downSeries(), (v: number, i: number) => {
          Column()
            .width(3)
            .height(this.barH(v))
            .backgroundColor(T_ACCENT)
            .margin({ right: 1 })
            .alignSelf(ItemAlign.End)
        }, (v: number, i: number): string => 'sp' + i + '_' + v.toFixed(0))
      }
      .width('100%')
      .height(44)
      .alignItems(VerticalAlign.Bottom)
    }
    .width('100%')
  }

  @Builder
  netCard() {
    Column({ space: 2 }) {
      // 第一行与 StatRow / TrendRow 同构：左侧固定宽标签，右侧读数。
      // 不再用「两个深色圆角块」—— 监控栏里没有一个区块是卡片式容器，
      // 单独铺两块底色会让这一节看起来像从别的应用截过来的。
      Row() {
        Text('网络')
          .fontSize(FONT_XS)
          .fontColor(T_TEXT_SECONDARY)
          .width(52)
          .maxLines(1)
        Text('↓ ' + this.downText())
          .fontSize(FONT_XS)
          .fontColor(T_ACCENT)
          .maxLines(1)
        Blank()
        Text('↑ ' + this.upText())
          .fontSize(FONT_XS)
          .fontColor(T_SUCCESS)
          .maxLines(1)
      }
      .width('100%')
      .height(20)
      .alignItems(VerticalAlign.Center)

      // 曲线直接落在面板底色上，不铺背景、不描边、不切圆角：
      // 与上面的 CPU / 内存趋势条保持同一种「贴在面板上」的观感
      Stack() {
        Polyline()
          .points(this.pointsOf(false))
          .fillOpacity(0)
          .stroke(T_ACCENT)
          .strokeWidth(1.2)
          .width(this.chartW)
          .height(this.chartH)
        Polyline()
          .points(this.pointsOf(true))
          .fillOpacity(0)
          .stroke(T_SUCCESS)
          .strokeWidth(1.2)
          .width(this.chartW)
          .height(this.chartH)
      }
      .width('100%')
      .height(this.chartH)
      .clip(true)
      .onAreaChange((_o: Area, n: Area): void => {
        this.chartW = n.width as number;
      })

      // 口径与峰值：与其余辅助文字同档（FONT_XS + muted），不抢读数
      Row() {
        Text('全部网卡 · 近 ' + this.windowText())
          .fontSize(FONT_XS)
          .fontColor(T_TEXT_MUTED)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)
        Text('峰值 ' + this.peakText())
          .fontSize(FONT_XS)
          .fontColor(T_TEXT_MUTED)
          .maxLines(1)
      }
      .width('100%')
      .height(16)
      .alignItems(VerticalAlign.Center)
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  build() {
    Column() {
      if (this.local) {
        this.localBars()
      } else {
        this.netCard()
      }
    }
    .width('100%')
  }
}

// 资源环形图：CPU / 内存 / 磁盘的当前占用。
//
// 取代原来的趋势柱条：那一行只有 10 个采样点、可用宽度不到 200vp，
// 30% 与 35% 的柱高只差一两个像素，几乎读不出变化，却固定占掉两行。
// 环形图一眼给出「现在用掉多少」，与上面的进度条分工明确：
// 进度条看单项的相对量，环看整体占比。
//
// 磁盘环的口径是「整盘」：数据来自 tab.diskUsage，见 MonitorProtocolParser
// 的 applyDiskSummary —— 按设备去重后汇总所有 /dev 文件系统，不是分区平均。
//
// 三个环并排时每格只有 44~60vp，环径压到 44（两个环时是 58），
// 否则侧栏拖到最窄（180vp）时第三个环会溢出格子。
@Component
struct ResourceDonut {
  @ObjectLink tab: TermTab;
  label: string = '';
  mode: string = 'cpu';   // 'cpu' | 'mem' | 'disk'
  ringColor: string = T_ACCENT;

  percent(): number {
    let raw = this.tab.cpuUsage;
    if (this.mode === 'mem') {
      raw = this.tab.memUsage;
    } else if (this.mode === 'disk') {
      raw = this.tab.diskUsage;
    }
    if (!Number.isFinite(raw)) {
      return 0;
    }
    return Math.min(100, Math.max(0, raw));
  }

  build() {
    Column({ space: 2 }) {
      Stack() {
        Progress({ value: this.percent(), total: 100, type: ProgressType.Ring })
          .width(44)
          .height(44)
          .color(this.ringColor)
          // 轨道色压得很淡：它只是「满量程」的参照，不该与读数抢注意力
          .backgroundColor(withAlpha(T_TEXT_MUTED, 30))
          .style({ strokeWidth: 5 })
        Text(Math.round(this.percent()) + '%')
          .fontSize(FONT_XS)
          .fontColor(this.ringColor)
          .fontWeight(FontWeight.Medium)
      }
      Text(this.label)
        .fontSize(FONT_XS)
        .fontColor(T_TEXT_MUTED)
    }
    .layoutWeight(1)
    .alignItems(HorizontalAlign.Center)
  }
}

@Component
export struct MonitorPanel {
  @ObjectLink tab: TermTab;
  @StorageProp('wallpaperTint') wallpaperTint: string = T_BG_ROOT;
  // 加速卡 / 容器两个区块的显示开关（设置项 + 首轮能力嗅探的结果，由父组件算好传入）。
  // 关掉时不只是不画，父组件连探测都不发 —— 没显卡的机器不再每 10s 空跑一轮 GPU 脚本。
  @Prop showAccel: boolean = true;
  @Prop showDocker: boolean = true;
  // Redis 指标卡：只有「Redis 会话」才为 true（开关在会话上，不在全局设置里 ——
  // 别的会话根本没有 Redis 可看，用全局开关反而是噪音）。
  // 关掉时父组件连采集都不发（见 Index 的轮询门）。
  @Prop showRedis: boolean = false;
  onCollapse: () => void = () => {};
  onSysInfo: () => void = () => {};
  onAbout: () => void = () => {};
  onDocker: () => void = () => {};
  // 点击进程行：交给父组件打开「进程操作」浮层（见 ProcActionDialog）。
  // 进程行自身不挂任何浮层 —— 行会随 3s 一轮的监控数据重绘，挂在上面的菜单必被顶掉。
  onProcTap: (p: ProcRow) => void = (): void => {};

  // 安全读取系统信息 KV（未采集返回空串，避免 Text 显示 undefined）
  private sysKvOf(key: string): string {
    const v: string | undefined = this.tab.sysKv[key] as string | undefined;
    return (v === undefined || v === '') ? '' : v;
  }

  // ── 加速卡 / 容器数据视图（未采集时返回空，避免空态占位）──────────────
  private gpus(): GpuRow[] {
    return this.tab.gpu === null ? [] : this.tab.gpu.gpus;
  }

  private npus(): NpuRow[] {
    return this.tab.npu === null ? [] : this.tab.npu.npus;
  }

  private dockerReady(): boolean {
    return this.tab.docker !== null && this.tab.docker.available;
  }

  // 加速卡区块可见性：由父组件传入的开关（用户设置 + 能力嗅探结果）决定，
  // 不再是「采到什么就画什么」——关掉的项连采集都不发，也就没有数据可画。
  private accelVisible(): boolean {
    const cards = this.showAccel && (this.gpus().length > 0 || this.npus().length > 0);
    // 容器行是「进容器管理」的快捷入口：只要容器监控开着就常驻，
    // 远端没装 docker 时也留一个通往引导页的入口，而不是整行消失。
    return cards || this.showDocker;
  }

  // ── Redis 指标卡 ──────────────────────────────────────────────────────────
  // 空对象兜底：build 里对可空属性做不了类型收窄（中间隔着方法调用），
  // 统一走 ri() 取数，避免到处写非空断言（ArkTS 禁用 `!`）。
  private emptyRedis: RedisInfo = {
    version: '—', mode: '', uptimeSec: 0, uptimeText: '—', clients: -1, keys: -1,
    memory: '', memoryPeak: '', maxmemory: '', role: '', rdbOk: false, aofEnabled: false,
    hitRate: -1, clusterState: '', clusterNodes: -1, clusterSize: -1,
    usedMemBytes: -1, maxMemBytes: -1, sysMemBytes: -1, hits: -1, misses: -1,
    cpuSec: -1, opsPerSec: -1
  };

  private ri(): RedisInfo {
    const r = this.tab.redisInfo;
    return r === null ? this.emptyRedis : r;
  }

  // 单机 / 集群：优先取实例自报的 redis_mode —— 与新建会话时的选择不符时以实例为准
  // （例如会话按「单机」建，实际连到的是集群里某个节点）
  private redisModeText(): string {
    const m = this.ri().mode;
    if (m === 'cluster') {
      return '集群';
    }
    if (m === 'standalone') {
      return '单机';
    }
    return '—';
  }

  // 集群健康徽标：集群实例才会采到 CLUSTER INFO，非集群恒为空串
  private redisClusterText(): string {
    const st = this.ri().clusterState;
    if (st === '') {
      return '';
    }
    return st === 'ok' ? '集群正常' : ('集群异常 ' + st);
  }

  private redisClusterOk(): boolean {
    return this.ri().clusterState === 'ok';
  }

  // 集群下一个节点只掌握自己那部分键，标签里点明「本节点」，别让人当成全量
  private redisKeysLabel(): string {
    return this.ri().mode === 'cluster' ? '键数(本节点)' : '键数量';
  }

  private redisMemText(): string {
    const r = this.ri();
    const used = r.memory.length > 0 ? r.memory : '—';
    if (r.maxmemory.length > 0 && r.maxmemory !== '0B') {
      return used + ' / 上限 ' + r.maxmemory;
    }
    return used;
  }

  private redisRoleText(): string {
    const role = this.ri().role;
    if (role === 'master') {
      return '主节点';
    }
    if (role === 'slave' || role === 'replica') {
      return '从节点';
    }
    return '—';
  }

  private redisPersistText(): string {
    const r = this.ri();
    return 'RDB ' + (r.rdbOk ? '正常' : '异常') + (r.aofEnabled ? ' · AOF 开' : ' · AOF 关');
  }

  private redisHitText(): string {
    const r = this.ri();
    return r.hitRate < 0 ? '—' : (r.hitRate * 100).toFixed(1) + '%';
  }

  private redisCountText(v: number): string {
    return v < 0 ? '—' : String(v);
  }

  // ── 「服务器资源」三行在 Redis 会话下的取值 ────────────────────────────────
  // CPU：占用率来自两次 INFO 的增量（见 Index.updateRedisCpu）；-1 = 还没有基准
  private redisCpuInner(): string {
    return this.tab.redisCpuPct < 0 ? '—' : (Math.round(this.tab.redisCpuPct) + '%');
  }

  // 内存使用率：有 maxmemory 就按它算（运维真正关心的是「会不会写满」）；
  // 没设上限时退化为「占系统内存比例」—— 仍是有意义的百分比，而不是干脆算不出来
  private redisMemPct(): number {
    const r = this.ri();
    if (r.usedMemBytes < 0) {
      return -1;
    }
    const base = r.maxMemBytes > 0 ? r.maxMemBytes : r.sysMemBytes;
    if (base <= 0) {
      return -1;
    }
    return Math.min(100, r.usedMemBytes / base * 100);
  }

  private redisMemDetail(): string {
    const r = this.ri();
    const used = r.memory.length > 0 ? r.memory : '—';
    if (r.maxMemBytes > 0) {
      return used + '/' + (r.maxmemory.length > 0 ? r.maxmemory : '—');
    }
    return used + '/系统' + fmtBytes(r.sysMemBytes);
  }

  private redisPctInner(p: number): string {
    return p < 0 ? '—' : (Math.round(p) + '%');
  }

  // 缓存命中：条上画**命中率**（这样进度条才有意义），右侧明细是**命中次数**（你要的那个数）
  private redisHitPct(): number {
    const rate = this.ri().hitRate;
    return rate < 0 ? -1 : rate * 100;
  }

  private redisHitInner(): string {
    const rate = this.ri().hitRate;
    return rate < 0 ? '—' : ((rate * 100).toFixed(1) + '%');
  }

  private redisHitDetail(): string {
    return fmtCount(this.ri().hits);
  }

  // Redis 没有 load average，用 instantaneous_ops_per_sec 当「负载」的等价物
  private redisOpsText(): string {
    const ops = this.ri().opsPerSec;
    return ops < 0 ? '—' : (fmtCount(ops) + ' 命令/秒');
  }

  // ── Redis 会话的「客户端」区（替代「进程」区）──────────────────────────────
  // 同构关系：ps 是「谁在占资源、能 kill 掉」，CLIENT LIST 是「谁连着、在干什么、
  // 占了多少输出缓冲」。客户端行上的色块 = omem，见 RedisClientLine 的说明。
  private redisMaxOmem(): number {
    let max = 0;
    for (const c of this.tab.redisClients) {
      if (c.omem > max) {
        max = c.omem;
      }
    }
    return max;
  }

  @Builder
  RedisClientsSection() {
    // 分隔线由第三段统一画（见 build 里的段分隔），这里只管内容
    // 标题行：与「进程」同一形态（标题 + 右侧说明）
    Row() {
      Text('客户端')
        .fontSize(FONT_XS)
        .fontColor(T_TEXT_SECONDARY)
        .layoutWeight(1)
      Text(this.tab.redisClientsErr !== '' ? '不可用' : (this.tab.redisClients.length + ' 个连接'))
        .fontSize(FONT_XS)
        .fontColor(this.tab.redisClientsErr !== '' ? T_DANGER : T_TEXT_MUTED)
        .margin({ right: SP_S })
        .maxLines(1)
    }
    .width('100%')
    .padding({ left: SP_S, right: SP_S })

    // 表头：空闲 | 地址 | 命令（列宽与 RedisClientLine 一一对应）
    Row() {
      Text('空闲')
        .fontSize(FONT_XS)
        .fontColor(T_TEXT_MUTED)
        .width(40)
        .textAlign(TextAlign.End)
      Text('地址')
        .fontSize(FONT_XS)
        .fontColor(T_TEXT_MUTED)
        .layoutWeight(1)
        .margin({ left: SP_S })
      Text('命令')
        .fontSize(FONT_XS)
        .fontColor(T_TEXT_MUTED)
        .width(84)
        .textAlign(TextAlign.End)
    }
    .width('100%')
    .padding({ left: SP_S, right: SP_S, top: 2 })

    if (this.tab.redisClientsErr !== '') {
      // 托管实例常禁用 CLIENT LIST（NOPERM）：显示服务端原话，而不是一片空白
      Text(this.tab.redisClientsErr)
        .fontSize(FONT_XS)
        .fontColor(T_TEXT_MUTED)
        .width('100%')
        .padding({ left: SP_S, top: 3, bottom: 3 })
    } else if (this.tab.redisClients.length === 0) {
      Text(this.tab.connected ? '采集中...' : '未连接')
        .fontSize(FONT_XS)
        .fontColor(T_TEXT_MUTED)
        .width('100%')
        .padding({ left: SP_S, top: 3, bottom: 3 })
    } else {
      // 列表不再自带 Scroll：第三段整体滚动，内层滚动会吃掉手势
      Column() {
        // 键只取 id：omem / idle 每轮都在变，编进键会让整列每 5 秒重建一次；
        // 数值刷新靠 RedisClientRow 上的 @ObjectLink（见该类的注释）—— 与进程区同一套做法
        ForEach(this.tab.redisClients, (c: RedisClientRow) => {
          RedisClientLine({
            c: c,
            maxOmem: this.redisMaxOmem(),
            onTap: (row: RedisClientRow): void => {
              // 只广播选中 id：详情弹窗挂在页面层（侧栏放不下），页面按 id 去当前列表里取，
              // 于是弹窗拿到的是**实时**对象，而不是点击那一刻的快照
              AppStorage.setOrCreate('redisClientSel', row.id);
            }
          })
        }, (c: RedisClientRow): string => c.id)
      }
      .width('100%')
    }
  }

  @Builder
  RedisRow(label: string, value: string) {
    Row() {
      Text(label)
        .fontSize(FONT_XS)
        .fontColor(T_TEXT_MUTED)
        .width(58)
      Text(value)
        .fontSize(FONT_XS)
        .fontColor(T_TEXT_PRIMARY)
        .layoutWeight(1)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    .width('100%')
    .height(18)
    .alignItems(VerticalAlign.Center)
    .padding({ left: SP_S, right: SP_S })
  }

  @Builder
  RedisCard() {
    Column({ space: 2 }) {
      Row() {
        Text('Redis')
          .fontSize(FONT_XS)
          .fontColor(T_TEXT_SECONDARY)
        Text(this.redisModeText())
          .fontSize(FONT_XS)
          .fontColor(T_ACCENT)
          .margin({ left: SP_S })
        if (this.redisClusterText() !== '') {
          Text(this.redisClusterText())
            .fontSize(FONT_XS)
            .fontColor(this.redisClusterOk() ? T_SUCCESS : T_DANGER)
            .margin({ left: SP_S })
        }
        Text('')
          .layoutWeight(1)
        Text(this.tab.redisErr === '' ? '5s' : '失败')
          .fontSize(FONT_XS)
          .fontColor(this.tab.redisErr === '' ? T_TEXT_MUTED : T_DANGER)
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
      .padding({ left: SP_S, right: SP_S })

      if (this.tab.redisInfo === null) {
        // 采集中 / 失败：失败原因给到具体那一条（未装 redis-cli、要认证、连不上），
        // 而不是画一列「—」让人以为是采集慢
        Text(this.tab.redisErr === '' ? (this.tab.connected ? '采集中...' : '未连接') : this.tab.redisErr)
          .fontSize(FONT_XS)
          .fontColor(this.tab.redisErr === '' ? T_TEXT_MUTED : T_DANGER)
          .width('100%')
          .padding({ left: SP_S, top: 2, bottom: 2 })
      } else {
        this.RedisRow('版本', this.ri().version)
        this.RedisRow('运行时长', this.ri().uptimeText)
        this.RedisRow('客户端', this.redisCountText(this.ri().clients))
        this.RedisRow(this.redisKeysLabel(), this.redisCountText(this.ri().keys))
        this.RedisRow('内存', this.redisMemText())
        this.RedisRow('角色', this.redisRoleText())
        this.RedisRow('持久化', this.redisPersistText())
        this.RedisRow('命中率', this.redisHitText())
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  // 铺开的加速卡：开关关掉时返回空数组，配合 ForEach / 计数行一起收起
  private visibleGpus(): GpuRow[] {
    return this.showAccel ? this.gpus().slice(0, ACCEL_CARD_LIMIT) : [];
  }

  private visibleNpus(): NpuRow[] {
    return this.showAccel ? this.npus().slice(0, ACCEL_CARD_LIMIT) : [];
  }

  // ARM 平台且远端没装 inxi：核显型号/显存只能靠设备树凑，提示装上 inxi 补齐。
  // 其余情况（x86、已装 inxi、没识别到核显）不需要这行提示。
  private gpuInxiHint(): string {
    const gpu = this.tab.gpu;
    if (!this.showAccel || gpu === null || gpu.inxi_available || this.gpus().length === 0) {
      return '';
    }
    return isArmArch(gpu.arch) ? 'ARM 平台：安装 inxi 可补齐核显数据' : '';
  }

  // 容器计数：运行中状态以 "Up" 开头，与 docker ps 的 STATUS 列一致
  private dockerRunning(): number {
    const d = this.tab.docker;
    if (d === null) {
      return 0;
    }
    let n = 0;
    for (const c of d.containers) {
      if (c.state === 'running' || c.status.indexOf('Up') === 0) {
        n++;
      }
    }
    return n;
  }

  private dockerTail(): string {
    const d = this.tab.docker;
    if (d === null) {
      return '0/0';
    }
    return this.dockerRunning() + '/' + d.containers.length;
  }

  private dockerVersion(): string {
    return this.tab.docker === null ? '' : this.tab.docker.version;
  }

  build() {
    Column() {
      // ── 状态头（圆点 + 标题 + 折叠钮；host 行点击复制）──────────────────
      Row() {
        // 连接状态圆点：绿=已连接 黄=连接中 灰=未连接
        Circle({ width: 8, height: 8 })
          .fill(this.tab.connected ? T_SUCCESS : (this.tab.status.indexOf('连接中') >= 0 ? T_WARNING : T_TEXT_MUTED))
        Text('运行状态')
          .fontSize(FONT_S)
          .fontWeight(FontWeight.Medium)
          .fontColor(T_TEXT_PRIMARY)
          .margin({ left: SP_S })
        // 系统信息入口（紧跟标题，与右侧折叠钮拉开距离防误触）：仅已连接可用
        SymbolGlyph($r('sys.symbol.info_circle'))
          .fontSize(16)
          .fontColor([this.tab.connected ? T_ACCENT : T_TEXT_MUTED])
          .width(22)
          .height(22)
          .borderRadius(RAD_XS)
          .margin({ left: SP_XS })
          .opacity(this.tab.connected ? 1 : 0.4)
          .onClick((): void => {
            if (this.tab.connected) {
              this.onSysInfo();
            }
          })
        Blank()
        // 折叠运行状态（向右隐藏，隐藏后恢复入口在标签栏齿轮右侧）
        SymbolGlyph($r('sys.symbol.arrow_right_to_line'))
          .fontSize(16)
          .fontColor([T_TEXT_SECONDARY])
          .width(20)
          .height(20)
          .onClick((): void => {
            this.onCollapse();
          })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      // host 行：IP 右侧常驻硬件架构，下一行操作系统（sysinfoQuery 采集后显示）
      Row() {
        Text(this.tab.session ? this.tab.session.displayHost() : '未连接')
          .fontSize(FONT_XS)
          .fontColor(T_TEXT_SECONDARY)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)
          .onClick((): void => {
            if (this.tab.session) {
              const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, this.tab.session.host);
              pasteboard.getSystemPasteboard().setData(data);
              this.getUIContext().getPromptAction().showToast({ message: '已复制' });
            }
          })
        if (this.sysKvOf('ARCH') !== '') {
          Text(this.sysKvOf('ARCH'))
            .fontSize(FONT_XS)
            .fontColor(T_TEXT_MUTED)
            .maxLines(1)
            .margin({ left: SP_S })
        }
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
      .margin({ top: SP_XS })

      if (this.sysKvOf('OS') !== '') {
        Text(this.sysKvOf('OS'))
          .fontSize(FONT_XS)
          .fontColor(T_TEXT_MUTED)
          .width('100%')
          .margin({ top: 2 })
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }

      Divider().color(T_BORDER_SUBTLE).margin({ top: SP_S, bottom: SP_S })

      // ══ 第一段：资源 / 网络 / 磁盘 ══════════════════════════════════════
      // 面板自上而下分三段，每段一个独立 Scroll：高度用 layoutWeight 分配，
      // 某一段内容变长（磁盘挂载多、进程行变多）只在本段内滚动，不会把
      // 其他段挤出可视区，也不会互相带偏滚动位置。
      Scroll() {
      Column() {

      // ── 服务器资源 ──────────────────────────────────────────────────────
      // Redis 会话显示 Redis 自己的指标（CPU 占用 / 内存使用率 / 缓存命中次数），
      // 其余会话走原来的系统采集 —— **StatRow 那一支一行都没动**，两条路各用各的数据源
      Text(this.showRedis ? 'Redis 资源' : '服务器资源')
        .fontSize(FONT_XS)
        .fontColor(T_TEXT_SECONDARY)
        .width('100%')
        .maxLines(1)
      Column() {
        if (this.showRedis) {
          RedisStatRow({ label: 'CPU', barColor: T_ACCENT,
            percent: this.tab.redisCpuPct, innerText: this.redisCpuInner(), detail: '' })
          RedisStatRow({ label: '内存', barColor: T_SUCCESS,
            percent: this.redisMemPct(), innerText: this.redisPctInner(this.redisMemPct()),
            detail: this.redisMemDetail() })
          RedisStatRow({ label: '缓存命中', barColor: T_WARNING,
            percent: this.redisHitPct(), innerText: this.redisHitInner(),
            detail: this.redisHitDetail() })
        } else {
          StatRow({ tab: this.tab, label: 'CPU', barColor: T_ACCENT, mode: 'cpu' })
          StatRow({ tab: this.tab, label: '内存', barColor: T_SUCCESS, mode: 'mem' })
          StatRow({ tab: this.tab, label: '缓存', barColor: T_WARNING, mode: 'cache' })
        }
      }
      .width('100%')
      .margin({ top: SP_S })

      // 系统负载（1/5/15 分钟平均，新监控数据源提供）。
      // Redis 没有 load average，改显示每秒命令数（吞吐）—— 同一行的等价信息，
      // 否则这一行在 Redis 会话下会永远空着
      Row() {
        Text(this.showRedis ? '吞吐' : '负载')
          .fontSize(FONT_XS)
          .fontColor(T_TEXT_SECONDARY)
          .width(52)
          .maxLines(1)
        Text(this.showRedis ? this.redisOpsText() : this.tab.loadText)
          .fontSize(FONT_XS)
          .fontColor(T_TEXT_MUTED)
          .layoutWeight(1)
          .maxLines(1)
      }
      .width('100%')
      .height(20)
      .alignItems(VerticalAlign.Center)

      // ── 下面这段（趋势 / 网络 / 磁盘）呈现的都是**远端系统采集**的数据，
      //    Redis 直连会话没有这些采集（没有 native session），不藏起来一屏会全是
      //    「采集中...」的空块，看起来像坏了。块的闭合在下方的磁盘区之后。
      if (!this.showRedis) {
      // 资源环形图：CPU / 内存 / 硬盘当前占用并排（取代原来的两行趋势柱条）。
      // 硬盘环按整盘算（所有 /dev 文件系统按设备去重后汇总）；配色刻意与内存的绿色错开，
      // 用琥珀色，三环一眼能分清是哪一项。
      Row({ space: SP_M }) {
        ResourceDonut({ tab: this.tab, label: 'CPU', mode: 'cpu', ringColor: T_ACCENT })
        ResourceDonut({ tab: this.tab, label: '内存', mode: 'mem', ringColor: T_SUCCESS })
        ResourceDonut({ tab: this.tab, label: '硬盘', mode: 'disk', ringColor: T_WARNING })
      }
      .width('100%')
      .margin({ top: SP_S })

      Divider().color(T_BORDER_SUBTLE).margin({ top: SP_S, bottom: SP_S })

      // ── 网络（远端 + 本机）─────────────────────────────────────────────
      NetGraph({ tab: this.tab, local: false })
      Text('本机')
        .fontSize(FONT_XS)
        .fontColor(T_TEXT_MUTED)
        .width('100%')
        .margin({ top: SP_S })
      NetGraph({ tab: this.tab, local: true })

      Divider().color(T_BORDER_SUBTLE).margin({ top: SP_S, bottom: SP_S })

      // ── 磁盘（路径 | 可用/大小，行底为用量色块）─────────────────────────
      Row() {
        Text('路径')
          .fontSize(FONT_XS)
          .fontColor(T_TEXT_MUTED)
          .layoutWeight(1)
        Text('可用/大小')
          .fontSize(FONT_XS)
          .fontColor(T_TEXT_MUTED)
      }
      .width('100%')
      .padding({ left: SP_S, right: SP_S })

      if (this.tab.diskList.length === 0) {
        Text(this.tab.connected ? '采集中...' : '未连接')
          .fontSize(FONT_XS)
          .fontColor(T_TEXT_MUTED)
          .width('100%')
          .padding({ left: SP_S, top: 3, bottom: 3 })
      }
      // 磁盘列表不再自带 Scroll / 高度上限：它属于第一段，滚动由上段统一负责，
      // 嵌套两套滚动会让手势在内层被吃掉
      Column() {
        ForEach(this.tab.diskList, (d: DiskInfo) => {
          // 行底为用量色块（>90% 红 / >75% 黄 / 其余蓝），文字浮于色块上
          Stack({ alignContent: Alignment.Start }) {
            Row()
              .width(Math.min(100, Math.max(0, (d.percent as number) * 100)) + '%')
              .height('100%')
              .backgroundColor((d.percent as number) > 0.9
                ? '#5acc3333'
                : (d.percent as number) > 0.75 ? '#5affff00' : '#334d9eff')
            Row() {
              Text(d.path)
                .fontSize(FONT_XS)
                .fontColor(T_TEXT_PRIMARY)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .layoutWeight(1)
              Text(d.avail + '/' + d.size)
                .fontSize(FONT_XS)
                .fontColor(T_TEXT_SECONDARY)
                .margin({ left: SP_S })
            }
            .width('100%')
            .padding({ left: SP_S, right: SP_S })
          }
          .width('100%')
          .height(20)
          .borderRadius(2)
          .clip(true)
        }, (d: DiskInfo): string => d.path)
      }
      .width('100%')
      }   // ← 关闭上面的 if (!this.showRedis)

      // ── Redis 直连（proto === 'redis'）：5s 一轮 RESP INFO，数据走 model/RedisClient ──
      if (this.showRedis) {
        Divider().color(T_BORDER_SUBTLE).margin({ top: SP_S, bottom: SP_S })
        this.RedisCard()
      }

      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
      }
      .layoutWeight(6)
      .width('100%')
      .align(Alignment.Top)
      .scrollBar(BarState.Off)

      // ══ 第二段：加速卡 / 容器 ════════════════════════════════════════════
      // 没 GPU/NPU 也没开容器监控时整段不渲染：普通服务器上不白占版面，
      // 省下的高度由另外两段按权重分摊。
      if (this.accelVisible()) {
        Divider().color(T_BORDER_SUBTLE).margin({ top: SP_S, bottom: SP_S })

        Scroll() {
          Column() {
            ForEach(this.visibleGpus(), (g: GpuRow) => {
              // 核显标成「核显」并与 NPU/独显区分；内存栏显示为共享内存
              this.AccelCard(g.integrated ? '核显' + g.index : 'GPU' + g.index, g.name,
                g.utilization_gpu_percent, g.memory_used_mb, g.memory_total_mb, g.temperature_c,
                g.integrated)
            }, (g: GpuRow): string => 'g' + g.uuid + '_' + g.utilization_gpu_percent + '_'
              + g.memory_used_mb + '_' + g.temperature_c)
            if (this.showAccel && this.gpus().length > ACCEL_CARD_LIMIT) {
              this.AccelMore('GPU', this.gpus().length)
            }
            if (this.gpuInxiHint() !== '') {
              Text(this.gpuInxiHint())
                .fontSize(FONT_XS)
                .fontColor(T_TEXT_MUTED)
                .width('100%')
                .maxLines(2)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .padding({ left: SP_S, top: 2, bottom: 2 })
            }
            ForEach(this.visibleNpus(), (n: NpuRow) => {
              this.AccelCard('NPU' + n.index, n.name, n.utilization_aicore_percent,
                n.memory_used_mb, n.memory_total_mb, n.temperature_c, false)
            }, (n: NpuRow): string => 'n' + n.device_key + '_' + n.utilization_aicore_percent + '_'
              + n.memory_used_mb + '_' + n.temperature_c)
            if (this.showAccel && this.npus().length > ACCEL_CARD_LIMIT) {
              this.AccelMore('NPU', this.npus().length)
            }
            if (this.showDocker) {
              this.DockerLine()
            }
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
        }
        .layoutWeight(2)
        .width('100%')
        .align(Alignment.Top)
        .scrollBar(BarState.Off)
      }

      // ══ 第三段：进程 / 客户端（独立滚动）═════════════════════════════════
      // 按会话类型分流：Redis 直连没有远端进程可看（也就没有 ps 采集），用
      // CLIENT LIST 顶上 —— 每个连接就是一个活着的执行体，占位与「进程」完全
      // 对应（谁在、在干什么、占了多少输出缓冲）。
      Divider().color(T_BORDER_SUBTLE).margin({ top: SP_S, bottom: SP_S })
      Scroll() {
      Column() {
      if (this.showRedis) {
        this.RedisClientsSection()
      } else {

      // ── 进程（ps top-12 by CPU，活动标签 3s 轮询）──
      Row() {
        Text('进程')
          .fontSize(FONT_XS)
          .fontColor(T_TEXT_SECONDARY)
          .layoutWeight(1)
        // 可操作性提示：进程行支持点开菜单（终止 / 优先级 / 端口）
        Text('点击行操作')
          .fontSize(FONT_XS)
          .fontColor(T_TEXT_MUTED)
          .margin({ right: SP_S })
        if (this.tab.procUser !== '') {
          Text(this.tab.procUser)
            .fontSize(FONT_XS)
            .fontColor(T_TEXT_MUTED)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
      }
      .width('100%')
      .padding({ left: SP_S, right: SP_S })

      Row() {
        Text('CPU%')
          .fontSize(FONT_XS)
          .fontColor(T_TEXT_MUTED)
          .width(40)
          .textAlign(TextAlign.End)
        Text('MEM%')
          .fontSize(FONT_XS)
          .fontColor(T_TEXT_MUTED)
          .width(40)
          .textAlign(TextAlign.End)
        Text('命令')
          .fontSize(FONT_XS)
          .fontColor(T_TEXT_MUTED)
          .layoutWeight(1)
          .margin({ left: SP_S })
      }
      .width('100%')
      .padding({ left: SP_S, right: SP_S, top: 2 })

      if (this.tab.procs.length === 0) {
        Text(this.tab.connected ? '采集中...' : '未连接')
          .fontSize(FONT_XS)
          .fontColor(T_TEXT_MUTED)
          .width('100%')
          .padding({ left: SP_S, top: 3, bottom: 3 })
      } else {
        // 进程列表本身不再滚动：整段共用一个 Scroll，避免内层吃掉手势
        Column() {
          // 键只取 pid：CPU/MEM 每轮都会变，一旦把数值编进键，ForEach 会判定为
          // 新行并重建组件，12 行每 3s 整体重建一次纯属浪费。
          // 点击行只上报事件，具体操作在 ProcActionDialog 浮层里做 —— 浮层不挂在
          // 进程行上，列表怎么刷新都不会把它顶掉。
          ForEach(this.tab.procs, (p: ProcRow) => {
            ProcLineView({
              p: p,
              tab: this.tab,
              onTap: (row: ProcRow): void => {
                this.onProcTap(row);
              }
            })
          }, (p: ProcRow): string => p.pid)
        }
        .width('100%')
      }
      }   // ← 关闭上面「进程 / 客户端」的 else 分支

      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
      }
      .layoutWeight(4)
      .width('100%')
      .align(Alignment.Top)
      .scrollBar(BarState.Off)

      // ── 进程操作结果条（kill / renice / 查端口回执）──────────────────────
      // 只在有结果时出现，占位高度从进程列表里让出，不挤压常驻区块
      if (this.tab.execOut.length > 0) {
        Column() {
          Row() {
            Text(this.tab.execTitle.length > 0 ? this.tab.execTitle : '执行结果')
              .fontSize(FONT_XS)
              .fontColor(this.tab.execOk ? T_SUCCESS : T_DANGER)
              .layoutWeight(1)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
            SymbolGlyph($r('sys.symbol.xmark'))
              .fontSize(12)
              .fontColor([T_TEXT_MUTED])
              .width(16)
              .height(16)
              .onClick((): void => {
                this.tab.execOut = '';
                this.tab.execTitle = '';
              })
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)

          Scroll() {
            Text(this.tab.execOut)
              .fontSize(FONT_XS)
              .fontColor(T_TEXT_SECONDARY)
              .width('100%')
          }
          .width('100%')
          .align(Alignment.Top)
          .constraintSize({ maxHeight: 108 })
          .scrollBar(BarState.Off)
        }
        .width('100%')
        .padding(SP_S)
        .margin({ bottom: SP_S })
        .borderRadius(RAD_XS)
        .backgroundColor('#22888888')
      }

      // 版本行 + 关于入口（exclamationmark_circle，颜色对齐上方系统信息图标的 accent）
      Row({ space: 5 }) {
        Text('QuickTerm v' + APP_VERSION)
          .fontSize(FONT_XS)
          .fontColor(T_TEXT_MUTED)
        SymbolGlyph($r('sys.symbol.exclamationmark_circle'))
          .fontSize(14)
          .fontColor([T_ACCENT])
          .width(18)
          .height(18)
          .onClick((): void => {
            this.onAbout();
          })
      }
      .width('100%')
      .justifyContent(FlexAlign.Center)
      .margin({ top: SP_S })
    }
    .width('100%')
    .height('100%')
    .padding(SP_M)
    .backgroundColor(this.wallpaperTint) // 半透明面板底：壁纸透出且文字可读
    .borderRadius(RAD_S)
    .border({ width: 1, color: T_BORDER_SUBTLE })
    .alignItems(HorizontalAlign.Start)
  }

  // 加速卡卡片：首行 类型 + 型号（型号独占剩余宽度、超长省略），
  // 次行 利用率条 + 百分比 + 显存 + 温度。指标不参与 @Builder 传值刷新，
  // 因此 ForEach 的 key 里带上利用率/显存/温度，数值变化即整卡重建。
  // sharedMem 为核显：内存栏改标「共享」，与独显的独立显存区分。
  @Builder
  AccelCard(tag: string, name: string, util: number | null, usedMb: number,
    totalMb: number, temp: number | null, sharedMem: boolean) {
    Column() {
      Row() {
        Text(tag)
          .fontSize(FONT_XS)
          .fontColor(T_ACCENT)
          .maxLines(1)
        Text(name)
          .fontSize(FONT_XS)
          .fontColor(T_TEXT_PRIMARY)
          .layoutWeight(1)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .margin({ left: SP_XS })
      }
      .width('100%')
      .height(16)
      .alignItems(VerticalAlign.Center)
      .padding({ left: SP_S, right: SP_S })

      Row() {
        // 利用率色块条：宽度即利用率，颜色按阈值告警（绿/黄/红）
        Stack({ alignContent: Alignment.Start }) {
          Row()
            .width(Math.min(100, Math.max(0, util === null ? 0 : util)) + '%')
            .height('100%')
            .backgroundColor(loadColor(util))
        }
        .width(70)
        .height(6)
        .borderRadius(2)
        .backgroundColor('#33888888')
        .clip(true)

        Text(fmtPercent(util))
          .fontSize(FONT_XS)
          .fontColor(T_TEXT_PRIMARY)
          .width(32)
          .textAlign(TextAlign.End)
          .margin({ left: SP_XS })
        Text(fmtAccelMem(usedMb, totalMb, sharedMem))
          .fontSize(FONT_XS)
          .fontColor(T_TEXT_SECONDARY)
          .layoutWeight(1)
          .textAlign(TextAlign.End)
          .maxLines(1)
        Text(fmtTemp(temp))
          .fontSize(FONT_XS)
          .fontColor(T_TEXT_MUTED)
          .width(28)
          .textAlign(TextAlign.End)
      }
      .width('100%')
      .height(18)
      .alignItems(VerticalAlign.Center)
      .padding({ left: SP_S, right: SP_S })
    }
    .width('100%')
    .border({ width: { bottom: 1 }, color: T_BORDER_SUBTLE })
  }

  // 同类加速卡超过展示上限时的折叠提示（详细清单用更高层级的界面查看）
  @Builder
  AccelMore(tag: string, total: number) {
    Text('另有 ' + (total - ACCEL_CARD_LIMIT) + ' 张 ' + tag + ' 未展开')
      .fontSize(FONT_XS)
      .fontColor(T_TEXT_MUTED)
      .width('100%')
      .height(16)
      .padding({ left: SP_S })
  }

  // 运行中容器的合计 CPU 占用。实时占用段只在「完整采集」时下发（见 docker_overview_script），
  // 轻量轮询下所有 stats 都是 null，这时返回空串、整项不渲染。
  private dockerCpuText(): string {
    const d = this.tab.docker;
    if (d === null) {
      return '';
    }
    let total = 0;
    let seen = false;
    for (const c of d.containers) {
      if (c.stats !== null) {
        total += c.stats.cpu_percent;
        seen = true;
      }
    }
    return seen ? 'CPU ' + percentText(total) : '';
  }

  // 容器摘要行：运行/总数 + docker 版本。容器管理已在左侧功能栏单列成一级入口
  // （见 DockerPanel），这里只留一条直达「完整容器管理」弹窗的快捷方式。
  @Builder
  DockerLine() {
    Row() {
      Text('Docker')
        .fontSize(FONT_XS)
        .fontColor(T_ACCENT)
      // 已采集到运行时显示「运行/总数 容器」，否则点名「未检测到」——
      // 用户手动打开容器监控却看不到数据时，至少知道是远端没有 docker 而不是面板坏了
      Text(this.dockerReady() ? this.dockerTail() + ' 容器' : '未检测到运行时')
        .fontSize(FONT_XS)
        .fontColor(this.dockerReady() ? T_TEXT_PRIMARY : T_TEXT_MUTED)
        .margin({ left: SP_XS })
      if (this.dockerCpuText() !== '') {
        Text(this.dockerCpuText())
          .fontSize(FONT_XS)
          .fontColor(T_ACCENT)
          .margin({ left: SP_S })
      }
      Text(this.dockerVersion())
        .fontSize(FONT_XS)
        .fontColor(T_TEXT_MUTED)
        .layoutWeight(1)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .textAlign(TextAlign.End)
      SymbolGlyph($r('sys.symbol.chevron_right'))
        .fontSize(12)
        .fontColor([T_TEXT_MUTED])
        .width(16)
        .height(16)
    }
    .width('100%')
    .height(20)
    .alignItems(VerticalAlign.Center)
    .padding({ left: SP_S, right: SP_S })
    .onClick((): void => {
      this.onDocker();
    })
  }

}

// 进程行：单行 CPU%/MEM%/命令（超长省略号），行底为 CPU 负载色块（统一蓝色）。
// 独立成 @Component + @ObjectLink 的原因：@Builder 的传参不是响应式的，数值刷新
// 只能靠 ForEach 换键重建整行，代价是 12 行每轮整体重建。
// 点击只上报给父组件（onTap），进程操作一律在 ProcActionDialog 浮层里做：浮层不挂在
// 本行上，进程列表怎么刷新都顶不掉它（原先挂在行上的 bindMenu 正是这么被抹掉的）。
@Component
struct ProcLineView {
  @ObjectLink p: ProcRow;
  @ObjectLink tab: TermTab;
  // 点击整行：由父组件打开「进程操作」浮层
  onTap: (p: ProcRow) => void = (): void => {};

  build() {
    Stack({ alignContent: Alignment.Start }) {
      Row()
        .width(Math.min(100, Math.max(0, this.p.cpuV)) + '%')
        .height('100%')
        .backgroundColor('#334d9eff')
      Row() {
        Text(this.p.cpu)
          .fontSize(FONT_XS)
          .fontColor(T_TEXT_SECONDARY)
          .width(40)
          .textAlign(TextAlign.End)
        Text(this.p.mem)
          .fontSize(FONT_XS)
          .fontColor(T_TEXT_SECONDARY)
          .width(40)
          .textAlign(TextAlign.End)
        Text(this.p.command)
          .fontSize(FONT_XS)
          .fontColor(T_TEXT_PRIMARY)
          .layoutWeight(1)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .margin({ left: SP_S })
      }
      .width('100%')
      .height('100%')
      .padding({ left: SP_S, right: SP_S })
      .alignItems(VerticalAlign.Center)
    }
    .width('100%')
    .height(22) // 固定行高：与磁盘行同款紧凑样式，避免百分比色块参照失效被撑高
    .borderRadius(2)
    .clip(true)
    .border({ width: { bottom: 1 }, color: T_BORDER_SUBTLE })
    // 整行点击 → 上报父组件弹「进程操作」浮层：浮层不挂在本行上，
    // 3s 一轮的数据刷新不会再把它顶掉（这正是原先行上 bindMenu 的老毛病）
    .onClick((): void => {
      this.onTap(this.p);
    })
  }
}
