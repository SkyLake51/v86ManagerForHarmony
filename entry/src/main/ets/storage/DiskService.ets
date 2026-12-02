import { fileIo as fs } from '@kit.CoreFileKit';
import { AppPaths } from './AppPaths';
import { FileUtil } from './FileUtil';
import { Bytes } from '../util/Bytes';
import { Log } from '../util/Log';

/**
 * 扇区级写时复制磁盘：只读 base + 稀疏 overlay + 追加式 journal。
 * overlay 布局与桌面版一致，便于迁移：
 *   [0, 4096)       header
 *   [4096, ...)     dirty bitmap（1 bit / 512B 扇区）
 *   dataOffset...   overlay 数据，虚拟大小 = base 大小
 */
export class DiskService {
  private static readonly sectorSize: number = 512;
  private static readonly headerSize: number = 4096;
  private static readonly journalHeaderSize: number = 24;
  private static readonly overlayVersion: number = 1;
  private static readonly overlayMagic: Array<number> = [0x56, 0x38, 0x36, 0x4F, 0x56, 0x4C, 0x31, 0x00];
  private static readonly journalMagic: Array<number> = [0x56, 0x38, 0x36, 0x4A];

  private base: fs.RandomAccessFile;
  private overlay: fs.RandomAccessFile;
  private bitmap: Uint8Array;
  private baseLengthValue: number;
  private dataOffsetValue: number;
  private journalPathValue: string;
  private dirtySectorCount: number;
  private readByteCount: number = 0;
  private writeByteCount: number = 0;
  private readOpCount: number = 0;
  private writeOpCount: number = 0;
  private closed: boolean = false;
  private directValue: boolean = false;
  private directUnflushedBytes: number = 0;

  readonly basePath: string;
  readonly overlayPath: string;

  private constructor(basePath: string, overlayPath: string, base: fs.RandomAccessFile,
    overlay: fs.RandomAccessFile, bitmap: Uint8Array, baseLength: number, dataOffset: number,
    direct: boolean = false) {
    this.basePath = basePath;
    this.overlayPath = overlayPath;
    this.base = base;
    this.overlay = overlay;
    this.bitmap = bitmap;
    this.baseLengthValue = baseLength;
    this.dataOffsetValue = dataOffset;
    this.journalPathValue = overlayPath + '.journal';
    this.dirtySectorCount = DiskService.countSetBits(bitmap);
    this.directValue = direct;
  }

  /** 直接写入模式：不创建 overlay，读写都落在基础 IMG 本体。 */
  static openDirect(basePath: string): DiskService {
    if (!FileUtil.isUri(basePath) && !FileUtil.exists(basePath)) {
      throw new Error('基础磁盘不存在：' + basePath);
    }
    const length = FileUtil.size(basePath);
    if (length === 0 || length % DiskService.sectorSize !== 0) {
      throw new Error('基础磁盘长度必须是 512 字节的非零整数倍');
    }
    const base = fs.createRandomAccessFileSync(basePath, fs.OpenMode.READ_WRITE);
    return new DiskService(basePath, '', base, base, new Uint8Array(0), length, 0, true);
  }

  static open(basePath: string, overlayPath: string): DiskService {
    if (!FileUtil.exists(basePath)) {
      throw new Error('基础磁盘不存在：' + basePath);
    }
    const baseLength = FileUtil.size(basePath);
    if (baseLength === 0 || baseLength % DiskService.sectorSize !== 0) {
      throw new Error('基础磁盘长度必须是 512 字节的非零整数倍');
    }
    const base = fs.createRandomAccessFileSync(basePath, fs.OpenMode.READ_ONLY);
    const baseSectors = baseLength / DiskService.sectorSize;
    const bitmapLength = Math.ceil(baseSectors / 8);
    const dataOffset = DiskService.alignUp(DiskService.headerSize + bitmapLength, DiskService.sectorSize);
    const overlayLength = dataOffset + baseLength;

    FileUtil.ensureParent(overlayPath);
    const overlay = fs.createRandomAccessFileSync(overlayPath,
      fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE);
    try {
      let bitmap: Uint8Array;
      if (FileUtil.size(overlayPath) < dataOffset) {
        bitmap = new Uint8Array(bitmapLength);
        DiskService.initializeOverlay(overlay, bitmap, baseSectors, dataOffset, overlayLength);
      } else {
        bitmap = new Uint8Array(bitmapLength);
        DiskService.loadOverlay(overlay, bitmap, baseLength, dataOffset);
      }
      const disk = new DiskService(basePath, overlayPath, base, overlay, bitmap, baseLength, dataOffset);
      disk.replayJournal();
      return disk;
    } catch (error) {
      try {
        overlay.close();
        base.close();
      } catch (closeError) {
        Log.warn('关闭磁盘失败');
      }
      throw error as Error;
    }
  }

