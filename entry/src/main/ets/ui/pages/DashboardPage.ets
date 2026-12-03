import { pasteboard } from '@kit.BasicServicesKit';
import { promptAction } from '@kit.ArkUI';
import { AppContext } from '../../app/AppContext';
import { VmInfo, VmRecord, VmSessionState, VmStatus } from '../../domain/Models';
import { VmInfoMapper } from '../../presentation/VmInfoMapper';
import { Theme } from '../../theme/Theme';
import { Format } from '../../util/Format';
import { StorageStats } from '../StorageStats';
import { PageKind } from '../Navigation';
import {
  AppIcon,
  ButtonTone,
  CircleButton,
  KeyValueRow,
  PageHeader,
  PillButton,
  SegmentBar,
  Sparkline,
  StatusChip
} from '../components/Basic';

@Component
export struct DashboardPage {
  @Prop @Watch('onNavTokenChanged') navToken: number = 0;
  @Prop @Watch('onActiveChanged') activeId: string = '';
  @Prop compact: boolean = false;
  @Prop shortScreen: boolean = false;
  @Prop sizeClass: number = 0;
  onNavigate: (kind: PageKind) => void = () => {
  };

  @State private records: Array<VmRecord> = [];
  @State private infos: Array<VmInfo> = [];
  @State private selectedIndex: number = -1;
  @State private runningCount: number = 0;
  @State private runningMemoryMb: number = 0;
  @State private totalMemoryMb: number = 0;
  @State private runtimeHours: string = '0';
  @State private dateText: string = '';
  @State private cpuValues: string = '';
  @State private selectedUptime: string = '—';
  @State private storage: StorageStats = new StorageStats();
  @State private storageValue: string = '0';
  @State private storageUnit: string = 'KB';
  @State private storageTotalText: string = '0 KB';
  @State private vmSizeText: string = '—';
  @State private snapshotSizeText: string = '—';
  @State private storageSummary: string = '';
  @State private errorText: string = '';

  private cpuHistory: Array<number> = [];
  private timerId: number = -1;

  aboutToAppear(): void {
    this.dateText = Format.dateHeader(new Date());
    this.refresh();
    this.timerId = setInterval(() => {
      this.tick();
    }, 1000);
  }

  aboutToDisappear(): void {
    if (this.timerId >= 0) {
      clearInterval(this.timerId);
      this.timerId = -1;
    }
  }

  onNavTokenChanged(): void {
    this.refresh();
  }

  onActiveChanged(): void {
    this.pickSelection();
  }

  private async refresh(): Promise<void> {
    const repository = AppContext.repository;
    if (repository === null) {
      this.infos = [];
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
      let running = 0;
      let totalMemory = 0;
      let runningMemory = 0;
      let runtimeSeconds = 0;
      for (let i = 0; i < records.length; i++) {
        const record = records[i];
        const runtime = AppContext.sessions.findRuntime(record.id);
        const count = counts.get(record.id);
        const latestName = latestNames.get(record.id);
        const latestSize = latestSizes.get(record.id);
        const info = VmInfoMapper.map(record, runtime, AppContext.activeId,
          count === undefined ? 0 : count,
          latestName === undefined ? '' : latestName,
          latestSize === undefined ? 0 : latestSize);
        infos.push(info);
        totalMemory += record.memoryMb;
        if (info.status === VmStatus.RUNNING) {
          running += 1;
          runningMemory += record.memoryMb;
        }
        if (runtime !== null) {
          runtimeSeconds += runtime.session.uptimeSeconds();
        }
      }
      this.records = records;
      this.infos = infos;
      this.runningCount = running;
      this.runningMemoryMb = runningMemory;
      this.totalMemoryMb = totalMemory;
      this.runtimeHours = runtimeSeconds <= 0 ? '0' : Format.oneDecimal(runtimeSeconds / 3600);
      this.pickSelection();
      this.errorText = '';
      const stats = await StorageStats.compute();
      this.storage = stats;
      const split = Format.splitSize(stats.totalBytes);
      this.storageValue = split[0];
      this.storageUnit = split[1];
      this.storageTotalText = Format.formatBytes(stats.totalBytes);
      this.vmSizeText = Format.formatBytes(stats.vmOnlyBytes);
      this.snapshotSizeText = Format.formatBytes(stats.snapshotBytes);
      this.storageSummary = stats.snapshotCount.toString() + ' 个快照';
    } catch (error) {
      this.errorText = AppContext.messageOf(error as Object);
    }
  }

