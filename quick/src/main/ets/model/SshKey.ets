// SSH 密钥库：生成、导入、元数据维护与落盘。
//
// 落盘约定沿用 SessionDialogView 已有的「导入私钥」路径，不另起一套：
//   私钥 → filesDir/keys/id_key_<时间戳>.enc（credentialEncrypt 的 hex 密文）
//   连接时由 Index.loadKeyData 解密成内存明文，经 key_data 交给 Rust，明文不落盘。
//
// 这里多维护一个 keys.json，只放备注名 / 公钥 / 指纹这类展示信息。
// 公钥本来就是要发给服务器的，指纹是从公钥算出来的，都不是秘密，明文存即可；
// 私钥始终只有密文。用 JSON 文件而不是 preferences，是因为这些记录与目录里的
// .enc 文件一一对应，放在一起才不会出现"元数据说有条目、文件却不在"的漂移。
//
// 老版本导入的 .enc 没有元数据，load 时会自动补登记，避免升级后密钥从界面上消失。
import { fileIo as fs } from '@kit.CoreFileKit';
import { common } from '@kit.AbilityKit';
import { util } from '@kit.ArkTS';
import { hilog } from '@kit.PerformanceAnalysisKit';
import testNapi from 'libquick.so';

const DOMAIN: number = 0x0000;
const TAG: string = 'SshKey';
const KEY_SUBDIR: string = '/keys';
const META_NAME: string = 'keys.json';
const ENC_SUFFIX: string = '.enc';
const ID_PREFIX: string = 'id_key_';
const DECODER: util.TextDecoder = util.TextDecoder.create('utf-8');

/** 目前只生成 ed25519，留字段是为了将来能标识 RSA 等既有导入的密钥 */
export const KEY_ALGO_ED25519: string = 'ssh-ed25519';

export interface SshKeyEntry {
  /** 文件名，同时充当 id（如 id_key_1757900000000.enc） */
  id: string;
  /** 备注名，用户可改 */
  name: string;
  /** 生成时写进公钥尾部的 comment */
  comment: string;
  algorithm: string;
  fingerprint: string;
  /** OpenSSH 公钥文本（可能为空：老条目未解析过） */
  publicKey: string;
  createdAt: number;
  /** 私钥是否带口令 */
  encrypted: boolean;
}

/** 统一的返回形态：成功给 entry，失败给 error（错误原因是给用户看的） */
export interface SshKeyResult {
  entry: SshKeyEntry | null;
  error: string;
}

/** Rust ssh_key_generate / ssh_key_inspect 的 JSON 结构 */
interface RawKeyJson {
  ok: boolean;
  public_key: string;
  private_key: string;
  fingerprint: string;
  encrypted: boolean;
  error: string;
}

export class SshKeyStore {
  static keyDir(ctx: common.Context): string {
    const dir = ctx.filesDir + KEY_SUBDIR;
    if (!fs.accessSync(dir)) {
      fs.mkdirSync(dir, true);
    }
    return dir;
  }

  static pathOf(ctx: common.Context, id: string): string {
    return SshKeyStore.keyDir(ctx) + '/' + id;
  }

  private static metaPath(ctx: common.Context): string {
    return SshKeyStore.keyDir(ctx) + '/' + META_NAME;
  }

  private static readText(path: string): string {
    const f = fs.openSync(path, fs.OpenMode.READ_ONLY);
    try {
      const stat = fs.statSync(f.fd);
      const buf = new ArrayBuffer(stat.size);
      fs.readSync(f.fd, buf);
      return DECODER.decodeToString(new Uint8Array(buf));
    } finally {
      fs.closeSync(f.fd);
    }
  }

