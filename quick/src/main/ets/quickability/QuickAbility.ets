import { AbilityConstant, ConfigurationConstant, UIAbility, Want } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { window } from '@kit.ArkUI';
import { DOMAIN } from '../common/AppConstants';
import { installGlobalObservability, startJankSampler } from '../common/Observability';

export default class QuickAbility extends UIAbility {
  onCreate(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    try {
      this.context.getApplicationContext().setColorMode(ConfigurationConstant.ColorMode.COLOR_MODE_NOT_SET);
    } catch (err) {
      hilog.error(DOMAIN, 'testTag', 'Failed to set colorMode. Cause: %{public}s', JSON.stringify(err));
    }
    // 全局静默失败可观测性：未捕获异常 / Promise rejection / 主线程卡顿 / 冻屏 /
    // 原生崩溃统一写入 hilog。必须在业务逻辑之前挂上，否则启动阶段的失败会漏采。
    installGlobalObservability();
    // 主线程顿挫自采样：系统只上报 >1000ms 的阻塞，200~900ms 的顿挫同样烦人却永远不被上报。
    // 每秒一个定时器量「迟到多少」，补上这段盲区（性能面板的数据源之一，见其文件头）
    startJankSampler();
    hilog.info(DOMAIN, 'testTag', '%{public}s', 'Ability onCreate');
  }

  onDestroy(): void {
    hilog.info(DOMAIN, 'testTag', '%{public}s', 'Ability onDestroy');
  }

  onWindowStageCreate(windowStage: window.WindowStage): void {
    // Main window is created, set main page for this ability
    hilog.info(DOMAIN, 'testTag', '%{public}s', 'Ability onWindowStageCreate');

    windowStage.loadContent('pages/Index', (err) => {
      if (err.code) {
        hilog.error(DOMAIN, 'testTag', 'Failed to load the content. Cause: %{public}s', JSON.stringify(err));
        return;
      }
      hilog.info(DOMAIN, 'testTag', 'Succeeded in loading the content.');
      // 全屏沉浸：内容延伸到状态栏/导航条区域，系统栏透明（消除上下白边）
      try {
        const win = windowStage.getMainWindowSync();
        win.setWindowLayoutFullScreen(true);
        win.setWindowSystemBarProperties({
          statusBarContentColor: '#FFFFFF',
          navigationBarContentColor: '#FFFFFF'
        });
        // 状态栏高度（换算 vp）存入 AppStorage，页面顶部避让防止被状态栏文字遮挡
        const area = win.getWindowAvoidArea(window.AvoidAreaType.TYPE_SYSTEM);
        const density = win.getWindowDensityInfo()?.defaultDensity ?? 2;
        AppStorage.setOrCreate('topAvoidVp', density > 0 ? area.topRect.height / density : 0);
      } catch (e) {
        hilog.error(DOMAIN, 'testTag', 'fullscreen setup failed: %{public}s', JSON.stringify(e));
      }
    });
  }

  onWindowStageDestroy(): void {
    // Main window is destroyed, release UI related resources
    hilog.info(DOMAIN, 'testTag', '%{public}s', 'Ability onWindowStageDestroy');
  }

  onForeground(): void {
    // Ability has brought to foreground
    AppStorage.setOrCreate('appInBackground', false);
    hilog.info(DOMAIN, 'testTag', '%{public}s', 'Ability onForeground');
  }

  onBackground(): void {
    // Ability has back to background
    AppStorage.setOrCreate('appInBackground', true);
    hilog.info(DOMAIN, 'testTag', '%{public}s', 'Ability onBackground');
  }
}