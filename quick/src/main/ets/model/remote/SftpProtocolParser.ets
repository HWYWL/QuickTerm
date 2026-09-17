/**
 * EVT_SFTP_LIST 响应体的纯解析：JSON → 排序后的条目列表。
 * 由 pages/Index.ets 抽出（MVVM 整改 P1）。
 *
 * 只做解码与排序，不触碰任何 UI 状态；目录树归位、cd 补全等联动仍由调用方处理。
 */

import { SftpEntry } from '../Types';

export interface SftpListDecoded {
  /** 响应携带的请求路径（快速连点多个节点时"当前路径"已变，须按此归位） */
  dirPath: string;
  /** 目录优先、名称升序的完整条目列表 */
  list: SftpEntry[];
  /** list 中的目录子集（目录树 / cd 补全用） */
  dirsOnly: SftpEntry[];
}

/** 解析失败返回 null（调用方按"空目录 + 日志"处理） */
export function decodeSftpList(txt: string): SftpListDecoded | null {
  try {
    // 响应格式 {"path":"/xx","entries":[...]}：path 是请求路径。
    // 快速连点多个节点时"当前路径"已变，目录树数据必须按响应携带的
    // 请求路径归位（treeDirs 的键），否则挂错节点、展开后无内容
    const wrapper = JSON.parse(txt) as Record<string, Object>;
    const dirPath = wrapper['path'] as string;
    const arr = wrapper['entries'] as object[];
    const list: SftpEntry[] = [];
    for (const item of arr) {
      const obj = item as Record<string, Object>;
      const name = obj['name'] as string;
      const isDir = obj['is_dir'] as boolean;
      const size = obj['size'] as number;
      const mtime = obj['mtime'] as number;
      list.push(new SftpEntry(name, isDir, size, mtime));
    }
    list.sort((a: SftpEntry, b: SftpEntry): number => {
      if (a.isDir !== b.isDir) {
        return a.isDir ? -1 : 1;
      }
      return a.name < b.name ? -1 : 1;
    });
    const dirsOnly = list.filter((e: SftpEntry): boolean => e.isDir);
    return { dirPath: dirPath, list: list, dirsOnly: dirsOnly };
  } catch (e) {
    return null;
  }
}
