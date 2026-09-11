// 远端文件通道统一接口。
// 各 provider 只需实现这三个文件原语，云同步引擎在其上完成指针与快照的读写。
// path 为逻辑相对路径（如 'state.json'、'snap-<revision>.enc'），由各实现映射到
// 自身的地址空间（WebDAV 目录 / S3 对象键 / Gist 文件名）。
export interface RemoteFs {
  // 通道展示名
  kind(): string;

  // 连通性测试：写入、读回、删除一个探针文件
  test(): Promise<void>;

  // 读取文本；文件不存在时返回 null（不抛异常）
  read(path: string): Promise<string | null>;

  // 写入文本（覆盖）
  write(path: string, content: string): Promise<void>;

  // 删除文件；不存在时静默成功
  remove(path: string): Promise<void>;
}

// 去掉尾部斜杠
export function trimSlash(value: string): string {
  let out = value;
  while (out.endsWith('/')) {
    out = out.substring(0, out.length - 1);
  }
  return out;
}

// 逐段 URL 编码路径（保留 '/' 分隔）
export function encodePath(path: string): string {
  const parts = path.split('/');
  const encoded: string[] = [];
  for (const p of parts) {
    encoded.push(encodeURIComponent(p));
  }
  return encoded.join('/');
}
