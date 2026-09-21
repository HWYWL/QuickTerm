// 设置 → AI 助手 面板。
// 提供：总开关、服务商（多 provider，OpenAI 兼容端点）、模型管理、API Key（本机密钥
// 加密落盘）、终端动作 prompt（对齐 Rust 侧 terminal_ai_actions）、请求参数、
// 连通性测试与问答历史。
// 说明：鸿蒙端 AI 由 ArkTS 直连 HTTP 接口实现，不依赖 Rust 侧 core/ai（未参与编译）。
import { common } from '@kit.AbilityKit';
import { T_BG_ELEVATED, T_BG_PANEL, T_BG_ACTIVE, T_BORDER_SUBTLE, T_BORDER_STRONG,
  T_TEXT_PRIMARY, T_TEXT_SECONDARY, T_TEXT_MUTED, T_ACCENT, T_SUCCESS, T_DANGER,
  FONT_XS, FONT_S, RAD_XS, RAD_S, SP_XS, SP_M, SP_S, SP_L, SP_XL } from '../model/Theme';
import {
  AiCustomAction, AiHistoryEntry, AiModelItem, AiProviderProfile, AiSettings,
  aiModelIdFor, defaultAiActions, findAiModel, findAiProfile,
} from '../model/ai/AiTypes';
import { AiStore } from '../model/ai/AiStore';
import { AiClient } from '../model/ai/AiClient';

// 颜色别名一律以别名导入 token（export let + 实时绑定），随外观主题切换
import { T_TEXT_PRIMARY as COL_FG, T_TEXT_MUTED as COL_FG_DIM,
  T_TEXT_SECONDARY as COL_FG_SECONDARY, T_ACCENT as COL_ACCENT,
  T_SUCCESS as COL_GREEN, T_DANGER as COL_RED,
  T_BORDER_SUBTLE as COL_BORDER, T_BORDER_STRONG as COL_BORDER_STRONG } from '../model/Theme';
import { INPUT_EDGE } from './InputEdge';

const CTX_MIN: number = 20;
const CTX_MAX: number = 2000;
const TIMEOUT_MIN: number = 10;
const TIMEOUT_MAX: number = 300;

function fmtTime(ms: number): string {
  if (ms <= 0) {
    return '从未';
  }
  const d = new Date(ms);
  const pad = (n: number): string => n < 10 ? '0' + n : '' + n;
  return `${pad(d.getMonth() + 1)}-${pad(d.getDate())} ${pad(d.getHours())}:${pad(d.getMinutes())}`;
}

@Component
export struct AiPanel {
  @State aiEnabled: boolean = false;
  @State activeProfileId: string = '';
  @State defaultModelId: string = '';
  @State profiles: AiProviderProfile[] = [];
  @State models: AiModelItem[] = [];
  @State actions: AiCustomAction[] = [];
  @State systemPrompt: string = '';
  @State ctxLinesText: string = '200';
  @State timeoutText: string = '60';
  // 命令执行（工具调用）相关
  @State execToolEnabled: boolean = true;
  @State execConfirm: boolean = true;
  @State screenContext: boolean = false;
  @State busy: boolean = false;
  @State message: string = '';
  @State messageOk: boolean = true;
  @State history: AiHistoryEntry[] = [];
  @State newProfileName: string = '';
  @State newModelName: string = '';
  @State newActionName: string = '';
  // 界面折叠态：新增服务商输入 / 动作提示词展开 / 问答历史展开 / 服务商下拉
  @State addingProfile: boolean = false;
  @State actionEditId: string = '';
  @State historyExpanded: boolean = false;
  @State profilePickerOpen: boolean = false;

  private settings: AiSettings = new AiSettings();

  aboutToAppear(): void {
    const ctx = this.ctx();
    if (ctx === null) {
      return;
    }
    this.settings = AiStore.loadSettings(ctx);
    this.aiEnabled = this.settings.enabled;
    this.activeProfileId = this.settings.activeProfileId;
    this.defaultModelId = this.settings.defaultModelId;
    this.profiles = this.settings.profiles;
    this.models = this.settings.models;
    this.actions = this.settings.actions;
    this.systemPrompt = this.settings.systemPrompt;
    this.ctxLinesText = String(this.settings.contextLineLimit);
    this.timeoutText = String(Math.round(this.settings.timeoutMs / 1000));
    this.execToolEnabled = this.settings.execToolEnabled;
    this.execConfirm = this.settings.execConfirm;
    this.screenContext = this.settings.screenContext;
    this.history = AiStore.loadHistory(ctx);
    this.ensureSelection();
  }

