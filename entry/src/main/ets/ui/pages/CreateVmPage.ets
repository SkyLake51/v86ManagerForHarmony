import { common } from '@kit.AbilityKit';
import { fileShare } from '@kit.CoreFileKit';
import { AppContext } from '../../app/AppContext';
import { VmDisk } from '../../domain/Models';
import { ExternalImageEntry, ExternalImageStore } from '../../service/ExternalImageStore';
import { MediaKind, MediaService } from '../../service/MediaService';
import { AppPaths } from '../../storage/AppPaths';
import { FileUtil } from '../../storage/FileUtil';
import { VmRepository } from '../../storage/VmRepository';
import { Theme } from '../../theme/Theme';
import { Format } from '../../util/Format';
import { PageKind } from '../Navigation';
import {
  AppIcon,
  ButtonTone,
  PageHeader,
  PillButton
} from '../components/Basic';

@Component
export struct CreateVmPage {
  @Prop @Watch('onNavTokenChanged') navToken: number = 0;
  @Prop compact: boolean = false;
  @Prop shortScreen: boolean = false;
  @Prop sizeClass: number = 0;
  onNavigate: (kind: PageKind) => void = () => {
  };

  @State private nameText: string = '';
  @State private floppyPath: string = '';
  @State private isoPath: string = '';
  @State private hdaPath: string = '';
  @State private memoryIndex: number = 1;
  @State private diskSizeIndex: number = 0;
  @State private secondDiskSizeIndex: number = 0;
  @State private diskName: string = 'disk.img';
  @State private secondDiskName: string = 'disk1.img';
  @State private secondDisk: boolean = false;
  @State private bootIndex: number = 0;
  @State private networkOn: boolean = false;
  @State private openConsole: boolean = true;
  @State private statusText: string = '';
  @State private busy: boolean = false;
  @State private externalImages: Array<ExternalImageEntry> = [];
  @State private portableHda: boolean = false;

  private memoryOptions: Array<number> = [16, 32, 64, 128, 256, 512, 1024, 2048];
  private diskOptions: Array<number> = [512, 1024, 2048, 5120, 10240, 20480];

  aboutToAppear(): void {
    this.statusText = '';
    this.externalImages = ExternalImageStore.load();
  }

  onNavTokenChanged(): void {
    this.externalImages = ExternalImageStore.load();
  }

  private async useExternalImage(entry: ExternalImageEntry): Promise<void> {
    if (this.busy) {
      return;
    }
    this.busy = true;
    this.statusText = '正在启用外部镜像 ' + entry.name + '…';
    try {
      try {
        await fileShare.activatePermission([{
          uri: entry.uri,
          operationMode: fileShare.OperationMode.READ_MODE | fileShare.OperationMode.WRITE_MODE
        }]);
      } catch (permissionError) {
        // 持久化授权失效时仍尝试当前会话访问。
      }
      this.hdaPath = entry.uri;
      this.portableHda = true;
      this.statusText = '便携模式：直接读写外部 IMG（' + entry.name + '）';
    } catch (error) {
      this.statusText = '启用外部镜像失败：' + AppContext.messageOf(error as Object);
    } finally {
      this.busy = false;
    }
  }

  private memoryMb(): number {
    return this.memoryOptions[Math.min(this.memoryIndex, this.memoryOptions.length - 1)];
  }

  private memoryLabel(): string {
    return Format.formatMemory(this.memoryMb());
  }

  private diskLabel(index: number): string {
    return Format.formatMemory(this.diskOptions[Math.min(index, this.diskOptions.length - 1)]);
  }

  private bootLabel(): string {
    if (this.bootIndex === 1) {
      return '软盘优先';
    }
    if (this.bootIndex === 2) {
      return '硬盘优先';
    }
    if (this.bootIndex === 3) {
      return '光盘优先';
    }
    return '自动';
  }

  private diskMb(): number {
    return this.diskOptions[Math.min(this.diskSizeIndex, this.diskOptions.length - 1)];
  }

