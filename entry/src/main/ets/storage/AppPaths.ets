import { FileUtil } from './FileUtil';

/** HarmonyOS 应用沙箱内的数据目录布局。 */
export class AppPaths {
  private static ready: boolean = false;
  private static dataRootPath: string = '';
  private static databaseRootPath: string = '';
  private static dbFile: string = '';

  static init(filesDir: string, databaseDir: string): void {
    if (AppPaths.ready) {
      return;
    }
    AppPaths.dataRootPath = AppPaths.join(filesDir, 'V86Manager');
    AppPaths.databaseRootPath = databaseDir;
    AppPaths.dbFile = AppPaths.join(databaseDir, 'rdb/v86manager.db');
    FileUtil.ensureDir(AppPaths.dataRootPath);
    FileUtil.ensureDir(AppPaths.vmsRoot());
    FileUtil.ensureDir(AppPaths.mediaRoot());
    FileUtil.ensureDir(AppPaths.logsRoot());
    AppPaths.ready = true;
  }

  static isReady(): boolean {
    return AppPaths.ready;
  }

  static dataRoot(): string {
    return AppPaths.dataRootPath;
  }

  static databasePath(): string {
    return AppPaths.dbFile;
  }

  static databaseDir(): string {
    return AppPaths.databaseRootPath;
  }

  static vmsRoot(): string {
    return AppPaths.join(AppPaths.dataRootPath, 'vms');
  }

  static mediaRoot(): string {
    return AppPaths.join(AppPaths.dataRootPath, 'media');
  }

  static logsRoot(): string {
    return AppPaths.join(AppPaths.dataRootPath, 'logs');
  }

  static vmRoot(id: string): string {
    return AppPaths.join(AppPaths.vmsRoot(), id);
  }

  static statePath(id: string): string {
    return AppPaths.join(AppPaths.vmRoot(id), 'machine.state');
  }

  static dataOverlayPath(id: string): string {
    return AppPaths.join(AppPaths.vmRoot(id), 'fdb.overlay');
  }

  static hdaOverlayPath(id: string): string {
    return AppPaths.join(AppPaths.vmRoot(id), 'hda.overlay');
  }

  static hdbOverlayPath(id: string): string {
    return AppPaths.join(AppPaths.vmRoot(id), 'hdb.overlay');
  }

  static snapshotsRoot(id: string): string {
    return AppPaths.join(AppPaths.vmRoot(id), 'snapshots');
  }

  static snapshotRoot(id: string, snapshotId: string): string {
    return AppPaths.join(AppPaths.snapshotsRoot(id), snapshotId);
  }

  static ensureVmDirs(id: string): void {
    FileUtil.ensureDir(AppPaths.vmRoot(id));
    FileUtil.ensureDir(AppPaths.snapshotsRoot(id));
  }

  static join(left: string, right: string): string {
    if (left.length === 0) {
      return right;
    }
    if (right.length === 0) {
      return left;
    }
    const leftSlash = left.endsWith('/');
    const rightSlash = right.startsWith('/');
    if (leftSlash && rightSlash) {
      return left + right.substring(1);
    }
    if (!leftSlash && !rightSlash) {
      return left + '/' + right;
    }
    return left + right;
  }
}