  // ── 基础设施 ────────────────────────────────────────────────────────
  private ctx(): common.Context | null {
    const c = this.getUIContext().getHostContext();
    return c === undefined ? null : c as common.Context;
  }

  private save(): void {
    const ctx = this.ctx();
    if (ctx !== null) {
      AiStore.saveSettings(ctx, this.settings);
    }
  }

  private ok(msg: string): void {
    this.message = msg;
    this.messageOk = true;
  }

  private fail(msg: string): void {
    this.message = msg;
    this.messageOk = false;
  }

  // 把 @State 状态写回 settings 并落盘
  private sync(): void {
    this.settings.enabled = this.aiEnabled;
    this.settings.activeProfileId = this.activeProfileId;
    this.settings.defaultModelId = this.defaultModelId;
    this.settings.systemPrompt = this.systemPrompt;
    this.settings.profiles = this.profiles;
    this.settings.models = this.models;
    this.settings.actions = this.actions;
    this.settings.execToolEnabled = this.execToolEnabled;
    this.settings.execConfirm = this.execConfirm;
    this.settings.screenContext = this.screenContext;
    this.save();
  }

  // 数组重新赋值以触发刷新（@State 不深度观测数组元素属性）
  private touchProfiles(): void {
    this.profiles = this.profiles.slice();
  }

  private touchActions(): void {
    this.actions = this.actions.slice();
  }

  private modelsOf(profileId: string): AiModelItem[] {
    const out: AiModelItem[] = [];
    for (const m of this.models) {
      if (m.profileId === profileId) {
        out.push(m);
      }
    }
    return out;
  }

  // 当前选中服务商（0 或 1 个元素，供 ForEach 渲染编辑卡）
  private activeProfiles(): AiProviderProfile[] {
    const p = findAiProfile(this.settings, this.activeProfileId);
    return p === null ? [] : [p];
  }

  private activeProfileName(): string {
    const p = findAiProfile(this.settings, this.activeProfileId);
    if (p === null) {
      return '未选择';
    }
    return p.name.length > 0 ? p.name : p.id;
  }

  private toast(msg: string): void {
    this.getUIContext().getPromptAction().showToast({ message: msg });
  }

  // 保证 activeProfileId / defaultModelId 指向存在的对象
  private ensureSelection(): void {
    if (findAiProfile(this.settings, this.activeProfileId) === null) {
      this.activeProfileId = this.profiles.length > 0 ? this.profiles[0].id : '';
    }
    const model = findAiModel(this.settings, this.defaultModelId);
    if (model === null || model.profileId !== this.activeProfileId) {
      const list = this.modelsOf(this.activeProfileId);
      this.defaultModelId = list.length > 0 ? list[0].id : '';
    }
    this.sync();
  }

  private pickProfile(id: string): void {
    this.activeProfileId = id;
    const m = findAiModel(this.settings, this.defaultModelId);
    if (m === null || m.profileId !== id) {
      const list = this.modelsOf(id);
      this.defaultModelId = list.length > 0 ? list[0].id : '';
    }
    this.sync();
  }

  private pickModel(id: string): void {
    this.defaultModelId = id;
    const m = findAiModel(this.settings, id);
    if (m !== null) {
      this.activeProfileId = m.profileId;
    }
    this.sync();
  }

  // ── 服务商 ──────────────────────────────────────────────────────────
  private addProfile(): void {
    const name = this.newProfileName.trim();
    if (name.length === 0) {
      this.fail('请填写服务商名称');
      return;
    }
    const p: AiProviderProfile = {
      id: 'custom-' + Date.now(), name: name,
      baseUrl: 'https://', apiKey: '', enabled: true,
    };
    this.profiles = this.profiles.concat([p]);
    this.newProfileName = '';
    this.activeProfileId = p.id;
    this.defaultModelId = '';
    this.sync();
    this.ok('已新增服务商「' + name + '」，请填写接口地址与 API Key');
  }

