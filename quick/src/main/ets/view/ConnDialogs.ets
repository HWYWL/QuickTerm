// 连接 / 认证相关弹窗（从 Index.ets 抽出）
// 这类弹窗由原生事件驱动，数据由父组件传入、动作走回调。
import { T_TEXT_SECONDARY, T_TEXT_MUTED, T_BTN_SECONDARY, T_ACCENT,
  T_BG_ELEVATED, FONT_XS, FONT_S, RAD_XS, BTN_TYPE, T_DANGER, SP_S, SP_XL, SP_L } from '../model/Theme';
// 颜色别名一律以别名导入 token（export let + 实时绑定），随外观主题切换
import { T_TEXT_PRIMARY as COL_FG, T_BG_ELEVATED as COL_PANEL } from '../model/Theme';
import { T_INPUT_BG } from '../model/Theme';
import { QuickHostKeyInfo, QuickSshAuthPrompt, QuickOtpPrompt } from '../model/Types';
import { DialogShell } from './DialogShell';
import { INPUT_EDGE } from './InputEdge';

@Component
export struct QuickHostKeyDialog {
  // 主机密钥信息（首次连接 / 密钥变更）
  info: QuickHostKeyInfo = {
    request_id: '', host: '', port: 22, key_type: '', fingerprint: '', is_key_changed: false,
  };
  @Link dialogOpacity: number;
  onSubmit: (trust: boolean) => void = (): void => {};

  build() {
    DialogShell({
      // 无标题栏：这类弹窗没有独立关闭按钮，走各自的取消 / 确定回调
      title: '',
      panelWidth: 340,
      widthRatio: '90%',
      panelBase: COL_PANEL,
      dialogOpacity: this.dialogOpacity,
      // 原实现蒙层不可点关闭（避免误关认证 / 连接流程），保持原行为
      maskClosable: false,
      content: (): void => {
        this.body();
      },
    })
  }

  @Builder
  body() {
    Column({ space: SP_L }) {
        Text(this.info.is_key_changed ? '主机密钥已变更' : '首次连接 · 验证主机密钥')
          .fontSize(FONT_S)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.info.is_key_changed ? '#FFD666' : COL_FG)
        Text(`${this.info.host}:${this.info.port}`)
          .fontSize(FONT_XS)
          .fontColor(T_TEXT_SECONDARY)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(`${this.info.key_type}\n${this.info.fingerprint}`)
          .fontSize(FONT_XS)
          .fontColor(T_TEXT_MUTED)
          .maxLines(6)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
          .textAlign(TextAlign.Center)
        Row({ space: SP_S }) {
          Button('拒绝')
            .type(BTN_TYPE)
            .layoutWeight(1)
            .height(34)
            .fontSize(FONT_XS)
            .backgroundColor(T_BTN_SECONDARY)
            .fontColor(COL_FG)
            .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
            .onClick((): void => {
              this.onSubmit(false);
            })
          Button('信任并继续')
            .type(BTN_TYPE)
            .layoutWeight(1)
            .height(34)
            .fontSize(FONT_XS)
            .backgroundColor(T_ACCENT)
            .fontColor(Color.White)
            .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
            .onClick((): void => {
              this.onSubmit(true);
            })
        }
        .width('100%')
      }
      .width('100%')
      .padding(SP_XL)
      .alignItems(HorizontalAlign.Center)
  }

  // quickterm SSH 认证弹窗（密码 / 密钥口令）
}


@Component
export struct QuickAuthDialog {
  prompt: QuickSshAuthPrompt = { request_id: '', connection_name: '', host: '', username: '', reason: '', prompt_kind: 'password', available_methods: [], current_auth_mode: 'password', attempt: 0, can_save: false, password_id: null };
  @Link input: string;
  @Link dialogOpacity: number;
  onSubmit: () => void = (): void => {};
  onCancel: () => void = (): void => {};

  build() {
    DialogShell({
      // 无标题栏：这类弹窗没有独立关闭按钮，走各自的取消 / 确定回调
      title: '',
      panelWidth: 340,
      widthRatio: '90%',
      panelBase: COL_PANEL,
      dialogOpacity: this.dialogOpacity,
      // 原实现蒙层不可点关闭（避免误关认证 / 连接流程），保持原行为
      maskClosable: false,
      content: (): void => {
        this.body();
      },
    })
  }

