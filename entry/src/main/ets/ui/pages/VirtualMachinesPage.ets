import { common } from '@kit.AbilityKit';
import { promptAction } from '@kit.ArkUI';
import { AppContext } from '../../app/AppContext';
import { VmDisk, VmInfo, VmRecord, VmSessionState, VmStatus } from '../../domain/Models';
import { VmInfoMapper } from '../../presentation/VmInfoMapper';
import { AppPaths } from '../../storage/AppPaths';
import { DiskService } from '../../storage/DiskService';
import { FileUtil } from '../../storage/FileUtil';
import { OverlayCommitService } from '../../storage/OverlayCommitService';
import { MediaKind, MediaService } from '../../service/MediaService';
import { Theme } from '../../theme/Theme';
import { Format } from '../../util/Format';
import { PageKind } from '../Navigation';
import {
  AppIcon,
  ButtonTone,
  CircleButton,
  PageHeader,
  PillButton,
  SegmentBar,
  StatusChip
} from '../components/Basic';

@Component
export struct VirtualMachinesPage {
  @Prop @Watch('onNavTokenChanged') navToken: number = 0;
  @Prop @Watch('onActiveChanged') activeId: string = '';
  @Prop compact: boolean = false;
  @Prop shortScreen: boolean = false;
  @Prop sizeClass: number = 0;
  onNavigate: (kind: PageKind) => void = () => {
  };

  @State private records: Array<VmRecord> = [];
  @State private infos: Array<VmInfo> = [];
  @State private filter: string = 'All';
  @State private query: string = '';
  @State private sortIndex: number = 0;
  @State private selectedId: string = '';
  @State private showConfig: boolean = false;
  @State private configRecord: VmRecord | null = null;
  @State private configStatus: string = '仅停止状态可应用配置；媒体操作会立即重建会话';
  @State private memoryIndex: number = 1;
  @State private bootIndex: number = 0;
  @State private networkOn: boolean = false;
  @State private acpiOn: boolean = false;
  @State private directWriteOn: boolean = false;
  @State private autoSavePausedOn: boolean = false;
  @State private hdaLabel: string = '—';
  @State private hdbLabel: string = '未添加';
  @State private cdromLabel: string = '未挂载';
  @State private fdaLabel: string = '未添加';
  @State private fdbLabel: string = '未添加';
  @State private busy: boolean = false;
  @State private committing: boolean = false;
  private memoryOptions: Array<number> = [16, 32, 64, 128, 256, 512, 1024, 2048];

  aboutToAppear(): void {
    this.refresh();
  }

  onNavTokenChanged(): void {
    this.refresh();
  }

  onActiveChanged(): void {
    if (this.activeId.length > 0) {
      this.selectedId = this.activeId;
    }
  }

  private async refresh(): Promise<void> {
    const repository = AppContext.repository;
    if (repository === null) {
      return;
    }
    try {
      const records = await repository.list();
      const snapshots = await repository.listSnapshots('');
      const counts: Map<string, number> = new Map<string, number>();
      const latestNames: Map<string, string> = new Map<string, string>();
      const latestSizes: Map<string, number> = new Map<string, number>();
      for (let i = 0; i < snapshots.length; i++) {
        const snapshot = snapshots[i];
        const count = counts.get(snapshot.vmId);
        counts.set(snapshot.vmId, count === undefined ? 1 : count + 1);
        if (!latestNames.has(snapshot.vmId)) {
          latestNames.set(snapshot.vmId, snapshot.name);
          latestSizes.set(snapshot.vmId, snapshot.sizeBytes);
        }
      }
      const infos: Array<VmInfo> = [];
      for (let i = 0; i < records.length; i++) {
        const record = records[i];
        const count = counts.get(record.id);
        const latestName = latestNames.get(record.id);
        const latestSize = latestSizes.get(record.id);
        infos.push(VmInfoMapper.map(record, AppContext.sessions.findRuntime(record.id),
          AppContext.activeId, count === undefined ? 0 : count,
          latestName === undefined ? '' : latestName, latestSize === undefined ? 0 : latestSize));
      }
      this.records = records;
      this.infos = infos;
      if (this.selectedId.length === 0 || !this.hasInfo(this.selectedId)) {
        this.selectedId = AppContext.activeId.length > 0 ? AppContext.activeId
          : (infos.length > 0 ? infos[0].id : '');
      }
      this.applyConfigRecord();
    } catch (error) {
      promptAction.showToast({ message: '加载失败：' + AppContext.messageOf(error as Object) });
    }
  }

  private hasInfo(id: string): boolean {
    for (let i = 0; i < this.infos.length; i++) {
      if (this.infos[i].id === id) {
        return true;
      }
    }
    return false;
  }

  private filtered(): Array<VmInfo> {
    const result: Array<VmInfo> = [];
    const query = this.query.trim().toLowerCase();
    for (let i = 0; i < this.infos.length; i++) {
      const info = this.infos[i];
      if (this.filter === 'Running' && info.status !== VmStatus.RUNNING) {
        continue;
      }
      if (this.filter === 'Paused' && info.status !== VmStatus.PAUSED) {
        continue;
      }
      if (this.filter === 'Stopped' && info.status !== VmStatus.STOPPED) {
        continue;
      }
      if (query.length > 0 && info.name.toLowerCase().indexOf(query) < 0 &&
        info.id.toLowerCase().indexOf(query) < 0) {
        continue;
      }
      result.push(info);
    }
    if (this.sortIndex === 1) {
      result.sort((left: VmInfo, right: VmInfo) => left.name.localeCompare(right.name));
    } else if (this.sortIndex === 2) {
      result.sort((left: VmInfo, right: VmInfo) => left.status - right.status);
    }
    return result;
  }

