/**
 * Rust 原生层事件与命令回执的数据契约（事件类型常量 + 各事件负载 interface）。
 * 由 pages/Index.ets 抽出（MVVM 整改 P0）。
 */

/* ── 事件类型常量 ────────────────────────────────────────────────────────── */

export const EVT_CONNECTED = 1;
export const EVT_OUTPUT = 2;
export const EVT_ERROR = 3;
export const EVT_DISCONNECTED = 4;
export const EVT_SCREEN = 5;
export const EVT_MONITOR = 6;
export const EVT_SFTP_LIST = 7;
export const EVT_SFTP_TEXT = 8;
export const EVT_SFTP_DONE = 9;
export const EVT_SFTP_FILE = 10;
export const EVT_SFTP_DL_START = 11;
export const EVT_TERM_TEXT = 12;
export const EVT_TERM_LINES = 13;
export const EVT_SYSINFO = 14;
export const EVT_PROC = 15;
export const EVT_CWD = 16;
export const EVT_PROBE = 18;
export const EVT_TUNNEL = 19;
export const EVT_MFA_PROMPT = 20;
/** 头字节嗅探结果（Rust quick_sftp_read_head 回传），用于按魔数判断文件真实类型 */
export const EVT_SFTP_HEAD = 21;

/* ── 事件负载 ────────────────────────────────────────────────────────────── */

/**
 * quick-exec 事件负载：进程操作类一次性命令（kill / renice / 查端口）的执行回执
 */
export interface QuickExecResult {
  session_id: string;
  ok: boolean;
  exit_status: number | null;
  stdout: string;
  stderr: string;
}

/**
 * quick-causality 事件负载：进程因果链（溯源）回执。data 是 CausalityReport 的 JSON 文本
 * （与 quick-proc / quick-docker 一致：data 为字符串，不在此层展开）
 */
export interface QuickCausalityResult {
  session_id: string;
  ok: boolean;
  data: string;
}

/** quickterm 终端输出负载（terminal-output-{sid}，camelCase：data/bytes/droppedBytes） */
export interface QuickTerminalOutput {
  data: string;
  bytes: number;
  droppedBytes: number;
}

/** quickterm 文件传输进度（transfer-event 负载，snake_case） */
export interface QuickTransferEvent {
  id: string;
  session_id: string;
  file_name: string;
  remote_path: string;
  local_path: string;
  direction: string;  // upload | download
  kind: string;       // file | directory
  status: string;     // started | progress | completed | cancelled | error
  size: number;
  bytes_transferred: number;
  total_size: number;
  parent_id?: string | null;
  item_count_total?: number | null;
  item_count_completed?: number | null;
  error_msg?: string | null;
}

/** quickterm 隧道运行时状态（tunnel-runtime-state-changed 负载，后端 camelCase 序列化） */
export interface QuickTunnelState {
  tunnelId: string;
  status: string;   // running | stopped | error | starting | ...
  error?: string | null;
  updatedAt?: number | null;
}

/** quickterm 隧道配置（quickTunnelStart 的 tunnel 部分，snake_case） */
export interface QuickTunnelConfig {
  id: string;
  name: string;
  tunnel_type: string;      // 'local' | 'remote' | 'dynamic'
  connection_id?: string;
  listen_port: number;
  target_host: string;
  target_port: number;
  bind_localhost: boolean;
}

/** 下载开始事件负载（Rust EVT_SFTP_DL_START 的 JSON） */
export interface DlStartInfo {
  name: string;
  total: number;
}

/** 终端搜索结果（Rust EVT_TERM_TEXT 的 JSON） */
export interface TermSearchResult {
  sm: number;
  hits: number[];
  sample?: string;
}

/** 主机在线探测结果（EVT_PROBE 负载） */
export interface ProbeResult {
  host: string;
  port: number;
  ok: boolean;
}

/** 隧道地址解析结果（"host:port"，host 可省略默认 127.0.0.1） */
export interface TunnelAddr {
  host: string;
  port: number;
}

/** keyboard-interactive MFA 提示（Rust EVT_MFA_PROMPT 负载） */
export interface MfaPromptInfo {
  host: string;
  prompt: string;
  echo: boolean;
}
