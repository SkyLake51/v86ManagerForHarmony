import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { VmRecord } from '../domain/Models';
import { FileUtil } from '../storage/FileUtil';

/** 快照中记录的只读介质身份：路径 / 大小 / 类型 / SHA-256。 */
export class SnapshotMedia {
  role: string;
  basePath: string;
  sizeBytes: number;
  mediaType: string;
  sha256: string;

  constructor(role: string, basePath: string, sizeBytes: number, mediaType: string, sha256: string) {
    this.role = role;
    this.basePath = basePath;
    this.sizeBytes = sizeBytes;
    this.mediaType = mediaType;
    this.sha256 = sha256;
  }
}

export class SnapshotMediaManifest {
  static async build(record: VmRecord): Promise<string> {
    const media: Array<SnapshotMedia> = [];
    for (let i = 0; i < record.disks.length; i++) {
      const disk = record.disks[i];
      if (!FileUtil.exists(disk.basePath)) {
        throw new Error('快照介质基础镜像不存在：' + disk.basePath);
      }
      media.push(new SnapshotMedia(disk.role, disk.basePath, disk.sizeBytes, disk.mediaType,
        await SnapshotMediaManifest.sha256(disk.basePath)));
    }
    return JSON.stringify(media);
  }

  static async validate(mediaJson: string, record: VmRecord): Promise<string | null> {
    if (mediaJson.length === 0 || mediaJson === '[]') {
      // M6.4 之前的旧快照没有介质清单，按冷快照处理。
      return null;
    }
    let expected: Array<SnapshotMedia>;
    try {
      expected = JSON.parse(mediaJson) as Array<SnapshotMedia>;
    } catch (error) {
      return '快照的介质清单损坏，拒绝恢复。';
    }
    if (expected.length !== record.disks.length) {
      return '快照的设备数量与当前虚拟机不一致，拒绝恢复。';
    }
    for (let i = 0; i < expected.length; i++) {
      const saved = expected[i];
      const current = record.getDisk(saved.role);
      if (current === undefined || saved.basePath !== current.basePath ||
        saved.sizeBytes !== current.sizeBytes || saved.mediaType !== current.mediaType) {
        return '快照的 ' + saved.role + ' 介质与当前虚拟机不一致，拒绝恢复。';
      }
      const hash = await SnapshotMediaManifest.sha256(current.basePath);
      if (hash.toLowerCase() !== saved.sha256.toLowerCase()) {
        return '快照的 ' + saved.role + ' 介质与当前虚拟机不一致，拒绝恢复。';
      }
    }
    return null;
  }

  /** 分块计算 SHA-256；大镜像不整块读入内存。 */
  static async sha256(path: string): Promise<string> {
    if (!FileUtil.exists(path)) {
      throw new Error('文件不存在：' + path);
    }
    const md = cryptoFramework.createMd('SHA256');
    const size = FileUtil.size(path);
    const file = fs.createRandomAccessFileSync(path, fs.OpenMode.READ_ONLY);
    try {
      const chunkSize = 1024 * 1024;
      let position = 0;
      while (position < size) {
        const length = Math.min(chunkSize, size - position);
        const buffer = new ArrayBuffer(length);
        file.setFilePointer(position);
        const read = file.readSync(buffer, { length: length });
        if (read <= 0) {
          break;
        }
        const blob: cryptoFramework.DataBlob = { data: new Uint8Array(buffer, 0, read) };
        await md.update(blob);
        position += read;
      }
    } finally {
      file.close();
    }
    const digest = await md.digest();
    return SnapshotMediaManifest.toHex(digest.data);
  }

  private static toHex(data: Uint8Array): string {
    let text = '';
    for (let i = 0; i < data.length; i++) {
      const value = data[i].toString(16);
      text += value.length === 1 ? '0' + value : value;
    }
    return text;
  }
}
