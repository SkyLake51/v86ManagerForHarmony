import { fileIo as fs } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import { Log } from '../util/Log';
import { Bytes } from '../util/Bytes';
import { AppPaths } from './AppPaths';

/** 沙箱文件工具：同步 API + 显式偏移读写，供磁盘 overlay 使用。 */
export class FileUtil {
  private static readonly chunkSize: number = 1024 * 1024;

  static exists(path: string): boolean {
    if (path.length === 0) {
      return false;
    }
    try {
      return fs.accessSync(path);
    } catch (error) {
      if (!FileUtil.isUri(path)) {
        return false;
      }
      try {
        const file = fs.openSync(path, fs.OpenMode.READ_ONLY);
        fs.closeSync(file);
        return true;
      } catch (openError) {
        return false;
      }
    }
  }

  static isUri(path: string): boolean {
    return path.startsWith('file://') || path.startsWith('content://') ||
      path.startsWith('datashare://') || path.startsWith('media://');
  }

  static isDirectory(path: string): boolean {
    try {
      return fs.statSync(path).isDirectory();
    } catch (error) {
      return false;
    }
  }

  static size(path: string): number {
    try {
      return fs.statSync(path).size;
    } catch (error) {
      if (!FileUtil.isUri(path)) {
        return 0;
      }
      try {
        const file = fs.openSync(path, fs.OpenMode.READ_ONLY);
        try {
          return fs.statSync(file.fd).size;
        } finally {
          fs.closeSync(file);
        }
      } catch (openError) {
        return 0;
      }
    }
  }

  static ensureDir(path: string): void {
    if (path.length === 0 || FileUtil.exists(path)) {
      return;
    }
    try {
      fs.mkdirSync(path, true);
    } catch (error) {
      if (!FileUtil.exists(path)) {
        Log.exception('mkdir ' + path, error as Object);
        throw error as Error;
      }
    }
  }

  static ensureParent(path: string): void {
    const parent = FileUtil.dirname(path);
    if (parent.length > 0) {
      FileUtil.ensureDir(parent);
    }
  }

  static readAll(path: string): ArrayBuffer {
    const size = FileUtil.size(path);
    const result = new Uint8Array(size);
    if (size === 0) {
      return result.buffer;
    }
    const raf = fs.createRandomAccessFileSync(path, fs.OpenMode.READ_ONLY);
    try {
      let position = 0;
      while (position < size) {
        const length = Math.min(FileUtil.chunkSize, size - position);
        const chunk = new ArrayBuffer(length);
        raf.setFilePointer(position);
        const read = raf.readSync(chunk, { length: length });
        if (read <= 0) {
          break;
        }
        result.set(new Uint8Array(chunk, 0, read), position);
        position += read;
      }
      if (position !== size) {
        throw new Error('短读：' + path + ' (' + position.toString() + '/' + size.toString() + ')');
      }
    } finally {
      raf.close();
    }
    return Bytes.toArrayBuffer(result);
  }

  /** 随机读一段；用于只读介质（软盘/ISO）的 Range 响应。 */
  static readRange(path: string, offset: number, length: number): ArrayBuffer {
    const size = FileUtil.size(path);
    if (offset < 0 || length < 0 || offset + length > size) {
      throw new Error('读取范围越界');
    }
    const raf = fs.createRandomAccessFileSync(path, fs.OpenMode.READ_ONLY);
    try {
      raf.setFilePointer(offset);
      const result = new Uint8Array(length);
      let read = 0;
      while (read < length) {
        const chunk = new ArrayBuffer(length - read);
        const n = raf.readSync(chunk, { length: chunk.byteLength });
        if (n <= 0) {
          throw new Error('文件提前结束');
        }
        result.set(new Uint8Array(chunk, 0, n), read);
        read += n;
      }
      return Bytes.toArrayBuffer(result);
    } finally {
      raf.close();
    }
  }

