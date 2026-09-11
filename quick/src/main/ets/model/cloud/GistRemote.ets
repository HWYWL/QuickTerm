// Gist 类远端通道：GitHub Gist 与 Gitee 代码片段。
// 两者 API 结构高度一致（GET /gists/{id}、PATCH /gists/{id} 提交 files 映射），
// 因此共用一份实现，仅 baseUrl / 认证头 / 展示名不同。
// 注意：Gist 文件是平铺的，不支持子目录，文件名统一加 `quickterm-` 前缀。
import { HttpUtil, HttpResult } from './HttpUtil';
import { RemoteFs } from './RemoteFs';

const FILE_PREFIX: string = 'quickterm-';
const PROBE_FILE: string = 'quickterm-probe.txt';

interface GistFileEntry {
  content?: string;
  truncated?: boolean;
  raw_url?: string;
}

interface GistPayload {
  files?: Record<string, GistFileEntry>;
}

// PATCH /gists/{id} 请求体；value 为 null 表示删除该文件
interface GistWriteBody {
  files: Record<string, GistFileEntry | null>;
}

export class GistRemote implements RemoteFs {
  private apiBase: string;
  private gistId: string;
  private token: string;
  private authScheme: string;
  private label: string;

  constructor(apiBase: string, gistId: string, token: string, authScheme: string, label: string) {
    this.apiBase = apiBase.replace(/\/+$/, '');
    this.gistId = gistId.trim();
    this.token = token.trim();
    this.authScheme = authScheme;
    this.label = label;
  }

  kind(): string {
    return this.label;
  }

  private headers(): Record<string, string> {
    const h: Record<string, string> = {
      'Accept': 'application/vnd.github+json',
      'Content-Type': 'application/json',
      'User-Agent': 'QuickTerm-HarmonyOS',
    };
    if (this.token.length > 0) {
      h['Authorization'] = `${this.authScheme} ${this.token}`;
    }
    return h;
  }

  private fileName(logical: string): string {
    return logical === '' ? PROBE_FILE : FILE_PREFIX + logical;
  }

  private async fetchFiles(): Promise<Record<string, GistFileEntry>> {
    const result: HttpResult = await HttpUtil.get(`${this.apiBase}/gists/${this.gistId}`, this.headers());
    if (result.status < 200 || result.status >= 300) {
      throw new Error(`${this.label} 读取失败：` + HttpUtil.errorDetail(result));
    }
    const payload = JSON.parse(result.body) as GistPayload;
    return payload.files ?? {};
  }

  // 拉取单个文件的完整内容（处理 GitHub 对大文件的截断）
  private async fetchContent(entry: GistFileEntry): Promise<string> {
    if (entry.truncated === true && entry.raw_url !== undefined) {
      const raw = await HttpUtil.get(entry.raw_url, this.headers());
      if (raw.status < 200 || raw.status >= 300) {
        throw new Error(`${this.label} 读取原始内容失败：` + HttpUtil.errorDetail(raw));
      }
      return raw.body;
    }
    return entry.content ?? '';
  }

  async test(): Promise<void> {
    if (this.gistId.length === 0) {
      throw new Error('未填写代码片段 ID（可点击「创建代码片段」自动生成）');
    }
    if (this.token.length === 0) {
      throw new Error('未填写访问令牌');
    }
    await this.write('', 'ok');
    const back = await this.read('');
    await this.remove('');
    if (back !== 'ok') {
      throw new Error(`${this.label} 读写校验失败`);
    }
  }

  async read(path: string): Promise<string | null> {
    const files = await this.fetchFiles();
    const entry = files[this.fileName(path)];
    if (entry === undefined) {
      return null;
    }
    return await this.fetchContent(entry);
  }

  async write(path: string, content: string): Promise<void> {
    const files: Record<string, GistFileEntry | null> = {};
    const entry: GistFileEntry = { content: content };
    files[this.fileName(path)] = entry;
    const body: GistWriteBody = { files: files };
    const result = await HttpUtil.patch(`${this.apiBase}/gists/${this.gistId}`, JSON.stringify(body), this.headers());
    if (result.status < 200 || result.status >= 300) {
      throw new Error(`${this.label} 写入失败：` + HttpUtil.errorDetail(result));
    }
  }

  async remove(path: string): Promise<void> {
    const files: Record<string, GistFileEntry | null> = {};
    files[this.fileName(path)] = null;
    const body: GistWriteBody = { files: files };
    const result = await HttpUtil.patch(`${this.apiBase}/gists/${this.gistId}`, JSON.stringify(body), this.headers());
    // 文件本就不存在时服务端可能返回 404 / 422，视为成功
    if (result.status === 404 || result.status === 422) {
      return;
    }
    if (result.status < 200 || result.status >= 300) {
      throw new Error(`${this.label} 删除失败：` + HttpUtil.errorDetail(result));
    }
  }

  // 新建一个私密 Gist，返回其 id（供设置页「创建代码片段」使用）
  async createGist(description: string): Promise<string> {
    if (this.token.length === 0) {
      throw new Error('未填写访问令牌');
    }
    const files: Record<string, GistFileEntry | null> = {};
    const readme: GistFileEntry = { content: 'QuickTerm 会话同步数据，请勿手动编辑。' };
    files['quickterm-readme.txt'] = readme;
    const body: Record<string, Object> = {};
    body['description'] = description;
    body['public'] = false;
    body['files'] = files;
    const result = await HttpUtil.post(`${this.apiBase}/gists`, JSON.stringify(body), this.headers());
    if (result.status < 200 || result.status >= 300) {
      throw new Error(`${this.label} 创建失败：` + HttpUtil.errorDetail(result));
    }
    const payload = JSON.parse(result.body) as Record<string, Object>;
    const id = (payload['id'] as string) ?? '';
    if (id.length === 0) {
      throw new Error(`${this.label} 创建失败：响应中缺少 id`);
    }
    return id;
  }
}

const GITHUB_API: string = 'https://api.github.com';
const GITEE_API: string = 'https://gitee.com/api/v5';

export function createGithubGistRemote(gistId: string, token: string): GistRemote {
  return new GistRemote(GITHUB_API, gistId, token, 'Bearer', 'GitHub Gist');
}

export function createGiteeGistRemote(apiEndpoint: string, gistId: string, token: string): GistRemote {
  const base = apiEndpoint.trim().length > 0 ? apiEndpoint.trim() : GITEE_API;
  return new GistRemote(base, gistId, token, 'token', 'Gitee 代码片段');
}
