// 云同步数据类型：远端通道配置、同步设置/状态、快照结构、历史记录。
// 命名与语义对齐桌面版 QuickTerm 的 cloud_sync 模块，便于后续互通。
import { Session } from '../Session';

export const PROVIDER_WEBDAV: string = 'webdav';
export const PROVIDER_S3: string = 's3';
export const PROVIDER_GITHUB_GIST: string = 'github_gist';
export const PROVIDER_GITEE_SNIPPET: string = 'gitee_snippet';

export const SYNC_SNAPSHOT_SCHEMA_VERSION: number = 1;

// ── 各远端通道配置 ──────────────────────────────────────────────────────
export interface WebdavConfig {
  endpoint: string;
  root: string;
  username: string;
  password: string;
}

export interface S3Config {
  endpoint: string;
  bucket: string;
  region: string;
  root: string;
  accessKeyId: string;
  secretAccessKey: string;
  sessionToken: string;
  virtualHostStyle: boolean;
}

export interface GistConfig {
  gistId: string;
  accessToken: string;
}

export interface GiteeConfig {
  apiEndpoint: string;
  gistId: string;
  accessToken: string;
}

export function emptyWebdav(): WebdavConfig {
  return { endpoint: '', root: '', username: '', password: '' };
}

export function emptyS3(): S3Config {
  return {
    endpoint: '', bucket: '', region: '', root: '',
    accessKeyId: '', secretAccessKey: '', sessionToken: '', virtualHostStyle: false,
  };
}

export function emptyGist(): GistConfig {
  return { gistId: '', accessToken: '' };
}

export function emptyGitee(): GiteeConfig {
  return { apiEndpoint: 'https://gitee.com/api/v5', gistId: '', accessToken: '' };
}

// ── 云同步设置 ─────────────────────────────────────────────────────────
export class CloudSyncSettings {
  enabled: boolean = false;
  provider: string = PROVIDER_WEBDAV;
  remoteRoot: string = 'quickterm';
  deviceName: string = '';
  autoCheckOnStartup: boolean = true;
  autoPushOnChange: boolean = true;
  autoPullRemoteChanges: boolean = true;
  // 主密码校验令牌（密文），空 = 尚未设置主密码
  masterPasswordToken: string = '';
  // 是否在本机记住主密码（用本机密钥加密后落盘），开启后重启可自动解锁
  rememberPassword: boolean = false;
  webdav: WebdavConfig = emptyWebdav();
  s3: S3Config = emptyS3();
  github: GistConfig = emptyGist();
  gitee: GiteeConfig = emptyGitee();

  static fromObject(o: Record<string, Object>): CloudSyncSettings {
    const s = new CloudSyncSettings();
    s.enabled = (o['enabled'] as boolean) ?? false;
    s.provider = (o['provider'] as string) ?? PROVIDER_WEBDAV;
    s.remoteRoot = (o['remoteRoot'] as string) ?? 'quickterm';
    s.deviceName = (o['deviceName'] as string) ?? '';
    s.autoCheckOnStartup = (o['autoCheckOnStartup'] as boolean) ?? true;
    s.autoPushOnChange = (o['autoPushOnChange'] as boolean) ?? true;
    s.autoPullRemoteChanges = (o['autoPullRemoteChanges'] as boolean) ?? true;
    s.masterPasswordToken = (o['masterPasswordToken'] as string) ?? '';
    s.rememberPassword = (o['rememberPassword'] as boolean) ?? false;
    s.webdav = mergeWebdav(o['webdav'] as Record<string, Object>);
    s.s3 = mergeS3(o['s3'] as Record<string, Object>);
    s.github = mergeGist(o['github'] as Record<string, Object>);
    s.gitee = mergeGitee(o['gitee'] as Record<string, Object>);
    return s;
  }
}

function mergeWebdav(o: Record<string, Object> | undefined): WebdavConfig {
  const c = emptyWebdav();
  if (o === undefined || o === null) {
    return c;
  }
  c.endpoint = (o['endpoint'] as string) ?? '';
  c.root = (o['root'] as string) ?? '';
  c.username = (o['username'] as string) ?? '';
  c.password = (o['password'] as string) ?? '';
  return c;
}

