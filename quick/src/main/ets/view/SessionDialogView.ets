// 会话新建/编辑弹窗 —— 对齐 meatshell ui/session_dialog.slint（Phase 1 字段：SSH + 分组 + 备注 + 认证）
// Serial/Telnet/代理/隧道/跳板机在后续 Phase 接入 Rust 后补齐
// 测试连接通过 onTest 返回 Promise<string>（结果文案），由 Index 驱动真实 SSH 连接
import { Session, TunnelRule } from '../model/Session';
import { fileIo as fs, picker } from '@kit.CoreFileKit';
import { common } from '@kit.AbilityKit';
import { T_BG_ROOT, T_BG_PANEL, T_BG_ELEVATED, T_BORDER_SUBTLE, T_BORDER_STRONG,
  T_TEXT_PRIMARY, T_TEXT_SECONDARY, T_TEXT_MUTED, T_ACCENT, T_DANGER,
  FS_XS, FS_SM, FS_MD, FS_LG, RADIUS_SM, RADIUS_LG } from '../model/Theme';

@Component
export struct SessionDialogView {
  editing: Session | null = null; // null = 新建
  groups: string[] = [];
  sessions: Session[] = []; // 跳板机候选（排除当前编辑会话）
  onSubmit: (s: Session) => void = (_s: Session) => {};
  onTest: (s: Session) => Promise<string> = (_s: Session): Promise<string> => Promise.resolve('');
  onCancel: () => void = () => {};

  @State name: string = '';
  @State group: string = '';
  @State note: string = '';
  @State host: string = '';
  @State port: string = '22';
  @State user: string = 'root';
  @State auth: string = 'password';
  @State password: string = '';
  @State keyPath: string = '';
  @State keyPassphrase: string = '';
  @State hostMissing: boolean = false;
  @State testStatus: string = '';
  @State groupsOpen: boolean = false;
  // 高级区（默认折叠）
  @State advancedOpen: boolean = false;
  @State charset: string = 'UTF-8';
  @State proxyType: string = '';
  @State proxyAddr: string = '';
  @State jumpSessionId: string = '';
  @State disableShellIntegration: boolean = false;
  @State tunnels: TunnelRule[] = [];
  @State charsetOpen: boolean = false;
  @State jumpOpen: boolean = false;
  isEditing: boolean = false;
  // 弹窗面板/标题栏的最终半透明色（跟随壁纸主色与弹窗透明度设置；由 Index 的 syncWallpaperTint 写入 AppStorage）
  @StorageProp('dialogPanelBlur') dialogPanel: string = T_BG_PANEL;
  @StorageProp('dialogHeaderBlur') dialogHeader: string = T_BG_PANEL;
  // 标题栏拖动偏移
  @State dlgOffX: number = 0;
  @State dlgOffY: number = 0;
  private dlgDragStart: number[] = [0, 0];

  aboutToAppear(): void {
    this.isEditing = this.editing !== null;
    const s = this.editing;
    if (s) {
      this.name = s.name;
      this.group = s.group;
      this.note = s.note;
      this.host = s.host;
      this.port = s.port;
      this.user = s.user;
      this.auth = s.auth;
      // 编辑时密码留空表示保持原密码（照搬桌面版占位符语义）
      this.password = '';
      this.keyPath = s.keyPath;
      this.keyPassphrase = '';
      this.charset = s.charset;
      this.proxyType = s.proxyType;
      this.proxyAddr = s.proxyAddr;
      this.jumpSessionId = s.jumpSessionId;
      this.disableShellIntegration = s.disableShellIntegration;
      this.tunnels = s.tunnels.map((t: TunnelRule): TunnelRule => {
        return { kind: t.kind, name: t.name, localHost: t.localHost,
          listenPort: t.listenPort, targetHost: t.targetHost, targetPort: t.targetPort };
      });
    }
  }

