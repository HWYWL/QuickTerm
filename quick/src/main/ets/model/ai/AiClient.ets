// AI 调用层：直连 OpenAI 兼容的 /chat/completions 接口。
// 主路径为 SSE 流式（stream=true，边收边回调）；服务端忽略 stream 时自动回退到整包解析。
// 复用云同步的 HttpUtil（@kit.NetworkKit 封装），不引入新依赖。
import { http } from '@kit.NetworkKit';
import { HttpUtil, HttpStream } from '../cloud/HttpUtil';
import { AiSettings, AiResolvedTarget, resolveAiTarget } from './AiTypes';

export interface AiChatMessage {
  role: string;      // system | user | assistant | tool
  content: string;
  // assistant 消息携带的工具调用（工具循环中需原样回传给服务端）
  tool_calls?: AiToolCall[];
  // tool 角色消息：本次结果对应的调用 id
  tool_call_id?: string;
}

// ── 工具调用（function calling）────────────────────────────────────────
export interface AiToolFunction {
  name: string;
  arguments: string;   // JSON 字符串，流式时按分片拼接
}

export interface AiToolCall {
  id: string;
  type: string;        // 固定 'function'
  function: AiToolFunction;
}

export interface AiChatResult {
  ok: boolean;
  text: string;
  error: string;
  model: string;
  // 本轮模型发起的工具调用（空数组 = 普通回答）
  toolCalls?: AiToolCall[];
}

interface ChatRequestBody {
  model: string;
  messages: AiChatMessage[];
  stream: boolean;
  tools?: Object[];
  tool_choice?: string;
}

interface ChatRespMessage {
  content?: string;
}

interface ChatRespChoice {
  message?: ChatRespMessage;
}

interface ChatRespError {
  message?: string;
}

interface ChatResponse {
  choices?: ChatRespChoice[];
  error?: ChatRespError;
}

// ── 流式（SSE）响应结构 ────────────────────────────────────────────────
// tool_calls 的流式分片：arguments 会被拆成多段下发，按 index 拼接
interface AiToolFnFrag {
  name?: string;
  arguments?: string;
}

interface AiToolCallFrag {
  index?: number;
  id?: string;
  function?: AiToolFnFrag;
}

interface ChatStreamDelta {
  content?: string;
  // 推理模型（deepseek-reasoner / Qwen3 / GLM-Z1 等）把思考过程单独放在这个字段，
  // 只取 content 会导致思考阶段一个字节都显示不出来。
  reasoning_content?: string;
  tool_calls?: AiToolCallFrag[];
}

interface ChatStreamChoice {
  delta?: ChatStreamDelta;
  message?: ChatRespMessage;   // 少数服务端在最后一片给 message
  finish_reason?: string;
}

interface ChatStreamResponse {
  choices?: ChatStreamChoice[];
  error?: ChatRespError;
}

// 流式请求的两档静默阈值（毫秒）。
// 从发出请求到「首字」之间：首字延迟、以及推理模型先思考再回答的准备时间
// 都可能比较久，这里给足余量，不宜判死。
const FIRST_BYTE_IDLE_MS: number = 30000;
// 已经开始输出正文之后：模型流式输出时 token 间隔通常在百毫秒级，
// 静默这么久基本可以认定这一轮回答已经结束了。
const STREAM_TAIL_IDLE_MS: number = 6000;
// 单次流式请求的绝对上限（毫秒）。上面两档阈值都会随内容增长被重置，这里再挂一个
// 不重置的兜底，保证任何异常路径（服务端持续吐心跳、回调被主线程阻塞等）下请求都
// 一定会结束 —— 一旦有哪条路漏掉，界面上的「仍在生成…」就会一直转圈。
// 取值刻意宽松：正常回答不该被它截断，它只负责兜住异常。
const STREAM_HARD_LIMIT_MS: number = 10 * 60 * 1000;

// 拼接 baseUrl（容忍结尾斜杠）→ /chat/completions
export function chatCompletionsUrl(baseUrl: string): string {
  let b = baseUrl.trim();
  while (b.length > 0 && b.endsWith('/')) {
    b = b.substring(0, b.length - 1);
  }
  return `${b}/chat/completions`;
}

