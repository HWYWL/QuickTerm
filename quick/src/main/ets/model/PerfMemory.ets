/**
 * 应用内性能采样（内存 / CPU / GC）—— 性能面板的数据来源之一。
 *
 * 为什么单独一个文件、而不是直接写在弹窗里：这些 hidebug 调用的**代价差别极大**。
 * PSS / 原生堆要读 `/proc/{pid}/smaps_rollup`（SDK 注释明确写了耗时，不建议主线程频繁取），
 * 而 ArkTS 堆水位与 GC 计数很便宜。混在一起取会让「打开面板」本身变成一次可感知的卡顿 ——
 * 一个用来查卡顿的面板自己先卡一下，那太讽刺了。所以显式分成两档：
 *   · 便宜档（堆水位 / 对象占用 / GC / CPU）：每次刷新都取；
 *   · 昂贵档（PSS / VSS / 原生堆 / 系统内存）：只在打开面板与手动刷新时取一次。
 *
 * 每一项都独立 try/catch：某些设备或版本上个别接口不可用，不能因此让整份数据变成空的。
 */
import { hidebug } from '@kit.PerformanceAnalysisKit';

/** 一次采样的结果（-1 = 该项取不到） */
export interface PerfMemInfo {
  ok: boolean;
  /** 应用物理内存 PSS（KB）。昂贵档 */
  pssKb: number;
  /** 虚拟内存 VSS（KB）。昂贵档 */
  vssKb: number;
  /** 原生堆总量 / 已分配（KB）：Rust 与 C++ 侧的内存都算在这里。昂贵档 */
  nativeHeapKb: number;
  nativeAllocKb: number;
  /** ArkTS 堆已用 / 上限（KB） */
  heapUsedKb: number;
  heapTotalKb: number;
  /** ArkTS 对象占用（KB） */
  objUsedKb: number;
  /** GC 次数 / 累计耗时（ms）/ 其中长耗时次数 */
  gcCount: number;
  gcTimeMs: number;
  fullGcCount: number;
  /** 应用 CPU 占用（0.5 = 50%） */
  cpuUsage: number;
  /** 系统可用 / 总内存（KB）：用来回答「是不是整机内存吃紧」 */
  sysFreeKb: number;
  sysTotalKb: number;
  /** 本次采样能拿到的项数（0 = 完全取不到，面板要如实提示） */
  samples: number;
  error: string;
}

/** 空结构：给 ArkUI 组件的参数默认值与页面的 @State 初值用（避免各写一份字段清单） */
export function emptyPerfMem(): PerfMemInfo {
  return {
    ok: false, pssKb: -1, vssKb: -1, nativeHeapKb: -1, nativeAllocKb: -1,
    heapUsedKb: -1, heapTotalKb: -1, objUsedKb: -1, gcCount: -1, gcTimeMs: -1,
    fullGcCount: -1, cpuUsage: -1, sysFreeKb: -1, sysTotalKb: -1, samples: 0, error: '',
  };
}

/**
 * 采一次样。`full = true` 时连昂贵项一起取（打开面板 / 手动刷新），
 * 否则只取便宜项（面板开着时的定时刷新）。
 */
export function samplePerfMem(full: boolean): PerfMemInfo {
  const out = emptyPerfMem();
  // ArkTS 堆水位与对象占用：便宜，任何一次刷新都取
  try {
    const vm = hidebug.getAppVMMemoryInfo();
    out.heapTotalKb = Number(vm.totalHeap);
    out.heapUsedKb = Number(vm.heapUsed);
    out.samples++;
  } catch (e) {
    out.error = '堆水位不可用';
  }
  try {
    out.objUsedKb = Number(hidebug.getAppVMObjectUsedSize());
    out.samples++;
  } catch (e) {
  }
  // GC：次数与累计耗时最能说明「内存压力大不大」
  try {
    out.gcCount = hidebug.getVMRuntimeStat('ark.gc.gc-count');
    out.samples++;
  } catch (e) {
  }
  try {
    out.gcTimeMs = hidebug.getVMRuntimeStat('ark.gc.gc-time');
  } catch (e) {
  }
  try {
    out.fullGcCount = hidebug.getVMRuntimeStat('ark.gc.fullgc-longtime-count');
  } catch (e) {
  }
  // 应用 CPU：与内存配合看「是不是应用自己在忙」
  try {
    out.cpuUsage = hidebug.getCpuUsage();
    out.samples++;
  } catch (e) {
  }
  if (full) {
    try {
      out.pssKb = Number(hidebug.getPss());
      out.samples++;
    } catch (e) {
    }
    try {
      out.vssKb = Number(hidebug.getVss());
    } catch (e) {
    }
    try {
      out.nativeHeapKb = Number(hidebug.getNativeHeapSize());
      out.nativeAllocKb = Number(hidebug.getNativeHeapAllocatedSize());
    } catch (e) {
    }
    try {
      const sm = hidebug.getSystemMemInfo();
      out.sysTotalKb = Number(sm.totalMem);
      out.sysFreeKb = Number(sm.availableMem);
    } catch (e) {
    }
  }
  out.ok = out.samples > 0;
  if (!out.ok && out.error.length === 0) {
    out.error = '本设备未提供性能采样接口';
  }
  return out;
}
