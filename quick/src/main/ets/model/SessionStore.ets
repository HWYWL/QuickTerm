// 会话持久化（Preferences）
// 旧格式：{name, host, port, user, password, group}（无 id/auth 等）
// 新格式：Session 全字段 + 分组/折叠状态
// 敏感字段（password/keyPassphrase）经 Rust AES-256-GCM 加密后落盘（enc:v1: 前缀），
// 明文仅存在于内存；主密钥由 credentialInit(filesDir) 生成并保存在 .credkey。
import { preferences } from '@kit.ArkData';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { common } from '@kit.AbilityKit';
import testNapi from 'libquick.so';
import { Session } from './Session';

const DOMAIN: number = 0x0000;
const PREF_NAME: string = 'quickterm';
const KEY_SESSIONS: string = 'sessions';
const KEY_EXTRA_GROUPS: string = 'extra_groups';
const KEY_COLLAPSED: string = 'collapsed_groups';
const ENC_PREFIX: string = 'enc:v1:';

// 加密敏感字段：密钥未就绪（credentialEncrypt 返回 null）时退回明文，避免丢数据
function enc(s: string): string {
  if (s.length === 0) {
    return s;
  }
  const c = testNapi.credentialEncrypt(s);
  return c ? ENC_PREFIX + c : s;
}

// 解密敏感字段：enc:v1: 前缀走解密；旧数据无前缀保持明文
function dec(s: string): string {
  if (s.length === 0 || !s.startsWith(ENC_PREFIX)) {
    return s;
  }
  const c = testNapi.credentialDecrypt(s.substring(ENC_PREFIX.length));
  return c ?? '';
}

export class SessionStore {
  // 加载会话列表（含旧格式迁移；落盘密文 → 内存明文）
  static load(context: common.Context): Session[] {
    try {
      const pref = preferences.getPreferencesSync(context, { name: PREF_NAME });
      const raw = pref.getSync(KEY_SESSIONS, '[]') as string;
      const arr = JSON.parse(raw) as object[];
      const list: Session[] = [];
      if (Array.isArray(arr)) {
        for (const item of arr) {
          const o = item as Record<string, Object>;
          o['password'] = dec((o['password'] as string) ?? '');
          o['keyPassphrase'] = dec((o['keyPassphrase'] as string) ?? '');
          const s = Session.fromObject(o);
          // 旧版本默认分辨率 1280×800（未自定义），迁移为 0 = 跟随屏幕自适应
          if (s.proto === 'rdp' && s.rdpWidth === 1280 && s.rdpHeight === 800) {
            s.rdpWidth = 0;
            s.rdpHeight = 0;
          }
          list.push(s);
        }
      }
      return list;
    } catch (e) {
      hilog.info(DOMAIN, 'quickcore', 'SessionStore.load err');
      return [];
    }
  }

  static save(context: common.Context, sessions: Session[], extraGroups: string[], collapsed: string[]): void {
    try {
      const pref = preferences.getPreferencesSync(context, { name: PREF_NAME });
      // 先序列化成 plain object，再对敏感字段加密（避免污染内存中的 Session 对象）
      const arr = JSON.parse(JSON.stringify(sessions)) as Record<string, Object>[];
      for (const o of arr) {
        o['password'] = enc((o['password'] as string) ?? '');
        o['keyPassphrase'] = enc((o['keyPassphrase'] as string) ?? '');
      }
      pref.putSync(KEY_SESSIONS, JSON.stringify(arr));
      pref.putSync(KEY_EXTRA_GROUPS, JSON.stringify(extraGroups));
      pref.putSync(KEY_COLLAPSED, JSON.stringify(collapsed));
      pref.flush();
    } catch (e) {
      hilog.info(DOMAIN, 'quickcore', 'SessionStore.save err');
    }
  }

  static loadExtraGroups(context: common.Context): string[] {
    try {
      const pref = preferences.getPreferencesSync(context, { name: PREF_NAME });
      const raw = pref.getSync(KEY_EXTRA_GROUPS, '[]') as string;
      const arr = JSON.parse(raw) as string[];
      return Array.isArray(arr) ? arr : [];
    } catch (e) {
      return [];
    }
  }

  static loadCollapsed(context: common.Context): string[] {
    try {
      const pref = preferences.getPreferencesSync(context, { name: PREF_NAME });
      const raw = pref.getSync(KEY_COLLAPSED, '[]') as string;
      const arr = JSON.parse(raw) as string[];
      return Array.isArray(arr) ? arr : [];
    } catch (e) {
      return [];
    }
  }
}
