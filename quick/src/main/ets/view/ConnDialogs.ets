// 连接 / 认证相关弹窗（从 Index.ets 抽出）
// 这类弹窗由原生事件驱动，数据由父组件传入、动作走回调。
import { T_TEXT_SECONDARY, T_TEXT_MUTED, T_BTN_SECONDARY, T_ACCENT, T_BORDER_STRONG,
  T_BG_ELEVATED, FS_XS, FS_SM, FS_MD, RADIUS_SM, RADIUS_LG, T_DANGER } from '../model/Theme';
import { NyaHostKeyInfo, NyaSshAuthPrompt, NyaOtpPrompt, NyaOtpItem } from '../model/Types';

const COL_FG: string = '#c9d1d9';
const COL_PANEL: string = T_BG_ELEVATED;

@Component
export struct NyaHostKeyDialog {
  // 主机密钥信息（首次连接 / 密钥变更）
  info: NyaHostKeyInfo = {
    request_id: '', host: '', port: 22, key_type: '', fingerprint: '', is_key_changed: false,
  };
  @Link dialogOpacity: number;
  onSubmit: (trust: boolean) => void = (): void => {};

  private panelBlur(hex: string): string {
    const a = Math.round(Math.min(100, Math.max(0, this.dialogOpacity)) * 2.55)
      .toString(16).padStart(2, '0');
    return '#' + a + hex.substring(1);
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor('#000000E6')
        .transition(TransitionEffect.OPACITY.animation({ duration: 200, curve: Curve.EaseInOut }))
      Column({ space: 14 }) {
        Text(this.info.is_key_changed ? '主机密钥已变更' : '首次连接 · 验证主机密钥')
          .fontSize(FS_MD)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.info.is_key_changed ? '#FFD666' : COL_FG)
        Text(`${this.info.host}:${this.info.port}`)
          .fontSize(FS_SM)
          .fontColor(T_TEXT_SECONDARY)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(`${this.info.key_type}\n${this.info.fingerprint}`)
          .fontSize(FS_XS)
          .fontColor(T_TEXT_MUTED)
          .maxLines(6)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
          .textAlign(TextAlign.Center)
        Row({ space: 8 }) {
          Button('拒绝')
            .layoutWeight(1)
            .height(34)
            .fontSize(FS_SM)
            .backgroundColor(T_BTN_SECONDARY)
            .fontColor(COL_FG)
            .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
            .onClick((): void => {
              this.onSubmit(false);
            })
          Button('信任并继续')
            .layoutWeight(1)
            .height(34)
            .fontSize(FS_SM)
            .backgroundColor(T_ACCENT)
            .fontColor(Color.White)
            .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
            .onClick((): void => {
              this.onSubmit(true);
            })
        }
        .width('100%')
      }
      .width(340)
      .constraintSize({ maxWidth: '90%' })
      .padding(20)
      .backgroundColor(this.panelBlur(COL_PANEL))
      .backdropBlur(24)
      .borderRadius(RADIUS_LG)
      .border({ width: 1, color: T_BORDER_STRONG })
      .transition(TransitionEffect.scale({ x: 0.92, y: 0.92 })
        .combine(TransitionEffect.OPACITY)
        .animation({ duration: 230, curve: Curve.Friction }))
      .alignItems(HorizontalAlign.Center)
    }
    .width('100%')
    .height('100%')
  }

  // nyaterm SSH 认证弹窗（密码 / 密钥口令）
}


@Component
export struct NyaAuthDialog {
  prompt: NyaSshAuthPrompt = { request_id: '', connection_name: '', host: '', username: '', reason: '', prompt_kind: 'password', available_methods: [], current_auth_mode: 'password', attempt: 0, can_save: false, password_id: null };
  @Link input: string;
  @Link dialogOpacity: number;
  onSubmit: () => void = (): void => {};
  onCancel: () => void = (): void => {};

