import { fileIo as fs } from '@kit.CoreFileKit';
import { FileUtil } from './FileUtil';
import { Bytes } from '../util/Bytes';

/** 只读 ISO 9660 介质；2048 字节扇区，不做写时复制。 */
export class IsoMediaService {
  private static readonly sectorSize: number = 2048;
  private file: fs.RandomAccessFile;
  readonly path: string;
  readonly length: number;

  private constructor(path: string, file: fs.RandomAccessFile, length: number) {
    this.path = path;
    this.file = file;
    this.length = length;
  }

  static open(path: string): IsoMediaService {
    if (!FileUtil.exists(path)) {
      throw new Error('ISO 镜像不存在：' + path);
    }
    const length = FileUtil.size(path);
    if (length === 0 || length % IsoMediaService.sectorSize !== 0) {
      throw new Error('ISO 长度必须是 2048 字节的非零整数倍');
    }
    const file = fs.createRandomAccessFileSync(path, fs.OpenMode.READ_ONLY);
    return new IsoMediaService(path, file, length);
  }

  read(offset: number, count: number): ArrayBuffer {
    if (offset < 0 || count < 0 || offset + count > this.length) {
      throw new Error('ISO 读取范围越界');
    }
    const result = new Uint8Array(count);
    let position = 0;
    while (position < count) {
      const chunk = new ArrayBuffer(count - position);
      this.file.setFilePointer(offset + position);
      const read = this.file.readSync(chunk, { length: chunk.byteLength });
      if (read <= 0) {
        throw new Error('ISO 提前结束');
      }
      result.set(new Uint8Array(chunk, 0, read), position);
      position += read;
    }
    return Bytes.toArrayBuffer(result);
  }

  close(): void {
    try {
      this.file.close();
    } catch (error) {
      // 关闭失败不影响数据正确性。
    }
  }
}
