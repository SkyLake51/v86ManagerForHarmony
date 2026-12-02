import { common } from '@kit.AbilityKit';
import { fileShare, picker } from '@kit.CoreFileKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { AppPaths } from '../storage/AppPaths';
import { FileUtil } from '../storage/FileUtil';
import { util } from '@kit.ArkTS';

export enum MediaKind {
  FLOPPY = 'floppy',
  ISO = 'iso',
  DISK = 'disk'
}

/**
 * 文件选择 + 沙箱导入。HarmonyOS 的文档 URI 只有临时读权限，
 * 因此选中的媒体会被复制到应用数据目录后再交给 v86。
 */
export class MediaService {
  static async pick(context: common.UIAbilityContext, kind: MediaKind): Promise<string> {
    const documentPicker = new picker.DocumentViewPicker(context);
    const options = new picker.DocumentSelectOptions();
    options.maxSelectNumber = 1;
    if (kind === MediaKind.ISO) {
      options.fileSuffixFilters = ['ISO 镜像|.iso'];
    } else if (kind === MediaKind.FLOPPY) {
      options.fileSuffixFilters = ['软盘镜像|.img,.ima,.raw'];
    } else {
      options.fileSuffixFilters = ['磁盘镜像|.img,.raw,.bin'];
    }
    let uris: Array<string> = [];
    try {
      uris = await documentPicker.select(options);
    } catch (error) {
      return '';
    }
    if (uris.length === 0) {
      return '';
    }
    return MediaService.importToSandbox(uris[0], kind);
  }

  /**
   * 选择外部 IMG 并直接返回文档 URI（便携模式），不复制到沙箱。
   * 调用方会把 URI 当作 HDA basePath，并开启直接写入。
   */
  static async pickExternal(context: common.UIAbilityContext, kind: MediaKind): Promise<string> {
    const documentPicker = new picker.DocumentViewPicker(context);
    const options = new picker.DocumentSelectOptions();
    options.maxSelectNumber = 1;
    options.fileSuffixFilters = kind === MediaKind.ISO
      ? ['ISO 镜像|.iso'] : ['磁盘镜像|.img,.raw,.bin'];
    let uris: Array<string> = [];
    try {
      uris = await documentPicker.select(options);
    } catch (error) {
      return '';
    }
    if (uris.length === 0) {
      return '';
    }
    const uri = uris[0];
    const file = fs.openSync(uri, fs.OpenMode.READ_ONLY);
    try {
      const size = fs.statSync(file.fd).size;
      const alignment = kind === MediaKind.ISO ? 2048 : 512;
      const maxSize = kind === MediaKind.ISO ? 2 * 1024 * 1024 * 1024 : 20 * 1024 * 1024 * 1024;
      if (size === 0 || size % alignment !== 0 || size > maxSize) {
        throw new Error(kind === MediaKind.ISO
          ? 'ISO 大小必须是 2048 字节的非零整数倍（≤ 2 GB）。'
          : '磁盘镜像必须是 512 字节的非零整数倍。');
      }
    } finally {
      fs.closeSync(file);
    }
    try {
      await fileShare.persistPermission([{
        uri: uri,
        operationMode: fileShare.OperationMode.READ_MODE | fileShare.OperationMode.WRITE_MODE
      }]);
    } catch (permissionError) {
      // 当前会话仍可尝试直接使用；下次启动可能需要重新选择。
    }
    return uri;
  }

  static async importToSandbox(uri: string, kind: MediaKind): Promise<string> {    const target = AppPaths.join(AppPaths.mediaRoot(),
      util.generateRandomUUID(false).substring(0, 8) + '-' + FileUtil.basename(uri));
    FileUtil.ensureParent(target);
    FileUtil.deleteFile(target);
    const source = fs.openSync(uri, fs.OpenMode.READ_ONLY);
    let destination: fs.File | null = null;
    try {
      const size = fs.statSync(source.fd).size;
      const alignment = kind === MediaKind.ISO ? 2048 : 512;
      const maxSize = kind === MediaKind.FLOPPY ? 4 * 1024 * 1024
        : kind === MediaKind.ISO ? 2 * 1024 * 1024 * 1024 : 20 * 1024 * 1024 * 1024;
      // 先校验大小，避免把 64MB/2GB 文件当作软盘复制一遍后才报错。
      if (size === 0 || size % alignment !== 0 || size > maxSize) {
        throw new Error(kind === MediaKind.ISO
          ? 'ISO 大小必须是 2048 字节的非零整数倍（≤ 2 GB）。'
          : kind === MediaKind.FLOPPY
            ? '软盘镜像必须是 512 字节对齐且不超过 4 MB。'
            : '磁盘镜像必须是 512 字节的非零整数倍。');
      }
      destination = fs.openSync(target, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE);
      const buffer = new ArrayBuffer(1024 * 1024);
      let remaining = size;
      while (remaining > 0) {
        const request = Math.min(buffer.byteLength, remaining);
        const read = await fs.read(source.fd, buffer, { length: request });
        if (read <= 0) {
          break;
        }
        await fs.write(destination.fd, buffer.slice(0, read), { length: read });
        remaining -= read;
      }
      if (remaining !== 0) {
        throw new Error('镜像导入不完整');
      }
      fs.fsyncSync(destination.fd);
      return target;
    } catch (error) {
      if (destination !== null) {
        try {
          fs.closeSync(destination);
        } catch (closeError) {
        }
        destination = null;
      }
      FileUtil.deleteFile(target);
      throw error as Error;
    } finally {
      if (destination !== null) {
        fs.closeSync(destination);
      }
      fs.closeSync(source);
    }
  }