function mergeS3(o: Record<string, Object> | undefined): S3Config {
  const c = emptyS3();
  if (o === undefined || o === null) {
    return c;
  }
  c.endpoint = (o['endpoint'] as string) ?? '';
  c.bucket = (o['bucket'] as string) ?? '';
  c.region = (o['region'] as string) ?? '';
  c.root = (o['root'] as string) ?? '';
  c.accessKeyId = (o['accessKeyId'] as string) ?? '';
  c.secretAccessKey = (o['secretAccessKey'] as string) ?? '';
  c.sessionToken = (o['sessionToken'] as string) ?? '';
  c.virtualHostStyle = (o['virtualHostStyle'] as boolean) ?? false;
  return c;
}

function mergeGist(o: Record<string, Object> | undefined): GistConfig {
  const c = emptyGist();
  if (o === undefined || o === null) {
    return c;
  }
  c.gistId = (o['gistId'] as string) ?? '';
  c.accessToken = (o['accessToken'] as string) ?? '';
  return c;
}

function mergeGitee(o: Record<string, Object> | undefined): GiteeConfig {
  const c = emptyGitee();
  if (o === undefined || o === null) {
    return c;
  }
  c.apiEndpoint = ((o['apiEndpoint'] as string) ?? '') === '' ? 'https://gitee.com/api/v5' : (o['apiEndpoint'] as string);
  c.gistId = (o['gistId'] as string) ?? '';
  c.accessToken = (o['accessToken'] as string) ?? '';
  return c;
}

// ── 云同步运行状态（本机）──────────────────────────────────────────────
export class CloudSyncState {
  deviceId: string = '';
  lastSyncedPayloadHash: string = '';
  lastRemoteRevision: string = '';
  lastCheckedAtMs: number = 0;
  lastSyncedAtMs: number = 0;

  static fromObject(o: Record<string, Object>): CloudSyncState {
    const s = new CloudSyncState();
    s.deviceId = (o['deviceId'] as string) ?? '';
    s.lastSyncedPayloadHash = (o['lastSyncedPayloadHash'] as string) ?? '';
    s.lastRemoteRevision = (o['lastRemoteRevision'] as string) ?? '';
    s.lastCheckedAtMs = (o['lastCheckedAtMs'] as number) ?? 0;
    s.lastSyncedAtMs = (o['lastSyncedAtMs'] as number) ?? 0;
    return s;
  }
}

// ── 云端快照 ───────────────────────────────────────────────────────────
export interface CloudSnapshot {
  schemaVersion: number;
  revisionId: string;
  deviceId: string;
  deviceName: string;
  createdAtMs: number;
  payloadHash: string;
  sessions: Session[];
  extraGroups: string[];
  collapsedGroups: string[];
}

// 云端指针文件：指向当前最新快照，用于变更检测与冲突判定
export interface RemotePointer {
  revisionId: string;
  payloadHash: string;
  createdAtMs: number;
  deviceId: string;
  deviceName: string;
}

// ── 冲突与状态 ─────────────────────────────────────────────────────────
export interface CloudConflict {
  detectedAtMs: number;
  remoteDeviceName: string;
  remoteCreatedAtMs: number;
  remoteRevision: string;
  message: string;
}

export interface CloudSyncStatus {
  enabled: boolean;
  provider: string;
  state: string;   // disabled | idle | running | conflict | error
  message: string;
  lastSyncedAtMs: number;
  conflict: CloudConflict | null;
}

export function idleStatus(): CloudSyncStatus {
  return {
    enabled: false,
    provider: PROVIDER_WEBDAV,
    state: 'idle',
    message: '',
    lastSyncedAtMs: 0,
    conflict: null,
  };
}

// ── 历史记录 ───────────────────────────────────────────────────────────
export interface CloudSyncHistoryEntry {
  timestampMs: number;
  status: string;   // success | failure | conflict
  trigger: string;
  provider: string;
  message: string;
  durationMs: number;
}

// 通道展示名
export function providerLabel(provider: string): string {
  if (provider === PROVIDER_S3) {
    return 'S3 / 兼容对象存储';
  }
  if (provider === PROVIDER_GITHUB_GIST) {
    return 'GitHub Gist';
  }
  if (provider === PROVIDER_GITEE_SNIPPET) {
    return 'Gitee 代码片段';
  }
  return 'WebDAV';
}
