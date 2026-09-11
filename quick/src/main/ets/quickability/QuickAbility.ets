import { AbilityConstant, ConfigurationConstant, UIAbility, Want, errorManager } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { window } from '@kit.ArkUI';

const DOMAIN = 0x0000;

export default class QuickAbility extends UIAbility {
  onCreate(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    try {
      this.context.getApplicationContext().setColorMode(ConfigurationConstant.ColorMode.COLOR_MODE_NOT_SET);
    } catch (err) {
      hilog.error(DOMAIN, 'testTag', 'Failed to set colorMode. Cause: %{public}s', JSON.stringify(err));
    }
    // 全局未捕获异常监听：把 JS 崩溃堆栈打进 hilog（系统 jscrash 文件无权限直接读取）
    try {
      const observer: errorManager.ErrorObserver = {
        onUnhandledException(errMsg: string): void {
          // errMsg 已包含异常信息与完整堆栈，逐行输出保证 hilog 不截断
          errMsg.split('\n').forEach((line: string, i: number): void => {
            hilog.error(DOMAIN, 'quickcore', 'JSERR%{public}d: %{public}s', i, line);
          });
        }
      };
      errorManager.on('error', observer);
    } catch (err) {
      hilog.error(DOMAIN, 'quickcore', 'errorManager setup failed: %{public}s', JSON.stringify(err));
    }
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