import { VmRecord } from '../domain/Models';
import { DiskService } from './DiskService';
import { FileUtil } from './FileUtil';
import { Log } from '../util/Log';

export class OverlayCommitResult {
  bytes: number = 0;
  diskCount: number = 0;
  roles: Array<string> = [];
}

/** 把 VM 的 fdb/hda/hdb overlay 合并回各自的基础 IMG。调用前必须停止 VM 并关闭会话。 */
export class OverlayCommitService {
  static async commit(record: VmRecord): Promise<OverlayCommitResult> {
    const result = new OverlayCommitResult();
    const roles: Array<string> = ['fdb', 'hda', 'hdb'];
    const committedBases: Array<string> = [];
    for (let i = 0; i < roles.length; i++) {
      const disk = record.getDisk(roles[i]);
      if (disk === undefined || disk.overlayPath.length === 0) {
        continue;
      }
      if (!FileUtil.exists(disk.basePath) || !FileUtil.exists(disk.overlayPath)) {
        continue;
      }
      if (committedBases.indexOf(disk.basePath) >= 0) {
        continue;
      }
      const written = await DiskService.commitOverlayToBase(disk.basePath, disk.overlayPath);
      if (written > 0) {
        result.bytes += written;
        result.diskCount += 1;
        result.roles.push(roles[i]);
      }
      committedBases.push(disk.basePath);
    }
    Log.info('overlay 提交完成：' + result.bytes.toString() + ' 字节 / ' +
      result.diskCount.toString() + ' 块盘');
    return result;
  }
}