  get length(): number {
    return this.baseLengthValue;
  }

  /**
   * 把 overlay 中所有 dirty 扇区合并回基础 IMG，成功后删除 overlay/journal。
   * 必须先关闭该磁盘的会话句柄；调用方负责保证 VM 已停止。
   * 返回提交的字节数（0 表示没有 dirty 扇区）。
   */
  static async commitOverlayToBase(basePath: string, overlayPath: string): Promise<number> {
    if (!FileUtil.exists(basePath) || !FileUtil.exists(overlayPath)) {
      throw new Error('基础镜像或 overlay 不存在');
    }
    const baseLength = FileUtil.size(basePath);
    if (baseLength === 0 || baseLength % DiskService.sectorSize !== 0) {
      throw new Error('基础镜像长度非法');
    }
    const overlaySize = FileUtil.size(overlayPath);
    if (overlaySize < DiskService.headerSize) {
      throw new Error('overlay 长度非法');
    }
    Log.info('开始提交 overlay：base=' + basePath + '（' + baseLength.toString() + 'B），overlay=' +
      overlayPath + '（' + overlaySize.toString() + 'B）');

    const header = new ArrayBuffer(DiskService.headerSize);
    const overlay = fs.createRandomAccessFileSync(overlayPath, fs.OpenMode.READ_ONLY);
    const tempPath = basePath + '.commit-' + Date.now().toString() + '.tmp';
    const backupPath = basePath + '.commit-bak';
    let baseSectors = 0;
    let dataOffset = 0;
    let bitmap: Uint8Array;
    try {
      DiskService.readFullyAt(overlay, 0, header, DiskService.headerSize);
      const bytes = new Uint8Array(header);
      for (let i = 0; i < DiskService.overlayMagic.length; i++) {
        if (bytes[i] !== DiskService.overlayMagic[i]) {
          throw new Error('overlay header magic 不匹配');
        }
      }
      const view = new DataView(header);
      const version = view.getInt32(8, true);
      const sectorSize = view.getInt32(12, true);
      baseSectors = DiskService.readInt64LE(view, 16);
      dataOffset = DiskService.readInt64LE(view, 32);
      const overlayLength = DiskService.readInt64LE(view, 40);
      if (version !== DiskService.overlayVersion || sectorSize !== DiskService.sectorSize ||
        baseSectors * DiskService.sectorSize !== baseLength ||
        dataOffset < DiskService.headerSize || overlayLength !== dataOffset + baseLength) {
        throw new Error('overlay header 与基础镜像不匹配');
      }
      if (overlaySize < overlayLength) {
        throw new Error('overlay 文件被截断，无法提交');
      }
      const bitmapLength = Math.ceil(baseSectors / 8);
      bitmap = new Uint8Array(bitmapLength);
      DiskService.readFullyAt(overlay, DiskService.headerSize,
        Bytes.toArrayBuffer(bitmap), bitmapLength);

      FileUtil.deleteFile(tempPath);
      FileUtil.deleteFile(backupPath);
      // 大盘 copy 放到异步文件 API，避免阻塞 UI 线程触发 APP_FREEZE。
      await fs.copyFile(basePath, tempPath);
      const target = fs.createRandomAccessFileSync(tempPath, fs.OpenMode.READ_WRITE);
      let dirtySectors = 0;
      try {
        const sectorBuffer = new ArrayBuffer(DiskService.sectorSize);
        for (let byteIndex = 0; byteIndex < bitmap.length; byteIndex++) {
          const value = bitmap[byteIndex];
          if (value === 0) {
            continue;
          }
          for (let bit = 0; bit < 8; bit++) {
            if ((value & (1 << bit)) === 0) {
              continue;
            }
            const sector = byteIndex * 8 + bit;
            if (sector >= baseSectors) {
              break;
            }
            DiskService.readFullyAt(overlay,
              dataOffset + sector * DiskService.sectorSize, sectorBuffer, DiskService.sectorSize);
            DiskService.writeFullyAt(target,
              sector * DiskService.sectorSize, sectorBuffer, DiskService.sectorSize);
            dirtySectors += 1;
            // 大量 dirty 扇区时定期让出 UI 线程。
            if (dirtySectors % 256 === 0) {
              await new Promise<void>((resolve) => {
                setTimeout(resolve, 0);
              });
            }
          }
        }
        fs.fsyncSync(target.fd);
      } finally {
        target.close();
      }

      if (dirtySectors === 0) {
        FileUtil.deleteFile(tempPath);
        FileUtil.deleteFile(overlayPath);
        FileUtil.deleteFile(overlayPath + '.journal');
        return 0;
      }

      // 优先直接 rename 覆盖；文件系统不支持覆盖时，退回到 copy 覆盖。
      let replaced = false;
      try {
        fs.renameSync(tempPath, basePath);
        replaced = true;
      } catch (renameError) {
        try {
          await fs.copyFile(tempPath, basePath);
          FileUtil.deleteFile(tempPath);
          replaced = true;
        } catch (copyError) {
          fs.renameSync(basePath, backupPath);
          try {
            fs.renameSync(tempPath, basePath);
            replaced = true;
          } catch (replaceError) {
            fs.renameSync(backupPath, basePath);
            throw replaceError as Error;
          }
        }
      }
      if (replaced) {
        FileUtil.deleteFile(backupPath);
      }
      Log.info('overlay 提交成功：dirty=' + dirtySectors.toString() + '，base=' + basePath);

      // base 已经包含提交内容；清掉旧 overlay，避免下次启动重复应用。
      FileUtil.deleteFile(overlayPath + '.journal');
      FileUtil.deleteFile(overlayPath);
      if (FileUtil.exists(overlayPath)) {
        FileUtil.truncate(overlayPath, 0);
      }
      return dirtySectors * DiskService.sectorSize;
    } finally {
      try {
        overlay.close();
      } catch (closeError) {
        Log.warn('提交后关闭 overlay 失败');
      }
      FileUtil.deleteFile(tempPath);
      if (FileUtil.exists(backupPath) && !FileUtil.exists(basePath)) {
        try {
          fs.renameSync(backupPath, basePath);
        } catch (rollbackError) {
          Log.exception('提交失败后恢复基础镜像失败', rollbackError as Object);
        }
      }
    }
  }

