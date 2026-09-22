/**
 * 配置迁移包（隔空传送「一抓一放」）。
 *
 * 这里只做两件纯逻辑的事，不碰 UI、不碰 Share Kit：
 *   1. 打包 / 解包的格式与加密 —— 口令派生密钥 + AES-256-GCM（密码学原语复用 CloudCrypto）。
 *   2. **只新增**的合并判重 —— 与「导入连接」的覆盖语义刻意分开（那是同 id 覆盖）。
 *
 * 为什么用口令，而不是本机那套凭据：`.credkey` 是首次运行随机生成的 32 字节、只存在本机，
 * 迁移到另一台设备根本解不开（会话密码、AI Key 全会变成空串）。口令两端各输一次，
 * 包本身是密文，因此可以安全地走系统分享通道（隔空传送 / 文件 / 云盘）。
 *
 * 判重口径（产品定的）：
 *   id 相同 → 跳过；
 *   id 不同，但 name + host + port + user 四项全同 → 也跳过。
 * 只按 id 判是不够的：id 是各设备自己生成的 UUID，同一台服务器在两台设备上会是两条
 * 不同 id 的记录，只按 id 判等于不判，迁移一次就多一份重复条目。
 */
import { CloudCrypto } from '../cloud/CloudCrypto';
import { Session } from '../Session';
import { HighlightRule, Snippet } from '../Types';

/** 包标识：解包时据此确认「这是我们自己的迁移包」，而不是随便一个 JSON */
export const MIGRATION_KIND: string = 'quickterm-migration';
/** 包格式版本：以后字段变了靠它做兼容分支 */
export const MIGRATION_VERSION: number = 1;
/** 迁移包文件后缀（沙箱文件与文件选择器都用它） */
export const MIGRATION_SUFFIX: string = '.qtmig';

/**
 * 默认传输口令（两端同一个 App → 同一个常量 → 派生同一把密钥，收发无需任何手输）。
 *
 * 取舍说明：口令固定意味着**任何拿到迁移包文件的人都能解开它**（包里有会话密码）。
 * 换来的是「零交互一抓一放」。若哪天要收紧，只需让两端各自可填口令（面板上曾有过输入框），
 * 本常量退回成默认值即可 —— 加解密与判重逻辑一行都不用改。
 */
export const DEFAULT_MIGRATION_PASS: string = '2byA57Bg-,oi$Iw.Q&5&';
/**
 * 密钥派生前缀。与云同步快照刻意用**不同**前缀：同一个口令在两处派生出不同密钥，
 * 一处泄露不会影响另一处（密钥分离，避免复用）。
 */
const KDF_PREFIX: string = 'quickterm-migration-v1:';

/** 一个会话的序列化形态：就是会话对象的 JSON，解密后交回 Session.fromObject 还原 */
export interface MigrationPayload {
  kind: string;
  version: number;
  exportedAt: string;    // ISO 时间
  appVersion: string;    // 打包容器的版本，排出问题时好对账
  fromDevice: string;    // 来源设备名（对端展示「收到来自 X 的配置」）
  sessions: object[];    // 会话（含密码，明文只在**密文内部**）
  extraGroups: string[]; // 自建分组名（空分组）
  snippets: Snippet[];   // 命令片段
  favorites: string[];   // SFTP 收藏路径
  highlightRules: HighlightRule[]; // 文本高亮规则
}

/** 明文信封（包文件本身就是一段 JSON 文本，便于诊断与将来兼容） */
interface MigrationEnvelope {
  kind: string;
  version: number;
  cipher: string;      // 'AES-256-GCM'
  kdf: string;         // 人可读的派生说明
  exportedAt: string;
  fromDevice: string;
  data: string;        // base64(iv || 密文 || tag)
}

/** 合并结果：新增了哪些、跳过了多少（跳过 = 已存在，按判重口径） */
export interface MergeOutcome<T> {
  added: T[];
  skipped: number;
}

export class MigrationCrypto {
  /** 口令 → 32 字节密钥（与设备无关，所以两端同口令就能互解） */
  static deriveKey(passphrase: string): Uint8Array {
    const prefix = CloudCrypto.utf8(KDF_PREFIX);
    const pass = CloudCrypto.utf8(passphrase);
    const merged = new Uint8Array(prefix.length + pass.length);
    merged.set(prefix, 0);
    merged.set(pass, prefix.length);
    return CloudCrypto.sha256(merged);
  }

  /** 明文载荷 → 包文件文本（含信封头，损坏/口令错都能给出明确原因） */
  static async seal(payloadJson: string, passphrase: string, fromDevice: string,
    appVersion: string): Promise<string> {
    const key = MigrationCrypto.deriveKey(passphrase);
    const blob = await CloudCrypto.encrypt(key, CloudCrypto.utf8(payloadJson));
    const envelope: MigrationEnvelope = {
      kind: MIGRATION_KIND,
      version: MIGRATION_VERSION,
      cipher: 'AES-256-GCM',
      kdf: 'sha256(' + KDF_PREFIX + '||口令)',
      exportedAt: new Date().toISOString(),
      fromDevice: fromDevice,
      data: CloudCrypto.toBase64(blob),
    };
    return JSON.stringify(envelope);
  }

  /**
   * 包文件文本 → 明文载荷 JSON。
   * 口令错 / 不是本应用的包 / 文件被改动，都会抛出——调用方把它翻成用户能懂的提示。
   */
  static async open(envelopeText: string, passphrase: string): Promise<string> {
    const env = MigrationCrypto.parseEnvelope(envelopeText);
    if (env === null) {
      throw new Error('不是 QuickTerm 配置包');
    }
    if (env.version > MIGRATION_VERSION) {
      throw new Error('配置包版本（' + env.version + '）高于本应用支持的版本');
    }
    const key = MigrationCrypto.deriveKey(passphrase);
    const plain = await CloudCrypto.decrypt(key, CloudCrypto.fromBase64(env.data));
    return CloudCrypto.utf8Decode(plain);
  }

