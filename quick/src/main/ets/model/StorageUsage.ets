/**
 * 存储占用统计与清理（插件中心「存储清理」面板的数据层）。
 *
 * 为什么需要它：应用把四类东西长期写在沙箱里，而**界面上从来没有一处能看到它们各占多少**：
 *   1. `filesDir/quickterm.redb` —— redb 数据库（会话、连接、**凭据/密码**、known_hosts、
 *      命令历史、笔记、设置全在这一个文件里）；
 *   2. `filesDir/recordings/...` —— 会话录像。**最容易失控的一项**：轮转只换新文件，
 *      从不过期删除，录几个月就是几百 MB；
 *   3. `filesDir/logs/` —— ssh-diag.log 等诊断日志；
 *   4. `cacheDir/` 下的传输临时文件（`dl_` / `dldir_` / `dlzip_` / `zm_` / `ul_` / `clip_` /
 *      `qtimg_` / `assets_` / `ops_`）—— 其中 `clip_`、`assets_`、`ops_` 三类**没有任何
 *      清理路径**（真机上会一直堆着，属于真泄漏）。
 *
 * 三条安全边界（改这个文件前先读）：
 *   1. **数据库本体绝不清理**：删了等于把用户所有会话与密码丢掉。只清它旁边那些
 *      `quickterm.redb.bak-v1-*.redb` 迁移备份（那才是可以丢的）。
 *   2. **缓存只删白名单前缀**，绝不整目录清空 —— `cacheDir` 里还有框架自己的缓存
 *      （ArkUI 图片缓存、系统临时文件），清空会引发难以定位的诡异问题。
 *   3. **只删足够旧的临时文件**（默认 10 分钟）：正在进行的传输在 `cacheDir` 里有活跃
 *      临时文件，删掉就是传输失败。这是「清理」与「正在干活」之间唯一可靠的区分方式。
 *
 * 扫描有两道上限（深度 + 条目数）：录像目录是用户可控的树结构，深目录或软链环
 * 会把同步扫描拖死（本模块跑在主线程上）。
 */
import { fileIo as fs, statfs } from '@kit.CoreFileKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { DOMAIN } from '../common/AppConstants';
import { FormatUtil } from './FormatUtil';

/** 递归扫描的最大深度（够覆盖 `group/session/yyyy-MM-dd/` 这种录像层级，再深就是异常结构） */
const SCAN_MAX_DEPTH: number = 6;
/** 单次扫描最多处理多少个条目：防止异常结构（软链环、十万小文件）把主线程拖死 */
const SCAN_MAX_ENTRIES: number = 20000;
/** 清理缓存时只删「静置超过这么久」的文件：正在传输的临时文件不会被误删 */
export const CACHE_MIN_AGE_MS: number = 10 * 60 * 1000;
/** 迁移备份文件名前缀（见 Rust storage/migration.rs 的 backup_timestamp_from_name） */
const REDB_BAK_PREFIX: string = 'quickterm.redb.bak-v1-';
const REDB_FILE: string = 'quickterm.redb';

/** 类别键（面板按它排序与分派清理动作） */
export const SK_REDB: string = 'redb';
export const SK_REDB_BAK: string = 'redbBak';
export const SK_RECORDINGS: string = 'recordings';
export const SK_LOGS: string = 'logs';
export const SK_CACHE: string = 'cache';
export const SK_OTHER: string = 'other';

/**
 * 允许清理的缓存前缀（**白名单**，不是黑名单）。
 * 与 Index 里构造临时路径的前缀一一对应；新增一种临时文件时必须同步加到这里，
 * 否则它会悄悄变成新的泄漏点（这正是 `clip_/assets_/ops_` 的来历）。
 */
const CACHE_PREFIXES: string[] = ['dl_', 'dldir_', 'dlzip_', 'zm_', 'ul_', 'clip_',
  'qtimg_', 'assets_', 'ops_'];

/** 一次目录扫描的汇总 */
export interface DirSize {
  bytes: number;
  files: number;
  /** 最旧/最新文件时间（epoch ms）；空目录为 0 */
  oldestMs: number;
  newestMs: number;
  /** 是否因为条目/深度上限而提前收工（面板要如实说明「这是下限」） */
  truncated: boolean;
  /** 附加明细（目前只有缓存类目用：各前缀各占多少）。其余场景为空串 */
  detail: string;
}