  private pickSelection(): void {
    let index = -1;
    for (let i = 0; i < this.infos.length; i++) {
      if (this.infos[i].id === AppContext.activeId) {
        index = i;
        break;
      }
    }
    if (index < 0 && this.infos.length > 0) {
      index = 0;
    }
    this.selectedIndex = index;
    this.selectedUptime = index >= 0 ? this.infos[index].uptime : '—';
  }

  private tick(): void {
    const session = AppContext.sessions.find(AppContext.activeId);
    if (session === null || session.state !== VmSessionState.RUNNING) {
      if (this.cpuHistory.length > 0) {
        this.cpuHistory = [];
        this.cpuValues = '';
      }
      return;
    }
    const metrics = AppContext.sessions.metrics(session.id);
    if (metrics === null) {
      return;
    }
    this.cpuHistory.push(metrics.cpuPercent);
    if (this.cpuHistory.length > 60) {
      this.cpuHistory.shift();
    }
    let text = '';
    for (let i = 0; i < this.cpuHistory.length; i++) {
      if (i > 0) {
        text += ',';
      }
      text += this.cpuHistory[i].toFixed(1);
    }
    this.cpuValues = text;
    this.selectedUptime = Format.uptime(session.uptimeSeconds());
  }

  private selected(): VmInfo | null {
    return this.selectedIndex >= 0 && this.selectedIndex < this.infos.length
      ? this.infos[this.selectedIndex] : null;
  }

  private select(index: number): void {
    this.selectedIndex = index;
    this.selectedUptime = this.infos[index].uptime;
  }

  private async copyConfig(): Promise<void> {
    const info = this.selected();
    if (info === null) {
      return;
    }
    const text = info.name + '\nCPU: ' + info.vcpuDisplay() + '\n内存: ' + info.memoryDisplay() +
      '\n磁盘: ' + info.diskDisplay + '\n状态: ' + info.statusText();
    const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, text);
    try {
      await pasteboard.getSystemPasteboard().setData(data);
      promptAction.showToast({ message: '已复制虚拟机配置' });
    } catch (error) {
      promptAction.showToast({ message: '复制失败' });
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
    const command = session.state === VmSessionState.RUNNING ? 'stop' : 'start';
    AppContext.sessions.setCommand(info.id, command);
    this.onNavigate(PageKind.CONSOLE);
  }

  private recordById(id: string): VmRecord | null {
    for (let i = 0; i < this.records.length; i++) {
      if (this.records[i].id === id) {
        return this.records[i];
      }
    }
    return null;
  }

  private isRunning(info: VmInfo | null): boolean {
    return info !== null && info.status === VmStatus.RUNNING;
  }

  private memoryValue(): string {
    return this.runningMemoryMb >= 1024
      ? Format.oneDecimal(this.runningMemoryMb / 1024) : this.runningMemoryMb.toString();
  }

  private memoryUnit(): string {
    return this.runningMemoryMb >= 1024 ? 'GB' : 'MB';
  }

  private wideLayout(): boolean {
    return this.sizeClass >= 2 || (this.sizeClass >= 1 && !this.shortScreen);
  }

  @Builder
  headerActions() {
    Row({ space: 8 }) {
      Row({ space: 7 }) {
        AppIcon({ kind: 'calendar', iconSize: 14, iconColor: Theme.inkSoft })
        Text(this.dateText)
          .fontSize(this.compact ? 11 : 12)
          .fontColor(Theme.inkSoft)
      }
      .padding({ left: 14, right: 14, top: 9, bottom: 9 })
      .borderRadius(999)
      .backgroundColor('#A6FFFFFF')
      .border({ width: 1, color: Theme.glassBorder })
    }
  }

  private statLabel(kind: number): string {
    if (kind === 0) {
      return '运行中的虚拟机';
    }
    return kind === 1 ? '已分配内存' : '累计运行时长';
  }

  private statValue(kind: number): string {
    if (kind === 0) {
      return this.runningCount.toString();
    }
    return kind === 1 ? this.memoryValue() : this.runtimeHours;
  }

