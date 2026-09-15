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
  return c ?? '';
}

export class AiStore {
  private static pref(context: common.Context): preferences.Preferences {
    return preferences.getPreferencesSync(context, { name: PREF_NAME });
  }

  // ── 设置 ────────────────────────────────────────────────────────────
  static loadSettings(context: common.Context): AiSettings {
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
