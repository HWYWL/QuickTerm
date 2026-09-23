/**
 * 连接诊断面板（终端右键菜单 → 连接诊断）。
 *
 * 为什么需要它：连不上 / 老断线时，排查要看的三样东西此前散在三处 ——
 *   1. 连接参数（会话属性里，但要翻设置）；
 *   2. 「现在到底通不通、多快」（只能靠主观感觉：敲一下看回显快不快）；
 *   3. 诊断日志（Rust 侧写的 logs/ssh-diag.log，只落沙盒文件，过去只能 hdc 倒或在断线时
 *      转写进 hilog，用户在设备上根本看不到）。
 * 这里把三者收进一个面板，并让日志可读（tail），不必再连电脑。
 *
 * 后续又补了四类探针，目标是把「为什么连不上 / 为什么慢」在一个面板里答完。四项的**依据不同**，
 * 面板上也分别标注了视角，排查时不要混：
 *   1. **端口连通矩阵** —— 本机发起 TCP 握手（socket），测的是「这台设备能不能连上对端的口」，
 *      不依赖远端装任何工具；「本会话端口」那一行直接回答「你现在这条连接到底通不通」。
 *   2. **TLS 证书** —— 复用原生 rdpProbeCertificate 的 TLS 握手，给叶证书主体/签发者/有效期/
 *      是否受信任/主机名是否匹配。**只有叶证书**：完整链未暴露（原因写在 NetDiagParser 里）。
 *   3. **DNS 解析（远端视角）** —— 在远端跑 getent/nslookup/host：远端把这台主机解析成什么。
 *      与本机不一致通常就是内网 DNS / split-horizon，属于「明明能 ping 通却连不上」的经典成因。
 *   4. **逐跳路径（远端视角）** —— 在远端跑 mtr/traceroute：**远端自己**的出网路径。
 *      设备→对端那段本机没有 ICMP 权限、测不了，面板上明写着，避免误读成自己的链路。
 * 按钮的排列顺序就是建议的排查顺序：先端口（不通则后面都不必看）→ 证书 → DNS → 逐跳。
 *
 * 所有数据由父组件传普通属性（打开期间由各按钮驱动刷新），动作走回调。
 */
import { T_TEXT_PRIMARY, T_TEXT_MUTED, T_BORDER_SUBTLE, T_ACCENT, T_SUCCESS, T_DANGER,
  T_BG_ELEVATED, T_BTN_SECONDARY, FONT_XS, FONT_S, FONT_L, BTN_TYPE, SP_L, SP_M, SP_S, SP_XS,
  RAD_XS } from '../model/Theme';
import { DialogShell } from './DialogShell';

import { T_TEXT_PRIMARY as COL_FG, T_TEXT_MUTED as COL_FG_DIM,
  T_BORDER_SUBTLE as COL_BORDER, T_ACCENT as COL_ACCENT, T_SUCCESS as COL_GREEN,
  T_DANGER as COL_RED, T_BG_ELEVATED as COL_PANEL } from '../model/Theme';
import { PortProbeRow, DnsRow, MtrHop, TlsInfoView, emptyTlsInfo, portService,
  certDaysLeft, fmtCertDate } from '../model/remote/NetDiagParser';

@Component
export struct ConnDiagnosticsDialog {
  @Link dialogOpacity: number;
  // ── 连接信息（会话 + 当前状态）──
  @Prop sessionName: string = '';
  @Prop proto: string = '';
  @Prop host: string = '';
  @Prop port: string = '';
  @Prop user: string = '';
  @Prop connState: string = '';
  // ── 延迟实测：-1 = 未测 / 失败；rttHist 为最近几次（看抖动）──
  @Prop rttMs: number = -1;
  @Prop rttBusy: boolean = false;
  @Prop rttHist: number[] = [];
  // ── 诊断日志尾部（logs/ssh-diag.log 的最后若干行）──
  @Prop logTail: string = '';

