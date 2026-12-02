import { VmRecord, VmSession, VmSessionState, VmSnapshot } from '../domain/Models';
import { AppPaths } from '../storage/AppPaths';
import { FileUtil } from '../storage/FileUtil';
import { VmRepository } from '../storage/VmRepository';
import { SnapshotMediaManifest } from './SnapshotMediaManifest';

/**
 * V1 冷快照：要求虚拟机处于停止状态，复制 overlay + 可选 machine.state。
 * 完整快照 = overlay + state + 介质清单；冷快照 = 仅 overlay。
 */
export class SnapshotService {
  private repository: VmRepository;

  constructor(repository: VmRepository) {
    this.repository = repository;
  }

  async create(record: VmRecord, session: VmSession, name: string): Promise<VmSnapshot> {
    if (session.state !== VmSessionState.STOPPED) {
      throw new Error('请先停止虚拟机，再创建冷快照。');
    }
    const id = VmRepository.newId();
    const directory = AppPaths.snapshotRoot(record.id, id);
    try {
      FileUtil.ensureDir(directory);
      for (let i = 0; i < record.disks.length; i++) {
        const disk = record.disks[i];
        if (disk.overlayPath.length > 0 && FileUtil.exists(disk.overlayPath)) {
          FileUtil.copy(disk.overlayPath, AppPaths.join(directory, disk.role + '.overlay'));
        }
      }
      if (FileUtil.exists(session.statePath)) {
        FileUtil.copy(session.statePath, AppPaths.join(directory, 'machine.state'));
      }
      const createdAt = Date.now();
      const mediaJson = await SnapshotMediaManifest.build(record);
      return await this.repository.createSnapshot(record.id, name, directory, createdAt, id,
        record.bootOrder, record.ne2000, record.acpi, record.memoryMb, mediaJson);
    } catch (error) {
      // 失败时清理半成品目录，避免留下没有数据库记录的快照。
      FileUtil.deleteDir(directory);
      throw error as Error;
    }
  }

  async copy(snapshot: VmSnapshot, record: VmRecord): Promise<VmSnapshot> {
    if (!FileUtil.exists(snapshot.directoryPath)) {
      throw new Error('快照目录不存在。');
    }
    const id = VmRepository.newId();
    const directory = AppPaths.snapshotRoot(record.id, id);
    FileUtil.ensureDir(directory);
    const entries = FileUtil.list(snapshot.directoryPath);
    for (let i = 0; i < entries.length; i++) {
      const source = AppPaths.join(snapshot.directoryPath, entries[i]);
      if (!FileUtil.isDirectory(source)) {
        FileUtil.copy(source, AppPaths.join(directory, entries[i]));
      }
    }
    return this.repository.createSnapshot(record.id, snapshot.name + ' 副本', directory, Date.now(), id,
      snapshot.bootOrder, snapshot.ne2000, snapshot.acpi, snapshot.memoryMb, snapshot.mediaJson);
  }

  async delete(snapshot: VmSnapshot): Promise<void> {
    await this.repository.deleteSnapshot(snapshot.id);
    FileUtil.deleteDir(snapshot.directoryPath);
  }

  /** 恢复 overlay（和可选 state）；返回是否恢复了内存状态。 */
  async restoreFiles(snapshot: VmSnapshot, record: VmRecord): Promise<boolean> {
    if (!FileUtil.exists(snapshot.directoryPath)) {
      throw new Error('快照目录不存在。');
    }
    if (snapshot.bootOrder !== record.bootOrder || snapshot.ne2000 !== record.ne2000 ||
      snapshot.acpi !== record.acpi || snapshot.memoryMb !== record.memoryMb) {
      throw new Error('快照的启动顺序、内存或设备配置与当前虚拟机不一致，拒绝恢复。');
    }
    const mediaError = await SnapshotMediaManifest.validate(snapshot.mediaJson, record);
    if (mediaError !== null) {
      throw new Error(mediaError);
    }

    for (let i = 0; i < record.disks.length; i++) {
      const disk = record.disks[i];
      const destination = disk.overlayPath;
      if (destination.length === 0) {
        continue;
      }
      const source = AppPaths.join(snapshot.directoryPath, disk.role + '.overlay');
      // 快照中没有该 role 的 overlay 时，恢复应回到 base（清空 overlay），
      // 而不是保留当前盘造成新旧混合。
      this.replaceFile(source, destination);
    }

    const stateSource = AppPaths.join(snapshot.directoryPath, 'machine.state');
    const canRestoreState = snapshot.mediaJson.length > 2 && snapshot.mediaJson !== '[]' &&
      FileUtil.exists(stateSource);
    if (canRestoreState) {
      this.replaceFile(stateSource, record.statePath);
    } else {
      FileUtil.deleteFile(record.statePath);
    }
    return canRestoreState;
  }

  /**
   * 以“临时文件 + 备份 + 回滚”的方式替换目标文件：
   * 复制失败不会破坏当前盘；成功后删除备份。
   */
  private replaceFile(source: string, destination: string): void {
    const hasSource = source.length > 0 && FileUtil.exists(source);
    const temp = destination + '.restore-new';
    const backup = destination + '.restore-bak';
    FileUtil.deleteFile(temp);
    FileUtil.deleteFile(backup);
    try {
      if (hasSource) {
        FileUtil.copy(source, temp);
      }
      if (FileUtil.exists(destination)) {
        FileUtil.move(destination, backup);
      }
      FileUtil.deleteFile(destination + '.journal');
      if (hasSource) {
        FileUtil.move(temp, destination);
      }
      FileUtil.deleteFile(backup);
    } catch (error) {
      FileUtil.deleteFile(destination);
      if (FileUtil.exists(backup)) {
        FileUtil.move(backup, destination);
      }
      FileUtil.deleteFile(temp);
      throw error as Error;
    }
  }
}
