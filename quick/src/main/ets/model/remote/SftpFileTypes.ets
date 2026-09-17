/**
 * SFTP 文件列表的数据源、双击打开方式的类型判定规则与相关常量。
 * 由 pages/Index.ets 抽出（MVVM 整改 P0）。
 */

import { SftpEntry } from '../Types';
import { T_TEXT_SECONDARY } from '../Theme';

/** SFTP 列表懒加载的预取条数（视口外上下各缓存若干行，滚动时不易露白） */
export const SFTP_LIST_CACHED: number = 6;

/** 远端文本编辑器搜索：单次最多记录的匹配数（防止超长文件把数组铺满导致卡顿） */
export const SFTP_MATCH_LIMIT = 5000;

// ── SFTP 双击打开方式：扩展名初判 + 头部魔数兜底 ────────────────────────────
// 图片：可交给 ImageKit 解码的位图格式。svg 虽归在图片配色里，但它本身是 XML
// 文本，双击应进内置编辑器（在 SFTP_TEXT_EXTS 中），故不列在这里。
export const SFTP_IMAGE_EXTS: string[] = ['png', 'jpg', 'jpeg', 'jpe', 'jfif', 'gif', 'bmp', 'webp', 'ico', 'heic', 'heif', 'avif'];
// 常见文本 / 脚本 / 配置：直接进内置编辑器，省掉一次头部读取
export const SFTP_TEXT_EXTS: string[] = [
  'txt', 'text', 'log', 'md', 'markdown', 'rst', 'csv', 'tsv', 'srt', 'vtt', 'tex',
  'ini', 'conf', 'config', 'cfg', 'json', 'json5', 'jsonc', 'yaml', 'yml', 'toml', 'xml',
  'properties', 'env', 'service', 'desktop', 'list', 'repo', 'pub', 'pem', 'crt', 'csr',
  'sh', 'bash', 'zsh', 'fish', 'ksh', 'bat', 'cmd', 'ps1', 'py', 'pl', 'rb', 'lua', 'tcl', 'r',
  'js', 'mjs', 'cjs', 'ts', 'tsx', 'jsx', 'vue', 'svelte', 'dart',
  'c', 'h', 'cc', 'cpp', 'cxx', 'hpp', 'cs', 'java', 'kt', 'go', 'rs', 'php', 'sql', 'swift', 'scala',
  'html', 'htm', 'css', 'scss', 'less', 'styl', 'svg', 'diff', 'patch', 'lock', 'mk', 'cmake', 'gradle',
];
// 明确的二进制 / 归档 / 媒体 / 办公文档：双击直接下载，不再白试一次文本读取
export const SFTP_BINARY_EXTS: string[] = [
  'zip', 'tar', 'gz', 'tgz', 'bz2', 'xz', '7z', 'rar', 'jar', 'war', 'zst', 'whl', 'apk', 'aab',
  'mp3', 'wav', 'flac', 'ogg', 'aac', 'm4a', 'mp4', 'mkv', 'avi', 'mov', 'webm', 'flv', 'wmv',
  'pdf', 'doc', 'docx', 'xls', 'xlsx', 'ppt', 'pptx', 'odt', 'ods', 'odp',
  'exe', 'dll', 'so', 'dylib', 'a', 'o', 'obj', 'class', 'pyc', 'wasm', 'bin', 'iso', 'img',
  'deb', 'rpm', 'appimage', 'dmg', 'msi', 'pkg', 'snap', 'flatpak',
  'db', 'sqlite', 'sqlite3', 'mdb', 'ttf', 'otf', 'woff', 'woff2', 'eot', 'psd', 'ai', 'sketch',
];
// 无扩展名的常见文本文件名（全小写整名匹配）：Makefile / Dockerfile 这类直接进编辑器
export const SFTP_TEXT_BASENAMES: string[] = [
  'makefile', 'dockerfile', 'cmakelists.txt', 'readme', 'license', 'licence', 'notice', 'changelog',
  'authors', 'contributors', 'gemfile', 'rakefile', 'procfile', 'vagrantfile', 'brewfile',
  '.gitignore', '.gitattributes', '.gitmodules', '.env', '.bashrc', '.bash_profile', '.zshrc',
  '.profile', '.vimrc', '.npmrc', '.editorconfig', '.dockerignore', '.htaccess', '.babelrc',
];

/** 图片查看器上限：超过则拒绝预览（解码后的位图会按最长边降采样，见 decodeSftpImage） */
export const SFTP_IMAGE_MAX_BYTES = 32 * 1024 * 1024;
export const SFTP_IMAGE_MAX_SIDE = 2560;

/** 取小写扩展名（无扩展名返回 ''；以点开头的隐藏文件如 .bashrc 视为无扩展名） */
export function sftpExtOf(name: string): string {
  const lower = name.toLowerCase();
  const dot = lower.lastIndexOf('.');
  return dot > 0 ? lower.substring(dot + 1) : '';
}

