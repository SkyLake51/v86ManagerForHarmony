import { AbilityConstant, UIAbility, Want } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { window } from '@kit.ArkUI';
import { AppContext } from '../app/AppContext';

const TAG: string = 'V86Manager';
const DOMAIN: number = 0x0000;

export default class EntryAbility extends UIAbility {
  onCreate(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    hilog.info(DOMAIN, TAG, 'EntryAbility onCreate');
  }

  onWindowStageCreate(windowStage: window.WindowStage): void {
    windowStage.loadContent('pages/Index', (err) => {
      if (err.code) {
        hilog.error(DOMAIN, TAG, 'loadContent failed: %{public}s', JSON.stringify(err));
        return;
      }
      hilog.info(DOMAIN, TAG, 'loadContent succeeded');
    });
  }

  onDestroy(): void {
    hilog.info(DOMAIN, TAG, 'EntryAbility onDestroy');
    AppContext.shutdown().catch((error: Object) => {
      hilog.error(DOMAIN, TAG, 'shutdown failed: %{public}s', JSON.stringify(error));
    });
  }

  onBackground(): void {
    // 状态由 host 定时保存（machine.state + resume marker），这里只记录生命周期。
    hilog.info(DOMAIN, TAG, 'EntryAbility onBackground');
  }
}