  /**
   * 把 base + overlay 的当前内容导出成独立 IMG（不修改 base、不清空 overlay）。
   * 用于“导出含未提交改动的镜像”。
   */
  static async exportMergedTo(basePath: string, overlayPath: string, targetPath: string): Promise<number> {
    if (!FileUtil.exists(basePath)) {
      throw new Error('基础镜像不存在');
    }
    FileUtil.ensureParent(targetPath);
    FileUtil.deleteFile(targetPath);
    await fs.copyFile(basePath, targetPath);
    if (overlayPath.length === 0 || !FileUtil.exists(overlayPath) ||
      FileUtil.size(overlayPath) < DiskService.headerSize) {
      return 0;
    }
    const baseLength = FileUtil.size(basePath);
    const baseSectors = baseLength / DiskService.sectorSize;
    const header = new ArrayBuffer(DiskService.headerSize);
    const overlay = fs.createRandomAccessFileSync(overlayPath, fs.OpenMode.READ_ONLY);
    try {
      DiskService.readFullyAt(overlay, 0, header, DiskService.headerSize);
      const bytes = new Uint8Array(header);
      for (let i = 0; i < DiskService.overlayMagic.length; i++) {
        if (bytes[i] !== DiskService.overlayMagic[i]) {
          throw new Error('overlay header magic 不匹配');
        }
      }
      const view = new DataView(header);
      const dataOffset = DiskService.readInt64LE(view, 32);
      const overlayLength = DiskService.readInt64LE(view, 40);
      if (view.getInt32(8, true) !== DiskService.overlayVersion ||
        view.getInt32(12, true) !== DiskService.sectorSize ||
        DiskService.readInt64LE(view, 16) * DiskService.sectorSize !== baseLength ||
        overlayLength !== dataOffset + baseLength) {
        throw new Error('overlay header 与基础镜像不匹配');
      }
      const bitmapLength = Math.ceil(baseSectors / 8);
      const bitmap = new Uint8Array(bitmapLength);
      DiskService.readFullyAt(overlay, DiskService.headerSize,
        Bytes.toArrayBuffer(bitmap), bitmapLength);
      const target = fs.createRandomAccessFileSync(targetPath, fs.OpenMode.READ_WRITE);
      let dirtySectors = 0;
      try {
        const buffer = new ArrayBuffer(DiskService.sectorSize);
        for (let byteIndex = 0; byteIndex < bitmap.length; byteIndex++) {
          const value = bitmap[byteIndex];
          if (value === 0) {
            continue;
          }
          for (let bit = 0; bit < 8; bit++) {
            if ((value & (1 << bit)) === 0) {
              continue;
            }
            const sector = byteIndex * 8 + bit;
            if (sector >= baseSectors) {
              break;
            }
            DiskService.readFullyAt(overlay, dataOffset + sector * DiskService.sectorSize,
              buffer, DiskService.sectorSize);
            DiskService.writeFullyAt(target, sector * DiskService.sectorSize,
              buffer, DiskService.sectorSize);
            dirtySectors += 1;
            if (dirtySectors % 256 === 0) {
              await new Promise<void>((resolve) => {
                setTimeout(resolve, 0);
              });
            }
          }
        }
        fs.fsyncSync(target.fd);
      } finally {
        target.close();
      }
      return dirtySectors * DiskService.sectorSize;
    } finally {
      try {
        overlay.close();
      } catch (closeError) {
        Log.warn('导出后关闭 overlay 失败');
      }
    }
  }

