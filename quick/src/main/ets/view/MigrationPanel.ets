/**
 * 配置迁移（设置 →「配置迁移」分类）。
 *
 * 为什么单独一个设置分类：这是一个「两端各操作一次」的流程（源端抓取、目的端接收），
 * 塞进别的分类里会与那里的单机设置混淆。
 *
 * 界面只负责：口令输入 + 四个动作（生成包 / 抓取发送 / 接收 / 从文件导入）+ 状态与报告。
 * Share Kit 的注册与收发全在 Index（要拿 windowId、要碰 AppStorage 与持久化），
 * 这里不碰系统能力，只调回调。
 */
import { FONT_XS, FONT_S, RAD_XS, SP_XS, SP_S, SP_M, SP_L, SP_XL, BTN_TYPE } from '../model/Theme';
// 说明：本页不再有口令输入框（口令是本版本内置常量），故不需要 InputEdge
// 颜色别名一律以别名导入 token（export let + 实时绑定），随外观主题切换
import { T_TEXT_PRIMARY as COL_FG, T_TEXT_MUTED as COL_FG_DIM,
  T_TEXT_SECONDARY as COL_SUB, T_ACCENT as COL_ACCENT, T_SUCCESS as COL_GREEN,
  T_DANGER as COL_RED, T_BG_PANEL_ALT as COL_CARD,
  T_BORDER_SUBTLE as COL_BORDER } from '../model/Theme';

@Component
export struct MigrationPanel {
  /** 本机是否支持隔空传送（能力探测结果由 Index 传入，不支持时只留文件通道） */
  @Prop canGesture: boolean = true;
  /** 配置包是否已生成（生成一次可反复抓取发送） */
  @Prop packReady: boolean = false;
  /** 已生成配置包的摘要（条数 + 时间） */
  @Prop packInfo: string = '';
  /** 正在发送（手势监听已注册） */
  @Prop sendActive: boolean = false;
  /** 正在接收（沙箱接收已注册） */
  @Prop recvActive: boolean = false;
  @Prop busy: boolean = false;
  /**
   * 沙箱里已有收到过的配置包。
   * 必须给一条「导入最近收到的包」的独立入口：接收落点是**应用沙箱**，
   * 系统文件选择器看不到沙箱里的文件 —— 对端投过来的那一刻若还没填口令，
   * 事后光靠「从文件导入」是找不回那个包的。
   */
  @Prop hasLastReceived: boolean = false;
  /** 常驻抓取（主界面直接抓放）开关状态 */
  @Prop grabGlobal: boolean = false;
  /** 一行状态提示 */
  @Prop status: string = '';
  /** 导入结果报告（多行） */
  @Prop report: string = '';

  onToggleSend: () => void = (): void => {};
  onToggleRecv: () => void = (): void => {};
  onImportFile: () => void = (): void => {};
  onImportLastReceived: () => void = (): void => {};
  /** 进入本页 → 自动挂隔空传送监听；离开 → 撤掉 */
  onArm: () => void = (): void => {};
  onDisarm: () => void = (): void => {};
  /** 常驻抓取开关（主界面直接抓放） */
  onToggleGrab: (on: boolean) => void = (_on: boolean): void => {};

  /**
   * 进页面就挂监听、离页面就撤。
   *
   * 必须自动挂：隔空传送是**系统级手势** —— 抓取时系统向前台窗口要「可分享的内容」，
   * 没人应答就弹「内容不支持分享」。原先要求先点「开始抓取发送」才注册，
   * 用户直接抓就会撞上那句含糊提示（真机日志：`focusWin have no publish listener`）。
   */
  aboutToAppear(): void {
    this.onArm();
  }

  aboutToDisappear(): void {
    this.onDisarm();
  }

  /**
   * 按钮一律用**无参** @Builder：带参数的 @Builder 在 ArkUI 里按值缓存，首次渲染后不再随
   * 状态重新求值。踩过一次：日志显示监听已挂上、下方提示也是「已处于可抓取状态」，
   * 按钮却仍写着「恢复抓取发送」—— 状态没变，是按钮那一块没重绘。
   * 无参 builder 直接读组件状态，不经过传参，才会正常刷新。
   */
  @Builder
  toggleSendButton() {
    Button(this.sendActive ? '暂停抓取发送' : '恢复抓取发送')
      .type(BTN_TYPE)
      .height(34)
      .fontSize(FONT_XS)
      .borderRadius(RAD_XS)
      .backgroundColor(COL_ACCENT)
      .fontColor(Color.White)
      .border({ width: 1, color: COL_ACCENT })
      .enabled(this.canGesture && !this.busy)
      .opacity(this.canGesture && !this.busy ? 1 : 0.5)
      .padding({ left: SP_L, right: SP_L })
      .onClick((): void => {
        this.onToggleSend();
      })
  }

  @Builder
  toggleRecvButton() {
    Button(this.recvActive ? '停止接收' : '开始接收')
      .type(BTN_TYPE)
      .height(34)
      .fontSize(FONT_XS)
      .borderRadius(RAD_XS)
      .backgroundColor(COL_ACCENT)
      .fontColor(Color.White)
      .border({ width: 1, color: COL_ACCENT })
      .enabled(this.canGesture && !this.busy)
      .opacity(this.canGesture && !this.busy ? 1 : 0.5)
      .padding({ left: SP_L, right: SP_L })
      .onClick((): void => {
        this.onToggleRecv();
      })
  }