  private secondDiskMb(): number {
    return this.diskOptions[Math.min(this.secondDiskSizeIndex, this.diskOptions.length - 1)];
  }

  private bootOrder(): string {
    if (this.bootIndex === 1) {
      return 'fd';
    }
    if (this.bootIndex === 2) {
      return 'hd';
    }
    if (this.bootIndex === 3) {
      return 'cd';
    }
    if (this.floppyPath.length > 0) {
      return 'fd';
    }
    if (this.isoPath.length > 0) {
      return 'cd';
    }
    if (this.hdaPath.length > 0) {
      return 'hd';
    }
    return 'fd';
  }

  private bootImageLabel(): string {
    if (this.bootOrder() === 'hd') {
      return this.hdaPath.length > 0 ? FileUtil.basename(this.hdaPath) : '新建磁盘';
    }
    if (this.bootOrder() === 'cd') {
      return this.isoPath.length > 0 ? FileUtil.basename(this.isoPath) : '未选择';
    }
    return this.floppyPath.length > 0 ? FileUtil.basename(this.floppyPath) : '未选择';
  }

  private async pickFloppy(): Promise<void> {
    if (this.busy) {
      return;
    }
    this.busy = true;
    this.statusText = '正在导入软盘镜像…';
    const context = getContext(this) as common.UIAbilityContext;
    try {
      const path = await MediaService.pick(context, MediaKind.FLOPPY);
      if (path.length > 0) {
        this.floppyPath = path;
        this.statusText = '已选择软盘镜像：' + FileUtil.basename(path);
      }
    } catch (error) {
      this.statusText = AppContext.messageOf(error as Object);
    } finally {
      this.busy = false;
    }
  }

  private async pickIso(): Promise<void> {
    if (this.busy) {
      return;
    }
    this.busy = true;
    this.statusText = '正在导入 ISO 镜像…';
    const context = getContext(this) as common.UIAbilityContext;
    try {
      const path = await MediaService.pick(context, MediaKind.ISO);
      if (path.length > 0) {
        this.isoPath = path;
        this.statusText = '已选择 ISO 镜像：' + FileUtil.basename(path);
      }
    } catch (error) {
      this.statusText = AppContext.messageOf(error as Object);
    } finally {
      this.busy = false;
    }
  }

  private async pickHda(): Promise<void> {
    if (this.busy) {
      return;
    }
    this.busy = true;
    this.statusText = '正在选择外部硬盘镜像…';
    const context = getContext(this) as common.UIAbilityContext;
    try {
      const uri = await MediaService.pickExternal(context, MediaKind.DISK);
      if (uri.length > 0) {
        this.hdaPath = uri;
        this.portableHda = true;
        // 记录到列表，App 重启后可恢复持久化 URI 权限。
        const sizeMb = Math.max(1, Math.floor(FileUtil.size(uri) / (1024 * 1024)));
        ExternalImageStore.add(new ExternalImageEntry(FileUtil.basename(uri), uri, sizeMb));
        this.externalImages = ExternalImageStore.load();
        this.statusText = '便携模式：直接读写外部 IMG（' + FileUtil.basename(uri) + '）';
      }
    } catch (error) {
      this.statusText = AppContext.messageOf(error as Object);
    } finally {
      this.busy = false;
    }
  }

