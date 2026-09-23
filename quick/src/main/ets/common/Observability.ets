/**
 * 全局「静默失败」可观测性引导。
 *
 * 背景：本工程多次出现「点了没反应 / 一直转圈」类问题，定位成本很高，根因集中在三类
 * 无法从界面上看出来的失败：
 *   1) ArkUI 渲染期异常被框架吞掉 —— 组件只是不渲染，外观上等同「点击无效」
 *      （例：DialogShell 的 content 闭包里直接实例化自定义组件，抛 TypeError 后弹窗不出现）；
 *   2) 未捕获的 Promise rejection —— 工程内大量 async 方法是 fire-and-forget，reject 后无任何提示；
 *   3) 原生层（Rust/C++ / libquick.so）崩溃或 main 线程超时 —— errorManager 看不到，进程直接没了。
 *
 * 这里把 errorManager 与 HiAppEvent 两套观测能力一次性挂上，统一输出到 hilog（DOMAIN 见 AppConstants）。
 * 真机排查：
 *   hdc shell "hilog -x | grep -E 'JSERR|JSEXC|GERR|JSREJ|LOOP|FREEZE|HAE'"
 *
 * 注意：注册 errorManager 的 error 观测器后，未捕获异常不再导致进程退出（系统默认行为被覆盖），
 * 这里保持「记录 + 继续运行」——与工程原有行为一致；如需崩溃即重启，应在回调末尾补同步退出。
 */

import { errorManager } from '@kit.AbilityKit';
import { hiAppEvent, hilog } from '@kit.PerformanceAnalysisKit';
import { DOMAIN } from './AppConstants';

/** 主线程未捕获异常（含 ArkUI 渲染期异常）——沿用历史 tag，兼容既有排查习惯 */
const TAG_JS_CRASH = 'JSERR';
/** JS 层主动抛出、由框架转交的异常 */
const TAG_JS_EXCEPTION = 'JSEXC';
/** 进程内任意线程（含 taskpool / worker）的未捕获异常 */
const TAG_GLOBAL_ERR = 'GERR';
/** 未捕获的 Promise rejection */
const TAG_JS_REJECTION = 'JSREJ';
/** 主线程消息处理超时（界面卡顿 / 假死） */
const TAG_LOOP_BLOCK = 'LOOP';
/** 应用冻屏 */
const TAG_FREEZE = 'FREEZE';
/** HiAppEvent 系统故障事件（含原生崩溃） */
const TAG_HIAPP = 'HAE';

/** 主线程单条消息执行超过该毫秒数即上报（一帧 16.7ms，1s 已明确可感「点了没反应」） */
const LOOP_TIMEOUT_MS: number = 1000;
/** 同类信号的最小上报间隔：卡顿时 loopObserver 会连续触发，不节流会把有用日志冲掉 */
const DIAG_THROTTLE_MS: number = 5000;

const lastDiagTick: Map<string, number> = new Map<string, number>();

let installed: boolean = false;

/** 多行文本逐行输出（hilog 单行有长度上限，整段堆栈会被截断） */
function logStack(tag: string, title: string, detail: string): void {
  // 同一个信号除了写日志，也记进内存 —— 性能面板（插件中心「性能面板」）读的就是这份记录。
  // 挂在这里而不是逐个观测器里：所有观测路径最终都要过 logStack，一处覆盖全部（tag 即类别）
  perfRecordByTag(tag, title);
  hilog.error(DOMAIN, tag, '%{public}s', title);
  if (detail.length === 0) {
    return;
  }
  const lines: string[] = detail.split('\n');
  for (let i = 0; i < lines.length; i++) {
    hilog.error(DOMAIN, tag, '#%{public}d %{public}s', i, lines[i]);
  }
}

/** 同类信号节流：允许上报返回 true */
function throttleAllow(key: string): boolean {
  const now: number = Date.now();
  const last: number = lastDiagTick.get(key) ?? 0;
  if (now - last < DIAG_THROTTLE_MS) {
    return false;
  }
  lastDiagTick.set(key, now);
  return true;
}

