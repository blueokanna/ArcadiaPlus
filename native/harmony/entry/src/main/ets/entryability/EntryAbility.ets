import { Configuration, UIAbility } from '@kit.AbilityKit';
import { window } from '@kit.ArkUI';
import { hilog } from '@kit.PerformanceAnalysisKit';

export default class EntryAbility extends UIAbility {
  onWindowStageCreate(stage: window.WindowStage): void {
    stage.loadContent('pages/Index', (error) => {
      if (error.code !== 0) hilog.error(0x0000, 'ArcadiaPro', 'Window content failed %{public}d', error.code);
    });
  }

  onConfigurationUpdate(_configuration: Configuration): void {
    this.context.eventHub.emit('arcadia.environment');
  }
}