  /** 只读信封头（不解密）：用于在界面上先显示「来自哪台设备、什么时候导出的」 */
  static parseEnvelope(text: string): MigrationEnvelope | null {
    try {
      const o = JSON.parse(text) as Record<string, Object>;
      const kind = o['kind'] as string;
      if (kind !== MIGRATION_KIND) {
        return null;
      }
      const env: MigrationEnvelope = {
        kind: kind,
        version: (o['version'] as number) ?? 1,
        cipher: (o['cipher'] as string) ?? '',
        kdf: (o['kdf'] as string) ?? '',
        exportedAt: (o['exportedAt'] as string) ?? '',
        fromDevice: (o['fromDevice'] as string) ?? '',
        data: (o['data'] as string) ?? '',
      };
      return env.data.length > 0 ? env : null;
    } catch (e) {
      return null;
    }
  }
}

// ── 判重键 ────────────────────────────────────────────────────────────────
// 每个对象给出一组「身份键」，键集合有交集即视为同一个（只新增，不覆盖）。
// 用 \u0001 做分隔符：它不可能出现在用户输入的字段里，避免拼接歧义。

/** 会话的身份键：id，以及 name+host+port+user 四元组 */
export function sessionKeys(s: Session): string[] {
  return [
    'id\u0001' + s.id,
    'k\u0001' + s.name + '\u0001' + s.host + '\u0001' + s.port + '\u0001' + s.user,
  ];
}

export function snippetKeys(s: Snippet): string[] {
  return ['id\u0001' + s.id, 'k\u0001' + s.name + '\u0001' + s.command];
}

export function highlightRuleKeys(r: HighlightRule): string[] {
  return ['id\u0001' + r.id, 'k\u0001' + r.name + '\u0001' + r.pattern];
}

export function favoriteKeys(path: string): string[] {
  return ['k\u0001' + path];
}

// ── 只新增合并 ────────────────────────────────────────────────────────────
// 三个函数结构一样，只是类型不同；不抽泛型是为了让 ArkTS 的类型推断没有歧义
// （每处都显式标注回调签名，改判重口径时只需改上面那组 keys 函数）。

/** 会话：已存在（id 或四元组命中）跳过，其余追加 */
export function mergeSessions(existing: Session[], incoming: Session[]): MergeOutcome<Session> {
  const seen = new Set<string>();
  for (const s of existing) {
    for (const k of sessionKeys(s)) {
      seen.add(k);
    }
  }
  const added: Session[] = [];
  let skipped = 0;
  for (const s of incoming) {
    const keys = sessionKeys(s);
    let dup = false;
    for (const k of keys) {
      if (seen.has(k)) {
        dup = true;
        break;
      }
    }
    if (dup) {
      skipped++;
      continue;
    }
    // 同批次内也要去重：一个包里理论上可能带两条相同的会话
    for (const k of keys) {
      seen.add(k);
    }
    added.push(s);
  }
  return { added: added, skipped: skipped };
}

export function mergeSnippets(existing: Snippet[], incoming: Snippet[]): MergeOutcome<Snippet> {
  const seen = new Set<string>();
  for (const s of existing) {
    for (const k of snippetKeys(s)) {
      seen.add(k);
    }
  }
  const added: Snippet[] = [];
  let skipped = 0;
  for (const s of incoming) {
    const keys = snippetKeys(s);
    let dup = false;
    for (const k of keys) {
      if (seen.has(k)) {
        dup = true;
        break;
      }
    }
    if (dup) {
      skipped++;
      continue;
    }
    for (const k of keys) {
      seen.add(k);
    }
    added.push(s);
  }
  return { added: added, skipped: skipped };
}

export function mergeHighlightRules(existing: HighlightRule[], incoming: HighlightRule[]):
  MergeOutcome<HighlightRule> {
  const seen = new Set<string>();
  for (const r of existing) {
    for (const k of highlightRuleKeys(r)) {
      seen.add(k);
    }
  }
  const added: HighlightRule[] = [];
  let skipped = 0;
  for (const r of incoming) {
    const keys = highlightRuleKeys(r);
    let dup = false;
    for (const k of keys) {
      if (seen.has(k)) {
        dup = true;
        break;
      }
    }
    if (dup) {
      skipped++;
      continue;
    }
    for (const k of keys) {
      seen.add(k);
    }
    added.push(r);
  }
  return { added: added, skipped: skipped };
}

/** 收藏路径：字符串本身即身份 */
export function mergeFavorites(existing: string[], incoming: string[]): MergeOutcome<string> {
  const seen = new Set<string>();
  for (const p of existing) {
    for (const k of favoriteKeys(p)) {
      seen.add(k);
    }
  }
  const added: string[] = [];
  let skipped = 0;
  for (const p of incoming) {
    if (p.length === 0) {
      continue;
    }
    const keys = favoriteKeys(p);
    let dup = false;
    for (const k of keys) {
      if (seen.has(k)) {
        dup = true;
        break;
      }
    }
    if (dup) {
      skipped++;
      continue;
    }
    for (const k of keys) {
      seen.add(k);
    }
    added.push(p);
  }
  return { added: added, skipped: skipped };
}

/** 分组名：并集（分组没有 id 之外的语义，重名即同一个） */
export function mergeGroups(existing: string[], incoming: string[]): string[] {
  const out = existing.slice();
  for (const g of incoming) {
    if (g.length > 0 && !out.includes(g)) {
      out.push(g);
    }
  }
  return out;
}
