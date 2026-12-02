import { common } from '@kit.AbilityKit';
import { VmRecord, VmSessionState, VmSnapshot } from '../domain/Models';
import { LocalRuntimeServer } from '../hosting/LocalRuntimeServer';
import { SessionRuntime, VmSessionManager } from '../hosting/VmSessionManager';
import { SnapshotService } from '../snapshots/SnapshotService';
import { ExternalImageStore } from '../service/ExternalImageStore';
import { AppPaths } from '../storage/AppPaths';
import { FileUtil } from '../storage/FileUtil';
import { VmRepository } from '../storage/VmRepository';
import { Log } from '../util/Log';

/**
 * 进程级服务容器（对应桌面版 App 静态服务）。
 * UI 只通过这里访问仓库、会话与本地运行时。
 */
export class AppContext {
  static context: common.UIAbilityContext | null = null;
  static repository: VmRepository | null = null;
  static snapshots: SnapshotService | null = null;
  static sessions: VmSessionManager = new VmSessionManager();
  static server: LocalRuntimeServer | null = null;
  static activeId: string = '';
  static ready: boolean = false;
  static initError: string = '';

  private static initializing: Promise<void> | null = null;
  private static pendingRestore: Set<string> = new Set<string>();
  private static shuttingDown: boolean = false;

  static init(context: common.UIAbilityContext): Promise<void> {
    if (AppContext.ready) {
      return Promise.resolve();
    }
    if (AppContext.initializing !== null) {
      return AppContext.initializing;
    }
    AppContext.initializing = AppContext.doInit(context);
    return AppContext.initializing;
  }

  private static async doInit(context: common.UIAbilityContext): Promise<void> {
    try {
      AppContext.context = context;
      AppPaths.init(context.filesDir, context.databaseDir);
      const repository = new VmRepository();
      await repository.initialize(context);
      AppContext.repository = repository;
      AppContext.snapshots = new SnapshotService(repository);
      await ExternalImageStore.activateAll();

      const records = await repository.list();
      if (records.length > 0) {
        await AppContext.activate(records[0]);
      } else {
        await AppContext.ensureServer();
      }
      AppContext.ready = true;
      Log.info('应用数据层初始化完成（无示例镜像，等待用户导入）');
    } catch (error) {
      AppContext.initError = AppContext.messageOf(error);
      Log.exception('初始化失败', error as Object);
      AppContext.ready = true;
    }
  }

  static async ensureServer(): Promise<void> {
    if (AppContext.context === null) {
      return;
    }
    if (AppContext.server === null) {
      AppContext.server = new LocalRuntimeServer(AppContext.context, AppContext.sessions);
    }
    if (!AppContext.server.isRunning()) {
      await AppContext.server.start();
    }
  }

  static async activate(record: VmRecord): Promise<SessionRuntime> {
    // 后台自动保存留下 marker：下次激活时让 host 用 restore=1 恢复。
    // 直接写入 IMG / 安装模式下禁止恢复旧 state，否则会用安装前的状态盖住新磁盘。
    if (!record.directWrite && !record.autoSavePaused &&
      FileUtil.exists(record.statePath + '.resume')) {
      AppContext.pendingRestore.add(record.id);
    } else {
      FileUtil.deleteFile(record.statePath + '.resume');
    }
    AppContext.sessions.stopOthers(record.id);
    if (AppContext.activeId.length > 0 && AppContext.activeId !== record.id) {
      AppContext.sessions.setState(AppContext.activeId, VmSessionState.STOPPED);
    }
    const runtime = AppContext.sessions.getOrCreate(record);
    AppContext.activeId = record.id;
    await AppContext.ensureServer();
    return runtime;
  }

  static async reconfigure(record: VmRecord): Promise<void> {
    const wasActive = AppContext.activeId === record.id;
    if (wasActive) {
      AppContext.activeId = '';
    }
    AppContext.sessions.remove(record.id);
    await AppContext.ensureServer();
    if (wasActive) {
      await AppContext.activate(record);
    }
  }

  static async removeSession(id: string): Promise<void> {
    AppContext.sessions.remove(id);
    if (AppContext.activeId === id) {
      AppContext.activeId = '';
    }
  }

  static async deleteVm(id: string): Promise<boolean> {
    const repository = AppContext.requireRepository();
    AppContext.sessions.remove(id);
    if (AppContext.activeId === id) {
      AppContext.activeId = '';
    }
    const deleted = await repository.delete(id);
    if (deleted && AppContext.activeId.length === 0) {
      const records = await repository.list();
      if (records.length > 0) {
        await AppContext.activate(records[0]);
      }
    }
    return deleted;
  }

  static async restoreSnapshot(snapshot: VmSnapshot): Promise<boolean> {
    const repository = AppContext.requireRepository();
    const snapshots = AppContext.snapshots;
    if (snapshots === null) {
      throw new Error('快照服务尚未初始化。');
    }
    const record = await repository.get(snapshot.vmId);
    if (record === null) {
      throw new Error('快照对应的虚拟机不存在。');
    }
    if (AppContext.activeId === record.id) {
      AppContext.activeId = '';
    }
    AppContext.sessions.remove(record.id);
    const restoredState = await snapshots.restoreFiles(snapshot, record);
    if (restoredState) {
      AppContext.pendingRestore.add(record.id);
    }
    await AppContext.activate(record);
    return restoredState;
  }

  static consumeRestore(sessionId: string): boolean {
    if (AppContext.pendingRestore.has(sessionId)) {
      AppContext.pendingRestore.delete(sessionId);
      return true;
    }
    return false;
  }

  static runtimeUrl(sessionId: string): string {
    if (AppContext.server === null) {
      return '';
    }
    return AppContext.server.runtimeUrl(sessionId, AppContext.consumeRestore(sessionId));
  }

  static runtime(id: string): SessionRuntime | null {
    return AppContext.sessions.findRuntime(id);
  }

  static requireRepository(): VmRepository {
    if (AppContext.repository === null) {
      throw new Error('VM 仓库尚未初始化。');
    }
    return AppContext.repository;
  }

  static requireSnapshots(): SnapshotService {
    if (AppContext.snapshots === null) {
      throw new Error('快照服务尚未初始化。');
    }
    return AppContext.snapshots;
  }

  static async shutdown(): Promise<void> {
    if (AppContext.shuttingDown) {
      return;
    }
    AppContext.shuttingDown = true;
    try {
      if (AppContext.server !== null) {
        await AppContext.server.stop();
        AppContext.server = null;
      }
    } catch (error) {
      Log.exception('关闭运行时服务失败', error as Object);
    }
    AppContext.sessions.dispose();
    AppContext.pendingRestore.clear();
  }

  static messageOf(error: Object): string {
    if (error instanceof Error) {
      return (error as Error).message;
    }
    return JSON.stringify(error);
  }
}