  private removeProfile(id: string): void {
    this.profiles = this.profiles.filter((p: AiProviderProfile): boolean => p.id !== id);
    this.models = this.models.filter((m: AiModelItem): boolean => m.profileId !== id);
    if (this.activeProfileId === id) {
      this.activeProfileId = this.profiles.length > 0 ? this.profiles[0].id : '';
    }
    this.ensureSelection();
    this.ok('已删除该服务商及其模型');
  }

  // ── 模型 ────────────────────────────────────────────────────────────
  private addModel(): void {
    const name = this.newModelName.trim();
    if (name.length === 0) {
      this.fail('请填写模型名称');
      return;
    }
    if (this.activeProfileId.length === 0) {
      this.fail('请先选择服务商');
      return;
    }
    const id = aiModelIdFor(this.activeProfileId, name);
    for (const m of this.models) {
      if (m.id === id) {
        this.fail('该模型已存在');
        return;
      }
    }
    const item: AiModelItem = { id: id, profileId: this.activeProfileId, name: name };
    this.models = this.models.concat([item]);
    this.newModelName = '';
    if (this.defaultModelId.length === 0) {
      this.defaultModelId = id;
    }
    this.sync();
    this.ok('已新增模型 ' + name);
  }

  private removeModel(id: string): void {
    this.models = this.models.filter((m: AiModelItem): boolean => m.id !== id);
    if (this.defaultModelId === id) {
      const list = this.modelsOf(this.activeProfileId);
      this.defaultModelId = list.length > 0 ? list[0].id : '';
    }
    this.sync();
  }

  // ── 终端动作 ────────────────────────────────────────────────────────
  private addAction(): void {
    const name = this.newActionName.trim();
    if (name.length === 0) {
      this.fail('请填写动作名称');
      return;
    }
    const a: AiCustomAction = {
      id: 'custom-action-' + Date.now(), name: name,
      prompt: '请根据终端中选中的内容处理：', enabled: true,
    };
    this.actions = this.actions.concat([a]);
    this.newActionName = '';
    this.sync();
    this.ok('已新增动作「' + name + '」');
  }

  private removeAction(id: string): void {
    this.actions = this.actions.filter((a: AiCustomAction): boolean => a.id !== id);
    this.sync();
  }

  private resetActions(): void {
    this.actions = defaultAiActions();
    this.sync();
    this.ok('已恢复内置动作');
  }

  // ── 连通性测试 ──────────────────────────────────────────────────────
  private async test(): Promise<void> {
    if (!this.aiEnabled) {
      this.fail('请先开启 AI 助手');
      this.toast('请先开启 AI 助手');
      return;
    }
    this.busy = true;
    this.message = '';
    try {
      const r = await AiClient.testConnection(this.settings);
      if (r.ok) {
        this.ok('连接成功（' + r.model + '）');
      } else {
        this.fail(r.error);
      }
    } catch (e) {
      this.fail((e as Error).message);
    } finally {
      this.busy = false;
    }
    // 除了顶部固定反馈条，再弹一次 toast，点完按钮立刻能看到结果
    this.toast(this.message);
  }