  buildSession(): Session {
    const s = new Session();
    s.id = this.isEditing && this.editing ? this.editing.id : Session.newId();
    s.name = this.name.trim();
    if (s.name === '') {
      s.name = this.user + '@' + this.host;
    }
    s.host = this.host.trim();
    s.port = this.port.trim() === '' ? '22' : this.port.trim();
    s.user = this.user.trim();
    s.auth = this.auth;
    // 编辑时密码/口令留空 → 保持原值
    if (this.isEditing && this.editing) {
      s.password = this.password === '' ? this.editing.password : this.password;
      s.keyPassphrase = this.keyPassphrase === '' ? this.editing.keyPassphrase : this.keyPassphrase;
    } else {
      s.password = this.password;
      s.keyPassphrase = this.keyPassphrase;
    }
    s.keyPath = this.keyPath.trim();
    s.group = this.group.trim();
    s.note = this.note;
    s.lastUsed = this.isEditing && this.editing ? this.editing.lastUsed : 'never';
    s.charset = this.charset;
    s.proxyType = this.proxyType;
    s.proxyAddr = this.proxyAddr.trim();
    s.jumpSessionId = this.jumpSessionId;
    s.disableShellIntegration = this.disableShellIntegration;
    s.tunnels = this.tunnels;
    return s;
  }

  doSubmit(): void {
    if (this.host.trim() === '') {
      this.hostMissing = true;
      return;
    }
    this.onSubmit(this.buildSession());
  }

  doTest(): void {
    if (this.host.trim() === '') {
      this.hostMissing = true;
      return;
    }
    this.hostMissing = false;
    this.testStatus = '测试中...';
    this.onTest(this.buildSession()).then((msg: string): void => {
      this.testStatus = msg;
    }).catch((_e: Object): void => {
      this.testStatus = '测试失败';
    });
  }

