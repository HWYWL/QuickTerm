// 云同步密码学：主密码派生快照密钥 + AES-256-GCM 加解密 + SHA-256 摘要。
// 快照密钥 = SHA-256("quickterm-cloud-snapshot-v1:" || 主密码)，与桌面版 QuickTerm
// 的 cloud_sync 快照密钥前缀保持一致，便于后续与桌面端云端数据互通。
// 密文布局：iv(12B) || ciphertext || authTag(16B)，整体 base64 后上传。
import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { util } from '@kit.ArkTS';

const SNAPSHOT_KEY_PREFIX: string = 'quickterm-cloud-snapshot-v1:';
const GCM_IV_LEN: number = 12;
const GCM_TAG_LEN: number = 16;
const AES_ALG: string = 'AES256|GCM|NoPadding';

// 主密码只存在于内存；进程重启后需用户重新解锁。
let masterPassword: string = '';
// 派生密钥缓存（主密码变更 / 清除时失效）
let cachedKey: Uint8Array | null = null;

export class CloudCrypto {
  static setMasterPassword(password: string): void {
    masterPassword = password;
  }

  static getMasterPassword(): string {
    return masterPassword;
  }

  static hasMasterPassword(): boolean {
    return masterPassword.length > 0;
  }

  static clearMasterPassword(): void {
    masterPassword = '';
    cachedKey = null;
  }

  // SHA-256 摘要（同步）
  static sha256(input: Uint8Array): Uint8Array {
    const md = cryptoFramework.createMd('SHA256');
    md.updateSync({ data: input });
    return md.digestSync().data;
  }

  // HMAC-SHA256（自行实现，避免 syscrypto HMAC 对短密钥的长度限制；
  // S3 SigV4 派生过程中会出现 's3' 这类 2 字节密钥）
  static hmacSha256(key: Uint8Array, data: Uint8Array): Uint8Array {
    const blockSize = 64;
    let k = key;
    if (k.length > blockSize) {
      k = CloudCrypto.sha256(k);
    }
    const pad = new Uint8Array(blockSize);
    pad.set(k, 0);
    const inner = new Uint8Array(blockSize + data.length);
    const outer = new Uint8Array(blockSize + 32);
    for (let i = 0; i < blockSize; i++) {
      inner[i] = pad[i] ^ 0x36;
      outer[i] = pad[i] ^ 0x5c;
    }
    inner.set(data, blockSize);
    outer.set(CloudCrypto.sha256(inner), blockSize);
    return CloudCrypto.sha256(outer);
  }

  // UTF-8 文本的字节（HMAC / 摘要入参）
  static utf8(text: string): Uint8Array {
    return new util.TextEncoder().encodeInto(text);
  }

  static utf8Decode(bytes: Uint8Array): string {
    return new util.TextDecoder().decodeToString(bytes);
  }

  static hexHmac(key: Uint8Array, text: string): string {
    return CloudCrypto.hex(CloudCrypto.hmacSha256(key, CloudCrypto.utf8(text)));
  }

  // 从主密码派生 32 字节快照密钥
  static deriveKey(password: string): Uint8Array {
    const prefix = new util.TextEncoder().encodeInto(SNAPSHOT_KEY_PREFIX);
    const pwd = new util.TextEncoder().encodeInto(password);
    const merged = new Uint8Array(prefix.length + pwd.length);
    merged.set(prefix, 0);
    merged.set(pwd, prefix.length);
    return CloudCrypto.sha256(merged);
  }

  // 当前会话密钥（首次使用时派生并缓存）
  static currentKey(): Uint8Array {
    if (cachedKey === null) {
      cachedKey = CloudCrypto.deriveKey(CloudCrypto.getMasterPassword());
    }
    return cachedKey;
  }