  private async createVm(): Promise<void> {
    if (this.busy) {
      return;
    }
    const name = this.nameText.trim();
    if (name.length === 0) {
      this.statusText = '请输入虚拟机名称。';
      return;
    }
    if (this.floppyPath.length === 0 && this.isoPath.length === 0 && this.hdaPath.length === 0) {
      this.statusText = '请至少选择一个软盘、ISO 或硬盘 IMG 镜像。';
      return;
    }
    if (this.floppyPath.length > 0 && !FileUtil.exists(this.floppyPath)) {
      this.statusText = '软盘镜像不存在，无法创建虚拟机。';
      return;
    }
    if (this.isoPath.length > 0 && !FileUtil.exists(this.isoPath)) {
      this.statusText = 'ISO 镜像不存在，无法创建虚拟机。';
      return;
    }
    if (this.hdaPath.length > 0 && !this.portableHda && !FileUtil.exists(this.hdaPath)) {
      this.statusText = '硬盘镜像不存在，无法创建虚拟机。';
      return;
    }
    this.busy = true;
    let createdId = '';
    let temporaryDisk = '';
    try {
      const useExistingHda = this.hdaPath.length > 0;
      const diskMb = this.diskMb();
      const diskName = MediaService.normalizeDiskName(this.diskName);
      let hdaForCreate = this.hdaPath;
      if (!useExistingHda) {
        temporaryDisk = AppPaths.join(AppPaths.vmsRoot(),
          '.create-' + Date.now().toString() + '.img');
        this.statusText = '正在生成磁盘镜像…';
        MediaService.createBlankDisk(AppPaths.vmsRoot(), FileUtil.basename(temporaryDisk), diskMb);
        hdaForCreate = temporaryDisk;
      }
      this.statusText = '正在创建虚拟机…';
      const repository = AppContext.requireRepository();
      const record = await repository.create(name,
        this.floppyPath.length > 0 ? this.floppyPath : '',
        '',
        hdaForCreate);
      createdId = record.id;

      if (!useExistingHda) {
        const finalPath = AppPaths.join(AppPaths.vmRoot(record.id), diskName);
        FileUtil.move(temporaryDisk, finalPath);
        temporaryDisk = '';
        const hda = record.getDisk('hda');
        if (hda !== undefined) {
          await repository.setDisk(record.id, hda.copyWith(finalPath, diskMb * 1024 * 1024));
        }
      }

      if (this.isoPath.length > 0) {
        await repository.setDisk(record.id, new VmDisk('cdrom', this.isoPath, '',
          FileUtil.size(this.isoPath), 'iso', true, ''));
      }

      if (this.secondDisk) {
        const secondName = MediaService.normalizeDiskName(this.secondDiskName);
        if (!useExistingHda && secondName === diskName) {
          throw new Error('第二块硬盘不能和第一块使用相同文件名。');
        }
        const secondMb = this.secondDiskMb();
        const secondPath = AppPaths.join(AppPaths.vmRoot(record.id), secondName);
        MediaService.createBlankDisk(AppPaths.vmRoot(record.id), secondName, secondMb);
        await repository.setDisk(record.id, new VmDisk('hdb', secondPath,
          AppPaths.hdbOverlayPath(record.id), secondMb * 1024 * 1024));
      }

      await repository.updateConfig(record.id, this.bootOrder(), this.networkOn, false,
        this.memoryMb(), this.portableHda);
      const updated = await repository.get(record.id);
      if (updated !== null) {
        await AppContext.activate(updated);
      }
      this.statusText = '虚拟机已创建。';
      this.nameText = '';
      this.floppyPath = '';
      this.isoPath = '';
      this.hdaPath = '';
      this.secondDisk = false;
      this.onNavigate(this.openConsole ? PageKind.CONSOLE : PageKind.VIRTUAL_MACHINES);
    } catch (error) {
      this.statusText = '创建失败：' + AppContext.messageOf(error as Object);
      if (temporaryDisk.length > 0) {
        FileUtil.deleteFile(temporaryDisk);
      }
      if (createdId.length > 0) {
        FileUtil.deleteDir(AppPaths.vmRoot(createdId));
        await AppContext.requireRepository().delete(createdId);
      }
    } finally {
      this.busy = false;
    }
  }

  private wideLayout(): boolean {
    return this.sizeClass >= 2 || (this.sizeClass >= 1 && !this.shortScreen);
  }

  @Builder
  headerActions() {
    Row({ space: 8 }) {
      PillButton({
        label: this.busy ? '创建中…' : '创建虚拟机',
        icon: 'plus',
        tone: ButtonTone.PRIMARY,
        active: !this.busy,
        onTap: () => {
          this.createVm();
        }
      })
    }
  }