/** 取事件参数并序列化；缺失返回 '-'（params 在 d.ts 里是宽松 object，按既有 Record 模式取值） */
function paramText(params: Record<string, Object>, key: string): string {
  const v: Object | undefined = params[key];
  return v === undefined ? '-' : JSON.stringify(v);
}

/**
 * 注册全部观测器。仅需调用一次（重复调用会被 installed 标记挡掉）。
 * 必须在主线程（Ability 的 onCreate）调用：errorManager 的注册接口限定主线程使用。
 */
export function installGlobalObservability(): void {
  if (installed) {
    return;
  }
  installed = true;

  // ── 1. 主线程未捕获异常 + JS 层主动抛出的异常 ────────────────────────────
  try {
    const observer: errorManager.ErrorObserver = {
      onUnhandledException(errMsg: string): void {
        logStack(TAG_JS_CRASH, '未捕获异常（主线程）', errMsg);
      },
      onException(errObject: Error): void {
        const stack: string = typeof errObject.stack === 'string' ? errObject.stack : '';
        logStack(TAG_JS_EXCEPTION, 'JS 异常: ' + errObject.name + ': ' + errObject.message, stack);
      }
    };
    errorManager.on('error', observer);
  } catch (err) {
    hilog.error(DOMAIN, TAG_JS_CRASH, 'errorManager.on(error) failed: %{public}s', JSON.stringify(err));
  }

  // ── 2. 进程内任意线程的未捕获异常（taskpool / worker）─────────────────────
  try {
    const globalObserver: errorManager.GlobalObserver = (reason: errorManager.GlobalError): void => {
      const stack: string = typeof reason.stack === 'string' ? reason.stack : '';
      logStack(TAG_GLOBAL_ERR,
        '线程异常 [' + reason.instanceName + '/' + reason.instanceType + '] '
          + reason.name + ': ' + reason.message,
        stack);
    };
    errorManager.on('globalErrorOccurred', globalObserver);
  } catch (err) {
    hilog.error(DOMAIN, TAG_GLOBAL_ERR, 'errorManager.on(globalErrorOccurred) failed: %{public}s', JSON.stringify(err));
  }

  // ── 3. 未捕获的 Promise rejection ────────────────────────────────────────
  // 工程内 saveTransfers / loadTransfers / 各 Repository 的异步写都是 fire-and-forget，
  // 一旦 reject 原本没有任何迹象，是「静默失败」的主要来源。
  try {
    const rejectionObserver: errorManager.UnhandledRejectionObserver =
      (reason: Error, _promise: Promise<void>): void => {
        const name: string = reason?.name ?? 'Error';
        const message: string = reason?.message ?? '';
        const stack: string = typeof reason?.stack === 'string' ? reason.stack : '';
        logStack(TAG_JS_REJECTION, '未捕获 Promise rejection: ' + name + ': ' + message, stack);
      };
    errorManager.on('unhandledRejection', rejectionObserver);
  } catch (err) {
    hilog.error(DOMAIN, TAG_JS_REJECTION, 'errorManager.on(unhandledRejection) failed: %{public}s', JSON.stringify(err));
  }

  // ── 4. 主线程消息处理超时（界面卡顿 / 假死）──────────────────────────────
  try {
    const loopObserver: errorManager.LoopObserver = {
      onLoopTimeOut(timeout: number): void {
        // 计数**不受日志节流影响**：面板上要的是「到底卡了几次」，而日志必须节流
        // （卡顿期间 loopObserver 会连发，不节流会把有用日志冲掉）。两者在这里分开
        const allowed: boolean = throttleAllow(TAG_LOOP_BLOCK);
        perfRecordLoop(timeout, allowed);
        if (!allowed) {
          return;
        }
        hilog.warn(DOMAIN, TAG_LOOP_BLOCK,
          '主线程单条消息执行 %{public}d ms（阈值 %{public}d ms），期间界面无响应',
          timeout, LOOP_TIMEOUT_MS);
      }
    };
    errorManager.on('loopObserver', LOOP_TIMEOUT_MS, loopObserver);
  } catch (err) {
    hilog.error(DOMAIN, TAG_LOOP_BLOCK, 'errorManager.on(loopObserver) failed: %{public}s', JSON.stringify(err));
  }

  // ── 5. 应用冻屏 ──────────────────────────────────────────────────────────
  try {
    const freezeObserver: errorManager.FreezeObserver = (): void => {
      hilog.error(DOMAIN, TAG_FREEZE, '应用冻屏：主线程长时间无响应');
    };
    errorManager.on('freeze', freezeObserver);
  } catch (err) {
    hilog.error(DOMAIN, TAG_FREEZE, 'errorManager.on(freeze) failed: %{public}s', JSON.stringify(err));
  }

  // ── 6. 系统故障事件（js crash / 原生 crash / 冻屏 / 主线程超时）──────────
  // errorManager 只覆盖 JS 层；本工程一半代码在 Rust（libquick.so），
  // 原生 panic / 段错误原本只会让进程消失，日志里什么都不留。
  try {
    const watcher: hiAppEvent.Watcher = {
      name: 'quicktermFaultWatcher',
      appEventFilters: [
        {
          domain: hiAppEvent.domain.OS,
          names: [hiAppEvent.event.APP_CRASH, hiAppEvent.event.APP_FREEZE, hiAppEvent.event.APP_HICOLLIE]
        }
      ],
      onReceive: (domain: string, appEventGroups: Array<hiAppEvent.AppEventGroup>): void => {
        try {
          for (const group of appEventGroups) {
            for (const info of group.appEventInfos) {
              const params: Record<string, Object> = info.params as Record<string, Object>;
              const head: string =
                'HiAppEvent ' + info.domain + '/' + info.name
                  + ' type=' + info.eventType
                  + ' time=' + paramText(params, 'time')
                  + ' foreground=' + paramText(params, 'foreground')
                  + ' crash_type=' + paramText(params, 'crash_type')
                  + ' process_life_time=' + paramText(params, 'process_life_time')
                  + ' page_switch_log=' + paramText(params, 'page_switch_log');
              logStack(TAG_HIAPP, head,
                'exception=' + paramText(params, 'exception')
                  + '\nexternal_log=' + paramText(params, 'external_log'));
            }
          }
        } catch (e) {
          hilog.error(DOMAIN, TAG_HIAPP, 'onReceive failed: %{public}s', JSON.stringify(e));
        }
      }
    };
    hiAppEvent.addWatcher(watcher);
  } catch (err) {
    hilog.error(DOMAIN, TAG_HIAPP, 'hiAppEvent.addWatcher failed: %{public}s', JSON.stringify(err));
  }

  perfInstalledAt = Date.now();
  hilog.info(DOMAIN, TAG_HIAPP, '全局可观测性观测器已安装');
}

