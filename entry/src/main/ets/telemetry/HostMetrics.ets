import { hidebug } from '@kit.PerformanceAnalysisKit';
import { Log } from '../util/Log';

/** 宿主侧遥测。v86 不暴露 guest CPU/内存，因此这些值明确标注为「配置/宿主」。 */
export class HostMetrics {
  static cpuPercent(): number {
    try {
      const value = hidebug.getCpuUsage();
      if (value >= 0) {
        return Math.max(0, Math.min(100, value));
      }
    } catch (error) {
      Log.warn('hidebug.getCpuUsage 不可用');
    }
    return 0;
  }

  static workingSetBytes(): number {
    try {
      const pss = hidebug.getPss();
      const kb = parseInt(pss.toString(), 10);
      if (!isNaN(kb) && kb > 0) {
        return kb * 1024;
      }
    } catch (error) {
      Log.warn('hidebug.getPss 不可用');
    }
    return 0;
  }
}