/** 面板里的一行 */
export interface StorageItem {
  key: string;
  label: string;
  path: string;
  bytes: number;
  files: number;
  /** 可否清理。false = 用户数据本体，删了会丢东西 */
  cleanable: boolean;
  /** 一句话说明：这是什么、清了会怎样 */
  note: string;
  oldestMs: number;
  newestMs: number;
  /** 附加明细（目前只有缓存类目用：各前缀各占多少） */
  detail: string;
}

/** 一次完整扫描的结果 */
export interface StorageReport {
  items: StorageItem[];
  /** 沙箱**数据**合计（filesDir；不含 cacheDir） */
  totalBytes: number;
  /** 其中可清理的合计 */
  cleanableBytes: number;
  /** 分区剩余 / 总容量（statfs；拿不到时为 -1） */
  freeBytes: number;
  partitionBytes: number;
  scannedAt: number;
}

/** 清理结果（面板用它显示「清掉多少」） */
export interface CleanResult {
  files: number;
  bytes: number;
}

function emptyDirSize(): DirSize {
  return { bytes: 0, files: 0, oldestMs: 0, newestMs: 0, truncated: false, detail: '' };
}

function emptyClean(): CleanResult {
  return { files: 0, bytes: 0 };
}

/** 空报表：给 @State 初值与组件参数默认值用（面板打开前的占位） */
export function emptyStorageReport(): StorageReport {
  return {
    items: [], totalBytes: 0, cleanableBytes: 0, freeBytes: -1, partitionBytes: -1, scannedAt: 0,
  };
}

/** 扫描累计器（递归过程中就地累加，避免 ArkTS 里到处传可变引用） */
class ScanAcc {
  bytes: number = 0;
  files: number = 0;
  oldestMs: number = 0;
  newestMs: number = 0;
  entries: number = 0;
  truncated: boolean = false;

  addFile(size: number, mtimeMs: number): void {
    this.bytes += size;
    this.files++;
    if (mtimeMs > 0) {
      if (this.oldestMs === 0 || mtimeMs < this.oldestMs) {
        this.oldestMs = mtimeMs;
      }
      if (mtimeMs > this.newestMs) {
        this.newestMs = mtimeMs;
      }
    }
  }

  snapshot(): DirSize {
    return {
      bytes: this.bytes, files: this.files, oldestMs: this.oldestMs,
      newestMs: this.newestMs, truncated: this.truncated, detail: '',
    };
  }
}

/**
 * 递归遍历目录，对每个文件回调；目录在**其子项处理完之后**回调（后序），
 * 这样「删空目录」可以直接挂在 onDirAfter 上，不用第二趟。
 *
 * 注意 mtime 单位：`fs.Stat.mtime` 是**秒**，这里统一乘 1000 变成毫秒
 * （与 view/RecordingDialog.ets 的既有做法一致；漏乘会得到 1970 年的时间）。
 */
function walkFiles(dir: string, depth: number, acc: ScanAcc,
  onFile: (path: string, name: string, mtimeMs: number, size: number) => void,
  onDirAfter: (path: string) => void): void {
  if (depth > SCAN_MAX_DEPTH || acc.entries > SCAN_MAX_ENTRIES) {
    acc.truncated = true;
    return;
  }
  let names: string[] = [];
  try {
    names = fs.listFileSync(dir);
  } catch (e) {
    return;   // 目录不存在 / 无权限：当作空
  }
  for (const name of names) {
    acc.entries++;
    if (acc.entries > SCAN_MAX_ENTRIES) {
      acc.truncated = true;
      return;
    }
    const full = dir + '/' + name;
    let isDir = false;
    let mtimeMs = 0;
    let size = 0;
    try {
      const st = fs.statSync(full);
      isDir = st.isDirectory();
      mtimeMs = st.mtime * 1000;
      size = st.size;
    } catch (e) {
      continue;
    }
    if (isDir) {
      walkFiles(full, depth + 1, acc, onFile, onDirAfter);
      onDirAfter(full);
    } else {
      onFile(full, name, mtimeMs, size);
    }
  }
}