// ── 性能面板的数据来源：把「只写 hilog」的信号同时记进内存 ────────────────────
//
// 为什么要有这一层：上面这些信号原先只进 hilog，而 hilog 得连着电脑或翻日志才看得到。
// 「应用到底卡没卡 / 卡在哪 / 是不是应用自己的问题」在设备上答不了 —— 这正是性能面板要答的。
// 这里记一份**很轻**的内存档案（计数 + 最近 60 条事件），不做任何判定，解释留给面板。

/** 一条性能事件（面板列表里的一行） */
export interface PerfEvent {
  /** 发生时刻（epoch ms） */
  t: number;
  /** 类别：LOOP（系统判定主线程阻塞）/ JANK（自采样顿挫）/ JSERR / JSREJ / GERR / FREEZE / HAE */
  kind: string;
  /** 一句话说明 */
  detail: string;
  /** 相关耗时毫秒；不适用为 0 */
  ms: number;
}

/** 面板读的快照（一次取走，弹窗不做计算） */
export interface PerfSnapshot {
  /** 观测器是否已安装（未安装 = 整个应用的生命周期里都没挂上，面板要如实说） */
  installed: boolean;
  /** 观测器安装时刻（应用启动早期） */
  installedAt: number;
  /** 系统判定「主线程单条消息超阈值」的次数 */
  loopCount: number;
  /** 其中被日志节流吞掉、只计数未打日志的次数 */
  loopThrottled: number;
  loopWorstMs: number;
  loopLastMs: number;
  /** 自采样发现的顿挫次数（低于系统阈值的那些） */
  jankCount: number;
  jankWorstMs: number;
  jankLastMs: number;
  jsErrorCount: number;
  rejectCount: number;
  globalErrCount: number;
  freezeCount: number;
  /** 原生崩溃 / 系统故障事件（libquick.so 那边挂了也只在这里留痕） */
  nativeFaultCount: number;
  /** 最近事件（新→旧，最多 PERF_EVENT_MAX 条） */
  events: PerfEvent[];
  /** 自采样是否在跑 */
  sampling: boolean;
  /** 自采样累计打点数（面板用它说明「采样了多久」） */
  sampleCount: number;
}

