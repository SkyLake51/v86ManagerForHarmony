import { relationalStore } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';
import { util } from '@kit.ArkTS';
import { VmDisk, VmRecord, VmSnapshot } from '../domain/Models';
import { AppPaths } from './AppPaths';
import { FileUtil } from './FileUtil';
import { Log } from '../util/Log';

interface Ne2000Config {
  ne2000: boolean;
  acpi?: boolean;
  directWrite?: boolean;
  autoSavePaused?: boolean;
}

/**
 * RDB(SQLite) 虚拟机目录。表结构与桌面版一致：
 * vms / disks / snapshots，时间以 ISO-8601 字符串存储。
 */
export class VmRepository {
  private store: relationalStore.RdbStore | null = null;
  private initialized: boolean = false;

  async initialize(context: common.UIAbilityContext): Promise<void> {
    if (this.initialized) {
      return;
    }
    const config: relationalStore.StoreConfig = {
      name: 'v86manager.db',
      securityLevel: relationalStore.SecurityLevel.S1
    };
    this.store = await relationalStore.getRdbStore(context, config);
    await this.store.executeSql('CREATE TABLE IF NOT EXISTS vms (' +
      'id TEXT PRIMARY KEY, name TEXT NOT NULL, boot_image TEXT NOT NULL, ' +
      'state_path TEXT NOT NULL, created_at TEXT NOT NULL, ' +
      "boot_order TEXT NOT NULL DEFAULT 'fd', " +
      'config_json TEXT NOT NULL DEFAULT \'{"ne2000":false}\', ' +
      'memory_mb INTEGER NOT NULL DEFAULT 32)');
    await this.store.executeSql('CREATE TABLE IF NOT EXISTS disks (' +
      'vm_id TEXT NOT NULL, role TEXT NOT NULL, base_path TEXT NOT NULL, ' +
      'overlay_path TEXT NOT NULL, size_bytes INTEGER NOT NULL, ' +
      "media_type TEXT NOT NULL DEFAULT 'raw', read_only INTEGER NOT NULL DEFAULT 0, " +
      "base_sha256 TEXT NOT NULL DEFAULT '', PRIMARY KEY (vm_id, role))");
    await this.store.executeSql('CREATE TABLE IF NOT EXISTS snapshots (' +
      'id TEXT PRIMARY KEY, vm_id TEXT NOT NULL, name TEXT NOT NULL, ' +
      'created_at TEXT NOT NULL, state_path TEXT NOT NULL, ' +
      "boot_order TEXT NOT NULL DEFAULT 'fd', " +
      'config_json TEXT NOT NULL DEFAULT \'{"ne2000":false}\', ' +
      'memory_mb INTEGER NOT NULL DEFAULT 32, ' +
      "media_json TEXT NOT NULL DEFAULT '[]')");
    await this.ensureColumn('vms', 'boot_order', "TEXT NOT NULL DEFAULT 'fd'");
    await this.ensureColumn('vms', 'config_json', 'TEXT NOT NULL DEFAULT \'{"ne2000":false}\'');
    await this.ensureColumn('vms', 'memory_mb', 'INTEGER NOT NULL DEFAULT 32');
    await this.ensureColumn('snapshots', 'boot_order', "TEXT NOT NULL DEFAULT 'fd'");
    await this.ensureColumn('snapshots', 'config_json', 'TEXT NOT NULL DEFAULT \'{"ne2000":false}\'');
    await this.ensureColumn('snapshots', 'memory_mb', 'INTEGER NOT NULL DEFAULT 32');
    await this.ensureColumn('snapshots', 'media_json', "TEXT NOT NULL DEFAULT '[]'");
    await this.ensureColumn('disks', 'media_type', "TEXT NOT NULL DEFAULT 'raw'");
    await this.ensureColumn('disks', 'read_only', 'INTEGER NOT NULL DEFAULT 0');
    await this.ensureColumn('disks', 'base_sha256', "TEXT NOT NULL DEFAULT ''");
    await this.store.executeSql(
      "UPDATE disks SET media_type = 'floppy' WHERE role IN ('fda', 'fdb') AND media_type = 'raw'");
    await this.store.executeSql(
      "UPDATE disks SET media_type = 'iso', read_only = 1 WHERE role = 'cdrom' AND media_type = 'raw'");
    this.initialized = true;
  }

  list(): Promise<Array<VmRecord>> {
    return this.loadAll();
  }