  @Builder
  fieldLabel(text: string) {
    Text(text)
      .fontSize(12)
      .fontColor(Theme.muted)
      .width('100%')
  }

  private summaryLabel(kind: number): string {
    if (kind === 0) {
      return '处理器';
    }
    if (kind === 1) {
      return '内存';
    }
    if (kind === 2) {
      return '磁盘';
    }
    if (kind === 3) {
      return '启动镜像';
    }
    return kind === 4 ? '显示' : '启动顺序';
  }

  private summaryValue(kind: number): string {
    if (kind === 0) {
      return '1 vCPU';
    }
    if (kind === 1) {
      return Format.formatMemory(this.memoryMb());
    }
    if (kind === 2) {
      if (this.hdaPath.length > 0) {
        return FileUtil.basename(this.hdaPath) + ' · ' + Format.formatBytes(FileUtil.size(this.hdaPath));
      }
      return Format.formatMemory(this.diskMb()) +
        (this.secondDisk ? ' + ' + Format.formatMemory(this.secondDiskMb()) : '');
    }
    if (kind === 3) {
      return this.bootImageLabel();
    }
    return kind === 4 ? 'VGA' : Format.bootOrderLabel(this.bootOrder());
  }

  private imagePath(kind: string): string {
    if (kind === 'fda') {
      return this.floppyPath;
    }
    if (kind === 'cd') {
      return this.isoPath;
    }
    return this.hdaPath;
  }

  private imageTitle(kind: string): string {
    if (kind === 'fda') {
      return '软盘镜像（IMG）';
    }
    if (kind === 'cd') {
      return '光驱镜像（ISO）';
    }
    return '硬盘镜像（IMG）';
  }

  private imageIcon(kind: string): string {
    if (kind === 'fda') {
      return 'save';
    }
    if (kind === 'cd') {
      return 'disc';
    }
    return 'hard-drive';
  }

  private imageActionLabel(kind: string): string {
    return kind === 'cd' ? '选择 ISO' : '选择 IMG';
  }

  private pickImage(kind: string): void {
    if (kind === 'fda') {
      this.pickFloppy();
    } else if (kind === 'cd') {
      this.pickIso();
    } else {
      this.pickHda();
    }
  }

  @Builder
  imagePicker(kind: string) {
    Column({ space: 7 }) {
      Row({ space: 6 }) {
        AppIcon({ kind: this.imageIcon(kind), iconSize: 14, iconColor: Theme.inkSoft })
        Text(this.imageTitle(kind))
          .fontSize(12.5)
          .fontColor(Theme.ink)
      }
      Text(this.imagePath(kind).length > 0 ? this.imagePath(kind) : '未选择')
        .fontSize(10.5)
        .fontColor(this.imagePath(kind).length > 0 ? Theme.inkSoft : Theme.muted)
        .maxLines(2)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .width('100%')
      PillButton({
        label: this.imageActionLabel(kind),
        tone: ButtonTone.GHOST,
        compact: true,
        onTap: () => {
          this.pickImage(kind);
        }
      })
    }
    .alignItems(HorizontalAlign.Start)
    .padding(12)
    .borderRadius(14)
    .backgroundColor('#F7FAFF')
    .border({ width: 1, color: Theme.fieldBorder })
    .width('100%')
  }