  private selected(): VmInfo | null {
    for (let i = 0; i < this.infos.length; i++) {
      if (this.infos[i].id === this.selectedId) {
        return this.infos[i];
      }
    }
    return null;
  }

  private countByStatus(status: VmStatus): number {
    let count = 0;
    for (let i = 0; i < this.infos.length; i++) {
      if (this.infos[i].status === status) {
        count += 1;
      }
    }
    return count;
  }

  private filterCount(): number {
    if (this.filter === 'Running') {
      return this.countByStatus(VmStatus.RUNNING);
    }
    if (this.filter === 'Paused') {
      return this.countByStatus(VmStatus.PAUSED);
    }
    if (this.filter === 'Stopped') {
      return this.countByStatus(VmStatus.STOPPED);
    }
    return this.infos.length;
  }

  private subtitle(): string {
    if (this.query.length > 0) {
      return '搜索“' + this.query + '” · ' + this.filtered().length.toString() + ' 台匹配';
    }
    if (this.filter !== 'All') {
      return this.filterLabel() + ' · ' + this.filtered().length.toString() + ' 台 · 共 ' +
        this.infos.length.toString() + ' 台';
    }
    return '';
  }

  private filterLabel(): string {
    if (this.filter === 'Running') {
      return '运行中';
    }
    if (this.filter === 'Paused') {
      return '已暂停';
    }
    if (this.filter === 'Stopped') {
      return '已停止';
    }
    return '全部';
  }

  private select(id: string): void {
    if (id === this.selectedId) {
      return;
    }
    const record = this.recordById(id);
    if (record === null) {
      return;
    }
    this.selectedId = id;
    AppContext.activate(record).then(() => {
      this.refresh();
    });
  }

  private recordById(id: string): VmRecord | null {
    for (let i = 0; i < this.records.length; i++) {
      if (this.records[i].id === id) {
        return this.records[i];
      }
    }
    return null;
  }

  private applyConfigRecord(): void {
    const info = this.selected();
    if (info === null) {
      this.configRecord = null;
      return;
    }
    const record = this.recordById(info.id);
    this.configRecord = record;
    if (record === null) {
      return;
    }
    const memoryIdx = this.memoryOptions.indexOf(record.memoryMb);
    this.memoryIndex = memoryIdx >= 0 ? memoryIdx : 1;
    this.bootIndex = record.bootOrder === 'hd' ? 1 : record.bootOrder === 'cd' ? 2 : 0;
    this.networkOn = record.ne2000;
    this.acpiOn = record.acpi;
    this.directWriteOn = record.directWrite;
    this.autoSavePausedOn = record.autoSavePaused;
    this.updateMediaLabels(record);
  }

  private updateMediaLabels(record: VmRecord): void {
    this.hdaLabel = this.mediaLabel(record.getDisk('hda'), '未挂载');
    this.hdbLabel = this.mediaLabel(record.getDisk('hdb'), '未添加');
    this.cdromLabel = this.mediaLabel(record.getDisk('cdrom'), '未挂载');
    this.fdaLabel = this.mediaLabel(record.getDisk('fda'), '未添加');
    this.fdbLabel = this.mediaLabel(record.getDisk('fdb'), '未添加');
  }

  private mediaLabel(disk: VmDisk | undefined, empty: string): string {
    if (disk === undefined) {
      return empty;
    }
    return FileUtil.basename(disk.basePath) + ' · ' + Format.formatBytes(disk.sizeBytes);
  }

  private async openConfig(): Promise<void> {
    this.applyConfigRecord();
    this.configStatus = '仅停止状态可应用配置；媒体操作会立即重建会话';
    this.showConfig = true;
  }

  private isStopped(): boolean {
    const info = this.selected();
    if (info === null) {
      return true;
    }
    const session = AppContext.sessions.find(info.id);
    return session === null || session.state === VmSessionState.STOPPED;
  }

  private async applyConfig(): Promise<void> {
    const record = this.configRecord;
    if (record === null) {
      return;
    }
    if (!this.isStopped()) {
      this.configStatus = '请先停止虚拟机，再修改配置。';
      return;
    }
    try {
      const bootOrder = this.bootIndex === 1 ? 'hd' : this.bootIndex === 2 ? 'cd' : 'fd';
      const memoryMb = this.memoryOptions[Math.min(this.memoryIndex, this.memoryOptions.length - 1)];
      const enablingDirect = this.directWriteOn && !record.directWrite;
      if (enablingDirect) {
        // 第一次切到直写模式：先把已有 overlay 合并回基础 IMG，避免丢失旧改动。
        AppContext.sessions.remove(record.id);
        this.configStatus = '正在把已有 overlay 合并回基础 IMG…';
        await OverlayCommitService.commit(record);
      }
      await AppContext.requireRepository().updateConfig(record.id, bootOrder, this.networkOn,
        this.acpiOn, memoryMb, this.directWriteOn, this.autoSavePausedOn);
      const updated = await AppContext.requireRepository().get(record.id);
      if (updated !== null) {
        FileUtil.deleteFile(updated.statePath);
        FileUtil.deleteFile(updated.statePath + '.resume');
        await AppContext.reconfigure(updated);
        this.configRecord = updated;
        this.updateMediaLabels(updated);
      }
      await this.refresh();
      this.configStatus = '已保存，下次启动生效。';
    } catch (error) {
      this.configStatus = '配置保存失败：' + AppContext.messageOf(error as Object);
    }
  }