  /** 生成一块空白磁盘到指定目录，返回路径。 */
  static createBlankDisk(directory: string, fileName: string, sizeMb: number): string {
    const path = AppPaths.join(directory, MediaService.normalizeDiskName(fileName));
    const sizeBytes = sizeMb * 1024 * 1024;
    const file = fs.openSync(path, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
    try {
      fs.truncateSync(file.fd, sizeBytes);
      fs.fsyncSync(file.fd);
    } finally {
      fs.closeSync(file);
    }
    return path;
  }

  static normalizeDiskName(text: string): string {
    let name = FileUtil.basename((text === undefined ? '' : text).trim());
    if (name.length === 0 || name === '.' || name === '..') {
      name = 'disk.img';
    }
    if (!name.toLowerCase().endsWith('.img')) {
      name += '.img';
    }
    return name;
  }

  /** 通过系统文件保存器把沙箱内的 IMG 导出到用户选择的文档位置。 */
  static async exportToDocuments(context: common.UIAbilityContext, sourcePath: string,
    suggestedName: string): Promise<string> {
    if (!FileUtil.exists(sourcePath)) {
      throw new Error('要导出的镜像不存在');
    }
    const sourceSize = FileUtil.size(sourcePath);
    if (sourceSize <= 0) {
      throw new Error('要导出的镜像为空（0 字节），请先确认基础 IMG 有数据');
    }
    const documentPicker = new picker.DocumentViewPicker(context);
    const options = new picker.DocumentSaveOptions();
    options.newFileNames = [suggestedName];
    options.fileSuffixChoices = ['磁盘镜像|.img'];
    let uris: Array<string> = [];
    try {
      uris = await documentPicker.save(options);
    } catch (error) {
      return '';
    }
    if (uris.length === 0) {
      return '';
    }
    const uri = uris[0];
    const source = fs.createRandomAccessFileSync(sourcePath, fs.OpenMode.READ_ONLY);
    let target: fs.RandomAccessFile | null = null;
    try {
      // 文档选择器会先创建空文件；用随机读写显式复制并校验，不能依赖 copyFile。
      target = fs.createRandomAccessFileSync(uri, fs.OpenMode.READ_WRITE);
      const buffer = new ArrayBuffer(4 * 1024 * 1024);
      let position = 0;
      while (position < sourceSize) {
        const length = Math.min(buffer.byteLength, sourceSize - position);
        source.setFilePointer(position);
        const read = source.readSync(buffer, { length: length });
        if (read <= 0) {
          throw new Error('读取源镜像失败');
        }
        target.setFilePointer(position);
        const chunk = buffer.slice(0, read);
        const written = target.writeSync(chunk, { length: read });
        if (written !== read) {
          throw new Error('写入目标镜像不完整');
        }
        position += read;
        if (position % (8 * 1024 * 1024) === 0) {
          await new Promise<void>((resolve) => {
            setTimeout(resolve, 0);
          });
        }
      }
      fs.fsyncSync(target.fd);
      if (position !== sourceSize) {
        throw new Error('导出大小与源镜像不一致');
      }
      return uri;
    } catch (error) {
      try {
        if (target !== null) {
          FileUtil.deleteFile(uri);
        }
      } catch (cleanupError) {
        // 清理失败不影响错误向上抛出。
      }
      throw error as Error;
    } finally {
      try {
        source.close();
      } catch (closeError) {
      }
      if (target !== null) {
        try {
          target.close();
        } catch (closeError) {
        }
      }
    }
  }
}
