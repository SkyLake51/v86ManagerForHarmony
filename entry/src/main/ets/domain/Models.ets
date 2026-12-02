import { Format } from '../util/Format';

/** 领域模型与展示模型。对应桌面版 Backend/Domain + Models/MockData 中的 VmInfo。 */

export enum VmStatus {
  RUNNING = 0,
  PAUSED = 1,
  STOPPED = 2
}

export enum VmSessionState {
  STOPPED = 'Stopped',
  STARTING = 'Starting',
  RUNNING = 'Running',
  STOPPING = 'Stopping',
  PAUSED = 'Paused',
  ERROR = 'Error'
}

export class VmDisk {
  role: string;
  basePath: string;
  overlayPath: string;
  sizeBytes: number;
  mediaType: string;
  readOnly: boolean;
  baseSha256: string;

  constructor(role: string, basePath: string, overlayPath: string, sizeBytes: number,
    mediaType: string = 'raw', readOnly: boolean = false, baseSha256: string = '') {
    this.role = role;
    this.basePath = basePath;
    this.overlayPath = overlayPath;
    this.sizeBytes = sizeBytes;
    this.mediaType = mediaType;
    this.readOnly = readOnly;
    this.baseSha256 = baseSha256;
  }

  copyWith(path: string, sizeBytes: number): VmDisk {
    return new VmDisk(this.role, path, this.overlayPath, sizeBytes, this.mediaType,
      this.readOnly, this.baseSha256);
  }
}

export class VmRecord {
  id: string;
  name: string;
  bootImagePath: string;
  statePath: string;
  disks: Array<VmDisk>;
  createdAt: number;
  bootOrder: string;
  ne2000: boolean;
  acpi: boolean;
  memoryMb: number;
  directWrite: boolean;
  autoSavePaused: boolean;

  constructor(id: string, name: string, bootImagePath: string, statePath: string,
    disks: Array<VmDisk>, createdAt: number) {
    this.id = id;
    this.name = name;
    this.bootImagePath = bootImagePath;
    this.statePath = statePath;
    this.disks = disks;
    this.createdAt = createdAt;
    this.bootOrder = 'fd';
    this.ne2000 = false;
    this.acpi = false;
    this.memoryMb = 32;
    this.directWrite = false;
    this.autoSavePaused = false;
  }

  getDisk(role: string): VmDisk | undefined {
    for (let i = 0; i < this.disks.length; i++) {
      if (this.disks[i].role === role) {
        return this.disks[i];
      }
    }
    return undefined;
  }
}

export class VmSnapshot {
  id: string;
  vmId: string;
  name: string;
  createdAt: number;
  directoryPath: string;
  statePath: string;
  sizeBytes: number;
  bootOrder: string;
  ne2000: boolean;
  acpi: boolean;
  memoryMb: number;
  mediaJson: string;

  constructor(id: string, vmId: string, name: string, createdAt: number, directoryPath: string) {
    this.id = id;
    this.vmId = vmId;
    this.name = name;
    this.createdAt = createdAt;
    this.directoryPath = directoryPath;
    this.statePath = directoryPath + '/machine.state';
    this.sizeBytes = 0;
    this.bootOrder = 'fd';
    this.ne2000 = false;
    this.acpi = false;
    this.memoryMb = 32;
    this.mediaJson = '[]';
  }

  hasFullState(): boolean {
    return this.mediaJson.length > 2 && this.mediaJson !== '[]';
  }
}

export class VmMetrics {
  id: string;
  name: string;
  state: string;
  uptimeSeconds: number;
  configuredMemoryBytes: number;
  workingSetBytes: number;
  cpuPercent: number;
  fps: number;
  diskReadBytes: number;
  diskWriteBytes: number;
  diskReadOps: number;
  diskWriteOps: number;

  constructor(id: string, name: string, state: string, uptimeSeconds: number,
    configuredMemoryBytes: number, workingSetBytes: number, cpuPercent: number, fps: number,
    diskReadBytes: number, diskWriteBytes: number, diskReadOps: number, diskWriteOps: number) {
    this.id = id;
    this.name = name;
    this.state = state;
    this.uptimeSeconds = uptimeSeconds;
    this.configuredMemoryBytes = configuredMemoryBytes;
    this.workingSetBytes = workingSetBytes;
    this.cpuPercent = cpuPercent;
    this.fps = fps;
    this.diskReadBytes = diskReadBytes;
    this.diskWriteBytes = diskWriteBytes;
    this.diskReadOps = diskReadOps;
    this.diskWriteOps = diskWriteOps;
  }
}

/** 一个活动 v86 会话：媒体句柄 + 状态 + 串口缓冲。 */
export class VmSession {
  id: string;
  name: string;
  bootImagePath: string;
  fdaPath: string;
  dataImagePath: string;
  statePath: string;
  bootOrder: string;
  ne2000: boolean;
  acpi: boolean;
  autoSavePaused: boolean;
  configuredMemoryBytes: number;
  state: VmSessionState;
  createdAt: number;
  startedAt: number;
  accumulatedRuntimeMs: number;
  fps: number;
  pendingCommand: string;
  serialLog: string;

