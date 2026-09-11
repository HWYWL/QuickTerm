// 云同步引擎：快照构建 / 上传 / 下载 / 变更检测 / 冲突判定 / 合并 / 历史记录。
//
// 远端布局（各通道内部映射，文件名统一带 quickterm- 前缀）：
//   state.json          指针：指向当前最新快照的 revision 与 payloadHash
//   snap-<revision>.enc 加密快照：AES-256-GCM(base64)，密钥由主密码派生
//
// 变更检测：payloadHash 只对「会话 + 分组」的规范化 JSON 求哈希，
// 在线状态（online，本机探测缓存）不参与，避免无意义的差异。
import { common } from '@kit.AbilityKit';
import { util } from '@kit.ArkTS';
import { Session } from '../Session';
import { CloudCrypto } from './CloudCrypto';
import { createRemote } from './RemoteFactory';
import { CloudSyncStore } from './CloudSyncStore';
import {
  CloudConflict, CloudSnapshot, CloudSyncHistoryEntry, CloudSyncSettings, CloudSyncState,
  RemotePointer, SYNC_SNAPSHOT_SCHEMA_VERSION,
} from './CloudTypes';

const STATE_FILE: string = 'state.json';

function snapFileName(revision: string): string {
  return `snap-${revision}.enc`;
}

// 同步载荷：会话 + 分组元数据
export interface SyncPayload {
  sessions: Session[];
  extraGroups: string[];
  collapsedGroups: string[];
}

export interface SyncOutcome {
  ok: boolean;
  message: string;
  payload: SyncPayload | null;      // 拉取时返回云端数据
  pointer: RemotePointer | null;    // 云端当前指针
  conflict: boolean;
}

// 合并策略
export const MERGE_REMOTE: string = 'remote';   // 以云端为准
export const MERGE_LOCAL: string = 'local';     // 以本机为准
export const MERGE_UNION: string = 'union';     // 按 id 取并集，冲突项取较新

export class CloudSyncEngine {
  // ── 规范化与哈希 ────────────────────────────────────────────────────
  // 规范化会话 JSON：剥离本机易变字段（online），按 id 排序，保证跨设备可比
  static canonicalSessions(sessions: Session[]): string {
    const items: Record<string, Object>[] = [];
    for (const s of sessions) {
      const o = JSON.parse(JSON.stringify(s)) as Record<string, Object>;
      o['online'] = -1;
      items.push(o);
    }
    items.sort((a: Record<string, Object>, b: Record<string, Object>): number => {
      return (a['id'] as string).localeCompare(b['id'] as string);
    });
    return JSON.stringify(items);
  }

  static payloadHash(sessions: Session[], extraGroups: string[], collapsed: string[]): string {
    const canonical = CloudSyncEngine.canonicalSessions(sessions)
      + '||' + JSON.stringify(extraGroups)
      + '||' + JSON.stringify(collapsed);
    return CloudCrypto.hashText(canonical);
  }

  static ensureDeviceId(state: CloudSyncState): string {
    if (state.deviceId.length === 0) {
      state.deviceId = util.generateRandomUUID(true);
    }
    return state.deviceId;
  }

  // ── 远端读取 ────────────────────────────────────────────────────────
  // 读取远端指针；远端尚无数据时返回 null
  static async fetchPointer(settings: CloudSyncSettings): Promise<RemotePointer | null> {
    const remote = createRemote(settings);
    const text = await remote.read(STATE_FILE);
    if (text === null || text.trim().length === 0) {
      return null;
    }
    const o = JSON.parse(text) as Record<string, Object>;
    return {
      revisionId: (o['revisionId'] as string) ?? '',
      payloadHash: (o['payloadHash'] as string) ?? '',
      createdAtMs: (o['createdAtMs'] as number) ?? 0,
      deviceId: (o['deviceId'] as string) ?? '',
      deviceName: (o['deviceName'] as string) ?? '',
    };
  }

