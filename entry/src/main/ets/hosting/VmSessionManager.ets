import { VmDisk, VmMetrics, VmRecord, VmSession, VmSessionState } from '../domain/Models';
import { DiskService, PortableDiskService } from '../storage/DiskService';
import { FileUtil } from '../storage/FileUtil';
import { IsoMediaService } from '../storage/IsoMediaService';
import { VmRepository } from '../storage/VmRepository';
import { HostMetrics } from '../telemetry/HostMetrics';
import { Log } from '../util/Log';

/** 一个活动会话的运行时句柄：媒体 + 状态 + 采样。 */
export class SessionRuntime {
  session: VmSession;
  dataDisk: DiskService | PortableDiskService | null = null;
  hdaDisk: DiskService | PortableDiskService | null = null;
  hdbDisk: DiskService | PortableDiskService | null = null;
  cdrom: IsoMediaService | null = null;

  constructor(session: VmSession) {
    this.session = session;
  }

  close(): void {
    if (this.dataDisk !== null) {
      this.dataDisk.close();
      this.dataDisk = null;
    }
    if (this.hdaDisk !== null) {
      this.hdaDisk.close();
      this.hdaDisk = null;
    }
    if (this.hdbDisk !== null) {
      this.hdbDisk.close();
      this.hdbDisk = null;
    }
    if (this.cdrom !== null) {
      this.cdrom.close();
      this.cdrom = null;
    }
  }
}

/**
 * 活动会话注册表。VM 记录来自 RDB；这里只负责运行时与磁盘句柄。
 * 约束：同一时间只允许一个 Running/Starting 会话。
 */
export class VmSessionManager {
  private sessions: Map<string, SessionRuntime> = new Map<string, SessionRuntime>();

  get sessionCount(): number {
    return this.sessions.size;
  }

  all(): Array<VmSession> {
    const result: Array<VmSession> = [];
    this.sessions.forEach((runtime: SessionRuntime) => {
      result.push(runtime.session);
    });
    return result;
  }

  findRuntime(id: string): SessionRuntime | null {
    const runtime = this.sessions.get(id);
    return runtime === undefined ? null : runtime;
  }

  find(id: string): VmSession | null {
    const runtime = this.sessions.get(id);
    return runtime === undefined ? null : runtime.session;
  }

  /** 复用已有会话或按记录新建（会打开磁盘 overlay）。 */
  getOrCreate(record: VmRecord): SessionRuntime {
    const existing = this.sessions.get(record.id);
    if (existing !== undefined) {
      return existing;
    }
    const runtime = this.create(record);
    this.sessions.set(runtime.session.id, runtime);
    return runtime;
  }

  create(record: VmRecord): SessionRuntime {
    const fda = record.getDisk('fda');
    const fdb = record.getDisk('fdb');
    const hda = record.getDisk('hda');
    const hdb = record.getDisk('hdb');
    const cdrom = record.getDisk('cdrom');
    const boot = VmSessionManager.firstExistingBoot(record, fda, hda, cdrom);
    const session = new VmSession(record.id, record.name, boot, record.statePath,
      VmRepository.normalizeBootOrder(record.bootOrder), record.ne2000, record.acpi,
      Math.min(2048, Math.max(16, record.memoryMb)) * 1024 * 1024, record.autoSavePaused);
    if (fda !== undefined) {
      session.fdaPath = fda.basePath;
    }
    if (fdb !== undefined) {
      session.dataImagePath = fdb.basePath;
    }
    if (hda !== undefined) {
      Log.info('hda 配置：' + hda.basePath + '，exists=' +
        (FileUtil.isUri(hda.basePath) || FileUtil.exists(hda.basePath)).toString() +
        '，direct=' + record.directWrite.toString());
    }
    const runtime = new SessionRuntime(session);

    if (record.directWrite) {
      // 直接写入模式：跳过 overlay，所有写操作直接落基础 IMG（支持外部 URI）。
      if (fdb !== undefined && (FileUtil.isUri(fdb.basePath) || FileUtil.exists(fdb.basePath))) {
        runtime.dataDisk = PortableDiskService.open(fdb.basePath);
      }
      if (hda !== undefined && (FileUtil.isUri(hda.basePath) || FileUtil.exists(hda.basePath))) {
        runtime.hdaDisk = PortableDiskService.open(hda.basePath);
      }
      if (hda !== undefined && (FileUtil.isUri(hda.basePath) || FileUtil.exists(hda.basePath)) &&
        hdb !== undefined && (FileUtil.isUri(hdb.basePath) || FileUtil.exists(hdb.basePath))) {
        runtime.hdbDisk = PortableDiskService.open(hdb.basePath);
      }
    } else {
      if (fdb !== undefined && fdb.overlayPath.length > 0 && FileUtil.exists(fdb.basePath)) {
        runtime.dataDisk = DiskService.open(fdb.basePath, fdb.overlayPath);
      }
      if (hda !== undefined && hda.overlayPath.length > 0 && FileUtil.exists(hda.basePath)) {
        runtime.hdaDisk = DiskService.open(hda.basePath, hda.overlayPath);
      }
      if (runtime.hdaDisk !== null && hdb !== undefined && hdb.overlayPath.length > 0 &&
        FileUtil.exists(hdb.basePath)) {
        runtime.hdbDisk = DiskService.open(hdb.basePath, hdb.overlayPath);
      }
    }
    if (cdrom !== undefined && FileUtil.exists(cdrom.basePath)) {
      runtime.cdrom = IsoMediaService.open(cdrom.basePath);
    }
    Log.info('hda 打开结果：' + (runtime.hdaDisk === null ? 'null' : runtime.hdaDisk.length.toString()));
    return runtime;
  }

