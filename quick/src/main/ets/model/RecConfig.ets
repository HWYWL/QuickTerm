// 会话录制：启动配置与录制文件条目模型
// 字段与 Rust 侧 `quick_rec_start_profile` 的请求体一一对应（snake_case）。

// 轮转策略取值（与 Rust `RotationPolicy` 的 serde tag 对齐）
export const REC_ROT_SESSION: string = 'session';
export const REC_ROT_DAILY: string = 'daily';
export const REC_ROT_SIZE: string = 'size';

// 录制模式取值（与 Rust `RecordingMode` 对齐）
export const REC_MODE_TRANSCRIPT: string = 'transcript';
export const REC_MODE_RAW: string = 'raw';

// 轮转策略：{"type":"session"} | {"type":"daily"} | {"type":"size","max_bytes":N}
export interface RecRotationReq {
  type: string;
  max_bytes?: number;
}

// 会话上下文：写入录制文件头的元信息（protocol/host/user 仅在开启元信息时落盘）
export interface RecContextReq {
  session_name: string;
  connection_id: string;
  connection_name: string;
  group_path: string;
  protocol: string;
  host: string;
  port: number;
  username: string;
}

// 录制启动请求：路径由内核按 base_path + path_template 生成，
// 因此 rotation（按天/按大小）与 existing_file_behavior 才会真正生效。
export interface RecStartReq {
  base_path: string;
  path_template: string;
  mode: string;
  include_timestamps: boolean;
  include_io_labels: boolean;
  include_session_metadata: boolean;
  rotation: RecRotationReq;
  existing_file_behavior: string;
  context: RecContextReq;
}

// 录制文件条目（管理面板列表项）
export interface RecFileEntry {
  path: string;       // 沙箱内绝对路径
  name: string;       // 文件名
  rel: string;        // 相对录制根目录的路径（列表展示，含日期子目录）
  size: number;       // 字节数
  sizeText: string;   // 人类可读大小
  mtime: number;      // 修改时间（毫秒时间戳）
  mtimeText: string;  // 人类可读时间
}
