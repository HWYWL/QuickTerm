// AI 助手数据类型：Provider 配置、模型、终端 AI 动作。
// 字段语义对齐 Rust 侧 config/settings/ai.rs 的 AiSettings（provider_credentials /
// models / terminal_ai_actions），便于后续与桌面端配置互通。
// 说明：鸿蒙端 AI 走 ArkTS 直连 OpenAI 兼容 HTTP 接口，不依赖 Rust 侧 genai 运行时
// （core/ai 未参与编译，见 core/mod.rs）。

export const AI_SCHEMA_VERSION: number = 1;

// ── Provider（OpenAI 兼容端点）──────────────────────────────────────────
export interface AiProviderProfile {
  id: string;
  name: string;
  baseUrl: string;
  apiKey: string;
  enabled: boolean;
}

// ── 模型（归属某个 Provider）────────────────────────────────────────────
export interface AiModelItem {
  id: string;        // `${profileId}:${name}`
  profileId: string;
  name: string;
}

// ── 终端 AI 动作（对齐 AiCustomActionConfig）────────────────────────────
export interface AiCustomAction {
  id: string;
  name: string;
  prompt: string;
  enabled: boolean;
}

// ── 问答历史（对齐 Rust 侧 record_history）──────────────────────────────
export interface AiHistoryEntry {
  timestampMs: number;
  actionName: string;
  model: string;
  question: string;
  answer: string;
  ok: boolean;
}

// ── 会话轮次（多轮追问的单元）────────────────────────────────────────────
// question 是展示给用户的问题原文；prompt 是实际发给模型的内容——首轮会把终端
// 选中内容拼在后面，追问时不会，两者并不相同，所以分开保存。
export interface AiTurn {
  question: string;
  prompt: string;
  answer: string;
  reasoning: string;
  error: string;
  // 被「停止生成」中断的轮次：回答是半截的。仍然展示，但不能作为上下文回灌，
  // 否则模型会把一段没写完的内容当成已完成的结论接着往下说。
  incomplete: boolean;
}

// 回灌给模型的历史轮数上限。assistant 回答动辄上万字，全量回灌会迅速撑爆上下文
// 窗口，首字延迟也会被拖长；只带最近若干轮既能支撑追问的指代，代价也可控。
export const AI_MAX_CTX_TURNS: number = 8;

export const DEFAULT_SYSTEM_PROMPT: string =
  '你是终端运维助手。回答简洁直接，可执行的命令请放在代码块中，并说明风险。';

// ── AI 工具调用（function calling）──────────────────────────────────────
// 工具名：在用户当前 SSH 会话上执行命令（独立 exec 通道，不污染交互终端）
export const AI_EXEC_TOOL_NAME: string = 'exec_command';
// 工具循环轮数上限：一次提问最多自动执行 N 条命令，防止模型无限自我调用
export const AI_TOOL_MAX_ROUNDS: number = 4;

// exec_command 的 OpenAI tools 描述。链式对象整体 JSON.stringify 后进请求体，
// 服务端据此决定何时发起工具调用。
export function aiExecToolDefs(): Object[] {
  const commandProp: Record<string, Object> = {
    'type': 'string',
    'description': '要执行的 shell 命令。必须是单条非交互命令（避免 vim/top 等需要交互的程序），例如 uname -a、df -h、cat /etc/os-release。'
  };
  const properties: Record<string, Object> = { 'command': commandProp };
  const parameters: Record<string, Object> = {
    'type': 'object',
    'properties': properties,
    'required': ['command'],
  };
  const fn: Record<string, Object> = {
    'name': AI_EXEC_TOOL_NAME,
    'description': '在用户当前 SSH 连接的远程主机上执行一条 shell 命令并返回输出。当需要获知主机的真实状态（系统版本、内核、硬件资源、磁盘、进程、文件内容等）时调用本工具，基于真实输出回答，不要凭空猜测。',
    'parameters': parameters,
  };
  const tool: Record<string, Object> = { 'type': 'function', 'function': fn };
  return [tool];
}