  private statUnit(kind: number): string {
    if (kind === 0) {
      return '/ ' + this.infos.length.toString() + ' 台';
    }
    return kind === 1 ? this.memoryUnit() : '小时';
  }

  private selectedStatValue(kind: number): string {
    const info = this.selected();
    if (info === null) {
      return '—';
    }
    if (kind === 0) {
      return info.vcpuDisplay();
    }
    return kind === 1 ? info.memoryDisplay() : info.diskDisplay;
  }

  private selectedStatLabel(kind: number): string {
    if (kind === 0) {
      return '处理器';
    }
    return kind === 1 ? '内存' : '磁盘';
  }

  @Builder
  statColumn(kind: number) {
    Column({ space: 4 }) {
      Text(this.statLabel(kind))
        .fontSize(11)
        .fontColor(Theme.muted)
      Row({ space: 5 }) {
        Text(this.statValue(kind))
          .fontSize(this.compact ? 26 : 30)
          .fontColor(Theme.ink)
          .letterSpacing(-0.8)
        Text(this.statUnit(kind))
          .fontSize(12)
          .fontColor(Theme.muted)
          .margin({ bottom: 4 })
      }
      .alignItems(VerticalAlign.Bottom)
    }
    .alignItems(HorizontalAlign.Start)
    .layoutWeight(1)
  }

