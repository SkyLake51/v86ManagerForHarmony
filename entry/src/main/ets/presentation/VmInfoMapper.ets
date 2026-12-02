import { VmInfo, VmRecord, VmSessionState, VmStatus } from '../domain/Models';
import { SessionRuntime } from '../hosting/VmSessionManager';
import { Format } from '../util/Format';

/** 记录 + 运行时 → 页面展示模型（对应桌面版 VmInfoMapper）。 */
export class VmInfoMapper {
  static map(record: VmRecord, runtime: SessionRuntime | null, activeId: string, snapshotCount: number,
    latestSnapshotName: string, latestSnapshotSizeBytes: number): VmInfo {
    const info = new VmInfo();
    info.id = record.id;
    info.name = record.name;
    info.os = '';
    const trimmed = record.name.trim();
    info.osBadge = trimmed.length === 0 ? 'V' : trimmed.substring(0, 1).toUpperCase();
    if (runtime !== null && runtime.session.state === VmSessionState.RUNNING) {
      info.status = VmStatus.RUNNING;
    } else if (runtime !== null && runtime.session.state === VmSessionState.PAUSED) {
      info.status = VmStatus.PAUSED;
    } else {
      info.status = VmStatus.STOPPED;
    }
    info.vcpu = 1;
    info.memoryMb = record.memoryMb;
    const hda = record.getDisk('hda');
    if (hda !== undefined) {
      info.diskGb = Math.max(1, Math.floor(hda.sizeBytes / 1024 / 1024 / 1024));
      info.diskDisplay = hda.sizeBytes >= 1024 * 1024 * 1024
        ? Format.oneDecimal(hda.sizeBytes / 1024 / 1024 / 1024) + ' GB'
        : Math.round(hda.sizeBytes / 1024 / 1024).toString() + ' MB';
    } else {
      info.diskGb = 0;
      info.diskDisplay = '—';
    }
    let capacity = 0;
    let dirty = 0;
    if (runtime !== null) {
      if (runtime.dataDisk !== null) {
        capacity += runtime.dataDisk.length;
        dirty += runtime.dataDisk.dirtyBytes;
      }
      if (runtime.hdaDisk !== null) {
        capacity += runtime.hdaDisk.length;
        dirty += runtime.hdaDisk.dirtyBytes;
      }
    }
    info.diskUsageDisplay = capacity > 0 ? Format.formatBytes(dirty) + ' / ' + Format.formatBytes(capacity) : '—';
    info.diskUsageRatio = capacity > 0 ? Math.max(0, Math.min(1, dirty / capacity)) : 0;
    info.snapshotCount = snapshotCount;
    info.latestSnapshotName = latestSnapshotName;
    info.latestSnapshotSizeBytes = latestSnapshotSizeBytes;
    info.uptime = runtime !== null ? Format.uptime(runtime.session.uptimeSeconds()) : '—';
    info.image = record.bootImagePath;
    info.bootOrder = record.bootOrder;
    info.ne2000 = record.ne2000;
    info.accentBg = '#DCE9FF';
    info.accentFg = '#1E40AF';
    info.isSelected = record.id === activeId;
    return info;
  }
}
