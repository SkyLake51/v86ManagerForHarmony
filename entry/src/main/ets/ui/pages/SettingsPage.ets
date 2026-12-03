import { common } from '@kit.AbilityKit';
import { pasteboard } from '@kit.BasicServicesKit';
import { promptAction } from '@kit.ArkUI';
import { util } from '@kit.ArkTS';
import { fileIo as fs, fileShare, picker } from '@kit.CoreFileKit';
import { AppContext } from '../../app/AppContext';
import { AppPaths } from '../../storage/AppPaths';
import { FileUtil } from '../../storage/FileUtil';
import { StorageStats } from '../StorageStats';
import { ExternalImageEntry, ExternalImageStore } from '../../service/ExternalImageStore';
import { Theme } from '../../theme/Theme';
import { Format } from '../../util/Format';
import { PageKind } from '../Navigation';
import {
  AppIcon,
  ButtonTone,
  CircleButton,
  KeyValueRow,
  PageHeader,
  PillButton
} from '../components/Basic';

class LicenseItem {
  name: string;
  license: string;
  file: string;
  url: string;
  fallback: string;

  constructor(name: string, license: string, file: string, url: string, fallback: string) {
    this.name = name;
    this.license = license;
    this.file = file;
    this.url = url;
    this.fallback = fallback;
  }
}

class DiskEntry {
  name: string;
  path: string;
  sizeBytes: number;
  usage: string;

  constructor(name: string, path: string, sizeBytes: number, usage: string) {
    this.name = name;
    this.path = path;
    this.sizeBytes = sizeBytes;
    this.usage = usage;
  }
}

const LICENSES: Array<LicenseItem> = [
  new LicenseItem('v86', 'BSD-2-Clause', 'v86-BSD-2-Clause.txt', '',
    'v86 是 Fabian Hemmer 等贡献者的 x86 模拟器，采用 BSD 2-Clause 许可。'),
  new LicenseItem('SeaBIOS', 'LGPL-3.0', 'SeaBIOS-LGPL-3.0.txt', '',
    'seabios.bin 与 vgabios.bin 来自 SeaBIOS rel-1.16.2，采用 LGPL-3.0 许可。'),
  new LicenseItem('HarmonyOS Sans', 'HarmonyOS Sans Fonts License', 'HarmonyOS-Sans-License.txt',
    '',
    'HarmonyOS Sans 由华为提供，按 HarmonyOS Sans Fonts License Agreement 授权使用。'),
  new LicenseItem('Lucide Icons', 'ISC', 'Lucide-ISC.txt', '',
    'Lucide 图标采用 ISC 许可；本项目仅使用图标字形。'),
  new LicenseItem('ArkTS / ArkUI', 'HarmonyOS SDK License', '', '',
    'ArkTS、ArkUI、ArkWeb、RDB 等能力由 HarmonyOS SDK 提供，使用时遵循 HarmonyOS SDK 许可协议。'),
  new LicenseItem('v86 Manager', 'MIT', 'MIT.txt', '',
    'MIT License\n\nCopyright (c) 2026 V86 Manager contributors\n\n' +
    'Permission is hereby granted, free of charge, to any person obtaining a copy\n' +
    'of this software and associated documentation files (the "Software"), to deal\n' +
    'in the Software without restriction, including without limitation the rights\n' +
    'to use, copy, modify, merge, publish, distribute, sublicense, and/or sell\n' +
    'copies of the Software, and to permit persons to whom the Software is\n' +
    'furnished to do so, subject to the following conditions:\n\n' +
    'The above copyright notice and this permission notice shall be included in all\n' +
    'copies or substantial portions of the Software.\n\n' +
    'THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR\n' +
    'IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,\n' +
    'FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE\n' +
    'AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER\n' +
    'LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,\n' +
    'OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE\n' +
    'SOFTWARE.')
];