/** 事件环形上限：面板只列最近这些条，再多也看不过来 */
const PERF_EVENT_MAX: number = 60;
/** 自采样周期 */
const JANK_TICK_MS: number = 1000;
/**
 * 迟到多少才算一次顿挫。
 * 一帧 16.7ms；120ms 已是肉眼明显可感的顿挫，再低会把调度抖动也记成卡顿、淹没真信号。
 */
const JANK_MIN_MS: number = 120;
/** 迟到超过这个数不当顿挫：那是应用被挂起（切后台、系统回收），不是主线程被占 */
const JANK_MAX_MS: number = 30000;

let perfInstalledAt: number = 0;
let perfLoopCount: number = 0;
let perfLoopThrottled: number = 0;
let perfLoopWorst: number = 0;
let perfLoopLast: number = 0;
let perfJankCount: number = 0;
let perfJankWorst: number = 0;
let perfJankLast: number = 0;
let perfJsError: number = 0;
let perfReject: number = 0;
let perfGlobalErr: number = 0;
let perfFreeze: number = 0;
let perfNativeFault: number = 0;
let perfEvents: PerfEvent[] = [];
let perfSamplerTimer: number = -1;
let perfSampleTicks: number = 0;

/** 追加一条事件（环形：超出丢最旧的） */
function perfPush(kind: string, detail: string, ms: number): void {
  perfEvents.push({ t: Date.now(), kind: kind, detail: detail, ms: ms });
  if (perfEvents.length > PERF_EVENT_MAX) {
    perfEvents = perfEvents.slice(perfEvents.length - PERF_EVENT_MAX);
  }
}

/**
 * 按日志 tag 归类。tag 本身就是类别，所以这一处覆盖全部观测路径
 * （挂在 logStack 里，见其注释）。LOOP 走 perfRecordLoop（要带耗时），这里跳过。
 */
function perfRecordByTag(tag: string, title: string): void {
  if (tag === TAG_LOOP_BLOCK) {
    return;
  }
  if (tag === TAG_JS_CRASH || tag === TAG_JS_EXCEPTION) {
    perfJsError++;
    perfPush(tag, title, 0);
    return;
  }
  if (tag === TAG_JS_REJECTION) {
    perfReject++;
    perfPush(tag, title, 0);
    return;
  }
  if (tag === TAG_GLOBAL_ERR) {
    perfGlobalErr++;
    perfPush(tag, title, 0);
    return;
  }
  if (tag === TAG_FREEZE) {
    perfFreeze++;
    perfPush(tag, title, 0);
    return;
  }
  // HiAppEvent：名字里带 APP_FREEZE 的算冻屏，其余（APP_CRASH / APP_HICOLLIE）算原生故障
  if (title.indexOf('APP_FREEZE') >= 0) {
    perfFreeze++;
  } else {
    perfNativeFault++;
  }
  perfPush(tag, title, 0);
}