  // ── 上传 ────────────────────────────────────────────────────────────
  static async push(
    context: common.Context,
    settings: CloudSyncSettings,
    state: CloudSyncState,
    payload: SyncPayload,
    trigger: string,
  ): Promise<SyncOutcome> {
    const started = Date.now();
    const remote = createRemote(settings);
    try {
      const deviceId = CloudSyncEngine.ensureDeviceId(state);
      const hash = CloudSyncEngine.payloadHash(payload.sessions, payload.extraGroups, payload.collapsedGroups);
      const revision = util.generateRandomUUID(false);
      const snapshot: CloudSnapshot = {
        schemaVersion: SYNC_SNAPSHOT_SCHEMA_VERSION,
        revisionId: revision,
        deviceId: deviceId,
        deviceName: settings.deviceName,
        createdAtMs: Date.now(),
        payloadHash: hash,
        sessions: payload.sessions,
        extraGroups: payload.extraGroups,
        collapsedGroups: payload.collapsedGroups,
      };

      const plain = CloudCrypto.utf8(JSON.stringify(snapshot));
      const sealed = await CloudCrypto.encrypt(CloudCrypto.currentKey(), plain);
      await remote.write(snapFileName(revision), CloudCrypto.toBase64(sealed));

      const pointer: RemotePointer = {
        revisionId: revision,
        payloadHash: hash,
        createdAtMs: snapshot.createdAtMs,
        deviceId: deviceId,
        deviceName: settings.deviceName,
      };
      await remote.write(STATE_FILE, JSON.stringify(pointer));

      // 清理上一版快照，避免远端无限增长
      const previous = state.lastRemoteRevision;
      if (previous.length > 0 && previous !== revision) {
        try {
          await remote.remove(snapFileName(previous));
        } catch (e) {
          // 清理失败不影响本次同步结果
        }
      }

      state.lastSyncedPayloadHash = hash;
      state.lastRemoteRevision = revision;
      state.lastSyncedAtMs = Date.now();
      state.lastCheckedAtMs = state.lastSyncedAtMs;
      CloudSyncStore.saveState(context, state);

      const message = `已上传 ${payload.sessions.length} 个会话`;
      CloudSyncEngine.record(context, 'success', trigger, settings.provider, message, started);
      return { ok: true, message: message, payload: null, pointer: pointer, conflict: false };
    } catch (e) {
      const err = e as Error;
      CloudSyncEngine.record(context, 'failure', trigger, settings.provider, err.message, started);
      return { ok: false, message: err.message, payload: null, pointer: null, conflict: false };
    }
  }

  // ── 下载 ────────────────────────────────────────────────────────────
  // 拉取云端快照并解密；远端无数据返回 ok=false + 提示（非异常）
  static async pull(
    context: common.Context,
    settings: CloudSyncSettings,
    state: CloudSyncState,
    trigger: string,
  ): Promise<SyncOutcome> {
    const started = Date.now();
    try {
      const pointer = await CloudSyncEngine.fetchPointer(settings);
      state.lastCheckedAtMs = Date.now();
      CloudSyncStore.saveState(context, state);
      if (pointer === null) {
        return {
          ok: false, message: '云端暂无同步数据，请先在本机上传',
          payload: null, pointer: null, conflict: false,
        };
      }
      const payload = await CloudSyncEngine.downloadPayload(settings, pointer);
      const message = `已下载 ${payload.sessions.length} 个会话`;
      CloudSyncEngine.record(context, 'success', trigger, settings.provider, message, started);
      return { ok: true, message: message, payload: payload, pointer: pointer, conflict: false };
    } catch (e) {
      const err = e as Error;
      CloudSyncEngine.record(context, 'failure', trigger, settings.provider, err.message, started);
      return { ok: false, message: err.message, payload: null, pointer: null, conflict: false };
    }
  }