@Component
export struct SettingsPage {
  @Prop @Watch('onNavTokenChanged') navToken: number = 0;
  @Prop compact: boolean = false;
  @Prop shortScreen: boolean = false;
  @Prop sizeClass: number = 0;
  onNavigate: (kind: PageKind) => void = () => {
  };

  @State private databasePath: string = '';
  @State private vmsPath: string = '';
  @State private dataRootPath: string = '';
  @State private databaseSize: string = '—';
  @State private vmSize: string = '—';
  @State private snapshotText: string = '—';
  @State private totalSize: string = '—';
  @State private statusText: string = '设置页只展示本机数据；不会修改虚拟机。';
  @State private licenseVisible: boolean = false;
  @State private licenseIndex: number = 0;
  @State private licenseTitle: string = '';
  @State private licenseMeta: string = '';
  @State private licenseText: string = '';
  @State private diskItems: Array<DiskEntry> = [];
  @State private externalSizeIndex: number = 3;
  @State private externalBusy: boolean = false;
  @State private externalStatus: string = '在本地文件夹创建空白 raw IMG；创建后可在新建虚拟机时选择它。';

  private readonly externalSizes: Array<number> = [64, 128, 256, 512, 1024, 2048, 4096];

  aboutToAppear(): void {
    this.refresh();
  }

  onNavTokenChanged(): void {
    this.refresh();
  }

  private async refresh(): Promise<void> {
    this.databasePath = AppPaths.databasePath();
    this.vmsPath = AppPaths.vmsRoot();
    this.dataRootPath = AppPaths.dataRoot();
    const stats = await StorageStats.compute();
    this.databaseSize = Format.formatBytes(FileUtil.size(AppPaths.databasePath()));
    this.vmSize = Format.formatBytes(stats.dataBytes);
    this.totalSize = Format.formatBytes(stats.totalBytes);
    let snapshotBytes = 0;
    let snapshotCount = 0;
    if (AppContext.repository !== null) {
      const snapshots = await AppContext.repository.listSnapshots('');
      snapshotCount = snapshots.length;
      for (let i = 0; i < snapshots.length; i++) {
        snapshotBytes += snapshots[i].sizeBytes;
      }
    }
    this.snapshotText = snapshotCount.toString() + ' 个 · ' + Format.formatBytes(snapshotBytes);
    await this.refreshDisks();
  }

  private async refreshDisks(): Promise<void> {
    const usageByPath: Map<string, string> = new Map<string, string>();
    if (AppContext.repository !== null) {
      const records = await AppContext.repository.list();
      for (let i = 0; i < records.length; i++) {
        for (let j = 0; j < records[i].disks.length; j++) {
          const disk = records[i].disks[j];
          const existing = usageByPath.get(disk.basePath);
          const label = records[i].name + ' / ' + disk.role;
          usageByPath.set(disk.basePath, existing === undefined ? label : existing + '、' + label);
        }
      }
    }
    const found: Map<string, DiskEntry> = new Map<string, DiskEntry>();
    const addFile = (path: string): void => {
      if (!FileUtil.exists(path) || FileUtil.isDirectory(path)) {
        return;
      }
      const ext = FileUtil.extname(path);
      if (ext !== '.img' && ext !== '.raw' && ext !== '.ima') {
        return;
      }
      const usage = usageByPath.get(path);
      found.set(path, new DiskEntry(FileUtil.basename(path), path, FileUtil.size(path),
        usage === undefined ? '' : usage));
    };
    const mediaEntries = FileUtil.list(AppPaths.mediaRoot());
    for (let i = 0; i < mediaEntries.length; i++) {
      addFile(AppPaths.join(AppPaths.mediaRoot(), mediaEntries[i]));
    }
    const vmEntries = FileUtil.list(AppPaths.vmsRoot());
    for (let i = 0; i < vmEntries.length; i++) {
      const vmDir = AppPaths.join(AppPaths.vmsRoot(), vmEntries[i]);
      if (!FileUtil.isDirectory(vmDir)) {
        continue;
      }
      const files = FileUtil.list(vmDir);
      for (let j = 0; j < files.length; j++) {
        addFile(AppPaths.join(vmDir, files[j]));
      }
    }
    const items: Array<DiskEntry> = [];
    found.forEach((value: DiskEntry) => {
      items.push(value);
    });
    items.sort((a: DiskEntry, b: DiskEntry) => b.sizeBytes - a.sizeBytes);
    this.diskItems = items;
  }

