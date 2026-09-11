// S3 及兼容对象存储（MinIO / 阿里云 OSS / 腾讯云 COS 等）远端通道。
// 采用 AWS Signature V4 签名，支持 path-style 与 virtual-host-style 寻址。
// 对象键扁平化：根前缀 + `quickterm-` 前缀，无需预建任何“目录”。
import { url as ohUrl } from '@kit.ArkTS';
import { BusinessError } from '@kit.BasicServicesKit';
import { HttpUtil } from './HttpUtil';
import { CloudCrypto } from './CloudCrypto';
import { RemoteFs } from './RemoteFs';
import { S3Config } from './CloudTypes';

// 已解析的目标地址：实际 URL、参与签名的 canonical URI、参与签名的 Host
interface S3Addr {
  url: string;
  canonicalUri: string;
  host: string;
}

const FILE_PREFIX: string = 'quickterm-';
const PROBE_FILE: string = 'quickterm-probe.txt';
const SERVICE: string = 's3';
const ALGORITHM: string = 'AWS4-HMAC-SHA256';

// AWS SigV4 要求的 URI 编码：encodeURIComponent 之外还需转义 !'()*
function awsUriEncode(value: string): string {
  return encodeURIComponent(value)
    .replace(/!/g, '%21')
    .replace(/'/g, '%27')
    .replace(/\(/g, '%28')
    .replace(/\)/g, '%29')
    .replace(/\*/g, '%2A');
}

function encodeKeyPath(key: string): string {
  const parts = key.split('/');
  const out: string[] = [];
  for (const p of parts) {
    out.push(awsUriEncode(p));
  }
  return out.join('/');
}

// Date → 'YYYYMMDDTHHMMSSZ'
function amzDate(d: Date): string {
  return d.toISOString().replace(/[-:]/g, '').replace(/\.\d{3}/, '');
}

function dateStamp(d: Date): string {
  return amzDate(d).substring(0, 8);
}

export class S3Remote implements RemoteFs {
  private config: S3Config;
  private scheme: string = 'https';
  private rawHost: string = '';
  private hostHeader: string = '';
  private remoteRoot: string;

  constructor(config: S3Config, remoteRoot: string) {
    this.config = config;
    this.remoteRoot = remoteRoot.trim();
    const endpoint = config.endpoint.trim();
    try {
      const u = new ohUrl.URL(endpoint);
      this.scheme = u.protocol.replace(':', '');
      this.rawHost = u.hostname;
      const port = u.port;
      const isDefault = port.length === 0
        || (this.scheme === 'https' && port === '443')
        || (this.scheme === 'http' && port === '80');
      this.hostHeader = isDefault ? this.rawHost : `${this.rawHost}:${port}`;
    } catch (e) {
      const err = e as BusinessError;
      throw new Error('S3 Endpoint 解析失败：' + err.message);
    }
  }

  kind(): string {
    return 'S3';
  }

  // 逻辑路径 → 对象键
  private objectKey(logical: string): string {
    const name = logical === '' ? PROBE_FILE : FILE_PREFIX + logical;
    const parts: string[] = [];
    if (this.remoteRoot.length > 0) {
      parts.push(this.remoteRoot);
    }
    parts.push(name);
    return parts.join('/');
  }

  // 对象键 → 完整 URL 与参与签名的 canonical URI
  private resolve(key: string): S3Addr {
    const encodedKey = encodeKeyPath(key);
    if (this.config.virtualHostStyle) {
      const host = `${this.config.bucket}.${this.rawHost}`;
      const portPart = this.hostHeader.indexOf(':') >= 0
        ? this.hostHeader.substring(this.hostHeader.indexOf(':')) : '';
      return {
        url: `${this.scheme}://${host}${portPart}/${encodedKey}`,
        canonicalUri: '/' + encodedKey,
        host: host + portPart,
      };
    }
    const bucket = this.config.bucket.trim();
    const canonicalUri = bucket.length > 0 ? `/${awsUriEncode(bucket)}/${encodedKey}` : '/' + encodedKey;
    return {
      url: `${this.scheme}://${this.hostHeader}${canonicalUri}`,
      canonicalUri: canonicalUri,
      host: this.hostHeader,
    };
  }

  // 构造带签名的请求头
  private sign(method: string, addr: S3Addr, payload: string): Record<string, string> {
    const now = new Date();
    const amz = amzDate(now);
    const stamp = dateStamp(now);
    const payloadHash = CloudCrypto.hex(CloudCrypto.sha256(CloudCrypto.utf8(payload)));

    const headers: Record<string, string> = {};
    headers['x-amz-date'] = amz;
    headers['x-amz-content-sha256'] = payloadHash;
    let signedHeaders = 'host;x-amz-content-sha256;x-amz-date';
    const canonicalHeaderLines: string[] =
      [`host:${addr.host}`, `x-amz-content-sha256:${payloadHash}`, `x-amz-date:${amz}`];
    if (this.config.sessionToken.length > 0) {
      headers['x-amz-security-token'] = this.config.sessionToken;
      signedHeaders += ';x-amz-security-token';
      canonicalHeaderLines.push(`x-amz-security-token:${this.config.sessionToken}`);
    }

    const canonicalRequest = [
      method,
      addr.canonicalUri,
      '',
      canonicalHeaderLines.join('\n') + '\n',
      signedHeaders,
      payloadHash,
    ].join('\n');

    const region = this.config.region.trim().length > 0 ? this.config.region.trim() : 'us-east-1';
    const scope = `${stamp}/${region}/${SERVICE}/aws4_request`;
    const stringToSign = [
      ALGORITHM,
      amz,
      scope,
      CloudCrypto.hex(CloudCrypto.sha256(CloudCrypto.utf8(canonicalRequest))),
    ].join('\n');

    const kDate = CloudCrypto.hmacSha256(CloudCrypto.utf8('AWS4' + this.config.secretAccessKey),
      CloudCrypto.utf8(stamp));
    const kRegion = CloudCrypto.hmacSha256(kDate, CloudCrypto.utf8(region));
    const kService = CloudCrypto.hmacSha256(kRegion, CloudCrypto.utf8(SERVICE));
    const kSigning = CloudCrypto.hmacSha256(kService, CloudCrypto.utf8('aws4_request'));
    const signature = CloudCrypto.hexHmac(kSigning, stringToSign);

    headers['Authorization'] =
      `${ALGORITHM} Credential=${this.config.accessKeyId}/${scope}, SignedHeaders=${signedHeaders}, Signature=${signature}`;
    return headers;
  }

  async test(): Promise<void> {
    if (this.config.endpoint.trim().length === 0 || this.config.bucket.trim().length === 0) {
      throw new Error('未填写 S3 Endpoint 或存储桶');
    }
    await this.write('', 'ok');
    const back = await this.read('');
    await this.remove('');
    if (back !== 'ok') {
      throw new Error('S3 读写校验失败，请检查密钥与桶权限');
    }
  }

  async read(path: string): Promise<string | null> {
    const addr = this.resolve(this.objectKey(path));
    const headers = this.sign('GET', addr, '');
    const result = await HttpUtil.get(addr.url, headers);
    if (result.status === 404) {
      return null;
    }
    if (result.status < 200 || result.status >= 300) {
      throw new Error('S3 读取失败：' + HttpUtil.errorDetail(result));
    }
    return result.body;
  }

  async write(path: string, content: string): Promise<void> {
    const addr = this.resolve(this.objectKey(path));
    const headers = this.sign('PUT', addr, content);
    const result = await HttpUtil.put(addr.url, content, headers);
    if (result.status < 200 || result.status >= 300) {
      throw new Error('S3 写入失败：' + HttpUtil.errorDetail(result));
    }
  }

  async remove(path: string): Promise<void> {
    const addr = this.resolve(this.objectKey(path));
    const headers = this.sign('DELETE', addr, '');
    const result = await HttpUtil.delete(addr.url, headers);
    if (result.status === 404) {
      return;
    }
    if (result.status < 200 || result.status >= 300) {
      throw new Error('S3 删除失败：' + HttpUtil.errorDetail(result));
    }
  }
}