  // ── UI 片段 ─────────────────────────────────────────────────────────
  @Builder
  sectionTitle(title: string, desc: string) {
    Column() {
      Text(title)
        .fontSize(FONT_S)
        .fontColor(COL_FG)
      if (desc.length > 0) {
        Text(desc)
          .fontSize(FONT_XS)
          .fontColor(COL_FG_DIM)
          .margin({ top: 3 })
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  textField(label: string, value: string, placeholder: string, isPwd: boolean, onChange: (v: string) => void) {
    Column({ space: SP_XS }) {
      Text(label)
        .fontSize(FONT_XS)
        .fontColor(COL_FG_DIM)
      TextInput({ text: value, placeholder: placeholder })
        .type(isPwd ? InputType.Password : InputType.Normal)
        .height(32)
        .fontSize(FONT_XS)
        .borderRadius(RAD_XS)
        .backgroundColor(T_BG_ELEVATED)
        .attributeModifier(INPUT_EDGE)
        .fontColor(COL_FG)
        .placeholderColor(COL_FG_DIM)
        .onChange(onChange)
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  switchRow(label: string, desc: string, isOn: boolean, onChange: (v: boolean) => void) {
    Row() {
      Column({ space: 2 }) {
        Text(label)
          .fontSize(FONT_XS)
          .fontColor(COL_FG)
        if (desc.length > 0) {
          Text(desc)
            .fontSize(FONT_XS)
            .fontColor(COL_FG_DIM)
        }
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
      Toggle({ type: ToggleType.Switch, isOn: isOn })
        .selectedColor(COL_ACCENT)
        .onChange(onChange)
    }
    .width('100%')
    .alignItems(VerticalAlign.Center)
  }

  @Builder
  actionButton(label: string, usable: boolean, onTap: () => void) {
    Text(label)
      .fontSize(FONT_XS)
      .fontColor(usable ? Color.White : T_TEXT_MUTED)
      .height(30)
      .padding({ left: SP_L, right: SP_L })
      .borderRadius(RAD_XS)
      .backgroundColor(usable ? COL_ACCENT : T_BG_ELEVATED)
      .onClick((): void => {
        if (usable) {
          onTap();
        }
      })
  }

  // ── 区块 ────────────────────────────────────────────────────────────

  @Builder
  providerSection() {
    Column({ space: SP_M }) {
      this.sectionTitle('服务商', '下拉选择要编辑与使用的服务商；支持任意 OpenAI 兼容接口（/chat/completions）。')
      if (this.profiles.length === 0) {
        Text('暂无服务商，点下方「新增服务商」创建一个。')
          .fontSize(FONT_XS)
          .fontColor(COL_FG_DIM)
      } else {
        // 服务商选择：自绘下拉。系统 Select 的弹层在组件刷新时会被收起（表现为「点开就
        // 消失」），配色也由系统决定；这里改成内嵌列表，展开态存在本组件内，样式完全可控。
        Row({ space: SP_M }) {
          Column() {
            Row({ space: SP_S }) {
              Text(this.activeProfileName())
                .fontSize(FONT_XS)
                .fontColor(COL_FG)
                .layoutWeight(1)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
              Text(this.profilePickerOpen ? '▲' : '▼')
                .fontSize(FONT_XS)
                .fontColor(COL_FG_DIM)
            }
            .width('100%')
            .height(32)
            .padding({ left: SP_M, right: SP_M })
            .borderRadius(RAD_XS)
            .backgroundColor(T_BG_ELEVATED)
            .border({ width: 1, color: this.profilePickerOpen ? COL_ACCENT : COL_BORDER_STRONG })
            .alignItems(VerticalAlign.Center)
            .onClick((): void => {
              this.profilePickerOpen = !this.profilePickerOpen;
            })

            if (this.profilePickerOpen) {
              Scroll() {
                Column() {
                  ForEach(this.profiles, (p: AiProviderProfile) => {
                    Row({ space: SP_S }) {
                      Text(p.name.length > 0 ? p.name : p.id)
                        .fontSize(FONT_XS)
                        .fontColor(p.id === this.activeProfileId ? COL_ACCENT : COL_FG)
                        .layoutWeight(1)
                        .maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                      if (p.id === this.activeProfileId) {
                        Text('使用中')
                          .fontSize(FONT_XS)
                          .fontColor(COL_ACCENT)
                      }
                    }
                    .width('100%')
                    .height(34)
                    .padding({ left: SP_M, right: SP_M })
                    .borderRadius(RAD_XS)
                    .backgroundColor(p.id === this.activeProfileId ? T_BG_ACTIVE : Color.Transparent)
                    .alignItems(VerticalAlign.Center)
                    .onClick((): void => {
                      this.pickProfile(p.id);
                      this.profilePickerOpen = false;
                    })
                  }, (p: AiProviderProfile): string => p.id)
                }
                .width('100%')
              }
              .width('100%')
              .constraintSize({ maxHeight: 200 })
              .scrollBar(BarState.Auto)
              .margin({ top: SP_S })
              .padding(SP_XS)
              .borderRadius(RAD_S)
              .backgroundColor(T_BG_PANEL)
              .border({ width: 1, color: COL_BORDER_STRONG })
              .clip(true)
            }
          }
          .layoutWeight(1)
          .alignItems(HorizontalAlign.Start)

          this.actionButton(this.busy ? '测试中…' : '测试连接', !this.busy, (): void => {
            this.test();
          })
        }
        .width('100%')
        .alignItems(VerticalAlign.Top)

        // 只渲染当前选中服务商的编辑项
        ForEach(this.activeProfiles(), (p: AiProviderProfile) => {
          Column({ space: SP_S }) {
            Row({ space: SP_M }) {
              Text(p.name.length > 0 ? p.name : p.id)
                .fontSize(FONT_XS)
                .fontColor(COL_FG)
                .layoutWeight(1)
              Text('启用').fontSize(FONT_XS)
                .fontColor(COL_FG_DIM)
              Toggle({ type: ToggleType.Switch, isOn: p.enabled })
                .selectedColor(COL_ACCENT)
                .onChange((on: boolean): void => {
                  p.enabled = on;
                  this.touchProfiles();
                  this.sync();
                })
            }
            .width('100%')
            .alignItems(VerticalAlign.Center)
            this.textField('接口地址', p.baseUrl, 'https://api.example.com/v1', false,
              (v: string): void => {
                p.baseUrl = v;
                this.sync();
              })
            this.textField('API Key', p.apiKey, 'sk-…（仅存本机，加密保存）', true,
              (v: string): void => {
                p.apiKey = v;
                this.sync();
              })
            Row({ space: SP_L }) {
              Text('删除该服务商').fontSize(FONT_XS)
                .fontColor(COL_RED)
                .onClick((): void => {
                  this.removeProfile(p.id);
                })
              Text('该服务商下共 ' + this.modelsOf(p.id).length + ' 个模型')
                .fontSize(FONT_XS)
                .fontColor(COL_FG_DIM)
                .layoutWeight(1)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
            }
            .width('100%')
            .alignItems(VerticalAlign.Center)
          }
          .width('100%')
          .padding(SP_M)
          .borderRadius(RAD_S)
          .border({ width: 1, color: COL_BORDER_STRONG })
          .backgroundColor(T_BG_ELEVATED)
          .alignItems(HorizontalAlign.Start)
        }, (p: AiProviderProfile): string => p.id)
      }

      // 新增服务商：默认收起，避免输入行长期占位
      if (this.addingProfile) {
        Row({ space: SP_M }) {
          // $$ 双向绑定：由组件自身维护文本，避免逐字符回写 @State 触发面板重建导致输入被
          // 打断（中文拼音组合输入时表现为失焦）。
          TextInput({ text: $$this.newProfileName, placeholder: '服务商名称，如 DeepSeek' })
            .height(32)
            .fontSize(FONT_XS)
            .borderRadius(RAD_XS)
            .backgroundColor(T_BG_ELEVATED)
            .attributeModifier(INPUT_EDGE)
            .fontColor(COL_FG)
            .placeholderColor(COL_FG_DIM)
            .layoutWeight(1)
          this.actionButton('创建', this.newProfileName.trim().length > 0, (): void => {
            this.addProfile();
            this.addingProfile = false;
          })
          Text('取消').fontSize(FONT_XS)
            .fontColor(COL_FG_DIM)
            .onClick((): void => {
              this.newProfileName = '';
              this.addingProfile = false;
            })
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)
      } else {
        this.actionButton('＋ 新增服务商', true, (): void => {
          this.addingProfile = true;
        })
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  modelSection() {
    Column({ space: SP_M }) {
      this.sectionTitle('模型', '为当前服务商维护可用模型，点选即可切换终端默认模型。')
      ForEach(this.modelsOf(this.activeProfileId), (m: AiModelItem) => {
        Row({ space: SP_M }) {
          Text(m.name)
            .fontSize(FONT_XS)
            .fontColor(this.defaultModelId === m.id ? COL_FG : COL_FG_SECONDARY)
            .layoutWeight(1)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .onClick((): void => {
              this.pickModel(m.id);
            })
          if (this.defaultModelId === m.id) {
            Text('使用中')
              .fontSize(FONT_XS)
              .fontColor(COL_ACCENT)
          }
          Text('删除').fontSize(FONT_XS)
            .fontColor(COL_RED)
            .onClick((): void => {
              this.removeModel(m.id);
            })
        }
        .width('100%')
        .height(34)
        .padding({ left: SP_M, right: SP_M })
        .borderRadius(RAD_XS)
        .backgroundColor(this.defaultModelId === m.id ? T_BG_ACTIVE : T_BG_ELEVATED)
        .alignItems(VerticalAlign.Center)
      }, (m: AiModelItem): string => m.id)
      Row({ space: SP_M }) {
        TextInput({ text: $$this.newModelName, placeholder: '模型名，如 deepseek-v4-flash' })
          .height(32)
          .fontSize(FONT_XS)
          .borderRadius(RAD_XS)
          .backgroundColor(T_BG_ELEVATED)
          .attributeModifier(INPUT_EDGE)
          .fontColor(COL_FG)
          .placeholderColor(COL_FG_DIM)
          .layoutWeight(1)
        this.actionButton('添加', this.newModelName.trim().length > 0, (): void => {
          this.addModel();
        })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  actionSection() {
    Column({ space: SP_M }) {
      Row() {
        Text('终端动作')
          .fontSize(FONT_S)
          .fontColor(COL_FG)
          .layoutWeight(1)
        Text('恢复默认').fontSize(FONT_XS)
          .fontColor(COL_ACCENT)
          .onClick((): void => {
            this.resetActions();
          })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
      Text('这些动作会出现在终端右键菜单中（需先选中文本）。菜单里的「AI 问答」不依赖选区，可直接提问并多轮追问。')
        .fontSize(FONT_XS)
        .fontColor(COL_FG_DIM)
      ForEach(this.actions, (a: AiCustomAction) => {
        Column({ space: SP_S }) {
          Row({ space: SP_M }) {
            TextInput({ text: a.name, placeholder: '动作名称' })
              .height(30)
              .fontSize(FONT_XS)
              .borderRadius(RAD_XS)
              .backgroundColor(T_BG_ELEVATED)
              .attributeModifier(INPUT_EDGE)
              .fontColor(COL_FG)
              .placeholderColor(COL_FG_DIM)
              .layoutWeight(1)
              .onChange((v: string): void => {
                a.name = v;
                this.sync();
              })
            Toggle({ type: ToggleType.Switch, isOn: a.enabled })
              .selectedColor(COL_ACCENT)
              .onChange((on: boolean): void => {
                a.enabled = on;
                this.touchActions();
                this.sync();
              })
            Text(this.actionEditId === a.id ? '收起' : '编辑')
              .fontSize(FONT_XS)
              .fontColor(this.actionEditId === a.id ? COL_FG_DIM : COL_ACCENT)
              .onClick((): void => {
                this.actionEditId = this.actionEditId === a.id ? '' : a.id;
              })
            Text('删除').fontSize(FONT_XS)
              .fontColor(COL_RED)
              .onClick((): void => {
                this.removeAction(a.id);
              })
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)
          // 提示词默认收起：动作多时不再被一片长文本占满
          TextArea({ text: a.prompt, placeholder: '发送给模型的提示词' })
            .width('100%')
            .height(56)
            .fontSize(FONT_XS)
            .backgroundColor(T_BG_ELEVATED)
            .attributeModifier(INPUT_EDGE)
            .fontColor(COL_FG)
            .placeholderColor(COL_FG_DIM)
            .visibility(this.actionEditId === a.id ? Visibility.Visible : Visibility.None)
            .onChange((v: string): void => {
              a.prompt = v;
              this.sync();
            })
        }
        .width('100%')
        .padding(SP_M)
        .borderRadius(RAD_XS)
        .border({ width: 1, color: COL_BORDER })
        .backgroundColor(T_BG_ELEVATED)
        .alignItems(HorizontalAlign.Start)
      }, (a: AiCustomAction): string => a.id)
      Row({ space: SP_M }) {
        TextInput({ text: $$this.newActionName, placeholder: '新增动作名称' })
          .height(32)
          .fontSize(FONT_XS)
          .borderRadius(RAD_XS)
          .backgroundColor(T_BG_ELEVATED)
          .attributeModifier(INPUT_EDGE)
          .fontColor(COL_FG)
          .placeholderColor(COL_FG_DIM)
          .layoutWeight(1)
        this.actionButton('新增', this.newActionName.trim().length > 0, (): void => {
          this.addAction();
        })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  // 命令执行（工具调用）：总开关、执行前确认、屏幕上下文
  @Builder
  execSection() {
    Column({ space: SP_M }) {
      this.sectionTitle('命令执行',
        '连接 SSH 后，AI 可调用工具在远端执行命令获取真实信息（如系统版本、磁盘占用），命令走独立通道、不会出现在终端里。')
      this.switchRow('允许 AI 执行命令', '关闭后 AI 只能回答，无法操作远端主机',
        this.execToolEnabled, (on: boolean): void => {
          this.execToolEnabled = on;
          this.sync();
        })
      this.switchRow('执行前需确认', '每条命令先弹窗确认；关闭后 AI 将不经询问直接执行',
        this.execConfirm, (on: boolean): void => {
          this.execConfirm = on;
          this.sync();
        })
      this.switchRow('附带终端当前屏幕', '提问时自动把终端屏幕内容作为上下文发给模型（更耗 token）',
        this.screenContext, (on: boolean): void => {
          this.screenContext = on;
          this.sync();
        })
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  paramSection() {
    Column({ space: SP_M }) {
      this.sectionTitle('请求参数', '控制随选中内容发送的上下文规模与超时。')
      Row({ space: SP_M }) {
        Column({ space: SP_XS }) {
          Text('上下文行数上限').fontSize(FONT_XS).fontColor(COL_FG_DIM)
          TextInput({ text: $$this.ctxLinesText })
            .type(InputType.Number)
            .height(32)
            .fontSize(FONT_XS)
            .borderRadius(RAD_XS)
            .backgroundColor(T_BG_ELEVATED)
            .attributeModifier(INPUT_EDGE)
            .fontColor(COL_FG)
            .onChange((v: string): void => {
              const n = parseInt(v, 10);
              if (!isNaN(n) && n >= CTX_MIN && n <= CTX_MAX) {
                this.settings.contextLineLimit = n;
                this.save();
              }
            })
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)
        Column({ space: SP_XS }) {
          Text('超时（秒）').fontSize(FONT_XS).fontColor(COL_FG_DIM)
          TextInput({ text: $$this.timeoutText })
            .type(InputType.Number)
            .height(32)
            .fontSize(FONT_XS)
            .borderRadius(RAD_XS)
            .backgroundColor(T_BG_ELEVATED)
            .attributeModifier(INPUT_EDGE)
            .fontColor(COL_FG)
            .onChange((v: string): void => {
              const n = parseInt(v, 10);
              if (!isNaN(n) && n >= TIMEOUT_MIN && n <= TIMEOUT_MAX) {
                this.settings.timeoutMs = n * 1000;
                this.save();
              }
            })
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)
      }
      .width('100%')
      Column({ space: SP_XS }) {
        Text('系统提示词').fontSize(FONT_XS).fontColor(COL_FG_DIM)
        TextArea({ text: $$this.systemPrompt, placeholder: '设定模型的身份与回答风格' })
          .width('100%')
          .height(64)
          .fontSize(FONT_XS)
          .backgroundColor(T_BG_ELEVATED)
          .attributeModifier(INPUT_EDGE)
          .fontColor(COL_FG)
          .placeholderColor(COL_FG_DIM)
          .onChange((v: string): void => {
            this.settings.systemPrompt = v;
            this.save();
          })
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  historySection() {
    Column({ space: SP_M }) {
      Row() {
        Text('最近问答')
          .fontSize(FONT_S)
          .fontColor(COL_FG)
          .layoutWeight(1)
        if (this.history.length > 0) {
          Text(this.historyExpanded ? '收起' : '展开（' + this.history.length + '）')
            .fontSize(FONT_XS)
            .fontColor(COL_ACCENT)
            .onClick((): void => {
              this.historyExpanded = !this.historyExpanded;
            })
          Text('清空').fontSize(FONT_XS)
            .fontColor(COL_RED)
            .margin({ left: SP_L })
            .onClick((): void => {
              const ctx = this.ctx();
              if (ctx !== null) {
                AiStore.clearHistory(ctx);
                this.history = [];
              }
            })
        }
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
      if (this.history.length === 0) {
        Text('暂无记录').fontSize(FONT_XS).fontColor(COL_FG_DIM)
      } else {
        // 默认只显示最近 3 条，需要时展开
        ForEach(this.historyExpanded ? this.history : this.history.slice(0, 3),
          (h: AiHistoryEntry) => {
          Column({ space: 3 }) {
            Row({ space: SP_S }) {
              Column()
                .width(3)
                .height(12)
                .borderRadius(2)
                .backgroundColor(h.ok ? COL_GREEN : COL_RED)
              Text(h.actionName)
                .fontSize(FONT_XS)
                .fontColor(COL_FG)
                .layoutWeight(1)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
              Text(fmtTime(h.timestampMs))
                .fontSize(FONT_XS)
                .fontColor(COL_FG_DIM)
            }
            .width('100%')
            .alignItems(VerticalAlign.Center)
            Text(h.question)
              .fontSize(FONT_XS)
              .fontColor(COL_FG_SECONDARY)
              .width('100%')
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }
          .width('100%')
          .padding({ left: SP_M, right: SP_M, top: SP_S, bottom: SP_S })
          .borderRadius(RAD_XS)
          .backgroundColor(T_BG_ELEVATED)
          .border({ width: 1, color: COL_BORDER })
          .alignItems(HorizontalAlign.Start)
        }, (h: AiHistoryEntry): string => String(h.timestampMs))
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  build() {
    Column() {
      // 反馈条固定在面板顶部：点「测试连接」等操作后结果立刻可见，不会被内容滚走
      if (this.message.length > 0) {
        Row({ space: SP_S }) {
          Column()
            .width(3)
            .height(14)
            .borderRadius(2)
            .backgroundColor(this.messageOk ? COL_GREEN : COL_RED)
          Text(this.message)
            .fontSize(FONT_XS)
            .fontColor(COL_FG)
            .layoutWeight(1)
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Text('关闭')
            .fontSize(FONT_XS)
            .fontColor(COL_FG_SECONDARY)
            .onClick((): void => {
              this.message = '';
            })
        }
        .width('100%')
        .padding({ left: SP_L, right: SP_L, top: 9, bottom: 9 })
        .backgroundColor(T_BG_PANEL)
        .borderWidth({ bottom: 1 })
        .borderColor(COL_BORDER_STRONG)
        .alignItems(VerticalAlign.Center)
      }
      Scroll() {
        Column({ space: SP_L }) {
          this.sectionTitle('AI 助手',
            '终端右键菜单 →「AI 问答」可直接和模型对话并追问；选中文本后另有预设动作可用。请求由本机直接发往所配置的服务商。')
          this.switchRow('启用 AI 助手', '关闭后终端右键菜单不再显示 AI 动作',
            this.aiEnabled, (on: boolean): void => {
              this.aiEnabled = on;
              this.sync();
              this.ok(on ? '已启用 AI 助手' : '已关闭 AI 助手');
            })
          Divider().color(COL_BORDER)
          this.providerSection()
          Divider().color(COL_BORDER)
          this.modelSection()
          Divider().color(COL_BORDER)
          this.actionSection()
          Divider().color(COL_BORDER)
          this.execSection()
          Divider().color(COL_BORDER)
          this.paramSection()
          Divider().color(COL_BORDER)
          this.historySection()
        }
        .width('100%')
        .padding({ left: SP_L, right: SP_L, top: SP_M, bottom: SP_XL })
        .alignItems(HorizontalAlign.Start)
      }
      .width('100%')
      .layoutWeight(1)
      .align(Alignment.Top)
      .scrollBar(BarState.Auto)
    }
    .width('100%')
    .height('100%')
  }
}