/**
 * 按头部字节的十六进制串判断图片类型，返回空串表示"不是已知图片"。
 * 参数来自 Rust 侧 read_file_head 的回传（大写十六进制）。
 */
export function imageKindFromHead(headHex: string): string {
  const h = headHex.toUpperCase();
  if (h.length < 8) {
    return '';
  }
  if (h.startsWith('89504E47')) {
    return 'png';
  }
  if (h.startsWith('FFD8FF')) {
    return 'jpeg';
  }
  if (h.startsWith('47494638')) {
    return 'gif';
  }
  if (h.startsWith('424D')) {
    return 'bmp';
  }
  // WebP：RIFF....WEBP（偏移 8 起为 'WEBP'），只认 RIFF 会把 wav/avi 误判成图片
  if (h.startsWith('52494646') && h.substring(16, 24) === '57454250') {
    return 'webp';
  }
  if (h.startsWith('00000100')) {
    return 'ico';
  }
  // HEIF / AVIF：ISO BMFF 容器，偏移 4 起为 'ftyp'，主品牌见偏移 8
  if (h.substring(8, 16) === '66747970') {
    const brand = h.substring(16, 24);
    if (brand === '61766966' || brand === '68656963' || brand === '68656978'
      || brand === '6D696631' || brand === '6D696632' || brand === '6D736631') {
      return 'heif';
    }
  }
  return '';
}

/**
 * 按文件类型着色的图标颜色（对齐终端 ls 配色习惯）。
 * 图片与文本这两类刻意复用 sftpOpenEntry 的同一份判定集合，避免"图标说是一类、
 * 双击行为却是另一类"的割裂：svg 因按文本打开，这里也不再涂成图片色。
 */
export function entryIconColorOf(e: SftpEntry): ResourceColor {
  if (e.isDir) {
    return '#e2c08d'; // 文件夹：金黄
  }
  const name = e.name.toLowerCase();
  const ext = sftpExtOf(name);
  if (SFTP_IMAGE_EXTS.includes(ext)) {
    return '#d2a8ff'; // 图片：双击进图片查看器
  }
  if (['sh', 'bash', 'zsh', 'fish', 'py', 'pl', 'rb', 'lua', 'js', 'ts', 'run'].includes(ext)) {
    return '#4ade80'; // 脚本：双击进内置编辑器
  }
  if (['zip', 'tar', 'gz', 'tgz', 'bz2', 'xz', '7z', 'rar', 'jar', 'war', 'zst'].includes(ext)) {
    return '#f0883e'; // 压缩包
  }
  if (['mp3', 'wav', 'flac', 'ogg', 'mp4', 'mkv', 'avi', 'mov', 'webm'].includes(ext)) {
    return '#f472b6'; // 音视频
  }
  if (['pdf', 'doc', 'docx', 'xls', 'xlsx', 'ppt', 'pptx'].includes(ext)) {
    return '#79c0ff'; // 办公文档
  }
  if (['conf', 'config', 'ini', 'json', 'yaml', 'yml', 'toml', 'xml', 'env', 'service'].includes(ext)) {
    return '#a5b4fc'; // 配置
  }
  if (SFTP_BINARY_EXTS.includes(ext)) {
    return '#8b949e'; // 其他二进制：双击直接转下载
  }
  // 无扩展名以及未列举的扩展名：与双击行为一致——先嗅探头部，按文本或图片打开
  return T_TEXT_SECONDARY;
}

/**
 * SFTP 目录列表的数据源（配合 List + LazyForEach 懒加载）。
 * 用 ForEach 时 List 会在一次渲染里把「整个目录」的 ListItem 全部建出来，
 * 遇到几千条目的目录会明显卡顿；LazyForEach 只创建视口（含 cachedCount 缓冲）内的节点。
 * 列表始终是整体替换（列目录 / 切标签 / 断开），所以只需要 reload + onDataReloaded。
 */
export class SftpEntryDataSource implements IDataSource {
  private listeners: DataChangeListener[] = [];
  private items: SftpEntry[] = [];

  totalCount(): number {
    return this.items.length;
  }

  getData(index: number): SftpEntry {
    return this.items[index];
  }

  registerDataChangeListener(listener: DataChangeListener): void {
    if (this.listeners.indexOf(listener) < 0) {
      this.listeners.push(listener);
    }
  }

  unregisterDataChangeListener(listener: DataChangeListener): void {
    const pos = this.listeners.indexOf(listener);
    if (pos >= 0) {
      this.listeners.splice(pos, 1);
    }
  }

  reload(items: SftpEntry[]): void {
    this.items = items;
    for (const listener of this.listeners) {
      listener.onDataReloaded();
    }
  }
}