  @Builder
  heroCard() {
    Column() {
      Row() {
        this.statColumn(0)
        this.statColumn(1)
        this.statColumn(2)
      }
      .width('100%')
      .alignItems(VerticalAlign.Top)

      Column({ space: 4 }) {
        Row() {
          Text('处理器负载 · 最近 60 秒')
            .fontSize(11)
            .fontColor(Theme.inkSoft)
          Blank()
          Text(this.isRunning(this.selected()) ? '实时' : '未运行')
            .fontSize(10)
            .fontColor(Theme.muted)
        }
        .width('100%')

        Sparkline({
          values: this.cpuValues,
          chartHeight: this.compact ? 48 : 62,
          strokeWidth: 2.2
        })
      }
      .width('100%')
      .layoutWeight(1)
      .justifyContent(FlexAlign.Center)
      .margin({ top: 10 })

      Row() {
        Text(this.runningCount.toString() + ' 台虚拟机共享 ' +
          Format.formatMemory(this.runningMemoryMb) + ' 内存')
          .fontSize(11)
          .fontColor(Theme.muted)
          .layoutWeight(1)
        PillButton({
          label: '全部虚拟机',
          icon: 'arrow-up-right',
          tone: ButtonTone.DARK,
          compact: true,
          onTap: () => this.onNavigate(PageKind.VIRTUAL_MACHINES)
        })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
      .margin({ top: 8 })
    }
    .padding({ left: 22, right: 22, top: 18, bottom: 18 })
    .borderRadius(24)
    .linearGradient({ angle: 135, colors: Theme.cardGradient() })
    .border({ width: 1, color: Theme.glassBorder })
    .shadow({ radius: 22, color: '#0F1B3340', offsetX: 0, offsetY: 10 })
    .layoutWeight(this.wideLayout() ? 1.9 : 0)
    .width('100%')
    .height(this.wideLayout() ? 280 : (this.shortScreen ? 250 : 300))
  }

  @Builder
  storageCard() {
    Column() {
      Text('镜像与磁盘')
        .fontSize(11)
        .fontColor(Theme.muted)
      Row({ space: 7 }) {
        Text(this.storageValue)
          .fontSize(this.compact ? 34 : 40)
          .fontColor(Theme.ink)
          .letterSpacing(-1)
        Text(this.storageUnit)
          .fontSize(13)
          .fontColor(Theme.muted)
          .margin({ bottom: 8 })
      }
      .alignItems(VerticalAlign.Bottom)

      Column({ space: 9 }) {
        Text('存储构成')
          .fontSize(11)
          .fontColor(Theme.muted)
        KeyValueRow({ label: 'VM 数据', valueText: this.vmSizeText, valueColor: Theme.ink })
        KeyValueRow({ label: '快照', valueText: this.snapshotSizeText, valueColor: Theme.ink })
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
      .margin({ top: 12 })
      .layoutWeight(1)

      Row() {
        Column({ space: 3 }) {
          Text('本地数据 ' + Format.formatBytes(this.storage.dataBytes + this.storage.databaseBytes))
            .fontSize(11)
            .fontColor(Theme.inkSoft)
          Text(this.storageSummary)
            .fontSize(10)
            .fontColor(Theme.muted)
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        PillButton({
          label: '存储设置',
          icon: 'chevron-right',
          tone: ButtonTone.DARK,
          compact: true,
          onTap: () => this.onNavigate(PageKind.SETTINGS)
        })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
    }
    .padding({ left: 22, right: 22, top: 18, bottom: 18 })
    .borderRadius(24)
    .linearGradient({ angle: 135, colors: Theme.cardGradient() })
    .border({ width: 1, color: Theme.glassBorder })
    .shadow({ radius: 22, color: '#0F1B3340', offsetX: 0, offsetY: 10 })
    .layoutWeight(this.wideLayout() ? 1 : 0)
    .width('100%')
    .height(this.wideLayout() ? 280 : (this.shortScreen ? 220 : 260))
  }

  @Builder
  recentRow(info: VmInfo, index: number) {
    Row() {
      Row() {
        Text(info.osBadge)
          .fontSize(10)
          .fontColor(info.accentFg)
      }
      .width(32)
      .height(32)
      .borderRadius(16)
      .backgroundColor(info.accentBg)
      .justifyContent(FlexAlign.Center)

      Column({ space: 2 }) {
        Text(info.name)
          .fontSize(13)
          .fontColor(Theme.onDark)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(info.id)
          .fontSize(9)
          .fontColor(Theme.onDarkFaint)
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      .margin({ left: 10 })

      Row() {
        StatusChip({
          text: info.statusText(),
          textColor: info.statusBrush(),
          backgroundTone: info.statusSoftBrush(),
          compact: true
        })
      }
      .width(this.compact ? 68 : 80)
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
      .width(this.compact ? 72 : 92)

      Text(info.runningDisplay())
        .fontSize(11)
        .fontColor(Theme.onDarkMuted)
        .width(this.compact ? 62 : 78)
        .textAlign(TextAlign.End)
    }
    .width('100%')
    .height(54)
    .padding({ left: 10, right: 10 })
    .borderRadius(14)
    .backgroundColor(index === this.selectedIndex ? '#1E3550' : Color.Transparent)
    .onClick(() => this.select(index))
  }

  @Builder
  recentCard() {
    Column() {
      Row({ space: 10 }) {
        Text('最近的虚拟机')
          .fontSize(16)
          .fontColor(Theme.onDark)
        Text(this.infos.length.toString() + ' 台')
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
          .margin({ left: 42 })
        Text('状态')
          .fontSize(10)
          .fontColor(Theme.onDarkFaint)
          .width(this.compact ? 68 : 80)
          .margin({ right: this.compact ? 12 : 20 })
        Text('配置')
          .fontSize(10)
          .fontColor(Theme.onDarkFaint)
          .width(this.compact ? 72 : 92)
        Text('运行时长')
          .fontSize(10)
          .fontColor(Theme.onDarkFaint)
          .width(this.compact ? 62 : 78)
          .textAlign(TextAlign.End)
      }
      .width('100%')
      .margin({ top: 12, bottom: 4 })
      .padding({ left: 10, right: 10 })

      List() {
        ForEach(this.infos, (info: VmInfo, index: number) => {
          ListItem() {
            this.recentRow(info, index)
          }
        }, (info: VmInfo) => info.id + '|' + info.statusText() + '|' + info.runningDisplay() +
          '|' + info.memoryDisplay())
      }
      .width('100%')
      .layoutWeight(1)
      .scrollBar(BarState.Auto)
      .edgeEffect(EdgeEffect.Spring)
    }
    .padding({ left: 20, right: 20, top: 16, bottom: 14 })
    .borderRadius(28)
    .backgroundColor(Theme.charcoal)
    .shadow({ radius: 26, color: '#24101828', offsetX: 0, offsetY: 12 })
    .layoutWeight(this.wideLayout() ? 1.9 : 0)
    .width('100%')
    .height(this.wideLayout() ? 430 : (this.shortScreen ? 270 : 320))
  }

  @Builder
  detailStat(kind: number) {
    Column({ space: 3 }) {
      Text(this.selectedStatValue(kind))
        .fontSize(15)
        .fontColor(Theme.steelInk)
        .maxLines(1)
      Text(this.selectedStatLabel(kind))
        .fontSize(9)
        .fontColor(Theme.steelInkMuted)
    }
    .alignItems(HorizontalAlign.Start)
    .padding({ left: 10, right: 10, top: 10, bottom: 10 })
    .borderRadius(14)
    .backgroundColor('#24FFFFFF')
    .layoutWeight(1)
  }

  @Builder
  detailCard() {
    Column() {
      Row() {
        Text('当前选中虚拟机')
          .fontSize(11)
          .fontColor(Theme.steelInkMuted)
        Blank()
        Row({ space: 6 }) {
          CircleButton({
            icon: 'copy',
            buttonSize: 30,
            dark: true,
            iconColor: Theme.steelInk,
            onTap: () => this.copyConfig()
          })
          CircleButton({
            icon: 'ellipsis',
            buttonSize: 30,
            dark: true,
            iconColor: Theme.steelInk,
            onTap: () => this.onNavigate(PageKind.VIRTUAL_MACHINES)
          })
        }
      }
      .width('100%')

      if (this.selected() !== null) {
        Column({ space: 2 }) {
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
            .fontSize(15)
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
        }
        .width('100%')
        .margin({ top: 12 })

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

        Row({ space: 14 }) {
          Row({ space: 5 }) {
            AppIcon({ kind: 'camera', iconSize: 12, iconColor: Theme.steelInkMuted })
            Text('快照 ' + (this.selected() as VmInfo).snapshotCount.toString() + ' 个')
              .fontSize(9)
              .fontColor(Theme.steelInkMuted)
          }
          Row({ space: 5 }) {
            AppIcon({ kind: 'hard-drive', iconSize: 12, iconColor: Theme.steelInkMuted })
            Text((this.selected() as VmInfo).bootOrderDisplay())
              .fontSize(9)
              .fontColor(Theme.steelInkMuted)
          }
        }
        .width('100%')
        .margin({ top: 10 })

        Blank()

        Column({ space: 2 }) {
          Text('运行时长 ' + this.selectedUptime)
            .fontSize(11)
            .fontColor(Theme.steelInkMuted)
          Text('最近快照 · ' + (this.selected() as VmInfo).latestSnapshotDisplay())
            .fontSize(9)
            .fontColor('#BFD1DD')
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .alignItems(HorizontalAlign.Start)

        Row({ space: 8 }) {
          PillButton({
            label: '打开控制台',
            icon: 'monitor-play',
            tone: ButtonTone.PRIMARY,
            compact: true,
            onTap: () => this.onNavigate(PageKind.CONSOLE)
          })
          CircleButton({
            icon: this.isRunning(this.selected()) ? 'square' : 'play',
            buttonSize: 34,
            dark: true,
            iconColor: Theme.steelInk,
            onTap: () => this.togglePower()
          })
        }
        .width('100%')
        .justifyContent(FlexAlign.End)
        .margin({ top: 8 })
      } else {
        Column({ space: 8 }) {
          AppIcon({ kind: 'monitor', iconSize: 30, iconColor: Theme.steelInkMuted })
          Text('还没有虚拟机')
            .fontSize(15)
            .fontColor(Theme.steelInk)
          Text('点击右上角「新建虚拟机」开始')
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
    .height(this.wideLayout() ? 430 : (this.shortScreen ? 300 : 360))
  }

  build() {
    Scroll() {
      Column({ space: 14 }) {
        Row({ space: 8 }) {
          Column() {
            PageHeader({ title: '总览', compact: this.compact })
          }
          .layoutWeight(1)

          this.headerActions()
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)
        if (this.errorText.length > 0) {
          Text('数据加载失败：' + this.errorText)
            .fontSize(11)
            .fontColor(Theme.danger)
        }
        if (!this.wideLayout()) {
          Column({ space: 12 }) {
            this.heroCard()
            this.storageCard()
          }
          Column({ space: 12 }) {
            this.recentCard()
            this.detailCard()
          }
        } else {
          Row({ space: 16 }) {
            this.heroCard()
            this.storageCard()
          }
          .width('100%')
          .height(280)
          Row({ space: 16 }) {
            this.recentCard()
            this.detailCard()
          }
          .width('100%')
          .height(430)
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
