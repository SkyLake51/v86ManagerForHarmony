import { AppContext } from '../app/AppContext';
import { AppPaths } from '../storage/AppPaths';
import { FileUtil } from '../storage/FileUtil';

/** 存储统计：VM 数据 + 快照 + 数据库。 */
export class StorageStats {
  dataBytes: number = 0;
  snapshotBytes: number = 0;
  databaseBytes: number = 0;
  totalBytes: number = 0;
  snapshotCount: number = 0;
  vmOnlyBytes: number = 0;

  static async compute(): Promise<StorageStats> {
    const stats = new StorageStats();
    stats.dataBytes = FileUtil.dirSize(AppPaths.vmsRoot());
    stats.databaseBytes = FileUtil.size(AppPaths.databasePath());
    if (AppContext.repository !== null) {
      const snapshots = await AppContext.repository.listSnapshots('');
      stats.snapshotCount = snapshots.length;
      for (let i = 0; i < snapshots.length; i++) {
        stats.snapshotBytes += snapshots[i].sizeBytes;
      }
    }
    stats.vmOnlyBytes = Math.max(0, stats.dataBytes - stats.snapshotBytes);
    stats.totalBytes = stats.dataBytes + stats.databaseBytes;
    return stats;
  }
}