/** 主线程单条消息超阈值（loopObserver 调；logged 表示这次是否真的打了日志） */
function perfRecordLoop(timeoutMs: number, logged: boolean): void {
  perfLoopCount++;
  if (!logged) {
    perfLoopThrottled++;
  }
  perfLoopLast = timeoutMs;
  if (timeoutMs > perfLoopWorst) {
    perfLoopWorst = timeoutMs;
  }
  perfPush(TAG_LOOP_BLOCK, '主线程阻塞 ' + timeoutMs.toString() + ' ms', timeoutMs);
}

/**
 * 启动主线程顿挫自采样（幂等）。由 Ability 在挂上观测器之后调用一次。
 *
 * 原理：定时器由主线程消息循环驱动，主线程被一条长任务占住时定时器就会晚触发 ——
 * 迟到量即「那段时间界面确实没反应」。它补上了 loopObserver 的盲区：系统阈值是 1000ms，
 * 而 200~900ms 的顿挫同样很烦人、却永远不会被上报。
 *
 * 两种不记的情况（缺了它们数据就全是噪音）：
 *   1. **应用在后台**：定时器被系统冻结/降频，回到前台必然迟到一大截。用项目已有的
 *      AppStorage 'appInBackground' 判定（QuickAbility 在前后台切换时写入）；
 *   2. 迟到超过 `JANK_MAX_MS`：同理，那是被挂起而不是被占用。
 */
export function startJankSampler(): void {
  if (perfSamplerTimer >= 0) {
    return;
  }
  let last: number = Date.now();
  perfSamplerTimer = setInterval((): void => {
    const now: number = Date.now();
    const drift: number = now - last - JANK_TICK_MS;
    // 基准无条件前移：否则一次挂起会让之后每一拍都记成迟到
    last = now;
    perfSampleTicks++;
    if (AppStorage.get<boolean>('appInBackground') === true) {
      return;
    }
    if (drift < JANK_MIN_MS || drift > JANK_MAX_MS) {
      return;
    }
    perfJankCount++;
    perfJankLast = drift;
    if (drift > perfJankWorst) {
      perfJankWorst = drift;
    }
    perfPush('JANK', '界面停顿 ' + drift.toString() + ' ms（自采样）', drift);
  }, JANK_TICK_MS);
}

/** 取一份快照（面板打开 / 刷新时调） */
export function perfSnapshot(): PerfSnapshot {
  return {
    installed: installed,
    installedAt: perfInstalledAt,
    loopCount: perfLoopCount,
    loopThrottled: perfLoopThrottled,
    loopWorstMs: perfLoopWorst,
    loopLastMs: perfLoopLast,
    jankCount: perfJankCount,
    jankWorstMs: perfJankWorst,
    jankLastMs: perfJankLast,
    jsErrorCount: perfJsError,
    rejectCount: perfReject,
    globalErrCount: perfGlobalErr,
    freezeCount: perfFreeze,
    nativeFaultCount: perfNativeFault,
    events: perfEvents.slice(),
    sampling: perfSamplerTimer >= 0,
    sampleCount: perfSampleTicks,
  };
}

/**
 * 清空内存记录（面板上的「清空」）。**只清计数与事件，不动 hilog** ——
 * 日志是给电脑上排查用的，面板清屏不该把它一起抹掉。
 */
export function clearPerfRecords(): void {
  perfLoopCount = 0;
  perfLoopThrottled = 0;
  perfLoopWorst = 0;
  perfLoopLast = 0;
  perfJankCount = 0;
  perfJankWorst = 0;
  perfJankLast = 0;
  perfJsError = 0;
  perfReject = 0;
  perfGlobalErr = 0;
  perfFreeze = 0;
  perfNativeFault = 0;
  perfEvents = [];
}