  private async loadAll(): Promise<Array<VmRecord>> {
    const result: Array<VmRecord> = [];
    const store = this.requireStore();
    const disksByVm: Map<string, Array<VmDisk>> = new Map<string, Array<VmDisk>>();
    const diskSet = await store.querySql(
      'SELECT vm_id, role, base_path, overlay_path, size_bytes, media_type, read_only, base_sha256 ' +
        'FROM disks ORDER BY vm_id, role');
    try {
      while (diskSet.goToNextRow()) {
        const vmId = diskSet.getString(0);
        const disk = new VmDisk(diskSet.getString(1), diskSet.getString(2), diskSet.getString(3),
          diskSet.getLong(4), VmRepository.normalizeMediaType(diskSet.getString(1), diskSet.getString(5)),
          diskSet.getLong(6) !== 0, diskSet.getString(7));
        const list = disksByVm.get(vmId);
        if (list === undefined) {
          disksByVm.set(vmId, [disk]);
        } else {
          list.push(disk);
        }
      }
    } finally {
      diskSet.close();
    }

    const vmSet = await store.querySql(
      'SELECT id, name, boot_image, state_path, created_at, boot_order, config_json, memory_mb ' +
        'FROM vms ORDER BY created_at');
    try {
      while (vmSet.goToNextRow()) {
        const id = vmSet.getString(0);
        const disks = disksByVm.get(id);
        const record = new VmRecord(id, vmSet.getString(1), vmSet.getString(2), vmSet.getString(3),
          disks === undefined ? [] : disks, Date.parse(vmSet.getString(4)));
        record.bootOrder = VmRepository.normalizeBootOrder(vmSet.getString(5));
        record.ne2000 = VmRepository.readNe2000(vmSet.getString(6));
        record.acpi = VmRepository.readAcpi(vmSet.getString(6));
        record.directWrite = VmRepository.readDirectWrite(vmSet.getString(6));
        record.autoSavePaused = VmRepository.readAutoSavePaused(vmSet.getString(6));
        record.memoryMb = VmRepository.clampMemory(vmSet.getLong(7));
        result.push(record);
      }
    } finally {
      vmSet.close();
    }
    return result;
  }

  async get(id: string): Promise<VmRecord | null> {
    const all = await this.loadAll();
    for (let i = 0; i < all.length; i++) {
      if (all[i].id === id) {
        return all[i];
      }
    }
    return null;
  }

  async create(name: string, bootImagePath: string, dataImagePath: string,
    hdaImagePath: string): Promise<VmRecord> {
    const paths: Array<string> = [bootImagePath, dataImagePath, hdaImagePath];
    for (let i = 0; i < paths.length; i++) {
      if (paths[i].length > 0 && !FileUtil.isUri(paths[i]) && !FileUtil.exists(paths[i])) {
        throw new Error('VM 基础镜像不存在：' + paths[i]);
      }
    }
    const id = VmRepository.newId();
    AppPaths.ensureVmDirs(id);
    const disks: Array<VmDisk> = [];
    if (bootImagePath.length > 0) {
      disks.push(new VmDisk('fda', bootImagePath, '', FileUtil.size(bootImagePath), 'floppy'));
    }
    if (dataImagePath.length > 0) {
      disks.push(new VmDisk('fdb', dataImagePath, AppPaths.dataOverlayPath(id),
        FileUtil.size(dataImagePath), 'floppy'));
    }
    disks.push(new VmDisk('hda', hdaImagePath, AppPaths.hdaOverlayPath(id), FileUtil.size(hdaImagePath)));
    const bootImage = bootImagePath.length > 0 ? bootImagePath : hdaImagePath;
    const statePath = AppPaths.statePath(id);
    const createdAt = new Date().toISOString();
    const store = this.requireStore();

    await store.executeSql(
      'INSERT INTO vms(id, name, boot_image, state_path, created_at, boot_order, config_json, memory_mb) ' +
        "VALUES (?, ?, ?, ?, ?, 'fd', '{\"ne2000\":false}', 32)",
      [id, name, bootImage, statePath, createdAt]);
    for (let i = 0; i < disks.length; i++) {
      await this.writeDiskRow(id, disks[i]);
    }

    const record = new VmRecord(id, name, bootImage, statePath, disks, Date.now());
    return record;
  }

  async updateConfig(id: string, bootOrder: string, ne2000: boolean, acpi: boolean,
    memoryMb: number, directWrite: boolean = false, autoSavePaused: boolean = false): Promise<boolean> {
    const store = this.requireStore();
    const config: Ne2000Config = {
      ne2000: ne2000,
      acpi: acpi,
      directWrite: directWrite,
      autoSavePaused: autoSavePaused
    };
    await store.executeSql(
      'UPDATE vms SET boot_order = ?, config_json = ?, memory_mb = ? WHERE id = ?',
      [VmRepository.normalizeBootOrder(bootOrder), JSON.stringify(config),
        VmRepository.clampMemory(memoryMb), id]);
    return true;
  }