export class AiClient {
  // 当前生效的 provider + model；未配置时返回可读原因
  static targetError(settings: AiSettings): string {
    const t = resolveAiTarget(settings);
    if (t === null) {
      return '请先在 设置 → AI 助手 中选择服务商与模型，并填写 API Key';
    }
    return '';
  }

  static describeTarget(settings: AiSettings): string {
    const t = resolveAiTarget(settings);
    if (t === null) {
      return '未配置';
    }
    return `${t.profile.name} · ${t.model.name}`;
  }

  static async chat(settings: AiSettings, messages: AiChatMessage[]): Promise<AiChatResult> {
    const t: AiResolvedTarget | null = resolveAiTarget(settings);
    if (t === null) {
      return { ok: false, text: '', error: AiClient.targetError(settings), model: '' };
    }
    const url = chatCompletionsUrl(t.profile.baseUrl);
    const headers: Record<string, string> = { 'Content-Type': 'application/json' };
    if (t.profile.apiKey.length > 0) {
      headers['Authorization'] = `Bearer ${t.profile.apiKey}`;
    }
    const body: ChatRequestBody = {
      model: t.model.name,
      messages: messages,
      stream: false,
    };
    try {
      const resp = await HttpUtil.send(
        http.RequestMethod.POST, url, headers, JSON.stringify(body), settings.timeoutMs);
      if (resp.status < 200 || resp.status >= 300) {
        return {
          ok: false, text: '', model: t.model.name,
          error: '请求失败：' + HttpUtil.errorDetail(resp),
        };
      }
      const parsed = JSON.parse(resp.body) as ChatResponse;
      if (parsed.error !== undefined && parsed.error !== null) {
        return {
          ok: false, text: '', model: t.model.name,
          error: '服务端错误：' + ((parsed.error.message as string) ?? '未知错误'),
        };
      }
      const choices = parsed.choices;
      if (choices === undefined || choices.length === 0) {
        return { ok: false, text: '', model: t.model.name, error: '响应中没有内容' };
      }
      const msg = choices[0].message;
      const text = msg === undefined ? '' : ((msg.content as string) ?? '');
      if (text.length === 0) {
        return { ok: false, text: '', model: t.model.name, error: '响应内容为空' };
      }
      return { ok: true, text: text, error: '', model: t.model.name };
    } catch (e) {
      const err = e as Error;
      return { ok: false, text: '', model: t.model.name, error: err.message };
    }
  }