  private panelBlur(hex: string): string {
    const a = Math.round(Math.min(100, Math.max(0, this.dialogOpacity)) * 2.55)
      .toString(16).padStart(2, '0');
    return '#' + a + hex.substring(1);
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor('#000000E6')
        .transition(TransitionEffect.OPACITY.animation({ duration: 200, curve: Curve.EaseInOut }))
      Column({ space: 14 }) {
        Text('需要认证')
          .fontSize(FS_MD)
          .fontWeight(FontWeight.Medium)
          .fontColor(COL_FG)
        Text(`${this.prompt.username}@${this.prompt.host}`)
          .fontSize(FS_SM)
          .fontColor(T_TEXT_SECONDARY)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(this.prompt.reason)
          .fontSize(FS_XS)
          .fontColor(T_TEXT_MUTED)
          .maxLines(4)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
          .textAlign(TextAlign.Center)
        TextInput({ text: this.input, placeholder: this.prompt.prompt_kind === 'passphrase' ? '密钥口令' : '密码' })
          .width('100%')
          .height(38)
          .type(InputType.Password)
          .borderRadius(RADIUS_SM)
          .backgroundColor('#33FFFFFF')
          .fontColor(COL_FG)
          .placeholderColor(T_TEXT_MUTED)
          .onChange((v: string): void => {
            this.input = v;
          })
          .onSubmit((): void => {
            this.onSubmit();
          })
        Row({ space: 8 }) {
          Button('取消')
            .layoutWeight(1)
            .height(34)
            .fontSize(FS_SM)
            .backgroundColor(T_BTN_SECONDARY)
            .fontColor(COL_FG)
            .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
            .onClick((): void => {
              this.onCancel();
            })
          Button('确定')
            .layoutWeight(1)
            .height(34)
            .fontSize(FS_SM)
            .backgroundColor(T_ACCENT)
            .fontColor(Color.White)
            .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
            .onClick((): void => {
              this.onSubmit();
            })
        }
        .width('100%')
      }
      .width(340)
      .constraintSize({ maxWidth: '90%' })
      .padding(20)
      .backgroundColor(this.panelBlur(COL_PANEL))
      .backdropBlur(24)
      .borderRadius(RADIUS_LG)
      .border({ width: 1, color: T_BORDER_STRONG })
      .transition(TransitionEffect.scale({ x: 0.92, y: 0.92 })
        .combine(TransitionEffect.OPACITY)
        .animation({ duration: 230, curve: Curve.Friction }))
      .alignItems(HorizontalAlign.Center)
    }
    .width('100%')
    .height('100%')
  }
}


@Component
export struct NyaOtpDialog {
  prompt: NyaOtpPrompt = { requestId: '', connectionName: '', name: null, instructions: null, prompts: [] };
  @Link input: string;
  @Link dialogOpacity: number;
  onSubmit: () => void = (): void => {};
  onCancel: () => void = (): void => {};

  private panelBlur(hex: string): string {
    const a = Math.round(Math.min(100, Math.max(0, this.dialogOpacity)) * 2.55)
      .toString(16).padStart(2, '0');
    return '#' + a + hex.substring(1);
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor('#000000E6')
        .transition(TransitionEffect.OPACITY.animation({ duration: 200, curve: Curve.EaseInOut }))
      Column({ space: 14 }) {
        Text('两步验证')
          .fontSize(FS_MD)
          .fontWeight(FontWeight.Medium)
          .fontColor(COL_FG)
        Text(this.prompt.connectionName)
          .fontSize(FS_SM)
          .fontColor(T_TEXT_SECONDARY)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(this.prompt.instructions ?? this.prompt.prompts[0]?.prompt ?? '请输入动态口令')
          .fontSize(FS_XS)
          .fontColor(T_TEXT_MUTED)
          .maxLines(4)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
          .textAlign(TextAlign.Center)
        TextInput({ text: this.input, placeholder: '动态口令 / 验证码' })
          .width('100%')
          .height(38)
          .type(InputType.Password)
          .borderRadius(RADIUS_SM)
          .backgroundColor('#33FFFFFF')
          .fontColor(COL_FG)
          .placeholderColor(T_TEXT_MUTED)
          .onChange((v: string): void => {
            this.input = v;
          })
          .onSubmit((): void => {
            this.onSubmit();
          })
        Row({ space: 8 }) {
          Button('取消')
            .layoutWeight(1)
            .height(34)
            .fontSize(FS_SM)
            .backgroundColor(T_BTN_SECONDARY)
            .fontColor(COL_FG)
            .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
            .onClick((): void => {
              this.onCancel();
            })
          Button('确定')
            .layoutWeight(1)
            .height(34)
            .fontSize(FS_SM)
            .backgroundColor(T_ACCENT)
            .fontColor(Color.White)
            .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
            .onClick((): void => {
              this.onSubmit();
            })
        }
        .width('100%')
      }
      .width(340)
      .constraintSize({ maxWidth: '90%' })
      .padding(20)
      .backgroundColor(this.panelBlur(COL_PANEL))
      .backdropBlur(24)
      .borderRadius(RADIUS_LG)
      .border({ width: 1, color: T_BORDER_STRONG })
      .transition(TransitionEffect.scale({ x: 0.92, y: 0.92 })
        .combine(TransitionEffect.OPACITY)
        .animation({ duration: 230, curve: Curve.Friction }))
      .alignItems(HorizontalAlign.Center)
    }
    .width('100%')
    .height('100%')
  }
}


// keyboard-interactive MFA 验证码弹窗（对齐 meatshell MfaPrompt 弹窗）
@Component
export struct MfaDialog {
  @Prop mfaHost: string = '';
  @Prop mfaPrompt: string = '';
  @Link input: string;
  @Prop mfaEcho: boolean = false;
  @Link dialogOpacity: number;
  onSubmit: () => void = (): void => {};
  onCancel: () => void = (): void => {};