  private confirmDeleteVm(): void {
    const record = this.configRecord;
    if (record === null) {
      return;
    }
    if (!this.isStopped()) {
      this.configStatus = '请先停止虚拟机，再删除。';
      return;
    }
    AlertDialog.show({
      title: '删除虚拟机',
      message: '将删除“' + record.name + '”的配置、磁盘、快照和状态数据。基础媒体目录中的导入文件不会自动删除，可在设置页清理。',
      autoCancel: true,
      primaryButton: {
        value: '取消',
        action: () => {
        }
      },
      secondaryButton: {
        value: '删除',
        action: () => {
          this.doDeleteVm();
        }
      }
    });
  }

  private async doDeleteVm(): Promise<void> {
    const record = this.configRecord;
    if (record === null || this.busy) {
      return;
    }
    this.busy = true;
    try {
      const deleted = await AppContext.deleteVm(record.id);
      this.showConfig = false;
      this.configRecord = null;
      this.selectedId = AppContext.activeId;
      await this.refresh();
      this.configStatus = deleted ? '虚拟机已删除。' : '虚拟机不存在或已删除。';
    } catch (error) {
      this.configStatus = '删除失败：' + AppContext.messageOf(error as Object);
    } finally {
      this.busy = false;
    }
  }

  private overlayPathFor(role: string, record: VmRecord): string {
    if (role === 'fdb') {
      return AppPaths.dataOverlayPath(record.id);
    }
    if (role === 'hda') {
      return AppPaths.hdaOverlayPath(record.id);
    }
    if (role === 'hdb') {
      return AppPaths.hdbOverlayPath(record.id);
    }
    return '';
  }

  private diskForRole(record: VmRecord, role: string): VmDisk | null {
    for (let i = 0; i < record.disks.length; i++) {
      if (record.disks[i].role === role) {
        return record.disks[i];
      }
    }
    return null;
  }

  private hasExportableDisk(role: string): boolean {
    const record = this.configRecord;
    return record !== null && this.diskForRole(record, role) !== null;
  }

  private async exportMedia(role: string): Promise<void> {
    const record = this.configRecord;
    if (record === null) {
      return;
    }
    const disk = this.diskForRole(record, role);
    if (disk === null || !FileUtil.exists(disk.basePath)) {
      this.configStatus = '没有可导出的镜像文件。';
      return;
    }
    const suffix = FileUtil.extname(disk.basePath).length > 0
      ? FileUtil.extname(disk.basePath) : '.img';
    const name = record.name + '-' + role + suffix;
    const tempPath = AppPaths.join(AppPaths.dataRoot(),
      'export-' + role + '-' + Date.now().toString() + '.img');
    this.busy = true;
    this.configStatus = '正在导出 ' + name + '（包含 overlay 改动）…';
    try {
      await DiskService.exportMergedTo(disk.basePath,
        record.directWrite ? '' : disk.overlayPath, tempPath);
      const uri = await MediaService.exportToDocuments(
        getContext(this) as common.UIAbilityContext, tempPath, name);
      this.configStatus = uri.length > 0 ? '已导出到：' + uri : '已取消导出。';
    } catch (error) {
      this.configStatus = '导出失败：' + AppContext.messageOf(error as Object);
    } finally {
      FileUtil.deleteFile(tempPath);
      this.busy = false;
    }
  }

  private async changeMedia(role: string): Promise<void> {    const record = this.configRecord;
    if (record === null) {
      return;
    }
    if (!this.isStopped()) {
      this.configStatus = '请先停止虚拟机，再更换介质。';
      return;
    }
    const context = getContext(this) as common.UIAbilityContext;
    let kind = MediaKind.DISK;
    if (role === 'cdrom') {
      kind = MediaKind.ISO;
    } else if (role === 'fda' || role === 'fdb') {
      kind = MediaKind.FLOPPY;
    }
    this.busy = true;
    try {
      const path = await MediaService.pick(context, kind);
      if (path.length === 0) {
        this.busy = false;
        return;
      }
      const overlay = this.overlayPathFor(role, record);
      if (overlay.length > 0) {
        FileUtil.deleteFile(overlay);
        FileUtil.deleteFile(overlay + '.journal');
      }
      const isIso = role === 'cdrom';
      const disk = new VmDisk(role, path, overlay, FileUtil.size(path),
        isIso ? 'iso' : (role === 'fda' || role === 'fdb') ? 'floppy' : 'raw', isIso, '');
      await AppContext.requireRepository().setDisk(record.id, disk);
      if (role === 'fda') {
        await AppContext.requireRepository().updateBootImage(record.id, path);
      }
      await this.reloadRecord(record.id);
      this.configStatus = '介质已更换；下次启动生效。';
    } catch (error) {
      this.configStatus = '媒体操作失败：' + AppContext.messageOf(error as Object);
    } finally {
      this.busy = false;
    }
  }

  private async removeMedia(role: string): Promise<void> {
    const record = this.configRecord;
    if (record === null) {
      return;
    }
    if (!this.isStopped()) {
      this.configStatus = '请先停止虚拟机，再弹出/移除介质。';
      return;
    }
    try {
      const disk = record.getDisk(role);
      await AppContext.requireRepository().removeDisk(record.id, role);
      if (disk !== undefined) {
        FileUtil.deleteFile(disk.overlayPath);
        FileUtil.deleteFile(disk.overlayPath + '.journal');
      }
      await this.reloadRecord(record.id);
      this.configStatus = '介质已弹出/移除。';
    } catch (error) {
      this.configStatus = '媒体操作失败：' + AppContext.messageOf(error as Object);
    }
  }

