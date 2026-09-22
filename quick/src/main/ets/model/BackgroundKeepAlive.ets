import { common, wantAgent, WantAgent } from '@kit.AbilityKit';
import { backgroundTaskManager } from '@kit.BackgroundTasksKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { DOMAIN } from '../common/AppConstants';

// 申请失败后的重试间隔。连续任务申请会被系统拒绝（如通知校验未过、名额已达上限），
// 失败后每次 sync 都重试等于每 2 秒打扰系统一次，因此失败后退避一段时间再试。
const RETRY_MS = 10000;

// 续期周期。为什么需要它 —— 这是 DATA_TRANSFER 类型的硬限制（SDK 原文）：
//   「传输期间应用需要持续更新进度，**超过 10 分钟没有进度更新，DATA_TRANSFER 类型的连续任务
//     会被系统撤销**」，且「进度更新的通知类型必须是实况窗」。
// 而官方同时明确 updateBackgroundRunning 对**含数据传输类型**的任务一律返回失败，
// 所以「免权限」能走的唯一路子是：在 10 分钟窗口内**重新申请一次**（stop → start，计时随之重置）。
// 取 5 分钟留出一次失败的余量：这一跳失败，下一跳（再 5 分钟）落点仍在 10 分钟以内。
// 若将来实况窗权限批下来，正规做法是改为上报实况窗进度，本类可退化成「只申请不续期」。
const REFRESH_MS = 5 * 60 * 1000;

/**
 * 连续任务（长时任务）看守 —— 把「应用里有一件必须跑完的长活儿」翻译成系统能听懂的一件事。
 *
 * 为什么需要它：应用退到后台会被**冻结**（进程不调度、定时器不跑），而本应用有一批
 * 不能中断的长活儿：SFTP 上传下载、会话录制、批量执行、Docker / Compose 操作。
 * 冻结之后传输停在中途、录制断掉；更隐蔽的是**监控阈值告警不会再判定** ——
 * 告警通知只在应用处于后台时推送（见 Index.checkAlerts），应用被冻结后就再也推不出来。
 *
 * 权限：`ohos.permission.KEEP_BACKGROUND_RUNNING`，随包声明即生效（**不需要去开发者后台申请**）。
 * 需要 ACL 申请的是 `_SYSTEM` 那个，只在用 TASK_KEEPING（计算型保活）或特殊场景时才用得上，
 * 本应用用的是 DATA_TRANSFER，不在其列。
 *
 * 语义：调用方把「当前有哪些长活儿在跑」报进来（reasons），本类翻译成
 * 「申请一次 / 释放一次连续任务」。理由集合为空即释放 —— 连续任务长期占用会触发
 * 系统管控且费电，所以只在真有跑着的活儿时持有它，用完立刻还回去。
 *
 * 幂等：可以每 2 秒被调用一次（Index 的监控定时器就是这么做的），状态没变时不下发系统调用。
 * 这样各个「长活儿」的启停点不需要各自接线，状态收敛由调用方的周期心跳保证。
 */
export class BackgroundKeepAlive {
  private reasons: string[] = [];
  private running: boolean = false;
  private busy: boolean = false;
  private lastFailAt: number = 0;
  private refreshTimer: number = -1;

  /** 报备当前在跑的长活儿；空数组表示没有长活儿，释放连续任务 */
  sync(ctx: common.UIAbilityContext, reasons: string[]): void {
    this.reasons = reasons;
    this.apply(ctx);
  }

  /** 当前是否持有连续任务（仅用于日志/自检） */
  isRunning(): boolean {
    return this.running;
  }

  private apply(ctx: common.UIAbilityContext): void {
    if (this.busy) {
      // 上一次申请/释放/续期还没回来：不并发下发。下一跳 sync 会按最新状态重新对齐
      return;
    }
    const want = this.reasons.length > 0;
    if (want === this.running) {
      return;
    }
    if (want && Date.now() - this.lastFailAt < RETRY_MS) {
      return;
    }
    this.busy = true;
    if (want) {
      this.start(ctx);
    } else {
      this.stop(ctx);
    }
  }

  private start(ctx: common.UIAbilityContext): void {
    // WantAgent：系统为连续任务挂的那条通知点一下能回到本应用。
    // 用当前包的 bundleName 而不是写死字符串，避免改包名后通知点不动。
    const info: wantAgent.WantAgentInfo = {
      wants: [{ bundleName: ctx.applicationInfo.name, abilityName: 'QuickAbility' }],
      actionType: wantAgent.OperationType.START_ABILITY,
      requestCode: 100,
      actionFlags: [wantAgent.WantAgentFlags.UPDATE_PRESENT_FLAG],
    };
    wantAgent.getWantAgent(info)
      .then((agent: WantAgent): Promise<void> => {
        return backgroundTaskManager.startBackgroundRunning(
          ctx, backgroundTaskManager.BackgroundMode.DATA_TRANSFER, agent);
      })
      .then((): void => {
        this.running = true;
        this.busy = false;
        hilog.info(DOMAIN, 'quickcore', 'continuous task on: %{public}s', this.reasons.join(','));
        this.armRefresh(ctx);
      })
      .catch((e: BusinessError): void => {
        this.busy = false;
        this.lastFailAt = Date.now();
        hilog.warn(DOMAIN, 'quickcore', 'continuous task start failed %{public}d', e.code);
      });
  }

  private stop(ctx: common.UIAbilityContext): void {
    this.disarmRefresh();
    backgroundTaskManager.stopBackgroundRunning(ctx)
      .then((): void => {
        this.running = false;
        this.busy = false;
        hilog.info(DOMAIN, 'quickcore', 'continuous task off');
      })
      .catch((e: BusinessError): void => {
        // 释放失败也按「已释放」记账：宁可漏一次释放（能力销毁时系统会兜底回收），
        // 也不能把 running 卡在 true —— 那会让之后所有申请都被上面的「状态未变」挡掉
        this.running = false;
        this.busy = false;
        hilog.warn(DOMAIN, 'quickcore', 'continuous task stop failed %{public}d', e.code);
      });
  }

  /**
   * 挂上续期定时器（见 REFRESH_MS 的说明）。只在持有期间存在 ——
   * 连续任务本身保证进程不被挂起，所以后台时这个定时器照常会跳。
   */
  private armRefresh(ctx: common.UIAbilityContext): void {
    if (this.refreshTimer >= 0) {
      return;
    }
    this.refreshTimer = setInterval((): void => {
      if (!this.running || this.busy || this.reasons.length === 0) {
        return;
      }
      this.busy = true;
      this.refresh(ctx);
    }, REFRESH_MS);
  }

  private disarmRefresh(): void {
    if (this.refreshTimer >= 0) {
      clearInterval(this.refreshTimer);
      this.refreshTimer = -1;
    }
  }

  /**
   * 续期：先停再起，重置系统的 10 分钟计时。
   * 两步之间 hold 住 busy，避免与心跳里的 sync 撞车；任一步失败都落到
   * 「未持有」状态，交给调用方下一跳心跳重新申请（自愈）。
   */
  private refresh(ctx: common.UIAbilityContext): void {
    backgroundTaskManager.stopBackgroundRunning(ctx)
      .then((): void => {
        this.running = false;
        this.busy = false;
        hilog.info(DOMAIN, 'quickcore', 'continuous task refreshed (10min window reset)');
        this.start(ctx);
      })
      .catch((e: BusinessError): void => {
        this.running = false;
        this.busy = false;
        hilog.warn(DOMAIN, 'quickcore', 'continuous task refresh failed %{public}d', e.code);
      });
  }
}