  private static readFullyAt(file: fs.RandomAccessFile, offset: number,
    buffer: ArrayBuffer, length: number): void {
    file.setFilePointer(offset);
    const target = new Uint8Array(buffer);
    let read = 0;
    while (read < length) {
      const chunk = new ArrayBuffer(length - read);
      const n = file.readSync(chunk, { length: chunk.byteLength });
      if (n <= 0) {
        throw new Error('读取文件不完整');
      }
      target.set(new Uint8Array(chunk, 0, n), read);
      read += n;
    }
  }

  private static writeFullyAt(file: fs.RandomAccessFile, offset: number,
    buffer: ArrayBuffer, length: number): void {
    file.setFilePointer(offset);
    const source = new Uint8Array(buffer);
    let written = 0;
    while (written < length) {
      const slice = Bytes.toArrayBuffer(source.subarray(written, length));
      const n = file.writeSync(slice, { length: slice.byteLength });
      if (n <= 0) {
        throw new Error('写入文件不完整');
      }
      written += n;
    }
  }

  get readBytes(): number {
    return this.readByteCount;
  }

  get writeBytes(): number {
    return this.writeByteCount;
  }

  get readOps(): number {
    return this.readOpCount;
  }

  get writeOps(): number {
    return this.writeOpCount;
  }

  get dirtyBytes(): number {
    return this.directValue ? 0 : this.dirtySectorCount * DiskService.sectorSize;
  }

  read(offset: number, count: number): ArrayBuffer {
    const bytes = this.readRaw(offset, count);
    this.readByteCount += count;
    this.readOpCount += 1;
    return bytes;
  }

  /** 内部读：不改变 I/O 计数，供写路径做读-改-写。 */
  private readRaw(offset: number, count: number): ArrayBuffer {
    if (offset < 0 || count < 0 || offset + count > this.baseLengthValue) {
      throw new Error('读取范围越界');
    }
    if (this.directValue) {
      const direct = new Uint8Array(count);
      this.base.setFilePointer(offset);
      this.readExactly(this.base, Bytes.toArrayBuffer(direct), count);
      return Bytes.toArrayBuffer(direct);
    }
    const result = new Uint8Array(count);
    let remaining = count;
    let position = offset;
    let target = 0;
    while (remaining > 0) {
      const sector = Math.floor(position / DiskService.sectorSize);
      const sectorOffset = position % DiskService.sectorSize;
      const chunk = Math.min(DiskService.sectorSize - sectorOffset, remaining);
      const temp = new ArrayBuffer(chunk);
      if (this.isDirty(sector)) {
        this.overlay.setFilePointer(this.dataOffsetValue + sector * DiskService.sectorSize + sectorOffset);
        this.readExactly(this.overlay, temp, chunk);
      } else {
        this.base.setFilePointer(position);
        this.readExactly(this.base, temp, chunk);
      }
      result.set(new Uint8Array(temp), target);
      position += chunk;
      target += chunk;
      remaining -= chunk;
    }
    return Bytes.toArrayBuffer(result);
  }

