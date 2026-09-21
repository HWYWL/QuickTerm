// SSH 密钥管理弹窗：生成、导入、查看指纹/公钥、装到服务器、改名、删除。
//
// 与「会话编辑」的分工：会话编辑里管的是"这台机器用哪把密钥"，这里管的是
// "我有哪些密钥"。所以从会话编辑点进来选中一把后会回填路径（onPick），
// 而这个弹窗自身不关心会话配置的其它字段。
//
// 「装到服务器」借已连接的会话执行一条 shell 命令（quickExecCommand），
// 而不是走 SFTP 写文件：authorized_keys 必须 600、.ssh 必须 700，
// 而 SFTP 通道没有 chmod 能力，走 shell 才能把权限一次设对。
// 命令结果通过 quick-exec 事件回到对应会话的终端里，用户能直接看到成败。
import { fileIo as fs, picker } from '@kit.CoreFileKit';
import { common } from '@kit.AbilityKit';
import { util } from '@kit.ArkTS';
import { BusinessError, pasteboard } from '@kit.BasicServicesKit';
import { promptAction } from '@kit.ArkUI';
import testNapi from 'libquick.so';
import { SshKeyEntry, SshKeyStore } from '../model/SshKey';
import {
  T_BG_PANEL, T_BG_ELEVATED, T_BORDER_SUBTLE, T_BORDER_STRONG, T_TEXT_PRIMARY,
  T_TEXT_SECONDARY, T_TEXT_MUTED, T_ACCENT, T_DANGER, T_SUCCESS, T_WARNING,
  T_BTN_SECONDARY, FONT_XS, FONT_S, FONT_M, RAD_XS, RAD_S, BTN_TYPE, SP_XS, SP_M, SP_L, SP_S, SP_XL } from '../model/Theme';
import { T_INPUT_BG } from '../model/Theme';
import { DialogShell } from './DialogShell';
import { INPUT_EDGE } from './InputEdge';

/** 「装到服务器」的目标：必须是已连接的会话 */
export interface SshTarget {
  sessionId: string;
  label: string;
}

/** OpenSSH 公钥：<算法> <base64> [comment]。装到服务器时只取前两段，
 *  comment 是用户可填的自由文本，拼进 shell 命令会带来引号注入风险。 */
function barePublicKey(pub: string): string {
  const parts = pub.trim().split(' ');
  return parts.length >= 2 ? parts[0] + ' ' + parts[1] : pub.trim();
}

/** 幂等安装：先查重再追加，重复点不会把同一把公钥写进去很多遍。
 *  用 $HOME 而非 ~，因为 exec 通道未必是交互式 shell，$HOME 一定会展开。 */
function installCommand(pub: string): string {
  const key = barePublicKey(pub);
  return 'mkdir -p "$HOME/.ssh"'
    + ' && chmod 700 "$HOME/.ssh"'
    + ' && touch "$HOME/.ssh/authorized_keys"'
    + ' && chmod 600 "$HOME/.ssh/authorized_keys"'
    + ' && (grep -qxF \'' + key + '\' "$HOME/.ssh/authorized_keys"'
    + ' || echo \'' + key + '\' >> "$HOME/.ssh/authorized_keys")'
    + ' && echo "[QuickTerm] 公钥已写入 authorized_keys"';
}

function fmtTime(ms: number): string {
  if (ms <= 0) {
    return '—';
  }
  const d = new Date(ms);
  const p = (n: number): string => (n < 10 ? '0' + n : '' + n);
  return d.getFullYear() + '-' + p(d.getMonth() + 1) + '-' + p(d.getDate())
    + ' ' + p(d.getHours()) + ':' + p(d.getMinutes());
}

@Component
export struct KeyManagerDialog {
  /** 当前会话已选的私钥路径，用于在列表里标出"正在用这把" */
  selectedPath: string = '';
  /** 是否显示「使用」按钮：从会话编辑进来才需要回填路径，独立入口下没有可回填的对象 */
  allowPick: boolean = true;
  /** 可安装目标（已连接的会话） */
  connected: SshTarget[] = [];
  onPick: (keyPath: string) => void = (): void => {};
  onClose: () => void = (): void => {};