  private async reloadRecord(id: string): Promise<void> {
    const updated = await AppContext.requireRepository().get(id);
    if (updated === null) {
      return;
    }
    FileUtil.deleteFile(updated.statePath);
    await AppContext.reconfigure(updated);
    this.configRecord = updated;
    this.updateMediaLabels(updated);
    await this.refresh();
  }

  private async commitOverlay(): Promise<void> {
    const record = this.configRecord;
    if (record === null || this.committing) {
      return;
    }
    if (record.directWrite) {
      this.configStatus = '已开启直接写入模式，修改会直接落到基础 IMG，无需提交 Overlay。';
      return;
    }
    if (!this.isStopped()) {
      this.configStatus = '请先停止虚拟机，再提交 overlay。';
      return;
    }
    try {
      const repository = AppContext.requireRepository();
      const records = await repository.list();
      for (let i = 0; i < record.disks.length; i++) {
        const disk = record.disks[i];
        if (disk.overlayPath.length === 0 || !FileUtil.exists(disk.overlayPath)) {
          continue;
        }
        for (let j = 0; j < records.length; j++) {
          if (records[j].id === record.id) {
            continue;
          }
          for (let k = 0; k < records[j].disks.length; k++) {
            if (records[j].disks[k].basePath === disk.basePath) {
              this.configStatus = '基础镜像正被虚拟机“' + records[j].name +
                '”共用，提交会同时改变它；请先改为独立镜像。';
              return;
            }
          }
        }
      }
      const snapshots = await repository.listSnapshots(record.id);
      const snapshotHint = snapshots.length > 0
        ? '\n\n当前有 ' + snapshots.length.toString() + ' 个快照，提交后旧快照可能因基础镜像变化而无法恢复。'
        : '';
      AlertDialog.show({
        title: '提交 Overlay 到基础 IMG',
        message: '将把 ' + record.name + ' 的 fdb/hda/hdb 改动合并回 media/ 下的基础 IMG，' +
          '并重置 overlay。该操作会修改原 IMG，且需要虚拟机已停止。' + snapshotHint,
        autoCancel: true,
        primaryButton: {
          value: '取消',
          action: () => {
          }
        },
        secondaryButton: {
          value: '提交',
          action: () => {
            this.doCommitOverlay();
          }
        }
      });
    } catch (error) {
      this.configStatus = '检查 overlay 失败：' + AppContext.messageOf(error as Object);
    }
  }

  private async doCommitOverlay(): Promise<void> {
    const record = this.configRecord;
    if (record === null || this.committing) {
      return;
    }
    this.committing = true;
    this.configStatus = '正在合并 overlay 到基础 IMG…';
    try {
      // 关闭会话持有的磁盘句柄，避免替换基础 IMG 时仍在使用。
      AppContext.sessions.remove(record.id);
      const result = await OverlayCommitService.commit(record);
      await this.reloadRecord(record.id);
      if (result.bytes > 0) {
        this.configStatus = '已提交 ' + Format.formatBytes(result.bytes) + '（' +
          result.roles.join(' / ') + '）到基础 IMG；overlay 已重置。';
      } else {
        this.configStatus = '没有需要提交的 overlay 写入。';
      }
    } catch (error) {
      this.configStatus = '提交失败：' + AppContext.messageOf(error as Object);
    } finally {
      this.committing = false;
    }
  }

  private togglePower(): void {
    const info = this.selected();
    if (info === null) {
      return;
    }
    const session = AppContext.sessions.find(info.id);
    if (session === null) {
      const record = this.recordById(info.id);
      if (record !== null) {
        AppContext.activate(record).then(() => {
          AppContext.sessions.setCommand(info.id, 'start');
        });
      }
      this.onNavigate(PageKind.CONSOLE);
      return;
    }
    AppContext.sessions.setCommand(info.id,
      session.state === VmSessionState.RUNNING ? 'stop' : 'start');
    this.onNavigate(PageKind.CONSOLE);
  }

  private wideLayout(): boolean {
    return this.sizeClass >= 2 || (this.sizeClass >= 1 && !this.shortScreen);
  }

  @Builder
  headerActions() {
    Row({ space: 8 }) {
      Row({ space: 6 }) {
        AppIcon({ kind: 'search', iconSize: 14, iconColor: Theme.muted })
        TextInput({ placeholder: '搜索名称 / ID', text: this.query })
          .width(this.compact ? 130 : 170)
          .height(28)
          .fontSize(12)
          .fontColor(Theme.ink)
          .placeholderColor(Theme.muted)
          .backgroundColor(Color.Transparent)
          .padding(0)
          .onChange((value: string) => {
            this.query = value;
          })
      }
      .padding({ left: 14, right: 8, top: 5, bottom: 5 })
      .borderRadius(999)
      .backgroundColor('#A6FFFFFF')
      .border({ width: 1, color: Theme.glassBorder })

      if (this.compact) {
        CircleButton({
          icon: 'plus',
          buttonSize: 36,
          onTap: () => this.onNavigate(PageKind.CREATE_VM)
        })
      }
    }
  }

  private filterChipCount(tag: string): number {
    if (tag === 'Running') {
      return this.countByStatus(VmStatus.RUNNING);
    }
    if (tag === 'Paused') {
      return this.countByStatus(VmStatus.PAUSED);
    }
    if (tag === 'Stopped') {
      return this.countByStatus(VmStatus.STOPPED);
    }
    return this.infos.length;
  }

  private selectedStatValue(kind: number): string {
    const info = this.selected();
    if (info === null) {
      return '—';
    }
    if (kind === 0) {
      return info.vcpuDisplay();
    }
    if (kind === 1) {
      return info.memoryDisplay();
    }
    return kind === 2 ? info.diskDisplay : info.networkModeDisplay();
  }