  // 下载并解密指定 revision 的快照（校验 payloadHash 防篡改）
  static async downloadPayload(
    settings: CloudSyncSettings,
    pointer: RemotePointer,
  ): Promise<SyncPayload> {
    const remote = createRemote(settings);
    const text = await remote.read(snapFileName(pointer.revisionId));
    if (text === null) {
      throw new Error('云端快照文件缺失（可能已被其它设备清理），请重新上传');
    }
    const plain = await CloudCrypto.decrypt(CloudCrypto.currentKey(), CloudCrypto.fromBase64(text));
    const snapshot = JSON.parse(CloudCrypto.utf8Decode(plain)) as CloudSnapshot;
    const sessions: Session[] = [];
    const raw = snapshot.sessions as object[];
    if (Array.isArray(raw)) {
      for (const item of raw) {
        sessions.push(Session.fromObject(item as Record<string, Object>));
      }
    }
    const payload: SyncPayload = {
      sessions: sessions,
      extraGroups: snapshot.extraGroups ?? [],
      collapsedGroups: snapshot.collapsedGroups ?? [],
    };
    const actual = CloudSyncEngine.payloadHash(payload.sessions, payload.extraGroups, payload.collapsedGroups);
    if (pointer.payloadHash.length > 0 && actual !== pointer.payloadHash) {
      throw new Error('快照完整性校验失败，数据可能已损坏');
    }
    return payload;
  }

  // ── 变更检测 ────────────────────────────────────────────────────────
  // 返回远端相对本机上次同步是否有变化
  static remoteChanged(state: CloudSyncState, pointer: RemotePointer | null): boolean {
    if (pointer === null) {
      return false;
    }
    return pointer.payloadHash !== state.lastSyncedPayloadHash;
  }

  static localChanged(state: CloudSyncState, local: SyncPayload): boolean {
    const hash = CloudSyncEngine.payloadHash(local.sessions, local.extraGroups, local.collapsedGroups);
    return hash !== state.lastSyncedPayloadHash;
  }

  // 构造冲突描述
  static buildConflict(pointer: RemotePointer): CloudConflict {
    return {
      detectedAtMs: Date.now(),
      remoteDeviceName: pointer.deviceName.length > 0 ? pointer.deviceName : '未知设备',
      remoteCreatedAtMs: pointer.createdAtMs,
      remoteRevision: pointer.revisionId,
      message: '本机与云端都有新的改动，需要选择保留哪一份',
    };
  }

  // ── 合并 ────────────────────────────────────────────────────────────
  static merge(local: SyncPayload, remote: SyncPayload, strategy: string): SyncPayload {
    if (strategy === MERGE_REMOTE) {
      return remote;
    }
    if (strategy === MERGE_LOCAL) {
      return local;
    }
    // 并集：同 id 时取 lastUsed 较新的一份
    const byId: Map<string, Session> = new Map<string, Session>();
    for (const s of remote.sessions) {
      byId.set(s.id, s);
    }
    for (const s of local.sessions) {
      const existing = byId.get(s.id);
      if (existing === undefined) {
        byId.set(s.id, s);
      } else if (CloudSyncEngine.isNewer(s, existing)) {
        byId.set(s.id, s);
      }
    }
    const sessions: Session[] = [];
    byId.forEach((v: Session) => {
      sessions.push(v);
    });
    const groups: string[] = CloudSyncEngine.unionStrings(local.extraGroups, remote.extraGroups);
    const collapsed: string[] = CloudSyncEngine.unionStrings(local.collapsedGroups, remote.collapsedGroups);
    return { sessions: sessions, extraGroups: groups, collapsedGroups: collapsed };
  }

  // lastUsed 为 'never' 或 'YYYY-MM-DD HH:mm:ss'，可直接字符串比较
  private static isNewer(a: Session, b: Session): boolean {
    const av = a.lastUsed.length === 0 ? 'never' : a.lastUsed;
    const bv = b.lastUsed.length === 0 ? 'never' : b.lastUsed;
    return av.localeCompare(bv) > 0;
  }

  private static unionStrings(a: string[], b: string[]): string[] {
    const set: Set<string> = new Set<string>();
    for (const v of a) {
      set.add(v);
    }
    for (const v of b) {
      set.add(v);
    }
    const out: string[] = [];
    set.forEach((v: string) => {
      out.push(v);
    });
    return out;
  }

  // ── 历史 ────────────────────────────────────────────────────────────
  private static record(
    context: common.Context,
    status: string,
    trigger: string,
    provider: string,
    message: string,
    startedMs: number,
  ): void {
    const entry: CloudSyncHistoryEntry = {
      timestampMs: Date.now(),
      status: status,
      trigger: trigger,
      provider: provider,
      message: message,
      durationMs: Date.now() - startedMs,
    };
    CloudSyncStore.appendHistory(context, entry);
  }
}
