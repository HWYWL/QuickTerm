// HTTP 辅助：统一 @ohos.net.http 调用、超时与错误信息提取。
import { http } from '@kit.NetworkKit';
import { util } from '@kit.ArkTS';
import { BusinessError } from '@kit.BasicServicesKit';

export interface HttpResult {
  status: number;
  body: string;
}

// 流式请求句柄：调用方可在面板关闭等时机 cancel()，主动中断底层连接。
export class HttpStream {
  private cancelled: boolean = false;
  private abortFn: (() => void) | null = null;

  // 由 sendStream 内部绑定真正的中断动作
  bindAbort(fn: () => void): void {
    this.abortFn = fn;
    if (this.cancelled) {
      fn();
    }
  }

  cancel(): void {
    this.cancelled = true;
    if (this.abortFn !== null) {
      this.abortFn();
      this.abortFn = null;
    }
  }

  isCancelled(): boolean {
    return this.cancelled;
  }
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

  // 流式请求：每收到一段数据就回调 onChunk（已按 UTF-8 解码，跨分片的多字节字符不会乱码）。
  // onChunk 返回 false 表示「已经拿全了」，此时主动断开连接并立即 resolve。
  //
  // 这一点很关键：SSE 服务端发完 `data: [DONE]` 后普遍不会关闭连接（keep-alive），
  // 而 requestInStream 的回调只在连接结束时才触发——如果只等它，请求会一直挂着，
  // 界面就永远停在「生成中」。所以必须由调用方根据 [DONE] 主动收尾。
  //
  // 另有两道兜底：空闲超时（长时间无新数据视为结束）、调用方 cancel()。
  static sendStream(
    method: http.RequestMethod,
    url: string,
    headers: Record<string, string>,
    body: string | null,
    onChunk: (text: string) => boolean,
    timeoutMs: number = 30000,
    stream: HttpStream = new HttpStream(),
  ): Promise<HttpResult> {
    const req = http.createHttp();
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
    const decoder = util.TextDecoder.create('utf-8', { fatal: false, ignoreBOM: true });
    // decodeToString（decodeWithStream 的替代 API）在入参为空数组时按文档返回 undefined，
    // 直接读 .length 会抛 TypeError。这个异常一旦发生在 dataReceive 回调里，会一路抛回
    // http 原生回调栈，导致下面的 settle() 执行不到：Promise 永不结算、连接也不会 destroy，
    // 界面就永久停在「仍在生成…」。这里统一做空值与异常兜底。
    const decodeChunk = (bytes: Uint8Array, stream: boolean): string => {
      try {
        const t: string = decoder.decodeToString(bytes, { stream: stream });
        return (t === undefined || t === null) ? '' : t;
      } catch (e) {
        return '';
      }
    };
    // onChunk 由调用方提供，其内部异常同样绝不能破坏本次结算
    const safeChunk = (text: string): boolean => {
      try {
        return onChunk(text);
      } catch (e) {
        return false;
      }
    };
    // 空闲多久没有任何数据就认为流已结束。
    // 服务端可能既不关连接、也不发 [DONE]、也不给 finish_reason（部分网关如此），
    // 没有这道兜底，Promise 永不结算，界面就一直停在「仍在生成…」。
    // 20s 足以覆盖正常长回答的停顿，SSE 心跳同样会重置这个计时。
    const idleMs = 20000;
    // raw 只在「服务端忽略 stream、直接返回整包 JSON」这条兜底路径上被读取
    // （见 AiClient.chatStream：SSE 正常路径下 full 非空，body 不会再被用到）。
    // 给它设上限，避免长回答流式过程中 `raw += text` 反复整串拷贝，白白占用
    // 主线程——这段回调是跑在 UI 线程上的。
    const rawLimit = 1024 * 1024;
    let raw = '';
    return new Promise<HttpResult>((resolve, reject) => {
      let settled = false;
      let idleTimer = -1;
      const clearIdle = (): void => {
        if (idleTimer !== -1) {
          clearTimeout(idleTimer);
          idleTimer = -1;
        }
      };
      // 统一收尾：只允许结算一次，然后立刻释放连接与监听
      const settle = (status: number, error: string): void => {
        if (settled) {
          return;
        }
        settled = true;
        clearIdle();
        try {
          req.off('dataReceive');
          req.destroy();
        } catch (e) {
          // 连接可能已释放，忽略
        }
        if (error.length > 0) {
          reject(new Error(error));
        } else {
          resolve({ status: status, body: raw });
        }
      };
      const armIdle = (): void => {
        clearIdle();
        idleTimer = setTimeout((): void => {
          idleTimer = -1;
          settle(200, '');
        }, idleMs);
      };
      stream.bindAbort((): void => {
        settle(-1, '');
      });
      // 从请求发出就开始计时：服务端若连上后迟迟不吐数据（或无 [DONE] 也不关连接），
      // 同样需要这道兜底把 Promise 结算掉，否则界面会一直停在「生成中」。
      armIdle();

      req.on('dataReceive', (data: ArrayBuffer): void => {
        if (settled) {
          return;
        }
        armIdle();
        let done = false;
        try {
          const text = decodeChunk(new Uint8Array(data), true);
          if (raw.length < rawLimit) {
            raw += text;
          }
          if (text.length === 0) {
            return;
          }
          if (!safeChunk(text)) {
            done = true;
            // 尾部可能还有解码器没吐出的字节，先冲干净再收尾
            const tail = decodeChunk(new Uint8Array(0), false);
            if (tail.length > 0) {
              if (raw.length < rawLimit) {
                raw += tail;
              }
              safeChunk(tail);
            }
          }
        } catch (e) {
          // 兜底：回调里漏出的任何异常都必须让请求收尾，否则 Promise 永不结算
          done = true;
        }
        if (done) {
          settle(200, '');
        }
      });
      req.requestInStream(url, options, (err: BusinessError, code: number): void => {
        if (err !== undefined && err !== null) {
          settle(code, `网络请求失败（${err.code}）：${err.message}`);
          return;
        }
        // 冲掉解码器里可能残留的尾部字节
        try {
          const tail = decodeChunk(new Uint8Array(0), false);
          if (tail.length > 0) {
            if (raw.length < rawLimit) {
              raw += tail;
            }
            safeChunk(tail);
          }
        } catch (e) {
          // 忽略：绝不能阻止下面的 settle
        }
        settle(code, '');
      });
    });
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