  private panelBlur(hex: string): string {
    const a = Math.round(Math.min(100, Math.max(0, this.dialogOpacity)) * 2.55)
      .toString(16).padStart(2, '0');
    return '#' + a + hex.substring(1);
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor('#000000E6')
        .transition(TransitionEffect.OPACITY.animation({ duration: 200, curve: Curve.EaseInOut }))
      Column({ space: 14 }) {
        Text('需要验证')
          .fontSize(FS_MD)
          .fontWeight(FontWeight.Medium)
          .fontColor(COL_FG)
        Text(this.mfaHost)
          .fontSize(FS_SM)
          .fontColor(T_TEXT_SECONDARY)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(this.mfaPrompt)
          .fontSize(FS_XS)
          .fontColor(T_TEXT_MUTED)
          .maxLines(4)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
          .textAlign(TextAlign.Center)
        TextInput({ text: this.input, placeholder: '验证码 / 动态口令' })
          .width('100%')
          .height(38)
          .type(this.mfaEcho ? InputType.Normal : InputType.Password)
          .borderRadius(RADIUS_SM)
          .backgroundColor('#33FFFFFF')
          .fontColor(COL_FG)
          .placeholderColor(T_TEXT_MUTED)
          .onChange((v: string): void => {
            this.input = v;
          })
          .onSubmit((): void => {
            this.onSubmit();
          })
        Row({ space: 8 }) {
          Button('取消')
            .layoutWeight(1)
            .height(34)
            .fontSize(FS_SM)
            .backgroundColor(T_BTN_SECONDARY)
            .fontColor(COL_FG)
            .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
            .onClick((): void => {
              this.onCancel();
            })
          Button('确定')
            .layoutWeight(1)
            .height(34)
            .fontSize(FS_SM)
            .backgroundColor(T_ACCENT)
            .fontColor(Color.White)
            .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
            .onClick((): void => {
              this.onSubmit();
            })
        }
        .width('100%')
      }
      .width(340)
      .constraintSize({ maxWidth: '90%' })
      .padding(20)
      .backgroundColor(this.panelBlur(COL_PANEL))
      .backdropBlur(24)
      .borderRadius(RADIUS_LG)
      .border({ width: 1, color: T_BORDER_STRONG })
      .transition(TransitionEffect.scale({ x: 0.92, y: 0.92 })
        .combine(TransitionEffect.OPACITY)
        .animation({ duration: 230, curve: Curve.Friction }))
      .alignItems(HorizontalAlign.Center)
    }
    .width('100%')
    .height('100%')
  }
}


// 连接中 / 连接失败弹窗（对齐 meatshell ConnectingDialog）
@Component
export struct ConnectingDialog {
  @Prop connecting: boolean = false;
  @Prop connectingName: string = '';
  @Prop failMsg: string = '';
  @Link dialogOpacity: number;
  onCancelConnect: () => void = (): void => {};
  onDismissFail: () => void = (): void => {};

  private panelBlur(hex: string): string {
    const a = Math.round(Math.min(100, Math.max(0, this.dialogOpacity)) * 2.55)
      .toString(16).padStart(2, '0');
    return '#' + a + hex.substring(1);
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor('#000000E6')
        .transition(TransitionEffect.OPACITY.animation({ duration: 200, curve: Curve.EaseInOut }))
      Column({ space: 14 }) {
        if (this.connecting) {
          LoadingProgress()
            .width(52)
            .height(52)
            .color(T_ACCENT)
          Text('正在连接 ' + this.connectingName)
            .fontSize(FS_MD)
            .fontColor(COL_FG)
          Text('最长等待 20 秒，超时将提示失败')
            .fontSize(FS_XS)
            .fontColor(T_TEXT_MUTED)
          Button('取消连接')
            .height(32)
            .fontSize(FS_SM)
            .backgroundColor(T_BTN_SECONDARY)
            .fontColor(COL_FG)
            .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
            .onClick((): void => {
              this.onCancelConnect();
            })
        } else {
          Text('✕')
            .fontSize(26)
            .fontColor(T_DANGER)
            .width(52)
            .height(52)
            .textAlign(TextAlign.Center)
            .borderRadius(26)
            .backgroundColor('#33FF5555')
          Text('连接失败')
            .fontSize(FS_MD)
            .fontWeight(FontWeight.Medium)
            .fontColor(COL_FG)
          Text(this.failMsg)
            .fontSize(FS_SM)
            .fontColor(T_TEXT_SECONDARY)
            .maxLines(3)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')
            .textAlign(TextAlign.Center)
          Button('确定')
            .width(120)
            .height(34)
            .fontSize(FS_SM)
            .backgroundColor(T_BTN_SECONDARY)
            .fontColor(COL_FG)
            .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
            .onClick((): void => {
              this.onDismissFail();
            })
        }
      }
      .width(340)
      .constraintSize({ maxWidth: '90%' })
      .padding(20)
      .backgroundColor(this.panelBlur(COL_PANEL))
      .backdropBlur(24)
      .borderRadius(RADIUS_LG)
      .border({ width: 1, color: T_BORDER_STRONG })
      .transition(TransitionEffect.scale({ x: 0.92, y: 0.92 })
        .combine(TransitionEffect.OPACITY)
        .animation({ duration: 230, curve: Curve.Friction }))
      .alignItems(HorizontalAlign.Center)
    }
    .width('100%')
    .height('100%')
  }
}