  // 流式对话：每收到一段增量文本就回调一次 onDelta，界面可以边收边显示。
  // 推理模型的思考过程走 onReasoning（未传则丢弃）；stream 句柄可在面板关闭时 cancel()。
  // 返回值的 text 是完整回答（含已回调的增量），调用方以它为准覆盖本地累积，避免丢尾包。
  static async chatStream(
    settings: AiSettings,
    messages: AiChatMessage[],
    onDelta: (delta: string) => void,
    stream: HttpStream,
    onReasoning?: (delta: string) => void,
    tools?: Object[],
  ): Promise<AiChatResult> {
    const emitReasoning = (delta: string): void => {
      if (delta.length > 0 && onReasoning !== undefined) {
        onReasoning(delta);
      }
    };
    const t: AiResolvedTarget | null = resolveAiTarget(settings);
    if (t === null) {
      return { ok: false, text: '', error: AiClient.targetError(settings), model: '' };
    }
    const url = chatCompletionsUrl(t.profile.baseUrl);
    const headers: Record<string, string> = {
      'Content-Type': 'application/json',
      'Accept': 'text/event-stream',
    };
    if (t.profile.apiKey.length > 0) {
      headers['Authorization'] = `Bearer ${t.profile.apiKey}`;
    }
    const body: ChatRequestBody = {
      model: t.model.name,
      messages: messages,
      stream: true,
    };
    if (tools !== undefined && tools.length > 0) {
      body.tools = tools;
      body.tool_choice = 'auto';
    }
    const parser = new SseParser();
    let full = '';
    // 静默看门狗：SSE 没有「流结束」这种事件，服务端也常常既不下发 [DONE]、
    // 又不关连接（keep-alive 一直挂着）。原先这段判定写在 onChunk 回调里，
    // 但服务端一旦沉默就再也进不了回调，判定根本执行不到，最后实际生效的
    // 只有底层 20s 空闲兜底 —— 表现就是「回答早就写完了，圈还要转十几秒」。
    // 改成独立定时器：内容还在增长就重置，超时即主动收尾。
    let stallTimer = -1;
    let gotContent = false;
    const clearStall = (): void => {
      if (stallTimer !== -1) {
        clearTimeout(stallTimer);
        stallTimer = -1;
      }
    };
    const armStall = (): void => {
      clearStall();
      const ms = gotContent ? STREAM_TAIL_IDLE_MS : Math.min(settings.timeoutMs, FIRST_BYTE_IDLE_MS);
      stallTimer = setTimeout((): void => {
        stallTimer = -1;
        // 主动收尾：HttpUtil 会立刻结算，下面按「正常结束」返回已收到的全文
        stream.cancel();
      }, ms);
    };
    // 不随内容重置的绝对时限，见 STREAM_HARD_LIMIT_MS
    let hardTimer = -1;
    const clearHard = (): void => {
      if (hardTimer !== -1) {
        clearTimeout(hardTimer);
        hardTimer = -1;
      }
    };
    try {
      armStall();
      hardTimer = setTimeout((): void => {
        hardTimer = -1;
        stream.cancel();
      }, STREAM_HARD_LIMIT_MS);
      const resp = await HttpUtil.sendStream(
        http.RequestMethod.POST, url, headers, JSON.stringify(body),
        (chunk: string): boolean => {
          parser.push(chunk);
          const rdelta = parser.takeReasoning();
          if (rdelta.length > 0) {
            gotContent = true;
            armStall();
            emitReasoning(rdelta);
          }
          const delta = parser.takeContent();
          if (delta.length > 0) {
            gotContent = true;
            armStall();
            full += delta;
            onDelta(delta);
          }
          // 收到 [DONE] / finish_reason 就告诉 HttpUtil 可以断流了，别等服务端关连接
          return !parser.isDone();
        }, settings.timeoutMs, stream);
      // 流结束后取走拼装完整的工具调用（模型决定调用 exec_command 时 content 为空）
      const toolCalls = parser.takeToolCalls();
      if (stream.isCancelled()) {
        // 一个字节都没拿到就被看门狗收尾：属于等待超时，别伪装成「正常结束」，
        // 否则界面会显示一片空白且没有任何提示。
        if (full.length === 0) {
          return { ok: false, text: '', model: t.model.name, error: '等待模型响应超时，请重试' };
        }
        return { ok: true, text: full, error: '', model: t.model.name, toolCalls: toolCalls };
      }
      if (resp.status < 200 || resp.status >= 300) {
        return {
          ok: false, text: '', model: t.model.name,
          error: '请求失败：' + HttpUtil.errorDetail(resp),
        };
      }
      if (full.length === 0) {
        const serverErr = parser.serverError();
        if (serverErr.length > 0) {
          return { ok: false, text: '', model: t.model.name, error: '服务端错误：' + serverErr };
        }
        // 工具调用轮：正文为空是正常的，调用列表才是本轮的有效产出
        if (toolCalls.length > 0) {
          return { ok: true, text: '', error: '', model: t.model.name, toolCalls: toolCalls };
        }
        // 服务端忽略了 stream=true，返回的是整包 JSON，这里兜底解析一次
        const plain = parseChatContent(resp.body);
        if (plain.length > 0) {
          onDelta(plain);
          return { ok: true, text: plain, error: '', model: t.model.name };
        }
        return { ok: false, text: '', model: t.model.name, error: '响应内容为空' };
      }
      return { ok: true, text: full, error: '', model: t.model.name, toolCalls: toolCalls };
    } catch (e) {
      const err = e as Error;
      if (stream.isCancelled()) {
        return { ok: true, text: full, error: '', model: t.model.name };
      }
      return { ok: false, text: full, model: t.model.name, error: err.message };
    } finally {
      // 无论走哪条分支返回，都不能把看门狗留给下一次请求
      clearStall();
      clearHard();
    }
  }

