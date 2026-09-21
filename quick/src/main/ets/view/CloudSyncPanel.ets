// 设置 → 会话同步 面板。
// 提供：主密码（端到端加密）、远端通道配置、测试连接、上传/拉取、冲突处理、历史记录。
// 会话数据由父组件（Index.ets）通过 providePayload 实时提供，拉取结果经
// onApplySessions 回写并刷新列表。
import { common } from '@kit.AbilityKit';
import { T_BG_ELEVATED, T_BORDER_STRONG, T_TEXT_PRIMARY, T_TEXT_SECONDARY, T_TEXT_MUTED,
  T_ACCENT, T_SUCCESS, T_DANGER, FONT_XS, FONT_S, RAD_XS, SP_M, SP_S, SP_XS, SP_XL, SP_L } from '../model/Theme';
import { Session } from '../model/Session';
import { CloudCrypto } from '../model/cloud/CloudCrypto';
import { CloudSyncStore } from '../model/cloud/CloudSyncStore';
import { createRemote } from '../model/cloud/RemoteFactory';
import { GistRemote } from '../model/cloud/GistRemote';
import {
  CloudConflict, CloudSyncHistoryEntry, CloudSyncSettings, CloudSyncState,
  PROVIDER_WEBDAV, PROVIDER_S3, PROVIDER_GITHUB_GIST, PROVIDER_GITEE_SNIPPET,
} from '../model/cloud/CloudTypes';
import {
  CloudSyncEngine, SyncOutcome, SyncPayload, MERGE_LOCAL, MERGE_REMOTE, MERGE_UNION,
} from '../model/cloud/CloudSyncEngine';
import { INPUT_EDGE } from './InputEdge';

// 颜色别名一律以别名导入 token（export let + 实时绑定），随外观主题切换
import { T_TEXT_PRIMARY as COL_FG, T_TEXT_MUTED as COL_FG_DIM,
  T_ACCENT as COL_ACCENT, T_SUCCESS as COL_GREEN, T_DANGER as COL_RED,
  T_BORDER_STRONG as COL_BORDER } from '../model/Theme';

function fmtTime(ms: number): string {
  if (ms <= 0) {
    return '从未';
  }
  const d = new Date(ms);
  const pad = (n: number): string => n < 10 ? '0' + n : '' + n;
  return `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())} `
    + `${pad(d.getHours())}:${pad(d.getMinutes())}`;
}

@Component
export struct CloudSyncPanel {
  // 父组件提供当前会话数据（用于上传）
  providePayload: () => SyncPayload = (): SyncPayload => {
    return { sessions: [], extraGroups: [], collapsedGroups: [] };
  };
  // 拉取 / 合并后回写会话列表
  onApplySessions: (sessions: Session[], extraGroups: string[], collapsedGroups: string[]) => void =
    (): void => {};
  // 主密码解锁成功后通知父组件（用于触发一次云端更新检查）
  onUnlocked: () => void = (): void => {};

  @State syncEnabled: boolean = false;
  @State provider: string = PROVIDER_WEBDAV;
  @State busy: boolean = false;
  @State message: string = '';
  @State messageOk: boolean = true;
  @State unlocked: boolean = false;
  @State hasMasterPw: boolean = false;
  @State pwInput: string = '';
  @State remoteRoot: string = 'quickterm';
  @State gistId: string = '';
  @State conflict: CloudConflict | null = null;
  @State history: CloudSyncHistoryEntry[] = [];
  @State lastSyncedAtMs: number = 0;

  private settings: CloudSyncSettings = new CloudSyncSettings();
  private state: CloudSyncState = new CloudSyncState();

  aboutToAppear(): void {
    const ctx = this.ctx();
    if (ctx === null) {
      return;
    }
    this.settings = CloudSyncStore.loadSettings(ctx);
    this.state = CloudSyncStore.loadState(ctx);
    this.syncEnabled = this.settings.enabled;
    this.provider = this.settings.provider;
    this.remoteRoot = this.settings.remoteRoot;
    this.gistId = this.provider === PROVIDER_GITHUB_GIST
      ? this.settings.github.gistId : this.settings.gitee.gistId;
    this.hasMasterPw = this.settings.masterPasswordToken.length > 0;
    this.unlocked = CloudCrypto.hasMasterPassword();
    this.lastSyncedAtMs = this.state.lastSyncedAtMs;
    this.history = CloudSyncStore.loadHistory(ctx);
    this.tryAutoUnlock();
  }