  @StorageProp('dialogPanel') dialogPanel: string = T_BG_PANEL;
  @StorageProp('dialogOpacity') dialogOpacity: number = 100;

  @State keys: SshKeyEntry[] = [];

  // 生成表单
  @State genOpen: boolean = false;
  @State genName: string = '';
  @State genComment: string = '';
  @State genPass: string = '';
  @State genPass2: string = '';

  // 口令补输浮层：既用于"导入加密私钥"，也用于"老条目缺公钥时现算"
  @State promptOpen: boolean = false;
  @State promptTitle: string = '';
  @State promptHint: string = '';
  @State promptPass: string = '';
  @State promptError: string = '';
  private promptKey: SshKeyEntry | null = null;
  private promptPem: string = '';
  /** 补完公钥后接着做什么：'copy' | 'install' | '' */
  private promptNext: string = '';

  // 安装目标选择
  @State targetOpen: boolean = false;
  private targetKey: SshKeyEntry | null = null;

  // 改名
  @State renameOpen: boolean = false;
  @State renameText: string = '';
  private renameTarget: SshKeyEntry | null = null;


  aboutToAppear(): void {
    this.refresh();
  }

  private uiCtx(): common.UIAbilityContext {
    return this.getUIContext().getHostContext() as common.UIAbilityContext;
  }

  private refresh(): void {
    this.keys = SshKeyStore.load(this.uiCtx());
  }

  private toast(msg: string): void {
    this.getUIContext().getPromptAction().showToast({ message: msg });
  }

  // ── 行为 ──────────────────────────────────────────────────────────────────

  private doGenerate(): void {
    if (this.genPass !== this.genPass2) {
      this.toast('两次输入的口令不一致');
      return;
    }
    const res = SshKeyStore.generate(this.uiCtx(), this.genName.trim(), this.genPass,
      this.genComment.trim());
    if (res.entry === null) {
      this.toast(res.error);
      return;
    }
    this.refresh();
    this.genOpen = false;
    this.genName = '';
    this.genComment = '';
    this.genPass = '';
    this.genPass2 = '';
    this.toast('已生成 ed25519 密钥');
  }

  private async doImport(): Promise<void> {
    let plain = '';
    try {
      const pk = new picker.DocumentViewPicker(this.uiCtx());
      const uris = await pk.select(new picker.DocumentSelectOptions());
      if (uris.length === 0) {
        return; // 用户取消
      }
      const src = fs.openSync(uris[0], fs.OpenMode.READ_ONLY);
      try {
        const stat = fs.statSync(src.fd);
        const buf = new ArrayBuffer(stat.size);
        fs.readSync(src.fd, buf);
        plain = util.TextDecoder.create('utf-8').decodeToString(new Uint8Array(buf));
      } finally {
        fs.closeSync(src.fd);
      }
    } catch (e) {
      this.toast('私钥文件读取失败');
      return;
    }

    // 先按"无口令"试一次：明文密钥一步到位，加密密钥会在这里失败并提示需要口令
    const res = SshKeyStore.importPrivateKey(this.uiCtx(), plain, '', '导入的密钥');
    if (res.entry !== null) {
      this.refresh();
      this.toast('已导入密钥');
      return;
    }
    if (res.error.includes('口令')) {
      this.promptPem = plain;
      this.promptKey = null;
      this.promptNext = '';
      this.promptTitle = '输入私钥口令';
      this.promptHint = '这把私钥已加密，需要口令才能读取公钥信息';
      this.promptPass = '';
      this.promptError = '';
      this.promptOpen = true;
      return;
    }
    this.toast(res.error);
  }

  private isSelected(k: SshKeyEntry): boolean {
    return this.selectedPath.length > 0 && this.selectedPath.endsWith('/' + k.id);
  }

  private useKey(k: SshKeyEntry): void {
    this.onPick(SshKeyStore.pathOf(this.uiCtx(), k.id));
    this.onClose();
  }