// ── 只读工具：把应用已掌握的远端状态直接交给模型 ────────────────────────────
// 与 exec_command 的分工：exec_command 是「让模型自己下命令去查」；下面三个是
// 「把应用本来就在轮询/缓存的数据递过去」。后者省一次远端往返，也绕开了某些主机
// 上查不到（无 docker CLI）或模型不熟具体命令的情况。
export const AI_MONITOR_TOOL_NAME: string = 'get_monitor_snapshot';
export const AI_CONTAINERS_TOOL_NAME: string = 'list_containers';
export const AI_REMOTE_DIR_TOOL_NAME: string = 'list_remote_dir';

// 无参工具的 schema 统一构造。显式写出空 properties / required：
// 部分服务端对缺字段的 object schema 校验很严，省掉会直接 400。
function aiNoArgTool(name: string, description: string): Record<string, Object> {
  // ArkTS 不允许把对象字面量直接 return（arkts-no-untyped-obj-literals），
  // 每一层都要先落到带显式类型的变量上，风格与上面 aiExecToolDefs 保持一致
  const properties: Record<string, Object> = {};
  const required: string[] = [];
  const parameters: Record<string, Object> = {
    'type': 'object',
    'properties': properties,
    'required': required,
  };
  const fn: Record<string, Object> = { 'name': name, 'description': description, 'parameters': parameters };
  const tool: Record<string, Object> = { 'type': 'function', 'function': fn };
  return tool;
}

/**
 * 请求体的完整工具清单。新增的三个都是**只读**工具 —— 读监控轮询缓存、Docker 面板
 * 已拉到的列表、文件面板当前目录。因此它们不走 execConfirm 逐条确认（不是模型自由
 * 组装的写操作），但仍在 aiToolActive() 门禁内：用户关掉「允许 AI 执行命令」时一并停用。
 */
export function aiToolDefs(): Object[] {
  const monitor = aiNoArgTool(AI_MONITOR_TOOL_NAME,
    '获取当前主机的最新监控快照：CPU 使用率、系统负载、内存/交换/缓存、网络速率、各挂载点磁盘占用、加速卡（GPU/NPU）状态。' +
    '这是应用自身正在轮询的数据，秒回且不占用远端 shell。回答「这台机器是否吃紧」「磁盘是不是要满了」时优先调用它。');
  const containers = aiNoArgTool(AI_CONTAINERS_TOOL_NAME,
    '列出当前主机上的 Docker 容器：名称、镜像、状态、端口映射与实时资源占用。主机没有 docker CLI 时同样可用。' +
    '若返回「尚未获取」，说明应用还没探测过，可改用 exec_command 执行 docker ps。');
  const dir = aiNoArgTool(AI_REMOTE_DIR_TOOL_NAME,
    '列出 SFTP 文件面板**当前目录**的条目（名称、类型、大小、修改时间）。只读，且不会切换用户正在浏览的目录。' +
    '需要查看其它路径时改用 exec_command 执行 ls。');
  return aiExecToolDefs().concat([monitor, containers, dir]);
}

export function defaultAiProfiles(): AiProviderProfile[] {
  return [
    { id: 'deepseek', name: 'DeepSeek', baseUrl: 'https://api.deepseek.com/v1', apiKey: '', enabled: true },
    { id: 'openai', name: 'OpenAI', baseUrl: 'https://api.openai.com/v1', apiKey: '', enabled: true },
    { id: 'moonshot', name: '月之暗面 Kimi', baseUrl: 'https://api.moonshot.cn/v1', apiKey: '', enabled: true },
    { id: 'zhipu', name: '智谱 GLM', baseUrl: 'https://open.bigmodel.cn/api/paas/v4', apiKey: '', enabled: true },
    { id: 'siliconflow', name: '硅基流动', baseUrl: 'https://api.siliconflow.cn/v1', apiKey: '', enabled: true },
    { id: 'ollama', name: 'Ollama（本地）', baseUrl: 'http://127.0.0.1:11434/v1', apiKey: '', enabled: true },
  ];
}