  /**
   * 写任意字节范围：自动扩展到 512 B 扇区边界并保留未覆盖字节。
   * v86 的 IDE 写通常是 512 对齐的，但 FDC DMA / 块设备的实际写可能不是，
   * 这里做读-改-写，避免因未对齐而丢写。
   */
  write(offset: number, data: ArrayBuffer): void {
    if (offset < 0 || data.byteLength === 0) {
      throw new Error('写入必须为非空且位于磁盘范围内');
    }
    if (this.closed) {
      throw new Error('磁盘已关闭');
    }
    if (this.directValue) {
      if (offset + data.byteLength > this.baseLengthValue) {
        throw new Error('写入超出磁盘范围');
      }
      DiskService.writeFullyAt(this.base, offset, data, data.byteLength);
      this.writeByteCount += data.byteLength;
      this.writeOpCount += 1;
      this.directUnflushedBytes += data.byteLength;
      // 直写模式也定期落盘，降低 App 被强杀时最后一段数据丢失的概率。
      if (this.directUnflushedBytes >= 8 * 1024 * 1024) {
        try {
          fs.fsyncSync(this.base.fd);
          this.directUnflushedBytes = 0;
        } catch (error) {
          Log.warn('直接写 IMG 周期 fsync 失败');
        }
      }
      return;
    }
    const alignedStart = Math.floor(offset / DiskService.sectorSize) * DiskService.sectorSize;
    const alignedEnd = Math.ceil((offset + data.byteLength) / DiskService.sectorSize) *
      DiskService.sectorSize;
    if (alignedEnd > this.baseLengthValue) {
      throw new Error('写入超出磁盘范围');
    }
    const alignedLength = alignedEnd - alignedStart;
    const sector = Math.floor(alignedStart / DiskService.sectorSize);
    const sectorCount = Math.floor(alignedLength / DiskService.sectorSize);

    // 只有部分扇区被覆盖时，先读出原内容做读-改-写。
    let payload: ArrayBuffer = data;
    if (alignedLength !== data.byteLength) {
      const merged = new Uint8Array(this.readRaw(alignedStart, alignedLength));
      merged.set(new Uint8Array(data), offset - alignedStart);
      payload = Bytes.toArrayBuffer(merged);
    }

    // 先写 journal，再写 overlay：两步之间崩溃可由 journal 重放修复。
    this.appendJournal(alignedStart, payload);
    for (let i = 0; i < sectorCount; i++) {
      this.setDirty(sector + i);
    }
    this.overlay.setFilePointer(this.dataOffsetValue + alignedStart);
    const written = this.overlay.writeSync(payload, { length: payload.byteLength });
    if (written !== payload.byteLength) {
      throw new Error('overlay 写入不完整');
    }
    // 只回写受影响的 bitmap 字节，避免每次写都重写整块位图（大磁盘写放大）。
    const bitmapStart = sector >> 3;
    const bitmapEnd = (sector + sectorCount - 1) >> 3;
    const bitmapSlice = new ArrayBuffer(bitmapEnd - bitmapStart + 1);
    new Uint8Array(bitmapSlice).set(this.bitmap.subarray(bitmapStart, bitmapEnd + 1));
    this.overlay.setFilePointer(DiskService.headerSize + bitmapStart);
    this.overlay.writeSync(bitmapSlice, { length: bitmapSlice.byteLength });
    fs.fsyncSync(this.overlay.fd);
    this.truncateJournal();
    this.writeByteCount += data.byteLength;
    this.writeOpCount += 1;
  }

  close(): void {
    if (this.closed) {
      return;
    }
    this.closed = true;
    if (this.directValue) {
      try {
        fs.fsyncSync(this.base.fd);
      } catch (error) {
        Log.warn('直接写 IMG fsync 失败');
      }
      try {
        this.base.close();
      } catch (error) {
        Log.warn('直接写 IMG 关闭失败');
      }
      return;
    }
    try {
      fs.fsyncSync(this.overlay.fd);
    } catch (error) {
      Log.warn('overlay fsync 失败');
    }
    try {
      this.overlay.close();
    } catch (error) {
      Log.warn('overlay 关闭失败');
    }
    try {
      this.base.close();
    } catch (error) {
      Log.warn('base 关闭失败');
    }
  }