  private copyPublic(k: SshKeyEntry): void {
    if (k.publicKey.length === 0) {
      // 老条目或当初没填口令：拿到公钥需要再解一次私钥
      this.openPromptForPublic(k, 'copy');
      return;
    }
    pasteboard.getSystemPasteboard()
      .setData(pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, k.publicKey));
    this.toast('公钥已复制');
  }

  private installToServer(k: SshKeyEntry): void {
    if (k.publicKey.length === 0) {
      this.openPromptForPublic(k, 'install');
      return;
    }
    if (this.connected.length === 0) {
      this.toast('没有已连接的主机，先连上一台再安装');
      return;
    }
    if (this.connected.length === 1) {
      this.doInstall(this.connected[0], k);
      return;
    }
    this.targetKey = k;
    this.targetOpen = true;
  }

  private doInstall(target: SshTarget, k: SshKeyEntry): void {
    testNapi.quickExecCommand(target.sessionId, installCommand(k.publicKey));
    this.targetOpen = false;
    this.toast('已向「' + target.label + '」下发安装命令，结果见该会话终端');
  }

  private openPromptForPublic(k: SshKeyEntry, next: string): void {
    this.promptPem = '';
    this.promptKey = k;
    this.promptNext = next;
    this.promptTitle = '输入私钥口令';
    this.promptHint = k.encrypted
      ? '这把私钥已加密，需要口令才能算出公钥'
      : '私钥需要重新解析一次以导出公钥';
    this.promptPass = '';
    this.promptError = '';
    this.promptOpen = true;
  }

  private submitPrompt(): void {
    const ctx = this.uiCtx();

    if (this.promptPem.length > 0) {
      const res = SshKeyStore.importPrivateKey(ctx, this.promptPem, this.promptPass, '导入的密钥');
      if (res.entry === null) {
        this.promptError = res.error;
        return;
      }
      this.refresh();
      this.closePrompt();
      this.toast('已导入密钥');
      return;
    }

    const k = this.promptKey;
    if (k === null) {
      this.closePrompt();
      return;
    }
    const res = SshKeyStore.ensurePublicKey(ctx, k, this.promptPass);
    if (res.entry === null) {
      this.promptError = res.error;
      return;
    }
    const next = this.promptNext;
    this.refresh();
    this.closePrompt();
    if (next === 'copy') {
      this.copyPublic(k);
    } else if (next === 'install') {
      this.installToServer(k);
    }
  }

  private closePrompt(): void {
    this.promptOpen = false;
    this.promptPass = '';
    this.promptError = '';
    this.promptKey = null;
    this.promptPem = '';
    this.promptNext = '';
  }

  private confirmRemove(k: SshKeyEntry): void {
    this.getUIContext().getPromptAction().showDialog({
      title: '删除密钥',
      message: '删除「' + k.name + '」？\n已经用这把密钥的会话将无法再连接。',
      buttons: [
        { text: '取消', color: T_TEXT_SECONDARY },
        { text: '删除', color: T_DANGER }
      ]
    }).then((res: promptAction.ShowDialogSuccessResponse): void => {
      if (res.index === 1) {
        SshKeyStore.remove(this.uiCtx(), k.id);
        this.refresh();
        this.toast('已删除');
      }
    }).catch((_e: BusinessError): void => {
    });
  }

  private doRename(): void {
    const k = this.renameTarget;
    if (k === null) {
      return;
    }
    SshKeyStore.rename(this.uiCtx(), k.id, this.renameText.trim());
    this.refresh();
    this.renameOpen = false;
  }

  // ── UI ───────────────────────────────────────────────────────────────────

  @Builder
  field(label: string, placeholder: string, value: string, onChange: (v: string) => void,
    password: boolean) {
    Column() {
      Text(label)
        .fontSize(FONT_XS)
        .fontColor(T_TEXT_SECONDARY)
        .width('100%')
      TextInput({ text: value, placeholder: placeholder })
        .type(password ? InputType.Password : InputType.Normal)
        .width('100%')
        .height(34)
        .margin({ top: SP_XS })
        .borderRadius(RAD_XS)
        .backgroundColor(T_INPUT_BG)
        .attributeModifier(INPUT_EDGE)
        .fontColor(T_TEXT_PRIMARY)
        .placeholderColor(T_TEXT_MUTED)
        .onChange((v: string): void => {
          onChange(v);
        })
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  smallBtn(label: string, color: string, action: () => void) {
    Text(label)
      .fontSize(FONT_XS)
      .fontColor(color)
      .backgroundColor(T_BTN_SECONDARY)
      .borderRadius(RAD_XS)
      .border({ width: 1, color: T_BORDER_SUBTLE })
      .padding({ left: 9, right: 9, top: 5, bottom: 5 })
      .margin({ right: SP_S, top: SP_S })
      .onClick((): void => {
        action();
      })
  }

  @Builder
  keyCard(k: SshKeyEntry) {
    Column() {
      Row() {
        Column() {
          Text(k.name)
            .fontSize(FONT_S)
            .fontColor(T_TEXT_PRIMARY)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')
          Text((k.algorithm.length > 0 ? k.algorithm : '未知算法')
            + ' · ' + (k.fingerprint.length > 0 ? k.fingerprint : '未解析')
            + ' · ' + fmtTime(k.createdAt))
            .fontSize(FONT_XS)
            .fontColor(T_TEXT_MUTED)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')
            .margin({ top: 2 })
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)

        if (this.isSelected(k)) {
          Text('使用中')
            .fontSize(FONT_XS)
            .fontColor('#000000')
            .backgroundColor(T_SUCCESS)
            .borderRadius(RAD_XS)
            .padding({ left: SP_S, right: SP_S, top: 2, bottom: 2 })
            .margin({ left: SP_S })
        }
        if (k.encrypted) {
          Text('有口令')
            .fontSize(FONT_XS)
            .fontColor(T_WARNING)
            .border({ width: 1, color: T_WARNING })
            .borderRadius(RAD_XS)
            .padding({ left: SP_S, right: SP_S, top: 2, bottom: 2 })
            .margin({ left: SP_S })
        }
      }
      .width('100%')

      Flex({ wrap: FlexWrap.Wrap }) {
        if (this.allowPick) {
          this.smallBtn('使用', T_ACCENT, (): void => {
            this.useKey(k);
          })
        }
        this.smallBtn('复制公钥', T_TEXT_SECONDARY, (): void => {
          this.copyPublic(k);
        })
        this.smallBtn('装到服务器', T_TEXT_SECONDARY, (): void => {
          this.installToServer(k);
        })
        this.smallBtn('重命名', T_TEXT_SECONDARY, (): void => {
          this.renameTarget = k;
          this.renameText = k.name;
          this.renameOpen = true;
        })
        this.smallBtn('删除', T_DANGER, (): void => {
          this.confirmRemove(k);
        })
      }
      .width('100%')
    }
    .width('100%')
    .padding(SP_M)
    .backgroundColor(T_BG_ELEVATED)
    .borderRadius(RAD_S)
    .border({ width: 1, color: T_BORDER_SUBTLE })
  }

  @Builder
  genForm() {
    Column({ space: SP_M }) {
      Text('生成新密钥')
        .fontSize(FONT_XS)
        .fontColor(T_TEXT_PRIMARY)
        .width('100%')
      this.field('备注名', '例如：github / 生产跳板机', this.genName, (v: string): void => {
        this.genName = v;
      }, false)
      this.field('公钥注释（可选）', '例如：user@laptop，会写进公钥尾部', this.genComment,
        (v: string): void => {
          this.genComment = v;
        }, false)
      Row({ space: SP_M }) {
        Column() {
          this.field('口令（可选）', '留空则不加密', this.genPass, (v: string): void => {
            this.genPass = v;
          }, true)
        }
        .layoutWeight(1)
        Column() {
          this.field('确认口令', '再输一次', this.genPass2, (v: string): void => {
            this.genPass2 = v;
          }, true)
        }
        .layoutWeight(1)
      }
      .width('100%')
      .alignItems(VerticalAlign.Top)

      Text('算法固定 ed25519。设置口令会用 OpenSSH 标准方式加密私钥，连接时需要输入。')
        .fontSize(FONT_XS)
        .fontColor(T_TEXT_MUTED)
        .width('100%')

      Row({ space: SP_M }) {
        Button('取消')
          .type(BTN_TYPE)
          .layoutWeight(1)
          .height(34)
          .fontSize(FONT_S)
          .backgroundColor('#33FFFFFF')
          .fontColor(T_TEXT_PRIMARY)
          .onClick((): void => {
            this.genOpen = false;
          })
        Button('生成')
          .type(BTN_TYPE)
          .layoutWeight(1)
          .height(34)
          .fontSize(FONT_S)
          .backgroundColor(T_ACCENT)
          .fontColor(Color.White)
          .onClick((): void => {
            this.doGenerate();
          })
      }
      .width('100%')
    }
    .width('100%')
    .padding(SP_M)
    .backgroundColor(T_BG_ELEVATED)
    .borderRadius(RAD_S)
    .border({ width: 1, color: T_BORDER_STRONG })
  }

  @Builder
  body() {
    Scroll() {
      Column({ space: SP_M }) {
        Text('密钥存放在应用沙箱内，私钥以密文保存、不落明文；连接时解密后直接交给 SSH 层。')
          .fontSize(FONT_XS)
          .fontColor(T_TEXT_MUTED)
          .width('100%')

        Row({ space: SP_M }) {
          Button('生成新密钥')
            .type(BTN_TYPE)
            .layoutWeight(1)
            .height(34)
            .fontSize(FONT_S)
            .backgroundColor(T_ACCENT)
            .fontColor(Color.White)
            .onClick((): void => {
              this.genOpen = !this.genOpen;
            })
          Button('导入私钥')
            .type(BTN_TYPE)
            .layoutWeight(1)
            .height(34)
            .fontSize(FONT_S)
            .backgroundColor('#33FFFFFF')
            .fontColor(T_TEXT_PRIMARY)
            .onClick((): void => {
              this.doImport();
            })
        }
        .width('100%')

        if (this.genOpen) {
          this.genForm()
        }

        if (this.keys.length === 0) {
          Text('还没有密钥。可以生成一把新的，或从文件管理器导入既有的私钥。')
            .fontSize(FONT_XS)
            .fontColor(T_TEXT_MUTED)
            .width('100%')
            .padding({ top: SP_XL, bottom: SP_XL })
            .textAlign(TextAlign.Center)
        } else {
          ForEach(this.keys, (k: SshKeyEntry): void => {
            this.keyCard(k);
          }, (k: SshKeyEntry): string => k.id)
        }
      }
      .width('100%')
      .padding(SP_L)
    }
    .width('100%')
    .align(Alignment.TopStart)
    .constraintSize({ maxHeight: 520 })
    .scrollBar(BarState.Auto)
    .layoutWeight(1)
  }

  @Builder
  promptLayer() {
    DialogShell({
      // 无标题栏：口令补输浮层靠"取消"退出
      title: '',
      panelWidth: 380,
      widthRatio: '80%',
      panelBase: this.dialogPanel,
      dialogOpacity: this.dialogOpacity,
      // 原实现蒙层不可点关闭
      maskClosable: false,
      content: (): void => {
        this.promptLayerBody();
      },
    })
  }

  @Builder
  promptLayerBody() {
      Column({ space: SP_M }) {
        Text(this.promptTitle)
          .fontSize(FONT_M)
          .fontColor(T_TEXT_PRIMARY)
          .width('100%')
        Text(this.promptHint)
          .fontSize(FONT_XS)
          .fontColor(T_TEXT_MUTED)
          .width('100%')
        this.field('口令', '密钥口令', this.promptPass, (v: string): void => {
          this.promptPass = v;
        }, true)
        if (this.promptError.length > 0) {
          Text(this.promptError)
            .fontSize(FONT_XS)
            .fontColor(T_DANGER)
            .width('100%')
        }
        Row({ space: SP_M }) {
          Button('取消')
            .type(BTN_TYPE)
            .layoutWeight(1)
            .height(34)
            .fontSize(FONT_S)
            .backgroundColor('#33FFFFFF')
            .fontColor(T_TEXT_PRIMARY)
            .onClick((): void => {
              this.closePrompt();
            })
          Button('确定')
            .type(BTN_TYPE)
            .layoutWeight(1)
            .height(34)
            .fontSize(FONT_S)
            .backgroundColor(T_ACCENT)
            .fontColor(Color.White)
            .onClick((): void => {
              this.submitPrompt();
            })
        }
        .width('100%')
      }
      .width('100%')
      .padding(SP_L)
  }

  @Builder
  targetLayer() {
    DialogShell({
      title: '',
      panelWidth: 380,
      widthRatio: '80%',
      panelBase: this.dialogPanel,
      dialogOpacity: this.dialogOpacity,
      maskClosable: false,
      content: (): void => {
        this.targetLayerBody();
      },
    })
  }

  @Builder
  targetLayerBody() {
      Column({ space: SP_M }) {
        Text('安装到哪台服务器')
          .fontSize(FONT_M)
          .fontColor(T_TEXT_PRIMARY)
          .width('100%')
        Text('公钥将追加到该主机 ~/.ssh/authorized_keys')
          .fontSize(FONT_XS)
          .fontColor(T_TEXT_MUTED)
          .width('100%')
        ForEach(this.connected, (t: SshTarget): void => {
          Text(t.label)
            .fontSize(FONT_S)
            .fontColor(T_TEXT_PRIMARY)
            .width('100%')
            .padding(SP_M)
            .backgroundColor(T_BG_ELEVATED)
            .borderRadius(RAD_XS)
            .border({ width: 1, color: T_BORDER_SUBTLE })
            .onClick((): void => {
              const k = this.targetKey;
              if (k !== null) {
                this.doInstall(t, k);
              }
            })
        }, (t: SshTarget): string => t.sessionId)
        Button('取消')
          .type(BTN_TYPE)
          .width('100%')
          .height(34)
          .fontSize(FONT_S)
          .backgroundColor('#33FFFFFF')
          .fontColor(T_TEXT_PRIMARY)
          .onClick((): void => {
            this.targetOpen = false;
          })
      }
      .width('100%')
      .padding(SP_L)
  }

  @Builder
  renameLayer() {
    DialogShell({
      title: '',
      panelWidth: 380,
      widthRatio: '80%',
      panelBase: this.dialogPanel,
      dialogOpacity: this.dialogOpacity,
      maskClosable: false,
      content: (): void => {
        this.renameLayerBody();
      },
    })
  }

  @Builder
  renameLayerBody() {
      Column({ space: SP_M }) {
        Text('重命名密钥')
          .fontSize(FONT_M)
          .fontColor(T_TEXT_PRIMARY)
          .width('100%')
        this.field('备注名', '例如：github', this.renameText, (v: string): void => {
          this.renameText = v;
        }, false)
        Row({ space: SP_M }) {
          Button('取消')
            .type(BTN_TYPE)
            .layoutWeight(1)
            .height(34)
            .fontSize(FONT_S)
            .backgroundColor('#33FFFFFF')
            .fontColor(T_TEXT_PRIMARY)
            .onClick((): void => {
              this.renameOpen = false;
            })
          Button('保存')
            .type(BTN_TYPE)
            .layoutWeight(1)
            .height(34)
            .fontSize(FONT_S)
            .backgroundColor(T_ACCENT)
            .fontColor(Color.White)
            .onClick((): void => {
              this.doRename();
            })
        }
        .width('100%')
      }
      .width('100%')
      .padding(SP_L)
  }

  build() {
    Stack() {
      DialogShell({
        title: 'SSH 密钥',
        panelWidth: 560,
        widthRatio: '86%',
        maxHeightRatio: '88%',
        panelBase: this.dialogPanel,
        // 标题栏拖动（原组件自持的 dlgOffX/dlgOffY + PanGesture 收进外壳）
        panelDraggable: true,
        dialogOpacity: this.dialogOpacity,
        onClose: (): void => {
          this.onClose();
        },
        content: (): void => {
          this.body();
        },
      })

      if (this.promptOpen) {
        this.promptLayer()
      }
      if (this.targetOpen) {
        this.targetLayer()
      }
      if (this.renameOpen) {
        this.renameLayer()
      }
    }
    .width('100%')
    .height('100%')
  }
}