  @Builder
  labeledInput(label: string, placeholder: string, value: string, onChange: (v: string) => void,
    isPassword: boolean) {
    Column() {
      Text(label)
        .fontSize(FS_SM)
        .fontColor(T_TEXT_SECONDARY)
        .width('100%')
      TextInput({ text: value, placeholder: placeholder })
        .width('100%')
        .height(34)
        .margin({ top: 4 })
        .borderRadius(RADIUS_SM)
        .backgroundColor('#33FFFFFF')
        .fontColor(T_TEXT_PRIMARY)
        .placeholderColor(T_TEXT_MUTED)
        .type(isPassword ? InputType.Password : InputType.Normal)
        .onChange(onChange)
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  // 分组输入：可输入新分组，也可点 ▾ 选择已有分组（对应 GroupCombo）
  @Builder
  groupCombo() {
    Column() {
      Text('分组（可选）')
        .fontSize(FS_SM)
        .fontColor(T_TEXT_SECONDARY)
        .width('100%')
      Row() {
        TextInput({ text: this.group, placeholder: '例如：生产环境 / 数据库' })
          .layoutWeight(1)
          .height(34)
          .backgroundColor(Color.Transparent)
          .fontColor(T_TEXT_PRIMARY)
          .placeholderColor(T_TEXT_MUTED)
          .padding(0)
          .onChange((v: string): void => {
            this.group = v;
          })
        SymbolGlyph($r('sys.symbol.chevron_down'))
          .fontSize(FS_XS)
          .fontColor([this.groups.length > 0 ? T_TEXT_SECONDARY : T_BORDER_STRONG])
          .width(30)
          .height(30)
          .onClick((): void => {
            if (this.groups.length > 0) {
              this.groupsOpen = !this.groupsOpen;
            }
          })
      }
      .width('100%')
      .height(34)
      .margin({ top: 4 })
      .borderRadius(RADIUS_SM)
      .border({ width: 1, color: T_BORDER_STRONG })
      .backgroundColor(T_BG_ELEVATED)
      .padding({ left: 10, right: 4 })

      if (this.groupsOpen) {
        Column() {
          ForEach(this.groups, (g: string) => {
            Text(g)
              .fontSize(FS_MD)
              .fontColor(T_TEXT_PRIMARY)
              .width('100%')
              .height(32)
              .padding({ left: 10 })
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .onClick((): void => {
                this.group = g;
                this.groupsOpen = false;
              })
          }, (g: string): string => 'grp#' + g)
        }
        .width('100%')
        .backgroundColor(T_BG_PANEL)
        .borderRadius(RADIUS_SM)
        .border({ width: 1, color: T_BORDER_SUBTLE })
        .margin({ top: 2 })
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  // 私钥路径文件选择：从系统文件选择器选私钥，复制到应用沙箱后填入路径
  // （Rust 侧可直接读沙箱路径；选择器返回的是 uri，不是真实路径）
  async browseKeyFile(): Promise<void> {
    let srcUri = '';
    try {
      const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const pk = new picker.DocumentViewPicker(ctx);
      const opts = new picker.DocumentSelectOptions();
      const uris = await pk.select(opts);
      if (uris.length === 0) {
        return; // 用户取消
      }
      srcUri = uris[0];
      const keyDir = ctx.filesDir + '/keys';
      if (!fs.accessSync(keyDir)) {
        fs.mkdirSync(keyDir, true);
      }
      const destPath = keyDir + '/id_key_' + Date.now();
      const src = fs.openSync(srcUri, fs.OpenMode.READ_ONLY);
      const dst = fs.openSync(destPath, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
      fs.copyFileSync(src.fd, dst.fd);
      fs.closeSync(src.fd);
      fs.closeSync(dst.fd);
      this.keyPath = destPath;
    } catch (e) {
      // 选择失败静默返回，保留手输路径能力
    }
  }

  // ── 高级折叠区（字符集 / 代理 / 跳板机 / shell 集成 / 端口转发，默认折叠）──
  jumpCandidates(): Session[] {
    return this.sessions.filter((s: Session): boolean =>
      !(this.isEditing && this.editing !== null && s.id === this.editing.id));
  }

  jumpLabel(): string {
    const found = this.sessions.find((s: Session): boolean => s.id === this.jumpSessionId);
    return found ? found.displayName() : '无（直接连接）';
  }

  addTunnel(): void {
    this.tunnels.push({ kind: 'L', name: '', localHost: '127.0.0.1',
      listenPort: '', targetHost: '', targetPort: '' });
    this.tunnels = this.tunnels.slice();
  }

  removeTunnel(i: number): void {
    this.tunnels.splice(i, 1);
    this.tunnels = this.tunnels.slice();
  }

  @Builder
  advLabel(label: string) {
    Text(label)
      .fontSize(FS_SM)
      .fontColor(T_TEXT_SECONDARY)
      .width('100%')
  }

  @Builder
  advNote(note: string) {
    Text(note)
      .fontSize(FS_XS)
      .fontColor(T_TEXT_MUTED)
      .width('100%')
  }

  @Builder
  advancedSection() {
    Column({ space: 12 }) {
      // 折叠头
      Row() {
        Text('高级（字符集、代理、隧道）')
          .fontSize(FS_MD)
          .fontColor(T_TEXT_PRIMARY)
          .layoutWeight(1)
        SymbolGlyph(this.advancedOpen ? $r('sys.symbol.chevron_up') : $r('sys.symbol.chevron_down'))
          .fontSize(FS_SM)
          .fontColor([T_TEXT_SECONDARY])
      }
      .width('100%')
      .height(34)
      .padding({ left: 10, right: 10 })
      .backgroundColor(T_BG_ELEVATED)
      .borderRadius(RADIUS_SM)
      .border({ width: 1, color: T_BORDER_SUBTLE })
      .alignItems(VerticalAlign.Center)
      .onClick((): void => {
        this.advancedOpen = !this.advancedOpen;
      })

      if (this.advancedOpen) {
        // ── 终端字符集 ──
        Column() {
          this.advLabel('终端字符集')
          Column() {
            Row() {
              Text(this.charset)
                .fontSize(FS_MD)
                .fontColor(T_TEXT_PRIMARY)
                .layoutWeight(1)
              SymbolGlyph($r('sys.symbol.chevron_down'))
                .fontSize(FS_XS)
                .fontColor([T_TEXT_SECONDARY])
                .width(30)
                .height(30)
                .onClick((): void => {
                  this.charsetOpen = !this.charsetOpen;
                })
            }
            .width('100%')
            .height(34)
            .borderRadius(RADIUS_SM)
            .border({ width: 1, color: T_BORDER_STRONG })
            .backgroundColor('#33FFFFFF')
            .padding({ left: 10, right: 4 })
            if (this.charsetOpen) {
              Column() {
                ForEach(['UTF-8', 'GB2312', 'GBK'], (cs: string) => {
                  Text(cs)
                    .fontSize(FS_MD)
                    .fontColor(T_TEXT_PRIMARY)
                    .width('100%')
                    .height(32)
                    .padding({ left: 10 })
                    .onClick((): void => {
                      this.charset = cs;
                      this.charsetOpen = false;
                    })
                }, (cs: string): string => 'cs#' + cs)
              }
              .width('100%')
              .backgroundColor(T_BG_PANEL)
              .borderRadius(RADIUS_SM)
              .border({ width: 1, color: T_BORDER_SUBTLE })
              .margin({ top: 2 })
            }
          }
          .width('100%')
          .margin({ top: 4 })
          .alignItems(HorizontalAlign.Start)
          this.advNote('远端使用 GB2312 或 GBK 输出时请选择 GBK。')
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)

        // ── 代理 ──
        Column() {
          this.advLabel('代理（可选）')
          Row({ space: 6 }) {
            Text('无')
              .fontSize(FS_MD)
              .fontColor(this.proxyType === '' ? Color.White : T_TEXT_PRIMARY)
              .textAlign(TextAlign.Center)
              .layoutWeight(1)
              .height(30)
              .borderRadius(RADIUS_SM)
              .backgroundColor(this.proxyType === '' ? T_ACCENT : T_BG_ROOT)
              .border({ width: 1, color: this.proxyType === '' ? T_ACCENT : T_BORDER_SUBTLE })
              .onClick((): void => {
                this.proxyType = '';
              })
            Text('SOCKS5')
              .fontSize(FS_MD)
              .fontColor(this.proxyType === 'socks5' ? Color.White : T_TEXT_PRIMARY)
              .textAlign(TextAlign.Center)
              .layoutWeight(1)
              .height(30)
              .borderRadius(RADIUS_SM)
              .backgroundColor(this.proxyType === 'socks5' ? T_ACCENT : T_BG_ROOT)
              .border({ width: 1, color: this.proxyType === 'socks5' ? T_ACCENT : T_BORDER_SUBTLE })
              .onClick((): void => {
                this.proxyType = 'socks5';
              })
            Text('HTTP')
              .fontSize(FS_MD)
              .fontColor(this.proxyType === 'http' ? Color.White : T_TEXT_PRIMARY)
              .textAlign(TextAlign.Center)
              .layoutWeight(1)
              .height(30)
              .borderRadius(RADIUS_SM)
              .backgroundColor(this.proxyType === 'http' ? T_ACCENT : T_BG_ROOT)
              .border({ width: 1, color: this.proxyType === 'http' ? T_ACCENT : T_BORDER_SUBTLE })
              .onClick((): void => {
                this.proxyType = 'http';
              })
          }
          .width('100%')
          .margin({ top: 4 })
          // 选 SOCKS5/HTTP 后显示代理地址输入（对齐原版 Proxy address，host:port）
          if (this.proxyType !== '') {
            Column() {
              this.advLabel('代理地址')
              TextInput({ text: this.proxyAddr, placeholder: '127.0.0.1:1080' })
                .width('100%')
                .height(34)
                .margin({ top: 4 })
                .borderRadius(RADIUS_SM)
                .backgroundColor('#33FFFFFF')
                .fontColor(T_TEXT_PRIMARY)
                .placeholderColor(T_TEXT_MUTED)
                .onChange((v: string): void => {
                  this.proxyAddr = v;
                })
            }
            .width('100%')
            .alignItems(HorizontalAlign.Start)
            .margin({ top: 4 })
          }
          this.advNote(this.proxyType === ''
            ? '不使用代理 — 使用环境变量或直接连接。'
            : (this.proxyType === 'socks5'
              ? '通过 SOCKS5 代理连接，格式 主机:端口。'
              : '通过 HTTP 代理连接，格式 主机:端口。'))
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)

        // ── 跳板机 ──
        Column() {
          this.advLabel('跳板机（可选）')
          Column() {
            Row() {
              Text(this.jumpLabel())
                .fontSize(FS_MD)
                .fontColor(T_TEXT_PRIMARY)
                .layoutWeight(1)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
              SymbolGlyph($r('sys.symbol.chevron_down'))
                .fontSize(FS_XS)
                .fontColor([T_TEXT_SECONDARY])
                .width(30)
                .height(30)
                .onClick((): void => {
                  this.jumpOpen = !this.jumpOpen;
                })
            }
            .width('100%')
            .height(34)
            .borderRadius(RADIUS_SM)
            .border({ width: 1, color: T_BORDER_STRONG })
            .backgroundColor('#33FFFFFF')
            .padding({ left: 10, right: 4 })
            if (this.jumpOpen) {
              Column() {
                Text('无（直接连接）')
                  .fontSize(FS_MD)
                  .fontColor(T_TEXT_PRIMARY)
                  .width('100%')
                  .height(32)
                  .padding({ left: 10 })
                  .maxLines(1)
                  .onClick((): void => {
                    this.jumpSessionId = '';
                    this.jumpOpen = false;
                  })
                ForEach(this.jumpCandidates(), (s: Session) => {
                  Text(s.displayName())
                    .fontSize(FS_MD)
                    .fontColor(T_TEXT_PRIMARY)
                    .width('100%')
                    .height(32)
                    .padding({ left: 10 })
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                    .onClick((): void => {
                      this.jumpSessionId = s.id;
                      this.jumpOpen = false;
                    })
                }, (s: Session): string => 'jmp#' + s.id)
              }
              .width('100%')
              .backgroundColor(T_BG_PANEL)
              .borderRadius(RADIUS_SM)
              .border({ width: 1, color: T_BORDER_SUBTLE })
              .margin({ top: 2 })
            }
          }
          .width('100%')
          .margin({ top: 4 })
          .alignItems(HorizontalAlign.Start)
          this.advNote('通过另一个已保存的 SSH 会话作为跳板来连接。')
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)

        // ── 禁用 shell 集成 ──
        Column() {
          Row() {
            Row() {
              if (this.disableShellIntegration) {
                Text('✓')
                  .fontSize(FS_XS)
                  .fontColor(Color.White)
              }
            }
            .width(18)
            .height(18)
            .borderRadius(3)
            .backgroundColor(this.disableShellIntegration ? T_ACCENT : T_BG_ROOT)
            .border({ width: 1, color: this.disableShellIntegration ? T_ACCENT : T_BORDER_STRONG })
            .alignItems(VerticalAlign.Center)
            .justifyContent(FlexAlign.Center)
            Text('禁用 shell 集成（Windows / pwsh 服务器）')
              .fontSize(FS_SM)
              .fontColor(T_TEXT_PRIMARY)
              .margin({ left: 8 })
              .layoutWeight(1)
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)
          .onClick((): void => {
            this.disableShellIntegration = !this.disableShellIntegration;
          })
          this.advNote('Windows / pwsh 等非 POSIX shell 服务器请勾选：跳过 cwd 跟随与自动资源采集，否则它们可能弄坏 shell。')
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)

        // ── 端口转发 ──
        Column() {
          this.advLabel('端口转发')
          ForEach(this.tunnels, (t: TunnelRule, i: number) => {
            Column({ space: 8 }) {
              Row({ space: 6 }) {
                Text('本地 -L')
                  .fontSize(FS_SM)
                  .fontColor(t.kind === 'L' ? Color.White : T_TEXT_PRIMARY)
                  .textAlign(TextAlign.Center)
                  .layoutWeight(1)
                  .height(28)
                  .borderRadius(RADIUS_SM)
                  .backgroundColor(t.kind === 'L' ? T_ACCENT : T_BG_ROOT)
                  .border({ width: 1, color: t.kind === 'L' ? T_ACCENT : T_BORDER_SUBTLE })
                  .onClick((): void => {
                    t.kind = 'L';
                    this.tunnels = this.tunnels.slice();
                  })
                Text('远程 -R')
                  .fontSize(FS_SM)
                  .fontColor(t.kind === 'R' ? Color.White : T_TEXT_PRIMARY)
                  .textAlign(TextAlign.Center)
                  .layoutWeight(1)
                  .height(28)
                  .borderRadius(RADIUS_SM)
                  .backgroundColor(t.kind === 'R' ? T_ACCENT : T_BG_ROOT)
                  .border({ width: 1, color: t.kind === 'R' ? T_ACCENT : T_BORDER_SUBTLE })
                  .onClick((): void => {
                    t.kind = 'R';
                    this.tunnels = this.tunnels.slice();
                  })
                Text('动态 -D')
                  .fontSize(FS_SM)
                  .fontColor(t.kind === 'D' ? Color.White : T_TEXT_PRIMARY)
                  .textAlign(TextAlign.Center)
                  .layoutWeight(1)
                  .height(28)
                  .borderRadius(RADIUS_SM)
                  .backgroundColor(t.kind === 'D' ? T_ACCENT : T_BG_ROOT)
                  .border({ width: 1, color: t.kind === 'D' ? T_ACCENT : T_BORDER_SUBTLE })
                  .onClick((): void => {
                    t.kind = 'D';
                    this.tunnels = this.tunnels.slice();
                  })
                SymbolGlyph($r('sys.symbol.xmark'))
                  .fontSize(14)
                  .fontColor([T_TEXT_MUTED])
                  .width(26)
                  .height(28)
                  .onClick((): void => {
                    this.removeTunnel(i);
                  })
              }
              .width('100%')
              .alignItems(VerticalAlign.Center)
              TextInput({ text: t.name, placeholder: '名称（可选）' })
                .width('100%')
                .height(32)
                .borderRadius(RADIUS_SM)
                .backgroundColor('#33FFFFFF')
                .fontColor(T_TEXT_PRIMARY)
                .placeholderColor(T_TEXT_MUTED)
                .onChange((v: string): void => {
                  t.name = v;
                })
              Row({ space: 8 }) {
                TextInput({ text: t.localHost, placeholder: '127.0.0.1' })
                  .layoutWeight(1)
                  .height(32)
                  .borderRadius(RADIUS_SM)
                  .backgroundColor('#33FFFFFF')
                  .fontColor(T_TEXT_PRIMARY)
                  .placeholderColor(T_TEXT_MUTED)
                  .onChange((v: string): void => {
                    t.localHost = v;
                  })
                TextInput({ text: t.listenPort, placeholder: '监听端口' })
                  .layoutWeight(1)
                  .height(32)
                  .borderRadius(RADIUS_SM)
                  .backgroundColor('#33FFFFFF')
                  .fontColor(T_TEXT_PRIMARY)
                  .placeholderColor(T_TEXT_MUTED)
                  .type(InputType.Number)
                  .onChange((v: string): void => {
                    t.listenPort = v;
                  })
              }
              .width('100%')
              Row({ space: 8 }) {
                TextInput({ text: t.targetHost, placeholder: '目标主机' })
                  .layoutWeight(1)
                  .height(32)
                  .borderRadius(RADIUS_SM)
                  .backgroundColor('#33FFFFFF')
                  .fontColor(T_TEXT_PRIMARY)
                  .placeholderColor(T_TEXT_MUTED)
                  .onChange((v: string): void => {
                    t.targetHost = v;
                  })
                TextInput({ text: t.targetPort, placeholder: '目标端口' })
                  .layoutWeight(1)
                  .height(32)
                  .borderRadius(RADIUS_SM)
                  .backgroundColor('#33FFFFFF')
                  .fontColor(T_TEXT_PRIMARY)
                  .placeholderColor(T_TEXT_MUTED)
                  .type(InputType.Number)
                  .onChange((v: string): void => {
                    t.targetPort = v;
                  })
              }
              .width('100%')
            }
            .width('100%')
            .padding(10)
            .borderRadius(RADIUS_SM)
            .backgroundColor(T_BG_ROOT)
            .border({ width: 1, color: T_BORDER_SUBTLE })
          }, (t: TunnelRule, i: number): string => i + '|' + t.kind)
          Row() {
            Blank()
            Button('添加')
              .height(30)
              .fontSize(FS_SM)
              .backgroundColor(T_ACCENT)
              .fontColor(Color.White)
              .onClick((): void => {
                this.addTunnel();
              })
          }
          .width('100%')
          this.advNote('-L: 本地端口 → 经服务器转发的目标；-R: 服务器端口 → 本地目标；-D: 动态 SOCKS5。')
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  build() {
    Stack() {
      // 遮罩
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor('#00000080')
        .onClick((): void => {
          this.onCancel();
        })
      Column() {
        // 标题栏
        Row() {
          Text(this.isEditing ? '编辑会话' : '新建会话')
            .fontSize(FS_LG)
            .fontWeight(FontWeight.Medium)
            .fontColor(T_TEXT_PRIMARY)
            .layoutWeight(1)
          SymbolGlyph($r('sys.symbol.xmark'))
            .fontSize(16)
            .fontColor([T_TEXT_SECONDARY])
            .width(30)
            .height(30)
            .onClick((): void => {
              this.onCancel();
            })
        }
        .width('100%')
        .height(46)
        .padding({ left: 16, right: 8 })
        // 半透明：透出面板毛玻璃，随壁纸/弹窗透明度设置融合
        .backgroundColor(this.dialogHeader)
        .border({ width: { bottom: 1 }, color: T_BORDER_SUBTLE })
        .hoverEffect(HoverEffect.None)
        .gesture(PanGesture({ direction: PanDirection.All, distance: 3 })
          .onActionStart((_e: GestureEvent): void => {
            this.dlgDragStart = [this.dlgOffX, this.dlgOffY];
          })
          .onActionUpdate((e: GestureEvent): void => {
            this.dlgOffX = this.dlgDragStart[0] + e.offsetX;
            this.dlgOffY = this.dlgDragStart[1] + e.offsetY;
          }))

        Scroll() {
          Column({ space: 12 }) {
            this.labeledInput('名称', '例如：production web-01', this.name,
              (v: string): void => {
                this.name = v;
              }, false)
            this.groupCombo()
            this.labeledInput('备注（可选）', '这台主机的任何备注信息', this.note,
              (v: string): void => {
                this.note = v;
              }, false)

            // 主机 + 端口
            Row({ space: 10 }) {
              Column() {
                Text('主机 / IP')
                  .fontSize(FS_SM)
                  .fontColor(T_TEXT_SECONDARY)
                  .width('100%')
                TextInput({ text: this.host, placeholder: '192.168.1.10' })
                  .width('100%')
                  .height(34)
                  .margin({ top: 4 })
                  .borderRadius(RADIUS_SM)
                  .backgroundColor('#33FFFFFF')
                  .fontColor(T_TEXT_PRIMARY)
                  .placeholderColor(T_TEXT_MUTED)
                  .onChange((v: string): void => {
                    this.host = v;
                  })
              }
              .layoutWeight(2)
              .alignItems(HorizontalAlign.Start)

              Column() {
                Text('端口')
                  .fontSize(FS_SM)
                  .fontColor(T_TEXT_SECONDARY)
                  .width('100%')
                TextInput({ text: this.port, placeholder: '22' })
                  .width('100%')
                  .height(34)
                  .margin({ top: 4 })
                  .borderRadius(RADIUS_SM)
                  .backgroundColor('#33FFFFFF')
                  .fontColor(T_TEXT_PRIMARY)
                  .placeholderColor(T_TEXT_MUTED)
                  .type(InputType.Number)
                  .onChange((v: string): void => {
                    this.port = v;
                  })
              }
              .layoutWeight(1)
              .alignItems(HorizontalAlign.Start)
            }
            .width('100%')

            if (this.hostMissing && this.host.trim() === '') {
              Text('请输入主机 / IP 地址。')
                .fontSize(FS_SM)
                .fontColor(T_DANGER)
                .width('100%')
            }

            this.labeledInput('用户名', '留空则连接时提示输入', this.user,
              (v: string): void => {
                this.user = v;
              }, false)

            // 认证方式
            Column() {
              Text('认证方式')
                .fontSize(FS_SM)
                .fontColor(T_TEXT_SECONDARY)
                .width('100%')
              Row({ space: 6 }) {
                // 内联写法：@Builder 值传参非响应式，auth 变化不会重渲染（按钮不变蓝的根因）
                Text('密码')
                  .fontSize(FS_MD)
                  .fontColor(this.auth === 'password' ? Color.White : T_TEXT_PRIMARY)
                  .textAlign(TextAlign.Center)
                  .layoutWeight(1)
                  .height(30)
                  .borderRadius(RADIUS_SM)
                  .backgroundColor(this.auth === 'password' ? T_ACCENT : T_BG_ROOT)
                  .border({ width: 1, color: this.auth === 'password' ? T_ACCENT : T_BORDER_SUBTLE })
                  .onClick((): void => {
                    this.auth = 'password';
                  })
                Text('私钥')
                  .fontSize(FS_MD)
                  .fontColor(this.auth === 'key' ? Color.White : T_TEXT_PRIMARY)
                  .textAlign(TextAlign.Center)
                  .layoutWeight(1)
                  .height(30)
                  .borderRadius(RADIUS_SM)
                  .backgroundColor(this.auth === 'key' ? T_ACCENT : T_BG_ROOT)
                  .border({ width: 1, color: this.auth === 'key' ? T_ACCENT : T_BORDER_SUBTLE })
                  .onClick((): void => {
                    this.auth = 'key';
                  })
              }
              .width('100%')
              .margin({ top: 4 })
            }
            .width('100%')
            .alignItems(HorizontalAlign.Start)

            if (this.auth === 'password') {
              this.labeledInput('密码',
                this.isEditing ? '留空保持当前密码' : '••••••••', this.password,
                (v: string): void => {
                  this.password = v;
                }, true)
            } else {
              // 私钥路径：手输 + 文件选择器（选中后复制进应用沙箱，Rust 读沙箱路径）
              Column() {
                Text('私钥路径')
                  .fontSize(FS_SM)
                  .fontColor(T_TEXT_SECONDARY)
                  .width('100%')
                Row() {
                  TextInput({ text: this.keyPath, placeholder: '/home/you/.ssh/id_ed25519 或点右侧选择' })
                    .layoutWeight(1)
                    .height(34)
                    .borderRadius(RADIUS_SM)
                    .backgroundColor('#33FFFFFF')
                    .fontColor(T_TEXT_PRIMARY)
                    .placeholderColor(T_TEXT_MUTED)
                    .onChange((v: string): void => {
                      this.keyPath = v;
                    })
                  Button('选择')
                    .height(34)
                    .fontSize(FS_SM)
                    .backgroundColor('#33FFFFFF')
                    .fontColor(T_TEXT_PRIMARY)
                    .margin({ left: 8 })
                    .onClick((): void => {
                      this.browseKeyFile();
                    })
                }
                .width('100%')
                .margin({ top: 4 })
                .alignItems(VerticalAlign.Center)
              }
              .width('100%')
              .alignItems(HorizontalAlign.Start)
              Text('可手动填写路径，或点「选择」从文件管理器导入私钥（不是 .pub 公钥）。私钥认证将在后续版本支持连接。')
                .fontSize(FS_XS)
                .fontColor(T_TEXT_MUTED)
                .width('100%')
              this.labeledInput('私钥口令', '密钥未加密则留空', this.keyPassphrase,
                (v: string): void => {
                  this.keyPassphrase = v;
                }, true)
            }

            // 高级（默认折叠）
            this.advancedSection()

            // 底部按钮
            Row({ space: 8 }) {
              Button('测试连接')
                .layoutWeight(1)
                .height(34)
                .fontSize(FS_MD)
                .backgroundColor('#33FFFFFF')
                .fontColor(T_TEXT_PRIMARY)
                .onClick((): void => {
                  this.doTest();
                })
              Button('取消')
                .layoutWeight(1)
                .height(34)
                .fontSize(FS_MD)
                .backgroundColor('#33FFFFFF')
                .fontColor(T_TEXT_PRIMARY)
                .onClick((): void => {
                  this.onCancel();
                })
              Button(this.isEditing ? '保存' : '创建')
                .layoutWeight(1)
                .height(34)
                .fontSize(FS_MD)
                .backgroundColor(T_ACCENT)
                .fontColor(Color.White)
                .onClick((): void => {
                  this.doSubmit();
                })
            }
            .width('100%')
            .margin({ top: 4 })

            if (this.testStatus !== '') {
              Text(this.testStatus)
                .fontSize(FS_XS)
                .fontColor(this.testStatus === '连接成功' ? '#4ec9b0' : T_TEXT_MUTED)
                .width('100%')
            }
          }
          .width('100%')
          .padding(16)
        }
        .width('100%')
        .align(Alignment.TopStart)
        .constraintSize({ maxHeight: 560 })
        .scrollBar(BarState.Auto)
        // 高度自适应内容（弹窗矮时比例协调）；内容超 560vp 后 Scroll 内部滚动，
        // 保证展开高级区后底部按钮仍可通过滚动到达
      }
      .width('86%')
      .constraintSize({ maxWidth: 560, maxHeight: '88%' })
      .backgroundColor(this.dialogPanel)
      .backdropBlur(24)
      .borderRadius(RADIUS_LG)
      .border({ width: 1, color: T_BORDER_STRONG })
      .clip(true)
      // 标题栏拖拽偏移（相对居中位置）
      .translate({ x: this.dlgOffX, y: this.dlgOffY })
      .transition(TransitionEffect.scale({ x: 0.94, y: 0.94 })
        .combine(TransitionEffect.OPACITY)
        .animation({ duration: 230, curve: Curve.Friction }))
    }
    .width('100%')
    .height('100%')
    .alignContent(Alignment.Center)
  }
}