  // ── 端口连通矩阵（**本机** TCP 握手）：这一项不依赖远端装任何工具，
  //     测的就是「应用这台设备能不能连上对端的那几个口」──
  @Prop portRows: PortProbeRow[] = [];
  @Prop portBusy: boolean = false;
  @Prop portSummary: string = '';
  // ── TLS 证书（复用原生 rdpProbeCertificate 的 TLS 握手；只有叶证书，见 NetDiagParser）──
  @Link tlsPort: string;
  @Prop tlsBusy: boolean = false;
  @Prop tlsInfo: TlsInfoView = emptyTlsInfo();
  // ── DNS 解析结果（**远端视角**：远端解析到的地址，与本机可能不同）──
  @Prop dnsRows: DnsRow[] = [];
  @Prop dnsBusy: boolean = false;
  @Prop dnsNote: string = '';
  // ── 逐跳路径（**远端视角**：在远端跑 mtr/traceroute；本机没有 ICMP 权限）──
  @Link hopsTarget: string;
  @Prop hops: MtrHop[] = [];
  @Prop hopsBusy: boolean = false;
  @Prop hopsNote: string = '';

  onProbe: () => void = (): void => {};
  onRefreshLog: () => void = (): void => {};
  onProbePorts: () => void = (): void => {};
  onProbeTls: () => void = (): void => {};
  onProbeDns: () => void = (): void => {};
  onProbeHops: () => void = (): void => {};
  onProbeAll: () => void = (): void => {};
  onCopy: () => void = (): void => {};
  onClose: () => void = (): void => {};

  /** 延迟配色：<80ms 绿、<200ms 常规、其余橙红 —— 与直觉一致，不必记阈值 */
  private rttColor(): string {
    if (this.rttMs < 0) {
      return COL_FG_DIM;
    }
    if (this.rttMs < 80) {
      return COL_GREEN;
    }
    return this.rttMs < 200 ? COL_FG : COL_RED;
  }

  private rttText(): string {
    if (this.rttBusy) {
      return '测量中…';
    }
    return this.rttMs < 0 ? '未测' : this.rttMs.toString() + ' ms';
  }

  /** 抖动：最近几次的最小/最大（少于 2 次不显示） */
  private jitterText(): string {
    if (this.rttHist.length < 2) {
      return '';
    }
    let lo = this.rttHist[0];
    let hi = this.rttHist[0];
    for (const v of this.rttHist) {
      lo = Math.min(lo, v);
      hi = Math.max(hi, v);
    }
    return '最近 ' + this.rttHist.length.toString() + ' 次：' + lo.toString() +
      '–' + hi.toString() + ' ms';
  }

  // ── TLS 证书展示 ─────────────────────────────────────────────────────────
  /** 到期配色：已过期红、30 天内橙、其余绿（30 天是运维换证书的常见提前量） */
  private tlsColor(): string {
    const left = certDaysLeft(this.tlsInfo.notAfterMs, Date.now());
    if (!this.tlsInfo.ok) {
      return COL_FG_DIM;
    }
    if (left < 0) {
      return COL_RED;
    }
    return left <= 30 ? COL_FG : COL_GREEN;
  }

  private tlsDaysText(): string {
    if (!this.tlsInfo.ok) {
      return this.tlsInfo.errorText.length > 0 ? this.tlsInfo.errorText : '未检测';
    }
    const left = certDaysLeft(this.tlsInfo.notAfterMs, Date.now());
    if (left < 0) {
      return '已过期 ' + (-left).toString() + ' 天';
    }
    return left.toString() + ' 天后到期';
  }

