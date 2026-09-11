// 详细系统信息弹窗的状态集合（从 Index.ets 抽出）
// 用 @Observed 封装的原因：sysInfoKv 是 Record<string, string>，ArkTS 的
// @Link/@Prop 对 Record 的响应式支持不可靠，改为对象字段后可由 @ObjectLink 观察。
// 注意：ArkUI 只追踪「直接访问的一级属性」，UI 中请勿再用方法包一层读取。
import { SysCpuUsage, SysMemRow, SysSwapRow, SysNetRow, SysFsRow } from './TermTab';

@Observed
export class SysInfoState {
  // KEY=VALUE 原始详情
  kv: Record<string, string> = {};
  // 预构建的表格数据（@Builder 内禁止用方法读状态，故在此预先算好）
  overviewRows: string[][] = [];
  cpuCells: string[] = [];
  gpuCells: string[] = [];
  cpu: SysCpuUsage | null = null;
  mem: SysMemRow | null = null;
  swap: SysSwapRow | null = null;
  nets: SysNetRow[] = [];
  fss: SysFsRow[] = [];
  loading: boolean = false;

  // 清空并进入加载态（打开弹窗、无缓存时调用）
  reset(): void {
    this.kv = {};
    this.overviewRows = [];
    this.cpuCells = [];
    this.gpuCells = [];
    this.cpu = null;
    this.mem = null;
    this.swap = null;
    this.nets = [];
    this.fss = [];
    this.loading = true;
  }
}