  // 测试连通性：一条最小请求
  static async testConnection(settings: AiSettings): Promise<AiChatResult> {
    const messages: AiChatMessage[] = [
      { role: 'user', content: 'ping' },
    ];
    return AiClient.chat(settings, messages);
  }
}

// SSE 增量解析器：跨分片按行缓冲。
// OpenAI 兼容接口每片是 `data: {...}\n\n`，分片点会落在 JSON 中间，直接对 chunk 做
// JSON.parse 会失败，必须先按行拼完整再解析。
class SseParser {
  private buffered: string = '';
  private contentBuf: string = '';
  private reasoningBuf: string = '';
  private done: boolean = false;
  private err: string = '';
  // 工具调用分片累积：arguments 常被拆成十几段下发，按 index 归位拼接
  private toolCalls: AiToolCall[] = [];

  push(chunk: string): void {
    if (this.done) {
      return;
    }
    this.buffered += chunk;
    // 用游标扫描，而不是「每切出一行就 substring 一次剩余缓冲」——后者在单块
    // 数据行数较多时是 O(n²) 的整串重分配，且这段逻辑跑在 UI 线程的数据回调
    // 里，会直接把界面拖死。这里只在扫描结束后截断一次。
    let start = 0;
    const total = this.buffered.length;
    while (start < total) {
      const nl = this.buffered.indexOf('\n', start);
      if (nl < 0) {
        break;
      }
      let line = this.buffered.substring(start, nl);
      start = nl + 1;
      if (line.length > 0 && line.endsWith('\r')) {
        line = line.substring(0, line.length - 1);
      }
      // 空行是事件分隔；其余非 data: 行（注释、event: 等）跳过
      if (line.length === 0 || !line.startsWith('data:')) {
        continue;
      }
      const payload = line.substring(5).trim();
      if (payload === '[DONE]') {
        this.done = true;
        break;
      }
      this.parsePayload(payload);
      // parsePayload 可能因 finish_reason 判定流已结束，此时无需再扫剩余行
      if (this.done) {
        break;
      }
    }
    if (start > 0) {
      this.buffered = this.buffered.substring(start);
    }
    this.tryDrainTail();
  }

  // 尝试消费缓冲区里「末尾没有换行」的最后一片数据。
  // 很多服务端把收尾那片（finish_reason 或 [DONE]）发出来时末尾不带换行，
  // 它永远等不到「一行」的边界，就一直躺在缓冲里 —— 内容其实早就写完了，
  // 界面却只能干等到空闲超时才收尾，表现就是「回答写完了、圈还要转很久」。
  // 只在残留本身就是一段完整 JSON（以 } / ] 结尾且能解析成功）时才消费：
  // 被切在半截的 JSON 一定解析失败，会继续留在缓冲里等下一片，不会切错数据。
  private tryDrainTail(): void {
    if (this.done) {
      return;
    }
    const tail = this.buffered.trim();
    if (tail.length === 0 || !tail.startsWith('data:')) {
      return;
    }
    const payload = tail.substring(5).trim();
    if (payload === '[DONE]') {
      this.buffered = '';
      this.done = true;
      return;
    }
    if (payload.length === 0) {
      return;
    }
    const last = payload.charAt(payload.length - 1);
    if (last !== '}' && last !== ']') {
      return;
    }
    try {
      JSON.parse(payload);
    } catch (e) {
      return;
    }
    this.buffered = '';
    this.parsePayload(payload);
  }

  // 取走并清空正文增量（调用方每轮取一次）
  takeContent(): string {
    if (this.contentBuf.length === 0) {
      return '';
    }
    const s = this.contentBuf;
    this.contentBuf = '';
    return s;
  }

  // 取走并清空思考过程增量
  takeReasoning(): string {
    if (this.reasoningBuf.length === 0) {
      return '';
    }
    const s = this.reasoningBuf;
    this.reasoningBuf = '';
    return s;
  }

  // 取走拼装完整的工具调用列表（流结束后调用一次）
  takeToolCalls(): AiToolCall[] {
    const t = this.toolCalls;
    this.toolCalls = [];
    return t;
  }