  private confirmDeleteDisk(item: DiskEntry): void {
    if (item.usage.length > 0) {
      this.statusText = '镜像正在被虚拟机使用：' + item.usage + '；请先删除对应虚拟机。';
      return;
    }
    AlertDialog.show({
      title: '删除硬盘镜像',
      message: '确定删除 ' + item.name + '（' + Format.formatBytes(item.sizeBytes) +
        '）？此操作不可恢复。',
      autoCancel: true,
      primaryButton: {
        value: '取消',
        action: () => {
        }
      },
      secondaryButton: {
        value: '删除',
        action: () => {
          this.deleteDisk(item);
        }
      }
    });
  }

  private async deleteDisk(item: DiskEntry): Promise<void> {
    const root = AppPaths.dataRoot();
    if (!item.path.startsWith(root + '/') || !FileUtil.exists(item.path) ||
      FileUtil.isDirectory(item.path)) {
      this.statusText = '拒绝删除：路径不在应用数据目录内。';
      return;
    }
    FileUtil.deleteFile(item.path);
    this.statusText = '已删除硬盘镜像：' + item.name;
    await this.refresh();
  }

  private externalSizeMb(): number {
    return this.externalSizes[Math.min(this.externalSizeIndex, this.externalSizes.length - 1)];
  }

  private async createExternalImage(): Promise<void> {
    if (this.externalBusy) {
      return;
    }
    const sizeMb = this.externalSizeMb();
    const context = getContext(this) as common.UIAbilityContext;
    const documentPicker = new picker.DocumentViewPicker(context);
    const options = new picker.DocumentSaveOptions();
    options.newFileNames = ['v86-' + sizeMb.toString() + 'MB.img'];
    options.fileSuffixChoices = ['磁盘镜像|.img'];
    let uris: Array<string> = [];
    try {
      uris = await documentPicker.save(options);
    } catch (error) {
      this.externalStatus = '已取消创建。';
      return;
    }
    if (uris.length === 0) {
      this.externalStatus = '已取消创建。';
      return;
    }
    const uri = uris[0];
    this.externalBusy = true;
    this.externalStatus = '正在创建 ' + sizeMb.toString() + ' MB 镜像…';
    try {
      const file = fs.openSync(uri, fs.OpenMode.READ_WRITE);
      try {
        fs.truncateSync(file.fd, sizeMb * 1024 * 1024);
        fs.fsyncSync(file.fd);
      } finally {
        fs.closeSync(file);
      }
      let persisted = false;
      try {
        await fileShare.persistPermission([{
          uri: uri,
          operationMode: fileShare.OperationMode.READ_MODE | fileShare.OperationMode.WRITE_MODE
        }]);
        persisted = true;
      } catch (permissionError) {
        persisted = false;
      }
      this.externalStatus = '已创建 ' + sizeMb.toString() + ' MB 空白 IMG：' + uri +
        (persisted ? '（已持久化授权）' : '（当前会话可访问）');
      ExternalImageStore.add(new ExternalImageEntry('v86-' + sizeMb.toString() + 'MB.img', uri, sizeMb));
      promptAction.showToast({ message: '镜像已创建' });
    } catch (error) {
      this.externalStatus = '创建失败：' + AppContext.messageOf(error as Object);
    } finally {
      this.externalBusy = false;
    }
  }

