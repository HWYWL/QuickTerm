// 通用格式化工具（从 Index.ets 抽出）：容量 / 速率 / 时间 / 路径
// 全部为纯函数，无状态依赖
export class FormatUtil {
  // 字节数 → 人类可读容量（G/M/K/B）
  static fmtSize(bytes: number): string {
    if (bytes >= 1024 * 1024 * 1024) {
      return (bytes / (1024 * 1024 * 1024)).toFixed(1) + 'G';
    }
    if (bytes >= 1024 * 1024) {
      return (bytes / (1024 * 1024)).toFixed(1) + 'M';
    }
    if (bytes >= 1024) {
      return (bytes / 1024).toFixed(0) + 'K';
    }
    return bytes + 'B';
  }

  // 字节/秒 → 速率
  static fmtRate(bps: number): string {
    if (bps >= 1024 * 1024) {
      return (bps / (1024 * 1024)).toFixed(1) + ' MB/s';
    }
    if (bps >= 1024) {
      return (bps / 1024).toFixed(1) + ' KB/s';
    }
    return bps.toFixed(0) + ' B/s';
  }

  // 秒级时间戳 → 'YYYY-MM-DD HH:mm'；t<=0 返回空串
  static fmtFullTime(t: number): string {
    if (t <= 0) {
      return '';
    }
    const d: Date = new Date(t * 1000);
    const y: string = d.getFullYear().toString();
    const mm: string = (d.getMonth() + 1).toString().padStart(2, '0');
    const dd: string = d.getDate().toString().padStart(2, '0');
    const hh: string = d.getHours().toString().padStart(2, '0');
    const mi: string = d.getMinutes().toString().padStart(2, '0');
    return y + '-' + mm + '-' + dd + ' ' + hh + ':' + mi;
  }

  // 拼接远端路径（处理根路径不产生双斜杠）
  static joinPath(dir: string, name: string): string {
    if (dir === '/') {
      return '/' + name;
    }
    return dir + '/' + name;
  }

  // 取路径的父目录（根返回自身）
  static parentPath(p: string): string {
    if (p === '/' || p.length === 0) {
      return '/';
    }
    const i: number = p.lastIndexOf('/');
    if (i <= 0) {
      return '/';
    }
    return p.substring(0, i);
  }

  // 取路径末段文件名
  static baseName(p: string): string {
    if (p.length === 0) {
      return '';
    }
    const i: number = p.lastIndexOf('/');
    return i >= 0 ? p.substring(i + 1) : p;
  }
}
