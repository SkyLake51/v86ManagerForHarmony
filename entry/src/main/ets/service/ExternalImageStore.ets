import { fileShare } from '@kit.CoreFileKit';
import { AppPaths } from '../storage/AppPaths';
import { FileUtil } from '../storage/FileUtil';

export class ExternalImageEntry {
  name: string;
  uri: string;
  sizeMb: number;

  constructor(name: string, uri: string, sizeMb: number) {
    this.name = name;
    this.uri = uri;
    this.sizeMb = sizeMb;
  }
}

/** 记录设置页创建的外部镜像 URI，避免每次都重新拉起系统文件选择器。 */
export class ExternalImageStore {
  private static path(): string {
    return AppPaths.join(AppPaths.dataRoot(), 'external-images.json');
  }

  static load(): Array<ExternalImageEntry> {
    const path = ExternalImageStore.path();
    if (!FileUtil.exists(path)) {
      return [];
    }
    try {
      const parsed = JSON.parse(FileUtil.readText(path)) as Array<ExternalImageEntry>;
      const result: Array<ExternalImageEntry> = [];
      for (let i = 0; i < parsed.length; i++) {
        const item = parsed[i];
        if (item !== null && item.uri !== undefined && item.uri.length > 0) {
          result.push(new ExternalImageEntry(item.name, item.uri, item.sizeMb));
        }
      }
      return result;
    } catch (error) {
      return [];
    }
  }

  static add(entry: ExternalImageEntry): void {
    const entries = ExternalImageStore.load();
    for (let i = entries.length - 1; i >= 0; i--) {
      if (entries[i].uri === entry.uri) {
        entries.splice(i, 1);
      }
    }
    entries.unshift(entry);
    FileUtil.writeText(ExternalImageStore.path(), JSON.stringify(entries));
  }

  /** App 启动后恢复已持久化 URI 的访问权限。 */
  static async activateAll(): Promise<void> {
    const entries = ExternalImageStore.load();
    for (let i = 0; i < entries.length; i++) {
      try {
        await fileShare.activatePermission([{
          uri: entries[i].uri,
          operationMode: fileShare.OperationMode.READ_MODE | fileShare.OperationMode.WRITE_MODE
        }]);
      } catch (error) {
        // 用户移动/删除文件或撤销授权时忽略，使用时会再次报错。
      }
    }
  }
}