  private async copyText(text: string, label: string): Promise<void> {
    const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, text);
    try {
      await pasteboard.getSystemPasteboard().setData(data);
      this.statusText = '已复制' + label + '：' + text;
      promptAction.showToast({ message: '已复制' + label });
    } catch (error) {
      this.statusText = '复制失败。';
    }
  }

  private async openLicenses(): Promise<void> {
    this.licenseVisible = true;
    this.licenseIndex = 0;
    await this.loadLicense(0);
  }

  private async loadLicense(index: number): Promise<void> {
    const item = LICENSES[Math.min(index, LICENSES.length - 1)];
    this.licenseIndex = index;
    this.licenseTitle = item.name;
    this.licenseMeta = item.url.length > 0 ? item.license + ' · ' + item.url : item.license;
    if (item.file.length === 0) {
      this.licenseText = item.fallback;
      return;
    }
    const context = getContext(this) as common.UIAbilityContext;
    try {
      const raw = await context.resourceManager.getRawFileContent('licenses/' + item.file);
      const decoder = util.TextDecoder.create('utf-8');
      this.licenseText = decoder.decodeToString(raw);
    } catch (error) {
      this.licenseText = item.fallback;
    }
  }

  private pathLabel(kind: number): string {
    if (kind === 0) {
      return '数据库文件';
    }
    return kind === 1 ? '虚拟机数据目录' : '配置目录';
  }

  private pathValue(kind: number): string {
    if (kind === 0) {
      return this.databasePath;
    }
    return kind === 1 ? this.vmsPath : this.dataRootPath;
  }

  private pathCopyLabel(kind: number): string {
    if (kind === 0) {
      return '数据库路径';
    }
    return kind === 1 ? '虚拟机目录' : '配置目录';
  }

  @Builder
  pathRow(kind: number) {
    Row() {
      Column({ space: 4 }) {
        Text(this.pathLabel(kind))
          .fontSize(14)
          .fontColor(Theme.ink)
        Text(this.pathValue(kind))
          .fontSize(11)
          .fontColor(Theme.muted)
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      CircleButton({
        icon: 'copy',
        buttonSize: 34,
        onTap: () => {
          this.copyText(this.pathValue(kind), this.pathCopyLabel(kind));
        }
      })
    }
    .width('100%')
    .margin({ bottom: 12 })
  }

  private wideLayout(): boolean {
    return this.sizeClass >= 2 || (this.sizeClass >= 1 && !this.shortScreen);
  }

  @Builder
  pathsCard() {
    Column() {
      Row({ space: 8 }) {
        AppIcon({ kind: 'folder', iconSize: 17, iconColor: Theme.inkSoft })
        Text('数据位置')
          .fontSize(17)
          .fontColor(Theme.ink)
      }
      .width('100%')

      Text('HarmonyOS 应用运行在沙箱中，数据目录由系统分配，不可更改。以下为实际路径。')
        .fontSize(12)
        .fontColor(Theme.muted)
        .width('100%')
        .margin({ top: 8 })

      Divider().strokeWidth(1).color(Theme.line).margin({ top: 12, bottom: 10 })

      this.pathRow(0)
      this.pathRow(1)
      this.pathRow(2)
    }
    .padding({ left: 22, right: 22, top: 18, bottom: 10 })
    .borderRadius(24)
    .linearGradient({ angle: 135, colors: Theme.cardGradient() })
    .border({ width: 1, color: Theme.glassBorder })
    .layoutWeight(1)
    .width('100%')
    .height(this.wideLayout() ? 400 : 420)
  }

  @Builder
  storageCard() {
    Column() {
      Row({ space: 8 }) {
        AppIcon({ kind: 'hard-drive', iconSize: 17, iconColor: Theme.inkSoft })
        Text('存储')
          .fontSize(17)
          .fontColor(Theme.ink)
      }
      .width('100%')
      Text('实际写入本机的数据量统计，只读。')
        .fontSize(12)
        .fontColor(Theme.muted)
        .width('100%')
        .margin({ top: 8 })

      Divider().strokeWidth(1).color(Theme.line).margin({ top: 12, bottom: 10 })

      KeyValueRow({ label: '虚拟机数据', valueText: this.vmSize, valueSize: 14, valueColor: Theme.ink })
        .margin({ bottom: 10 })
      KeyValueRow({ label: '数据库文件', valueText: this.databaseSize, valueSize: 14, valueColor: Theme.ink })
        .margin({ bottom: 10 })
      KeyValueRow({ label: '快照', valueText: this.snapshotText, valueSize: 14, valueColor: Theme.ink })

      Divider().strokeWidth(1).color(Theme.line).margin({ top: 12, bottom: 10 })
      Text('本机数据合计 ' + this.totalSize)
        .fontSize(12)
        .fontColor(Theme.inkSoft)
        .width('100%')
      Text(this.statusText)
        .fontSize(11)
        .fontColor(Theme.muted)
        .width('100%')
        .margin({ top: 8 })
    }
    .padding({ left: 22, right: 22, top: 18, bottom: 16 })
    .borderRadius(24)
    .linearGradient({ angle: 135, colors: Theme.cardGradient() })
    .border({ width: 1, color: Theme.glassBorder })
    .layoutWeight(1)
    .width('100%')
    .height(this.wideLayout() ? 400 : 340)
  }

  @Builder
  externalImageCard() {
    Column() {
      Row({ space: 8 }) {
        AppIcon({ kind: 'plus', iconSize: 17, iconColor: Theme.inkSoft })
        Text('新建外部镜像')
          .fontSize(17)
          .fontColor(Theme.ink)
      }
      .width('100%')

      Text('在本地文件夹创建空白 raw IMG；创建时选择大小和保存位置，之后可在新建虚拟机时导入。')
        .fontSize(12)
        .fontColor(Theme.muted)
        .width('100%')
        .margin({ top: 8 })

      Row({ space: 10 }) {
        Select([
          { value: '64 MB' },
          { value: '128 MB' },
          { value: '256 MB' },
          { value: '512 MB' },
          { value: '1 GB' },
          { value: '2 GB' },
          { value: '4 GB' }
        ])
          .selected(this.externalSizeIndex)
          .value(this.externalSizeIndex === 0 ? '64 MB' : this.externalSizeIndex === 1 ? '128 MB'
            : this.externalSizeIndex === 2 ? '256 MB' : this.externalSizeIndex === 3 ? '512 MB'
              : this.externalSizeIndex === 4 ? '1 GB' : this.externalSizeIndex === 5 ? '2 GB' : '4 GB')
          .layoutWeight(1)
          .onSelect((index: number) => {
            this.externalSizeIndex = index;
          })

        PillButton({
          label: this.externalBusy ? '创建中…' : '选择位置并创建',
          tone: ButtonTone.PRIMARY,
          compact: true,
          active: !this.externalBusy,
          onTap: () => {
            this.createExternalImage();
          }
        })
      }
      .width('100%')
      .margin({ top: 12 })
      .alignItems(VerticalAlign.Center)

      Text(this.externalStatus)
        .fontSize(10)
        .fontColor(Theme.muted)
        .width('100%')
        .maxLines(3)
        .margin({ top: 10 })
    }
    .width('100%')
    .padding({ left: 22, right: 22, top: 18, bottom: 16 })
    .borderRadius(24)
    .linearGradient({ angle: 135, colors: Theme.cardGradient() })
    .border({ width: 1, color: Theme.glassBorder })
  }

  @Builder
  diskCard() {
    Column() {
      Row({ space: 8 }) {
        AppIcon({ kind: 'hard-drive', iconSize: 17, iconColor: Theme.inkSoft })
        Text('硬盘镜像')
          .fontSize(17)
          .fontColor(Theme.ink)
        Blank()
        Text(this.diskItems.length.toString() + ' 个')
          .fontSize(11)
          .fontColor(Theme.muted)
      }
      .width('100%')

      Text('删除不再使用的本地 IMG；被虚拟机占用的镜像需先在「虚拟机 → 配置」里删除虚拟机。')
        .fontSize(12)
        .fontColor(Theme.muted)
        .width('100%')
        .margin({ top: 8 })

      Divider().strokeWidth(1).color(Theme.line).margin({ top: 12, bottom: 8 })

      if (this.diskItems.length === 0) {
        Text('没有可管理的硬盘镜像。')
          .fontSize(12)
          .fontColor(Theme.muted)
          .width('100%')
          .padding({ top: 8, bottom: 8 })
      } else {
        ForEach(this.diskItems, (item: DiskEntry) => {
          Row({ space: 8 }) {
            AppIcon({ kind: 'hard-drive', iconSize: 14, iconColor: Theme.inkSoft })
            Column({ space: 2 }) {
              Text(item.name)
                .fontSize(13)
                .fontColor(Theme.ink)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
              Text(Format.formatBytes(item.sizeBytes) +
                (item.usage.length > 0 ? ' · 使用中：' + item.usage : ' · 未使用'))
                .fontSize(10)
                .fontColor(item.usage.length > 0 ? Theme.accentDeep : Theme.muted)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)

            if (item.usage.length === 0) {
              CircleButton({
                icon: 'trash-2',
                buttonSize: 30,
                iconColor: Theme.danger,
                onTap: () => {
                  this.confirmDeleteDisk(item);
                }
              })
            }
          }
          .width('100%')
          .padding({ top: 6, bottom: 6 })
        }, (item: DiskEntry) => item.path)
      }

      Text(this.statusText)
        .fontSize(10)
        .fontColor(Theme.muted)
        .width('100%')
        .margin({ top: 6 })
    }
    .width('100%')
    .padding({ left: 22, right: 22, top: 18, bottom: 16 })
    .borderRadius(24)
    .linearGradient({ angle: 135, colors: Theme.cardGradient() })
    .border({ width: 1, color: Theme.glassBorder })
  }

  @Builder
  aboutCard() {
    Column({ space: 12 }) {
      Row() {
        Image($rawfile('app_logo.png'))
          .width(52)
          .height(52)
          .objectFit(ImageFit.Contain)
          .borderRadius(16)
          .backgroundColor(Theme.charcoalSoft)
          .padding(5)
        Column({ space: 5 }) {
          Text('适用于鸿蒙®操作系统的V86 Manager')
            .fontSize(17)
            .fontColor(Theme.onDark)
            .maxLines(2)
          Row({ space: 8 }) {
            Text('v1.0.0')
              .fontSize(11)
              .fontColor(Theme.onDarkMuted)
              .backgroundColor('#22FFFFFF')
              .padding({ left: 7, right: 7, top: 2, bottom: 2 })
              .borderRadius(5)
            Text('以 MIT 协议开源')
              .fontSize(12)
              .fontColor(Theme.onDark)
          }
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
        .margin({ left: 14 })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      Row() {
        Blank()
        PillButton({
          label: '查看开源协议',
          tone: ButtonTone.STEEL,
          compact: true,
          onTap: () => {
            this.openLicenses();
          }
        })
      }
      .width('100%')
    }
    .width('100%')
    .padding({ left: 24, right: 24, top: 18, bottom: 18 })
    .borderRadius(28)
    .backgroundColor(Theme.charcoal)
  }

  @Builder
  fontCard() {
    Row() {
      Column() {
        AppIcon({ kind: 'info', iconSize: 18, iconColor: Theme.accent })
      }
      .width(42)
      .height(42)
      .borderRadius(12)
      .backgroundColor(Theme.accentSoft)
      .justifyContent(FlexAlign.Center)
      Column({ space: 4 }) {
        Text('鸿蒙黑体 · HarmonyOS Sans')
          .fontSize(15)
          .fontColor(Theme.ink)
        Text('该项目使用了 HarmonyOS Sans。')
          .fontSize(12)
          .fontColor(Theme.muted)
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      .margin({ left: 14 })
    }
    .width('100%')
    .padding({ left: 22, right: 22, top: 16, bottom: 16 })
    .borderRadius(24)
    .linearGradient({ angle: 135, colors: Theme.cardGradient() })
    .border({ width: 1, color: Theme.glassBorder })
    .alignItems(VerticalAlign.Center)
  }

  @Builder
  licensesOverlay() {
    Column() {
      Row() {
        Column({ space: 3 }) {
          Text('开源协议')
            .fontSize(20)
            .fontColor(Theme.ink)
          Text('随应用分发的第三方组件与字体许可')
            .fontSize(11)
            .fontColor(Theme.muted)
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
        CircleButton({
          icon: 'x',
          buttonSize: 32,
          onTap: () => {
            this.licenseVisible = false;
          }
        })
      }
      .width('100%')

      Row({ space: 14 }) {
        List() {
          ForEach(LICENSES, (item: LicenseItem, index: number) => {
            ListItem() {
              Column({ space: 3 }) {
                Text(item.name)
                  .fontSize(12)
                  .fontColor(index === this.licenseIndex ? Theme.accentDeep : Theme.ink)
                Text(item.license)
                  .fontSize(9)
                  .fontColor(Theme.muted)
              }
              .alignItems(HorizontalAlign.Start)
              .width('100%')
              .padding({ left: 10, right: 10, top: 8, bottom: 8 })
              .borderRadius(10)
              .backgroundColor(index === this.licenseIndex ? Theme.accentSoft : Color.Transparent)
              .onClick(() => {
                this.loadLicense(index);
              })
            }
          }, (item: LicenseItem) => item.name)
        }
        .width(this.compact ? 130 : 220)
        .height('100%')
        .scrollBar(BarState.Auto)
        .edgeEffect(EdgeEffect.Spring)

        Column({ space: 6 }) {
          Text(this.licenseTitle)
            .fontSize(16)
            .fontColor(Theme.ink)
          Text(this.licenseMeta)
            .fontSize(10)
            .fontColor(Theme.muted)
            .maxLines(2)
          Divider().strokeWidth(1).color(Theme.line).margin({ top: 4, bottom: 4 })
          Scroll() {
            Text(this.licenseText)
              .fontSize(11)
              .fontColor(Theme.inkSoft)
              .lineHeight(18)
          }
          .layoutWeight(1)
          .scrollBar(BarState.Auto)
          .edgeEffect(EdgeEffect.Spring)
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
        .height('100%')
      }
      .width('100%')
      .layoutWeight(1)
      .margin({ top: 14 })
    }
    .width(this.compact ? '94%' : 760)
    .height(this.compact ? '82%' : 560)
    .padding(22)
    .borderRadius(24)
    .linearGradient({ angle: 135, colors: Theme.cardGradient() })
    .border({ width: 1, color: Theme.glassBorder })
    .shadow({ radius: 30, color: '#33000000', offsetX: 0, offsetY: 14 })
  }

  build() {
    Stack() {
      Scroll() {
        Column({ space: 14 }) {
          PageHeader({ title: '设置', compact: this.compact })

          if (!this.wideLayout()) {
            Column({ space: 12 }) {
              this.pathsCard()
              this.storageCard()
            }
            .width('100%')
          } else {
            Row({ space: 16 }) {
              this.pathsCard()
              this.storageCard()
            }
            .width('100%')
            .height(400)
            .alignItems(VerticalAlign.Top)
          }

          this.aboutCard()
          this.externalImageCard()
          this.diskCard()
          this.fontCard()
        }
        .width('100%')
        .padding({ bottom: 8 })
      }
      .width('100%')
      .height('100%')
      .scrollBar(BarState.Auto)
      .edgeEffect(EdgeEffect.Spring)
      .align(Alignment.Top)

      if (this.licenseVisible) {
        Column() {
          this.licensesOverlay()
        }
        .width('100%')
        .height('100%')
        .justifyContent(FlexAlign.Center)
        .alignItems(HorizontalAlign.Center)
        .backgroundColor('#990B1B33')
      }
    }
    .width('100%')
    .height('100%')
  }
}