/** 统计一个目录（含子目录）的占用 */
export function scanDirSize(dir: string): DirSize {
  const acc = new ScanAcc();
  walkFiles(dir, 0, acc, (path: string, name: string, mtimeMs: number, size: number): void => {
    acc.addFile(size, mtimeMs);
  }, (path: string): void => {
  });
  return acc.snapshot();
}

/** 单个文件的字节数（不存在返回 0） */
function fileBytes(path: string): number {
  try {
    const st = fs.statSync(path);
    return st.isDirectory() ? 0 : st.size;
  } catch (e) {
    return 0;
  }
}

/** 缓存前缀匹配（返回命中的前缀，未命中返回空串） */
export function cachePrefixOf(name: string): string {
  for (const p of CACHE_PREFIXES) {
    if (name.startsWith(p)) {
      return p;
    }
  }
  return '';
}

/**
 * 统计 cacheDir 下**白名单前缀**的临时产物，并按前缀给出明细。
 * 不匹配白名单的内容一概不统计、不删除（框架自己的缓存就住在同一个目录里）。
 */
export function scanCacheTemp(cacheDir: string): DirSize {
  const acc = new ScanAcc();
  const perPrefix: Map<string, number> = new Map<string, number>();
  let names: string[] = [];
  try {
    names = fs.listFileSync(cacheDir);
  } catch (e) {
    return emptyDirSize();
  }
  for (const name of names) {
    const prefix = cachePrefixOf(name);
    if (prefix.length === 0) {
      continue;
    }
    const full = cacheDir + '/' + name;
    let isDir = false;
    let mtimeMs = 0;
    let size = 0;
    try {
      const st = fs.statSync(full);
      isDir = st.isDirectory();
      mtimeMs = st.mtime * 1000;
      size = st.size;
    } catch (e) {
      continue;
    }
    const before = acc.bytes;
    if (isDir) {
      walkFiles(full, 1, acc, (path: string, n2: string, mt: number, s2: number): void => {
        acc.addFile(s2, mt);
      }, (path: string): void => {
      });
    } else {
      acc.addFile(size, mtimeMs);
    }
    perPrefix.set(prefix, (perPrefix.get(prefix) ?? 0) + (acc.bytes - before));
  }
  // 明细按占用倒序，面板直接读这一行
  const keys: string[] = [];
  perPrefix.forEach((v: number, k: string): void => {
    keys.push(k);
  });
  keys.sort((a: string, b: string): number => (perPrefix.get(b) ?? 0) - (perPrefix.get(a) ?? 0));
  const parts: string[] = [];
  for (const k of keys) {
    parts.push(k + ' ' + FormatUtil.fmtSize(perPrefix.get(k) ?? 0));
  }
  const out = acc.snapshot();
  out.detail = parts.join(' · ');
  return out;
}

/** 迁移备份（`quickterm.redb.bak-v1-*`）合计 */
function scanRedbBackups(filesDir: string): DirSize {
  const acc = new ScanAcc();
  let names: string[] = [];
  try {
    names = fs.listFileSync(filesDir);
  } catch (e) {
    return emptyDirSize();
  }
  for (const name of names) {
    if (!name.startsWith('quickterm.redb') || name.indexOf('.bak-v1-') < 0) {
      continue;
    }
    const full = filesDir + '/' + name;
    try {
      const st = fs.statSync(full);
      if (!st.isDirectory()) {
        acc.addFile(st.size, st.mtime * 1000);
      }
    } catch (e) {
    }
  }
  return acc.snapshot();
}

/**
 * 完整扫描一次。`filesDir`/`cacheDir` 由调用方从 UIAbilityContext 取（本模块不碰上下文）。
 *
 * 「其他」= 沙箱总占用减去已分类的那几项：宁可留一个兜底类目，也不要把没统计到的
 * 空间悄悄藏起来（那会让人以为「加起来不等于总数」是算错了）。
 */