  @Builder
  body() {
    Column({ space: SP_L }) {
        Text('需要认证')
          .fontSize(FONT_S)
          .fontWeight(FontWeight.Medium)
          .fontColor(COL_FG)
        Text(`${this.prompt.username}@${this.prompt.host}`)
          .fontSize(FONT_XS)
          .fontColor(T_TEXT_SECONDARY)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(this.prompt.reason)
          .fontSize(FONT_XS)
          .fontColor(T_TEXT_MUTED)
          .maxLines(4)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
          .textAlign(TextAlign.Center)
        TextInput({ text: this.input, placeholder: this.prompt.prompt_kind === 'passphrase' ? '密钥口令' : '密码' })
          .width('100%')
          .height(38)
          .type(InputType.Password)
          .borderRadius(RAD_XS)
          .backgroundColor(T_INPUT_BG)
          .attributeModifier(INPUT_EDGE)
          .fontColor(COL_FG)
          .placeholderColor(T_TEXT_MUTED)
          .onChange((v: string): void => {
            this.input = v;
          })
          .onSubmit((): void => {
            this.onSubmit();
          })
        Row({ space: SP_S }) {
          Button('取消')
            .type(BTN_TYPE)
            .layoutWeight(1)
            .height(34)
            .fontSize(FONT_XS)
            .backgroundColor(T_BTN_SECONDARY)
            .fontColor(COL_FG)
            .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
            .onClick((): void => {
              this.onCancel();
            })
          Button('确定')
            .type(BTN_TYPE)
            .layoutWeight(1)
            .height(34)
            .fontSize(FONT_XS)
            .backgroundColor(T_ACCENT)
            .fontColor(Color.White)
            .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
            .onClick((): void => {
              this.onSubmit();
            })
        }
        .width('100%')
      }
      .width('100%')
      .padding(SP_XL)
      .alignItems(HorizontalAlign.Center)
  }
}


@Component
export struct QuickOtpDialog {
  prompt: QuickOtpPrompt = { requestId: '', connectionName: '', name: null, instructions: null, prompts: [] };
  @Link input: string;
  @Link dialogOpacity: number;
  onSubmit: () => void = (): void => {};
  onCancel: () => void = (): void => {};

  build() {
    DialogShell({
      // 无标题栏：这类弹窗没有独立关闭按钮，走各自的取消 / 确定回调
      title: '',
      panelWidth: 340,
      widthRatio: '90%',
      panelBase: COL_PANEL,
      dialogOpacity: this.dialogOpacity,
      // 原实现蒙层不可点关闭（避免误关认证 / 连接流程），保持原行为
      maskClosable: false,
      content: (): void => {
        this.body();
      },
    })
  }

  @Builder
  body() {
    Column({ space: SP_L }) {
        Text('两步验证')
          .fontSize(FONT_S)
          .fontWeight(FontWeight.Medium)
          .fontColor(COL_FG)
        Text(this.prompt.connectionName)
          .fontSize(FONT_XS)
          .fontColor(T_TEXT_SECONDARY)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(this.prompt.instructions ?? this.prompt.prompts[0]?.prompt ?? '请输入动态口令')
          .fontSize(FONT_XS)
          .fontColor(T_TEXT_MUTED)
          .maxLines(4)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
          .textAlign(TextAlign.Center)
        TextInput({ text: this.input, placeholder: '动态口令 / 验证码' })
          .width('100%')
          .height(38)
          .type(InputType.Password)
          .borderRadius(RAD_XS)
          .backgroundColor(T_INPUT_BG)
          .attributeModifier(INPUT_EDGE)
          .fontColor(COL_FG)
          .placeholderColor(T_TEXT_MUTED)
          .onChange((v: string): void => {
            this.input = v;
          })
          .onSubmit((): void => {
            this.onSubmit();
          })
        Row({ space: SP_S }) {
          Button('取消')
            .type(BTN_TYPE)
            .layoutWeight(1)
            .height(34)
            .fontSize(FONT_XS)
            .backgroundColor(T_BTN_SECONDARY)
            .fontColor(COL_FG)
            .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
            .onClick((): void => {
              this.onCancel();
            })
          Button('确定')
            .type(BTN_TYPE)
            .layoutWeight(1)
            .height(34)
            .fontSize(FONT_XS)
            .backgroundColor(T_ACCENT)
            .fontColor(Color.White)
            .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
            .onClick((): void => {
              this.onSubmit();
            })
        }
        .width('100%')
      }
      .width('100%')
      .padding(SP_XL)
      .alignItems(HorizontalAlign.Center)
  }
}


// keyboard-interactive MFA 验证码弹窗
@Component
export struct MfaDialog {
  @Prop mfaHost: string = '';
  @Prop mfaPrompt: string = '';
  @Link input: string;
  @Prop mfaEcho: boolean = false;
  @Link dialogOpacity: number;
  onSubmit: () => void = (): void => {};
  onCancel: () => void = (): void => {};