  private static readonly maxSerialLength: number = 128 * 1024;

  constructor(id: string, name: string, bootImagePath: string, statePath: string,
    bootOrder: string, ne2000: boolean, acpi: boolean, configuredMemoryBytes: number,
    autoSavePaused: boolean = false) {
    this.id = id;
    this.name = name;
    this.bootImagePath = bootImagePath;
    this.fdaPath = '';
    this.dataImagePath = '';
    this.statePath = statePath;
    this.bootOrder = bootOrder;
    this.ne2000 = ne2000;
    this.acpi = acpi;
    this.autoSavePaused = autoSavePaused;
    this.configuredMemoryBytes = configuredMemoryBytes;
    this.state = VmSessionState.STOPPED;
    this.createdAt = Date.now();
    this.startedAt = 0;
    this.accumulatedRuntimeMs = 0;
    this.fps = 0;
    this.pendingCommand = '';
    this.serialLog = '';
  }

  appendSerial(text: string): void {
    if (text.length === 0) {
      return;
    }
    this.serialLog += text;
    if (this.serialLog.length > VmSession.maxSerialLength) {
      this.serialLog = this.serialLog.substring(this.serialLog.length - Math.floor(VmSession.maxSerialLength / 2));
    }
  }

  uptimeSeconds(): number {
    let total = this.accumulatedRuntimeMs;
    if (this.startedAt > 0) {
      total += Date.now() - this.startedAt;
    }
    return Math.max(0, total / 1000);
  }
}

/** 页面展示模型（由 VmInfoMapper 生成）。 */
export class VmInfo {
  id: string = '';
  name: string = '';
  os: string = '';
  osBadge: string = 'V';
  status: VmStatus = VmStatus.STOPPED;
  vcpu: number = 1;
  memoryMb: number = 32;
  diskGb: number = 0;
  diskDisplay: string = '—';
  diskUsageDisplay: string = '—';
  diskUsageRatio: number = 0;
  snapshotCount: number = 0;
  latestSnapshotName: string = '';
  latestSnapshotSizeBytes: number = 0;
  uptime: string = '—';
  image: string = '';
  bootOrder: string = 'fd';
  ne2000: boolean = false;
  accentBg: string = '#DCE9FF';
  accentFg: string = '#1E40AF';
  isSelected: boolean = false;

  statusText(): string {
    if (this.status === VmStatus.RUNNING) {
      return '运行中';
    }
    if (this.status === VmStatus.PAUSED) {
      return '已暂停';
    }
    return '已停止';
  }

  statusBrush(): string {
    if (this.status === VmStatus.RUNNING) {
      return '#1D4ED8';
    }
    if (this.status === VmStatus.PAUSED) {
      return '#B57B12';
    }
    return '#7A828E';
  }

  statusSoftBrush(): string {
    if (this.status === VmStatus.RUNNING) {
      return '#E7F0FF';
    }
    if (this.status === VmStatus.PAUSED) {
      return '#FBF1DD';
    }
    return '#EEF1F5';
  }

  memoryDisplay(): string {
    return this.memoryMb >= 1024
      ? Format.oneDecimal(this.memoryMb / 1024) + ' GB'
      : this.memoryMb.toString() + ' MB';
  }

  vcpuDisplay(): string {
    return this.vcpu.toString() + ' vCPU';
  }

  runningDisplay(): string {
    return this.status === VmStatus.RUNNING ? this.uptime : '—';
  }

  snapshotCountDisplay(): string {
    return this.snapshotCount.toString() + ' 个';
  }

  latestSnapshotDisplay(): string {
    return this.snapshotCount === 0 ? '暂无快照' : this.latestSnapshotName;
  }

  latestSnapshotSizeDisplay(): string {
    if (this.snapshotCount === 0) {
      return '—';
    }
    return Format.formatBytes(this.latestSnapshotSizeBytes);
  }

  bootOrderDisplay(): string {
    if (this.bootOrder === 'hd') {
      return '硬盘优先';
    }
    if (this.bootOrder === 'cd') {
      return '光盘优先';
    }
    return '软盘优先';
  }

  networkModeDisplay(): string {
    return this.ne2000 ? 'inbrowser' : '关闭';
  }

  networkDisplay(): string {
    return this.ne2000 ? 'NE2000（实验）' : '未启用';
  }
}

/** 快照列表展示模型。 */
export class SnapshotInfo {
  id: string = '';
  name: string = '';
  vmName: string = '';
  created: string = '';
  size: string = '';
  kind: string = '冷快照';
  sequence: string = '01';
  isCurrent: boolean = false;
  createdAt: number = 0;
  sizeBytes: number = 0;
}