  @Builder
  formCard() {
    Column() {
      Scroll() {
        Column({ space: 12 }) {
          this.fieldLabel('虚拟机名称')
          TextInput({ placeholder: '例如：Windows 3.1', text: this.nameText })
            .height(42)
            .fontSize(14)
            .fontColor(Theme.ink)
            .placeholderColor(Theme.muted)
            .backgroundColor(Theme.fieldBg)
            .borderRadius(12)
            .padding({ left: 13, right: 13 })
            .onChange((value: string) => {
              this.nameText = value;
            })

          Divider().strokeWidth(1).color(Theme.line)

          Text('系统镜像')
            .fontSize(15)
            .fontColor(Theme.ink)
            .width('100%')
          if (this.compact) {
            Column({ space: 8 }) {
              this.imagePicker('fda')
              this.imagePicker('cd')
              this.imagePicker('hda')
            }
            .width('100%')
          } else {
            Row({ space: 12 }) {
              Column() {
                this.imagePicker('fda')
              }
              .layoutWeight(1)
              Column() {
                this.imagePicker('cd')
              }
              .layoutWeight(1)
              Column() {
                this.imagePicker('hda')
              }
              .layoutWeight(1)
            }
            .width('100%')
          }

          if (this.externalImages.length > 0) {
            Column({ space: 6 }) {
              Text('设置页创建的外部镜像')
                .fontSize(12)
                .fontColor(Theme.muted)
                .width('100%')
              ForEach(this.externalImages.slice(0, 5), (entry: ExternalImageEntry) => {
                Row({ space: 8 }) {
                  Column({ space: 1 }) {
                    Text(entry.name)
                      .fontSize(12)
                      .fontColor(Theme.ink)
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                    Text(Format.formatMemory(entry.sizeMb))
                      .fontSize(9.5)
                      .fontColor(Theme.muted)
                  }
                  .alignItems(HorizontalAlign.Start)
                  .layoutWeight(1)
                  PillButton({
                    label: '用作硬盘',
                    tone: ButtonTone.GHOST,
                    compact: true,
                    active: !this.busy,
                    onTap: () => {
                      this.useExternalImage(entry);
                    }
                  })
                }
                .width('100%')
                .padding({ top: 4, bottom: 4 })
              }, (entry: ExternalImageEntry) => entry.uri)
            }
            .width('100%')
            .padding({ top: 8 })
          }

          Divider().strokeWidth(1).color(Theme.line)

          Text('硬件配置')
            .fontSize(15)
            .fontColor(Theme.ink)
            .width('100%')

          if (this.compact) {
            Row({ space: 8 }) {
              this.hardwareFields()
            }
            .width('100%')
          } else {
            Row({ space: 12 }) {
              this.hardwareFields()
            }
            .width('100%')
          }

          Divider().strokeWidth(1).color(Theme.line)

          Text('磁盘')
            .fontSize(15)
            .fontColor(Theme.ink)
            .width('100%')

          Row({ space: 12 }) {
            Column({ space: 6 }) {
              if (this.hdaPath.length > 0) {
                this.fieldLabel('第一块硬盘（已有镜像）')
                Text(FileUtil.basename(this.hdaPath))
                  .fontSize(12.5)
                  .fontColor(Theme.ink)
                  .width('100%')
                Text(Format.formatBytes(FileUtil.size(this.hdaPath)) + ' · 直接使用该 IMG，不生成空白盘')
                  .fontSize(10)
                  .fontColor(Theme.muted)
                  .width('100%')
                PillButton({
                  label: '移除已选硬盘',
                  tone: ButtonTone.GHOST,
                  compact: true,
                  onTap: () => {
                    this.hdaPath = '';
                  }
                })
              } else {
                this.fieldLabel('第一块硬盘')
                Select([{ value: '512 MB' }, { value: '1 GB' }, { value: '2 GB' },
                  { value: '5 GB' }, { value: '10 GB' }, { value: '20 GB' }])
                  .selected(this.diskSizeIndex)
                  .value(this.diskLabel(this.diskSizeIndex))
                  .width('100%')
                  .onSelect((index: number) => {
                    this.diskSizeIndex = index;
                  })
                this.fieldLabel('文件名')
                TextInput({ text: this.diskName })
                  .height(34)
                  .fontSize(11.5)
                  .backgroundColor(Theme.fieldBg)
                  .borderRadius(8)
                  .padding({ left: 9, right: 9 })
                  .onChange((value: string) => {
                    this.diskName = value;
                  })
                Text('默认生成在虚拟机项目目录')
                  .fontSize(10)
                  .fontColor(Theme.muted)
                  .width('100%')
              }
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)

            Column({ space: 6 }) {
              Row({ space: 6 }) {
                Toggle({ type: ToggleType.Switch, isOn: this.secondDisk })
                  .onChange((isOn: boolean) => {
                    this.secondDisk = isOn;
                  })
                Text('添加第二块硬盘')
                  .fontSize(11.5)
                  .fontColor(Theme.ink)
              }
              .width('100%')
              Select([{ value: '512 MB' }, { value: '1 GB' }, { value: '2 GB' },
                { value: '5 GB' }, { value: '10 GB' }, { value: '20 GB' }])
                .selected(this.secondDiskSizeIndex)
                .value(this.diskLabel(this.secondDiskSizeIndex))
                .enabled(this.secondDisk)
                .width('100%')
                .onSelect((index: number) => {
                  this.secondDiskSizeIndex = index;
                })
              this.fieldLabel('文件名')
              TextInput({ text: this.secondDiskName })
                .height(34)
                .fontSize(11.5)
                .enabled(this.secondDisk)
                .backgroundColor(Theme.fieldBg)
                .borderRadius(8)
                .padding({ left: 9, right: 9 })
                .onChange((value: string) => {
                  this.secondDiskName = value;
                })
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)
          }
          .width('100%')

          Divider().strokeWidth(1).color(Theme.line)

          Text('高级选项')
            .fontSize(15)
            .fontColor(Theme.ink)
            .width('100%')
          Row({ space: 10 }) {
            Column({ space: 4 }) {
              Text('启动顺序')
                .fontSize(11)
                .fontColor(Theme.muted)
              Select([{ value: '自动' }, { value: '软盘优先' }, { value: '硬盘优先' }, { value: '光盘优先' }])
                .selected(this.bootIndex)
                .value(this.bootLabel())
                .width('100%')
                .onSelect((index: number) => {
                  this.bootIndex = index;
                })
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)
            Row({ space: 6 }) {
              Toggle({ type: ToggleType.Switch, isOn: this.openConsole })
                .onChange((isOn: boolean) => {
                  this.openConsole = isOn;
                })
              Text('创建后打开控制台')
                .fontSize(11.5)
                .fontColor(Theme.ink)
            }
            .layoutWeight(1)
          }
          .width('100%')
          .alignItems(VerticalAlign.Bottom)
        }
        .width('100%')
        .padding({ bottom: 8 })
      }
      .layoutWeight(1)
      .scrollBar(BarState.Auto)
      .edgeEffect(EdgeEffect.Spring)

      Text(this.statusText)
        .fontSize(10.5)
        .fontColor(this.statusText.startsWith('创建失败') ? Theme.danger : Theme.muted)
        .width('100%')
        .margin({ top: 8 })
    }
    .padding({ left: 20, right: 20, top: 16, bottom: 12 })
    .borderRadius(24)
    .linearGradient({ angle: 135, colors: Theme.cardGradient() })
    .border({ width: 1, color: Theme.glassBorder })
    .shadow({ radius: 22, color: '#0F1B3340', offsetX: 0, offsetY: 10 })
    .layoutWeight(this.wideLayout() ? 1 : 0)
    .width('100%')
    .height(this.wideLayout() ? 620 : (this.shortScreen ? 560 : 720))
  }