  // 服务端已发 [DONE]：调用方据此主动断流
  isDone(): boolean {
    return this.done;
  }

  private parsePayload(payload: string): void {
    try {
      const resp = JSON.parse(payload) as ChatStreamResponse;
      if (resp.error !== undefined && resp.error !== null) {
        this.err = (resp.error.message as string) ?? '未知错误';
        return;
      }
      const choices = resp.choices;
      if (choices === undefined || choices.length === 0) {
        return;
      }
      const c = choices[0];
      if (c.delta !== undefined && c.delta !== null) {
        const r = c.delta.reasoning_content;
        if (r !== undefined && r !== null) {
          this.reasoningBuf += r as string;
        }
        const d = c.delta.content;
        if (d !== undefined && d !== null) {
          this.contentBuf += d as string;
        }
        const tcs = c.delta.tool_calls;
        if (tcs !== undefined && tcs !== null) {
          for (const f of tcs) {
            const idx = f.index === undefined || f.index === null ? 0 : f.index;
            while (this.toolCalls.length <= idx) {
              this.toolCalls.push({ id: '', type: 'function', function: { name: '', arguments: '' } });
            }
            const t = this.toolCalls[idx];
            if (f.id !== undefined && f.id !== null && f.id.length > 0) {
              t.id = f.id;
            }
            if (f.function !== undefined && f.function !== null) {
              if (f.function.name !== undefined && f.function.name !== null && f.function.name.length > 0) {
                t.function.name = f.function.name;
              }
              if (f.function.arguments !== undefined && f.function.arguments !== null) {
                t.function.arguments += f.function.arguments;
              }
            }
          }
        }
      } else if (c.message !== undefined && c.message !== null) {
        // 个别服务端最后一片用 message 而非 delta
        const m = c.message.content;
        if (m !== undefined && m !== null) {
          this.contentBuf += m as string;
        }
      }
      // finish_reason 非空表示这一轮回答已经结束，等同于 [DONE]。
      // 只认 `data: [DONE]` 是不够的：不少 OpenAI 兼容服务端（vLLM、OneAPI、
      // 各类自建网关）在最后一片只给 finish_reason，之后既不补 [DONE]
      // 也不关闭连接（keep-alive），界面就会一直停在「仍在生成…」。
      // 注意这里不能提前 return——finish_reason 常常和最后一段 delta 同片下发，
      // 上面已经把内容取出，这里只补一个结束标记。
      const fr = c.finish_reason;
      if (fr !== undefined && fr !== null && (fr as string).length > 0) {
        this.done = true;
      }
    } catch (e) {
      // 心跳 / 注释等非 JSON 行
    }
  }

  serverError(): string {
    return this.err;
  }
}

// 整包响应（服务端忽略 stream 字段）里取 content
function parseChatContent(body: string): string {
  const trimmed = body.trim();
  if (trimmed.length === 0 || trimmed.startsWith('data:')) {
    return '';
  }
  try {
    const parsed = JSON.parse(trimmed) as ChatResponse;
    const choices = parsed.choices;
    if (choices === undefined || choices.length === 0) {
      return '';
    }
    const msg = choices[0].message;
    return msg === undefined ? '' : ((msg.content as string) ?? '');
  } catch (e) {
    return '';
  }
}

// 从回答中提取可插入终端的命令：
// 优先取第一个 ``` 代码块的内容，否则退回整段回答（去掉首尾空白与反引号）。
export function extractInsertableText(answer: string): string {
  const fence = '```';
  const start = answer.indexOf(fence);
  if (start >= 0) {
    const after = answer.substring(start + fence.length);
    // 跳过代码块语言标注所在的首行
    const nl = after.indexOf('\n');
    const body = nl >= 0 ? after.substring(nl + 1) : after;
    const end = body.indexOf(fence);
    const code = end >= 0 ? body.substring(0, end) : body;
    return code.trim();
  }
  return answer.replace(/`/g, '').trim();
}

// 回答里是否含多行命令（插入前给用户提示）
export function isMultiLineCommand(text: string): boolean {
  return text.indexOf('\n') >= 0;
}
