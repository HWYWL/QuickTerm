// AI 助手本地持久化（Preferences: ai）
// API Key 属本机敏感字段，落盘前用本机密钥 credentialEncrypt 加密（enc:v1: 前缀），
// 与 CloudSyncStore / SessionStore 对敏感字段的保护方式保持一致；
// 不使用主密码派生的 CloudCrypto（那是云同步快照端到端加密专用，会强制用户设主密码）。
import { preferences } from '@kit.ArkData';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { common } from '@kit.AbilityKit';
import testNapi from 'libquick.so';
import { AiSettings, AiHistoryEntry } from './AiTypes';

const DOMAIN: number = 0x0000;
const PREF_NAME: string = 'ai';
const KEY_SETTINGS: string = 'settings';
const KEY_HISTORY: string = 'history';
const ENC_PREFIX: string = 'enc:v1:';
const HISTORY_LIMIT: number = 20;

// 主密钥就绪标记。credentialInit 自身幂等（已加载直接返回 0），这里再短路一层，
// 避免每次读写配置都过一次 napi。
let credentialReady: boolean = false;

// 确保本机凭据主密钥已就绪 —— 解密 API Key 之前必须先走到这里。
// 主密钥未加载时 credentialDecrypt 返回 null，密钥会被当成「用户没填」：
// 现象就是「明明配置过 AI，界面却一直提示去设置里填写 API Key」。
// 这里主动兜底而不是依赖调用方顺序：初始化一旦排在配置读取之后，
// 启动时读到的 Key 恒为空串。
function ensureCredential(context: common.Context): void {
  if (credentialReady) {
    return;
  }
  try {
    const r = testNapi.credentialInit(context.filesDir);
    credentialReady = r === 0;
    if (!credentialReady) {
      hilog.warn(DOMAIN, 'quickcore', 'AiStore.credentialInit ret=%{public}d', r);
    }
  } catch (e) {
    hilog.warn(DOMAIN, 'quickcore', 'AiStore.credentialInit err');
  }
}

function enc(s: string): string {
  if (s.length === 0) {
    return s;
  }
  const c = testNapi.credentialEncrypt(s);
  return c ? ENC_PREFIX + c : s;
}

function dec(s: string): string {
  if (s.length === 0 || !s.startsWith(ENC_PREFIX)) {
    return s;
  }
  const c = testNapi.credentialDecrypt(s.substring(ENC_PREFIX.length));
  if (c === null || c === undefined || c.length === 0) {
    // 主密钥不一致 / 密文损坏：拿不到明文，且空串不等于「用户没填」，
    // 必须留下日志，否则这种失败在界面上只会表现为「未配置」
    hilog.warn(DOMAIN, 'quickcore', 'AiStore.decrypt failed');
    return '';
  }
  return c;
}

export class AiStore {
  private static pref(context: common.Context): preferences.Preferences {
    return preferences.getPreferencesSync(context, { name: PREF_NAME });
  }

  // ── 设置 ────────────────────────────────────────────────────────────
  static loadSettings(context: common.Context): AiSettings {
    // 解密 API Key 前必须先让主密钥就绪，否则读出来的 Key 恒为空
    ensureCredential(context);
    try {
      const raw = AiStore.pref(context).getSync(KEY_SETTINGS, '{}') as string;
      const o = JSON.parse(raw) as Record<string, Object>;
      const s = AiSettings.fromObject(o);
      for (const p of s.profiles) {
        p.apiKey = dec(p.apiKey);
      }
      return s;
    } catch (e) {
      hilog.info(DOMAIN, 'quickcore', 'AiStore.loadSettings err');
      return new AiSettings();
    }
  }

  static saveSettings(context: common.Context, settings: AiSettings): void {
    // 同样先就绪主密钥：否则 enc 拿不到密文，Key 会以明文落盘
    ensureCredential(context);
    try {
      const copy = AiSettings.fromObject(
        JSON.parse(JSON.stringify(settings)) as Record<string, Object>);
      for (const p of copy.profiles) {
        p.apiKey = enc(p.apiKey);
      }
      const pref = AiStore.pref(context);
      pref.putSync(KEY_SETTINGS, JSON.stringify(copy));
      pref.flush();
    } catch (e) {
      hilog.info(DOMAIN, 'quickcore', 'AiStore.saveSettings err');
    }
  }

  // ── 历史 ────────────────────────────────────────────────────────────
  static loadHistory(context: common.Context): AiHistoryEntry[] {
    try {
      const raw = AiStore.pref(context).getSync(KEY_HISTORY, '[]') as string;
      const arr = JSON.parse(raw) as AiHistoryEntry[];
      return Array.isArray(arr) ? arr : [];
    } catch (e) {
      return [];
    }
  }

  static appendHistory(context: common.Context, entry: AiHistoryEntry): void {
    try {
      const list = AiStore.loadHistory(context);
      list.unshift(entry);
      const trimmed = list.slice(0, HISTORY_LIMIT);
      const pref = AiStore.pref(context);
      pref.putSync(KEY_HISTORY, JSON.stringify(trimmed));
      pref.flush();
    } catch (e) {
      hilog.info(DOMAIN, 'quickcore', 'AiStore.appendHistory err');
    }
  }

  static clearHistory(context: common.Context): void {
    try {
      const pref = AiStore.pref(context);
      pref.putSync(KEY_HISTORY, '[]');
      pref.flush();
    } catch (e) {
      hilog.info(DOMAIN, 'quickcore', 'AiStore.clearHistory err');
    }
  }
}