  private static firstExistingBoot(record: VmRecord, fda: VmDisk | undefined, hda: VmDisk | undefined,
    cdrom: VmDisk | undefined): string {
    if (fda !== undefined && fda.basePath.length > 0) {
      return fda.basePath;
    }
    if (hda !== undefined && hda.basePath.length > 0) {
      return hda.basePath;
    }
    if (cdrom !== undefined && cdrom.basePath.length > 0) {
      return cdrom.basePath;
    }
    return record.bootImagePath;
  }

  remove(id: string): void {
    const runtime = this.sessions.get(id);
    if (runtime === undefined) {
      return;
    }
    runtime.close();
    this.sessions.delete(id);
  }

  dispose(): void {
    this.sessions.forEach((runtime: SessionRuntime) => {
      runtime.close();
    });
    this.sessions.clear();
  }

  /** 只保留 keepId 处于运行；其他会话立即标记 Stopped 并下发 stop 命令。 */
  stopOthers(keepId: string): void {
    this.sessions.forEach((runtime: SessionRuntime, id: string) => {
      if (id === keepId) {
        return;
      }
      const state = runtime.session.state;
      if (state === VmSessionState.RUNNING || state === VmSessionState.STARTING ||
        state === VmSessionState.PAUSED) {
        runtime.session.pendingCommand = 'stop';
        this.setState(id, VmSessionState.STOPPED);
      }
    });
  }

  setState(id: string, state: VmSessionState): boolean {
    const runtime = this.sessions.get(id);
    if (runtime === undefined) {
      return false;
    }
    const session = runtime.session;
    const now = Date.now();
    if (state === VmSessionState.RUNNING && session.state !== VmSessionState.RUNNING) {
      if (session.startedAt === 0) {
        session.startedAt = now;
      }
    } else if (state === VmSessionState.STOPPED && session.startedAt > 0) {
      session.accumulatedRuntimeMs += now - session.startedAt;
      session.startedAt = 0;
    }
    session.state = state;
    return true;
  }

  updateFps(id: string, fps: number): boolean {
    const runtime = this.sessions.get(id);
    if (runtime === undefined) {
      return false;
    }
    runtime.session.fps = Math.max(0, Math.min(240, fps));
    return true;
  }

  setCommand(id: string, command: string): boolean {
    const runtime = this.sessions.get(id);
    if (runtime === undefined) {
      return false;
    }
    runtime.session.pendingCommand = command;
    return true;
  }

  takeCommand(id: string): string {
    const runtime = this.sessions.get(id);
    if (runtime === undefined) {
      return '';
    }
    const command = runtime.session.pendingCommand;
    runtime.session.pendingCommand = '';
    return command;
  }

  metrics(id: string): VmMetrics | null {
    const runtime = this.sessions.get(id);
    if (runtime === undefined) {
      return null;
    }
    const session = runtime.session;
    const running = session.state === VmSessionState.RUNNING;
    let readBytes = 0;
    let writeBytes = 0;
    let readOps = 0;
    let writeOps = 0;
    if (runtime.dataDisk !== null) {
      readBytes += runtime.dataDisk.readBytes;
      writeBytes += runtime.dataDisk.writeBytes;
      readOps += runtime.dataDisk.readOps;
      writeOps += runtime.dataDisk.writeOps;
    }
    if (runtime.hdaDisk !== null) {
      readBytes += runtime.hdaDisk.readBytes;
      writeBytes += runtime.hdaDisk.writeBytes;
      readOps += runtime.hdaDisk.readOps;
      writeOps += runtime.hdaDisk.writeOps;
    }
    if (runtime.hdbDisk !== null) {
      readBytes += runtime.hdbDisk.readBytes;
      writeBytes += runtime.hdbDisk.writeBytes;
      readOps += runtime.hdbDisk.readOps;
      writeOps += runtime.hdbDisk.writeOps;
    }
    return new VmMetrics(session.id, session.name, session.state, session.uptimeSeconds(),
      session.configuredMemoryBytes, HostMetrics.workingSetBytes(),
      running ? HostMetrics.cpuPercent() : 0, running ? session.fps : 0,
      readBytes, writeBytes, readOps, writeOps);
  }

  /** 主机或配置变更后重建会话（关闭媒体句柄）。 */
  async reconfigure(record: VmRecord, activeId: string): Promise<SessionRuntime> {
    this.remove(record.id);
    const runtime = this.create(record);
    this.sessions.set(record.id, runtime);
    return runtime;
  }
}