  async updateBootImage(id: string, bootImagePath: string): Promise<void> {
    await this.requireStore().executeSql('UPDATE vms SET boot_image = ? WHERE id = ?', [bootImagePath, id]);
  }

  async updateStatePath(id: string, statePath: string): Promise<void> {
    await this.requireStore().executeSql('UPDATE vms SET state_path = ? WHERE id = ?', [statePath, id]);
  }

  async setDisk(vmId: string, disk: VmDisk): Promise<void> {
    await this.writeDiskRow(vmId, disk);
  }

  private async writeDiskRow(vmId: string, disk: VmDisk): Promise<void> {
    await this.requireStore().executeSql(
      'INSERT OR REPLACE INTO disks(vm_id, role, base_path, overlay_path, size_bytes, media_type, ' +
        'read_only, base_sha256) VALUES (?, ?, ?, ?, ?, ?, ?, ?)',
      [vmId, disk.role, disk.basePath, disk.overlayPath, disk.sizeBytes,
        VmRepository.normalizeMediaType(disk.role, disk.mediaType), disk.readOnly ? 1 : 0, disk.baseSha256]);
  }

  async removeDisk(vmId: string, role: string): Promise<boolean> {
    const store = this.requireStore();
    const before = await store.querySql('SELECT COUNT(*) FROM disks WHERE vm_id = ? AND role = ?', [vmId, role]);
    let count = 0;
    try {
      if (before.goToNextRow()) {
        count = before.getLong(0);
      }
    } finally {
      before.close();
    }
    await store.executeSql('DELETE FROM disks WHERE vm_id = ? AND role = ?', [vmId, role]);
    return count > 0;
  }

  async delete(id: string): Promise<boolean> {
    const store = this.requireStore();
    const existing = await store.querySql('SELECT id FROM vms WHERE id = ?', [id]);
    let found = false;
    try {
      found = existing.goToNextRow();
    } finally {
      existing.close();
    }
    if (!found) {
      return false;
    }
    await store.executeSql('DELETE FROM snapshots WHERE vm_id = ?', [id]);
    await store.executeSql('DELETE FROM disks WHERE vm_id = ?', [id]);
    await store.executeSql('DELETE FROM vms WHERE id = ?', [id]);
    FileUtil.deleteDir(AppPaths.vmRoot(id));
    return true;
  }

  async listSnapshots(vmId: string): Promise<Array<VmSnapshot>> {
    const sql = vmId.length === 0
      ? 'SELECT id, vm_id, name, created_at, state_path, boot_order, config_json, memory_mb, media_json ' +
        'FROM snapshots ORDER BY created_at DESC'
      : 'SELECT id, vm_id, name, created_at, state_path, boot_order, config_json, memory_mb, media_json ' +
        'FROM snapshots WHERE vm_id = ? ORDER BY created_at DESC';
    const args: Array<relationalStore.ValueType> = vmId.length === 0 ? [] : [vmId];
    const result: Array<VmSnapshot> = [];
    const set = await this.requireStore().querySql(sql, args);
    try {
      while (set.goToNextRow()) {
        const snapshot = new VmSnapshot(set.getString(0), set.getString(1), set.getString(2),
          Date.parse(set.getString(3)), set.getString(4));
        snapshot.sizeBytes = FileUtil.dirSize(set.getString(4));
        snapshot.bootOrder = VmRepository.normalizeBootOrder(set.getString(5));
        snapshot.ne2000 = VmRepository.readNe2000(set.getString(6));
        snapshot.acpi = VmRepository.readAcpi(set.getString(6));
        snapshot.memoryMb = VmRepository.clampMemory(set.getLong(7));
        snapshot.mediaJson = set.getString(8);
        result.push(snapshot);
      }
    } finally {
      set.close();
    }
    return result;
  }

  async getSnapshot(id: string): Promise<VmSnapshot | null> {
    const set = await this.requireStore().querySql(
      'SELECT id, vm_id, name, created_at, state_path, boot_order, config_json, memory_mb, media_json ' +
        'FROM snapshots WHERE id = ? LIMIT 1', [id]);
    try {
      if (!set.goToNextRow()) {
        return null;
      }
      const snapshot = new VmSnapshot(set.getString(0), set.getString(1), set.getString(2),
        Date.parse(set.getString(3)), set.getString(4));
      snapshot.sizeBytes = FileUtil.dirSize(set.getString(4));
      snapshot.bootOrder = VmRepository.normalizeBootOrder(set.getString(5));
      snapshot.ne2000 = VmRepository.readNe2000(set.getString(6));
      snapshot.acpi = VmRepository.readAcpi(set.getString(6));
      snapshot.memoryMb = VmRepository.clampMemory(set.getLong(7));
      snapshot.mediaJson = set.getString(8);
      return snapshot;
    } finally {
      set.close();
    }
  }

