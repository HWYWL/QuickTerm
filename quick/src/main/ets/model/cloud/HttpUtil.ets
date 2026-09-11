// HTTP 辅助：统一 @ohos.net.http 调用、超时与错误信息提取。
import { http } from '@kit.NetworkKit';
import { BusinessError } from '@kit.BasicServicesKit';

export interface HttpResult {
  status: number;
  body: string;
}

export class HttpUtil {
  // 发送请求；网络层异常（DNS/超时/证书）会抛出带可读信息的 Error
  static async send(
    method: http.RequestMethod,
    url: string,
    headers: Record<string, string>,
    body: string | null,
    timeoutMs: number = 30000,
  ): Promise<HttpResult> {
    const req = http.createHttp();
    try {
      const options: http.HttpRequestOptions = {
        method: method,
        header: headers,
        connectTimeout: Math.min(timeoutMs, 30000),
        readTimeout: Math.max(timeoutMs, 30000),
        expectDataType: http.HttpDataType.STRING,
      };
      if (body !== null) {
        options.extraData = body;
      }
      const resp = await req.request(url, options);
      const raw: string = typeof resp.result === 'string' ? resp.result as string : '';
      return { status: resp.responseCode, body: raw };
    } catch (e) {
      const err = e as BusinessError;
      throw new Error(`网络请求失败（${err.code}）：${err.message}`);
    } finally {
      req.destroy();
    }
  }

  static get(url: string, headers: Record<string, string> = {}, timeoutMs: number = 30000): Promise<HttpResult> {
    return HttpUtil.send(http.RequestMethod.GET, url, headers, null, timeoutMs);
  }

  static put(url: string, body: string, headers: Record<string, string> = {}): Promise<HttpResult> {
    return HttpUtil.send(http.RequestMethod.PUT, url, headers, body);
  }

  static post(url: string, body: string, headers: Record<string, string> = {}): Promise<HttpResult> {
    return HttpUtil.send(http.RequestMethod.POST, url, headers, body);
  }

  static patch(url: string, body: string, headers: Record<string, string> = {}): Promise<HttpResult> {
    return HttpUtil.send(http.RequestMethod.PATCH, url, headers, body);
  }

  static delete(url: string, headers: Record<string, string> = {}): Promise<HttpResult> {
    return HttpUtil.send(http.RequestMethod.DELETE, url, headers, null);
  }

  // 从响应体里提取服务端错误描述（JSON 结构各异，尽力而为）
  static errorDetail(result: HttpResult): string {
    const body = result.body;
    if (body.length === 0) {
      return `HTTP ${result.status}`;
    }
    try {
      const o = JSON.parse(body) as Record<string, Object>;
      const message = (o['message'] as string) ?? (o['error'] as string) ?? '';
      if (message.length > 0) {
        return `HTTP ${result.status}：${message}`;
      }
    } catch (e) {
      // 非 JSON 响应，退回原文本
    }
    const trimmed = body.length > 200 ? body.substring(0, 200) + '…' : body;
    return `HTTP ${result.status}：${trimmed}`;
  }
}