  @Builder
  hardwareFields() {
    Column({ space: 5 }) {
      Row({ space: 6 }) {
        AppIcon({ kind: 'cpu', iconSize: 14, iconColor: Theme.inkSoft })
        Text('处理器')
          .fontSize(11.5)
          .fontColor(Theme.muted)
      }
      Text('1 vCPU（v86 单核）')
        .fontSize(11.5)
        .fontColor(Theme.ink)
        .padding({ left: 10, top: 8, bottom: 8 })
        .width('100%')
        .backgroundColor('#F7FAFF')
        .borderRadius(10)
    }
    .alignItems(HorizontalAlign.Start)
    .layoutWeight(1)

    Column({ space: 5 }) {
      Row({ space: 6 }) {
        AppIcon({ kind: 'memory-stick', iconSize: 14, iconColor: Theme.inkSoft })
        Text('内存（16 MB – 2 GB）')
          .fontSize(11.5)
          .fontColor(Theme.muted)
      }
      Select([{ value: '16 MB' }, { value: '32 MB' }, { value: '64 MB' },
        { value: '128 MB' }, { value: '256 MB' }, { value: '512 MB' },
        { value: '1 GB' }, { value: '2 GB' }])
        .selected(this.memoryIndex)
        .value(this.memoryLabel())
        .width('100%')
        .onSelect((index: number) => {
          this.memoryIndex = index;
        })
    }
    .alignItems(HorizontalAlign.Start)
    .layoutWeight(1)

    Column({ space: 5 }) {
      Row({ space: 6 }) {
        AppIcon({ kind: 'network', iconSize: 14, iconColor: Theme.inkSoft })
        Text('NE2000 网络')
          .fontSize(11.5)
          .fontColor(Theme.muted)
      }
      Row() {
        Toggle({ type: ToggleType.Switch, isOn: this.networkOn })
          .onChange((isOn: boolean) => {
            this.networkOn = isOn;
          })
        Text('实验')
          .fontSize(10)
          .fontColor(Theme.muted)
      }
      .padding({ left: 10, top: 4, bottom: 4 })
      .width('100%')
      .backgroundColor('#F7FAFF')
      .borderRadius(10)
    }
    .alignItems(HorizontalAlign.Start)
    .layoutWeight(1)
  }

