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
        if (!throttleAllow(TAG_LOOP_BLOCK)) {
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

  hilog.info(DOMAIN, TAG_HIAPP, '全局可观测性观测器已安装');
}