  private selectedStatLabel(kind: number): string {
    if (kind === 0) {
      return '处理器';
    }
    if (kind === 1) {
      return '内存';
    }
    return kind === 2 ? '磁盘' : '网络';
  }

  private selectedStatIcon(kind: number): string {
    if (kind === 0) {
      return 'cpu';
    }
    if (kind === 1) {
      return 'memory-stick';
    }
    return kind === 2 ? 'hard-drive' : 'network';
  }

  private mediaValue(role: string): string {
    if (role === 'hda') {
      return this.hdaLabel;
    }
    if (role === 'hdb') {
      return this.hdbLabel;
    }
    if (role === 'cdrom') {
      return this.cdromLabel;
    }
    return role === 'fda' ? this.fdaLabel : this.fdbLabel;
  }

  @Builder
  filterChip(tag: string, label: string) {
    PillButton({
      label: label + '  ' + this.filterChipCount(tag).toString(),
      tone: this.filter === tag ? ButtonTone.PRIMARY : ButtonTone.GHOST,
      compact: true,
      onTap: () => {
        this.filter = tag;
      }
    })
  }

  @Builder
  listRow(info: VmInfo) {
    Row() {
      if (info.id === this.selectedId) {
        Text('')
          .width(3)
          .height(26)
          .borderRadius(2)
          .backgroundColor(Theme.lime)
          .margin({ right: 5 })
      }
      Text(info.osBadge)
        .fontSize(11)
        .fontColor(info.accentFg)
        .width(36)
        .height(36)
        .borderRadius(18)
        .backgroundColor(info.accentBg)
        .textAlign(TextAlign.Center)
        .margin({ right: 10 })
      Column({ space: 3 }) {
        Row({ space: 6 }) {
          Text(info.name)
            .fontSize(13)
            .fontColor(Theme.onDark)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)
          if (!this.compact) {
            Text(info.id)
              .fontSize(9)
              .fontColor(Theme.onDarkMuted)
              .backgroundColor('#1FFFFFFF')
              .padding({ left: 5, right: 5, top: 1, bottom: 1 })
              .borderRadius(4)
              .maxLines(1)
          }
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      .clip(true)

      Row() {
        StatusChip({
          text: info.statusText(),
          textColor: info.statusBrush(),
          backgroundTone: info.statusSoftBrush(),
          compact: true
        })
      }
      .width(this.compact ? 64 : 76)
      .margin({ right: this.compact ? 12 : 20 })
      .justifyContent(FlexAlign.Start)

      Column({ space: 2 }) {
        Text(info.vcpuDisplay())
          .fontSize(11)
          .fontColor(Theme.onDarkMuted)
        Text(info.memoryDisplay())
          .fontSize(10)
          .fontColor(Theme.onDarkFaint)
      }
      .alignItems(HorizontalAlign.Start)
      .width(this.compact ? 66 : 88)

      Text(info.runningDisplay())
        .fontSize(11)
        .fontColor(Theme.onDarkMuted)
        .width(this.compact ? 58 : 74)
        .textAlign(TextAlign.End)
    }
    .width('100%')
    .height(78)
    .padding({ left: 8, right: 8 })
    .borderRadius(16)
    .backgroundColor(info.id === this.selectedId ? '#1E3550' : Color.Transparent)
    .onClick(() => this.select(info.id))
  }

  @Builder
  machineList() {
    Column() {
      Row({ space: 10 }) {
        Text('全部虚拟机')
          .fontSize(16)
          .fontColor(Theme.onDark)
        Text(this.filtered().length.toString() + ' 台')
          .fontSize(10)
          .fontColor(Theme.onDarkMuted)
          .backgroundColor('#22FFFFFF')
          .padding({ left: 8, right: 8, top: 3, bottom: 3 })
          .borderRadius(999)
        Blank()
      }
      .width('100%')

      Row() {
        Text('名称')
          .fontSize(10)
          .fontColor(Theme.onDarkFaint)
          .layoutWeight(1)
          .margin({ left: 48 })
        Text('状态')
          .fontSize(10)
          .fontColor(Theme.onDarkFaint)
          .width(this.compact ? 64 : 76)
          .margin({ right: this.compact ? 12 : 20 })
        Text('配置')
          .fontSize(10)
          .fontColor(Theme.onDarkFaint)
          .width(this.compact ? 66 : 88)
        Text('运行时长')
          .fontSize(10)
          .fontColor(Theme.onDarkFaint)
          .width(this.compact ? 58 : 74)
          .textAlign(TextAlign.End)
      }
      .width('100%')
      .margin({ top: 12, bottom: 4 })
      .padding({ left: 8, right: 8 })

      if (this.filtered().length === 0) {
        Column({ space: 8 }) {
          AppIcon({ kind: 'server', iconSize: 26, iconColor: Theme.onDarkFaint })
          Text('没有匹配的虚拟机')
            .fontSize(13)
            .fontColor(Theme.onDarkMuted)
        }
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
      } else {
        List() {
          ForEach(this.filtered(), (info: VmInfo) => {
            ListItem() {
              this.listRow(info)
            }
          }, (info: VmInfo) => info.id + '|' + info.statusText() + '|' + info.runningDisplay() +
            '|' + info.memoryDisplay())
        }
        .width('100%')
        .layoutWeight(1)
        .scrollBar(BarState.Auto)
        .edgeEffect(EdgeEffect.Spring)
      }

      Text(this.selected() === null ? '未选择虚拟机'
        : '已选择 1 台 · 分配内存 ' + (this.selected() as VmInfo).memoryDisplay() +
          ' · 磁盘 ' + (this.selected() as VmInfo).diskDisplay)
        .fontSize(10)
        .fontColor(Theme.onDarkFaint)
        .width('100%')
        .margin({ top: 8 })
    }
    .padding({ left: 16, right: 16, top: 14, bottom: 12 })
    .borderRadius(28)
    .backgroundColor(Theme.charcoal)
    .shadow({ radius: 26, color: '#24101828', offsetX: 0, offsetY: 12 })
    .layoutWeight(this.wideLayout() ? 1.42 : 0)
    .width('100%')
    .height(this.wideLayout() ? 600 : 420)
  }

  @Builder
  detailStat(kind: number) {
    Column({ space: 3 }) {
      AppIcon({ kind: this.selectedStatIcon(kind), iconSize: 14, iconColor: Theme.steelInkMuted })
      Text(this.selectedStatValue(kind))
        .fontSize(15)
        .fontColor(Theme.steelInk)
        .maxLines(1)
      Text(this.selectedStatLabel(kind))
        .fontSize(9)
        .fontColor(Theme.steelInkMuted)
    }
    .alignItems(HorizontalAlign.Start)
    .padding({ left: 10, right: 10, top: 9, bottom: 9 })
    .borderRadius(14)
    .backgroundColor('#24FFFFFF')
    .layoutWeight(1)
  }

  @Builder
  deviceRow(icon: string, label: string, value: string) {
    Row() {
      AppIcon({ kind: icon, iconSize: 14, iconColor: Theme.steelInkMuted })
      Text(label)
        .fontSize(11)
        .fontColor(Theme.steelInk)
        .margin({ left: 9 })
        .layoutWeight(1)
      Text(value)
        .fontSize(10)
        .fontColor(Theme.steelInkMuted)
    }
    .width('100%')
    .margin({ bottom: 8 })
  }

  @Builder
  detailCard() {
    Column() {
      Row() {
        Text('概要')
          .fontSize(11)
          .fontColor(Theme.steelInkMuted)
        Blank()
        CircleButton({
          icon: 'settings-2',
          buttonSize: 30,
          dark: true,
          iconColor: Theme.steelInk,
          onTap: () => this.openConfig()
        })
      }
      .width('100%')

      if (this.selected() !== null) {
        Column({ space: 3 }) {
          Row({ space: 10 }) {
            Text((this.selected() as VmInfo).id)
              .fontSize(25)
              .fontColor(Theme.steelInk)
              .letterSpacing(-0.6)
            StatusChip({
              text: (this.selected() as VmInfo).statusText(),
              textColor: Theme.steelInk,
              backgroundTone: '#26FFFFFF',
              compact: true
            })
          }
          .alignItems(VerticalAlign.Center)
          Text((this.selected() as VmInfo).name)
            .fontSize(16)
            .fontColor(Theme.steelInk)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .alignItems(HorizontalAlign.Start)
        .margin({ top: 8 })

        Row({ space: 8 }) {
          this.detailStat(0)
          this.detailStat(1)
          this.detailStat(2)
          this.detailStat(3)
        }
        .width('100%')
        .margin({ top: 10 })

        Column({ space: 6 }) {
          Row() {
            Text('磁盘使用')
              .fontSize(10)
              .fontColor(Theme.steelInkMuted)
            Blank()
            Text((this.selected() as VmInfo).diskUsageDisplay)
              .fontSize(10)
              .fontColor(Theme.steelInk)
          }
          .width('100%')
          SegmentBar({
            value: (this.selected() as VmInfo).diskUsageRatio,
            barHeight: 6,
            fillColor: Theme.lime,
            trackColor: '#40FFFFFF'
          })
        }
        .width('100%')
        .margin({ top: 12 })

        Divider()
          .strokeWidth(1)
          .color('#33FFFFFF')
          .margin({ top: 10 })

        Text('设备')
          .fontSize(10)
          .fontColor(Theme.steelInkMuted)
          .width('100%')
          .margin({ top: 10 })

        Column() {
          this.deviceRow('monitor', '显示适配器', 'VGA 1024×768')
          this.deviceRow('network', '网络适配器', (this.selected() as VmInfo).networkDisplay())
          this.deviceRow('volume-2', '音频设备', 'Sound Blaster 16')
          this.deviceRow('keyboard', '输入设备', 'PS/2 键盘 + 鼠标')
        }
        .width('100%')
        .margin({ top: 8 })

        Row({ space: 8 }) {
          AppIcon({ kind: 'camera', iconSize: 12, iconColor: Theme.steelInkMuted })
          Text('最近快照')
            .fontSize(10)
            .fontColor(Theme.steelInkMuted)
          Text((this.selected() as VmInfo).latestSnapshotDisplay())
            .fontSize(10)
            .fontColor(Theme.steelInk)
            .layoutWeight(1)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Text((this.selected() as VmInfo).snapshotCountDisplay())
            .fontSize(9)
            .fontColor(Theme.steelInkMuted)
        }
        .width('100%')
        .margin({ top: 4 })

        Blank()

        Row() {
          Column({ space: 2 }) {
            Text('启动顺序')
              .fontSize(9)
              .fontColor(Theme.steelInkMuted)
            Text((this.selected() as VmInfo).bootOrderDisplay())
              .fontSize(10)
              .fontColor(Theme.steelInk)
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)

          PillButton({
            label: '控制台',
            icon: 'monitor-play',
            tone: ButtonTone.PRIMARY,
            compact: true,
            onTap: () => this.onNavigate(PageKind.CONSOLE)
          })
          CircleButton({
            icon: (this.selected() as VmInfo).status === VmStatus.RUNNING ? 'square' : 'play',
            buttonSize: 34,
            dark: true,
            iconColor: Theme.steelInk,
            onTap: () => this.togglePower()
          })
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)
      } else {
        Column({ space: 8 }) {
          AppIcon({ kind: 'monitor', iconSize: 28, iconColor: Theme.steelInkMuted })
          Text('选择一台虚拟机')
            .fontSize(15)
            .fontColor(Theme.steelInk)
          Text('查看配置、磁盘和快照')
            .fontSize(11)
            .fontColor(Theme.steelInkMuted)
        }
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
      }
    }
    .padding({ left: 20, right: 20, top: 16, bottom: 16 })
    .borderRadius(24)
    .linearGradient({ angle: 135, colors: Theme.steelGradient() })
    .shadow({ radius: 22, color: '#1F1B3350', offsetX: 0, offsetY: 10 })
    .layoutWeight(this.wideLayout() ? 1 : 0)
    .width('100%')
    .height(this.wideLayout() ? 600 : 520)
  }

  @Builder
  configSheet() {
    Column() {
      Row() {
        Text('虚拟机配置')
          .fontSize(18)
          .fontColor(Theme.ink)
        Blank()
        CircleButton({
          icon: 'x',
          buttonSize: 32,
          onTap: () => {
            this.showConfig = false;
          }
        })
      }
      .width('100%')

      Scroll() {
        Column({ space: 10 }) {
          Text('内存大小')
            .fontSize(11)
            .fontColor(Theme.muted)
            .width('100%')
          Select([{ value: '16 MB' }, { value: '32 MB' }, { value: '64 MB' }, { value: '128 MB' },
            { value: '256 MB' }, { value: '512 MB' }, { value: '1 GB' }, { value: '2 GB' }])
            .selected(this.memoryIndex)
            .value(Format.formatMemory(this.memoryOptions[Math.min(this.memoryIndex,
              this.memoryOptions.length - 1)]))
            .width('100%')
            .onSelect((index: number) => {
              this.memoryIndex = index;
            })

          Text('启动顺序')
            .fontSize(11)
            .fontColor(Theme.muted)
            .width('100%')
          Select([{ value: '软盘优先' }, { value: '硬盘优先' }, { value: '光盘优先' }])
            .selected(this.bootIndex)
            .value(this.bootIndex === 1 ? '硬盘优先' : this.bootIndex === 2 ? '光盘优先' : '软盘优先')
            .width('100%')
            .onSelect((index: number) => {
              this.bootIndex = index;
            })

          Row() {
            Column({ space: 2 }) {
              Text('NE2000 网络（实验）')
                .fontSize(12)
                .fontColor(Theme.ink)
              Text('需要重启虚拟机生效')
                .fontSize(10)
                .fontColor(Theme.muted)
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)
            Toggle({ type: ToggleType.Switch, isOn: this.networkOn })
              .onChange((isOn: boolean) => {
                this.networkOn = isOn;
              })
          }
          .width('100%')

          Row() {
            Column({ space: 2 }) {
              Text('ACPI')
                .fontSize(12)
                .fontColor(Theme.ink)
              Text('默认关闭；需要重启虚拟机生效')
                .fontSize(10)
                .fontColor(Theme.muted)
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)
            Toggle({ type: ToggleType.Switch, isOn: this.acpiOn })
              .onChange((isOn: boolean) => {
                this.acpiOn = isOn;
                if (isOn) {
                  this.configStatus = 'ACPI 已开启：该功能可能导致您的虚拟机不稳定。';
                  promptAction.showToast({ message: '该功能可能导致您的虚拟机不稳定' });
                } else {
                  this.configStatus = 'ACPI 已关闭。';
                }
              })
          }
          .width('100%')

          if (this.acpiOn) {
            Text('警告：ACPI 可能导致您的虚拟机不稳定，请谨慎开启。')
              .fontSize(10)
              .fontColor(Theme.danger)
              .width('100%')
          }

          Row() {
            Column({ space: 2 }) {
              Text('直接写入 IMG（关闭 overlay）')
                .fontSize(12)
                .fontColor(Theme.ink)
              Text('停止后生效；修改直接写基础 IMG，不再需要提交 Overlay；快照能力受限')
                .fontSize(10)
                .fontColor(Theme.muted)
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)
            Toggle({ type: ToggleType.Switch, isOn: this.directWriteOn })
              .onChange((isOn: boolean) => {
                this.directWriteOn = isOn;
                this.configStatus = isOn
                  ? '直接写入已开启：应用配置时会先把已有 overlay 合并回 IMG。'
                  : '直接写入已关闭：后续修改重新使用 overlay。';
              })
          }
          .width('100%')

          Row() {
            Column({ space: 2 }) {
              Text('安装模式（跳过旧状态恢复）')
                .fontSize(12)
                .fontColor(Theme.ink)
              Text('运行期自动保存已默认关闭；开启后额外跳过旧状态恢复，适合安装。')
                .fontSize(10)
                .fontColor(Theme.muted)
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)
            Toggle({ type: ToggleType.Switch, isOn: this.autoSavePausedOn })
              .onChange((isOn: boolean) => {
                this.autoSavePausedOn = isOn;
                this.configStatus = isOn
                  ? '安装模式已开启：下次启动跳过旧状态恢复。'
                  : '安装模式已关闭：下次启动允许恢复已保存状态。';
              })
          }
          .width('100%')

          Text('固定设备：VGA、PS/2、Sound Blaster 16、串口')
            .fontSize(10)
            .fontColor(Theme.muted)
            .width('100%')

          Divider().strokeWidth(1).color('#E7EDF5').margin({ top: 4, bottom: 4 })
          Text('设备与介质')
            .fontSize(11)
            .fontColor(Theme.muted)
            .width('100%')

          this.mediaRow('hard-drive', '硬盘 0 (hda)', 'hda', false)
          this.mediaRow('hard-drive', '硬盘 1 (hdb)', 'hdb', true)
          this.mediaRow('disc', 'CD-ROM', 'cdrom', true)
          this.mediaRow('save', '软盘 0 (fda)', 'fda', true)
          this.mediaRow('save', '软盘 1 (fdb)', 'fdb', true)

          Text(this.busy ? '正在导入介质…' : this.configStatus)
            .fontSize(10)
            .fontColor(Theme.muted)
            .width('100%')

          PillButton({
            label: '应用启动 / 网络配置',
            tone: ButtonTone.PRIMARY,
            onTap: () => {
              this.applyConfig();
            }
          })

          PillButton({
            label: this.committing ? '正在提交…' : '提交 Overlay 到基础 IMG',
            tone: ButtonTone.GHOST,
            compact: true,
            active: !this.committing,
            onTap: () => {
              this.commitOverlay();
            }
          })
          Text('仅停止状态可用；会把本 VM 的磁盘改动合并回 media/ 下的基础 IMG（修改原文件），并重置 overlay。')
            .fontSize(10)
            .fontColor(Theme.muted)
            .width('100%')

          Row({ space: 6 }) {
            AppIcon({ kind: 'trash-2', iconSize: 14, iconColor: Theme.danger })
            Text('删除虚拟机')
              .fontSize(12)
              .fontColor(Theme.danger)
          }
          .width('100%')
          .justifyContent(FlexAlign.Center)
          .padding({ top: 10, bottom: 10 })
          .borderRadius(12)
          .border({ width: 1, color: Theme.danger })
          .margin({ top: 8 })
          .onClick(() => {
            this.confirmDeleteVm();
          })
        }
        .width('100%')
        .padding({ top: 6, bottom: 24 })
      }
      .layoutWeight(1)
      .scrollBar(BarState.Auto)
      .edgeEffect(EdgeEffect.Spring)
    }
    .width(this.compact ? '94%' : 460)
    .height(this.compact ? (this.sizeClass >= 1 ? '92%' : '80%') : '92%')
    .constraintSize({ maxHeight: 680 })
    .padding(20)
    .borderRadius(24)
    .backgroundColor(Theme.white)
    .shadow({ radius: 30, color: '#33000000', offsetX: 0, offsetY: 14 })
  }

  @Builder
  mediaRow(icon: string, title: string, role: string, removable: boolean) {
    Row() {
      AppIcon({ kind: icon, iconSize: 14, iconColor: Theme.inkSoft })
      Column({ space: 1 }) {
        Text(title)
          .fontSize(11)
          .fontColor(Theme.ink)
        Text(this.mediaValue(role))
          .fontSize(9.5)
          .fontColor(Theme.muted)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      .margin({ left: 8 })
      if (this.hasExportableDisk(role)) {
        CircleButton({
          icon: 'download',
          buttonSize: 28,
          onTap: () => {
            this.exportMedia(role);
          }
        })
      }
      CircleButton({
        icon: 'folder-open',
        buttonSize: 28,
        onTap: () => {
          this.changeMedia(role);
        }
      })
      if (removable) {
        CircleButton({
          icon: role === 'cdrom' ? 'upload' : 'trash-2',
          buttonSize: 28,
          onTap: () => {
            this.removeMedia(role);
          }
        })
      }
    }
    .width('100%')
    .margin({ bottom: 4 })
  }

  build() {
    Stack() {
      Scroll() {
        Column({ space: 14 }) {
          Row({ space: 8 }) {
            Column() {
              PageHeader({ title: '虚拟机', subtitle: this.subtitle(), compact: this.compact })
            }
            .layoutWeight(1)

            this.headerActions()
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)

          Row({ space: 8 }) {
            this.filterChip('All', '全部')
            this.filterChip('Running', '运行中')
            if (!this.compact) {
              this.filterChip('Paused', '已暂停')
              this.filterChip('Stopped', '已停止')
            }
            Blank()
            Select([{ value: '最近使用' }, { value: '名称' }, { value: '状态' }])
              .selected(this.sortIndex)
              .value(this.sortIndex === 1 ? '名称' : this.sortIndex === 2 ? '状态' : '最近使用')
              .width(116)
              .onSelect((index: number) => {
                this.sortIndex = index;
              })
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)

          if (!this.wideLayout()) {
            Column({ space: 12 }) {
              this.machineList()
              this.detailCard()
            }
          } else {
            Row({ space: 16 }) {
              this.machineList()
              this.detailCard()
            }
            .width('100%')
            .height(600)
            .alignItems(VerticalAlign.Top)
          }
        }
        .width('100%')
        .padding({ bottom: 8 })
      }
      .width('100%')
      .height('100%')
      .scrollBar(BarState.Auto)
      .edgeEffect(EdgeEffect.Spring)
      .align(Alignment.Top)

      if (this.showConfig) {
        Column() {
          this.configSheet()
        }
        .width('100%')
        .height('100%')
        .justifyContent(FlexAlign.Center)
        .alignItems(HorizontalAlign.Center)
        .backgroundColor('#660B1B33')
      }
    }
    .width('100%')
    .height('100%')
  }
}