  build() {
    DialogShell({
      // 无标题栏：这类弹窗没有独立关闭按钮，走各自的取消 / 确定回调
      title: '',
      panelWidth: 340,
      widthRatio: '90%',
      panelBase: COL_PANEL,
      dialogOpacity: this.dialogOpacity,
      // 原实现蒙层不可点关闭（避免误关认证 / 连接流程），保持原行为
      maskClosable: false,
      content: (): void => {
        this.body();
      },
    })
  }

  @Builder
  body() {
    Column({ space: SP_L }) {
        Text('需要验证')
          .fontSize(FONT_S)
          .fontWeight(FontWeight.Medium)
          .fontColor(COL_FG)
        Text(this.mfaHost)
          .fontSize(FONT_XS)
          .fontColor(T_TEXT_SECONDARY)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(this.mfaPrompt)
          .fontSize(FONT_XS)
          .fontColor(T_TEXT_MUTED)
          .maxLines(4)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
          .textAlign(TextAlign.Center)
        TextInput({ text: this.input, placeholder: '验证码 / 动态口令' })
          .width('100%')
          .height(38)
          .type(this.mfaEcho ? InputType.Normal : InputType.Password)
          .borderRadius(RAD_XS)
          .backgroundColor(T_INPUT_BG)
          .attributeModifier(INPUT_EDGE)
          .fontColor(COL_FG)
          .placeholderColor(T_TEXT_MUTED)
          .onChange((v: string): void => {
            this.input = v;
          })
          .onSubmit((): void => {
            this.onSubmit();
          })
        Row({ space: SP_S }) {
          Button('取消')
            .type(BTN_TYPE)
            .layoutWeight(1)
            .height(34)
            .fontSize(FONT_XS)
            .backgroundColor(T_BTN_SECONDARY)
            .fontColor(COL_FG)
            .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
            .onClick((): void => {
              this.onCancel();
            })
          Button('确定')
            .type(BTN_TYPE)
            .layoutWeight(1)
            .height(34)
            .fontSize(FONT_XS)
            .backgroundColor(T_ACCENT)
            .fontColor(Color.White)
            .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
            .onClick((): void => {
              this.onSubmit();
            })
        }
        .width('100%')
      }
      .width('100%')
      .padding(SP_XL)
      .alignItems(HorizontalAlign.Center)
  }
}


// 连接中 / 连接失败弹窗
@Component
export struct ConnectingDialog {
  @Prop connecting: boolean = false;
  @Prop connectingName: string = '';
  @Prop failMsg: string = '';
  @Link dialogOpacity: number;
  onCancelConnect: () => void = (): void => {};
  onDismissFail: () => void = (): void => {};

  build() {
    DialogShell({
      // 无标题栏：这类弹窗没有独立关闭按钮，走各自的取消 / 确定回调
      title: '',
      panelWidth: 340,
      widthRatio: '90%',
      panelBase: COL_PANEL,
      dialogOpacity: this.dialogOpacity,
      // 原实现蒙层不可点关闭（避免误关认证 / 连接流程），保持原行为
      maskClosable: false,
      content: (): void => {
        this.body();
      },
    })
  }

  @Builder
  body() {
    Column({ space: SP_L }) {
        if (this.connecting) {
          LoadingProgress()
            .width(52)
            .height(52)
            .color(T_ACCENT)
          Text('正在连接 ' + this.connectingName)
            .fontSize(FONT_S)
            .fontColor(COL_FG)
          Text('最长等待 20 秒，超时将提示失败')
            .fontSize(FONT_XS)
            .fontColor(T_TEXT_MUTED)
          Button('取消连接')
            .type(BTN_TYPE)
            .height(32)
            .fontSize(FONT_XS)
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
            .fontSize(FONT_S)
            .fontWeight(FontWeight.Medium)
            .fontColor(COL_FG)
          Text(this.failMsg)
            .fontSize(FONT_XS)
            .fontColor(T_TEXT_SECONDARY)
            .maxLines(3)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')
            .textAlign(TextAlign.Center)
          Button('确定')
            .type(BTN_TYPE)
            .width(120)
            .height(34)
            .fontSize(FONT_XS)
            .backgroundColor(T_BTN_SECONDARY)
            .fontColor(COL_FG)
            .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
            .onClick((): void => {
              this.onDismissFail();
            })
        }
      }
      .width('100%')
      .padding(SP_XL)
      .alignItems(HorizontalAlign.Center)
  }
}