export function scanStorage(filesDir: string, cacheDir: string): StorageReport {
  const redbBytes = fileBytes(filesDir + '/' + REDB_FILE);
  const bak = scanRedbBackups(filesDir);
  const rec = scanDirSize(filesDir + '/recordings');
  const logs = scanDirSize(filesDir + '/logs');
  const cache = scanCacheTemp(cacheDir);
  const sandbox = scanDirSize(filesDir);
  const otherBytes = Math.max(0, sandbox.bytes - redbBytes - bak.bytes - rec.bytes - logs.bytes);

  const items: StorageItem[] = [];
  items.push({
    key: SK_REDB, label: '数据库', path: filesDir + '/' + REDB_FILE,
    bytes: redbBytes, files: redbBytes > 0 ? 1 : 0, cleanable: false,
    note: '会话、连接、密码、known_hosts、命令历史、笔记都在这里。**不能删** —— 删了等于清空全部配置。',
    oldestMs: 0, newestMs: 0, detail: '',
  });
  items.push({
    key: SK_REDB_BAK, label: '数据库迁移备份', path: filesDir,
    bytes: bak.bytes, files: bak.files, cleanable: bak.bytes > 0,
    note: '数据库结构升级前自动留的备份（quickterm.redb.bak-v1-*），升级稳定后就没用了，可以清。',
    oldestMs: bak.oldestMs, newestMs: bak.newestMs, detail: '',
  });
  items.push({
    key: SK_RECORDINGS, label: '会话录像', path: filesDir + '/recordings',
    bytes: rec.bytes, files: rec.files, cleanable: rec.bytes > 0,
    note: rec.files > 0
      ? '轮转只会换新文件、不会过期删除，是这里最容易撑大的一项。'
      : '还没有录像文件。',
    oldestMs: rec.oldestMs, newestMs: rec.newestMs, detail: '',
  });
  items.push({
    key: SK_LOGS, label: '诊断日志', path: filesDir + '/logs',
    bytes: logs.bytes, files: logs.files, cleanable: logs.bytes > 0,
    note: 'ssh-diag.log 等（只在断线/失败时写入）。清掉不影响使用，只是丢了历史排查线索。',
    oldestMs: logs.oldestMs, newestMs: logs.newestMs, detail: '',
  });
  items.push({
    key: SK_CACHE, label: '传输与临时缓存', path: cacheDir,
    bytes: cache.bytes, files: cache.files, cleanable: cache.bytes > 0,
    note: '下载/上传副本、图片缓存、分享图。只清' + (CACHE_MIN_AGE_MS / 60000).toString()
      + ' 分钟前的、且只认白名单前缀，进行中的传输不会被误删。',
    oldestMs: cache.oldestMs, newestMs: cache.newestMs, detail: cache.detail,
  });
  items.push({
    key: SK_OTHER, label: '其他沙箱文件', path: filesDir,
    bytes: otherBytes, files: Math.max(0, sandbox.files - bak.files - rec.files - logs.files
      - (redbBytes > 0 ? 1 : 0)),
    cleanable: false,
    // 真机上看过这一项里都有什么：自定义壁纸（wallpaper_img，6 MB 量级）、旧版本遗留的
    // 库文件（nyaterm.redb）、下载 / 迁移 / 密钥等子目录 —— 全是用户数据，本面板一律不动。
    // 单列而不并入其他类目，就是为了「加起来等于总数」且不把没统计到的东西藏起来
    note: '除上述分类之外的沙箱内容：自定义壁纸、旧版本遗留的库文件、下载/迁移/密钥等子目录。'
      + '都是用户数据，本面板不动它们。',
    oldestMs: 0, newestMs: 0, detail: '',
  });

  let cleanable = 0;
  for (const it of items) {
    if (it.cleanable) {
      cleanable += it.bytes;
    }
  }
  let free = -1;
  let total = -1;
  try {
    free = statfs.getFreeSizeSync(filesDir);
    total = statfs.getTotalSizeSync(filesDir);
  } catch (e) {
    hilog.warn(DOMAIN, 'storage', 'statfs failed: %{public}s', JSON.stringify(e));
  }
  return {
    items: items,
    totalBytes: sandbox.bytes,
    cleanableBytes: cleanable,
    freeBytes: free,
    partitionBytes: total,
    scannedAt: Date.now(),
  };
}

// ── 清理 ────────────────────────────────────────────────────────────────────