  @Builder
  importFileButton() {
    Button('从文件导入配置包')
      .type(BTN_TYPE)
      .height(34)
      .fontSize(FONT_XS)
      .borderRadius(RAD_XS)
      .backgroundColor(COL_CARD)
      .fontColor(COL_FG)
      .border({ width: 1, color: COL_BORDER })
      .enabled(!this.busy)
      .opacity(this.busy ? 0.5 : 1)
      .padding({ left: SP_L, right: SP_L })
      .onClick((): void => {
        this.onImportFile();
      })
  }

  @Builder
  importLastButton() {
    Button('导入最近收到的包')
      .type(BTN_TYPE)
      .height(34)
      .fontSize(FONT_XS)
      .borderRadius(RAD_XS)
      .backgroundColor(COL_CARD)
      .fontColor(COL_FG)
      .border({ width: 1, color: COL_BORDER })
      .enabled(!this.busy)
      .opacity(this.busy ? 0.5 : 1)
      .padding({ left: SP_L, right: SP_L })
      .onClick((): void => {
        this.onImportLastReceived();
      })
  }

  @Builder
  sectionTitle(text: string) {
    Text(text)
      .fontSize(FONT_S)
      .fontWeight(FontWeight.Medium)
      .fontColor(COL_FG)
      .width('100%')
  }

  @Builder
  hint(text: string) {
    Text(text)
      .fontSize(FONT_XS)
      .fontColor(COL_FG_DIM)
      .width('100%')
  }

  build() {
    Scroll() {
      Column({ space: SP_M }) {
        this.hint('把本机的连接配置（会话 / 分组 / 命令片段 / SFTP 收藏 / 文本高亮规则）'
          + '加密打成一个配置包，用「一抓一放」手势隔空送到另一台设备；对端**只新增**，'
          + '已存在的会话不会被覆盖。外观主题、壁纸、插件开关等本机偏好不参与迁移。');

        this.hint('注意：SSH 私钥库不参与迁移（密钥文件与本机凭据绑定）。'
          + '用私钥认证的会话迁过去后需要在新设备重新选择私钥；密码认证的会话不受影响。');

        this.hint('两端使用同一个内置口令（无需输入、也无需在两台设备间对暗号）：'
          + '它是本版本的固定值，因此对端一「放」就能自动解密导入。');

        Divider().color(COL_BORDER)

        // ── 发送 ──
        this.sectionTitle('发送到另一台设备')
        Row() {
          Column({ space: 2 }) {
            Text('主界面直接抓放')
              .fontSize(FONT_XS)
              .fontColor(COL_FG)
            Text('默认开启：监听常驻，且每次抓取都会用当前配置重新生成配置包 ——'
              + '不必停在设置页，在主界面做抓取手势即可发送。')
              .fontSize(FONT_XS)
              .fontColor(COL_FG_DIM)
          }
          .layoutWeight(1)
          .alignItems(HorizontalAlign.Start)
          Toggle({ type: ToggleType.Switch, isOn: this.grabGlobal })
            .selectedColor(COL_ACCENT)
            .onChange((v: boolean): void => {
              this.onToggleGrab(v);
            })
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)
        if (!this.canGesture) {
          this.hint('本机不支持隔空传送（需要 HarmonyOS 6.0 及以上）。'
            + '可改用下面的「从文件导入配置包」：先把配置包导出成文件再传过去。')
        }
        Row({ space: SP_S }) {
          // 进页面已自动挂好监听，这里只是给一个临时暂停的开关
          this.toggleSendButton()
        }
        .width('100%')
        if (this.packInfo.length > 0) {
          this.hint('上次打包内容：' + this.packInfo + '（抓取时会重新生成，无需手动操作）')
        }
        if (this.sendActive && this.grabGlobal) {
          this.hint('常驻抓取已开启：**在主界面**（或任意页面）直接做抓取手势即可发送，'
            + '不必停在本页；配置包会随会话改动自动刷新。')
        } else if (this.sendActive) {
          this.hint('本页已处于可抓取状态：用手掌做「抓取」动作，再对另一台设备「放手」即可发送。'
            + '对端需要已安装本应用并停在接收页或已开启常驻抓取。')
        } else if (this.canGesture) {
          this.hint('抓取发送已暂停，点「恢复抓取发送」后才有应答 —— 暂停时做抓取手势，'
            + '系统会提示「内容不支持分享」（它问不到可分享的内容）。')
        }

        Divider().color(COL_BORDER)

        // ── 接收 ──
        this.sectionTitle('接收另一台设备的配置包')
        Row({ space: SP_S }) {
          this.toggleRecvButton()
          this.importFileButton()
          if (this.hasLastReceived) {
            this.importLastButton()
          }
        }
        .width('100%')
        if (this.recvActive) {
          this.hint('正在接收：对端「放手」后，配置包会落到本应用沙箱，并自动用内置口令解密导入。')
        }
        this.hint('对端没装本应用、或本机不支持隔空传送时：把配置包文件用任意方式传过来，'
          + '再用「从文件导入配置包」选中它即可。')

        if (this.status.length > 0) {
          Divider().color(COL_BORDER)
          Text(this.status)
            .fontSize(FONT_XS)
            .fontColor(this.status.indexOf('失败') >= 0 || this.status.indexOf('错误') >= 0
              ? COL_RED : COL_SUB)
            .width('100%')
        }
        if (this.report.length > 0) {
          Text(this.report)
            .fontSize(FONT_XS)
            .fontColor(COL_GREEN)
            .width('100%')
        }
        Text('说明：配置包内含会话密码等敏感信息，但整体是密文（口令为本版本内置常量，两端一致）。')
          .fontSize(FONT_XS)
          .fontColor(COL_FG_DIM)
          .width('100%')
      }
      .width('100%')
      .padding({ left: SP_XS, right: SP_XS, bottom: SP_XL })
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .layoutWeight(1)
    .scrollBar(BarState.Auto)
  }
}
