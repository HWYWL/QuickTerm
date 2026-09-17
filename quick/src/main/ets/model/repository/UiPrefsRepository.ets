/**
 * 外观 / 行为偏好（preferences 库名 `uiprefs`）的持久化封装。
 * 由 pages/Index.ets 抽出（MVVM 整改 P2）：页面不再直接接触 Preferences API。
 *
 * 全部为同步读写（与原有行为一致），store 未打开时读操作返回默认值、写操作静默忽略。
 */

import { preferences as dataPreferences } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';

export class UiPrefsRepository {
  private static readonly STORE_NAME: string = 'uiprefs';
  private store: dataPreferences.Preferences | null = null;

  /** store 是否已打开（loadTermPrefs 成功后才可读写） */
  isReady(): boolean {
    return this.store !== null;
  }

  open(ctx: common.UIAbilityContext): void {
    this.store = dataPreferences.getPreferencesSync(ctx, { name: UiPrefsRepository.STORE_NAME });
  }

  getNumber(key: string, def: number): number {
    return this.store === null ? def : this.store.getSync(key, def) as number;
  }

  getBool(key: string, def: boolean): boolean {
    return this.store === null ? def : this.store.getSync(key, def) as boolean;
  }

  getString(key: string, def: string): string {
    return this.store === null ? def : this.store.getSync(key, def) as string;
  }

  put(key: string, value: dataPreferences.ValueType): void {
    if (this.store !== null) {
      this.store.putSync(key, value);
    }
  }

  flush(): void {
    if (this.store !== null) {
      this.store.flush();
    }
  }
}