  private isDirty(sector: number): boolean {
    const index = sector >> 3;
    return index >= 0 && index < this.bitmap.length &&
      (this.bitmap[index] & (1 << (sector & 7))) !== 0;
  }

  private setDirty(sector: number): void {
    if (this.isDirty(sector)) {
      return;
    }
    this.bitmap[sector >> 3] |= (1 << (sector & 7));
    this.dirtySectorCount += 1;
  }

  private readExactly(file: fs.RandomAccessFile, buffer: ArrayBuffer, length: number): void {
    let read = 0;
    while (read < length) {
      const chunk = new ArrayBuffer(length - read);
      const n = file.readSync(chunk, { length: length - read });
      if (n <= 0) {
        throw new Error('磁盘提前结束');
      }
      new Uint8Array(buffer).set(new Uint8Array(chunk, 0, n), read);
      read += n;
    }
  }

  private appendJournal(offset: number, data: ArrayBuffer): void {
    const record = new ArrayBuffer(DiskService.journalHeaderSize + data.byteLength);
    const bytes = new Uint8Array(record);
    bytes.set(DiskService.journalMagic, 0);
    const view = new DataView(record);
    DiskService.writeInt64LE(view, 4, offset);
    view.setInt32(12, data.byteLength, true);
    view.setUint32(16, DiskService.checksum(new Uint8Array(data)), true);
    bytes.set(new Uint8Array(data), DiskService.journalHeaderSize);
    FileUtil.append(this.journalPathValue, record);
    try {
      const stat = fs.statSync(this.journalPathValue);
      if (stat.size >= 0) {
        const handle = fs.openSync(this.journalPathValue, fs.OpenMode.READ_WRITE);
        try {
          fs.fsyncSync(handle.fd);
        } finally {
          fs.closeSync(handle);
        }
      }
    } catch (error) {
      Log.warn('journal fsync 失败');
    }
  }

  private truncateJournal(): void {
    if (FileUtil.exists(this.journalPathValue)) {
      FileUtil.truncate(this.journalPathValue, 0);
    }
  }

  private replayJournal(): void {
    if (!FileUtil.exists(this.journalPathValue)) {
      return;
    }
    const bytes = new Uint8Array(FileUtil.readAll(this.journalPathValue));
    const view = new DataView(Bytes.toArrayBuffer(bytes));
    let position = 0;
    let replayed = 0;
    while (position + DiskService.journalHeaderSize <= bytes.length) {
      let magicOk = true;
      for (let i = 0; i < DiskService.journalMagic.length; i++) {
        if (bytes[position + i] !== DiskService.journalMagic[i]) {
          magicOk = false;
          break;
        }
      }
      if (!magicOk) {
        break;
      }
      const offset = DiskService.readInt64LE(view, position + 4);
      const length = view.getInt32(position + 12, true);
      const checksum = view.getUint32(position + 16, true);
      if (length <= 0 || length % DiskService.sectorSize !== 0 || offset < 0 ||
        offset + length > this.baseLengthValue ||
        position + DiskService.journalHeaderSize + length > bytes.length) {
        break;
      }
      const data = Bytes.toArrayBuffer(bytes.slice(position + DiskService.journalHeaderSize,
        position + DiskService.journalHeaderSize + length));
      if (DiskService.checksum(new Uint8Array(data)) !== checksum) {
        break;
      }
      const sector = Math.floor(offset / DiskService.sectorSize);
      const sectorCount = Math.floor(length / DiskService.sectorSize);
      for (let i = 0; i < sectorCount; i++) {
        this.setDirty(sector + i);
      }
      this.overlay.setFilePointer(this.dataOffsetValue + offset);
      this.overlay.writeSync(data, { length: length });
      replayed += 1;
      position += DiskService.journalHeaderSize + length;
    }
    if (replayed > 0) {
      this.overlay.setFilePointer(DiskService.headerSize);
      this.overlay.writeSync(Bytes.toArrayBuffer(this.bitmap), { length: this.bitmap.length });
      fs.fsyncSync(this.overlay.fd);
      Log.info('已从 journal 恢复 ' + replayed.toString() + ' 条写入');
    }
    this.truncateJournal();
  }