/** 删除录像：`keepDays <= 0` 表示全清，否则只删 mtime 早于 N 天的 .log / .raw.log */
export function cleanRecordings(recDir: string, keepDays: number): CleanResult {
  const res = emptyClean();
  const cutoff = keepDays > 0 ? Date.now() - keepDays * 86400000 : Number.MAX_SAFE_INTEGER;
  const acc = new ScanAcc();
  walkFiles(recDir, 0, acc,
    (path: string, name: string, mtimeMs: number, size: number): void => {
      if (name.indexOf('.log') < 0) {
        return;   // 录像目录里只认日志文件，别的（例如用户放的说明）不碰
      }
      if (mtimeMs >= cutoff) {
        return;
      }
      try {
        fs.unlinkSync(path);
        res.files++;
        res.bytes += size;
      } catch (e) {
      }
    },
    (path: string): void => {
      // 后序：子项都处理完了，能删说明已经空了（非空会抛，忽略即可）
      try {
        fs.rmdirSync(path);
      } catch (e) {
      }
    });
  return res;
}

/** 清日志目录里的文件（保留目录本身） */
export function cleanLogs(logDir: string): CleanResult {
  const res = emptyClean();
  const acc = new ScanAcc();
  walkFiles(logDir, 0, acc,
    (path: string, name: string, mtimeMs: number, size: number): void => {
      try {
        fs.unlinkSync(path);
        res.files++;
        res.bytes += size;
      } catch (e) {
      }
    },
    (path: string): void => {
      try {
        fs.rmdirSync(path);
      } catch (e) {
      }
    });
  return res;
}

/** 清迁移备份 */
export function cleanRedbBackups(filesDir: string): CleanResult {
  const res = emptyClean();
  let names: string[] = [];
  try {
    names = fs.listFileSync(filesDir);
  } catch (e) {
    return res;
  }
  for (const name of names) {
    if (!name.startsWith('quickterm.redb') || name.indexOf('.bak-v1-') < 0) {
      continue;
    }
    const full = filesDir + '/' + name;
    let size = 0;
    try {
      const st = fs.statSync(full);
      if (st.isDirectory()) {
        continue;
      }
      size = st.size;
    } catch (e) {
      continue;
    }
    try {
      fs.unlinkSync(full);
      res.files++;
      res.bytes += size;
    } catch (e) {
    }
  }
  return res;
}

/**
 * 清缓存：只删白名单前缀、且静置超过 `minAgeMs` 的内容。
 * 目录也走同一套规则（先看目录自身 mtime，删空目录）。
 */
export function cleanCacheTemp(cacheDir: string, minAgeMs: number): CleanResult {
  const res = emptyClean();
  const cutoff = Date.now() - minAgeMs;
  let names: string[] = [];
  try {
    names = fs.listFileSync(cacheDir);
  } catch (e) {
    return res;
  }
  for (const name of names) {
    if (cachePrefixOf(name).length === 0) {
      continue;
    }
    const full = cacheDir + '/' + name;
    let isDir = false;
    let mtimeMs = 0;
    let size = 0;
    try {
      const st = fs.statSync(full);
      isDir = st.isDirectory();
      mtimeMs = st.mtime * 1000;
      size = st.size;
    } catch (e) {
      continue;
    }
    if (isDir) {
      // 目录：内部逐文件按同一时间线删，再删空目录（活跃传输的目录刚被写过，rmdir 会失败，忽略）
      const acc = new ScanAcc();
      walkFiles(full, 1, acc,
        (p: string, n2: string, mt: number, s2: number): void => {
          if (mt < cutoff) {
            try {
              fs.unlinkSync(p);
              res.files++;
              res.bytes += s2;
            } catch (e) {
            }
          }
        },
        (p: string): void => {
          try {
            fs.rmdirSync(p);
          } catch (e) {
          }
        });
      // walkFiles 只对**递归中遇到的子目录**回调 onDirAfter，传进去的根目录不在其列 ——
      // 少这一次 rmdir，`zm_*` 这类临时目录在清空后会留下一堆空壳（断言抓到的）
      try {
        fs.rmdirSync(full);
      } catch (e) {
      }
      continue;
    }
    if (mtimeMs < cutoff) {
      try {
        fs.unlinkSync(full);
        res.files++;
        res.bytes += size;
      } catch (e) {
      }
    }
  }
  return res;
}
