// 会话持久化（Preferences）
// 旧格式：{name, host, port, user, password, group}（无 id/auth 等）
// 新格式：Session 全字段 + 分组/折叠状态
import { preferences } from '@kit.ArkData';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { common } from '@kit.AbilityKit';
import { Session } from './Session';

const DOMAIN: number = 0x0000;
const PREF_NAME: string = 'quickshell';
const KEY_SESSIONS: string = 'sessions';
const KEY_EXTRA_GROUPS: string = 'extra_groups';
const KEY_COLLAPSED: string = 'collapsed_groups';

export class SessionStore {
  // 加载会话列表（含旧格式迁移）
  static load(context: common.Context): Session[] {
    try {
      const pref = preferences.getPreferencesSync(context, { name: PREF_NAME });
      const raw = pref.getSync(KEY_SESSIONS, '[]') as string;
      const arr = JSON.parse(raw) as object[];
      const list: Session[] = [];
      if (Array.isArray(arr)) {
        for (const item of arr) {
          list.push(Session.fromObject(item as Record<string, Object>));
        }
      }
      return list;
    } catch (e) {
      hilog.info(DOMAIN, 'meatcore', 'SessionStore.load err');
      return [];
    }
  }

  static save(context: common.Context, sessions: Session[], extraGroups: string[], collapsed: string[]): void {
    try {
      const pref = preferences.getPreferencesSync(context, { name: PREF_NAME });
      pref.putSync(KEY_SESSIONS, JSON.stringify(sessions));
      pref.putSync(KEY_EXTRA_GROUPS, JSON.stringify(extraGroups));
      pref.putSync(KEY_COLLAPSED, JSON.stringify(collapsed));
      pref.flush();
    } catch (e) {
      hilog.info(DOMAIN, 'meatcore', 'SessionStore.save err');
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