  async createSnapshot(vmId: string, name: string, directory: string, createdAt: number,
    id: string, bootOrder: string, ne2000: boolean, acpi: boolean, memoryMb: number,
    mediaJson: string): Promise<VmSnapshot> {
    const config: Ne2000Config = { ne2000: ne2000, acpi: acpi };
    await this.requireStore().executeSql(
      'INSERT INTO snapshots(id, vm_id, name, created_at, state_path, boot_order, config_json, ' +
        'memory_mb, media_json) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)',
      [id, vmId, name, new Date(createdAt).toISOString(), directory,
        VmRepository.normalizeBootOrder(bootOrder), JSON.stringify(config),
        VmRepository.clampMemory(memoryMb), mediaJson]);
    const snapshot = new VmSnapshot(id, vmId, name, createdAt, directory);
    snapshot.sizeBytes = FileUtil.dirSize(directory);
    snapshot.bootOrder = VmRepository.normalizeBootOrder(bootOrder);
    snapshot.ne2000 = ne2000;
    snapshot.acpi = acpi;
    snapshot.memoryMb = VmRepository.clampMemory(memoryMb);
    snapshot.mediaJson = mediaJson;
    return snapshot;
  }

  async deleteSnapshot(id: string): Promise<boolean> {
    const store = this.requireStore();
    const set = await store.querySql('SELECT id FROM snapshots WHERE id = ?', [id]);
    let found = false;
    try {
      found = set.goToNextRow();
    } finally {
      set.close();
    }
    if (!found) {
      return false;
    }
    await store.executeSql('DELETE FROM snapshots WHERE id = ?', [id]);
    return true;
  }

  private async ensureColumn(table: string, column: string, definition: string): Promise<void> {
    const store = this.requireStore();
    let exists = false;
    try {
      const info = await store.querySql('PRAGMA table_info("' + table + '")');
      try {
        while (info.goToNextRow()) {
          if (info.getString(1) === column) {
            exists = true;
            break;
          }
        }
      } finally {
        info.close();
      }
    } catch (error) {
      // 新装数据库已包含全部列；PRAGMA 失败时无需迁移。
      Log.warn('table_info 不可用：' + table);
      return;
    }
    if (!exists) {
      await store.executeSql('ALTER TABLE "' + table + '" ADD COLUMN "' + column + '" ' + definition);
    }
  }

  private requireStore(): relationalStore.RdbStore {
    if (this.store === null) {
      throw new Error('VM 仓库尚未初始化');
    }
    return this.store;
  }

  static newId(): string {
    const uuid = util.generateRandomUUID(false).replace(/-/g, '');
    return uuid.substring(0, 12);
  }

  static normalizeBootOrder(bootOrder: string): string {
    const value = bootOrder.trim().toLowerCase();
    if (value === 'hd' || value === 'cd') {
      return value;
    }
    return 'fd';
  }

  static normalizeMediaType(role: string, mediaType: string): string {
    if (role === 'cdrom') {
      return 'iso';
    }
    if (role === 'fda' || role === 'fdb') {
      return 'floppy';
    }
    return mediaType.toLowerCase() === 'iso' ? 'iso' : 'raw';
  }

  static clampMemory(memoryMb: number): number {
    if (memoryMb < 16) {
      return 16;
    }
    if (memoryMb > 2048) {
      return 2048;
    }
    return memoryMb;
  }

  static readNe2000(configJson: string): boolean {
    try {
      const parsed = JSON.parse(configJson) as Ne2000Config;
      return parsed.ne2000 === true;
    } catch (error) {
      return false;
    }
  }

  static readAcpi(configJson: string): boolean {
    try {
      const parsed = JSON.parse(configJson) as Ne2000Config;
      return parsed.acpi === true;
    } catch (error) {
      return false;
    }
  }

  static readDirectWrite(configJson: string): boolean {
    try {
      const parsed = JSON.parse(configJson) as Ne2000Config;
      return parsed.directWrite === true;
    } catch (error) {
      return false;
    }
  }

  static readAutoSavePaused(configJson: string): boolean {
    try {
      const parsed = JSON.parse(configJson) as Ne2000Config;
      return parsed.autoSavePaused === true;
    } catch (error) {
      return false;
    }
  }
}
