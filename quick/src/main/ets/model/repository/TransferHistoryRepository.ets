/**
 * 传输记录（preferences 库名 `transfers`）的持久化封装。
 * 由 pages/Index.ets 抽出（MVVM 整改 P2）。
 *
 * 懒加载语义与原实现一致：store 在首次 load 时打开；load 返回 null 表示
 * “无已存数据或读取失败”，调用方应保持现有列表不动。
 */

import { preferences as dataPreferences } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';
import { TransferItem } from '../Types';

export class TransferHistoryRepository {
  private static readonly STORE_NAME: string = 'transfers';
  private static readonly LIST_KEY: string = 'list';
  private store: dataPreferences.Preferences | null = null;

  /** 从 preferences 加载传输记录（懒加载，仅首次）；无数据/失败返回 null */
  async load(ctx: common.UIAbilityContext): Promise<TransferItem[] | null> {
    if (this.store === null) {
      try {
        this.store = await dataPreferences.getPreferences(ctx, TransferHistoryRepository.STORE_NAME);
      } catch (e) {
        return null;
      }
    }
    try {
      const raw = (await this.store.get(TransferHistoryRepository.LIST_KEY, '')) as string;
      if (raw.length === 0) {
        return null;
      }
      const arr = JSON.parse(raw) as TransferItem[];
      // 兼容旧版本记录：补默认方向为「下载」
      arr.forEach((t: TransferItem): void => {
        if (!t.dir) {
          t.dir = '下载';
        }
      });
      return arr;
    } catch (e) {
      return null;
    }
  }

  /**
   * 写回传输记录。store 尚未打开时先加载再写（复用同一条打开链路，
   * 避免并发 getPreferences 打开两个句柄）。
   */
  save(ctx: common.UIAbilityContext, list: TransferItem[]): void {
    const write = (): void => {
      if (this.store !== null) {
        this.store.put(TransferHistoryRepository.LIST_KEY, JSON.stringify(list)).then((): void => {
          this.store?.flush();
        });
      }
    };
    if (this.store === null) {
      this.load(ctx).then((): void => {
        write();
      });
      return;
    }
    write();
  }
}