  private static initializeOverlay(overlay: fs.RandomAccessFile, bitmap: Uint8Array,
    baseSectors: number, dataOffset: number, overlayLength: number): void {
    fs.truncateSync(overlay.fd, overlayLength);
    const header = new ArrayBuffer(DiskService.headerSize);
    const bytes = new Uint8Array(header);
    bytes.set(DiskService.overlayMagic, 0);
    const view = new DataView(header);
    view.setInt32(8, DiskService.overlayVersion, true);
    view.setInt32(12, DiskService.sectorSize, true);
    DiskService.writeInt64LE(view, 16, baseSectors);
    DiskService.writeInt64LE(view, 24, DiskService.headerSize);
    DiskService.writeInt64LE(view, 32, dataOffset);
    DiskService.writeInt64LE(view, 40, overlayLength);
    overlay.setFilePointer(0);
    overlay.writeSync(header, { length: header.byteLength });
    overlay.setFilePointer(DiskService.headerSize);
    overlay.writeSync(Bytes.toArrayBuffer(bitmap), { length: bitmap.length });
    fs.fsyncSync(overlay.fd);
  }

  private static loadOverlay(overlay: fs.RandomAccessFile, bitmap: Uint8Array,
    expectedBaseLength: number, expectedDataOffset: number): void {
    const header = new ArrayBuffer(DiskService.headerSize);
    overlay.setFilePointer(0);
    let read = 0;
    while (read < DiskService.headerSize) {
      const chunk = new ArrayBuffer(DiskService.headerSize - read);
      const n = overlay.readSync(chunk, { length: chunk.byteLength });
      if (n <= 0) {
        throw new Error('overlay header 读取失败');
      }
      new Uint8Array(header).set(new Uint8Array(chunk, 0, n), read);
      read += n;
    }
    const bytes = new Uint8Array(header);
    for (let i = 0; i < DiskService.overlayMagic.length; i++) {
      if (bytes[i] !== DiskService.overlayMagic[i]) {
        throw new Error('overlay header 与基础磁盘不匹配');
      }
    }
    const view = new DataView(header);
    if (view.getInt32(8, true) !== DiskService.overlayVersion ||
      view.getInt32(12, true) !== DiskService.sectorSize ||
      DiskService.readInt64LE(view, 16) * DiskService.sectorSize !== expectedBaseLength ||
      DiskService.readInt64LE(view, 32) !== expectedDataOffset) {
      throw new Error('overlay header 与基础磁盘不匹配');
    }
    overlay.setFilePointer(DiskService.headerSize);
    let bitmapRead = 0;
    while (bitmapRead < bitmap.length) {
      const chunk = new ArrayBuffer(bitmap.length - bitmapRead);
      const n = overlay.readSync(chunk, { length: chunk.byteLength });
      if (n <= 0) {
        throw new Error('overlay bitmap 读取失败');
      }
      bitmap.set(new Uint8Array(chunk, 0, n), bitmapRead);
      bitmapRead += n;
    }
  }

  private static alignUp(value: number, alignment: number): number {
    return Math.floor((value + alignment - 1) / alignment) * alignment;
  }

  private static countSetBits(bitmap: Uint8Array): number {
    let count = 0;
    for (let i = 0; i < bitmap.length; i++) {
      let value = bitmap[i];
      while (value !== 0) {
        count += value & 1;
        value >>= 1;
      }
    }
    return count;
  }

  private static checksum(data: Uint8Array): number {
    let sum = 2166136261;
    for (let i = 0; i < data.length; i++) {
      sum = Math.imul(sum ^ data[i], 16777619) >>> 0;
    }
    return sum;
  }

  private static writeInt64LE(view: DataView, offset: number, value: number): void {
    const low = value >>> 0;
    const high = Math.floor(value / 0x100000000) >>> 0;
    view.setUint32(offset, low, true);
    view.setUint32(offset + 4, high, true);
  }

  private static readInt64LE(view: DataView, offset: number): number {
    const low = view.getUint32(offset, true);
    const high = view.getUint32(offset + 4, true);
    return low + high * 0x100000000;
  }
}

/** 创建空白 raw 磁盘；通过 truncate 扩展为稀疏文件，不写满整个容量。 */
/**
 * 便携模式磁盘：直接通过文档 URI 的 File 句柄读写外部 IMG。
 * 与 DiskService 的接口保持一致，但不使用 overlay。
 */