export function defaultAiModels(): AiModelItem[] {
  return [
    { id: 'deepseek:deepseek-v4-flash', profileId: 'deepseek', name: 'deepseek-v4-flash' },
    { id: 'deepseek:deepseek-v4-pro', profileId: 'deepseek', name: 'deepseek-v4-pro' },
    { id: 'openai:gpt-4o-mini', profileId: 'openai', name: 'gpt-4o-mini' },
    { id: 'moonshot:kimi-k2-turbo-preview', profileId: 'moonshot', name: 'kimi-k2-turbo-preview' },
    { id: 'zhipu:glm-4-flash', profileId: 'zhipu', name: 'glm-4-flash' },
    { id: 'siliconflow:Qwen/Qwen3-8B', profileId: 'siliconflow', name: 'Qwen/Qwen3-8B' },
    { id: 'ollama:qwen2.5:7b-instruct', profileId: 'ollama', name: 'qwen2.5:7b-instruct' },
  ];
}

export function defaultAiActions(): AiCustomAction[] {
  return [
    {
      id: 'explain-selected', name: '解释选中内容',
      prompt: '请解释终端中选中的内容：说明它的含义，若为报错则指出可能原因和下一步排查建议。',
      enabled: true,
    },
    {
      id: 'generate-fix-command', name: '生成修复命令',
      prompt: '请根据终端选中内容生成可执行的修复命令。把命令放在代码块中，并简要说明风险。',
      enabled: true,
    },
    {
      id: 'summarize-output', name: '总结输出要点',
      prompt: '请用要点总结这段终端输出的关键信息，不要遗漏错误与警告。',
      enabled: true,
    },
  ];
}

// ── 设置 ───────────────────────────────────────────────────────────────
export class AiSettings {
  schemaVersion: number = AI_SCHEMA_VERSION;
  enabled: boolean = false;
  // 当前选中的 Provider / 模型
  activeProfileId: string = 'deepseek';
  defaultModelId: string = 'deepseek:deepseek-v4-flash';
  // 随请求发送的终端上下文行数上限
  contextLineLimit: number = 200;
  timeoutMs: number = 60000;
  systemPrompt: string = DEFAULT_SYSTEM_PROMPT;
  // 允许 AI 调用 exec_command 在当前 SSH 会话上执行命令（连接后自动启用工具）
  execToolEnabled: boolean = true;
  // AI 每次执行命令前先弹窗确认（安全默认；关闭后命令自动执行）
  execConfirm: boolean = true;
  // 提问时自动附带终端当前屏幕内容作为上下文（更耗 token，默认关）
  screenContext: boolean = false;
  profiles: AiProviderProfile[] = defaultAiProfiles();
  models: AiModelItem[] = defaultAiModels();
  actions: AiCustomAction[] = defaultAiActions();

  static fromObject(o: Record<string, Object>): AiSettings {
    const s = new AiSettings();
    s.schemaVersion = (o['schemaVersion'] as number) ?? AI_SCHEMA_VERSION;
    s.enabled = (o['enabled'] as boolean) ?? false;
    s.activeProfileId = (o['activeProfileId'] as string) ?? 'deepseek';
    s.defaultModelId = (o['defaultModelId'] as string) ?? '';
    s.contextLineLimit = (o['contextLineLimit'] as number) ?? 200;
    s.timeoutMs = (o['timeoutMs'] as number) ?? 60000;
    s.systemPrompt = (o['systemPrompt'] as string) ?? DEFAULT_SYSTEM_PROMPT;
    s.execToolEnabled = (o['execToolEnabled'] as boolean) ?? true;
    s.execConfirm = (o['execConfirm'] as boolean) ?? true;
    s.screenContext = (o['screenContext'] as boolean) ?? false;
    s.profiles = mergeProfiles(o['profiles']);
    s.models = mergeModels(o['models']);
    s.actions = mergeActions(o['actions']);
    if (s.profiles.length === 0) {
      s.profiles = defaultAiProfiles();
    }
    if (s.actions.length === 0) {
      s.actions = defaultAiActions();
    }
    return s;
  }
}

