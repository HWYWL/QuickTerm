// WebDAV 远端通道。
// 采用「扁平命名」策略：所有文件直接放在 endpoint + root 目录下，文件名统一加
// `quickterm-` 前缀。这样可以完全避开 MKCOL / PROPFIND 这类鸿蒙 HTTP 栈不支持的
// 自定义方法（RequestMethod 仅含标准 8 种），只需 root 目录已存在即可（留空 = 根目录）。
import { HttpUtil } from './HttpUtil';
import { CloudCrypto } from './CloudCrypto';
import { RemoteFs, encodePath, trimSlash } from './RemoteFs';
import { WebdavConfig } from './CloudTypes';

const FILE_PREFIX: string = 'quickterm-';
const PROBE_FILE: string = 'quickterm-probe.txt';

export class WebdavRemote implements RemoteFs {
  private config: WebdavConfig;
  private base: string;
  private authHeader: string;

  constructor(config: WebdavConfig, remoteRoot: string) {
    this.config = config;
    const parts: string[] = [trimSlash(config.endpoint.trim())];
    const root = trimSlash(config.root.trim());
    if (root.length > 0) {
      const rr = trimSlash(remoteRoot.trim());
      parts.push(root + (rr.length > 0 ? '/' + rr : ''));
    } else {
      const rr = trimSlash(remoteRoot.trim());
      if (rr.length > 0) {
        parts.push(rr);
      }
    }
    this.base = trimSlash(parts.join('/'));
    this.authHeader = 'Basic ' + CloudCrypto.textToBase64(config.username + ':' + config.password);
  }

  kind(): string {
    return 'WebDAV';
  }

  private headers(): Record<string, string> {
    const h: Record<string, string> = {};
    if (this.config.username.length > 0) {
      h['Authorization'] = this.authHeader;
    }
    return h;
  }

  private url(logical: string): string {
    const name = logical === '' ? PROBE_FILE : FILE_PREFIX + logical;
    return this.base + '/' + encodePath(name);
  }

  async test(): Promise<void> {
    if (this.config.endpoint.trim().length === 0) {
      throw new Error('未填写 WebDAV 服务地址');
    }
    await this.write('', 'ok');
    const back = await this.read('');
    await this.remove('');
    if (back !== 'ok') {
      throw new Error('WebDAV 读写校验失败，请检查目录权限');
    }
  }

  async read(path: string): Promise<string | null> {
    const result = await HttpUtil.get(this.url(path), this.headers());
    if (result.status === 404) {
      return null;
    }
    if (result.status < 200 || result.status >= 300) {
      throw new Error('WebDAV 读取失败：' + HttpUtil.errorDetail(result));
    }
    return result.body;
  }

  async write(path: string, content: string): Promise<void> {
    const headers = this.headers();
    headers['Content-Type'] = 'application/octet-stream';
    const result = await HttpUtil.put(this.url(path), content, headers);
    if (result.status < 200 || result.status >= 300) {
      throw new Error('WebDAV 写入失败：' + HttpUtil.errorDetail(result)
        + '（请确认远端目录已存在且有写入权限）');
    }
  }

  async remove(path: string): Promise<void> {
    const result = await HttpUtil.delete(this.url(path), this.headers());
    // 404 视为已删除
    if (result.status === 404) {
      return;
    }
    if (result.status < 200 || result.status >= 300) {
      throw new Error('WebDAV 删除失败：' + HttpUtil.errorDetail(result));
    }
  }
}