  // AES-256-GCM 加密 → iv || ciphertext || tag
  static async encrypt(key: Uint8Array, plain: Uint8Array): Promise<Uint8Array> {
    const iv = cryptoFramework.createRandom().generateRandomSync(GCM_IV_LEN).data;
    const params: cryptoFramework.GcmParamsSpec = {
      algName: 'GcmParamsSpec',
      iv: { data: iv },
      aad: { data: new Uint8Array(0) },
      authTag: { data: new Uint8Array(GCM_TAG_LEN) },
    };
    const cipher = cryptoFramework.createCipher(AES_ALG);
    const symKey = await cryptoFramework.createSymKeyGenerator('AES256').convertKey({ data: key });
    await cipher.init(cryptoFramework.CryptoMode.ENCRYPT_MODE, symKey, params);
    // GCM 模式下 doFinal() 的输出为「密文 || authTag(末 16 字节)」，
    // 无需 getAuthTag()；整体布局 iv(12B) || 密文 || tag(16B)。
    const out = (await cipher.doFinal({ data: plain })).data;
    const combined = new Uint8Array(GCM_IV_LEN + out.length);
    combined.set(iv, 0);
    combined.set(out, GCM_IV_LEN);
    return combined;
  }

  // AES-256-GCM 解密（输入为 encrypt 的产物）
  static async decrypt(key: Uint8Array, blob: Uint8Array): Promise<Uint8Array> {
    if (blob.length < GCM_IV_LEN + GCM_TAG_LEN) {
      throw new Error('快照密文长度不足');
    }
    const iv = blob.slice(0, GCM_IV_LEN);
    const tag = blob.slice(blob.length - GCM_TAG_LEN);
    const body = blob.slice(GCM_IV_LEN, blob.length - GCM_TAG_LEN);
    const params: cryptoFramework.GcmParamsSpec = {
      algName: 'GcmParamsSpec',
      iv: { data: iv },
      aad: { data: new Uint8Array(0) },
      authTag: { data: tag },
    };
    const cipher = cryptoFramework.createCipher(AES_ALG);
    const symKey = await cryptoFramework.createSymKeyGenerator('AES256').convertKey({ data: key });
    await cipher.init(cryptoFramework.CryptoMode.DECRYPT_MODE, symKey, params);
    return (await cipher.doFinal({ data: body })).data;
  }

  // 主密码校验令牌：用派生密钥加密固定明文，解锁时比对
  static async makeVerifyToken(password: string): Promise<string> {
    const key = CloudCrypto.deriveKey(password);
    const plain = new util.TextEncoder().encodeInto('quickterm-master-password-check-v1');
    return CloudCrypto.toBase64(await CloudCrypto.encrypt(key, plain));
  }

  static async verifyPassword(password: string, token: string): Promise<boolean> {
    if (token.length === 0) {
      return true;
    }
    try {
      const key = CloudCrypto.deriveKey(password);
      const plain = await CloudCrypto.decrypt(key, CloudCrypto.fromBase64(token));
      const text = new util.TextDecoder().decodeToString(plain);
      return text === 'quickterm-master-password-check-v1';
    } catch (e) {
      return false;
    }
  }

  static toBase64(bytes: Uint8Array): string {
    return new util.Base64Helper().encodeToStringSync(bytes);
  }

  static fromBase64(text: string): Uint8Array {
    return new util.Base64Helper().decodeSync(text);
  }

  // UTF-8 文本 → base64（快照序列化用）
  static textToBase64(text: string): string {
    return CloudCrypto.toBase64(new util.TextEncoder().encodeInto(text));
  }

  static base64ToText(text: string): string {
    return new util.TextDecoder().decodeToString(CloudCrypto.fromBase64(text));
  }

  // 字节 → 小写十六进制（payload 哈希展示用）
  static hex(bytes: Uint8Array): string {
    let out = '';
    for (let i = 0; i < bytes.length; i++) {
      const v = bytes[i].toString(16);
      out += v.length === 1 ? '0' + v : v;
    }
    return out;
  }

  static hashText(text: string): string {
    return CloudCrypto.hex(CloudCrypto.sha256(new util.TextEncoder().encodeInto(text)));
  }
}