  static writeAll(path: string, data: ArrayBuffer): void {
    FileUtil.ensureParent(path);
    const raf = fs.createRandomAccessFileSync(path, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE |
      fs.OpenMode.TRUNC);
    try {
      const bytes = new Uint8Array(data);
      let position = 0;
      while (position < bytes.length) {
        const length = Math.min(FileUtil.chunkSize, bytes.length - position);
        const chunk = data.slice(position, position + length);
        raf.setFilePointer(position);
        raf.writeSync(chunk, { length: length });
        position += length;
      }
    } finally {
      raf.close();
    }
  }

  static append(path: string, data: ArrayBuffer): void {
    FileUtil.ensureParent(path);
    const raf = fs.createRandomAccessFileSync(path, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE);
    try {
      raf.setFilePointer(FileUtil.size(path));
      raf.writeSync(data, { length: data.byteLength });
    } finally {
      raf.close();
    }
  }

  static truncate(path: string, size: number): void {
    FileUtil.ensureParent(path);
    if (!FileUtil.exists(path)) {
      const raf = fs.createRandomAccessFileSync(path, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE);
      raf.close();
    }
    fs.truncateSync(path, size);
  }

  static copy(source: string, target: string): void {
    FileUtil.ensureParent(target);
    fs.copyFileSync(source, target);
  }

  static move(source: string, target: string): void {
    FileUtil.ensureParent(target);
    fs.renameSync(source, target);
  }

  static deleteFile(path: string): void {
    if (!FileUtil.exists(path)) {
      return;
    }
    try {
      fs.unlinkSync(path);
    } catch (error) {
      Log.exception('unlink ' + path, error as Object);
    }
  }

  static deleteDir(path: string): void {
    if (!FileUtil.exists(path)) {
      return;
    }
    let entries: Array<string> = [];
    try {
      entries = fs.listFileSync(path);
    } catch (error) {
      Log.exception('list ' + path, error as Object);
    }
    for (let i = 0; i < entries.length; i++) {
      const child = AppPaths.join(path, entries[i]);
      if (FileUtil.isDirectory(child)) {
        FileUtil.deleteDir(child);
      } else {
        FileUtil.deleteFile(child);
      }
    }
    try {
      fs.rmdirSync(path);
    } catch (error) {
      Log.exception('rmdir ' + path, error as Object);
    }
  }

  static list(path: string): Array<string> {
    try {
      return fs.listFileSync(path);
    } catch (error) {
      return [];
    }
  }

  static dirSize(path: string): number {
    if (!FileUtil.exists(path)) {
      return 0;
    }
    let total = 0;
    const entries = FileUtil.list(path);
    for (let i = 0; i < entries.length; i++) {
      const child = AppPaths.join(path, entries[i]);
      if (FileUtil.isDirectory(child)) {
        total += FileUtil.dirSize(child);
      } else {
        total += FileUtil.size(child);
      }
    }
    return total;
  }

  static readText(path: string): string {
    if (!FileUtil.exists(path)) {
      return '';
    }
    const decoder = util.TextDecoder.create('utf-8');
    return decoder.decodeToString(new Uint8Array(FileUtil.readAll(path)));
  }

  static writeText(path: string, text: string): void {
    const encoder = new util.TextEncoder();
    FileUtil.writeAll(path, Bytes.toArrayBuffer(encoder.encodeInto(text)));
  }

  static basename(path: string): string {
    const slash = Math.max(path.lastIndexOf('/'), path.lastIndexOf('\\'));
    return slash >= 0 ? path.substring(slash + 1) : path;
  }

  static dirname(path: string): string {
    const slash = Math.max(path.lastIndexOf('/'), path.lastIndexOf('\\'));
    return slash > 0 ? path.substring(0, slash) : '';
  }

  static extname(path: string): string {
    const name = FileUtil.basename(path);
    const dot = name.lastIndexOf('.');
    return dot >= 0 ? name.substring(dot).toLowerCase() : '';
  }

  static uniqueName(prefix: string, fileName: string): string {
    const safe = fileName.replace(/[\\/:*?"<>|]/g, '_');
    return prefix + '-' + safe;
  }
}