  private ctx(): common.Context | null {
    const c = this.getUIContext().getHostContext();
    return c === undefined ? null : c as common.Context;
  }

  private save(): void {
    const ctx = this.ctx();
    if (ctx !== null) {
      CloudSyncStore.saveSettings(ctx, this.settings);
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

  private reloadHistory(): void {
    const ctx = this.ctx();
    if (ctx !== null) {
      this.history = CloudSyncStore.loadHistory(ctx);
      this.state = CloudSyncStore.loadState(ctx);
      this.lastSyncedAtMs = this.state.lastSyncedAtMs;
    }
  }

  private switchProvider(p: string): void {
    this.provider = p;
    this.settings.provider = p;
    this.gistId = p === PROVIDER_GITHUB_GIST ? this.settings.github.gistId : this.settings.gitee.gistId;
    this.save();
  }

  // ── 主密码 ──────────────────────────────────────────────────────────
  private async setMasterPassword(): Promise<void> {
    if (this.pwInput.length < 6) {
      this.fail('主密码至少 6 位');
      return;
    }
    const password = this.pwInput;
    this.busy = true;
    try {
      const token = await CloudCrypto.makeVerifyToken(password);
      CloudCrypto.setMasterPassword(password);
      this.settings.masterPasswordToken = token;
      this.save();
      this.hasMasterPw = true;
      this.unlocked = true;
      this.pwInput = '';
      this.ok('主密码已设置并解锁。请牢记：遗失后云端数据无法解密。');
      this.persistRemembered(password);
      this.onUnlocked();
    } catch (e) {
      this.fail('设置主密码失败：' + (e as Error).message);
    } finally {
      this.busy = false;
    }
  }

  private async unlock(): Promise<void> {
    const password = this.pwInput;
    this.busy = true;
    try {
      const good = await CloudCrypto.verifyPassword(password, this.settings.masterPasswordToken);
      if (!good) {
        this.fail('主密码不正确');
        return;
      }
      CloudCrypto.setMasterPassword(password);
      this.unlocked = true;
      this.pwInput = '';
      this.ok('已解锁');
      this.persistRemembered(password);
      this.onUnlocked();
    } catch (e) {
      this.fail('解锁失败：' + (e as Error).message);
    } finally {
      this.busy = false;
    }
  }

  // 依据设置决定是否在本机记住主密码（本机密钥加密落盘）
  private persistRemembered(password: string): void {
    const ctx = this.ctx();
    if (ctx === null) {
      return;
    }
    if (this.settings.rememberPassword && password.length > 0) {
      CloudSyncStore.saveRememberedPassword(ctx, password);
    } else {
      CloudSyncStore.clearRememberedPassword(ctx);
    }
  }

  // 启动时若已开启「记住主密码」，尝试用本机保存的密码自动解锁
  private async tryAutoUnlock(): Promise<void> {
    if (this.unlocked || !this.hasMasterPw || !this.settings.rememberPassword) {
      return;
    }
    const ctx = this.ctx();
    if (ctx === null) {
      return;
    }
    const saved = CloudSyncStore.loadRememberedPassword(ctx);
    if (saved.length === 0) {
      return;
    }
    try {
      const good = await CloudCrypto.verifyPassword(saved, this.settings.masterPasswordToken);
      if (good) {
        CloudCrypto.setMasterPassword(saved);
        this.unlocked = true;
        this.onUnlocked();
      } else {
        // 令牌已失效（例如在别处改过主密码），清除无效记录
        CloudSyncStore.clearRememberedPassword(ctx);
      }
    } catch (e) {
      CloudSyncStore.clearRememberedPassword(ctx);
    }
  }

  private lock(): void {
    CloudCrypto.clearMasterPassword();
    this.unlocked = false;
    this.ok('已锁定，同步前需重新输入主密码');
  }

  private clearMasterPassword(): void {
    const ctx = this.ctx();
    if (ctx !== null) {
      CloudSyncStore.clearRememberedPassword(ctx);
    }
    this.settings.masterPasswordToken = '';
    this.settings.rememberPassword = false;
    CloudCrypto.clearMasterPassword();
    this.hasMasterPw = false;
    this.unlocked = false;
    this.save();
    this.ok('已清除主密码（云端旧数据将无法解密）');
  }

  // ── 远端操作 ────────────────────────────────────────────────────────
  private requireReady(): boolean {
    if (!this.unlocked) {
      this.fail('请先设置或解锁主密码');
      return false;
    }
    return true;
  }

  private async testConnection(): Promise<void> {
    if (!this.requireReady()) {
      return;
    }
    this.busy = true;
    this.message = '正在测试连接…';
    try {
      const remote = createRemote(this.settings);
      await remote.test();
      this.ok(`${remote.kind()} 连接正常`);
    } catch (e) {
      this.fail((e as Error).message);
    } finally {
      this.busy = false;
    }
  }

  private async push(): Promise<void> {
    if (!this.requireReady()) {
      return;
    }
    const ctx = this.ctx();
    if (ctx === null) {
      return;
    }
    this.busy = true;
    this.message = '正在上传…';
    try {
      const payload = this.providePayload();
      const outcome = await CloudSyncEngine.push(ctx, this.settings, this.state, payload, '手动上传');
      if (outcome.ok) {
        this.ok(outcome.message);
      } else {
        this.fail(outcome.message);
      }
      this.reloadHistory();
    } finally {
      this.busy = false;
    }
  }

  private async pull(): Promise<void> {
    if (!this.requireReady()) {
      return;
    }
    const ctx = this.ctx();
    if (ctx === null) {
      return;
    }
    this.busy = true;
    this.message = '正在检查云端…';
    try {
      const local = this.providePayload();
      const outcome: SyncOutcome = await CloudSyncEngine.pull(ctx, this.settings, this.state, '手动拉取');
      if (!outcome.ok || outcome.payload === null) {
        this.fail(outcome.message);
        return;
      }
      // 本机有未上传改动时判定冲突，交由用户选择
      if (CloudSyncEngine.localChanged(this.state, local) && outcome.pointer !== null) {
        this.conflict = CloudSyncEngine.buildConflict(outcome.pointer);
        this.message = '检测到冲突，请选择处理方式';
        this.messageOk = false;
        return;
      }
      this.applyPayload(outcome.payload, ctx);
      this.ok(outcome.message);
    } catch (e) {
      this.fail((e as Error).message);
    } finally {
      this.busy = false;
      this.reloadHistory();
    }
  }

  // 写入会话列表并记录同步基线
  private applyPayload(payload: SyncPayload, ctx: common.Context): void {
    this.onApplySessions(payload.sessions, payload.extraGroups, payload.collapsedGroups);
    this.state.lastSyncedPayloadHash =
      CloudSyncEngine.payloadHash(payload.sessions, payload.extraGroups, payload.collapsedGroups);
    CloudSyncStore.saveState(ctx, this.state);
  }

  private async resolveConflict(strategy: string): Promise<void> {
    const ctx = this.ctx();
    if (ctx === null || this.conflict === null) {
      return;
    }
    this.busy = true;
    this.message = '正在处理冲突…';
    try {
      const pointer = await CloudSyncEngine.fetchPointer(this.settings);
      if (pointer === null) {
        this.fail('云端数据已消失，请重新上传');
        this.conflict = null;
        return;
      }
      const remote = await CloudSyncEngine.downloadPayload(this.settings, pointer);
      const local = this.providePayload();
      const merged = CloudSyncEngine.merge(local, remote, strategy);
      this.applyPayload(merged, ctx);
      const outcome = await CloudSyncEngine.push(ctx, this.settings, this.state, merged, '冲突处理');
      this.conflict = null;
      if (outcome.ok) {
        const label = strategy === MERGE_REMOTE ? '以云端为准'
          : strategy === MERGE_LOCAL ? '以本机为准' : '智能合并';
        this.ok('冲突已处理并上传：' + label);
      } else {
        this.fail(outcome.message);
      }
    } catch (e) {
      this.fail((e as Error).message);
    } finally {
      this.busy = false;
      this.reloadHistory();
    }
  }

  private async createGist(): Promise<void> {
    this.busy = true;
    this.message = '正在创建代码片段…';
    try {
      const remote = createRemote(this.settings);
      if (!(remote instanceof GistRemote)) {
        this.fail('当前通道不支持自动创建');
        return;
      }
      const id = await (remote as GistRemote).createGist('QuickTerm 会话同步');
      this.gistId = id;
      if (this.provider === PROVIDER_GITHUB_GIST) {
        this.settings.github.gistId = id;
      } else {
        this.settings.gitee.gistId = id;
      }
      this.save();
      this.ok('已创建代码片段：' + id);
    } catch (e) {
      this.fail((e as Error).message);
    } finally {
      this.busy = false;
    }
  }

  // ── 通用 UI 片段 ────────────────────────────────────────────────────
  @Builder
  sectionTitle(title: string, desc: string) {
    Column() {
      Text(title)
        .fontSize(FONT_S)
        .fontColor(COL_FG)
      Text(desc)
        .fontSize(FONT_XS)
        .fontColor(COL_FG_DIM)
        .margin({ top: 3 })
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

  // 高亮态必须在 Builder 内直接读取 @State provider：
  // 若以「按值」布尔参数传入，@Builder 不会随状态变化刷新（切换后高亮不更新）。
  @Builder
  chip(label: string, myProvider: string, onPick: () => void) {
    Text(label)
      .fontSize(FONT_XS)
      .fontColor(this.provider === myProvider ? COL_FG : T_TEXT_SECONDARY)
      .height(28)
      .padding({ left: SP_M, right: SP_M })
      .borderRadius(RAD_XS)
      .border({ width: 1, color: this.provider === myProvider ? COL_ACCENT : COL_BORDER })
      .backgroundColor(this.provider === myProvider ? '#4a90e233' : Color.Transparent)
      .onClick(onPick)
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

  // ── 主密码区块 ──────────────────────────────────────────────────────
  @Builder
  masterPasswordSection() {
    Column({ space: SP_M }) {
      this.sectionTitle('主密码', '用于端到端加密云端数据。密码不会上传，遗失后云端数据无法恢复。')
      if (this.unlocked) {
        Row({ space: SP_M }) {
          Text('已解锁')
            .fontSize(FONT_XS)
            .fontColor(COL_GREEN)
            .layoutWeight(1)
          this.actionButton('锁定', true, (): void => {
            this.lock();
          })
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)
      } else {
        TextInput({
          text: this.pwInput,
          placeholder: this.hasMasterPw ? '输入主密码解锁' : '设置主密码（至少 6 位）',
        })
          .type(InputType.Password)
          .height(32)
          .fontSize(FONT_XS)
          .borderRadius(RAD_XS)
          .backgroundColor(T_BG_ELEVATED)
          .attributeModifier(INPUT_EDGE)
          .fontColor(COL_FG)
          .placeholderColor(COL_FG_DIM)
          .onChange((v: string): void => {
            this.pwInput = v;
          })
        Row({ space: SP_L }) {
          this.actionButton(this.hasMasterPw ? '解锁' : '设置并解锁',
            !this.busy && this.pwInput.length > 0, (): void => {
              if (this.hasMasterPw) {
                this.unlock();
              } else {
                this.setMasterPassword();
              }
            })
          if (this.hasMasterPw) {
            Text('清除主密码')
              .fontSize(FONT_XS)
              .fontColor(COL_RED)
              .onClick((): void => {
                this.clearMasterPassword();
              })
          }
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)
      }
      this.switchRow('本机记住主密码', '用本机密钥加密后保存，重启后自动解锁；仅本机可用',
        this.settings.rememberPassword, (on: boolean): void => {
          this.settings.rememberPassword = on;
          this.save();
          const ctx = this.ctx();
          if (ctx === null) {
            return;
          }
          if (on && this.unlocked) {
            CloudSyncStore.saveRememberedPassword(ctx, CloudCrypto.getMasterPassword());
          } else if (!on) {
            CloudSyncStore.clearRememberedPassword(ctx);
          }
        })
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  // ── 通道配置区块 ────────────────────────────────────────────────────
  @Builder
  providerSection() {
    Column({ space: SP_M }) {
      this.sectionTitle('远端通道', '选择一个云端位置存放加密后的会话数据。')
      Row({ space: SP_S }) {
        this.chip('WebDAV', PROVIDER_WEBDAV, (): void => {
          this.switchProvider(PROVIDER_WEBDAV);
        })
        this.chip('S3 / 对象存储', PROVIDER_S3, (): void => {
          this.switchProvider(PROVIDER_S3);
        })
      }
      .width('100%')
      Row({ space: SP_S }) {
        this.chip('GitHub Gist', PROVIDER_GITHUB_GIST, (): void => {
          this.switchProvider(PROVIDER_GITHUB_GIST);
        })
        this.chip('Gitee 代码片段', PROVIDER_GITEE_SNIPPET, (): void => {
          this.switchProvider(PROVIDER_GITEE_SNIPPET);
        })
      }
      .width('100%')

      if (this.provider === PROVIDER_WEBDAV) {
        this.textField('服务地址', this.settings.webdav.endpoint, 'https://dav.example.com/dav', false,
          (v: string): void => {
            this.settings.webdav.endpoint = v;
          })
        this.textField('目录（需已存在）', this.settings.webdav.root, '可留空使用根目录', false,
          (v: string): void => {
            this.settings.webdav.root = v;
          })
        this.textField('用户名', this.settings.webdav.username, '', false, (v: string): void => {
          this.settings.webdav.username = v;
        })
        this.textField('密码', this.settings.webdav.password, '', true, (v: string): void => {
          this.settings.webdav.password = v;
        })
      } else if (this.provider === PROVIDER_S3) {
        this.textField('Endpoint', this.settings.s3.endpoint, 'https://s3.amazonaws.com', false,
          (v: string): void => {
            this.settings.s3.endpoint = v;
          })
        this.textField('存储桶', this.settings.s3.bucket, 'my-bucket', false, (v: string): void => {
          this.settings.s3.bucket = v;
        })
        this.textField('区域', this.settings.s3.region, 'us-east-1', false, (v: string): void => {
          this.settings.s3.region = v;
        })
        this.textField('Access Key ID', this.settings.s3.accessKeyId, '', true, (v: string): void => {
          this.settings.s3.accessKeyId = v;
        })
        this.textField('Secret Access Key', this.settings.s3.secretAccessKey, '', true, (v: string): void => {
          this.settings.s3.secretAccessKey = v;
        })
        this.switchRow('virtual-host 寻址', 'MinIO 等自建服务通常关闭', this.settings.s3.virtualHostStyle,
          (on: boolean): void => {
            this.settings.s3.virtualHostStyle = on;
          })
      } else if (this.provider === PROVIDER_GITHUB_GIST) {
        // GitHub Gist 与 Gitee 必须拆分为独立分支：若共用同一个 else，
        // 二者间切换不会改变分支结果，ArkUI 不会重建该分支，
        // 按值传入的 textField 内容也就不会刷新（输入框保持上一个通道的值）。
        this.textField('访问令牌', this.settings.github.accessToken, 'ghp_...', true, (v: string): void => {
          this.settings.github.accessToken = v;
        })
        this.textField('代码片段 ID', this.gistId, '留空可点击下方按钮创建', false, (v: string): void => {
          this.gistId = v;
          this.settings.github.gistId = v;
        })
        this.actionButton('创建私密代码片段', !this.busy, (): void => {
          this.createGist();
        })
      } else {
        this.textField('访问令牌', this.settings.gitee.accessToken, 'Gitee 私人令牌', true, (v: string): void => {
          this.settings.gitee.accessToken = v;
        })
        this.textField('代码片段 ID', this.gistId, '留空可点击下方按钮创建', false, (v: string): void => {
          this.gistId = v;
          this.settings.gitee.gistId = v;
        })
        this.actionButton('创建私密代码片段', !this.busy, (): void => {
          this.createGist();
        })
      }

      this.textField('远端子目录', this.remoteRoot, 'quickterm', false, (v: string): void => {
        this.remoteRoot = v;
        this.settings.remoteRoot = v;
      })
      this.textField('本机设备名', this.settings.deviceName, '例如：手机 / 平板', false, (v: string): void => {
        this.settings.deviceName = v;
      })

      Row({ space: SP_M }) {
        this.actionButton('保存配置', !this.busy, (): void => {
          this.save();
          this.ok('配置已保存');
        })
        this.actionButton('测试连接', !this.busy, (): void => {
          this.testConnection();
        })
      }
      .width('100%')
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  // ── 同步操作区块 ────────────────────────────────────────────────────
  @Builder
  syncSection() {
    Column({ space: SP_M }) {
      this.sectionTitle('同步', '最近同步：' + fmtTime(this.lastSyncedAtMs))
      Row({ space: SP_M }) {
        this.actionButton('立即上传', !this.busy, (): void => {
          this.push();
        })
        this.actionButton('立即拉取', !this.busy, (): void => {
          this.pull();
        })
        if (this.busy) {
          LoadingProgress()
            .width(20)
            .height(20)
            .color(COL_ACCENT)
        }
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
      this.switchRow('启动时自动检查云端', '发现云端更新且本机无改动时自动拉取',
        this.settings.autoCheckOnStartup, (on: boolean): void => {
          this.settings.autoCheckOnStartup = on;
          this.save();
        })
      this.switchRow('会话变更后自动上传', '修改或新增会话后自动同步到云端',
        this.settings.autoPushOnChange, (on: boolean): void => {
          this.settings.autoPushOnChange = on;
          this.save();
        })
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  // ── 冲突区块 ────────────────────────────────────────────────────────
  @Builder
  conflictSection() {
    Column({ space: SP_M }) {
      this.sectionTitle('同步冲突', this.conflict === null ? '' : this.conflict.message)
      if (this.conflict !== null) {
        Text(`云端版本来自「${this.conflict.remoteDeviceName}」，更新于 ${fmtTime(this.conflict.remoteCreatedAtMs)}`)
          .fontSize(FONT_XS)
          .fontColor(COL_FG_DIM)
      }
      Row({ space: SP_S }) {
        this.actionButton('以云端为准', !this.busy, (): void => {
          this.resolveConflict(MERGE_REMOTE);
        })
        this.actionButton('以本机为准', !this.busy, (): void => {
          this.resolveConflict(MERGE_LOCAL);
        })
        this.actionButton('智能合并', !this.busy, (): void => {
          this.resolveConflict(MERGE_UNION);
        })
      }
      .width('100%')
    }
    .width('100%')
    .padding(SP_M)
    .borderRadius(RAD_XS)
    .border({ width: 1, color: COL_RED })
    .alignItems(HorizontalAlign.Start)
  }

  // ── 历史区块 ────────────────────────────────────────────────────────
  @Builder
  historySection() {
    Column({ space: SP_M }) {
      Row() {
        Text('同步历史')
          .fontSize(FONT_S)
          .fontColor(COL_FG)
          .layoutWeight(1)
        if (this.history.length > 0) {
          Text('清空')
            .fontSize(FONT_XS)
            .fontColor(COL_FG_DIM)
            .onClick((): void => {
              const ctx = this.ctx();
              if (ctx !== null) {
                CloudSyncStore.clearHistory(ctx);
              }
              this.history = [];
            })
        }
      }
      .width('100%')
      if (this.history.length === 0) {
        Text('暂无记录')
          .fontSize(FONT_XS)
          .fontColor(COL_FG_DIM)
      } else {
        ForEach(this.history, (h: CloudSyncHistoryEntry) => {
          Column({ space: 2 }) {
            Row() {
              Text(fmtTime(h.timestampMs))
                .fontSize(FONT_XS)
                .fontColor(COL_FG_DIM)
                .layoutWeight(1)
              Text(h.status === 'success' ? '成功' : (h.status === 'conflict' ? '冲突' : '失败'))
                .fontSize(FONT_XS)
                .fontColor(h.status === 'success' ? COL_GREEN : COL_RED)
            }
            .width('100%')
            Text(`${h.trigger} · ${h.provider} · ${h.durationMs}ms`)
              .fontSize(FONT_XS)
              .fontColor(COL_FG_DIM)
            Text(h.message)
              .fontSize(FONT_XS)
              .fontColor(T_TEXT_SECONDARY)
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
          .margin({ bottom: SP_S })
        }, (h: CloudSyncHistoryEntry): string => `${h.timestampMs}-${h.trigger}`)
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  build() {
    Scroll() {
      Column({ space: SP_XL }) {
        this.switchRow('启用会话同步', '在本机与云端之间同步连接配置（含密码，端到端加密）',
          this.syncEnabled, (on: boolean): void => {
            this.syncEnabled = on;
            this.settings.enabled = on;
            this.save();
          })
        if (this.syncEnabled) {
          Divider().color(COL_BORDER)
          this.masterPasswordSection()
          Divider().color(COL_BORDER)
          this.providerSection()
          Divider().color(COL_BORDER)
          this.syncSection()
          if (this.conflict !== null) {
            this.conflictSection()
          }
          Divider().color(COL_BORDER)
          this.historySection()
        } else {
          Text('开启后可配置远端通道，并在多台设备之间同步会话。')
            .fontSize(FONT_XS)
            .fontColor(COL_FG_DIM)
        }
        if (this.message.length > 0) {
          Text(this.message)
            .fontSize(FONT_XS)
            .fontColor(this.messageOk ? COL_GREEN : COL_RED)
        }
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