function mergeProfiles(raw: Object | undefined): AiProviderProfile[] {
  if (raw === undefined || raw === null) {
    return defaultAiProfiles();
  }
  const list = raw as AiProviderProfile[];
  if (!Array.isArray(list)) {
    return defaultAiProfiles();
  }
  const out: AiProviderProfile[] = [];
  for (const p of list) {
    out.push({
      id: (p.id as string) ?? '',
      name: (p.name as string) ?? '',
      baseUrl: (p.baseUrl as string) ?? '',
      apiKey: (p.apiKey as string) ?? '',
      enabled: (p.enabled as boolean) ?? true,
    });
  }
  return out;
}

function mergeModels(raw: Object | undefined): AiModelItem[] {
  if (raw === undefined || raw === null) {
    return defaultAiModels();
  }
  const list = raw as AiModelItem[];
  if (!Array.isArray(list)) {
    return defaultAiModels();
  }
  const out: AiModelItem[] = [];
  for (const m of list) {
    out.push({
      id: (m.id as string) ?? aiModelIdFor((m.profileId as string) ?? '', (m.name as string) ?? ''),
      profileId: (m.profileId as string) ?? '',
      name: (m.name as string) ?? '',
    });
  }
  return out;
}

function mergeActions(raw: Object | undefined): AiCustomAction[] {
  if (raw === undefined || raw === null) {
    return defaultAiActions();
  }
  const list = raw as AiCustomAction[];
  if (!Array.isArray(list)) {
    return defaultAiActions();
  }
  const out: AiCustomAction[] = [];
  for (const a of list) {
    out.push({
      id: (a.id as string) ?? '',
      name: (a.name as string) ?? '',
      prompt: (a.prompt as string) ?? '',
      enabled: (a.enabled as boolean) ?? true,
    });
  }
  return out;
}

// ── 查询辅助 ───────────────────────────────────────────────────────────
export function aiModelIdFor(profileId: string, name: string): string {
  return `${profileId}:${name}`;
}

export function findAiProfile(settings: AiSettings, profileId: string): AiProviderProfile | null {
  for (const p of settings.profiles) {
    if (p.id === profileId) {
      return p;
    }
  }
  return null;
}

export function findAiModel(settings: AiSettings, modelId: string): AiModelItem | null {
  for (const m of settings.models) {
    if (m.id === modelId) {
      return m;
    }
  }
  return null;
}

export function modelsOfProfile(settings: AiSettings, profileId: string): AiModelItem[] {
  const out: AiModelItem[] = [];
  for (const m of settings.models) {
    if (m.profileId === profileId) {
      out.push(m);
    }
  }
  return out;
}

export function enabledAiActions(settings: AiSettings): AiCustomAction[] {
  const out: AiCustomAction[] = [];
  for (const a of settings.actions) {
    if (a.enabled && a.name.length > 0 && a.prompt.length > 0) {
      out.push(a);
    }
  }
  return out;
}

export function findAiAction(settings: AiSettings, actionId: string): AiCustomAction | null {
  for (const a of settings.actions) {
    if (a.id === actionId) {
      return a;
    }
  }
  return null;
}

// 当前生效的 Provider + 模型；任一缺失或未配 Key（本地 Ollama 可免）时返回 null。
export interface AiResolvedTarget {
  profile: AiProviderProfile;
  model: AiModelItem;
}

export function resolveAiTarget(settings: AiSettings): AiResolvedTarget | null {
  const model = findAiModel(settings, settings.defaultModelId);
  if (model === null) {
    return null;
  }
  const profile = findAiProfile(settings, model.profileId);
  if (profile === null || profile.baseUrl.length === 0) {
    return null;
  }
  if (profile.apiKey.length === 0 && !isLocalEndpoint(profile.baseUrl)) {
    return null;
  }
  return { profile: profile, model: model };
}

// 本机地址（Ollama / LM Studio 等）允许无 Key
export function isLocalEndpoint(baseUrl: string): boolean {
  const u = baseUrl.toLowerCase();
  return u.indexOf('127.0.0.1') >= 0 || u.indexOf('localhost') >= 0 || u.indexOf('0.0.0.0') >= 0;
}