  private static writeText(path: string, text: string): void {
    const f = fs.openSync(path, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
    try {
      fs.writeSync(f.fd, text);
    } finally {
      fs.closeSync(f.fd);
    }
  }

  private static readMeta(ctx: common.Context): SshKeyEntry[] {
    const p = SshKeyStore.metaPath(ctx);
    if (!fs.accessSync(p)) {
      return [];
    }
    try {
      const arr = JSON.parse(SshKeyStore.readText(p)) as SshKeyEntry[];
      return Array.isArray(arr) ? arr : [];
    } catch (e) {
      // 元数据坏了不该让整个密钥界面打不开：退回空列表，让目录扫描重建
      hilog.warn(DOMAIN, TAG, '密钥元数据解析失败，按空列表处理: %{public}s', JSON.stringify(e));
      return [];
    }
  }

  private static writeMeta(ctx: common.Context, list: SshKeyEntry[]): void {
    try {
      SshKeyStore.writeText(SshKeyStore.metaPath(ctx), JSON.stringify(list));
    } catch (e) {
      hilog.error(DOMAIN, TAG, '密钥元数据写入失败: %{public}s', JSON.stringify(e));
    }
  }

  /** 列出全部密钥：元数据与目录文件双向对齐后返回 */
  static load(ctx: common.Context): SshKeyEntry[] {
    const dir = SshKeyStore.keyDir(ctx);
    const list = SshKeyStore.readMeta(ctx);
    const known: Set<string> = new Set<string>();
    for (const k of list) {
      known.add(k.id);
    }

    let names: string[] = [];
    try {
      names = fs.listFileSync(dir);
    } catch (e) {
      names = [];
    }
    let changed = false;
    for (const n of names) {
      if (!n.endsWith(ENC_SUFFIX) || known.has(n)) {
        continue;
      }
      list.push(SshKeyStore.entryFromFileName(n));
      changed = true;
    }

    // 摘掉文件已被删掉的条目，否则界面会留一排点不开的僵尸项
    const alive = list.filter((k: SshKeyEntry): boolean => fs.accessSync(dir + '/' + k.id));
    if (alive.length !== list.length) {
      changed = true;
    }
    if (changed) {
      SshKeyStore.writeMeta(ctx, alive);
    }
    return alive;
  }

  private static entryFromFileName(fileName: string): SshKeyEntry {
    const base = fileName.endsWith(ENC_SUFFIX)
      ? fileName.substring(0, fileName.length - ENC_SUFFIX.length)
      : fileName;
    const ts = parseInt(base.startsWith(ID_PREFIX) ? base.substring(ID_PREFIX.length) : base, 10);
    const entry: SshKeyEntry = {
      id: fileName,
      name: '导入的密钥',
      comment: '',
      algorithm: '',
      fingerprint: '',
      publicKey: '',
      createdAt: Number.isNaN(ts) ? 0 : ts,
      encrypted: false,
    };
    return entry;
  }

  /** 生成 ed25519 密钥对并入库 */
  static generate(ctx: common.Context, name: string, passphrase: string, comment: string): SshKeyResult {
    const raw = testNapi.sshKeyGenerate(comment, passphrase);
    if (!raw) {
      return { entry: null, error: '原生密钥模块未就绪' };
    }
    const parsed = JSON.parse(raw) as RawKeyJson;
    if (!parsed.ok) {
      return { entry: null, error: parsed.error };
    }

    const id = ID_PREFIX + Date.now() + ENC_SUFFIX;
    const saved = SshKeyStore.persist(ctx, id, parsed.private_key);
    if (saved.length > 0) {
      return { entry: null, error: saved };
    }

    const entry: SshKeyEntry = {
      id: id,
      name: name.length > 0 ? name : (comment.length > 0 ? comment : '新密钥'),
      comment: comment,
      algorithm: KEY_ALGO_ED25519,
      fingerprint: parsed.fingerprint,
      publicKey: parsed.public_key,
      createdAt: Date.now(),
      encrypted: parsed.encrypted,
    };
    const list = SshKeyStore.load(ctx);
    list.push(entry);
    SshKeyStore.writeMeta(ctx, list);
    return { entry: entry, error: '' };
  }

  /** 导入既有私钥：先解析出公钥/指纹（顺便校验口令与格式），成功才落盘 */
  static importPrivateKey(
    ctx: common.Context,
    plainPem: string,
    passphrase: string,
    name: string
  ): SshKeyResult {
    const info = SshKeyStore.inspect(plainPem, passphrase);
    if (info.entry === null) {
      return info;
    }

    const id = ID_PREFIX + Date.now() + ENC_SUFFIX;
    const saved = SshKeyStore.persist(ctx, id, plainPem);
    if (saved.length > 0) {
      return { entry: null, error: saved };
    }

    const entry: SshKeyEntry = {
      id: id,
      name: name.length > 0 ? name : '导入的密钥',
      comment: '',
      algorithm: info.entry.algorithm,
      fingerprint: info.entry.fingerprint,
      publicKey: info.entry.publicKey,
      createdAt: Date.now(),
      encrypted: info.entry.encrypted,
    };
    const list = SshKeyStore.load(ctx);
    list.push(entry);
    SshKeyStore.writeMeta(ctx, list);
    return { entry: entry, error: '' };
  }

  /** 解析私钥（不落盘）：导入前校验，也为老条目补算公钥 */
  static inspect(plainPem: string, passphrase: string): SshKeyResult {
    const raw = testNapi.sshKeyInspect(plainPem, passphrase);
    if (!raw) {
      return { entry: null, error: '原生密钥模块未就绪' };
    }
    const parsed = JSON.parse(raw) as RawKeyJson;
    if (!parsed.ok) {
      return { entry: null, error: parsed.error };
    }
    const entry: SshKeyEntry = {
      id: '',
      name: '',
      comment: '',
      algorithm: KEY_ALGO_ED25519,
      fingerprint: parsed.fingerprint,
      publicKey: parsed.public_key,
      createdAt: 0,
      encrypted: parsed.encrypted,
    };
    return { entry: entry, error: '' };
  }

  /** 加密并写入私钥文件；成功返回空串，失败返回错误原因 */
  private static persist(ctx: common.Context, id: string, plainPem: string): string {
    const cipher = testNapi.credentialEncrypt(plainPem);
    if (!cipher) {
      return '凭据主密钥未就绪，无法保存私钥';
    }
    try {
      SshKeyStore.writeText(SshKeyStore.pathOf(ctx, id), cipher);
      return '';
    } catch (e) {
      hilog.error(DOMAIN, TAG, '私钥写入失败: %{public}s', JSON.stringify(e));
      return '私钥写入失败';
    }
  }

  /** 解密出私钥明文（取公钥、装到服务器时用）；失败返回空串 */
  static readPrivateKey(ctx: common.Context, id: string): string {
    try {
      return testNapi.credentialDecrypt(SshKeyStore.readText(SshKeyStore.pathOf(ctx, id))) ?? '';
    } catch (e) {
      hilog.error(DOMAIN, TAG, '读取私钥失败: %{public}s', JSON.stringify(e));
      return '';
    }
  }

  /**
   * 补齐公钥与指纹。
   * 够用的场景：老版本导入的密钥只有文件没有元数据；或导入时没填口令、
   * 导致加密私钥的公钥算不出来。真正要用（展示/上传）时再要求一次口令。
   */
  static ensurePublicKey(ctx: common.Context, entry: SshKeyEntry, passphrase: string): SshKeyResult {
    if (entry.publicKey.length > 0 && entry.fingerprint.length > 0) {
      return { entry: entry, error: '' };
    }
    const pem = SshKeyStore.readPrivateKey(ctx, entry.id);
    if (pem.length === 0) {
      return { entry: null, error: '私钥无法读取或解密' };
    }
    const info = SshKeyStore.inspect(pem, passphrase);
    if (info.entry === null) {
      return info;
    }

    entry.publicKey = info.entry.publicKey;
    entry.fingerprint = info.entry.fingerprint;
    entry.algorithm = info.entry.algorithm;
    entry.encrypted = info.entry.encrypted;

    const list = SshKeyStore.load(ctx);
    for (const k of list) {
      if (k.id === entry.id) {
        k.publicKey = entry.publicKey;
        k.fingerprint = entry.fingerprint;
        k.algorithm = entry.algorithm;
        k.encrypted = entry.encrypted;
      }
    }
    SshKeyStore.writeMeta(ctx, list);
    return { entry: entry, error: '' };
  }

  static rename(ctx: common.Context, id: string, name: string): void {
    const list = SshKeyStore.load(ctx);
    for (const k of list) {
      if (k.id === id) {
        k.name = name;
      }
    }
    SshKeyStore.writeMeta(ctx, list);
  }

  /** 删除密钥：先删私钥文件再清元数据，避免中途失败留下可用的孤儿密钥 */
  static remove(ctx: common.Context, id: string): void {
    try {
      fs.unlinkSync(SshKeyStore.pathOf(ctx, id));
    } catch (e) {
      hilog.warn(DOMAIN, TAG, '私钥文件删除失败: %{public}s', JSON.stringify(e));
    }
    const list = SshKeyStore.readMeta(ctx).filter((k: SshKeyEntry): boolean => k.id !== id);
    SshKeyStore.writeMeta(ctx, list);
  }
}
