import { hilog } from '@kit.PerformanceAnalysisKit';

/** hilog 薄封装；Tag 固定，便于 hdc shell hilog 过滤。 */
export class Log {
  private static readonly domain: number = 0x0000;
  private static readonly tag: string = 'V86Manager';

  static info(message: string): void {
    hilog.info(Log.domain, Log.tag, '%{public}s', message);
  }

  static warn(message: string): void {
    hilog.warn(Log.domain, Log.tag, '%{public}s', message);
  }

  static error(message: string): void {
    hilog.error(Log.domain, Log.tag, '%{public}s', message);
  }

  static exception(scope: string, error: Object): void {
    const message = error instanceof Error ? (error as Error).message : JSON.stringify(error);
    hilog.error(Log.domain, Log.tag, '%{public}s: %{public}s', scope, message);
  }
}
