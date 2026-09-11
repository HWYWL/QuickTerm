// 云同步本地持久化（Preferences: cloudsync）
// 敏感字段（WebDAV 密码、S3 密钥、Gist Token）落盘前用本机密钥 credentialEncrypt
// 加密（enc:v1: 前缀），与 SessionStore 的敏感字段保护方式一致；
// 云端快照另由主密码派生的密钥端到端加密（见 CloudCrypto）。
import { preferences } from '@kit.ArkData';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { common } from '@kit.AbilityKit';
import testNapi from 'libquick.so';
import {
  CloudSyncHistoryEntry, CloudSyncSettings, CloudSyncState,
} from './CloudTypes';

const DOMAIN: number = 0x0000;
const PREF_NAME: string = 'cloudsync';
const KEY_SETTINGS: string = 'settings';
const KEY_STATE: string = 'state';
const KEY_HISTORY: string = 'history';
const KEY_MASTER_PW: string = 'masterPassword';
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

export class CloudSyncStore {
  private static pref(context: common.Context): preferences.Preferences {
    return preferences.getPreferencesSync(context, { name: PREF_NAME });
  }

  // ── 设置 ────────────────────────────────────────────────────────────
  static loadSettings(context: common.Context): CloudSyncSettings {
    try {
      const raw = CloudSyncStore.pref(context).getSync(KEY_SETTINGS, '{}') as string;
      const o = JSON.parse(raw) as Record<string, Object>;
      const s = CloudSyncSettings.fromObject(o);
      s.webdav.password = dec(s.webdav.password);
      s.s3.accessKeyId = dec(s.s3.accessKeyId);
      s.s3.secretAccessKey = dec(s.s3.secretAccessKey);
      s.s3.sessionToken = dec(s.s3.sessionToken);
      s.github.accessToken = dec(s.github.accessToken);
      s.gitee.accessToken = dec(s.gitee.accessToken);
      return s;
    } catch (e) {
      hilog.info(DOMAIN, 'quickcore', 'CloudSyncStore.loadSettings err');
      return new CloudSyncSettings();
    }
  }

  static saveSettings(context: common.Context, settings: CloudSyncSettings): void {
    try {
      const copy = CloudSyncSettings.fromObject(
        JSON.parse(JSON.stringify(settings)) as Record<string, Object>);
      copy.webdav.password = enc(copy.webdav.password);
      copy.s3.accessKeyId = enc(copy.s3.accessKeyId);
      copy.s3.secretAccessKey = enc(copy.s3.secretAccessKey);
      copy.s3.sessionToken = enc(copy.s3.sessionToken);
      copy.github.accessToken = enc(copy.github.accessToken);
      copy.gitee.accessToken = enc(copy.gitee.accessToken);
      const pref = CloudSyncStore.pref(context);
      pref.putSync(KEY_SETTINGS, JSON.stringify(copy));
      pref.flush();
    } catch (e) {
      hilog.info(DOMAIN, 'quickcore', 'CloudSyncStore.saveSettings err');
    }
  }

  // ── 状态 ────────────────────────────────────────────────────────────
  static loadState(context: common.Context): CloudSyncState {
    try {
      const raw = CloudSyncStore.pref(context).getSync(KEY_STATE, '{}') as string;
      const o = JSON.parse(raw) as Record<string, Object>;
      return CloudSyncState.fromObject(o);
    } catch (e) {
      return new CloudSyncState();
    }
  }

  static saveState(context: common.Context, state: CloudSyncState): void {
    try {
      CloudSyncStore.pref(context).putSync(KEY_STATE, JSON.stringify(state));
      CloudSyncStore.pref(context).flush();
    } catch (e) {
      hilog.info(DOMAIN, 'quickcore', 'CloudSyncStore.saveState err');
    }
  }

  // ── 历史 ────────────────────────────────────────────────────────────
  static loadHistory(context: common.Context): CloudSyncHistoryEntry[] {
    try {
      const raw = CloudSyncStore.pref(context).getSync(KEY_HISTORY, '[]') as string;
      const arr = JSON.parse(raw) as CloudSyncHistoryEntry[];
      return Array.isArray(arr) ? arr : [];
    } catch (e) {
      return [];
    }
  }

  // 追加一条历史（最新的在前，最多保留 HISTORY_LIMIT 条）
  static appendHistory(context: common.Context, entry: CloudSyncHistoryEntry): void {
    try {
      const list = CloudSyncStore.loadHistory(context);
      list.unshift(entry);
      const trimmed = list.slice(0, HISTORY_LIMIT);
      CloudSyncStore.pref(context).putSync(KEY_HISTORY, JSON.stringify(trimmed));
      CloudSyncStore.pref(context).flush();
    } catch (e) {
      hilog.info(DOMAIN, 'quickcore', 'CloudSyncStore.appendHistory err');
    }
  }

  static clearHistory(context: common.Context): void {
    try {
      CloudSyncStore.pref(context).putSync(KEY_HISTORY, '[]');
      CloudSyncStore.pref(context).flush();
    } catch (e) {
      hilog.info(DOMAIN, 'quickcore', 'CloudSyncStore.clearHistory err');
    }
  }

  // ── 记住的主密码（本机密钥加密，供重启后自动解锁）────────────────────
  static saveRememberedPassword(context: common.Context, password: string): void {
    try {
      const pref = CloudSyncStore.pref(context);
      pref.putSync(KEY_MASTER_PW, enc(password));
      pref.flush();
    } catch (e) {
      hilog.info(DOMAIN, 'quickcore', 'CloudSyncStore.saveRememberedPassword err');
    }
  }

  static loadRememberedPassword(context: common.Context): string {
    try {
      const raw = CloudSyncStore.pref(context).getSync(KEY_MASTER_PW, '') as string;
      return dec(raw);
    } catch (e) {
      return '';
    }
  }

  static clearRememberedPassword(context: common.Context): void {
    try {
      const pref = CloudSyncStore.pref(context);
      pref.putSync(KEY_MASTER_PW, '');
      pref.flush();
    } catch (e) {
      hilog.info(DOMAIN, 'quickcore', 'CloudSyncStore.clearRememberedPassword err');
    }
  }
}