export class PortableDiskService {
  private file: fs.File;
  private lengthValue: number;
  private readByteCount: number = 0;
  private writeByteCount: number = 0;
  private readOpCount: number = 0;
  private writeOpCount: number = 0;
  private unflushedBytes: number = 0;
  private closed: boolean = false;

  readonly uri: string;

  private constructor(uri: string, file: fs.File, length: number) {
    this.uri = uri;
    this.file = file;
    this.lengthValue = length;
  }

  static open(uri: string): PortableDiskService {
    let file: fs.File | null = null;
    try {
      file = fs.openSync(uri, fs.OpenMode.READ_WRITE);
      const length = fs.statSync(file.fd).size;
      if (length === 0 || length % 512 !== 0) {
        throw new Error('外部磁盘镜像长度必须是 512 字节的非零整数倍');
      }
      return new PortableDiskService(uri, file, length);
    } catch (error) {
      if (file !== null) {
        try {
          fs.closeSync(file);
        } catch (closeError) {
        }
      }
      throw error as Error;
    }
  }

  get length(): number {
    return this.lengthValue;
  }

  get readBytes(): number {
    return this.readByteCount;
  }

  get writeBytes(): number {
    return this.writeByteCount;
  }

  get readOps(): number {
    return this.readOpCount;
  }

  get writeOps(): number {
    return this.writeOpCount;
  }

  get dirtyBytes(): number {
    return 0;
  }

  read(offset: number, count: number): ArrayBuffer {
    if (this.closed) {
      throw new Error('磁盘已关闭');
    }
    if (offset < 0 || count < 0 || offset + count > this.lengthValue) {
      throw new Error('读取范围越界');
    }
    const result = new Uint8Array(count);
    fs.lseek(this.file.fd, offset, fs.WhenceType.SEEK_SET);
    let position = 0;
    while (position < count) {
      const chunk = new ArrayBuffer(count - position);
      const read = fs.readSync(this.file.fd, chunk, { length: chunk.byteLength });
      if (read <= 0) {
        throw new Error('外部镜像读取不完整');
      }
      result.set(new Uint8Array(chunk, 0, read), position);
      position += read;
    }
    this.readByteCount += count;
    this.readOpCount += 1;
    return Bytes.toArrayBuffer(result);
  }

  write(offset: number, data: ArrayBuffer): void {
    if (this.closed) {
      throw new Error('磁盘已关闭');
    }
    if (offset < 0 || data.byteLength === 0 || offset + data.byteLength > this.lengthValue) {
      throw new Error('写入超出外部磁盘范围');
    }
    fs.lseek(this.file.fd, offset, fs.WhenceType.SEEK_SET);
    const source = new Uint8Array(data);
    let written = 0;
    while (written < source.length) {
      const chunk = Bytes.toArrayBuffer(source.subarray(written));
      const n = fs.writeSync(this.file.fd, chunk, { length: chunk.byteLength });
      if (n <= 0) {
        throw new Error('外部镜像写入不完整');
      }
      written += n;
    }
    this.writeByteCount += data.byteLength;
    this.writeOpCount += 1;
    this.unflushedBytes += data.byteLength;
    if (this.unflushedBytes >= 8 * 1024 * 1024) {
      try {
        fs.fsyncSync(this.file.fd);
        this.unflushedBytes = 0;
      } catch (error) {
        Log.warn('外部 IMG 周期 fsync 失败');
      }
    }
  }

  close(): void {
    if (this.closed) {
      return;
    }
    this.closed = true;
    try {
      fs.fsyncSync(this.file.fd);
    } catch (error) {
      Log.warn('外部 IMG fsync 失败');
    }
    try {
      fs.closeSync(this.file);
    } catch (error) {
      Log.warn('外部 IMG 关闭失败');
    }
  }
}

export class DiskImageService {  static create(path: string, sizeBytes: number, overwrite: boolean = false): void {
    if (sizeBytes <= 0 || sizeBytes % 512 !== 0) {
      throw new Error('磁盘大小必须是 512 字节的正整数倍');
    }
    FileUtil.ensureParent(path);
    if (FileUtil.exists(path)) {
      if (!overwrite) {
        throw new Error('目标磁盘已存在：' + path);
      }
      FileUtil.deleteFile(path);
    }
    const file = fs.createRandomAccessFileSync(path, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE);
    try {
      fs.truncateSync(file.fd, sizeBytes);
      fs.fsyncSync(file.fd);
    } finally {
      file.close();
    }
  }
}