  /** 分区标题 + 右侧动作按钮 + 一行说明 */
  @Builder
  sectionHead(title: string, note: string, busy: boolean, action: string,
    todo: () => void) {
    Column({ space: 2 }) {
      Row({ space: SP_S }) {
        Text(title)
          .fontSize(FONT_S)
          .fontColor(COL_FG)
          .layoutWeight(1)
        Text(busy ? '检测中…' : action)
          .fontSize(FONT_XS)
          .fontColor(busy ? COL_FG_DIM : COL_ACCENT)
          .onClick((): void => {
            if (!busy) {
              todo();
            }
          })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
      Text(note)
        .fontSize(FONT_XS)
        .fontColor(COL_FG_DIM)
        .width('100%')
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  /** 端口矩阵：一行一个端口（✓/✗ + 服务名 + 握手耗时） */
  @Builder
  portSection() {
    Column({ space: SP_XS }) {
      this.sectionHead('端口连通', '本机发起的 TCP 握手，与远端装没装工具无关。'
        + '「本会话端口」就是你现在这条连接用的口。', this.portBusy, '检测', (): void => {
        this.onProbePorts();
      })
      if (this.portRows.length > 0) {
        Text(this.portSummary)
          .fontSize(FONT_XS)
          .fontColor(COL_FG)
          .width('100%')
      }
      ForEach(this.portRows, (r: PortProbeRow): void => {
        Row({ space: SP_S }) {
          Text(r.ok ? '✓' : '✗')
            .fontSize(FONT_XS)
            .fontColor(r.ok ? COL_GREEN : COL_RED)
            .width(14)
          Text(r.port.toString() + (r.service.length > 0 ? ' ' + r.service : ''))
            .fontSize(FONT_XS)
            .fontColor(COL_FG)
            .width(120)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(r.ok ? r.ms.toString() + ' ms' : (r.note.length > 0 ? r.note : '不可达'))
            .fontSize(FONT_XS)
            .fontColor(r.ok ? (r.ms < 200 ? COL_GREEN : COL_FG) : COL_RED)
            .layoutWeight(1)
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)
      }, (r: PortProbeRow): string => 'p' + r.port.toString() + (r.ok ? '1' : '0') + r.ms.toString())
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  /** TLS 证书：叶证书 + 到期日（链未暴露，如实说明） */
  @Builder
  tlsSection() {
    Column({ space: SP_XS }) {
      this.sectionHead('TLS 证书', '对下面这个端口做一次真实握手并读证书。'
        + '面板显示的是**叶证书**：签发者那一栏就是链上唯一能看到的信息（完整链未暴露）。',
        this.tlsBusy, '检测', (): void => {
        this.onProbeTls();
      })
      Row({ space: SP_S }) {
        Text('端口')
          .fontSize(FONT_XS)
          .fontColor(COL_FG_DIM)
          .width(64)
        TextInput({ text: this.tlsPort, placeholder: '443' })
          .fontSize(FONT_XS)
          .height(30)
          .type(InputType.Number)
          .layoutWeight(1)
          .onChange((v: string): void => {
            this.tlsPort = v;
          })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      if (this.tlsInfo.ok) {
        this.infoRow('到期', fmtCertDate(this.tlsInfo.notAfterMs) + '（' + this.tlsDaysText() + '）')
        this.infoRow('生效', fmtCertDate(this.tlsInfo.notBeforeMs))
        this.infoRow('主体', this.tlsInfo.subject.length > 0 ? this.tlsInfo.subject : this.tlsInfo.commonName)
        this.infoRow('签发者', this.tlsInfo.issuer)
        Text(this.tlsInfo.rootTrusted
          ? (this.tlsInfo.hostMismatch ? '受信任的根签发，但证书主机名与连接目标不一致 —— 排查中间人或配置错误'
            : '由受信任的根签发，主机名匹配')
          : '证书**未**通过信任校验（自签或私有 CA，连之前先确认这是你要连的那台）')
          .fontSize(FONT_XS)
          .fontColor(this.tlsInfo.rootTrusted && !this.tlsInfo.hostMismatch ? COL_GREEN : COL_RED)
          .width('100%')
        Text(this.tlsInfo.fingerprint.length > 0 ? 'SHA-256 ' + this.tlsInfo.fingerprint : '')
          .fontSize(FONT_XS)
          .fontColor(COL_FG_DIM)
          .width('100%')
          .maxLines(2)
      } else if (this.tlsInfo.errorText.length > 0) {
        Text(this.tlsInfo.errorText)
          .fontSize(FONT_XS)
          .fontColor(COL_RED)
          .width('100%')
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  /** DNS 解析（远端视角） */
  @Builder
  dnsSection() {
    Column({ space: SP_XS }) {
      this.sectionHead('DNS 解析（远端）', '在远端跑 getent/nslookup/host，看**它**把这台主机解析成什么。'
        + '与本机解析不一致时，多半是内网 DNS / split-horizon。', this.dnsBusy, '解析', (): void => {
        this.onProbeDns();
      })
      if (this.dnsNote.length > 0) {
        Text(this.dnsNote)
          .fontSize(FONT_XS)
          .fontColor(COL_FG_DIM)
          .width('100%')
      }
      ForEach(this.dnsRows, (r: DnsRow): void => {
        Row({ space: SP_S }) {
          Text(r.kind)
            .fontSize(FONT_XS)
            .fontColor(COL_ACCENT)
            .width(56)
          Text(r.value)
            .fontSize(FONT_XS)
            .fontColor(COL_FG)
            .layoutWeight(1)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)
      }, (r: DnsRow): string => 'd' + r.kind + r.value)
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  /** 逐跳路径（远端视角） */
  @Builder
  hopsSection() {
    Column({ space: SP_XS }) {
      this.sectionHead('逐跳路径（远端）', '在远端跑 mtr（无则 traceroute）。**这是远端的出口路径**：'
        + '设备到对端那段本机没有 ICMP 权限、测不了，别把这里的跳数当成你的链路。',
        this.hopsBusy, '开始', (): void => {
        this.onProbeHops();
      })
      Row({ space: SP_S }) {
        Text('目标')
          .fontSize(FONT_XS)
          .fontColor(COL_FG_DIM)
          .width(64)
        TextInput({ text: this.hopsTarget, placeholder: '1.1.1.1' })
          .fontSize(FONT_XS)
          .height(30)
          .layoutWeight(1)
          .onChange((v: string): void => {
            this.hopsTarget = v;
          })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
      if (this.hopsNote.length > 0) {
        Text(this.hopsNote)
          .fontSize(FONT_XS)
          .fontColor(COL_FG_DIM)
          .width('100%')
      }
      ForEach(this.hops, (h: MtrHop): void => {
        Row({ space: SP_S }) {
          Text(h.idx.toString())
            .fontSize(FONT_XS)
            .fontColor(COL_FG_DIM)
            .width(24)
          Text(h.host)
            .fontSize(FONT_XS)
            .fontColor(h.host === '???' ? COL_FG_DIM : COL_FG)
            .width(140)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(h.ms >= 0 ? h.ms.toString() + ' ms' : '*')
            .fontSize(FONT_XS)
            .fontColor(h.ms < 0 ? COL_FG_DIM : (h.ms < 50 ? COL_GREEN : (h.ms < 150 ? COL_FG : COL_RED)))
            .layoutWeight(1)
          // traceroute 不提供丢包列（loss = -1），此时不显示，避免误导成「0% 丢包」
          if (h.loss >= 0) {
            Text(h.loss.toString() + '%')
              .fontSize(FONT_XS)
              .fontColor(h.loss > 0 ? COL_RED : COL_FG_DIM)
          }
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)
      }, (h: MtrHop): string => 'h' + h.idx.toString() + h.host)
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  /** 整体可滚动：新增四块之后内容远超一屏，外层必须能滚（日志区改为固定高度内滚） */
  @Builder
  content() {
    Scroll() {
      this.body()
    }
    .width('100%')
    .layoutWeight(1)
    .align(Alignment.TopStart)
    .scrollBar(BarState.Auto)
  }

  build() {
    DialogShell({
      title: '连接诊断',
      panelWidth: 460,
      widthRatio: '94%',
      maxHeightRatio: '88%',
      // 从 520 提到 660：新增端口矩阵/证书/DNS/逐跳四块
      panelFixedHeight: 660,
      panelBase: COL_PANEL,
      panelDraggable: true,
      dialogOpacity: this.dialogOpacity,
      onClose: (): void => {
        this.onClose();
      },
      content: (): void => {
        this.content();
      },
    })
  }

  @Builder
  infoRow(label: string, value: string) {
    Row() {
      Text(label)
        .fontSize(FONT_XS)
        .fontColor(COL_FG_DIM)
        .width(64)
      Text(value.length > 0 ? value : '—')
        .fontSize(FONT_XS)
        .fontColor(COL_FG)
        .layoutWeight(1)
        .maxLines(2)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    .width('100%')
    .alignItems(VerticalAlign.Top)
  }

  @Builder
  body() {
    Column({ space: SP_S }) {
      // ── 连接信息 ──
      this.infoRow('会话', this.sessionName)
      this.infoRow('协议', this.proto.toUpperCase())
      this.infoRow('地址', this.host + (this.port.length > 0 ? ':' + this.port : ''))
      this.infoRow('用户', this.user)
      this.infoRow('状态', this.connState)

      Divider().color(COL_BORDER).margin({ top: SP_XS, bottom: SP_XS })

      // ── 延迟实测 ──
      Row({ space: SP_S }) {
        Text('延迟')
          .fontSize(FONT_XS)
          .fontColor(COL_FG_DIM)
          .width(64)
        Text(this.rttText())
          .fontSize(FONT_L)
          .fontColor(this.rttColor())
          .layoutWeight(1)
        Button('测延迟')
          .type(BTN_TYPE)
          .height(28)
          .fontSize(FONT_XS)
          .backgroundColor(T_BTN_SECONDARY)
          .fontColor(COL_ACCENT)
          .border({ width: 1, color: COL_BORDER })
          .enabled(!this.rttBusy)
          .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
          .onClick((): void => {
            this.onProbe();
          })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      Text(this.jitterText().length > 0
        ? this.jitterText()
        : '数值 = 一条远端命令的完整往返（含命令通道排队），反映的是「敲下去多久有反应」。')
        .fontSize(FONT_XS)
        .fontColor(COL_FG_DIM)
        .width('100%')

      Divider().color(COL_BORDER).margin({ top: SP_XS, bottom: SP_XS })

      // ── 四类探针：端口 / 证书 / DNS / 逐跳。顺序即排查顺序 ──
      // 为什么按这个顺序：先看「端口通不通」（不通就是网络或策略问题，后面几项都不必看），
      // 再看证书（通了但握手失败/告警，多半是证书）、再看 DNS（通了但连不上，可能是解析到别的机器）、
      // 最后才是逐跳（前面都正常却慢，才需要看路径）。
      this.portSection()
      Divider().color(COL_BORDER).margin({ top: SP_XS, bottom: SP_XS })
      this.tlsSection()
      Divider().color(COL_BORDER).margin({ top: SP_XS, bottom: SP_XS })
      this.dnsSection()
      Divider().color(COL_BORDER).margin({ top: SP_XS, bottom: SP_XS })
      this.hopsSection()
      Row({ space: SP_S }) {
        Button('一键全检')
          .type(BTN_TYPE)
          .height(30)
          .fontSize(FONT_XS)
          .layoutWeight(1)
          .backgroundColor(T_BTN_SECONDARY)
          .fontColor(COL_ACCENT)
          .border({ width: 1, color: COL_BORDER })
          .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
          .onClick((): void => {
            this.onProbeAll();
          })
        Text('按上面的顺序依次跑一遍')
          .fontSize(FONT_XS)
          .fontColor(COL_FG_DIM)
          .layoutWeight(1)
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      Divider().color(COL_BORDER).margin({ top: SP_XS, bottom: SP_XS })

      // ── 诊断日志（tail）──
      Row({ space: SP_S }) {
        Text('诊断日志')
          .fontSize(FONT_S)
          .fontColor(COL_FG)
          .layoutWeight(1)
        Button('刷新')
          .type(BTN_TYPE)
          .height(26)
          .fontSize(FONT_XS)
          .backgroundColor(T_BTN_SECONDARY)
          .fontColor(COL_FG)
          .border({ width: 1, color: COL_BORDER })
          .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
          .onClick((): void => {
            this.onRefreshLog();
          })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      Text('logs/ssh-diag.log 尾部：握手阶段、断开原因、重连决策（只在断线/失败时写入）')
        .fontSize(FONT_XS)
        .fontColor(COL_FG_DIM)
        .width('100%')

      Scroll() {
        Text(this.logTail)
          .fontSize(FONT_XS)
          .fontColor(COL_FG)
          .width('100%')
          .textAlign(TextAlign.Start)
      }
      .width('100%')
      // 固定高度而不是 layoutWeight(1)：外层已经是一个 Scroll（新增四块后内容远超一屏），
      // 内层再吃权重会与外层抢空间
      .height(180)
      .scrollBar(BarState.Auto)
      .backgroundColor('#33000000')
      .borderRadius(RAD_XS)
      .padding(SP_S)
      .align(Alignment.TopStart)

      // ── 复制全部（贴给同事排查，比口述「什么现象」有效得多）──
      Row({ space: SP_S }) {
        Button('复制诊断')
          .type(BTN_TYPE)
          .height(30)
          .fontSize(FONT_XS)
          .layoutWeight(1)
          .backgroundColor(T_BTN_SECONDARY)
          .fontColor(COL_ACCENT)
          .border({ width: 1, color: COL_BORDER })
          .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
          .onClick((): void => {
            this.onCopy();
          })
        Button('关闭')
          .type(BTN_TYPE)
          .height(30)
          .fontSize(FONT_XS)
          .layoutWeight(1)
          .backgroundColor(T_BTN_SECONDARY)
          .fontColor(COL_FG)
          .border({ width: 1, color: COL_BORDER })
          .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
          .onClick((): void => {
            this.onClose();
          })
      }
      .width('100%')
    }
    .width('100%')
    .padding({ left: SP_M, right: SP_M, top: SP_M, bottom: SP_M })
    .alignItems(HorizontalAlign.Start)
  }
}