  @Builder
  summaryRow(kind: number) {
    Row() {
      Text(this.summaryLabel(kind))
        .fontSize(12)
        .fontColor(Theme.onDarkMuted)
        .layoutWeight(1)
      Text(this.summaryValue(kind))
        .fontSize(12)
        .fontColor(Theme.onDark)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .textAlign(TextAlign.End)
    }
    .width('100%')
    .margin({ bottom: 14 })
  }

  @Builder
  summaryCard() {
    Column() {
      Text('配置摘要')
        .fontSize(18)
        .fontColor(Theme.onDark)
        .width('100%')
      Text(this.nameText.trim().length === 0 ? '未命名虚拟机' : this.nameText.trim())
        .fontSize(24)
        .fontColor(Theme.onDark)
        .letterSpacing(-0.4)
        .maxLines(2)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .width('100%')
        .margin({ top: 14 })

      Column() {
        this.summaryRow(0)
        this.summaryRow(1)
        this.summaryRow(2)
        this.summaryRow(3)
        this.summaryRow(4)
        this.summaryRow(5)
      }
      .width('100%')
      .margin({ top: 22 })
    }
    .padding({ left: 22, right: 22, top: 20, bottom: 20 })
    .borderRadius(28)
    .backgroundColor(Theme.charcoal)
    .shadow({ radius: 26, color: '#24101828', offsetX: 0, offsetY: 12 })
    .width(this.wideLayout() ? (this.compact ? 280 : 336) : '100%')
    .height(this.wideLayout() ? (this.compact ? 420 : 620) : (this.shortScreen ? 300 : 320))
  }

  build() {
    Scroll() {
      Column({ space: 14 }) {
        Row({ space: 8 }) {
          Column() {
            PageHeader({
              title: '新建虚拟机',
              compact: this.compact,
              showBack: true,
              onBack: () => this.onNavigate(PageKind.VIRTUAL_MACHINES)
            })
          }
          .layoutWeight(1)

          this.headerActions()
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)

        if (!this.wideLayout()) {
          Column({ space: 12 }) {
            this.formCard()
            this.summaryCard()
          }
          .width('100%')
        } else {
          Row({ space: 16 }) {
            this.formCard()
            this.summaryCard()
          }
          .width('100%')
          .height(620)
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
  }
}
